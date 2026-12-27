import SwiftUI
import CoreImage.CIFilterBuiltins
import ApplicationServices
import Carbon.HIToolbox

final class WebHost:ObservableObject {
    let local = Site(nil)
    @Published var lan:Site?
    @Published var waiting = ""
    @Published var peerName = ""
    @Published var paired = false
    @Published var choosing = false
    @Published var sharing = false
    @Published var control = false
    @Published var whole = false
    @Published var notice = ""
    @Published var trusted = false
    @Published var checking = false
    @Published private(set) var trial:WebKeyboardCheck?
    @Published var keyReport = ""
    private var keyCount=0
    // Keep source identifiers local. Only a change flag is returned to the sender.
    private static func inputSourceID()->String? {
        guard let source=TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let raw=TISGetInputSourceProperty(source,kTISPropertyInputSourceID) else {return nil}
        return Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
    }
    func startTrial() {
        guard paired,client != nil,!paused,!locked,!sharing,!choosing,!checking,mobile==nil,trial==nil,trusted else {return}
        let dialog=WebKeyboardCheck()
        trial=dialog;epoch &+= 1
        dialog.start { [weak self] in self?.stopTrial() }
        publish()
    }
    func stopTrial() {
        guard let dialog=trial else {return}
        trial=nil;dialog.close();epoch &+= 1;publish()
    }
    @Published var checkResult = ""
    func checkKeyboard() {
        guard !locked,!paired,pending==nil,!checking,trusted else {return}
        checking=true;checkResult="自检中…"
        KeyboardCheck().run { [weak self] result in
            self?.checking=false;self?.checkResult=result
        }
    }
    @Published var size = ""
    @Published var fps = 0
    @Published var dropped = false
    private var now:TimeInterval { ProcessInfo.processInfo.systemUptime }
    // The Web client can suggest a size, never create a display or select a source.
    @Published private(set) var browserSize = CGSize.zero
    @Published var wideScreen = false
    @Published private(set) var mobile:PhoneScreen?
    @Published private(set) var preparing = false
    var screenPlan:PhoneScreenPlan {
        PhoneScreenPlan(view:browserSize,widthFloor:wideScreen ? 980 : profiles.active.stream.phoneScreenWidth)
    }
    @Published private(set) var mobileApps=[NSRunningApplication]()
    @Published private(set) var brought=[PhoneWindow]()
    func reloadMobileApps() {
        guard !preparing,!sharing,!choosing,trusted,!locked,let screen=mobile,screen.valid,let id=screen.display else {
            mobileApps=[];return
        }
        mobileApps=PhoneWindow.choices(excluding:id)
    }
    func bringMainWindow(_ app:NSRunningApplication) {
        guard let screen=mobile,!preparing,!sharing,!choosing,!paused,!locked,trusted,paired,client != nil,
              brought.count<8,mobileApps.contains(where:{$0===app}) else {return}
        let (item,error)=PhoneWindow.bring(app,onto:screen)
        if let item {brought.append(item)}
        notice=error
        reloadMobileApps()
    }
    @discardableResult private func returnAll()->Bool {
        var ok=true
        for item in brought.reversed() where !item.restore() {ok=false}
        brought=[]
        return ok
    }
    func returnMobileWindows() {
        guard !sharing,!choosing,!locked,!preparing,mobile != nil else {return}
        notice=returnAll() ? "" : "部分窗口无法确认还原，请在 Mac 检查。"
        reloadMobileApps()
    }
    func prepareMobile() {
        guard paired,client != nil,!locked,!paused,!sharing,!choosing,trial==nil,mobile==nil else {return}
        let screen=PhoneScreen(screenPlan)
        preparing=true;mobile=screen;notice=""
        let url=Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/PhoneDisplay")
        screen.start(executable:url){ [weak self,weak screen] id in
            guard let self,let screen,self.mobile===screen else {return}
            self.preparing=false
            if id==nil {
                self.mobile=nil
                self.notice="未能创建独立的高清扩展屏。请用共享窗口或共享屏幕。"
            } else {self.reloadMobileApps()}
            self.publish()
        }
    }
    @discardableResult private func closeMobile()->Bool {
        guard let screen=mobile else {return true}
        let restored=returnAll()
        mobileApps=[]
        screen.stop();mobile=nil;preparing=false
        return restored
    }
    private let frames = Frames()
    private let input = DesktopInput()
    private let focus = WindowFocus()
    private var profiles=ProfileStore()
    @Published private(set) var profileStatus=""
    private func reloadProfiles() {
        if profiles.poll() {
            frames.setPolicy(profiles.active.stream)
            if focus.applyProfiles(profiles.active) {
                cancelReading();cancelProbe();input.release();sendFocus()
            }
        }
        if profileStatus != profiles.status {profileStatus=profiles.status}
    }
    private var tracking:Timer?
    private var nextList:TimeInterval = 0
    private var nextAnchor:TimeInterval = 0
    private var editorProbe:DispatchWorkItem?
    private var readingID=0
    private var readingBusy=false
    private var lastRead:TimeInterval = -1
    @Published var readReport=""
    private func cancelReading() {
        readingID &+= 1
        readReport=""
    }
    private func readVisible(_ m:Message,peer:Browser) {
        guard let request=m["request"] as? Int,let revision=m["scope"] as? Int,
              revision==focus.version,focus.engaged else {return}
        let current=epoch
        func error(_ reason:String) {
            peer.send(["type":"reading","epoch":current,"scope":revision,"request":request,"reason":reason])
        }
        guard !readingBusy,now-lastRead>0.65 else {error("正在读取，请稍后重试");return}
        guard let (window,kind)=focus.readingWindow(on:input.bounds) else {
            error("请将窗口完整显示在共享屏幕内，并关闭遮挡它的弹窗");return
        }
        lastRead=now;readingBusy=true;readingID &+= 1
        let id=readingID
        input.release();cancelProbe()
        DispatchQueue.global(qos:.userInitiated).async { [weak self,weak peer] in
            let result=WindowReader.snapshot(window,kind:kind)
            DispatchQueue.main.async { [weak self,weak peer] in
                guard let self else {return}
                self.readingBusy=false
                guard let peer,self.client===peer,self.readingID==id,self.control,self.paired,self.sharing,
                      self.whole,!self.paused,!self.locked,self.trusted,AXIsProcessTrusted(),self.input.valid,
                      current==self.epoch,self.focus.version==revision else {return}
                guard let (live,_)=self.focus.readingWindow(on:self.input.bounds),window.matches(live),live.frame==window.frame else {
                    peer.send(["type":"reading","epoch":current,"scope":revision,"request":request,"reason":"窗口已变化，请重试"]);return
                }
                self.readReport=result.rows.isEmpty ? "手机阅读未取得文字":"手机阅读 · 已返回 \(result.rows.count) 个文字片段"
                peer.send(["type":"reading","epoch":current,"scope":revision,"request":request,"reason":result.reason,
                           "partial":result.partial,"rows":result.rows])
            }
        }
    }
    private var pendingTap:Message?
    private func cancelProbe() {
        editorProbe?.cancel();editorProbe=nil;pendingTap=nil
    }
    // Probe only after the corresponding button-up. A second interaction,
    // disconnect or change of window invalidates an outstanding result.
    private func probeEditor(_ tap:Message,peer:Browser,retry:Bool=false) {
        guard let request=tap["tap"] as? Int else {return}
        let work=DispatchWorkItem { [weak self,weak peer] in
            guard let self,let peer,self.client===peer,self.control,self.sharing,self.whole,
                  !self.paused,!self.locked,self.trusted,self.input.valid,AXIsProcessTrusted(),
                  tap["epoch"] as? UInt32==self.epoch,tap["scope"] as? Int==self.focus.version else {return}
            if self.focus.tappedEditor(tap,on:self.input.bounds) {
                peer.send(["type":"editor","epoch":self.epoch,"scope":self.focus.version,"tap":request])
            } else if !retry {
                self.probeEditor(tap,peer:peer,retry:true)
            }
        }
        editorProbe=work
        DispatchQueue.main.asyncAfter(deadline:.now()+(retry ? 0.14:0.09),execute:work)
    }
    @Published private(set) var focusedName = ""
    private func clearFocus() {
        cancelReading();cancelProbe()
        tracking?.invalidate();tracking=nil
        focus.clear();focusedName=""
    }
    private func focusState()->Message {
        var state=focus.state(input.bounds)
        state["partial"]=frames.requested != nil
        state["mobileDisplay"]=sharing && mobile != nil
        if sharing,let mobile {state["displayWidth"]=mobile.plan.width}
        return state
    }
    private func syncTarget() {
        var target:Frames.Target?
        if sharing,whole,control,input.valid,client?.regions==true,focus.render.crop,
           let rect=focus.captureRegion(on:input.bounds) {
            target=Frames.Target(region:rect,scope:UInt32(truncatingIfNeeded:focus.version),rule:focus.render)
        }
        guard frames.requested != target else {return}
        latest=nil;buffered=nil
        frames.setTarget(target)
    }
    private func sendFocus(_ error:String?=nil, reply:Bool=false) {
        syncTarget()
        var message=focusState()
        message["type"]="focus";message["epoch"]=epoch;message["reply"]=reply
        if let error {message["error"]=error}
        focusedName=focus.name ?? ""
        client?.send(message)
    }
    private func updateFocus() {
        guard control,!paused,input.valid else {return}
        if focus.refresh(input.bounds) {
            cancelReading();cancelProbe();input.release();sendFocus()
        } else if let issue=focus.verifyRail(on:input.bounds) {
            cancelReading();cancelProbe();input.release();sendFocus(issue)
        }
    }
    private func inspect(_ m:Message) -> VisibleWindow.Hit {
        let result=focus.check(m,on:input.bounds)
        if result != .allowed {
            input.release()
            updateFocus()
        }
        return result
    }
    private func explain(_ reason:VisibleWindow.Hit) -> String {
        switch reason {
        case .background,.sibling: return "请先唤回原窗口，刚才的操作不会自动重发"
        case .missing: return "找不到原窗口，请重新选择应用"
        case .moved,.stale: return "窗口位置已更新，请在新画面上再试"
        case .covered: return "另一个窗口挡住了这里，点击已取消"
        case .outside: return "请点在应用窗口内"
        case .allowed: return ""
        }
    }
    @Published private(set) var direct=DirectAccess(enabled:!UserDefaults.standard.bool(forKey:"disableDirect"))
    private var ownerGrant:String?
    @Published private(set) var controlBeforeDrop=false
    private var droppedAt:TimeInterval=0
    private func refreshWait() {
        // A configuration change can shorten a pending wait, never extend it.
        deadline=min(deadline,droppedAt+Double(profiles.active.reconnectMinutes*60),sessionEnd)
        let left=max(0,Int(ceil(deadline-now)))
        let text=String(format:"等待原页面重连 · %02d:%02d",left/60,left%60)
        if notice != text {notice=text}
    }
    func setDirect(_ enabled:Bool) {
        direct.reset(enabled:enabled)
        UserDefaults.standard.set(!enabled,forKey:"disableDirect")
        ownerGrant=nil;controlBeforeDrop=false
        if !enabled && (paired || pending != nil) {end("已关闭直连并撤销授权")}
    }
    func inviteLink()->String? {
        guard !locked,let lan,let code=direct.invite(now:now) else {return nil}
        return lan.link+"/#join="+code
    }
    private func screenLockChanged(_ value:Bool) {
        locked=value
        if value {suspend("Mac 已锁屏，解锁后请重新连接")}
        else if notice=="Mac 已锁屏，解锁后请重新连接" {notice=""}
    }
    private func suspend(_ reason:String) {
        direct.reset(enabled:direct.enabled)
        end(reason)
    }
    private var pending:Browser?
    private var client:Browser?
    private var deadline:TimeInterval = 0
    private var sessionEnd:TimeInterval = 0
    private var previousIP = ""
    private var token = ""
    private var latest:Data?
    private var buffered:Data?
    private struct Flight {let time:TimeInterval;let motion:Bool}
    private var inFlight = [UInt32:Flight]() {
        didSet {
            if (oldValue.count>=2) != (inFlight.count>=2) {frames.setFull(inFlight.count>=2)}
        }
    }
    private var seq:UInt32 = 0
    private var epoch:UInt32 = 0
    @Published private(set) var locked = false
    private var paused = false
    private var sent = 0
    private var lastAck:TimeInterval = 0
    private var timer:Timer?
    private var observers = [NSObjectProtocol]()
    private var ready = false
    private var promptAfter:TimeInterval = 0

    func start() {
        guard !ready else {return}
        ready = true
        frames.frame = { [weak self] data,motion in self?.acceptFrame(data,motion:motion) }
        frames.resized = { [weak self] w,h in self?.size="\(w) × \(h)" }
        frames.started = { [weak self] display,w,h in
            guard let self,self.paired,self.choosing else { self?.frames.end();return }
            self.input.select(display)
            self.size = "\(w) × \(h)"
            self.whole = display != nil
            self.focus.dedicatedScreen=self.mobile != nil
            self.sharing = true;self.choosing = false
            self.lastAck = self.now
            self.publish()
            if let latest = self.latest { self.acceptFrame(latest) }
        }
        frames.stopped = { [weak self] message in self?.stopShare(message) }
        attach(local)
        if let network = LAN.available().first(where:{$0.wifi}) { lan = Site(network); attach(lan!) }
        for name in ["com.apple.screenIsLocked","com.apple.screenIsUnlocked"] {
            observers.append(DistributedNotificationCenter.default().addObserver(forName:.init(name),object:nil,queue:.main) { [weak self] _ in
                self?.screenLockChanged(name.hasSuffix("IsLocked"))
            })
        }
        for name in [NSWorkspace.willSleepNotification,NSWorkspace.sessionDidResignActiveNotification] {
            observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName:name,object:nil,queue:.main) { [weak self] _ in self?.suspend("已暂停共享") })
        }
        observers.append(NotificationCenter.default.addObserver(forName:NSApplication.willTerminateNotification,object:nil,queue:.main) { [weak self] _ in self?.shutdown() })
        timer = Timer.scheduledTimer(withTimeInterval:1,repeats:true) { [weak self] _ in self?.tick() }
        tick()
    }
    private func attach(_ site:Site) {
        site.onStatus = { [weak self] msg in self?.notice = msg }
        site.onMessage = { [weak self] p,m in self?.receive(p,m) }
        site.onClose = { [weak self] p in self?.lost(p) }
        do {try site.start()} catch {notice = error.localizedDescription}
    }
    func toggleLAN() {
        if let lan {
            if client?.local == false || pending?.local == false || dropped { end("已关闭局域网") }
            direct.reset(enabled:direct.enabled);ownerGrant=nil
            lan.stop();self.lan = nil
        } else if let network = LAN.available().first {
            lan = Site(network);attach(lan!)
        } else { notice = "没有可用的私有网络" }
    }
    private func shutdown() {
        end("主机已关闭")
        timer?.invalidate();local.stop();lan?.stop()
    }
    private func tick() {
        reloadProfiles()
        local.expire(now);lan?.expire(now)
        if let current=lan?.lan, !LAN.available().contains(current) { toggleLAN() }
        let permission = AXIsProcessTrusted() && CGPreflightPostEventAccess()
        if trusted != permission {trusted=permission;reloadMobileApps();publish()}
        if control, let client, now-client.last>4 { input.release() }
        if !trusted && trial != nil {stopTrial()}
        if control && (!trusted || !input.valid) { setControl(false) }
        if let mobile,!preparing,!mobile.valid {stopShare("手机屏已离线或变为镜像，共享已结束")}
        if sharing && whole && !input.valid {stopShare("屏幕配置已变化，请重新选择")}
        if dropped {refreshWait()}
        if dropped && (locked || !trusted || !input.valid) && controlBeforeDrop {setControl(false)}
        if (!waiting.isEmpty || dropped) && now>=deadline {end(dropped ? "重连已超时，共享已结束":"连接已超时")}
        if paired && now>=sessionEnd { end("本次连接已到 1 小时") }
        if sharing && !paused && !inFlight.isEmpty && now-lastAck > 8, let client {park(client)}
        if fps != sent { fps = sent }
        sent = 0
    }
    func grant() {
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String:true] as CFDictionary)
        if let url = URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
    func approve() {
        guard let browser=pending,now<deadline,!locked else {end("请求已失效");return}
        waiting = "";pending = nil;client = browser;paired = true;notice = ""
        previousIP = browser.address
        sessionEnd = now+3600
        ownerGrant=direct.register()
        authorize(browser)
    }
    private func authorize(_ peer:Browser) {
        browserSize = .zero
        token = UUID().uuidString + UUID().uuidString
        var message:Message=["type":"paired","ticket":token,"reconnectSeconds":profiles.active.reconnectMinutes*60,
                            "remainingSeconds":max(0,Int(sessionEnd-now))]
        if let ownerGrant {message["direct"]=ownerGrant}
        peer.send(message)
        publish()
    }
    // A new authorized page is the sole owner before the old peer is
    // notified. Late frames, input, ACKs, disconnects and reads stay isolated.
    private func takeOver(_ p:Browser,grant:String?,recovering:Bool=false) {
        if !sharing && mobile != nil {closeMobile()}
        let old=client ?? pending
        let ongoing=paired && now<sessionEnd
        let keep=ongoing && sharing && whole && input.valid && trusted &&
                 (!recovering || grant != nil) &&
                 AXIsProcessTrusted() && CGPreflightPostEventAccess() &&
                 (control || (dropped && controlBeforeDrop))
        cancelProbe();cancelReading();input.release()
        if !keep {clearFocus()}
        client=p;pending=nil;waiting="";paired=true;dropped=false;paused=false
        previousIP=p.address;peerName=p.local ? "本机浏览器":p.address
        ownerGrant=grant;controlBeforeDrop=false;control=keep
        if !ongoing {sessionEnd=now+3600}
        epoch &+= 1
        frames.resetBudget();inFlight.removeAll();buffered=nil;lastAck=now;keyCount=0;keyReport=""
        old?.send(["type":"ended","detail":"已由新页面接管","replaced":true])
        notice=recovering ? "已自动重连" : (ongoing ? "已切换到新页面":"")
        if keep {focus.refresh(input.bounds)}
        authorize(p)
        frames.park(false)
        if let latest {acceptFrame(latest)}
    }
    func choose(_ screen:Bool) {
        guard client != nil,paired,!locked,!sharing,!choosing,trial==nil else {return}
        if let mobile {
            guard screen,!preparing,mobile.valid else {return}
        }
        notice = "";choosing = true;mobileApps=[]
        publish()
        frames.choose(screen:screen,requiredDisplay:mobile?.display)
    }
    func setControl(_ allowed:Bool) {
        controlBeforeDrop=false
        input.release()
        clearFocus()
        control = allowed && sharing && paired && whole && client != nil && !paused && !locked && trusted && input.valid
        publish()
    }
    func stopShare(_ message:String="") {
        if dropped {end(message.isEmpty ? "已停止共享":message);return}
        epoch &+= 1
        stopTrial();keyCount=0;keyReport=""
        clearFocus();focus.dedicatedScreen=false;input.select(nil)
        frames.end()
        let restored=closeMobile()
        sharing = false;whole = false;choosing = false;control = false;controlBeforeDrop=false
        latest = nil;buffered = nil;inFlight.removeAll();size = "";fps = 0;sent = 0
        notice = restored ? message : "扩展屏已停止，部分窗口未确认还原，请在 Mac 检查。"
        publish()
    }
    func end(_ msg:String="连接已断开") {
        let old = client ?? pending
        client = nil;pending = nil;paired = false;waiting = "";dropped = false;paused = false
        ownerGrant=nil
        previousIP = "";peerName = "";token = "";promptAfter = now+1
        stopShare(msg)
        old?.send(["type":"ended","detail":msg])
    }
    private func lost(_ p:Browser) {
        if p === pending {end("浏览器取消了请求")}
        if p === client {park(p)}
    }
    // A transport may vanish before visibilitychange, or outlive the JS page.
    // Detach first. No callbacks from that transport can mutate the parked session.
    private func park(_ p:Browser) {
        guard client===p,paired,!dropped else {return}
        if !sharing && mobile != nil {closeMobile()}
        if locked || now>=sessionEnd || choosing || trial != nil {
            end("连接已结束，请重新连接")
            return
        }
        client=nil;dropped=true;paused=true
        controlBeforeDrop=control && ownerGrant != nil
        control=false;input.release();cancelReading();cancelProbe()
        if !controlBeforeDrop {clearFocus()}
        epoch &+= 1
        inFlight.removeAll();buffered=nil;latest=nil;sent=0;fps=0
        if sharing {frames.park(true)}
        droppedAt=now;deadline=sessionEnd;refreshWait()
        p.connection.cancel()
    }
    private func publish() {
        syncTarget()
        var message:Message = ["type":"state","epoch":epoch,"sharing":sharing,"whole":whole,"control":control,
                      "choosing":choosing,"notice":notice,"trusted":trusted]
        message["checking"]=trial != nil
        if mobile != nil && !preparing {message["mobileDisplay"]=true}
        message["focus"]=focusState()
        if control, let cursor=input.cursor {message["cursor"]=cursor}
        client?.send(message)
    }
    private func receive(_ p:Browser,_ m:Message) {
        guard let op=m["op"] as? String else {return}
        if op == "ping" {
            p.send(["type":"pong","at":m["at"] as? Double ?? 0]);return
        }
        guard !locked else {
            if op=="join" {p.send(["type":"ended","detail":"暂时无法连接，请确认 Mac 已解锁后重试。"])}
            return
        }
        if op == "join" {
            if client === p { publish();return }
            if pending === p {p.send(["type":"pending","digits":waiting]);return}
            if paired && (now>=sessionEnd || (dropped && now>=deadline)) {
                end("共享已过期");p.send(["type":"ended","detail":"共享已过期，请重新连接"]);return
            }
            if let key=m["direct"] as? String {
                guard !checking,trial==nil,!choosing else {p.send(["type":"busy"]);return}
                guard let grant=direct.admit(key,now:now) else {
                    p.send(["type":"pairRequired"]);return
                }
                takeOver(p,grant:grant)
                return
            }
            if let proof=m["ticket"] as? String {
                // Returning tabs may only resume their own current, unexpired
                // session. Another direct join rotates the ticket immediately.
                guard paired,!choosing,trial==nil,p.address==previousIP,
                      !token.isEmpty,proof==token else {
                    p.send(["type":"ended","detail":"原连接已结束或已切换页面，请重新连接。"]);return
                }
                takeOver(p,grant:ownerGrant,recovering:true)
                return
            }
            guard !checking,!paired,pending==nil,now>=promptAfter else {p.send(["type":"busy"]);return}
            pending = p;deadline = now+75
            peerName = p.local ? "本机浏览器" : p.address
            waiting = String(Int.random(in:1000...9999))
            notice = ""
            p.send(["type":"pending","digits":waiting])
            NSApp.requestUserAttention(.informationalRequest)
            NSApp.windows.first(where:{$0.canBecomeMain})?.makeKeyAndOrderFront(nil)
            return
        }
        if op=="leave" && (p === client || p === pending) {end("浏览器已断开");return}
        guard p === client,paired,now<sessionEnd else {return}
        if op=="pause" {park(p);return}
        if ["down","wheel","move","key","text","focus","release","windows"].contains(op) {cancelProbe()}
        if op == "quality",let q=m["mode"] as? String {
            if let w=m["vw"] as? Int,let h=m["vh"] as? Int,
               (200...4096).contains(w),(200...4096).contains(h) {
                browserSize=CGSize(width:w,height:h)
            }
            p.regions=m["regions"] as? Int == 1
            p.patches=m["patches"] as? Int == 1
            p.scrollCopy=p.patches && m["scrollCopy"] as? Int == 1
            syncTarget()
            frames.setQuality(q,detail:m["detail"] as? Bool == true,scroll:p.scrollCopy)
            return
        }
        if op=="endCheck" {stopTrial();return}
        if let trial {
            guard !paused,trusted,m["epoch"] as? UInt32 == epoch,(op=="key" || op=="text"),let request=m["request"] as? Int else {return}
            trial.deliver(m){ [weak self,weak p,weak trial] reason,report in
                guard let self,let p,let trial,self.trial===trial,self.client===p else {return}
                p.send(["type":"inputResult","request":request,"op":op,"ok":reason==nil,
                        "reason":reason ?? "","verified":reason==nil,"check":report])
            }
            return
        }
        if ["windows","focus","anchor","reading","stopReading"].contains(op) {
            guard sharing,whole,control,trusted,!paused,input.valid,AXIsProcessTrusted(),
                  m["epoch"] as? UInt32 == epoch else {return}
            if op=="reading" {readVisible(m,peer:p);return}
            if op=="stopReading" {cancelReading();return}
            if op=="windows" {
                guard now>=nextList else {p.send(["type":"windows","epoch":epoch,"busy":true]);return}
                nextList=now+0.25
                p.send(["type":"windows","epoch":epoch,"items":focus.list(input.bounds)])
            } else if op=="focus",let key=m["id"] as? String {
                cancelReading();input.release()
                guard (m["scope"] as? Int ?? 0)==focus.version else {
                    sendFocus("窗口已变化，请重选",reply:true);return
                }
                let error:String?
                if mobile != nil && (key=="narrow" || key=="refit") {
                    error=key=="narrow" ? "已按手机扩展屏布局":nil
                } else if key=="sidebar" || key=="body" {
                    error=focus.switchChat(toSidebar:key=="sidebar",on:input.bounds,visible:m["railVisible"] as? Bool,
                                           hover:input.hover(at:),click:input.clickTitle(at:))
                } else if key=="narrow" || key=="original" {
                    error=focus.adapt(m["ratio"] as? Double ?? 0,display:input.bounds,original:key=="original")
                } else if key=="refit" {
                    if m["phone"] as? Bool==true,let ratio=m["ratio"] as? Double {
                        focus.refit(ratio,on:input.bounds)
                    }
                    error=nil
                } else if key=="layout" {
                    focus.configurePhone(ratio:m["phone"] as? Bool==true ? m["ratio"] as? Double:nil,on:input.bounds)
                    error=nil
                } else {
                    error=focus.choose(key,on:input.bounds,phone:m["phone"] as? Bool==true ? m["ratio"] as? Double:nil)
                }
                tracking?.invalidate();tracking=nil
                if focus.engaged {
                    tracking=Timer.scheduledTimer(withTimeInterval:0.24,repeats:true) { [weak self] _ in self?.updateFocus() }
                    tracking?.tolerance=0.03
                }
                sendFocus(error,reply:true)
            } else if op=="anchor",now>=nextAnchor,let request=m["request"] as? Int,inspect(m) == .allowed {
                nextAnchor=now+0.1
                if let point=focus.anchor(on:input.bounds) {
                    p.send(["type":"anchor","epoch":epoch,"scope":focus.version,"request":request,"point":point])
                }
            }
            return
        }
        if op=="text" || op=="key" {
            var before:String?
            let reason:String?
            if !sharing || !whole || !control || !trusted || paused {
                reason="请在 Mac 共享整个屏幕并开启键鼠"
            } else if m["epoch"] as? UInt32 != epoch || (!inFlight.isEmpty && now-lastAck>=8) {
                reason="共享画面已改变或暂时没有响应"
            } else {
                let target=inspect(m)
                if target == .allowed,op=="key",m["code"] as? String=="Space",
                   let mods=m["mods"] as? Int,[2,6].contains(mods) {
                    before=Self.inputSourceID()
                }
                reason=target == .allowed ? input.type(m,expectedPID:focus.targetPID) : explain(target)
            }
            keyCount+=1
            keyReport=reason ?? "已投递第 \(keyCount) 次输入"
            if let request=m["request"] as? Int {
                let result:Message=["type":"inputResult","op":op,"request":request,"ok":reason==nil,"reason":reason ?? ""]
                if let before,reason==nil {
                    // Hold the normal key queue briefly while macOS switches IMEs.
                    let epoch=self.epoch,scope=focus.version
                    DispatchQueue.main.asyncAfter(deadline:.now()+0.24) { [weak self, weak p] in
                        guard let self,let p,self.client===p,self.epoch==epoch,self.focus.version==scope,
                              self.control,self.sharing,!self.locked,!self.paused else {return}
                        var reply=result
                        if let after=Self.inputSourceID(){reply["sourceChanged"]=before != after}
                        p.send(reply)
                    }
                } else {p.send(result)}
            }
            return
        }
        guard sharing,!paused else { return }
        if op == "ack",let id = m["id"] as? UInt32,let entry=inFlight[id] {
            let time=now
            if mobile != nil {frames.acknowledgeImage(id:id,drawn:m["drawn"] as? Bool == true)}
            if m["drawn"] as? Bool != false {
                if entry.motion {frames.acknowledge(sent:entry.time,at:time)}
                sent += 1
            }
            lastAck=time;inFlight.removeValue(forKey:id)
            if let data=buffered { buffered = nil;acceptFrame(data) }
            return
        }
        if op=="release" {input.release();return}
        guard whole, control, trusted, now-lastAck < 10 || inFlight.isEmpty,
              m["epoch"] as? UInt32 == epoch else {return}
        if op=="up" {
            input.release()
            if let tap=pendingTap,tap["tap"] as? Int == m["tap"] as? Int {
                probeEditor(tap,peer:p)
            }
            pendingTap=nil
            return
        }
        let target=inspect(m)
        guard target == .allowed else {
            if op=="down" || (op=="wheel" && m["picker"] as? Bool == true) {
                p.send(["type":"miss","epoch":epoch,"scope":focus.version,"cause":target.rawValue,
                        "detail":explain(target),"tap":m["tap"] as? Int ?? 0])
            }
            return
        }
        let packet=op=="down" ? focus.assistedTap(m,on:input.bounds):m
        if op=="down",m["press"] as? Bool == true,inspect(packet) != .allowed {return}
        if op=="down" {focus.watchPicker(packet,on:input.bounds)}
        let posted=input.handle(packet)
        if posted && (op=="wheel" || op=="move") {
            let vertical=op=="wheel" && abs(m["dy"] as? Double ?? 0)>abs(m["dx"] as? Double ?? 0)
            frames.noteMotion(vertical:vertical)
        }
        if op=="down" && !posted {focus.cancelPickerWatch()}
        if posted,op=="down",m["button"] as? Int == 0,m["count"] as? Int == 1,
           let tap=m["tap"] as? Int,tap>0 {pendingTap=packet}
    }
    // Send no more than two unacknowledged frames. A slow client only queues the latest one.
    @discardableResult private func acceptFrame(_ data:Data,motion:Bool=false)->UInt32? {
        guard !paused,sharing || choosing else {return nil}
        if let mobile,!mobile.canSend {
            stopShare("手机屏已变化，已停止共享");return nil
        }
        // Dependent patches may never be cached for a reconnect or a new
        // owner. A stale base always causes a fresh full image.
        let base=PhonePatch.baseID(data)
        if let base {
            guard mobile != nil,sharing,client?.patches==true,base==seq,inFlight.isEmpty,
                  !PhonePatch.isScroll(data) || client?.scrollCopy==true else {
                frames.acknowledgeImage(id:base,drawn:false)
                frames.resetBudget()
                return nil
            }
        }
        latest = base==nil ? data:nil
        guard sharing,!paused, let client else {return nil}
        if inFlight.count>=2 { buffered = data;return nil }
        seq &+= 1
        var packet = Data(capacity:data.count+8)
        for value in [epoch,seq] {
            var big = value.bigEndian
            withUnsafeBytes(of:&big) {packet.append(contentsOf:$0)}
        }
        packet.append(data)
        if inFlight.isEmpty {lastAck = now}
        inFlight[seq]=Flight(time:now,motion:motion)
        client.send(packet,.binary)
        return mobile != nil && client.patches ? seq:nil
    }
}

struct Dashboard:View {
    @StateObject private var host = WebHost()
    @State private var invite:NSImage?
    @State private var showCode=false
    private func showInvite() {
        guard !host.sharing,!host.choosing,let url=host.inviteLink() else {return}
        let encoder=CIFilter.qrCodeGenerator()
        encoder.message=Data(url.utf8)
        encoder.correctionLevel="M"
        guard let image=encoder.outputImage?.transformed(by:CGAffineTransform(scaleX:6,y:6)),
              let code=CIContext().createCGImage(image,from:image.extent) else {return}
        invite=NSImage(cgImage:code,size:NSSize(width:234,height:234))
        showCode=true
    }
    func box<Content:View>(@ViewBuilder _ body:()->Content)->some View {
        VStack(alignment:.leading,spacing:12,content:body).padding(16).frame(maxWidth:.infinity,alignment:.leading)
            .background(Color(nsColor:.textBackgroundColor),in:RoundedRectangle(cornerRadius:14))
    }
    var body: some View {
        VStack(alignment:.leading,spacing:18) {
            HStack {
                Image(nsImage:NSApplication.shared.applicationIconImage).resizable().frame(width:42,height:42).accessibilityHidden(true)
                Text("PocketMac Web").font(.title2.bold())
                Text("0.30.0").foregroundStyle(.secondary)
                Spacer()
                Circle().fill(host.dropped ? Color.orange : host.sharing ? Color.green : Color.secondary).frame(width:8,height:8)
                Text(host.locked ? "已锁屏" : host.dropped ? "已暂停" : host.sharing ? "共享中" : host.paired ? "已配对" : "等待连接").foregroundStyle(.secondary)
            }
            box {
                HStack {
                    Text("浏览器访问").font(.headline)
                    Spacer()
                    Button(host.lan == nil ? "开启局域网" : "关闭局域网") { host.toggleLAN() }.buttonStyle(.link)
                }
                HStack {
                    Text(host.local.link).textSelection(.enabled).font(.body.monospaced())
                    Spacer()
                    Button("打开本机网页") { NSWorkspace.shared.open(URL(string:host.local.link)!) }
                }
                if let lan = host.lan {
                    HStack {
                        Text(lan.link).font(.body.monospaced()).textSelection(.enabled)
                        Spacer()
                        if host.direct.enabled {
                            Button("扫码直连") {showInvite()}
                                .disabled(host.sharing || host.choosing)
                                .popover(isPresented:$showCode) {
                                    VStack(spacing:12) {
                                        Text("用手机相机扫码直连").font(.headline)
                                        if let invite { Image(nsImage:invite).interpolation(.none).padding(22).background(.white) }
                                        Text("3 分钟内有效，仅限一次。请勿转发。").font(.caption)
                                    }.padding(18)
                                }
                        }
                        Button(host.direct.enabled ? "复制直连链接":"复制局域网地址") {
                            guard let text=host.direct.enabled ? host.inviteLink():lan.link else {return}
                            showCode=false
                            NSPasteboard.general.clearContents();NSPasteboard.general.setString(text,forType:.string)
                        }
                    }
                }
                HStack {
                    Toggle("测试直连",isOn:Binding(get:{host.direct.enabled},set:{host.setDirect($0)})).toggleStyle(.switch)
                    Spacer()
                    Text(host.direct.enabled ? "新授权页面自动接管 · 关闭即撤销":"每次连接都需确认").font(.caption).foregroundStyle(.secondary)
                }
            }
            if !host.waiting.isEmpty {
                box {
                    Text(host.peerName + "  请求连接").font(.headline)
                    Text(host.waiting).font(.system(size:32,weight:.semibold,design:.monospaced))
                    Text(host.direct.enabled ? "核对四位数字。允许后，该浏览器可直接接管共享和键鼠。":"核对网页上的四位数字。确认后再选择共享的画面。").foregroundStyle(.secondary)
                    HStack {
                        Button("拒绝") {host.end("主机已拒绝请求")}
                        Spacer()
                        Button("数字相同，允许连接") {host.approve()}.buttonStyle(.borderedProminent)
                    }
                }
            } else if host.paired {
                box {
                    HStack {Label(host.peerName,systemImage:"safari").font(.headline);Spacer()
                        Button("断开",role:.destructive) {host.end()} }
                    if host.dropped {
                        Text(host.sharing ? "系统共享保留中，已停止传输画面并释放键鼠。":"已暂停连接。")
                        if host.controlBeforeDrop {
                            HStack {
                                Text("重连后恢复键鼠").foregroundStyle(.secondary)
                                Spacer()
                                Button("仅恢复画面") {host.setControl(false)}
                            }
                        }
                        Text("点「断开」可立即结束本次连接和共享。").font(.caption)
                    } else if host.trial != nil {
                        Text("仅在临时文本框测试网页输入，不共享屏幕。")
                        Button("结束键盘测试") {host.stopTrial()}
                    } else if host.sharing {
                        HStack {
                            Text(host.whole ? (host.focusedName.isEmpty ? (host.mobile == nil ? "整个屏幕" : "手机扩展屏") : "整屏 · 聚焦 " + host.focusedName) : "单个窗口 · 只读").lineLimit(1)
                            Text(host.size).foregroundStyle(.secondary)
                            Spacer();Text("\(host.fps) fps").monospacedDigit()
                        }
                        if host.whole {
                            if host.trusted {
                                Toggle("允许该浏览器操作鼠标和键盘",isOn:Binding(get:{host.control},set:{host.setControl($0)})).toggleStyle(.switch)
                            } else {
                                Button("授权辅助功能以启用键鼠") {host.grant()}
                            }
                        }
                        if !host.readReport.isEmpty {Text(host.readReport).font(.caption).foregroundStyle(.secondary)}
                        if !host.keyReport.isEmpty {Text(host.keyReport).font(.caption).foregroundStyle(.secondary).lineLimit(2)}
                        Button("停止共享") {host.stopShare("已停止共享")}
                    } else if let mobile=host.mobile {
                        Text(host.preparing ? "正在准备手机扩展屏…" : "PocketMac Mobile · \(mobile.plan.label) · 2×")
                        if !host.preparing && host.trusted {
                            HStack {
                                Menu("带入主窗口"){
                                    if host.mobileApps.isEmpty {Text("暂无可用主窗口")}
                                    ForEach(host.mobileApps,id:\.processIdentifier) { app in
                                        Button(app.localizedName ?? "应用"){host.bringMainWindow(app)}
                                    }
                                }.disabled(host.brought.count>=8).frame(maxWidth:160)
                                Button("刷新"){host.reloadMobileApps()}.buttonStyle(.link)
                                Spacer()
                                if !host.brought.isEmpty {
                                    Button("移回原屏 (\(host.brought.count))"){host.returnMobileWindows()}
                                }
                            }.disabled(host.choosing)
                        }
                        Text("可手动拖入。只选 PocketMac Mobile，整块扩展屏可见。停止时尝试还原带入的窗口。").font(.caption)
                        HStack {
                            Button("选择手机扩展屏") {host.choose(true)}.disabled(host.choosing || host.preparing)
                            Button("移除扩展屏") {host.stopShare("手机扩展屏已移除")}.disabled(host.choosing)
                        }
                    } else {
                        Text("选屏幕后可单独开启键鼠。仅共享窗口时，浏览器只读。").foregroundStyle(.secondary)
                        HStack {
                            Button("共享屏幕") {host.choose(true)}.buttonStyle(.borderedProminent)
                            Button("共享窗口") {host.choose(false)}
                            if host.trusted {Button("网页键盘测试"){host.startTrial()}}
                        }.disabled(host.choosing || host.dropped)
                        HStack {
                            Button("创建手机扩展屏（实验）") {host.prepareMobile()}
                            Text(host.screenPlan.label).font(.caption).monospacedDigit()
                            Toggle("宽窗口",isOn:$host.wideScreen)
                        }.disabled(host.choosing || host.dropped)
                        Text("会临时增加一台显示器，可能引起桌面重排。飞书等可选宽窗口。").font(.caption).foregroundStyle(.secondary)
                    }
                }
            } else {
                box {
                    HStack {
                        Label(host.locked ? "解锁 Mac 后再连接" : "从网页发起连接",systemImage:"link").font(.headline)
                        Spacer()
                        if host.trusted {Text("键鼠已授权").foregroundStyle(.secondary)}
                        else {Button("授权辅助功能") {host.grant()}.buttonStyle(.link)}
                    }
                    Text(host.direct.enabled ? "手机扫码即可连接。普通地址首次核对数字，之后新页面直接接管。首次共享仍需选屏并开启键鼠。":"在浏览器点击「连接 Mac」，在这里核对数字，再用系统选择器共享屏幕或窗口。").foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    if host.trusted && !host.locked {
                        HStack {
                            Button("键盘自检") {host.checkKeyboard()}.disabled(host.checking)
                            Text(host.checkResult).font(.callout).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if !host.notice.isEmpty {Text(host.notice).foregroundStyle(.orange).font(.callout)}
            Spacer(minLength:0)
            Label("窗口配置 · "+host.profileStatus,systemImage:"slider.horizontal.3")
                .font(.caption).foregroundStyle(.secondary)
            Text("HTTP 明文传输，仅限可信局域网。请勿共享密码或敏感信息。锁屏、关闭窗口或一小时后连接结束。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }.padding(22).frame(width:510).frame(minHeight:616)
            .onChange(of:host.sharing || host.choosing || host.paired || !host.direct.enabled || host.lan == nil) { _,_ in showCode=false;invite=nil }
            .onAppear {host.start()}
            .onDisappear {host.end("主机面板已关闭");NSApp.terminate(nil)}
    }
}

@main
struct DesktopWebApp:App {
    var body: some Scene {
        Window("PocketMac Web",id:"web-host") {Dashboard()}
            .windowResizability(.contentSize)
    }
}
