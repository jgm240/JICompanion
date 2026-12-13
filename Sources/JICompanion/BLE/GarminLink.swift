import Foundation
import CoreBluetooth
import CompanionKit

/// Owns the CoreBluetooth connection and the GFDI session with the watch.
/// The sequence follows Gadgetbridge's `CommunicatorV2`/`GarminSupport`:
///  1. enable notifications on the ML receive characteristic (2810)
///  2. write CLOSE_ALL on the ML send characteristic (2820); the reply triggers
///  3. REGISTER(GFDI); the reply carries the data handle
///  4. the watch sends DEVICE_INFORMATION, we ACK + reply; CONFIGURATION likewise
///  5. we send TIME_UPDATED; the watch answers with CURRENT_TIME_REQUEST, we reply with the time
@MainActor
final class GarminLink: NSObject, ObservableObject {
    enum State: Equatable { case unauthorized, poweredOff, idle, scanning, connecting, pairing, live, ready }
    // .live  = connected; live heart rate/steps flow, but the watch keeps its GFDI layer locked (needs Garmin auth)
    // .ready = full GFDI session (time sync, file download)
    struct Found: Identifiable, Equatable { let id: UUID; let name: String; var rssi: Int; var isGarmin: Bool }

    @Published var state: State = .idle
    @Published var found: [Found] = []
    @Published var info: DeviceInformation?
    @Published var log: [String] = []
    @Published var lastTimeSync: Date?
    @Published var syncProgress: String?
    @Published var knownName: String? = UserDefaults.standard.string(forKey: "deviceName")

    let store: HealthStore

    nonisolated private static func uuid(_ n: UInt16) -> CBUUID { CBUUID(string: String(format: "6A4E%04X-667B-11E3-949A-0800200C9A66", n)) }
    private let serviceUUID = GarminLink.uuid(0x2800)
    private static let logURL: URL = {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("JICompanion")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d.appendingPathComponent("log.txt")
    }()

    private var central: CBCentralManager!
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var peripheral: CBPeripheral?
    private var rxChar: CBCharacteristic?
    private var txChar: CBCharacteristic?
    private var gfdiHandle: UInt8?
    private var serviceHandles: [UInt16: UInt8] = [:]
    @Published var liveHeartRate: Int?
    @Published var restingHeartRate: Int?
    @Published private(set) var liveTrace = LiveTrace()      // recent readings for the live chart
    @Published var liveSteps: Int?
    @Published var stepGoal: Int?
    private var decoder = GFDIStreamDecoder()
    private var writeQueue: [[UInt8]] = []
    private var initialized = false
    private var connectTimeout: Task<Void, Never>?
    private var servicesPending = 0
    private var auth: GarminAuth?
    private var secure: SecureSession?
    private var deviceMAC: String?
    @Published var passkeyRequested = false
    @Published var lastHealthSync: Date? = UserDefaults.standard.object(forKey: "lastHealthSync") as? Date
    @Published var watchWantsMusic = false
    @Published var watchNotificationsEnabled = false
    @Published var findingWatch = false
    @Published var batteryLevel: Int?
    @Published var liveSensorsOn = false
    @Published var rssi: Int?                               // signal strength of the watch link, dBm
    @Published var capabilities: WatchCapabilities?
    @Published var uploadProgress: Double?
    @Published var uploadMessage: String?
    @Published var supportedFolders: [(type: WatchFileType, name: String)] = []
    private var uploader: FileUploader?
    private var uploadTimeout: Task<Void, Never>?
    @Published var liveStatus: [UInt16: UInt8] = [:]       // service id → registration status (0 = OK)
    @Published var liveSpO2: Int?
    @Published var liveRespiration: Int?
    @Published var liveBeatInterval: Int?
    @Published var liveRaw: [String: String] = [:]         // sensors whose format isn't decoded yet, as hex
    var onFindPhone: ((Bool, Int) -> Void)?

    // Feature hooks (set by AppModel)
    var onMusicCommand: ((MusicCommand) -> Void)?
    var onMusicSubscribed: (() -> Void)?
    var onWeatherRequest: (() -> Void)?
    var onCalendarRequest: ((CalendarRequest) -> [WatchCalendarEvent])?

    private var notificationQueue: [UInt32: WatchNotification] = [:]
    private var notificationOrder: [UInt32] = []
    private var pendingNotificationChunks: [GFDIMessage] = []
    private var incomingProtobuf: [UInt16: [UInt8]] = [:]
    private var outgoingProtobuf: [UInt16: (type: GFDIType, bytes: [UInt8])] = [:]
    private var nextProtobufID: UInt16 = 1
    private var userDisconnected = false

    // File sync state
    private var directory: [DirectoryEntry] = []
    private var downloadQueue: [DirectoryEntry] = []
    private var current: (entry: DirectoryEntry?, expected: Int, data: [UInt8], crc: UInt16)?
    private var downloadTimeout: Task<Void, Never>?
    private var retriedSync = false

    init(store: HealthStore) {
        self.store = store
        super.init()
        central = CBCentralManager(delegate: self, queue: .main)
    }

    // MARK: Public actions

    func startScan() {
        guard central.state == .poweredOn else { return }
        found = []; state = .scanning
        // Watches that macOS itself already connected (e.g. via System Settings ▸ Bluetooth) don't advertise.
        for p in central.retrieveConnectedPeripherals(withServices: [serviceUUID]) {
            peripherals[p.identifier] = p
            found.append(.init(id: p.identifier, name: (p.name ?? "Garmin") + " (connected to macOS)", rssi: 0, isGarmin: true))
            note("Found already-connected \(p.name ?? "Garmin")")
        }
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        note("Scanning… put the watch in pairing mode.")
    }

    func connect(_ id: UUID) {
        guard state == .scanning || state == .idle else { return }
        userDisconnected = false
        note("Pair clicked")
        guard let p = peripherals[id] else { note("Device no longer known, rescan"); return }
        central.stopScan()
        peripheral = p; p.delegate = self
        state = .connecting
        note("Connecting to \(p.name ?? "device")…")
        central.connect(p)
        connectTimeout?.cancel()
        connectTimeout = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            guard !Task.isCancelled, let self, self.state == .connecting else { return }
            self.note("Still connecting after 15 s — watch asleep or already bonded to another phone?")
        }
    }

    func reconnectKnown() {
        guard central.state == .poweredOn, state == .idle else { note("Reconnect skipped (Bluetooth \(central.state.rawValue), state \(state))"); return }
        guard let s = UserDefaults.standard.string(forKey: "deviceUUID"), let id = UUID(uuidString: s) else { note("Reconnect skipped: no paired watch"); return }
        guard let p = central.retrievePeripherals(withIdentifiers: [id]).first else { note("Reconnect skipped: macOS no longer knows the watch — use Pair / Scan"); return }
        peripherals[id] = p; connect(id)
    }

    /// Reads the link's signal strength every few seconds while connected (feeds presence detection).
    func pollRSSI() {
        guard let p = peripheral, p.state == .connected else { return }
        p.readRSSI()
    }

    func disconnect() { userDisconnected = true; if let p = peripheral { central.cancelPeripheralConnection(p) } }

    func forgetDevice() {
        disconnect()
        UserDefaults.standard.removeObject(forKey: "deviceUUID"); UserDefaults.standard.removeObject(forKey: "deviceName")
        knownName = nil
        note("Forgot device. Also remove it from System Settings ▸ Bluetooth to drop the bond.")
    }

    /// Same trigger Gadgetbridge uses: tell the watch the time changed; it replies with CURRENT_TIME_REQUEST.
    func syncTime() {
        guard state == .ready else { return }
        send(SystemEvent.timeUpdated.message())
        note("Time sync requested (\(TimeZone.current.identifier))")
    }

    func syncHealth() {
        guard state == .ready, current == nil, uploader == nil else { return }
        directory = []; downloadQueue = []
        syncProgress = "Reading file list…"
        requestDownload(nil)
    }

    // MARK: ML link

    private func write(_ bytes: [UInt8]) { writeQueue.append(bytes); flush() }

    private func flush() {
        guard let p = peripheral, let c = txChar else { return }
        // Android's default (and Gadgetbridge's) is a write *with* response.
        let withResponse = c.properties.contains(.write)
        while let f = writeQueue.first {
            if !withResponse && !p.canSendWriteWithoutResponse { return }
            note("TX " + f.map { String(format: "%02X", $0) }.joined(separator: " "))
            p.writeValue(Data(f), for: c, type: withResponse ? .withResponse : .withoutResponse)
            writeQueue.removeFirst()
        }
    }

    private func send(_ m: GFDIMessage) {
        guard let p = peripheral, let h = gfdiHandle else { note("Cannot send \(m.type): no GFDI handle"); return }
        let maxWrite = max(20, p.maximumWriteValueLength(for: .withoutResponse))
        let inner = m.encode()
        MultiLink.frames(for: secure?.wrap(inner) ?? inner, handle: h, maxWrite: maxWrite).forEach { writeQueue.append($0) }
        flush()
    }

    private func handleManagement(_ bytes: [UInt8]) {
        guard let m = MultiLink.parseManagement(bytes) else { note("Ignoring management packet for another client"); return }
        switch m {
        case .closedAll:
            note("Channels cleared; registering GFDI")
            gfdiHandle = nil
            write(MultiLink.registerRequest(.gfdi))
        case .registered(let service, let status, let handle, let reliable):
            if service != MultiLink.Service.gfdi.rawValue {
                liveStatus[service] = status
                note("Service \(service) register status \(status) (0 ok, 1 invalid, 2 pending-auth, 3 in-use, 4 rejected) handle \(handle)")
                if status == 0 { serviceHandles[service] = handle; if state == .pairing { state = .live } }
                return
            }
            if status == 0 {
                gfdiHandle = handle
                secure = nil
                let id = UserDefaults.standard.string(forKey: "deviceUUID") ?? ""
                auth = GarminAuth(mac: deviceMAC, record: PairingStore.load(id))
                note("GFDI registered on handle \(handle) (reliable \(reliable)); waiting for the watch")
                // Live heart rate is a separate Multi-Link service that may not need the GFDI authentication.
                write(MultiLink.registerRequest(.realtimeHR)); write(MultiLink.registerRequest(.realtimeSteps))
            } else { note("GFDI registration failed, status \(status)") }
        case .closedHandle(let service, let handle, _):
            note("Handle \(handle) (service \(service)) closed")
            serviceHandles[service] = nil
            if service == MultiLink.Service.gfdi.rawValue, gfdiHandle == handle { gfdiHandle = nil; write(MultiLink.registerRequest(.gfdi)) }
        case .unknownHandle: note("Watch rejected a handle")
        case .other(let t): note("Management message \(t)")
        }
    }

    // MARK: GFDI

    private func handle(_ m: GFDIMessage) {
        note("← GFDI \(m.type) [\(m.payload.count) B] " + m.payload.prefix(40).map { String(format: "%02X", $0) }.joined(separator: " "))
        if let auth, auth.handles(m) { runAuth(auth.receive(m)); return }
        guard let t = GFDIType(rawValue: m.type) else { send(m.ack(status: 2)); return }
        switch t {
        case .deviceInformation:
            let i = DeviceInformation(payload: m.payload)
            info = i
            note("Watch: \(i.deviceModel) (\(i.deviceName)) fw \(i.softwareVersion), protocol \(i.protocolVersion)")
            send(m.ack())
            send(DeviceInformation.hostReply(watchProtocolVersion: i.protocolVersion, bluetoothName: Host.current().localizedName ?? "Mac"))
        case .configuration:
            capabilities = WatchCapabilities(configurationPayload: m.payload)
            send(m.ack())
            send(Capabilities.message())
            if !initialized { initialized = true; completeInitialization() }
        case .currentTimeRequest:
            var r = ByteReader(m.payload)
            send(m.ack())
            send(TimeSync.response(referenceID: r.u32()))
            lastTimeSync = Date(); note("Watch requested the time — answered")
        case .response:
            handleResponse(m.payload)
        case .fileTransferData:
            handleChunk(m.payload)
        case .systemEvent, .supportedFileTypes, .syncRequest:
            send(m.ack())
        case .findMyPhoneRequest:
            send(m.ack()); onFindPhone?(true, Int(m.payload.first ?? 0))
        case .findMyPhoneCancel:
            send(m.ack()); onFindPhone?(false, 0)
        case .musicControl:
            send(m.ack())
            if let c = MusicProtocol.command(from: m) { note("Watch music command: \(c)"); onMusicCommand?(c) }
        case .musicCapabilities:
            send(MusicProtocol.capabilitiesReply(to: m, supports: [.togglePlayPause, .next, .previous, .volumeUp, .volumeDown]))
            watchWantsMusic = true; onMusicSubscribed?()
        case .weatherRequest:
            send(m.ack()); onWeatherRequest?()
        case .fitDefinition, .fitData:
            send(m.ack())
        case .protobufRequest, .protobufResponse:
            handleProtobuf(m)
        case .notificationSubscription:
            watchNotificationsEnabled = NotificationProtocol.subscriptionEnabled(m)
            send(NotificationProtocol.subscriptionReply(to: m, enabled: true))
            note("Watch notifications are \(watchNotificationsEnabled ? "on" : "off")")
        case .notificationControl:
            handleNotificationControl(m)
        default:
            send(m.ack(status: 2))        // not supported yet; stops the watch re-sending it
        }
    }

    // MARK: file upload (courses, workouts, locations…)

    var isUploading: Bool { uploader != nil }

    /// Sends a FIT file to the watch's folder for `type`. Progress is published in `uploadProgress` / `uploadMessage`.
    func upload(_ bytes: [UInt8], as type: WatchFileType, label: String) {
        guard state == .ready else { uploadMessage = "Connect the watch first"; return }
        guard uploader == nil, current == nil else { uploadMessage = "The watch is busy — try again in a moment"; return }
        let up = FileUploader(bytes: bytes, type: type)
        uploader = up; uploadProgress = 0; uploadMessage = "Sending \(label)…"
        note("Uploading \(label) (\(bytes.count) bytes) as \(type.title)")
        runUpload(up.start())
    }

    private func runUpload(_ outputs: [FileUploader.Output]) {
        for o in outputs {
            switch o {
            case .send(let m): send(m)
            case .progress(let p): uploadProgress = p
            case .finished: finishUpload(error: nil)
            case .failed(let why): finishUpload(error: why)
            }
        }
        uploadTimeout?.cancel()
        guard uploader != nil else { return }
        uploadTimeout = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 25_000_000_000)
            guard !Task.isCancelled, let self, self.uploader != nil else { return }
            self.finishUpload(error: "the watch stopped responding")
        }
    }

    private func finishUpload(error: String?) {
        uploadTimeout?.cancel(); uploader = nil
        if let error { uploadMessage = "Upload failed: \(error)"; uploadProgress = nil; note("Upload failed: \(error)") }
        else { uploadMessage = "Sent. It should appear on the watch within a minute."; uploadProgress = nil; note("Upload finished") }
    }

    // MARK: protobuf (calendar, find my watch)

    private func handleProtobuf(_ m: GFDIMessage) {
        guard let inc = ProtobufTransport.parse(m) else { send(m.ack(status: 5)); return }
        var buf = incomingProtobuf[inc.requestId] ?? []
        if inc.offset == 0 { buf = [] }
        guard buf.count == inc.offset else { incomingProtobuf[inc.requestId] = nil; send(m.ack(status: 5)); return }
        buf += inc.chunk
        if buf.count < inc.total {
            incomingProtobuf[inc.requestId] = buf
            send(ProtobufTransport.chunkAck(for: m, inc)); return
        }
        incomingProtobuf[inc.requestId] = nil
        send(m.ack())
        if let status = SmartProto.parseDeviceStatus(buf) {
            switch status {
            case .battery(let level): batteryLevel = level
            case .batteryChanged: requestBattery()
            case .other: break
            }
            return
        }
        if let req = SmartProto.parseCalendarRequest(buf) {
            let events = onCalendarRequest?(req) ?? []
            note("Calendar request: sending \(events.count) event(s)")
            sendProtobuf(.protobufResponse, requestId: inc.requestId, SmartProto.calendarResponse(events))
        }
    }

    private func sendProtobuf(_ type: GFDIType, requestId: UInt16, _ bytes: [UInt8]) {
        if bytes.count > ProtobufTransport.maxChunk { outgoingProtobuf[requestId] = (type, bytes) }
        send(ProtobufTransport.chunk(type: type, requestId: requestId, bytes: bytes))
    }

    /// Makes the watch ring and flash until you find it (or `stopFindingWatch`).
    func findWatch(seconds: Int = 30) {
        guard state == .ready else { return }
        let id = nextProtobufID; nextProtobufID = nextProtobufID &+ 1
        sendProtobuf(.protobufRequest, requestId: id, SmartProto.findWatch(timeoutSeconds: seconds))
        findingWatch = true; note("Find my watch started")
        Task { try? await Task.sleep(nanoseconds: UInt64(seconds) * 1_000_000_000); self.findingWatch = false }
    }

    func stopFindingWatch() {
        guard state == .ready else { return }
        let id = nextProtobufID; nextProtobufID = nextProtobufID &+ 1
        sendProtobuf(.protobufRequest, requestId: id, SmartProto.cancelFindWatch())
        findingWatch = false; note("Find my watch cancelled")
    }

    func requestBattery() {
        guard state == .ready else { return }
        let id = nextProtobufID; nextProtobufID = nextProtobufID &+ 1
        sendProtobuf(.protobufRequest, requestId: id, SmartProto.batteryRequest())
    }

    func sendPhoneVolume(percent: Int) {
        guard state == .ready else { return }
        send(MusicProtocol.entityUpdate([(.volume, MusicProtocol.volumeText(percent: percent))]))
    }

    // MARK: extra live sensors (opt-in: they keep the watch's sensors running)

    private let liveSensorServices: [MultiLink.Service] = [.realtimeCalories, .realtimeFloors, .realtimeIntensity, .realtimeHRV, .realtimeStress,
                                                           .realtimeSpO2, .realtimeBodyBattery, .realtimeRespiration, .realtimeActiveTime]

    func setLiveSensors(_ on: Bool) {
        liveSensorsOn = on
        guard state == .ready || state == .live else { return }
        for svc in liveSensorServices {
            if on { write(MultiLink.registerRequest(svc)) }
            else if let h = serviceHandles[svc.rawValue] { write(MultiLink.closeHandleRequest(service: svc.rawValue, handle: h)) }
        }
        if !on { liveSpO2 = nil; liveRespiration = nil; liveBeatInterval = nil; liveRaw = [:] }
        note("Extra live sensors \(on ? "requested" : "stopped")")
    }

    private func handleExtraLive(_ service: UInt16, _ v: [UInt8]) {
        guard let svc = MultiLink.Service(rawValue: service) else { return }
        switch svc {
        case .realtimeSpO2:
            if let b = v.first, b > 0, b <= 100 { liveSpO2 = Int(b); store.appendMetric(Metric.spo2, Double(b)) }
        case .realtimeRespiration:
            if let b = v.first, Int8(bitPattern: b) > 0 { liveRespiration = Int(b); store.appendMetric(Metric.respiration, Double(b)) }
        case .realtimeHRV:
            if v.count >= 2 { liveBeatInterval = Int(v[0]) | Int(v[1]) << 8 }
        default:
            liveRaw[String(describing: svc).replacingOccurrences(of: "realtime", with: "")] = v.map { String(format: "%02X", $0) }.joined(separator: " ")
        }
    }

    // MARK: notifications

    /// Announces a notification; the watch then asks for its text (`handleNotificationControl`).
    func sendNotification(_ n: WatchNotification) {
        guard state == .ready, watchNotificationsEnabled else { return }
        let isUpdate = notificationQueue[n.id] != nil
        notificationQueue[n.id] = n
        notificationOrder.removeAll { $0 == n.id }; notificationOrder.append(n.id)
        while notificationOrder.count > 10 { notificationQueue[notificationOrder.removeFirst()] = nil }
        send(NotificationProtocol.update(isUpdate ? .modify : .add, n))
        note("Notification sent to watch: \(n.title.isEmpty ? n.appID : n.title)")
    }

    private func handleNotificationControl(_ m: GFDIMessage) {
        send(NotificationProtocol.controlAck(for: m))
        guard let req = NotificationProtocol.parseControl(m), let n = notificationQueue[req.id] else { return }
        let chunks = NotificationProtocol.dataChunks(NotificationProtocol.attributePayload(req, n))
        guard let first = chunks.first else { return }
        pendingNotificationChunks = Array(chunks.dropFirst())
        send(first)
    }

    private func runAuth(_ outputs: [GarminAuth.Output]) {
        for o in outputs {
            switch o {
            case .send(let m): send(m)
            case .log(let t): note("Auth: \(t)")
            case .needPasskey(let t): passkeyRequested = true; note("Enter the code shown on the watch (\(t) s)")
            case .saveRecord(let r): if let id = UserDefaults.standard.string(forKey: "deviceUUID") { PairingStore.save(r, id: id) }
            case .established(let s):
                secure = s; passkeyRequested = false
                note("Authenticated — encrypted GFDI session active")
            case .failed(let why):
                passkeyRequested = false; note("Auth failed: \(why)")
                if why.contains("rejected") || why.contains("mismatch"), let id = UserDefaults.standard.string(forKey: "deviceUUID") { PairingStore.delete(id) }
            }
        }
    }

    func submitPasskey(_ text: String) {
        passkeyRequested = false
        if let auth { runAuth(auth.providePasskey(text)) }
    }

    func sendNowPlaying(_ np: MusicBridge.NowPlaying?) {
        guard state == .ready else { return }
        guard let np else {
            send(MusicProtocol.entityUpdate([(.trackTitle, ""), (.trackArtist, ""), (.trackAlbum, ""), (.playbackInfo, MusicProtocol.playbackInfo(playing: false, position: 0))]))
            return
        }
        send(MusicProtocol.entityUpdate([(.playerName, np.app), (.trackArtist, np.artist), (.trackAlbum, np.album),
                                         (.trackTitle, np.title), (.trackDuration, String(np.duration))]))
        send(MusicProtocol.entityUpdate([(.playbackInfo, MusicProtocol.playbackInfo(playing: np.playing, position: np.position))]))
    }

    func sendWeather(_ w: WeatherSnapshot) {
        guard state == .ready else { return }
        send(WeatherFIT.definitionMessage()); send(WeatherFIT.dataMessage(w))
        note("Sent weather for \(w.place) (\(w.current.tempC) °C) to the watch")
    }

    /// `[type, hr, resting, …]`; hr 0/255 means "no reading yet".
    private func handleLiveHeartRate(_ v: [UInt8]) {
        guard v.count >= 3 else { return }
        if v[2] > 0, v[2] < 255 { restingHeartRate = Int(v[2]) }
        guard v[1] > 0, v[1] < 255 else { return }
        liveHeartRate = Int(v[1])
        let sample = HeartRateSample(date: Date(), bpm: Int(v[1]))
        liveTrace.add(sample)
        store.appendLive(sample)
    }

    private func completeInitialization() {
        state = .ready
        note("Session ready")
        send(SystemEvent.timeUpdated.message())
        send(SystemEvent.syncReady.message())
        send(GFDIMessage(.supportedFileTypes, []))
        requestBattery()
        if liveSensorsOn { setLiveSensors(true) }
    }

    // MARK: File transfer (health data) — not yet verified against Gadgetbridge's FileTransfer service

    private func requestDownload(_ entry: DirectoryEntry?) {
        current = (entry, 0, [], 0)
        armDownloadTimeout()
        send(FileTransfer.downloadRequest(index: entry?.index ?? 0))
    }

    private func handleResponse(_ payload: [UInt8]) {
        var r = ByteReader(payload)
        let original = r.u16(), status = r.u8()
        guard original == GFDIType.downloadRequest.rawValue, current != nil else { return }
        let dlStatus = r.u8(), size = Int(r.u32())
        guard status == 0, dlStatus == 0 else {
            note("Download refused (\(status)/\(dlStatus))")
            let wasDirectory = current?.entry == nil
            nextDownload()
            if wasDirectory, !retriedSync {      // watch busy with another transfer: try the whole sync once more
                retriedSync = true
                Task { try? await Task.sleep(nanoseconds: 8_000_000_000); self.syncHealth() }
            }
            return
        }
        current?.expected = size
        if size == 0 { nextDownload() }
    }

    private func handleChunk(_ payload: [UInt8]) {
        var r = ByteReader(payload)
        _ = r.u8()
        let crc = r.u16()
        let offset = Int(r.u32()); let data = r.rest()
        // Data we did not ask for (e.g. left over from an interrupted earlier transfer): tell the watch to abort it.
        guard current != nil else { send(FileTransfer.ackChunk(offset: UInt32(offset), status: 2)); return }
        let running = CRC16.compute(data, seed: current!.crc)
        guard offset == current!.data.count, crc == running else {
            note("Chunk rejected (offset \(offset) vs \(current!.data.count), crc \(crc) vs \(running)); aborting transfer")
            send(FileTransfer.ackChunk(offset: UInt32(offset), status: 2)); return
        }
        current!.data += data; current!.crc = running
        send(FileTransfer.ackChunk(offset: UInt32(offset)))
        armDownloadTimeout()
        syncProgress = "Downloading… \(current!.data.count) of \(current!.expected) bytes"
        if current!.data.count >= current!.expected { finishDownload() }
    }

    private func armDownloadTimeout() {
        downloadTimeout?.cancel()
        downloadTimeout = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            guard !Task.isCancelled, let self, self.current != nil else { return }
            self.note("Download stalled; skipping this file")
            self.nextDownload()
        }
    }

    private func finishDownload() {
        guard let c = current else { return }
        if let e = c.entry {
            let msgs = FitParser.parse(c.data)
            if e.subType == DirectoryEntry.FitSubType.activity.rawValue {
                if let a = ActivityExtractor.extract(msgs) { store.addActivity(a); note("Workout downloaded: \(a.sportName), \(Int(a.distanceMeters)) m") }
            } else { store.merge(HealthExtractor.extract(msgs)) }
            store.markDownloaded(e)
        } else {
            directory = DirectoryEntry.parse(c.data)
            let wanted: Set<UInt8> = [DirectoryEntry.FitSubType.monitoring.rawValue, DirectoryEntry.FitSubType.sleep.rawValue,
                                      DirectoryEntry.FitSubType.activity.rawValue, DirectoryEntry.FitSubType.hrvStatus.rawValue]
            downloadQueue = directory.filter { $0.dataType == DirectoryEntry.fitDataType && wanted.contains($0.subType) && !store.hasDownloaded($0) }
                .sorted { $0.date > $1.date }.prefix(40).map { $0 }       // newest first, at most 40 files per sync
            note("Directory: \(directory.count) files, \(downloadQueue.count) new health files")
        }
        nextDownload()
    }

    private func nextDownload() {
        current = nil
        downloadTimeout?.cancel()
        if downloadQueue.isEmpty {
            syncProgress = nil; note("Health sync finished"); store.save()
            lastHealthSync = Date(); UserDefaults.standard.set(lastHealthSync, forKey: "lastHealthSync"); retriedSync = false
            return
        }
        let e = downloadQueue.removeFirst()
        syncProgress = "Downloading file \(e.index) (\(downloadQueue.count) left)…"
        requestDownload(e)
    }

    func note(_ s: String) {
        let line = "\(Date().formatted(date: .omitted, time: .standard))  \(s)"
        log.append(line)
        if let h = try? FileHandle(forWritingTo: Self.logURL) { h.seekToEndOfFile(); h.write(Data((line + "\n").utf8)); try? h.close() }
        else { try? Data((line + "\n").utf8).write(to: Self.logURL) }
        if log.count > 400 { log.removeFirst(100) }
    }
}

// MARK: - CoreBluetooth

extension GarminLink: CBCentralManagerDelegate, CBPeripheralDelegate {
    nonisolated func centralManagerDidUpdateState(_ c: CBCentralManager) {
        MainActor.assumeIsolated {
            note("Bluetooth state: \(c.state.rawValue)")
            switch c.state {
            case .poweredOn: if state == .unauthorized || state == .poweredOff { state = .idle }; reconnectKnown()
            case .unauthorized: state = .unauthorized
            default: state = .poweredOff
            }
        }
    }

    nonisolated func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        MainActor.assumeIsolated {
            let name = p.name ?? (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? "Unknown"
            let mfg = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data
            let garmin = (mfg.map { $0.count >= 2 && $0[0] == 0x87 && $0[1] == 0x00 } ?? false)
                || name.localizedCaseInsensitiveContains("garmin")
            peripherals[p.identifier] = p
            if !found.contains(where: { $0.id == p.identifier }), name != "Unknown" || garmin {
                found.append(.init(id: p.identifier, name: name, rssi: RSSI.intValue, isGarmin: garmin))
                found.sort { ($0.isGarmin ? 0 : 1) < ($1.isGarmin ? 0 : 1) }
                note("Found \(name)\(garmin ? " (Garmin)" : "") \(RSSI) dBm")
            }
        }
    }

    nonisolated func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        MainActor.assumeIsolated {
            connectTimeout?.cancel()
            state = .pairing; initialized = false;  gfdiHandle = nil; rxChar = nil; txChar = nil
            decoder = .init(); writeQueue = []
            UserDefaults.standard.set(p.identifier.uuidString, forKey: "deviceUUID")
            UserDefaults.standard.set(p.name ?? "Garmin", forKey: "deviceName"); knownName = p.name
            note("Connected. Discovering services…")
            deviceMAC = UserDefaults.standard.string(forKey: "deviceMAC")
            let name = p.name ?? ""
            Task.detached { [weak self] in
                // The address only shows up in System Information once the watch is connected.
                for _ in 0..<5 {
                    if let a = BluetoothAddress.lookup(name: name) {
                        await MainActor.run { self?.deviceMAC = a; UserDefaults.standard.set(a, forKey: "deviceMAC"); if let outs = self?.auth?.setMAC(a) { self?.runAuth(outs) }; self?.note("Watch Bluetooth address resolved") }
                        return
                    }
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                }
            }
            p.discoverServices(nil)
        }
    }

    nonisolated func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated { state = .idle; note("Connect failed: \(error?.localizedDescription ?? "?")") }
    }

    nonisolated func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            state = .idle; gfdiHandle = nil; txChar = nil; rxChar = nil; current = nil; syncProgress = nil
            serviceHandles = [:]; liveHeartRate = nil; watchWantsMusic = false; uploader = nil; uploadProgress = nil; watchNotificationsEnabled = false; batteryLevel = nil; liveStatus = [:]; findingWatch = false; rssi = nil; auth = nil; secure = nil; passkeyRequested = false
            note("Disconnected\(error.map { ": \($0.localizedDescription)" } ?? "")")
            if !userDisconnected, knownName != nil {
                note("Reconnecting in 3 s…")
                Task { try? await Task.sleep(nanoseconds: 3_000_000_000); if self.state == .idle, !self.userDisconnected { self.reconnectKnown() } }
            }
        }
    }

    nonisolated func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        MainActor.assumeIsolated {
            let all = p.services ?? []
            note("Services: " + all.map { $0.uuid.uuidString }.joined(separator: ", "))
            guard all.contains(where: { $0.uuid == serviceUUID }) else { note("Garmin ML service 6A4E2800 not found"); return }
            servicesPending = all.count
            for s in all { p.discoverCharacteristics(nil, for: s) }
        }
    }

    nonisolated func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        MainActor.assumeIsolated {
            let chars = s.characteristics ?? []
            note("Service \(s.uuid.uuidString.prefix(8)): " + chars.map { "\($0.uuid.uuidString.prefix(8))[\(props($0))]" }.joined(separator: " "))
            if s.uuid == serviceUUID {
                func find(_ n: UInt16) -> CBCharacteristic? { chars.first { $0.uuid == GarminLink.uuid(n) } }
                // Gadgetbridge: first pair (281x receive, 282x send) that exists.
                for i in UInt16(0)...4 { if let rx = find(0x2810 + i), let tx = find(0x2820 + i) { rxChar = rx; txChar = tx; break } }
            }
            servicesPending -= 1
            if servicesPending == 0 {
                guard let rx = rxChar else { note("No ML characteristics found"); return }
                note("Using ML pair \(rx.uuid.uuidString.prefix(8)) / \(txChar!.uuid.uuidString.prefix(8)). ")
                p.setNotifyValue(true, for: rx)
            }
        }
    }

    private func props(_ c: CBCharacteristic) -> String {
        var r: [String] = []
        if c.properties.contains(.read) { r.append("r") }
        if c.properties.contains(.write) { r.append("w") }
        if c.properties.contains(.writeWithoutResponse) { r.append("wnr") }
        if c.properties.contains(.notify) { r.append("n") }
        return r.joined(separator: ",")
    }

    nonisolated func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor c: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            if let error { note("Enabling notifications failed (pairing declined?): \(error.localizedDescription)"); return }
            guard c === rxChar, c.isNotifying else { return }
            note("Notifications on; closing stale channels")
            write(MultiLink.closeAllRequest())
        }
    }

    nonisolated func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        if let error { MainActor.assumeIsolated { note("Read/notify error: \(error.localizedDescription)") }; return }
        guard let d = c.value, !d.isEmpty else { return }
        let bytes = [UInt8](d)
        MainActor.assumeIsolated {
            guard c === rxChar else { return }
            note("RX " + bytes.map { String(format: "%02X", $0) }.joined(separator: " "))
            if bytes[0] == MultiLink.mgmtHandle { handleManagement(bytes) }
            else if bytes[0] == serviceHandles[MultiLink.Service.realtimeHR.rawValue] {
                handleLiveHeartRate(Array(bytes.dropFirst()))
            }
            else if bytes[0] == serviceHandles[MultiLink.Service.realtimeSteps.rawValue] {
                var r = ByteReader(Array(bytes.dropFirst()))
                let steps = Int(r.u32()), goal = Int(r.u32())
                liveSteps = steps; stepGoal = goal
            }
            else if let svc = serviceHandles.first(where: { $0.value == bytes[0] })?.key {
                handleExtraLive(svc, Array(bytes.dropFirst()))
            }
            else if bytes[0] == gfdiHandle { for pkt in decoder.feedPackets(Array(bytes.dropFirst())) {
                    guard let inner = secure.map({ $0.unwrap(pkt) }) ?? pkt, let m = GFDIMessage.decode(inner) else { note("Dropped undecodable GFDI packet"); continue }
                    handle(m)
                } }
            else { note("Data on unknown handle \(bytes[0])") }
        }
    }

    nonisolated func peripheral(_ p: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
        MainActor.assumeIsolated { if error == nil, RSSI.intValue != 127 { rssi = RSSI.intValue } }
    }

    nonisolated func peripheral(_ p: CBPeripheral, didWriteValueFor c: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            if let error { note("Write failed: \(error.localizedDescription)") }
        }
    }

    nonisolated func peripheralIsReady(toSendWriteWithoutResponse p: CBPeripheral) { MainActor.assumeIsolated { flush() } }
}
