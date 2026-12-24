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
