import AppKit

typealias Message = [String:Any]

@main struct FocusTest {
    static func main() {
        let display=CGRect(x:-1440,y:230,width:1440,height:900)
        let rect=CGRect(x:-1584,y:455,width:1008,height:675)
        let win=VisibleWindow(pid:100000,id:10,frame:rect,layer:0)
        let sibling=VisibleWindow(pid:100000,id:9,frame:rect,layer:0)
        let other=VisibleWindow(pid:100001,id:1,frame:CGRect(x:-1000,y:530,width:300,height:400),layer:0)
        let overlay=VisibleWindow(pid:100001,id:3,frame:other.frame,layer:3)
        let changed=VisibleWindow(pid:100000,id:10,frame:rect.offsetBy(dx:2,dy:1),layer:0)
        let tiny=VisibleWindow(pid:win.pid,id:99,frame:CGRect(x:-1333,y:529,width:66,height:66),layer:0)
        let remote=VisibleWindow(pid:win.pid,id:100,frame:CGRect(x:120,y:130,width:100,height:64),layer:0)
        precondition(win.onlyDocument(in:[tiny,win,overlay,other]))
        precondition(!win.onlyDocument(in:[tiny,remote,win]))
        precondition(!win.onlyDocument(in:[sibling,win]))
        precondition(!win.onlyDocument(in:[tiny]))
        precondition(!tiny.onlyDocument(in:[tiny]))
        precondition(win.available(on:display))
        precondition(!win.available(on:display.offsetBy(dx:1440,dy:0)))
        precondition(win.region(on:display)==["x":0,"y":0.25,"w":0.6,"h":0.75])
        let visible=CGPoint(x:-1300,y:490),occluded=CGPoint(x:-900,y:550)
        // AppKit key identity is valid only for diagnostics in this process.
        let owner=ProcessInfo.processInfo.processIdentifier
        let editor=VisibleWindow(pid:owner,id:10,frame:rect,layer:0)
        let helper=VisibleWindow(pid:owner,id:99,frame:tiny.frame,layer:0)
        let copy=VisibleWindow(pid:owner,id:98,frame:rect,layer:0)
        let moved=VisibleWindow(pid:owner,id:10,frame:changed.frame,layer:0)
        let own=[helper,editor]
        func local(_ key:CGWindowID?,_ hit:CGWindowID?,_ rows:[VisibleWindow],_ pos:CGPoint)->VisibleWindow.Hit {
            editor.localEditorHit(key:key,windows:rows,point:pos,receiver:hit)
        }
        precondition(editor.target(front:owner,windows:own,point:visible,receiver:10) == .sibling)
        precondition(local(10,10,own,visible) == .allowed)
        precondition(local(10,10,[copy,editor],visible) == .sibling)
        precondition(local(10,10,[moved],visible) == .moved)
        precondition(local(10,10,[],visible) == .missing)
        precondition(local(10,10,own,.zero) == .outside)
        precondition(local(99,10,own,visible) == .background)
        precondition(local(nil,10,own,visible) == .background)
        precondition(local(10,nil,own,visible) == .covered)
        precondition(local(10,99,own,visible) == .covered)
        precondition(other.localEditorHit(key:other.id,windows:[other],point:occluded,receiver:other.id) == .background)
        precondition(win.permits(front:win.pid,windows:[other,win],point:visible))
        precondition(!win.permits(front:win.pid,windows:[other,win],point:occluded))
        precondition(!win.permits(front:win.pid,windows:[overlay,win],point:occluded))
        precondition(!win.permits(front:win.pid,windows:[win],point:CGPoint(x:-30,y:500)))
        precondition(!win.permits(front:other.pid,windows:[win],point:visible))
        precondition(!win.permits(front:win.pid,windows:[sibling,win]))
        precondition(!win.permits(front:win.pid,windows:[changed]))
        precondition(!win.permits(front:win.pid,windows:[]))
        // An additional non-interactive layer can cover the same point in Quartz.
        // Only a positive identity check for the specific hit window may admit it.
        precondition(win.target(front:win.pid,windows:[overlay,win],point:occluded,
                                confirms:{$0==occluded}) == .allowed)
        precondition(win.target(front:win.pid,windows:[overlay,win],point:occluded,
                                confirms:{_ in false}) == .covered)
        precondition(win.target(front:win.pid,windows:[sibling,win],point:visible,
                                confirms:{_ in true}) == .sibling)
        precondition(win.target(front:win.pid,windows:[changed],point:visible,
                                confirms:{_ in true}) == .moved)
        precondition(win.target(front:other.pid,windows:[win],point:visible,
                                confirms:{_ in true}) == .background)
        precondition(win.target(front:win.pid,windows:[],point:visible) == .missing)
        precondition(win.target(front:win.pid,windows:[win],point:CGPoint(x:-90,y:300)) == .outside)
        let auxiliary=VisibleWindow(pid:win.pid,id:12,frame:other.frame,layer:0)
        precondition(win.target(front:win.pid,windows:[auxiliary,win],point:visible,
                                confirms:{$0==nil}) == .allowed)
        precondition(win.target(front:win.pid,windows:[auxiliary,win],point:occluded,
                                confirms:{$0==nil}) == .covered)
        precondition(VisibleWindow.cocoaPoint(visible,primaryHeight:900)==CGPoint(x:-1300,y:410))
        precondition(WindowFocus.displayPoint(x:1,y:1,in:display)==CGPoint(x:-1,y:1129))
        precondition(WindowFocus.displayPoint(x:1.1,y:0,in:display)==nil)
        precondition(win.target(front:win.pid,windows:[overlay,win],point:occluded,receiver:win.id) == .allowed)
        precondition(win.target(front:win.pid,windows:[overlay,win],point:occluded,receiver:overlay.id,
                                confirms:{_ in true}) == .covered)
        precondition(win.target(front:other.pid,windows:[win],point:visible,receiver:win.id) == .background)
        precondition(win.target(front:win.pid,windows:[changed],point:visible,receiver:win.id) == .moved)
        precondition(win.target(front:win.pid,windows:[sibling,win],point:visible,receiver:win.id) == .sibling)
        let main=VisibleWindow(pid:100000,id:100,frame:CGRect(x:-920,y:300,width:490,height:650),layer:0)
        let popup=VisibleWindow(pid:main.pid,id:101,frame:CGRect(x:-1036,y:430,width:504,height:453),layer:3)
        let anchor=PickerAnchor(parent:main,point:CGPoint(x:-765,y:910),before:[100,102],deadline:2)
        let protruding=CGPoint(x:-1010,y:570)
        let existing=VisibleWindow(pid:main.pid,id:102,frame:popup.frame,layer:3)
        let another=VisibleWindow(pid:main.pid,id:103,frame:popup.frame,layer:0)
        let foreign=VisibleWindow(pid:other.pid,id:104,frame:popup.frame,layer:3)
        let shifted=VisibleWindow(pid:main.pid,id:101,frame:popup.frame.offsetBy(dx:3,dy:0),layer:3)
        let offscreen=VisibleWindow(pid:main.pid,id:101,frame:popup.frame.offsetBy(dx:0,dy:-400),layer:3)
        func found(_ order:[VisibleWindow],_ time:Double=1,_ current:VisibleWindow?=nil)->CGWindowID? {
            anchor.candidate(in:order,display:display,at:time,current:current)?.id
        }
        precondition(found([popup,main])==101 && found([another,main])==103)
        precondition(found([foreign,main])==nil && found([existing,main])==nil && found([main,popup])==nil)
        precondition(found([another,popup,main])==nil && found([offscreen,main])==nil)
        precondition(found([popup,main],2.1)==nil && found([popup,main],8,popup)==101)
        precondition(found([another,main],8,popup)==nil && found([main],1,popup)==nil)
        func hit(_ order:[VisibleWindow],_ receiver:CGWindowID?,_ p:CGPoint=CGPoint(x:-1010,y:570))->VisibleWindow.Hit {
            anchor.check(popup,front:main.pid,order:order,point:p,receiver:receiver)
        }
        precondition(!main.frame.contains(protruding) && hit([popup,main],101) == .allowed)
        precondition(hit([popup,main],nil) == .covered && hit([foreign,popup,main],104) == .covered)
        precondition(hit([popup,main],100) == .covered && hit([popup,main],101,anchor.point) == .outside)
        precondition(hit([shifted,main],101) == .stale && hit([main],101) == .stale)
        precondition(hit([another,popup,main],101) == .covered)
        precondition(anchor.check(popup,front:other.pid,order:[popup,main],point:protruding,receiver:101) == .background)
        print("Picker: launcher, expiry, ownership, old, ambiguous, moved, covered, stale and missing windows passed")
        // Reproduce the reported 974 x 957 pair, with a smaller utility
        // preceding both. The OS click receiver remains authoritative.
        let full=CGRect(x:0,y:0,width:1920,height:1080)
        let bounds=CGRect(x:25,y:45,width:974,height:957)
        let layers=(0..<2).map { VisibleWindow(pid:win.pid,id:CGWindowID(201+$0),frame:bounds,layer:0) }
        let utility=VisibleWindow(pid:win.pid,id:200,frame:CGRect(x:88,y:124,width:700,height:480),layer:0)
        let small=VisibleWindow(pid:win.pid,id:199,frame:CGRect(x:40,y:100,width:390,height:410),layer:0)
        let arranged=[small,utility]+layers
        let rule=RenderRule().applying(["windowMode":"main","minCardWidth":640,"minCardHeight":420])!
        let one=VisibleWindow.cards(arranged,on:full,rule:rule)
        precondition(one.count==1 && one.first?.id==201)
        precondition(VisibleWindow.cards([small],on:full,rule:rule).isEmpty)
        precondition(VisibleWindow.cards(arranged,on:full,rule:RenderRule()).count==4)
        precondition(VisibleWindow.cards(Array(arranged.reversed()),on:full,rule:rule).first?.id==202)
        let hitSurface=one[0].primarySurface(in:arranged,hit:202)
        precondition(hitSurface.id==202)
        for wrong in [small.id,utility.id,other.id,CGWindowID(999)] {
            precondition(one[0].primarySurface(in:arranged+[other],hit:wrong).id==201)
        }
        precondition(one[0].primarySurface(in:arranged,hit:nil).id==201)
        print("Main window: filter, z-order tie, 974 x 957 duplicates, exact receiver, other windows and individual mode passed")
        let size=CGSize(width:1200,height:900)
        let reduced=WindowFocus.phoneSize(size,ratio:0.5)
        precondition(reduced == CGSize(width:450,height:900))
        precondition(WindowFocus.phoneSize(CGSize(width:300,height:800),ratio:0.6).width==300)
        precondition(WindowFocus.canRestore(reduced,reduced))
        precondition(!WindowFocus.canRestore(size,reduced))
        precondition(!WindowFocus.canRestore(CGSize(width:450,height:901),reduced))
        func refit(_ ratio:Double,width:CGFloat=450,x:CGFloat = -1100)->CGSize? {
            WindowFocus.refitSize(original:size,actual:reduced,current:CGRect(x:x,y:0,width:width,height:900),
                ratio:ratio,display:CGRect(x:-1200,y:0,width:1200,height:940),rule:RenderRule())
        }
        precondition(refit(0.7)==CGSize(width:630,height:900))
        precondition(refit(0.51)==nil && refit(0.65,width:500)==nil)
        precondition(refit(0.75,x:-470)==nil && refit(.nan)==nil)
        let target=CGRect(x:0,y:0,width:500,height:840),nav=CGRect(x:40,y:100,width:22,height:22)
        let near=CGPoint(x:35,y:105)
        precondition(TouchAssist.destination(near,window:target,buttons:[nav])==CGPoint(x:51,y:111))
        precondition(TouchAssist.destination(near,window:target,buttons:[nav,nav.offsetBy(dx:-31,dy:0)])==nil)
        precondition(TouchAssist.destination(CGPoint(x:44,y:113),window:target,buttons:[nav])==nil)
        precondition(TouchAssist.destination(CGPoint(x:25,y:105),window:target,buttons:[nav])==nil)
        precondition(TouchAssist.destination(CGPoint(x:37,y:19),window:target,buttons:[nav.offsetBy(dx:0,dy:-90)])==nil)
        let desktop=CGRect(x:-1800,y:130,width:1800,height:1180)
        for width in [390,500,582,720,1100] {
            let window=CGRect(x:-1500,y:182,width:width,height:957)
            let chatPoint=ChatApp.chatGPT.destination(sidebar:true,window:window,display:desktop)!
            precondition(chatPoint == CGPoint(x:window.minX+102,y:window.minY+23))
            precondition(ChatApp.chatGPT.destination(sidebar:false,window:window,display:desktop)==chatPoint)
            // In window coordinates, both the marked 2x icon and the expanded
            // drawer icon must still include the single configured hit point.
            for x in [99,104] {
                let button=CGRect(x:window.minX+CGFloat(x)-11,y:window.minY+11,width:22,height:23)
                precondition(SidebarControl.buttonRect(button,at:chatPoint,window:window))
                precondition(!SidebarControl.buttonRect(button.offsetBy(dx:30,dy:0),at:chatPoint,window:window))
            }
            let legacy=WindowProfile(trigger:.hoverLeft,x:1,yFraction:0.5,width:260,wideWidth:306,
                compactUntil:700,topicsTop:284,topicsFraction:0.265,maxScale:1.55,openMs:400,closeMs:220)
            let edge=ChatApp.chatGPT.destination(sidebar:true,window:window,display:desktop,profile:legacy)!
            let body=ChatApp.chatGPT.destination(sidebar:false,window:window,display:desktop,profile:legacy)!
            precondition(edge.x==window.minX+1 && edge.y==window.midY)
            precondition(body.x>window.minX+300 && window.contains(body))
        }
        precondition(ChatApp.chatGPT.destination(sidebar:true,window:rect,display:display)==nil)
        precondition(ChatApp.chatGPT.destination(sidebar:true,window:.zero,display:desktop)==nil)
        precondition(ChatApp(bundleID:"com.google.antigravity") == .antigravity)
        precondition(ChatApp(bundleID:"com.openai.codex") == .chatGPT)
        precondition(ChatApp(bundleID:"com.openai.chat") == .chatGPT)
        precondition(ChatApp(bundleID:"com.tencent.xinWeChat")==nil && ChatApp(bundleID:nil)==nil)
        let antiWindow=CGRect(x:-1640,y:176,width:500,height:900)
        let button=ChatApp.antigravity.destination(sidebar:true,window:antiWindow,display:desktop)!
        precondition((button.x-antiWindow.minX)*2==204 && (button.y-antiWindow.minY)*2==40)
        precondition(ChatApp.antigravity.destination(sidebar:false,window:antiWindow,display:desktop)! == button)
        for desired in [false,true] {
            precondition(SidebarControl.action(shown:desired,requested:desired) == .keep)
            precondition(SidebarControl.action(shown:!desired,requested:desired) == .press)
            precondition(SidebarControl.action(shown:nil,requested:desired) == .manual)
        }
        precondition(SidebarControl.matchesButton("Toggle Sidebar"))
        precondition(!SidebarControl.matchesButton("Toggle Side Panel"))
        precondition(!SidebarControl.matchesButton("Customize Sidebar"))
        let icon=CGRect(x:button.x-14,y:button.y-14,width:28,height:28)
        precondition(SidebarControl.buttonRect(icon,at:button,window:antiWindow))
        precondition(!SidebarControl.buttonRect(antiWindow,at:button,window:antiWindow))
        precondition(!SidebarControl.buttonRect(icon.offsetBy(dx:32,dy:0),at:button,window:antiWindow))
        let rail=CGRect(x:antiWindow.minX,y:antiWindow.minY,width:192,height:900)
        let body=CGRect(x:antiWindow.minX+192,y:antiWindow.minY+40,width:300,height:852)
        precondition(SidebarControl.panelWidth(side:rail,body:body,window:antiWindow)==192)
        precondition(SidebarControl.panelWidth(side:nil,body:body,window:antiWindow)==192)
        precondition(SidebarControl.panelWidth(side:nil,body:antiWindow.insetBy(dx:8,dy:40),window:antiWindow)==0)
        precondition(SidebarControl.panelWidth(side:nil,body:nil,window:antiWindow)==nil)
        precondition(SidebarControl.panelWidth(side:icon,body:icon,window:antiWindow)==nil)
        print("Antigravity: original 2x icon at 204,40 and bundle-specific routing passed")
        for (label,visible) in [("Show Sidebar",false),("打开侧边栏",false),("展开侧栏",false),
                                ("隐藏边栏",true),("Close Sidebar",true),("Hide Sidebar (⌘S)",true)] {
            let labels=[label,"Toggle Sidebar"].compactMap(SidebarControl.chatLabel)
            precondition(SidebarControl.chatState(labels,expanded:nil)==visible)
        }
        for invalid in ["Go Back","新聊天","Toggle Side Panel","Show Right Sidebar","自定义侧边栏"] {
            precondition(SidebarControl.chatLabel(invalid)==nil)
        }
        precondition(SidebarControl.chatState([.toggle],expanded:nil)==nil)
        precondition(SidebarControl.chatState([.toggle],expanded:true)==true)
        precondition(SidebarControl.chatState([.toggle],expanded:false)==false)
        precondition(SidebarControl.chatState([.show,.hide],expanded:true)==nil)
        print("ChatGPT: two icon positions, open/close labels, unknown state, legacy hover, offscreen and secondary displays passed")
        print("Focus: multi-display clipping, occlusion, other windows, stale position and width restoration passed")
    }
}
