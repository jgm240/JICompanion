# Notices

JICompanion, licensed under the GNU Affero General Public License, version 3 or later (see [LICENSE](LICENSE)).

## Credits

- **[Gadgetbridge](https://codeberg.org/Freeyourgadget/Gadgetbridge)** (AGPL-3.0), © the Gadgetbridge contributors. The Garmin protocol handling here (framing, handshake, messages, file transfer, weather, notifications, protobuf services) follows Gadgetbridge's implementation, rewritten in Swift.
- **[garmin-proto-lab](https://github.com/seofernando25/garmin-proto-lab)** by seofernando25: protocol research used for the layout of the authentication messages (5101–5111) and the secure session. That repository published no licence when this was written; no files from it are included here.
- **[garmin-ble](https://github.com/gwerneckp/garmin-ble)** (AGPL-3.0): consulted as a protocol reference.
- **XXTEA** is the public algorithm by David Wheeler and Roger Needham.

## Weather data

[Weather data by Open-Meteo.com](https://open-meteo.com/), licensed [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). The values are rounded and converted before they are sent to the watch. Open-Meteo's free API is for non-commercial use only: anyone using this commercially needs their own plan.

## Trademarks

Garmin is a trademark of Garmin Ltd. or its subsidiaries. Apple, Mac, macOS and Siri are trademarks of Apple Inc. Other names belong to their owners. They are used here only to say what this software works with. No Garmin or Apple code, logos or artwork are included, and no Garmin keys or firmware.

## Interoperability

The protocol support exists so that owners can use their own watch with their own computer. Pairing uses the code the watch displays; nothing here gets around the watch's consent. Laws on reverse engineering differ by country.
