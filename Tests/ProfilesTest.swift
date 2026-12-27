import Foundation
typealias Message=[String:Any]
@main struct ProfilesTest {
    static func main() throws {
        let file=URL(fileURLWithPath:ProcessInfo.processInfo.environment["POCKETMAC_PROFILES"] ?? "WindowProfiles.json")
        let input=try Data(contentsOf:file)
        guard let config=WindowProfiles.decode(input) else {
            FileHandle.standardError.write(Data("WindowProfiles.json 校验未通过，请检查应用名称、字段、范围和侧栏规则。\n".utf8))
            exit(1)
        }
        if CommandLine.arguments.contains("--client-json") {
            let output:[String:Any]=["defaults":config.base.client,"overrides":config.overrides.mapValues(\.client),
                "apps":config.apps.mapValues(\.client)]
            FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject:output,options:[.sortedKeys]))
            return
        }
        if CommandLine.arguments.contains("--check-phone-compat") {
            guard !WindowProfiles.defaults.base.crop,!config.base.crop,config.overrides.values.allSatisfy({!$0.crop}),
                  !config.render(for:"com.openai.chat").crop,
                  !config.render(for:"com.openai.codex").crop,
                  !config.render(for:"com.google.antigravity").crop else {
                FileHandle.standardError.write(Data("当前配置启用了主机端裁剪，不能作为手机兼容版发布。\n".utf8))
                exit(1)
            }
            print("Phone compatibility: all focused windows use full frames with client-side crop")
        }
        if CommandLine.arguments.contains("--check-feishu") {
            // Dimensions observed on this Mac. Exercise the loaded rule, not
            // a copy of its thresholds. Never inspect a user's conversations.
            let rule=config.render(for:"com.electron.lark")
            let display=CGRect(x:0,y:0,width:1920,height:1080)
            func pair(_ id:UInt32,_ width:Int,_ height:Int)->[VisibleWindow] {
                let rect=CGRect(x:25,y:45,width:width,height:height)
                return [id,id+1].map { VisibleWindow(pid:100000,id:$0,frame:rect,layer:0) }
            }
            let main=pair(1,974,957)
            let extra=pair(3,700,678)+pair(5,1440,810)
            for order in [main+extra,extra+main,Array((main+extra).reversed())] {
                let cards=VisibleWindow.cards(order,on:display,rule:rule)
                guard cards.count==1,let card=cards.first,card.frame==main[0].frame,
                      card.primarySurface(in:order,hit:2).id==2,
                      VisibleWindow.cards(extra,on:display,rule:rule).isEmpty else {
                    FileHandle.standardError.write(Data("飞书校准失败，六个窗口应只保留 974 × 957 主窗口。\n".utf8))
                    exit(1)
                }
            }
            guard rule.views.count==2,rule.layout["base"]?.buttons?.map(\.action)==[.view0,.view1],
                  abs(rule.splitAt-423)<=rule.splitOverlap,
                  !rule.autoFit || WindowFocus.phoneSize(main[0].frame.size,ratio:390.0/776,rule:rule)==main[0].frame.size else {
                FileHandle.standardError.write(Data("飞书校准失败，检查双栏按钮、分隔线与适配宽度。\n".utf8))
                exit(1)
            }
            print("Feishu: 6 surfaces, 3 orders, 1 main card, no auxiliary fallback and 974 × 957 split passed")
        }
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        defer {try? FileManager.default.removeItem(at:folder)}
        let url=folder.appendingPathComponent("WindowProfiles.json")
        var store=ProfileStore(url:url)
        precondition(!store.poll())
        try input.write(to:url,options:.atomic)
        _=store.poll()
        precondition(store.active==config && !store.poll())
        var json=try JSONSerialization.jsonObject(with:input) as! [String:Any]
        var apps=json["apps"] as! [String:[String:Any]]
        // Test switching trigger in both directions on the same ProfileStore.
        var chatRules=apps
        chatRules["ChatGPT"]!["trigger"]="hoverLeft"
        chatRules["ChatGPT"]!["x"]=1
        chatRules["ChatGPT"]!["yFraction"]=0.5
        chatRules["ChatGPT"]!.removeValue(forKey:"y")
        json["apps"]=chatRules
        try JSONSerialization.data(withJSONObject:json).write(to:url,options:.atomic)
        _=store.poll()
        precondition(store.active[.chatGPT].trigger == .hoverLeft)
        chatRules["ChatGPT"]!["trigger"]="toggleLeft"
        chatRules["ChatGPT"]!["x"]=100
        chatRules["ChatGPT"]!["y"]=23
        chatRules["ChatGPT"]!.removeValue(forKey:"yFraction")
        json["apps"]=chatRules
        try JSONSerialization.data(withJSONObject:json).write(to:url,options:.atomic)
        precondition(store.poll() && store.active[.chatGPT].trigger == .toggleLeft)
        let toggleConfig=store.active
        precondition(toggleConfig[.chatGPT].client["buttonX"] as? Double == 100)
        for (key,value) in [("x",1),("x",65),("x",128),("y",0),("y",70)] {
            var invalid=chatRules
            invalid["ChatGPT"]![key]=value
            json["apps"]=invalid
            try JSONSerialization.data(withJSONObject:json).write(to:url,options:.atomic)
            precondition(!store.poll() && store.active==toggleConfig)
        }
        try input.write(to:url,options:.atomic)
        _=store.poll()
        precondition(store.active==config)
        print("ChatGPT: live trigger migration, button bounds and last valid config passed")
        let adjusted=config[.antigravity].width==215 ? 210:215
        apps["Antigravity"]!["width"]=adjusted
        json["apps"]=apps
        try JSONSerialization.data(withJSONObject:json).write(to:url,options:.atomic)
        precondition(store.poll() && store.active[.antigravity].width==Double(adjusted))
        let good=store.active
        for (key,value) in [("trigger","bad" as Any),("trigger","hoverLeft"),("x",29),("y",0),("maxScale",9),("closeMs",-1)] {
            var bad=apps
            bad["Antigravity"]!["trigger"]="toggleLeft"
            bad["Antigravity"]![key]=value
            json["apps"]=bad
            try JSONSerialization.data(withJSONObject:json).write(to:url,options:.atomic)
            precondition(!store.poll() && store.active==good)
        }
        try Data("{".utf8).write(to:url,options:.atomic)
        precondition(!store.poll() && store.active==good)
        try input.write(to:url,options:.atomic)
        precondition(store.poll() && store.active==config)
        var generic=try JSONSerialization.jsonObject(with:input) as! [String:Any]
        generic["defaults"]=["minWidth":410,"maxWidth":720,"quality":0.94,"toolbarMs":2400]
        generic["overrides"]=["com.example.Window":["minWidth":565,"lossless":false,"views":[["name":"列表","x":0,"y":0.3,"width":0.4]]]]
        try JSONSerialization.data(withJSONObject:generic).write(to:url,options:.atomic)
        _=store.poll()
        let tuned=store.active
        let window=tuned.render(for:"com.example.Window")
        precondition(window.quality==0.94 && window.toolbarMs==2400 && !window.lossless && window.views.count==1)
        precondition(tuned.render(for:nil).minWidth==410 && tuned.render(for:"com.example.window").lossless)
        precondition(WindowFocus.phoneSize(CGSize(width:900,height:850),ratio:0.45,rule:window).width==565)
        for patch in [["quality":1.1] as [String:Any],["minWidth":850],["maxSide":9999],["toolbarMs":0],
                      ["lossless":3],["typo":3],["views":[["name":"坏","width":0,"x":1,"y":1]]]] {
            generic["overrides"]=["com.example.Window":patch]
            try JSONSerialization.data(withJSONObject:generic).write(to:url,options:.atomic)
            precondition(!store.poll() && store.active==tuned)
        }
        // A valid app patch inherits individual properties. Misspellings,
        // commands, invalid enum values or labels must leave the old rule intact.
        let bar=[["action":"content","title":"内容"],["action":"history","title":"历史"]]
        generic["defaults"]=["minAspect":0.60,"maxAspect":0.78,"compactWidth":380,
            "layout":["base":["buttons":bar,"fontSize":16,"edgeSwipe":true] as [String:Any],
                      "compact":["icons":false]]]
        generic["overrides"]=["com.example.Window":["layout":["base":["position":"top","fontSize":13],
            "landscape":["initialZoom":1.75,"centerX":0.3]]]]
        try JSONSerialization.data(withJSONObject:generic).write(to:url,options:.atomic)
        precondition(store.poll())
        let styled=store.active
        let resolved=styled.render(for:"com.example.Window")
        precondition(resolved.layout["base"]?.buttons?.first?.action == .content)
        precondition(resolved.layout["compact"]?.icons==false && resolved.layout["base"]?.edgeSwipe==true)
        precondition(resolved.layout["base"]?.fontSize==13 && styled.base.layout["base"]?.fontSize==16)
        precondition(resolved.layout["base"]?.position == .top && resolved.layout["landscape"]?.initialZoom==1.75)
        precondition(WindowFocus.phoneSize(CGSize(width:800,height:800),ratio:0.36,rule:resolved).width==480)
        precondition(WindowFocus.phoneSize(CGSize(width:800,height:800),ratio:0.90,rule:resolved).width==624)
        precondition(JSONSerialization.isValidJSONObject(resolved.client))
        let zone=["minWidth":390,"maxWidth":599,"minHeight":400,"left":128,"right":15,"bottom":56,"height":84]
        let wide=zone.merging(["minWidth":600,"maxWidth":8192,"left":310]){_,v in v}
        let custom=RenderRule().applying(["editorZones":[zone,wide]])!
        precondition(custom.client["editorZones"]==nil)
        for width in [390,470,500,599,600,680,880,1280] {
            let window=CGRect(x:-1120,y:36,width:width,height:640)
            func hit(_ x:CGFloat,_ bottom:CGFloat)->Bool {
                custom.editorZones.contains{$0.contains(CGPoint(x:window.minX+x,y:window.maxY-bottom),in:window)}
            }
            let left:CGFloat=width<600 ? 128:310
            precondition(hit(left+8,100) && hit(window.width-20,58))
            precondition(!hit(left-8,100) && !hit(45,90) && !hit(window.width-8,80))
            precondition(!hit(left+8,35) && !hit(left+8,145) && !hit(left+8,640))
        }
        var global=generic
        global["defaults"]=["editorZones":[zone]]
        precondition(WindowProfiles.decode(try! JSONSerialization.data(withJSONObject:global))==nil)
        print("Custom editor: 8 widths, offset display, contacts, chat log, toolbar, window edges and global exclusion passed")
        let desktop=WindowFocus()
        precondition(desktop.applyProfiles(styled) && !desktop.applyProfiles(styled))
        let desktopUI=desktop.state(.zero)["render"] as! [String:Any]
        precondition((desktopUI["layout"] as? NSDictionary)?.isEqual(styled.base.client["layout"])==true)
        let invalid:[[String:Any]]=[
            ["windowMode":"first"],["minCardWidth":10],["minCardHeight":0],["splitAt":42],["splitOverlap":-4],
            ["editorZones":[zone.merging(["left":-1]){_,v in v}]],
            ["editorZones":[zone.merging(["botom":55]){_,v in v}]],
            ["editorZones":[zone.merging(["height":Int.max]){_,v in v}]],
            ["editorZones":Array(repeating:zone,count:5)],
            ["layout":["base":["inputShortcut":"arbitrary"]]],["layout":["base":["keyHeight":75]]],
            ["layout":["base":["numberRow":"yes"]]],
            ["minAspect":1.1],["maxAspect":0.45],["compactWidth":50],["layout":["tiny":[:]]],
            ["layout":["base":["fontSize":10]]],["layout":["compact":["zoomStep":0]]],
            ["layout":["base":["typo":17]]],["layout":["base":["position":"left"]]],
            ["layout":["base":["buttons":[bar[0],bar[0]]]]],
            ["layout":["base":["buttons":[["action":"keyboard","title":""]]]]],
            ["layout":["base":["buttons":[["action":"keyboard","title":"键盘","script":"bad"]]]]],
            ["layout":["base":["buttons":[["action":"command","title":"拒绝"]]]]],
            ["layout":["base":["historySpeed":5]]],["layout":["base":["initialZoom":7]]],
            ["layout":["base":["centerX":-1]]],["layout":["base":["edgeSwipe":"true"]]]]
        for patch in invalid {
            generic["overrides"]=["com.example.Window":patch]
            try JSONSerialization.data(withJSONObject:generic).write(to:url,options:.atomic)
            precondition(!store.poll() && store.active==styled)
        }
        print("Layouts: app inheritance, responsive UI, focus aspect, serialization and \(invalid.count) invalid reloads passed")
        generic.removeValue(forKey:"defaults");generic.removeValue(forKey:"overrides")
        precondition(WindowProfiles.decode(try! JSONSerialization.data(withJSONObject:generic))?.base==RenderRule())
        print("Render rules: v0.18 compatibility, exact bundle matching, inheritance, view bookmarks, invalid reload and custom phone widths passed")
        print("Profiles: load, tune, reject wrong trigger/geometry, partial write and recovery passed")
        var recovery=try JSONSerialization.jsonObject(with:input) as! [String:Any]
        var stream=recovery
        stream.removeValue(forKey:"stream")
        precondition(WindowProfiles.decode(try! JSONSerialization.data(withJSONObject:stream))?.stream==StreamPolicy())
        let valid=["maxFPS":24,"motionSide":1600,"motionQuality":0.77,"motionMs":200,"refineMs":290,"resumePreview":false] as [String:Any]
        stream["stream"]=valid
        try JSONSerialization.data(withJSONObject:stream).write(to:url,options:.atomic)
        _=store.poll()
        let tunedStream=StreamPolicy(maxFPS:24,motionSide:1600,motionQuality:0.77,motionMs:200,refineMs:290,resumePreview:false)
        precondition(store.active.stream==tunedStream)
        for bad:Any in [NSNull(),true,[],["fps":30],["slowAckMs":49],["slowSide":1921],["adaptive":1],["phonePatches":1],["phoneScroll":1],["phoneFPS":61],["phoneFPS":14],["phoneScreenWidth":1101],["resumePreview":1],["fastHalfScale":1],["motionMs":-1],["maxFPS":true],["maxFPS":31],
                        ["motionSide":4000],["motionQuality":0.98],["refineMs":100]] as [Any] {
            stream["stream"]=bad
            try JSONSerialization.data(withJSONObject:stream).write(to:url,options:.atomic)
            precondition(!store.poll() && store.active.stream==tunedStream)
        }
        for value in [false,true] {
            stream["stream"]=["phoneScroll":value,"phonePatches":true]
            try JSONSerialization.data(withJSONObject:stream).write(to:url,options:.atomic)
            _=store.poll()
            precondition(store.active.stream.phoneScroll==value && store.active.stream.phonePatches)
        }
        print("Stream: legacy defaults, hot updates, scroll toggle, invalid profiles retained previous values")
        recovery.removeValue(forKey:"reconnectMinutes")
        precondition(WindowProfiles.decode(try! JSONSerialization.data(withJSONObject:recovery))?.reconnectMinutes==30)
        for minutes in [1,10,30] {
            recovery["reconnectMinutes"]=minutes
            try JSONSerialization.data(withJSONObject:recovery).write(to:url,options:.atomic)
            _=store.poll()
            precondition(store.active.reconnectMinutes==minutes)
        }
        for bad:Any in [0,-1,31,true,"10",0.5,NSNull()] as [Any] {
            recovery["reconnectMinutes"]=bad
            try JSONSerialization.data(withJSONObject:recovery).write(to:url,options:.atomic)
            precondition(!store.poll() && store.active.reconnectMinutes==30)
        }
        print("Recovery settings: legacy default, live updates, invalid changes rejected")
        var direct=DirectAccess()
        let invitation=direct.invite(now:0)!
        let grant=direct.admit(invitation,now:1)!
        precondition(direct.admit(invitation,now:2)==nil)
        precondition(direct.admit(grant,now:3)==grant)
        let expired=direct.invite(now:5)!
        precondition(direct.admit(expired,now:185)==nil)
        direct.reset(enabled:false)
        precondition(direct.admit(grant,now:186)==nil && direct.invite(now:187)==nil && direct.register()==nil)
        direct.reset(enabled:true)
        precondition(direct.admit(grant,now:188)==nil && direct.register() != nil)
        print("Direct: one-time invitation, trusted browser, expiration, disabling and reset passed")
    }
}
