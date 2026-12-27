import Foundation

// The compatibility stream carries an entire desktop. Motion settings never
// change the logical display, the capture permissions or the crop mode.
struct StreamPolicy:Codable,Equatable {
    var maxFPS=30
    var motionSide=1920
    var motionQuality=0.81
    var fastHalfScale=true
    var motionMs=180
    var refineMs=240
    var resumePreview=true
    var phoneScreenWidth=540
    var phoneFPS=60
    var phonePatches=true
    var phoneScroll=true
    // Only compact independent displays qualify. Respect a low-bandwidth
    // preset and reduce work before a slow client accumulates latency.
    func cadence(phone:Bool,pixels:Int,tier:Int)->Int {
        guard phone,maxFPS==30,pixels>0,pixels<=2_600_000 else {return maxFPS}
        return min(phoneFPS,tier==0 ? 60 : (tier==1 ? 30:24))
    }
    var adaptive=true
    var slowAckMs=85
    var slowSide=1440
    static func decode(_ raw:Any)->Self? {
        guard let patch=raw as? [String:Any],
              var fields=(try? JSONSerialization.jsonObject(with:JSONEncoder().encode(Self()))) as? [String:Any],
              patch.keys.allSatisfy({fields[$0] != nil}) else {return nil}
        fields.merge(patch){_,v in v}
        guard let bytes=try? JSONSerialization.data(withJSONObject:fields),
              let p=try? JSONDecoder().decode(Self.self,from:bytes),
              (15...30).contains(p.maxFPS),(1440...2880).contains(p.motionSide),
              (0.68...0.88).contains(p.motionQuality),(0...600).contains(p.motionMs),
              (15...60).contains(p.phoneFPS),(540...1100).contains(p.phoneScreenWidth),(50...250).contains(p.slowAckMs),
              (1080...1920).contains(p.slowSide),(120...900).contains(p.refineMs) else {return nil}
        return p
    }
}

// Real send-to-paint ACK delay includes the network, decoding and the
// browser's animation frame. Count only consecutive painted motion samples.
// Fast downgrade, slower recovery. Never degrade the still image.
struct DeliveryBudget {
    private(set) var level=0
    private var slow=0, good=0
    private var last:TimeInterval?
    mutating func sample(sent:TimeInterval,now:TimeInterval,policy:StreamPolicy) {
        guard policy.adaptive,now>=sent else {self=Self();return}
        if let last,now-last>1.5 {self=Self()}
        last=now
        let elapsed=(now-sent)*1000
        slow=elapsed>=Double(policy.slowAckMs) ? slow+1 : 0
        good=elapsed<=Double(policy.slowAckMs)*0.72 ? good+1 : 0
        if slow>=3 {level=min(2,level+1);slow=0}
        if good>=12 {level=max(0,level-1);good=0}
    }
    func tier(at now:TimeInterval)->Int {
        guard let last,now-last<=1.5 else {return 0}
        return level
    }
    static func limit(_ settings:(CGFloat,Double),tier:Int,policy:StreamPolicy)->(CGFloat,Double) {
        guard policy.adaptive,tier>0 else {return settings}
        let cap=tier==1 ? min(1920,policy.motionSide) : min(policy.motionSide,policy.slowSide)
        return (min(settings.0,CGFloat(cap)),min(settings.1,tier==1 ? 0.77:0.71))
    }
}

// Source samples overwrite one pending slot. An encoder completion does not
// release the slot until the transport on main has accounted for the frame.
struct FramePacer {
    enum Job {case motion,still,preview}
    static func resume(mode:String,region:Bool,policy:StreamPolicy)->Job {
        mode=="auto" && !region && policy.resumePreview ? .preview : .still
    }
    mutating func newSample(){
        // The source buffer has already been replaced with the latest one.
        if pending != .preview {pending = .motion}
    }
    enum Step:Equatable {case idle,wait(TimeInterval),encode(Job)}
    mutating func encodingFailed(_ job:Job) {
        // A static screen may never send a second capture. Fall back only
        // once and never replace a newer pending motion frame.
        if job == .preview && pending == nil {pending = .still}
    }
    var pending:Job?
    var busy=false
    var full=false
    private(set) var next:TimeInterval=0
    mutating func reset() {
        // Do not clear busy while the previous image still belongs to the encoder.
        pending=nil;next=0
    }
    mutating func step(now:TimeInterval,fps:Int)->Step {
        guard !full,!busy,let job=pending else {return .idle}
        if now<next {return .wait(next-now)}
        let period=1/Double(fps)
        // Absorb small scheduling jitter without catching up in a burst.
        next=max(next,now-period*0.10)+period
        busy=true;pending=nil
        return .encode(job)
    }
}

// A view is a local zoom bookmark. It cannot issue an input event.
struct ViewBookmark:Codable,Equatable {
    let name:String
    let x,y,width:Double
    var valid:Bool {
        (1...6).contains(name.count) && !name.contains(where:{$0.isNewline}) &&
        (0...1).contains(x) && (0...1).contains(y) && (0.15...1).contains(width)
    }
    var client:[String:Any] {["name":name,"x":x,"y":y,"width":width]}
}

// Only declarative presentation and bounded gestures. Each action is mapped
// to a built-in handler on the client. The host still verifies its capability.
struct FocusLayout:Codable,Equatable {
    enum Action:String,Codable {case history,content,keyboard,reader,more,fit,view0,view1,view2}
    enum Position:String,Codable {case top,bottom}
    enum InputShortcut:String,Codable {case controlSpace,controlOptionSpace}
    enum Toolbar:String,Codable {case auto,collapsed,pinned}
    struct Button:Codable,Equatable {
        let action:Action
        let title:String
    }
    var buttons:[Button]?
    var position:Position?
    var toolbar:Toolbar?
    var icons:Bool?
    var buttonHeight,fontSize,gap:Int?
    var inputShortcut:InputShortcut?
    var numberRow,spaceSwipe:Bool?
    var keyHeight:Int?
    var edgeSwipe:Bool?
    var edgeWidth,swipeDistance:Int?
    var scrollSpeed,historySpeed,zoomStep:Double?
    var initialZoom,centerX,centerY:Double?
    var valid:Bool {
        let items=buttons ?? []
        guard items.count<=5,Set(items.map(\.action)).count==items.count,
              items.allSatisfy({(1...8).contains($0.title.count) &&
                  !$0.title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty &&
                  $0.title.rangeOfCharacter(from:.controlCharacters)==nil}),
              (32...48).contains(keyHeight ?? 38),(44...68).contains(buttonHeight ?? 44),(12...19).contains(fontSize ?? 14),
              (0...16).contains(gap ?? 3),(12...90).contains(edgeWidth ?? 54),
              (24...160).contains(swipeDistance ?? 68),
              (0.25...3).contains(scrollSpeed ?? 1),(0.25...3).contains(historySpeed ?? 1),
              (1.25...6).contains(zoomStep ?? 2),(1...6).contains(initialZoom ?? 1),
              (0...1).contains(centerX ?? 0.5),(0...1).contains(centerY ?? 0.5) else {return false}
        return true
    }
}

// An opt-in hint for custom controls that expose only a window to AX.
// Logical points relative to the window, independent of display origin and zoom.
// This can only show the client keyboard. It never clicks, types or grants focus.
struct EditorZone:Codable,Equatable {
    let minWidth,maxWidth,minHeight,left,right,bottom,height:Int
    var valid:Bool {
        (320...4096).contains(minWidth) && (minWidth...8192).contains(maxWidth) &&
        (320...2160).contains(minHeight) && left>=0 && right>=0 &&
        left<=minWidth-60 && right<=minWidth-left-60 &&
        (0...250).contains(bottom) && (20...240).contains(height) &&
        bottom+height<=minHeight/2
    }
    func contains(_ point:CGPoint,in rect:CGRect)->Bool {
        let distance=rect.maxY-point.y
        return rect.contains(point) && rect.width>=CGFloat(minWidth) && rect.width<CGFloat(maxWidth)+1 &&
            rect.height>=CGFloat(minHeight) && point.x>=rect.minX+CGFloat(left) &&
            point.x<rect.maxX-CGFloat(right) && distance>=CGFloat(bottom) && distance<CGFloat(bottom+height)
    }
}

struct RenderRule:Codable,Equatable {
    enum Fit:String,Codable {case whole,smart}
    enum WindowMode:String,Codable {case individual,main}
    var windowMode=WindowMode.individual
    var minCardWidth=100
    var minCardHeight=64
    var splitAt=0
    var splitOverlap=6
    var crop=false
    var fit=Fit.whole
    var autoFit=true
    var minWidth=390
    var maxWidth=680
    var minAspect=0.45
    var maxAspect=0.86
    var compactWidth=360
    var layout:[String:FocusLayout]=[:]
    var maxSide=2880
    var quality=0.93
    var lossless=true
    var refineMs=210
    var toolbarMs=3200
    var views:[ViewBookmark]=[]
    var editorZones:[EditorZone]=[]

    var client:[String:Any] {
        let ui=(try? JSONSerialization.jsonObject(with:JSONEncoder().encode(layout))) as? [String:Any] ?? [:]
        return ["splitAt":splitAt,"splitOverlap":splitOverlap,"fit":fit.rawValue,"toolbarMs":toolbarMs,"views":views.map(\.client),
                "compactWidth":compactWidth,"layout":ui]
    }
    // Decode complete typed rules only at reload time. Unknown keys are
    // rejected to make misspelled overrides visible instead of silently inert.
    func applying(_ patch:[String:Any])->Self? {
        guard var fields=(try? JSONSerialization.jsonObject(with:JSONEncoder().encode(self))) as? [String:Any],
              patch.keys.allSatisfy({fields[$0] != nil}) else {return nil}
        // Inherit individual layout properties within each breakpoint, replacing
        // button arrays as a unit. Unknown properties and nulls fail the round trip.
        var layouts=fields["layout"] as? [String:[String:Any]] ?? [:]
        if let raw=patch["layout"] {
            guard let changes=raw as? [String:[String:Any]],
                  changes.keys.allSatisfy({["base","compact","landscape"].contains($0)}) else {return nil}
            for (key,values) in changes {
                layouts[key,default:[:]].merge(values){_,v in v}
            }
        }
        fields.merge(patch){_,v in v}
        fields["layout"]=layouts
        guard let bytes=try? JSONSerialization.data(withJSONObject:fields),
              let result=try? JSONDecoder().decode(Self.self,from:bytes),
              (100...2048).contains(result.minCardWidth),(64...1440).contains(result.minCardHeight),
              (result.splitAt==0 || (120...1600).contains(result.splitAt)),(0...32).contains(result.splitOverlap),
              (340...1024).contains(result.minWidth),(result.minWidth...1440).contains(result.maxWidth),
              (0.3...1).contains(result.minAspect),(result.minAspect...1.2).contains(result.maxAspect),
              (300...900).contains(result.compactWidth),result.layout.values.allSatisfy(\.valid),
              let serialized=try? JSONEncoder().encode(result.layout),
              let passed=try? JSONSerialization.jsonObject(with:serialized) as? NSDictionary,
              passed.isEqual(to:layouts),
              result.editorZones.count<=4,result.editorZones.allSatisfy(\.valid),
              let zoneData=try? JSONEncoder().encode(result.editorZones),
              let zones=try? JSONSerialization.jsonObject(with:zoneData) as? NSArray,
              zones.isEqual(fields["editorZones"]),
              (1024...3840).contains(result.maxSide),(0.78...0.98).contains(result.quality),
              (100...900).contains(result.refineMs),(1000...10000).contains(result.toolbarMs),
              result.views.count<=3,result.views.allSatisfy(\.valid),
              Set(result.views.map(\.name)).count==result.views.count else {return nil}
        return result
    }
    static func region(window:CGRect,popup:CGRect?,display:CGRect)->CGRect? {
        guard !display.isEmpty else {return nil}
        let visible=window.union(popup ?? .null).intersection(display)
        guard !visible.isEmpty else {return nil}
        return CGRect(x:(visible.minX-display.minX)/display.width,y:(visible.minY-display.minY)/display.height,
                      width:visible.width/display.width,height:visible.height/display.height)
    }
}
