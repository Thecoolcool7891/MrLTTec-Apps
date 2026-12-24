# MrLTTec Cast

Sends videos from an iPhone to TVs on the same Wi-Fi over DLNA, for TVs without AirPlay.

Build (WSL): `xtool dev build -c release --ipa` makes `xtool/MrLTTecCast.ipa` (unsigned).
Check the core code without an iPhone: `bash Tests-linux/run.sh`

- `Core.swift`: TV descriptions, DLNA text, Range answers, MP4 layout check (tested on Linux)
- `Dlna.swift`: play/seek/volume commands and finding TVs
- `MediaServer.swift`: the web server the TV pulls the video from
- `VideoPrep.swift`: moves the MP4 index to the front, or converts to 1080p H.264
- `publish.sh "What's new"`: builds, uploads and adds the new version to the Flare source
- `CastModel.swift`: app state; `App.swift`, `TVScreen.swift`: screens

Live screen mirror: `Sources/ScreenBroadcast` is a ReplayKit extension that serves the screen as an endless H.264 / MPEG-TS video on port 8899. `Mirror.swift` tells the TV to play it over DLNA. It doesn't use the TV's browser.

Open website on TV (Hisense / Sharp VIDAA only): `TVBrowser.swift` opens YouTube over DIAL, which brings the TV's Chrome 49 to the front, then drives it through its debug port (9222). `WebScreen.swift` is the trackpad. The pointer is drawn on the page, and scrolling is JavaScript because that browser has no wheel command.
