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
let yt = "[{\"type\":\"other\",\"url\":\"x\",\"webSocketDebuggerUrl\":\"ws://h/1\"},{\"type\":\"page\",\"url\":\"https://www.youtube.com/tv?x\",\"webSocketDebuggerUrl\":\"ws://localhost:9222/devtools/page/AB\"}]"
check(DebugPort.pick(yt, ip: "192.168.1.5") == .page("ws://192.168.1.5:9222/devtools/page/AB"), "finds the YouTube page")
check(DebugPort.pick("[{\"type\":\"page\",\"url\":\"https://www.youtube.com/tv\"}]", ip: "1") == .busy, "page already controlled")
check(DebugPort.pick("[]", ip: "1") == .closed && DebugPort.pick("oops", ip: "1") == .closed, "no page")
check(DebugPort.isAnswer("{\"id\":1,\"result\":{}}") && !DebugPort.isAnswer("{\"method\":\"x\"}"), "browser answers")
check(((try? JSONSerialization.jsonObject(with: Data(DebugPort.navigate("http://1.2.3.4:8899/ab/tv").utf8))) as? [String: Any])?["method"] as? String == "Page.navigate", "navigate command is valid JSON")
if a.count > 2, let x = try? String(contentsOfFile: a[1], encoding: .utf8) { print("REAL TV:", Ssdp.parse(x, location: a[2]) as Any) }
print(bad == 0 ? "ALL PASSED" : "\(bad) FAILED"); exit(bad == 0 ? 0 : 1)
