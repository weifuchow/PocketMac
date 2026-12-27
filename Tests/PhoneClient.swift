import AppKit
import WebKit

// Touch-only browser panel. The Mac focus must stay on the tested document.
// Never take the keyboard away from the app this browser is meant to control.
final class PhonePanel:NSPanel {
    override var canBecomeKey:Bool {false}
    override var canBecomeMain:Bool {false}
}
final class TouchView:WKWebView {
    override func acceptsFirstMouse(for event:NSEvent?)->Bool {true}
}
// Local QA browser. No injection, bridge, synthetic touches or auto-pairing.
// Exercise the same page, CSP, four-digit pairing and WebSocket as Safari.
@main final class PhoneClient:NSObject,NSApplicationDelegate,WKNavigationDelegate,NSWindowDelegate {
    static func main() {
        let app=NSApplication.shared,delegate=PhoneClient()
        app.delegate=delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) {app.run()}
    }
    let window=PhonePanel(contentRect:NSRect(x:0,y:0,width:390,height:810),
                        styleMask:[.titled,.closable,.resizable,.nonactivatingPanel],backing:.buffered,defer:false)
    // Ordering the only panel out is not a user request to quit. Keep the
    // non-persistent WebKit process alive until the actual window is closed.
    func windowWillClose(_ notification:Notification) {NSApp.terminate(nil)}
    private var loads=0
    private var returns=0
    private var terminated=0
    private func updateTitle() {
        window.title="PocketMac · WebKit 390 · PID \(ProcessInfo.processInfo.processIdentifier) · 加载 \(loads) · 返回 \(returns) · 中止 \(terminated)"
    }
    func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!) {loads+=1;updateTitle()}
    func webViewWebContentProcessDidTerminate(_ webView:WKWebView) {terminated+=1;updateTitle()}
    private let storage=WKWebsiteDataStore.nonPersistent()
    private var pages=[WKWebView]()
    private let controls=NSStackView()
    private let next=NSButton(title:"新页面",target:nil,action:nil)
    private var page=0
    @objc private func switchPage(){
        if pages.count<2 {
            let config=WKWebViewConfiguration()
            config.websiteDataStore=storage
            let web=TouchView(frame:.zero,configuration:config)
            web.navigationDelegate=self
            pages.append(web)
            window.contentView!.addSubview(web)
            web.load(URLRequest(url:URL(string:"http://127.0.0.1:48765/")!))
        }
        page=pages.count==1 ? 0:1-page
        for (index,web) in pages.enumerated() {
            web.isHidden=index != page
            web.frame=window.contentView!.bounds.insetBy(dx:0,dy:0)
            web.frame.origin.y=34
            web.frame.size.height=max(1,web.frame.height-34)
            web.autoresizingMask=[.width,.height]
        }
        next.title=pages.count==1 ? "新页面":page==0 ? "查看页面二":"查看页面一"
    }
    @objc private func hideForTest(){
        // Exercise WKWebView visibility natively, with no injected scripts.
        window.orderOut(nil)
        DispatchQueue.main.asyncAfter(deadline:.now()+35) { [weak self] in
            guard let self else {return}
            self.returns+=1;self.updateTitle()
            self.window.orderFrontRegardless()
        }
    }
    @objc private func reloadPage(){pages[page].reload()}
    @objc private func quitTest(){NSApp.terminate(nil)}
    func applicationDidFinishLaunching(_ notification:Notification) {
        next.target=self;next.action=#selector(switchPage)
        controls.frame=NSRect(x:0,y:0,width:390,height:34)
        controls.orientation = .horizontal
        controls.alignment = .centerY
        controls.distribution = .equalCentering
        controls.autoresizingMask=[.width]
        controls.addArrangedSubview(next)
        controls.addArrangedSubview(NSButton(title:"暂离 35 秒",target:self,action:#selector(hideForTest)))
        controls.addArrangedSubview(NSButton(title:"刷新",target:self,action:#selector(reloadPage)))
        controls.addArrangedSubview(NSButton(title:"结束本机测试",target:self,action:#selector(quitTest)))
        window.contentView!.addSubview(controls)
        window.delegate=self
        updateTitle()
        window.isReleasedWhenClosed=false;window.level = .floating;window.hidesOnDeactivate=false
        if let area=NSScreen.main?.visibleFrame {
            window.setFrame(NSRect(x:area.maxX-402,y:area.minY+10,width:390,height:min(area.height-20,840)),display:true)
        }
        window.becomesKeyOnlyIfNeeded=true;window.orderFrontRegardless()
        switchPage()
    }
    func webView(_ webView:WKWebView,decidePolicyFor action:WKNavigationAction,
                 decisionHandler:@escaping (WKNavigationActionPolicy)->Void) {
        decisionHandler(action.request.url?.absoluteString=="http://127.0.0.1:48765/" ? .allow:.cancel)
    }
}
