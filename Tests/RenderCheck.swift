import AppKit
import WebKit

// Local calibration image + the real client. No pairing or remote input.
@main final class RenderCheck:NSObject,NSApplicationDelegate,WKNavigationDelegate,NSWindowDelegate {
    static func main(){
        let app=NSApplication.shared,delegate=RenderCheck()
        app.delegate=delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate){app.run()}
    }
    private let window=NSWindow(contentRect:NSRect(x:0,y:0,width:390,height:760),
                                styleMask:[.titled,.closable,.resizable],backing:.buffered,defer:false)
    func windowWillClose(_ notification:Notification) {NSApp.terminate(nil)}
    @objc private func testVisibility(){
        window.orderOut(nil)
        DispatchQueue.main.asyncAfter(deadline:.now()+35){[weak self] in
            self?.window.makeKeyAndOrderFront(nil)
        }
    }
    func applicationDidFinishLaunching(_ notification:Notification){
        let config=WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let browser=WKWebView(frame:window.contentView!.bounds,configuration:config)
        browser.navigationDelegate=self
        window.contentView=browser
        window.title="PocketMac · WebKit 离线画面检查"
        window.delegate=self
        let control=NSTitlebarAccessoryViewController()
        control.layoutAttribute = .right
        control.view=NSButton(title:"暂离 35 秒",target:self,action:#selector(testVisibility))
        (control.view as? NSButton)?.sizeToFit()
        window.addTitlebarAccessoryViewController(control)
        window.isReleasedWhenClosed=false
        window.center()
        window.makeKeyAndOrderFront(nil)
        guard let file=Bundle.main.url(forResource:"index",withExtension:"html") else {NSApp.terminate(nil);return}
        browser.loadFileURL(file,allowingReadAccessTo:file.deletingLastPathComponent())
        #if RENDER_CHECK
        let speed=NSTitlebarAccessoryViewController()
        speed.layoutAttribute = .right
        speed.view=NSButton(title:"测编码",target:self,action:#selector(measure(_:)))
        (speed.view as? NSButton)?.sizeToFit()
        window.addTitlebarAccessoryViewController(speed)
        let motion=NSTitlebarAccessoryViewController()
        motion.layoutAttribute = .right
        motion.view=NSButton(title:"测滑动",target:self,action:#selector(compareMotion(_:)))
        (motion.view as? NSButton)?.sizeToFit()
        window.addTitlebarAccessoryViewController(motion)
        #endif
        DispatchQueue.main.asyncAfter(deadline:.now()+150){NSApp.terminate(nil)}
    }
    #if RENDER_CHECK
    @objc private func compareMotion(_ sender:NSButton){
        guard let browser=window.contentView as? WKWebView, browser.url?.isFileURL==true else {return}
        sender.isEnabled=false
        window.title="PocketMac · WebKit 离线画面检查 · 滑动测试中"
        DispatchQueue.global(qos:.userInitiated).async {
            let levels=FrameQualityTest.compareMotion()
            let metrics=levels.map { item -> [String:Any] in
                ["quality":item.quality,"size":item.bytes.count,"median":item.p50,"p95":item.p95,"mae":item.error,"bytes":item.bytes.base64EncodedString()]
            }
            DispatchQueue.main.async {
                guard levels.count==4 else {
                    self.window.title="PocketMac · WebKit 离线画面检查 · 无法编码校准图"
                    sender.isEnabled=true
                    return
                }
                browser.callAsyncJavaScript("return await runMotionCheck(levels)",
                    arguments:["levels":metrics],in:nil,in:.page){ result in
                    let status:String
                    switch result {
                    case .success:status="滑动测试结束"
                    case .failure(let error):status="滑动测试失败 "+error.localizedDescription
                    }
                    self.window.title="PocketMac · WebKit 离线画面检查 · "+status
                    sender.isEnabled=true
                }
            }
        }
    }
    @objc private func measure(_ sender:NSButton){
        sender.isEnabled=false
        window.title="PocketMac · WebKit 离线画面检查 · 测速中"
        DispatchQueue.global(qos:.userInitiated).async {
            let report="重连首帧 · "+FrameQualityTest.benchmark(resuming:true)+" · 滑动 · "+FrameQualityTest.benchmark()
            DispatchQueue.main.async {
                self.window.title="PocketMac · WebKit 离线画面检查 · "+report
                sender.isEnabled=true
            }
        }
    }
    #endif
    func webView(_ webView:WKWebView,decidePolicyFor action:WKNavigationAction,decisionHandler:@escaping (WKNavigationActionPolicy)->Void){
        decisionHandler(action.request.url?.isFileURL==true ? .allow:.cancel)
    }
}
