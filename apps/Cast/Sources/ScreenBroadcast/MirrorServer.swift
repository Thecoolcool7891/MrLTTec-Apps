import CoreImage
import Foundation
import ImageIO
import Network

/// Shows the phone's screen to the TV's browser:
///   /<token>/tv         the page the TV opens
///   /<token>/frame.jpg  the next new picture (waits for one)
///   /status, /stop      for the app on this phone only
/// The token is random for every broadcast, so others on the Wi-Fi can't open the screen by guessing the address.
final class MirrorServer {
    static let port: UInt16 = 8899
    var onStop: (() -> Void)?

    private let q = DispatchQueue(label: "mrl.mirror", qos: .userInteractive)
    private let jpegQ = DispatchQueue(label: "mrl.mirror.jpeg", qos: .userInteractive)
    private let token = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    private let ci = CIContext(options: [.cacheIntermediates: false])
    private var listener: NWListener?

    // Everything below is only touched on q.
    private var frame: (buffer: CVPixelBuffer, turn: CGImagePropertyOrientation)?
    private var frameNo = 0
    private var sentNo = 0
    private var jpeg: Data?
    private var encoding = false
    private var waiting: [Int: NWConnection] = [:]
    private var nextId = 0
    private var served = 0
    private var lastAsk = Date.distantPast

    func start() { q.async { self.listen(triesLeft: 10) } }

    /// A broadcast started right after another can find the port still closing, so it tries for a few seconds.
    private func listen(triesLeft: Int) {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let params = NWParameters(tls: nil, tcp: tcp)
        params.allowLocalEndpointReuse = true
        guard let l = try? NWListener(using: params, on: NWEndpoint.Port(rawValue: Self.port)!) else { return }
        listener = l
        l.newConnectionHandler = { [weak self] c in
            guard let self else { c.cancel(); return }
            c.stateUpdateHandler = { s in if case .failed = s { c.cancel() } }
            c.start(queue: self.q)
            self.read(c, Data())
        }
        l.stateUpdateHandler = { [weak self] s in
            guard case .failed = s, let self, triesLeft > 0 else { return }
            l.cancel()
            self.q.asyncAfter(deadline: .now() + 0.5) { if self.listener === l { self.listen(triesLeft: triesLeft - 1) } }
        }
        l.start(queue: q)
    }

    func stop() {
        q.sync {
            listener?.cancel()
            listener = nil
            for c in waiting.values { c.cancel() }
            waiting = [:]
            frame = nil
        }
    }

    func newFrame(_ b: CVPixelBuffer, _ turn: CGImagePropertyOrientation) {
        q.async {
            self.frame = (b, turn)
            self.frameNo += 1
            self.flush()
        }
    }

    // MARK: Pictures

    /// Makes one picture of the newest frame and gives it to everyone waiting.
    private func flush() {
        guard !encoding, !waiting.isEmpty, frameNo > sentNo, let f = frame else { return }
        encoding = true
        let no = frameNo
        jpegQ.async {
            let img = CIImage(cvPixelBuffer: f.buffer).oriented(f.turn)
            let d = CGColorSpace(name: CGColorSpace.sRGB).flatMap {
                self.ci.jpegRepresentation(of: img, colorSpace: $0, options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.5])
            }
            self.q.async {
                self.encoding = false
                self.sentNo = no
                if let d { self.jpeg = d; self.giveAll(d) }
                self.flush()
            }
        }
    }

    private func giveAll(_ d: Data) {
        let all = waiting
        waiting = [:]
        for c in all.values { served += 1; reply(c, "200 OK", "image/jpeg", d) }
    }

    private func askFrame(_ c: NWConnection) {
        lastAsk = Date()
        nextId += 1
        let id = nextId
        waiting[id] = c
        flush()
        // A still screen makes no new frames: send the last one again so the TV knows it's alive.
        q.asyncAfter(deadline: .now() + 1) {
            guard let c = self.waiting[id] else { return }
            if let j = self.jpeg {
                self.waiting[id] = nil
                self.served += 1
                self.reply(c, "200 OK", "image/jpeg", j)
            } else if !self.encoding {
                self.waiting[id] = nil
                self.reply(c, "503 Service Unavailable", "text/plain", Data())
            }
        }
    }

    // MARK: HTTP

    private func read(_ c: NWConnection, _ buf: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, done, err in
            guard let self else { c.cancel(); return }
            var b = buf
            if let data { b.append(data) }
            if let r = b.range(of: Data("\r\n\r\n".utf8)) {
                self.route(c, String(decoding: b[..<r.lowerBound], as: UTF8.self))
            } else if done || err != nil || b.count > 32768 {
                c.cancel()
            } else {
                self.read(c, b)
            }
        }
    }

    private func route(_ c: NWConnection, _ head: String) {
        let parts = head.prefix(2048).split(separator: " ", maxSplits: 2)
        let path = parts.count > 1 ? String(parts[1].split(separator: "?").first ?? "") : ""
        switch path {
        case "/status" where Self.isThisPhone(c):
            let watching = Date().timeIntervalSince(lastAsk) < 4
            reply(c, "200 OK", "application/json", Data("{\"token\":\"\(token)\",\"served\":\(served),\"watching\":\(watching)}".utf8))
        case "/stop" where Self.isThisPhone(c):
            reply(c, "200 OK", "text/plain", Data("ok".utf8))
            q.asyncAfter(deadline: .now() + 0.2) { self.onStop?() }
        case "/\(token)/tv":
            reply(c, "200 OK", "text/html; charset=utf-8", Data(Self.page.utf8))
        case "/\(token)/frame.jpg":
            askFrame(c)
        default:
            reply(c, "404 Not Found", "text/plain", Data())
        }
    }

    /// Answers and keeps the connection open for the next request, which saves time on every frame.
    private func reply(_ c: NWConnection, _ status: String, _ type: String, _ body: Data) {
        let h = "HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\nConnection: keep-alive\r\n\r\n"
        c.send(content: Data(h.utf8) + body, completion: .contentProcessed { [weak self] e in
            guard e == nil, let self else { c.cancel(); return }
            self.read(c, Data())
        })
    }

    private static func isThisPhone(_ c: NWConnection) -> Bool {
        guard case .hostPort(let host, _) = c.endpoint else { return false }
        switch host {
        case .ipv4(let a): return a.isLoopback
        case .ipv6(let a): return a.isLoopback || a.asIPv4?.isLoopback == true
        default: return false
        }
    }

    /// Plain old JavaScript: the TV's browser is Chrome 49. It asks for the next picture only once it has drawn this one.
    static let page = """
    <!doctype html><html><head><meta charset="utf-8"><title>iPhone screen</title>
    <style>html,body{margin:0;width:100%;height:100%;background:#000;overflow:hidden}
    img{position:absolute;left:0;top:0;width:100%;height:100%;object-fit:contain}</style></head>
    <body><img id="s"><script>
    var s=document.getElementById('s'),n=0,last=Date.now();
    function next(){last=Date.now();s.src='frame.jpg?'+(++n)}
    s.onload=next;
    s.onerror=function(){last=Date.now();setTimeout(next,700)};
    setInterval(function(){if(Date.now()-last>6000)next()},2000);
    next();
    </script></body></html>
    """
}
