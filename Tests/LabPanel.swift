import AppKit
import WebKit

// This diagnostic app has no HTTP server and never installs an input hook.
@MainActor final class LabPanel:NSObject,WKScriptMessageHandler,WKNavigationDelegate,NSWindowDelegate {
    private let panel=NSWindow(contentRect:NSRect(x:0,y:0,width:810,height:500),
        styleMask:[.titled,.closable],backing:.buffered,defer:false)
    private let report=NSTextField(wrappingLabelWithString:"")
    private let button=NSButton()
    private var view:WKWebView!
    private var seq=0
    var breakNextBase=false
    private var brokenID:Int?
    private(set) var rejectedBrokenBase=false
    private var inFlight=[Int:TimeInterval]()
    private var sizes=[Int:(patch:Bool,count:Int,scroll:Bool)]()
    private(set) var copiedRows=false
    private(set) var verifiedCopy=false
    var acknowledge:((UInt32,Bool)->Void)?
    private(set) var fullBytes=0
    private(set) var patchBytes=0
    var pressure:((Bool)->Void)?
    var painted:((TimeInterval,TimeInterval)->Void)?
    private var started=false
    var begin:(()->Void)?
    var result:(([Int])->Void)?
    var close:(()->Void)?
    func show(){
        panel.title="PocketMac · 手机扩展屏自检"
        panel.isReleasedWhenClosed=false;panel.delegate=self
        let height=min(740,max(500,(NSScreen.screens.first?.visibleFrame.height ?? 540)-40))
        panel.setContentSize(NSSize(width:810,height:height))
        let root=panel.contentView!
        let offset=floor((height-500)/2)
        let config=WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(self,name:"paint")
        view=WKWebView(frame:NSRect(x:0,y:0,width:390,height:height),configuration:config)
        view.navigationDelegate=self
        root.addSubview(view)
        let title=NSTextField(labelWithString:"真实扩展屏 · 2× 显示")
        title.font = .systemFont(ofSize:22,weight:.semibold)
        title.frame=NSRect(x:414,y:432+offset,width:372,height:34);root.addSubview(title)
        let detail=NSTextField(wrappingLabelWithString:"短暂增加一台显示器，可能引起桌面重排。仅采集本工具的测试窗口，不开启整屏共享或键鼠。退出时移除临时屏。")
        detail.textColor = .secondaryLabelColor
        detail.frame=NSRect(x:414,y:351+offset,width:366,height:70);root.addSubview(detail)
        report.frame=NSRect(x:414,y:66+offset,width:380,height:298)
        report.font = .monospacedSystemFont(ofSize:12,weight:.regular)
        report.isSelectable=true;root.addSubview(report)
        button.frame=NSRect(x:410,y:22+offset,width:156,height:38)
        button.bezelStyle = .rounded;button.title="开始自检";button.target=self
        button.action=#selector(run);button.isEnabled=false;root.addSubview(button)
        panel.center();panel.makeKeyAndOrderFront(nil)
        guard let url=Bundle.main.url(forResource:"Lab",withExtension:"html") else {return}
        view.loadFileURL(url,allowingReadAccessTo:url)
    }
    func windowWillClose(_ notification:Notification) {close?();NSApp.terminate(nil)}
    func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!) {
        button.isEnabled=true;log("已就绪 · 未创建显示器")
    }
    @objc private func run(){
        if started {close?();NSApp.terminate(nil);return}
        started=true;button.isEnabled=false;report.stringValue="";begin?()
    }
    func log(_ line:String){
        report.stringValue += line+"\n"
    }
    func showFrame(_ data:Data)->UInt32? {
        guard inFlight.count<2 else {return nil}
        seq+=1
        inFlight[seq]=ProcessInfo.processInfo.systemUptime
        sizes[seq]=(PhonePatch.baseID(data) != nil,data.count,PhonePatch.isScroll(data))
        if inFlight.count==2 {pressure?(true)}
        // Fault injection is isolated to this local bridge. Give the real
        // decoder a mismatched dependency; it must request a fresh image.
        var packet=data
        if breakNextBase,PhonePatch.baseID(data) != nil {
            breakNextBase=false;brokenID=seq
            packet[4] ^= 1
        }
        view.callAsyncJavaScript("displayFrame(encoded,id)",arguments:["encoded":packet.base64EncodedString(),"id":seq],in:nil,in:.page){[weak self] outcome in
            if case .failure=outcome {self?.log("WebKit 未收到测试帧")}
        }
        return UInt32(seq)
    }
    func userContentController(_ userContentController:WKUserContentController,didReceive message:WKScriptMessage){
        guard message.name=="paint",let values=message.body as? [Int],values.count==7 else {return}
        guard let sent=inFlight.removeValue(forKey:values[0]) else {return}
        if brokenID==values[0] {rejectedBrokenBase=values[1]==0}
        acknowledge?(UInt32(values[0]),values[1]>0)
        pressure?(false)
        guard let size=sizes.removeValue(forKey:values[0]) else {return}
        if values[1]>0 {
            patchBytes=size.patch ? size.count:0
            if !size.patch {fullBytes=size.count}
            painted?(sent,ProcessInfo.processInfo.systemUptime)
            copiedRows=size.scroll
            verifiedCopy=values[6]==1
            result?(Array(values.prefix(6)))
        }
    }
    func complete(_ text:String){
        log(text);button.title="关闭自检";button.isEnabled=true
    }
}
