import Foundation
// Run: Tests-linux/run.sh   (checks Core.swift without an iPhone)
var bad = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "ok   \(what)" : "FAIL \(what)"); if !ok { bad += 1 } }
let a = CommandLine.arguments
check(FileAnswer.range(nil, size: 100) == nil, "no range")
func r(_ h: String) -> [Int64]? { FileAnswer.range(h, size: 1000).map { $0.ok ? [$0.start, $0.end] : [] } }
check(r("bytes=0-") == [0, 999], "open range")
check(r(" bytes=10-19") == [10, 19], "closed range")
check(r("bytes=-100") == [900, 999], "last bytes")
check(r("bytes=990-5000") == [990, 999], "range past the end is cut")
check(r("bytes=1000-") == [], "start past the end is 416")
check(r("bytes=5-2") == nil && r("bytes=abc") == nil, "nonsense is ignored")
let get = FileAnswer.reply(method: "GET", rangeHeader: "bytes=10-19", size: 1000, type: "video/mp4")
check(get.head.hasPrefix("HTTP/1.1 206") && get.head.contains("Content-Range: bytes 10-19/1000\r\n") && get.head.contains("Content-Length: 10\r\n") && get.start == 10 && get.length == 10, "206 answer")
for m in ["GET", "HEAD"] {
    let x = FileAnswer.reply(method: m, rangeHeader: nil, size: 1000, type: "video/mp4")
    check(x.head.hasPrefix("HTTP/1.1 200") && x.head.contains("Content-Type: video/mp4\r\n") && x.head.contains("Accept-Ranges: bytes\r\n") && x.head.contains("transferMode.dlna.org: Streaming\r\n")
          && x.head.contains("contentFeatures.dlna.org: DLNA.ORG_OP=01;DLNA.ORG_CI=0;DLNA.ORG_FLAGS=01700000000000000000000000000000\r\n") && x.length == (m == "GET" ? 1000 : 0), "\(m) carries the DLNA headers")
}
let didl = DlnaText.didl(url: "http://192.168.1.9:8896/clip.mp4", type: "video/mp4", title: "Mom & Dad's <trip>")
let env = DlnaText.envelope(DlnaText.avt, "SetAVTransportURI", [("CurrentURIMetaData", didl)])
check(xmlTag(env, "CurrentURIMetaData") == didl, "metadata survives escaping")
check(xmlTag(didl, "dc:title") == "Mom & Dad's <trip>", "title survives escaping")
check(Ssdp.location("HTTP/1.1 200 OK\r\nLocation: http://192.168.1.5:38400/a.xml\r\n\r\n") == "http://192.168.1.5:38400/a.xml", "LOCATION header")
check(Ssdp.location("HTTP/1.1 200 OK\r\nLOCATION: http://evil.example/a.xml\r\n") == nil, "outside addresses are ignored")
let xml = "<root><device><friendlyName>Living Room TV</friendlyName><serviceList><service><serviceType>urn:schemas-upnp-org:service:RenderingControl:1</serviceType><controlURL>/upnp/control/mingusrcr</controlURL></service><service><serviceType>urn:schemas-upnp-org:service:AVTransport:1</serviceType><controlURL>/upnp/control/mingusavtr</controlURL></service></serviceList></device></root>"
let tv = Ssdp.parse(xml, location: "http://192.168.1.5:38400/MediaServer/rendererdevicedesc.xml")
check(tv?.avt == "http://192.168.1.5:38400/upnp/control/mingusavtr" && tv?.rc == "http://192.168.1.5:38400/upnp/control/mingusrcr" && tv?.name == "Living Room TV", "Hisense description")
check(isPrivateIp("172.16.0.1") && !isPrivateIp("172.32.0.1") && !isPrivateIp("8.8.8.8") && !isPrivateIp("10.0.0"), "private addresses")
check(Clock.seconds("1:02:03.500") == 3723 && Clock.seconds("NOT_IMPLEMENTED") == 0 && Clock.hms(3723) == "01:02:03", "times")
func atom(_ k: String, _ n: Int) -> Data { var l = UInt32(n + 8).bigEndian; return Data(bytes: &l, count: 4) + Data(k.utf8) + Data(count: n) }
func layout(_ d: Data) -> Bool? { let u = URL(fileURLWithPath: NSTemporaryDirectory() + "t.mp4"); try! d.write(to: u); return Mp4.indexIsFirst(u) }
check(layout(atom("ftyp", 16) + atom("moov", 50) + atom("mdat", 500)) == true, "index first")
check(layout(atom("ftyp", 16) + atom("free", 8) + atom("mdat", 500) + atom("moov", 50)) == false, "index last")
check(layout(Data("\u{1A}not a video at all, sorry".utf8)) == nil && layout(Data()) == nil, "not an mp4")
check(DlnaText.didl(url: "http://1.2.3.4/a", type: "video/mpeg", title: "x", features: DlnaText.liveFeatures).contains("video/mpeg:DLNA.ORG_OP=00;"), "live stream is marked as not seekable")

// The live stream: take the packets apart again and compare.
var mux = TSMuxer()
var tsOk = true, sizes = true, next: [Int: UInt8] = [:]
for n in 0..<70 {
    let key = n % 30 == 0
    let au: [UInt8] = [0, 0, 0, 1, 9, 0xF0] + (0..<(n * 397 + (n < 40 ? n : 0))).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ n) }
    let pts = UInt64(90000 + n * 3000)
    let ts = mux.frame(au, pts: pts, key: key)
    if ts.count % 188 != 0 || ts.count < 89 * 188 { sizes = false }
    var pes: [UInt8] = [], pids: [Int] = []
    for p in stride(from: 0, to: ts.count, by: 188) {
        let k = Array(ts[p..<(p + 188)])
        let pid = Int(k[1] & 0x1F) << 8 | Int(k[2])
        if k[0] != 0x47 { tsOk = false }
        pids.append(pid)
        if pid == 0x1FFF { continue }
        if let e = next[pid], e != k[3] & 15 { tsOk = false }     // the counter must never skip
        next[pid] = (k[3] & 15 &+ 1) & 15
        if pid == 0x100 { pes += k[(k[3] & 0x20 != 0 ? 5 + Int(k[4]) : 4)...] }
        else {      // PAT / PMT: the checksum over a whole section comes out as 0
            let len = Int(k[6] & 0x0F) << 8 | Int(k[7])
            if TSMuxer.crc32(Array(k[5..<(8 + len)])) != 0 { tsOk = false }
        }
    }
    if key != (pids.first == 0) || pes.count < 14 || Array(pes[14...]) != au { tsOk = false; continue }
    let t = (UInt64(pes[9] & 0x0E) << 29) | (UInt64(pes[10]) << 22) | (UInt64(pes[11] & 0xFE) << 14) | (UInt64(pes[12]) << 7) | (UInt64(pes[13]) >> 1)
    if t != pts { tsOk = false }
}
check(tsOk, "live stream packets come back whole")
check(sizes, "live stream never runs slower than 4 Mbit/s")
check(WebText.address("example.com") == "https://example.com" && WebText.address(" http://a.co/x?y=1 ") == "http://a.co/x?y=1" && WebText.address("192.168.1.9:80/a") == "http://192.168.1.9:80/a", "website addresses")
check(["", "hello", "two words.com", "javascript://a.b", "file:///etc/x", "ftp://a.com"].allSatisfy { WebText.address($0) == nil }, "not websites")
func ev(_ e: [[String: Any]]) -> [String] { e.map { "\($0["type"]!):\($0["windowsVirtualKeyCode"] ?? $0["text"] ?? "")" } }
check(ev(WebText.typed("a1!")) == ["rawKeyDown:65", "char:a", "keyUp:65", "rawKeyDown:49", "char:1", "keyUp:49", "char:!"], "typing on the TV")
check(ev(WebText.typed("\n")) == ["rawKeyDown:13", "char:\r", "keyUp:13"] && ev(WebText.typed("é")) == ["char:é"], "enter and accents")
check(ev(WebText.press(WebText.left)) == ["rawKeyDown:37"] && ev(WebText.release(WebText.w)) == ["keyUp:87"], "held keys")
let tabs = "[{\"type\":\"page\",\"url\":\"http://x\",\"webSocketDebuggerUrl\":\"ws://localhost:9222/devtools/page/A\"},{\"type\":\"page\",\"url\":\"http://busy\"},{\"type\":\"page\",\"url\":\"https://www.youtube.com/tv\",\"webSocketDebuggerUrl\":\"ws://h/devtools/page/B\"}]"
check(WebText.sockets(tabs, ip: "10.0.0.2") == ["ws://10.0.0.2:9222/devtools/page/B", "ws://10.0.0.2:9222/devtools/page/A"] && WebText.sockets("oops", ip: "1").isEmpty, "finds the TV's pages, YouTube first")
let pcState = #"{"phase":"on","title":"My clip \u00e9","target":"Pretend TV","message":"","volume":0.35,"position":0.9729747,"duration":30,"playing":true,"ended":false}"#
let ps = try? JSONDecoder().decode(PCText.State.self, from: Data(pcState.utf8))
check(ps?.phase == "on" && ps?.title == "My clip é" && ps?.duration == 30 && ps?.playing == true, "reads what the PC app says")
check(PCText.hello(Data(#"{"app":"MrLTTec Cast PC","id":"ab","name":"DEN","version":"1.0.0","paired":false}"#.utf8))?.name == "DEN" && PCText.hello(Data(#"{"app":"x","id":"a","name":"b","paired":true}"#.utf8)) == nil, "only the PC app counts as a PC")
check(PCText.url("192.168.1.5", "/video", [("ext", "mp4"), ("title", "a+b & c?é")])?.absoluteString == "http://192.168.1.5:8895/video?ext=mp4&title=a%2Bb%20%26%20c%3F%C3%A9" && PCText.url("8.8.8.8", "/state") == nil, "PC addresses, home network only")
check(PCText.code("123 456") == "123456" && PCText.code("12345") == nil && PCText.code("") == nil, "pairing codes")
if a.count > 1 && a[1] == "js" {
    let js = ["where": WebText.whereJs, "pointer": WebText.pointerJs(x: 100, y: 120), "scroll": WebText.scrollJs(x: 100, y: 120, dx: 0, dy: 150), "sametab": WebText.sameTabJs(x: 100, y: 120)]
    let keys = WebText.typed("a1! é\n") + WebText.press(WebText.w) + WebText.press(WebText.w, again: true) + WebText.release(WebText.w) + WebText.press(WebText.left) + WebText.release(WebText.left) + WebText.press(WebText.delete)
    print("JS " + String(decoding: try! JSONSerialization.data(withJSONObject: ["js": js, "keys": keys]), as: UTF8.self))
}
if a.count > 2, let x = try? String(contentsOfFile: a[1], encoding: .utf8) { print("REAL TV:", Ssdp.parse(x, location: a[2]) as Any) }
print(bad == 0 ? "ALL PASSED" : "\(bad) FAILED"); exit(bad == 0 ? 0 : 1)
