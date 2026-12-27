import Foundation
import Network

struct Reply {
    let status: Int
    let mime: String
    let bytes: Data
    var cookie: String?
    var socketOrigin: String?
    init(_ fields: [String: Any], _ status: Int = 200, cookie: String? = nil) {
        self.status = status
        self.mime = "application/json; charset=utf-8"
        self.bytes = (try? JSONSerialization.data(withJSONObject: fields)) ?? Data("{}".utf8)
        self.cookie = cookie
    }
    init(asset: Data, mime: String) {
        self.status = 200
        self.mime = mime
        self.bytes = asset
    }
    var encoded: Data {
        let headers = [
            "HTTP/1.1 \(status) \(status == 200 ? "OK" : "Error")",
            "Content-Type: \(mime)", "Content-Length: \(bytes.count)",
            "Cache-Control: no-store", "Referrer-Policy: no-referrer",
            "X-Content-Type-Options: nosniff", "X-Frame-Options: DENY",
            "Content-Security-Policy: default-src 'self'; \(socketOrigin.map { "connect-src 'self' " + $0 + "; " } ?? "")frame-ancestors 'none'; base-uri 'none'; form-action 'none'; object-src 'none'",
            "Connection: close"
        ] + (cookie.map { ["Set-Cookie: " + $0] } ?? [])
        return Data((headers.joined(separator:"\r\n") + "\r\n\r\n").utf8) + bytes
    }
}
struct Request {
    let method: String
    let path: String
    let headers: [String:String]
    let body: Data
    var host: String { headers["host"]?.lowercased() ?? "" }
    var local: Bool { host == "127.0.0.1:\(Server.port)" }
    var cookieName: String { local ? "pm-local" : "pm-lan" }
    var key: String {
        let prefix = cookieName + "="
        for item in (headers["cookie"] ?? "").components(separatedBy: ";") {
            let value = item.trimmingCharacters(in:.whitespaces)
            if value.hasPrefix(prefix) { return String(value.dropFirst(prefix.count)) }
        }
        return ""
    }
    var sameOrigin: Bool {
        headers["origin"] == "http://" + host &&
        headers["content-type"]?.lowercased() == "application/json" && headers["x-pocketmac"] == "1"
    }
    enum Invalid: Error { case malformed }
    static func parse(_ data: Data) throws -> Request? {
        guard let split = data.range(of: Data("\r\n\r\n".utf8)) else {
            if data.count > 8192 { throw Invalid.malformed }
            return nil
        }
        guard split.lowerBound <= 8192, let raw = String(data:data[..<split.lowerBound],encoding:.utf8) else { throw Invalid.malformed }
        let lines = raw.components(separatedBy:"\r\n")
        let first = lines[0].split(separator:" ")
        guard first.count == 3, first[2] == "HTTP/1.1" || first[2] == "HTTP/1.0" else { throw Invalid.malformed }
        var h = [String:String]()
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of:":") else { throw Invalid.malformed }
            let name = line[..<colon].lowercased()
            guard h[name] == nil, !name.contains(" "), !name.contains("\t") else { throw Invalid.malformed }
            h[name] = String(line[line.index(after:colon)...]).trimmingCharacters(in:.whitespaces)
        }
        guard h["transfer-encoding"] == nil, let count = Int(h["content-length"] ?? "0"), (0...65536).contains(count) else { throw Invalid.malformed }
        let bytes = data[split.upperBound...]
        if bytes.count < count { return nil }
        guard bytes.count == count else { throw Invalid.malformed }
        return Request(method:String(first[0]),path:String(first[1]),headers:h,body:Data(bytes))
    }
}

final class Server {
    static let port: UInt16 = 48763
    static let lanPort: UInt16 = 48764
    private var listener: NWListener?
    private var clients = [UUID:NWConnection]()
    var route: ((Request, String) -> Reply)?
    var status: ((Bool,String) -> Void)?
    func stop() {
        listener?.cancel()
        listener = nil
        for c in clients.values { c.cancel() }
        clients.removeAll()
    }
    func start(lan: LAN? = nil, port: UInt16? = nil) throws {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host:NWEndpoint.Host(lan?.address ?? "127.0.0.1"),port:NWEndpoint.Port(rawValue:port ?? (lan == nil ? Self.port : Self.lanPort))!)
        let l = try NWListener(using:params)
        listener = l
        l.stateUpdateHandler = { [weak self, weak l] state in
            guard let l, self?.listener === l else { return }
            switch state {
            case .ready: self?.status?(true,"本机服务已就绪")
            case .waiting(let error), .failed(let error): self?.status?(false,error.localizedDescription)
            default: break
            }
        }
        l.newConnectionHandler = { [weak self, weak l] c in
            guard let self, let l, self.listener === l, lan?.accepts(c.endpoint) ?? true else {
                c.cancel()
                return
            }
            self.accept(c)
        }
        l.start(queue:.main)
    }
    private func accept(_ c: NWConnection) {
        guard clients.count < 24 else { c.cancel(); return }
        let id = UUID()
        clients[id] = c
        c.start(queue:.main)
        DispatchQueue.main.asyncAfter(deadline:.now()+10) { [weak self] in self?.clients.removeValue(forKey:id)?.cancel() }
        read(id,Data())
    }
    private func read(_ id: UUID, _ buffer: Data) {
        clients[id]?.receive(minimumIncompleteLength:1,maximumLength:16384) { [weak self] bytes,_,done,error in
            guard let self, let c = self.clients[id] else { return }
            var data = buffer
            if let bytes { data.append(bytes) }
            var reply = Reply(["error":"请求格式错误"],400)
            do {
                if let req = try Request.parse(data) {
                    if let route = self.route, case let .hostPort(peer,_) = c.endpoint {
                        let source: String
                        if case let .ipv4(ip) = peer {
                            source = ip.rawValue.map {String($0)}.joined(separator:".")
                        } else {
                            source = String(describing:peer)
                        }
                        reply = route(req, source)
                    }
                } else if !done && error == nil {
                    self.read(id,data)
                    return
                }
            } catch {}
            c.send(content:reply.encoded,completion:.contentProcessed { [weak self] _ in
                self?.clients.removeValue(forKey:id)?.cancel()
            })
        }
    }
}
