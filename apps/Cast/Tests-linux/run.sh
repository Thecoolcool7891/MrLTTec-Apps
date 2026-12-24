#!/bin/bash
cd "$(dirname "$0")" && swiftc -swift-version 5 ../Sources/MrLTTecCast/Core.swift ../Sources/ScreenBroadcast/TSMuxer.swift main.swift -o /tmp/casttests && /tmp/casttests "$@"
