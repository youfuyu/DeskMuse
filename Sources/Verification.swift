import AppKit
import DeskMuseTasks

extension App {
    func verify() {
        precondition(panel.isVisible && !panel.isOpaque && !panel.canBecomeKey && !panel.isKeyWindow)
        let menu = NSMenu()
        menuNeedsUpdate(menu)
        selectItem(menu.items.first!)
        precondition(settingsWindow?.isVisible == true)
        precondition(settingsWindow?.title == "DeskMuse · 设置")
        precondition(menu.items.last?.title == "退出 DeskMuse")
        precondition(Bundle.main.bundleIdentifier == "io.github.youfuyu.DeskMuse")
        precondition(Bundle.main.executableURL?.lastPathComponent == "DeskMuse")
        let contextMenu = buildPetContextMenu()
        precondition(contextMenu.items.contains { $0.representedObject as? String == "aiChat" })
        precondition(contextMenu.items.contains { $0.representedObject as? String == "settings" })
        try! verifyPackages()
        try! verifyClientHooks()
        try! verifyAIChat(menu)
        settingsWindow?.close()
        for i in menu.items.last(where:{$0.submenu != nil})!.submenu!.items {
            selectItem(i)
            panel.display()
            precondition(view.image === catalog.pictures[Pose(rawValue:String((i.representedObject as! String).dropFirst(5)))!])
        }
        model.send(.sleep,at:now)
        render()
        func toggle(_ key:String) {
            if key == "visible" {
                togglePetVisibility()
            } else {
                setBoolPreference(key,!prefs.bool(forKey:key))
            }
        }
        precondition(model.asleep && timer == nil)
        if !reduceMotion && animation.clips[.sleeping]?[.body] != nil {
            precondition(view.loopPose == .sleeping)
            for key in ["pause","dream","reduce","visible"] {
                toggle(key)
                precondition(view.loopPose == nil && timer == nil && model.asleep)
                toggle(key)
                precondition(view.loopPose == .sleeping && timer == nil)
            }
        }
        view.finish(false)
        precondition(model.pose == .greet && !model.asleep && view.loopPose == nil)
        show(.working)
        if !reduceMotion && animation.clips[.working]?[.body] != nil {
            precondition(view.loopPose == .working)
            toggle("typing")
            precondition(view.loopPose == nil)
            toggle("typing")
            precondition(view.loopPose == .working)
            view.begin()
            precondition(view.loopPose == nil && timer == nil)
            view.finish(true)
            precondition(view.loopPose == nil)
        }
        // A layer behind an opaque face would pass frame loading checks but never be visible.
        show(.rest)
        panel.display()
        func eyePixels(_ name:String?) -> Data {
            view.displayFrame(animation.layer(for:.rest,action:.blink,frame:name))
            CATransaction.flush()
            let ctx = CGContext(data:nil,width:512,height:512,bitsPerComponent:8,bytesPerRow:0,
                                space:CGColorSpace(name:CGColorSpace.sRGB)!,
                                bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.scaleBy(x:512/size,y:512/size)
            view.layer!.render(in:ctx)
            let crop = ctx.makeImage()!
            return NSBitmapImageRep(cgImage:crop).representation(using:.png,properties:[:])!
        }
        if let blink = animation.clips[.rest]?[.blink] {
            let openEye = eyePixels(nil)
            precondition(blink.frames.contains { eyePixels($0) != openEye })
            precondition(eyePixels(nil) == openEye)
        }
        for key in ["visible","pass","pause"] {
            let i = menu.items.first { $0.representedObject as? String == key }!
            selectItem(i)
            if key == "visible" { precondition(!panel.isVisible && timer == nil) }
            if key == "pass" { precondition(panel.ignoresMouseEvents) }
            if key == "pause" { precondition(timer == nil) }
            selectItem(i)
        }
        precondition(panel.isVisible && !panel.ignoresMouseEvents && timer != nil)
        show(.idea)
        if !reduceMotion && animation.clips[.idea]?[.blink] != nil { precondition(motion.deadline.isFinite) }
        for key in ["reduce","pause","visible"] {
            toggle(key)
            precondition(motion.deadline.isInfinite && motion.player.frame == nil)
            toggle(key)
        }
        model.feedback = 0.25
        show(.idea)
        let expectsLine = !(catalog.styles[catalog.resolve(.idea).rawValue]?.line.isEmpty ?? true)
        precondition(bubble.isVisible == expectsLine)
        DispatchQueue.main.asyncAfter(deadline:.now()+0.6) { [self] in
            precondition(model.pose == model.expressions.base && !bubble.isVisible)
            Task { @MainActor in
                if !reduceMotion {
                    await verifyGestures()
                    if catalog.travel { await verifyTravel(menu) }
                }
                print("PASS: \(catalog.poses.count) menu poses, panel, hide, pass-through, pause, restore, motion controls, typing, sleep, wake, feedback timer")
                prefs.removePersistentDomain(forName:"io.github.youfuyu.DeskMuse.verify")
                selectItem(menu.items.last!)
            }
        }
    }

    private func verifyGestures() async {
        func toggle(_ key:String) {
            setBoolPreference(key,!prefs.bool(forKey:key))
        }
        model.feedback = 3.5
        for pose in [Pose.happy,.idea] {
            guard let clip = animation.clips[pose]?[.gesture], clip.duration < 1.8 else { continue }
            show(pose)
            let start = now
            var seen = Set<String>()
            var sawAccent = false
            while let name = motion.gestureFrame {
                precondition(now-start < 2 && model.pose == pose)
                let cel = animation.layer(for:pose,action:.gesture,frame:name)
                precondition(cel != nil && view.showing(cel!))
                seen.insert(name)
                if motion.overlayFrame != nil { sawAccent = true }
                try? await Task.sleep(nanoseconds:25_000_000)
            }
            precondition(!seen.isEmpty && view.showingOriginal)
            if seen.count == Set(clip.frames).count && clip.overlays?.isEmpty == false { precondition(sawAccent) }
            show(pose)
            precondition(motion.gestureFrame == clip.frames.first)
            toggle("gesture")
            precondition(motion.gestureFrame == nil && view.showingOriginal)
            toggle("gesture")
            toggle("accent")
            precondition(motion.gestureFrame != nil && motion.overlayFrame == nil)
            toggle("accent")
            view.begin()
            precondition(view.showingOriginal && timer == nil)
            view.finish(true)
        }
        show(.happy)
        show(.working)
        if animation.clips[.working]?[.body] != nil { precondition(view.loopPose == .working && motion.gestureFrame == nil) }
        reset()
        print("PASS: happy and idea cels, paired accents, replay, original art restoration and interruption")
    }

    private func verifyTravel(_ menu:NSMenu) async {
        func chooseMenu(_ key:String) {
            menuNeedsUpdate(menu)
            let item = menu.items.first { $0.representedObject as? String == key }!
            precondition(item.isEnabled)
            selectItem(item)
        }
        let origin = panel.frame.origin
        for key in ["turn","stroll"] {
            let start = now
            chooseMenu(key)
            precondition(trip != nil && timer != nil && view.loopPose == nil)
            var directions = Set<String>()
            var distance:CGFloat = 0
            while let current = trip {
                precondition(now-start < 18 && panel.frame.origin.y == origin.y)
                precondition(abs(panel.frame.origin.x-current.frame.x) <= 1 && current.picture != nil)
                directions.insert(String(current.frame.name.prefix { $0 != "-" }))
                distance = max(distance,abs(panel.frame.origin.x-origin.x))
                try? await Task.sleep(nanoseconds:30_000_000)
            }
            precondition(panel.frame.origin == origin && !model.asleep && timer != nil)
            if key == "turn" { precondition(distance == 0 && directions == ["turn"]) }
            else { precondition(distance > 0 && directions == ["left","right","turn"]) }
        }
        setBoolPreference("wander",true)
        let lastInteraction = model.last
        nextWalk = now + 0.05
        render()
        for _ in 0..<50 {
            if trip != nil { break }
            try? await Task.sleep(nanoseconds:30_000_000)
        }
        precondition(trip != nil && model.last == lastInteraction)
        view.begin()
        precondition(trip == nil && timer == nil)
        view.finish(true)
        setBoolPreference("wander",false)
        for key in ["stopTrip","pause","reduce","visible"] {
            chooseMenu("turn")
            if key == "stopTrip" { chooseMenu("stopTrip") }
            else if key == "visible" { togglePetVisibility() }
            else { setBoolPreference(key,!prefs.bool(forKey:key)) }
            precondition(trip == nil)
            if key == "visible" { togglePetVisibility() }
            else if key != "stopTrip" { setBoolPreference(key,!prefs.bool(forKey:key)) }
        }
        print("PASS: turn in place, two-way walk, return to origin, auto walk, drag and menu interruption")
    }
}

extension App {
    // Exercise a real second pack in the isolated --verify environment only.
    private func verifyPackages() throws {
        defer { try? FileManager.default.removeItem(at:store.home) }
        let demo = store.home.appendingPathComponent("fixture")
        let original = catalog!
        try store.exportPose(.reading,from:original,to:demo.appendingPathComponent("Poses/custom"))
        let task = TaskProfile(name:"测试任务",working:"custom")
        let profile = CharacterInfo(version:1,id:"test-fixture",name:"测试角色",defaultPose:"custom",tasks:["job":task])
        try PackFiles.write(profile,to:demo.appendingPathComponent("character.json"))
        activate(try store.install(demo))
        precondition(catalog.poses.count == 1 && !catalog.travel && settingsWindow?.isVisible == true)
        for id in taskLibrary.definitions.keys {
            precondition(taskMapping.profiles[id] != nil)
        }
        localTasks.send(TaskEvent(task:"job",run:"verify-job-1",action:.start))
        precondition(taskCenter.engine.foreground?.task == "job" && model.pose.rawValue == "custom")
        activate(try store.load(CharacterStore.builtinID))
        precondition(catalog.info.id == original.info.id && taskCenter.engine.foreground?.task == "job" && model.pose == .working)
        let localRun = taskCenter.engine.foreground!.key.run
        let customTask = userTasks.appendingPathComponent("job")
        try FileManager.default.createDirectory(at:customTask,withIntermediateDirectories:true)
        let file = customTask.appendingPathComponent("task.json")
        try PackFiles.write(TaskProfile(name:"本地测试",working:"reading"),to:file)
        try reloadTasks()
        precondition(model.pose == .reading && taskCenter.engine.foreground?.key.run == localRun)
        try Data("{}".utf8).write(to:file)
        do { try reloadTasks(); preconditionFailure("Invalid task accepted") } catch is PackError {}
        precondition(taskMapping.profiles["job"]?.name == "本地测试" && model.pose == .reading)
        try FileManager.default.removeItem(at:customTask)
        try reloadTasks()
        precondition(model.pose == .working && taskCenter.engine.foreground?.key.run == localRun)
        print("PASS: local task reload, active run preservation and invalid definition rollback")
        localTasks.send(TaskEvent(task:"job",run:localRun,action:.cancel))
        let first = LocalTaskSource(id:"demo-a"), second = LocalTaskSource(id:"demo-b")
        precondition(taskCenter.connect(first) && taskCenter.connect(second))
        taskMapping = TaskMapping(profiles:["a":TaskProfile(name:"前台任务",working:"tea"),
                                           "job":TaskProfile(name:"后台任务",working:"reading")])
        second.send(TaskEvent(task:"job",run:"1",action:.start))
        first.send(TaskEvent(task:"a",run:"1",action:.start))
        precondition(model.pose == .tea && view.image === catalog.pictures[catalog.resolve(.tea)])
        first.send(TaskEvent(task:"a",run:"1",action:.success))
        precondition(model.pose == .reading && view.image === catalog.pictures[catalog.resolve(.reading)])
        let pending = timer
        first.send(TaskEvent(task:"a",run:"1",action:.failure))
        precondition(timer === pending && !model.speaking && taskCenter.engine.foreground?.task == "job")
        taskCenter.disconnect(first.sourceID)
        taskCenter.disconnect(second.sourceID)
        precondition(taskCenter.engine.runs.isEmpty && model.taskPose == nil)
        print("PASS: independent sources, immediate task handoff, stale events and disconnect")
        activate(try store.change(.idea,in:catalog,source:catalog.files[.tea]))
        show(.idea)
        precondition(motion.gestureFrame == nil && view.showingOriginal)
        activate(try store.change(.idea,in:catalog,source:nil))
        precondition(catalog.replaced.isEmpty)
        print("PASS: role switch, active task remapping, single pose override and restore")
    }

    private func verifyAIChat(_ menu: NSMenu) throws {
        defer {
            chatWindow?.close()
            try? FileManager.default.removeItem(at: store.home)
        }
        menuNeedsUpdate(menu)
        let chatItem = menu.items.first { $0.representedObject as? String == "aiChat" }!
        selectItem(chatItem)
        precondition(chatWindow?.isVisible == true && chatWindow?.title == "DeskMuse · AI 对话")
        func verifyFront(_ window: DeskMuseWindow) {
            precondition(window.isVisible && !window.isMiniaturized)
            precondition(window.collectionBehavior.contains([.moveToActiveSpace, .fullScreenAuxiliary]))
            precondition(window.level.rawValue > NSWindow.Level.floating.rawValue)
            precondition(NSApp.orderedWindows.first(where: { $0 === settingsWindow || $0 === chatWindow }) === window)
        }
        verifyFront(chatWindow!)
        for tab in SettingsTab.allCases {
            openSettings(tab: tab)
            precondition(settingsWindow?.isVisible == true && settingsState?.selectedTab == tab)
        }
        verifyFront(settingsWindow!)
        precondition(chatWindow?.level == .normal)
        openAIChat()
        verifyFront(chatWindow!)
        precondition(settingsWindow?.level == .normal)
        openAISettings()
        verifyFront(settingsWindow!)
        print("PASS: settings and chat come forward on open and repeated activation")
        setPetOpacity(80)
        precondition(abs(panel.alphaValue - 0.8) < 0.01)
        setPetOpacity(100)
        precondition(abs(panel.alphaValue - 1.0) < 0.01)

        var providerA = AIProviderTemplate.openai.makeProfile()
        providerA.apiKey = "sk-verify-only"
        let providerB = AIProviderTemplate.ollama.makeProfile()
        try aiSession.saveConfig(AIChatConfig(activeProviderID: providerA.id, providers: [providerA, providerB]))
        let attrs = try FileManager.default.attributesOfItem(atPath: aiSession.store.url.path)
        let mode = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
        precondition((mode & 0o777) == 0o600)
        aiSession.selectProvider(providerB.id)
        precondition(aiSession.activeProvider.id == providerB.id && aiSession.activeProvider.isReady)

        aiTasks.begin(run: "verify-chat-1")
        precondition(model.pose == .thinking)
        aiTasks.markWorking(run: "verify-chat-1")
        precondition(model.pose == .working)
        // Default chat completion shows linked emotion pose with no text bubble on the pet.
        pendingChatOutcome = ChatReplyOutcome(snippet: nil, emotion: .happy)
        aiTasks.finish(run: "verify-chat-1", success: true)
        precondition(model.pose == .happy && model.speaking && !bubble.isVisible)

        // Opt-in reply bubble still renders snippet when explicitly provided.
        aiTasks.begin(run: "verify-chat-bubble")
        pendingChatOutcome = ChatReplyOutcome(snippet: "测试回复摘录", emotion: .idea)
        aiTasks.finish(run: "verify-chat-bubble", success: true)
        precondition(model.pose == .idea && model.speaking && bubble.isVisible && label.stringValue == "测试回复摘录")

        // Concurrent foreground task must drop AI chat's bubble outcome without leaking.
        localTasks.send(TaskEvent(task: "work", run: "verify-work-bg", action: .start))
        aiTasks.begin(run: "verify-chat-concurrent")
        pendingChatOutcome = ChatReplyOutcome(snippet: "不应串台的旧摘录", emotion: .shy)
        aiTasks.finish(run: "verify-chat-concurrent", success: true)
        precondition(pendingChatOutcome == nil && model.pose == .working)
        localTasks.send(TaskEvent(task: "work", run: "verify-work-bg", action: .success))
        precondition(model.pose == .happy && label.stringValue != "不应串台的旧摘录")

        aiTasks.begin(run: "verify-chat-2")
        aiTasks.finish(run: "verify-chat-2", success: false)
        precondition(model.pose == .confused && model.speaking && !bubble.isVisible)

        aiTasks.begin(run: "verify-chat-3")
        aiTasks.cancel(run: "verify-chat-3")
        precondition(model.taskPose == nil && taskCenter.engine.runs.isEmpty)
        reset()
        print("PASS: unified settings center, multi-provider AI chat, 0600 storage, emotion pose and concurrent bubble isolation")
    }
}
