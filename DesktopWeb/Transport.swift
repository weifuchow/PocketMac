import Foundation
import Network

typealias Message = [String:Any]
typealias WS = NWProtocolWebSocket

final class Browser {
    let connection: NWConnection
    let address: String
    let local: Bool
    let id = UUID()
    var regions = false
    var patches = false
    var scrollCopy = false
    var received = 0
    var last = ProcessInfo.processInfo.systemUptime
    var bucket = ProcessInfo.processInfo.systemUptime
    init(_ c:NWConnection, _ address:String, _ local:Bool) {
        self.connection = c; self.address = address; self.local = local
    }
    func send(_ obj:Message) {
        if let data = try? JSONSerialization.data(withJSONObject:obj) { send(data, .text) }
    }
    func send(_ data:Data,_ op:WS.Opcode) {
        let meta = WS.Metadata(opcode:op)
        let ctx = NWConnection.ContentContext(identifier:"web",metadata:[meta])
        connection.send(content:data,contentContext:ctx,isComplete:true,completion:.contentProcessed { [weak self] error in
            if error != nil { self?.connection.cancel() }
        })
    }
}

// The HTTP site serves static files only. No control endpoint, frame or secret is in a URL.
final class Site {
    static let localPort:UInt16 = 48765
    static let lanPort:UInt16 = 48766
    var socketPort:UInt16 { lan == nil ? 48767 : 48768 }
    let lan:LAN?
    let http = Server()
    let authority:String
    let address:String
    var link:String { "http://" + authority }
    private var listener:NWListener?
    private var peers = [UUID:Browser]()
    var onMessage: ((Browser, Message)->Void)?
    var onClose: ((Browser)->Void)?
    var onStatus: ((String)->Void)?
    init(_ lan:LAN?) {
        self.lan = lan
        let ip = lan?.address ?? "127.0.0.1"
        address = ip
        authority = ip + ":" + String(lan == nil ? Self.localPort : Self.lanPort)
    }
    func start() throws {
        var assets = [String:Reply]()
        for (path,file,mime) in [("/","index.html","text/html"),("/pocketmac.png","pocketmac.png","image/png"),("/web.css","web.css","text/css"),("/web.js","web.js","text/javascript"),("/touch.js","touch.js","text/javascript"),("/keyboard.js","keyboard.js","text/javascript")] {
            guard let url = Bundle.main.url(forResource:file,withExtension:nil) else { throw CocoaError(.fileNoSuchFile) }
            var item = Reply(asset:try Data(contentsOf:url),mime:mime.hasPrefix("text/") ? mime+"; charset=utf-8" : mime)
            item.socketOrigin = "ws://" + address + ":" + String(socketPort)
            assets[path] = item
        }
        http.route = { [weak self] request,source in
            guard let self, self.allows(source), request.method == "GET", request.host == self.authority,
                  let item = assets[request.path] else { return Reply([:],404) }
            return item
        }
        http.status = { [weak self] ok, msg in if !ok { self?.onStatus?(msg) } }
        try http.start(lan:lan,port:lan == nil ? Self.localPort : Self.lanPort)
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let params = NWParameters(tls:nil,tcp:tcp)
        let opts = WS.Options()
        opts.autoReplyPing = true
        opts.maximumMessageSize = 16384
        let origin = link
        opts.setClientRequestHandler(.main) { protocols,headers in
            let origins = headers.filter { $0.name.lowercased() == "origin" }.map { $0.value }
            guard origins == [origin],protocols == ["pocketmac.v1"] else {
                return WS.Response(status:.reject,subprotocol:nil)
            }
            return WS.Response(status:.accept,subprotocol:"pocketmac.v1")
        }
        params.defaultProtocolStack.applicationProtocols.insert(opts,at:0)
        params.requiredLocalEndpoint = .hostPort(host:NWEndpoint.Host(address),port:NWEndpoint.Port(rawValue:socketPort)!)
        let service = try NWListener(using:params)
        listener = service
        service.stateUpdateHandler = { [weak self] state in
            if case let .failed(error) = state { self?.onStatus?(error.localizedDescription) }
            if case let .waiting(error) = state { self?.onStatus?(error.localizedDescription) }
        }
        service.newConnectionHandler = { [weak self] c in
            guard let self, self.peers.count < 10, case let .hostPort(.ipv4(ip),_) = c.endpoint else { c.cancel();return }
            let source = ip.rawValue.map {String($0)}.joined(separator:".")
            guard self.allows(source) else { c.cancel();return }
            let peer = Browser(c,source,self.lan == nil)
            self.peers[peer.id] = peer
            c.stateUpdateHandler = { [weak self, weak peer] state in
                guard let self, let peer else { return }
                switch state {
                case .ready: self.read(peer)
                case .failed, .cancelled:
                    if self.peers.removeValue(forKey:peer.id) != nil { self.onClose?(peer) }
                default:break
                }
            }
            c.start(queue:.main)
        }
        service.start(queue:.main)
    }
    private func allows(_ source:String)->Bool { lan?.contains(source) ?? (source == "127.0.0.1") }
    func expire(_ now:TimeInterval) {
        for peer in peers.values where now - peer.last > 25 { peer.connection.cancel() }
    }
    private func read(_ peer:Browser) {
        peer.connection.receiveMessage { [weak self,weak peer] data,context,_,err in
            guard let self,let peer else { return }
            guard err == nil, let metadata = context?.protocolMetadata(definition:WS.definition) as? WS.Metadata,
                  metadata.opcode != .close else { peer.connection.cancel();return }
            let now = ProcessInfo.processInfo.systemUptime
            if now-peer.bucket > 1 { peer.received = 0;peer.bucket = now }
            peer.received += 1
            guard peer.received < 400 else { peer.connection.cancel(); return }
            if metadata.opcode == .text,let data, data.count <= 16384,
               let obj = (try? JSONSerialization.jsonObject(with:data)) as? Message {
                peer.last = now
                self.onMessage?(peer,obj)
            }
            self.read(peer)
        }
    }
    func stop() {
        http.stop(); listener?.cancel(); listener = nil
        for p in peers.values { p.connection.cancel() }
        peers.removeAll()
    }
}
