import Foundation

// In-memory grants for this Mac session. No capability in HTTP requests,
// directory listings, cookies, diagnostics, or the public WebSocket handshake.
struct DirectAccess {
    private(set) var enabled:Bool
    private var invitation=""
    private var expiry:TimeInterval=0
    private var known=[String]()
    init(enabled:Bool=true) {self.enabled=enabled}
    private static func fresh()->String {UUID().uuidString+UUID().uuidString}
    mutating func reset(enabled:Bool) {self=Self(enabled:enabled)}
    mutating func invite(now:TimeInterval)->String? {
        guard enabled else {return nil}
        expiry=now+180
        invitation=Self.fresh()
        return invitation
    }
    mutating func register()->String? {
        guard enabled else {return nil}
        if known.count>=16 {known.removeFirst()}
        let key=Self.fresh()
        known.append(key)
        return key
    }
    mutating func admit(_ value:String?,now:TimeInterval)->String? {
        guard enabled,let value,value.utf8.count==72 else {return nil}
        if known.contains(value) {return value}
        guard now<expiry,value==invitation else {return nil}
        invitation=""
        return register()
    }
}
