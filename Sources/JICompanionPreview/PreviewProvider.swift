import AppKit
import QuickLookUI
import CompanionKit

/// Space-bar preview for .gpx and .fit files in Finder: the route on a plain canvas, with the key numbers.
@objc(PreviewProvider)
final class PreviewProvider: QLPreviewProvider, QLPreviewingController {
    func providePreview(for request: QLFilePreviewRequest) async throws -> QLPreviewReply {
        let url = request.fileURL
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard data.count < 40_000_000, let preview = FilePreview.make(data: data, fileExtension: url.pathExtension) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let size = CGSize(width: 720, height: 540)
        let reply = QLPreviewReply(contextSize: size, isBitmap: false) { context, _ in
            PreviewRenderer.draw(preview, in: context, size: size)
        }
        reply.title = preview.title
        return reply
    }
}
