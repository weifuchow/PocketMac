import Foundation

// Data only. Keep application identity, action capabilities and input guards
// inside the signed host. A malformed update never replaces the last good set.
struct WindowProfile:Codable,Equatable {
    enum Trigger:String,Codable { case hoverLeft,toggleLeft,viewOnly }
    let trigger:Trigger
    let x:Double
    var y:Double?
    var yFraction:Double?
    let width,wideWidth,compactUntil,topicsTop,topicsFraction,maxScale:Double
    let openMs,closeMs:Int
    static let chat=Self(trigger:.toggleLeft,x:102,y:23,width:260,wideWidth:306,
        compactUntil:700,topicsTop:284,topicsFraction:0.265,maxScale:1.55,openMs:300,closeMs:280)
    static let anti=Self(trigger:.toggleLeft,x:102,y:20,width:192,wideWidth:192,
        compactUntil:700,topicsTop:160,topicsFraction:0.18,maxScale:2.15,openMs:470,closeMs:470)
    func valid(for kind:ChatApp)->Bool {
        guard (130...480).contains(width),(130...480).contains(wideWidth),
              (320...2500).contains(compactUntil),(0...600).contains(topicsTop),
              (0...0.6).contains(topicsFraction),(1...3).contains(maxScale),
              (150...1500).contains(openMs),(150...1500).contains(closeMs) else {return false}
        switch trigger {
        case .viewOnly:return true
        case .hoverLeft:return kind == .chatGPT && (0.5...12).contains(x) && (0.1...0.9).contains(yFraction ?? 0)
        case .toggleLeft:
            // No client-supplied coordinates. These bands exclude the window
            // controls, back arrow and new conversation button in each app.
            switch kind {
            case .chatGPT:return (94...108).contains(x) && (16...28).contains(y ?? 0)
            case .antigravity:return (94...110).contains(x) && (14...26).contains(y ?? 0)
            }
        }
    }
    var client:Message {
        var payload:Message=["width":width,"wideWidth":wideWidth,"compactUntil":compactUntil,"maxScale":maxScale,
         "topicsTop":topicsTop,"topicsFraction":topicsFraction,"openMs":openMs,"closeMs":closeMs,
         "trigger":trigger.rawValue]
        if trigger == .toggleLeft,let y {payload["buttonX"]=x;payload["buttonY"]=y}
        return payload
    }
}

struct WindowProfiles:Equatable {
    let version:Int
    let apps:[String:WindowProfile]
    var reconnectMinutes=30
    var stream=StreamPolicy()
    var base=RenderRule()
    var overrides=[String:RenderRule]()
    func render(for bundle:String?)->RenderRule {bundle.flatMap{overrides[$0]} ?? base}
    static let defaults=Self(version:1,apps:["ChatGPT":.chat,"Antigravity":.anti])
    subscript(_ kind:ChatApp)->WindowProfile {apps[kind.rawValue] ?? (kind == .chatGPT ? .chat:.anti)}
    static func decode(_ data:Data)->Self? {
        struct Header:Decodable {let version:Int;let reconnectMinutes:Int?;let apps:[String:WindowProfile]}
        guard data.count<=16384,let header=try? JSONDecoder().decode(Header.self,from:data),
              header.version==1,header.apps.count==ChatApp.allCases.count,
              ChatApp.allCases.allSatisfy({header.apps[$0.rawValue]?.valid(for:$0)==true}),
              let root=(try? JSONSerialization.jsonObject(with:data)) as? [String:Any],
              root.keys.allSatisfy({["version","apps","defaults","overrides","reconnectMinutes","stream"].contains($0)}),
              let stream=StreamPolicy.decode(root["stream"] ?? [:]),
              !(root["reconnectMinutes"] is NSNull),(1...30).contains(header.reconnectMinutes ?? 30),
              let common=(root["defaults"] ?? [:]) as? [String:Any],
              let base=RenderRule().applying(common),base.editorZones.isEmpty,
              let patches=(root["overrides"] ?? [:]) as? [String:[String:Any]] else {return nil}
        var config=Self(version:header.version,apps:header.apps,reconnectMinutes:header.reconnectMinutes ?? 30,stream:stream,base:base)
        for (bundle,patch) in patches {
            guard !bundle.isEmpty,bundle.utf8.count<=200,
                  bundle.utf8.allSatisfy({(48...57).contains($0) || (65...90).contains($0) ||
                      (97...122).contains($0) || [45,46,95].contains($0)}),
                  let rule=base.applying(patch) else {return nil}
            config.overrides[bundle]=rule
        }
        return config
    }
}

struct ProfileStore {
    let url:URL
    private(set) var active=WindowProfiles.defaults
    private(set) var status="内置配置"
    private var previous:Data?
    private var revision=0
    init(url:URL=Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("WindowProfiles.json")) {
        self.url=url
    }
    mutating func poll()->Bool {
        guard FileManager.default.fileExists(atPath:url.path) else {
            if previous != nil {status="配置缺失，保留上次设置";previous=nil}
            return false
        }
        guard let values=try? url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]),
              values.isRegularFile==true,values.isSymbolicLink==false,(values.fileSize ?? 16385)<=16384,
              let bytes=try? Data(contentsOf:url) else {
            status="无法读取，保留上次设置";previous=nil;return false
        }
        guard previous != bytes else {return false}
        previous=bytes
        guard let next=WindowProfiles.decode(bytes) else {status="配置无效，保留上次设置";return false}
        revision+=1
        status="已加载 · 第"+String(revision)+"版"
        guard active != next else {return false}
        active=next
        return true
    }
}
