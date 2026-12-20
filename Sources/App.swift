import AppKit
import DeskMuseTasks
import HookBridge
import ServiceManagement

enum LaunchGuard {
    /// Detects launches directly from a mounted DMG volume or Gatekeeper App Translocation path.
    static func isUninstalledVolumeOrTranslocated(_ bundlePath: String) -> Bool {
        bundlePath.hasPrefix("/Volumes/") || bundlePath.contains("/AppTranslocation/")
    }

    /// Returns another live instance sharing the same bundle identifier, if any.
    static func otherRunningInstance(bundleID: String?, currentPID: pid_t) -> NSRunningApplication? {
        guard let bundleID, !bundleID.isEmpty else { return nil }
        return NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first {
            !$0.isTerminated && $0.processIdentifier != currentPID
        }
    }

    /// Zero-payload notification name used by a duplicate launch to wake an existing LSUIElement instance.
    static func reopenNotificationName(bundleID: String?) -> Notification.Name? {
        guard let bundleID, !bundleID.isEmpty else { return nil }
        return Notification.Name("\(bundleID).reopen")
    }

    static func notifyExistingInstanceAndActivate(_ existing: NSRunningApplication, bundleID: String?) {
        if let name = reopenNotificationName(bundleID: bundleID) {
            DistributedNotificationCenter.default().postNotificationName(
                name,
                object: nil,
                userInfo: nil,
                deliverImmediately: true
            )
        }
        existing.activate()
    }
}

/// Only the focused utility window should sit above the floating pet and its bubble.
class DeskMuseWindow: NSWindow {
    private static let foregroundLevel = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)

    private func raiseAbovePet() {
        // During activation the previous window may never have become key.
        for case let other as DeskMuseWindow in NSApp.windows where other !== self {
            other.level = .normal
        }
        level = Self.foregroundLevel
    }

    func present() {
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        if isMiniaturized { deminiaturize(nil) }
        // Activation of an accessory app may finish after the menu or hotkey callback.
        raiseAbovePet()
        NSApp.activate()
        makeKeyAndOrderFront(nil)
        orderFrontRegardless()
    }

    override func becomeKey() {
        super.becomeKey()
        raiseAbovePet()
    }

    override func resignKey() {
        super.resignKey()
        level = .normal
    }
}

@main @MainActor
final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    static func main() {
        let app = NSApplication.shared
        let delegate = App()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
    let panel = PetPanel(), bubble = PetPanel(), view = PetView()
    let label = NSTextField(labelWithString:"")
    let prefs = CommandLine.arguments.contains("--verify")
        ? UserDefaults(suiteName:"io.github.youfuyu.DeskMuse.verify")! : UserDefaults.standard
    let status = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
    var settingsWindow: DeskMuseWindow?
    var settingsState: SettingsCenterState?
    var chatWindow: DeskMuseWindow?
    var catalog: Catalog!
    var model = Behavior()
    let taskCenter = TaskCenter()
    let localTasks = LocalTaskSource()
    let aiTasks = AIChatTaskSource()
    lazy var aiSession = AIChatSession(store: AIConfigStore(home: store.home), taskSource: aiTasks)
    lazy var hookStore = ClientHookStore(home: store.home)
    var hookConfig = ClientHookConfig()
    let globalHotkey = GlobalHotkey()
    var pendingChatOutcome: ChatReplyOutcome?
    var customBubbleLine: String?
    var suppressBubble = false
    private var bubbleVisibleTarget = false
    let hooks = ClientHookSource(portName:CommandLine.arguments.contains("--verify")
        ? HookPort.name+".verify."+String(ProcessInfo.processInfo.processIdentifier) : HookPort.name)
    var taskLibrary = TaskLibrary()
    var taskMapping = TaskMapping(profiles:[:])
    var timer: Timer?
    var animation: AnimationLibrary { catalog.animation }
    var store = CharacterStore(builtin:Bundle.main.resourceURL!.appendingPathComponent("Characters/"+CharacterStore.builtinID),home:
        CommandLine.arguments.contains("--verify") ? FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        : FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("DeskMuse"))
    var motion = Motion()
    var trip: Journey?
    var nextWalk = Double.infinity
    var mayMove: Bool { effectiveVisible && !paused && !held && !reduceMotion && model.taskPose == nil }
    private var autoDeadline: Double {
        // Preserve the due time across idle poses. Leave room for a full round trip.
        guard catalog.travel, nextWalk.isFinite, mayMove, prefs.bool(forKey:"wander"), model.canStroll,
              model.deadline - max(now,nextWalk) > 10 else { return .infinity }
        return nextWalk
    }
    var reduceMotion: Bool {
        prefs.bool(forKey:"reduce") || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
    var held = false
    var visible = true
    var autoHiddenForFullscreen = false
    var effectiveVisible: Bool { visible && !autoHiddenForFullscreen }
    var paused: Bool { prefs.bool(forKey:"pause") }
    var size: CGFloat { CGFloat(max(100,min(280,prefs.integer(forKey:"size")))) }
    var petOpacity: CGFloat { CGFloat(max(60,min(100,prefs.integer(forKey:"opacity")))) / 100.0 }
    var now: Double { ProcessInfo.processInfo.systemUptime }
    var screens: [CGRect] { NSScreen.screens.map(\.visibleFrame) }

    func applicationDidResignActive(_ notification: Notification) {
        settingsWindow?.level = .normal
        chatWindow?.level = .normal
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if CommandLine.arguments.contains("--verify") {
            prefs.removePersistentDomain(forName:"io.github.youfuyu.DeskMuse.verify")
            for key in ["pass","pause"] { prefs.set(false,forKey:key) }
            prefs.set(10,forKey:"sleep")
            prefs.set(true,forKey:"lines")
            prefs.set(true,forKey:"blink")
            prefs.set(true,forKey:"accent")
            prefs.set(false,forKey:"reduce")
            prefs.set(false,forKey:"wander")
            prefs.set(100,forKey:"opacity")
            prefs.set(false,forKey:"hideFullscreen")
        } else {
            if let existing = LaunchGuard.otherRunningInstance(
                bundleID: Bundle.main.bundleIdentifier,
                currentPID: ProcessInfo.processInfo.processIdentifier
            ) {
                LaunchGuard.notifyExistingInstanceAndActivate(existing, bundleID: Bundle.main.bundleIdentifier)
                NSApp.terminate(nil)
                return
            }
            if LaunchGuard.isUninstalledVolumeOrTranslocated(Bundle.main.bundlePath) {
                let alert = NSAlert()
                alert.messageText = "请先将 DeskMuse 安装到「应用程序」目录"
                alert.informativeText = "当前正从磁盘镜像或临时隔离路径运行（\(Bundle.main.bundlePath)）。请先将 DeskMuse.app 拖入「/Applications」，再从「应用程序」打开，避免更新或开机自启异常。"
                alert.addButton(withTitle: "退出并打开应用程序目录")
                alert.addButton(withTitle: "仍要继续运行")
                NSApp.activate()
                if alert.runModal() == .alertFirstButtonReturn {
                    NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications"))
                    NSApp.terminate(nil)
                    return
                }
            }
            if let reopenName = LaunchGuard.reopenNotificationName(bundleID: Bundle.main.bundleIdentifier) {
                DistributedNotificationCenter.default().addObserver(
                    self,
                    selector: #selector(handleReopenNotification(_:)),
                    name: reopenName,
                    object: nil
                )
            }
            prefs.importPreviousSettings()
        }
        prefs.register(defaults:["hooksEnabled":true,"size":160,"opacity":100,"hideFullscreen":false,"top":true,"idle":true,"sleep":10,"lines":true])
        do {
            try store.migrateBuiltinID(prefs)
            catalog = try store.load(prefs.string(forKey:"activeCharacter") ?? CharacterStore.builtinID)
        }
        catch {
            let problem = error
            do { catalog = try Catalog(store.builtin) }
            catch { NSAlert(error:error).runModal(); NSApp.terminate(nil); return }
            let alert = NSAlert()
            alert.messageText = "角色资源未能载入，已暂用内置原版"
            alert.informativeText = problem.localizedDescription
            alert.runModal()
        }

        do {
            taskLibrary = try TaskLibrary(folder:bundledTasks)
            taskLibrary = try taskLibrary.includingUserTasks(from:userTasks,store:store)
        } catch {
            NSAlert(error:error).runModal()
        }
        prefs.register(defaults:["blink":true,"accent":true,"typing":true,"dream":true,"gesture":true])
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(accessibilityChanged),
            name:NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,object:nil)
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(systemDidWake),
            name:NSWorkspace.didWakeNotification,object:nil)
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(activeSpaceOrAppChanged),
            name:NSWorkspace.activeSpaceDidChangeNotification,object:nil)
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(activeSpaceOrAppChanged),
            name:NSWorkspace.didActivateApplicationNotification,object:nil)
        installEditShortcuts()
        let container = NSView()
        panel.contentView = container
        container.addSubview(view)
        view.wantsLayer = true
        view.contextMenuProvider = { [weak self] in self?.buildPetContextMenu() ?? NSMenu() }
        view.doubleClick = { [weak self] in
            guard let self else { return }
            self.held = false
            if self.aiSession.config.doubleClickOpensChat {
                self.model.cancelUserFeedback(at: self.now)
                self.customBubbleLine = nil
                self.suppressBubble = false
                self.render()
                self.openAIChat()
            } else {
                self.show(self.model.asleep ? .greet : self.model.pickClickPose())
            }
        }
        view.begin = { [unowned self] in
            held = true
            render()
        }
        view.finish = { [unowned self] dragged in
            held = false
            if dragged { position(panel.frame.origin); reset() }
            else { show(model.asleep ? .greet : model.pickClickPose()) }
        }
        bubble.ignoresMouseEvents = true
        bubble.hasShadow = true
        let box = NSView()
        box.wantsLayer = true
        box.layer?.backgroundColor = NSColor(red:0.99,green:0.97,blue:0.93,alpha:0.97).cgColor
        box.layer?.cornerRadius = 15
        box.layer?.borderColor = NSColor(red:0.24,green:0.41,blue:0.31,alpha:0.16).cgColor
        box.layer?.borderWidth = 0.8
        bubble.contentView = box
        label.textColor = NSColor(red:0.19,green:0.32,blue:0.21,alpha:1)
        label.font = .systemFont(ofSize:13,weight:.medium)
        box.addSubview(label)
        status.button?.image = makeMenuBarIcon()
        status.button?.image?.accessibilityDescription = "DeskMuse 桌宠"
        status.button?.toolTip = "DeskMuse · "+catalog.info.name
        let menu = NSMenu()
        menu.delegate = self
        status.menu = menu
        let saved = prefs.string(forKey:"origin").map { NSPointFromString($0) }
        position(saved)
        reset()
        panel.orderFrontRegardless()
        connectTaskSources()
        if CommandLine.arguments.contains("--settings") { openSettings(tab: .general) }
        if CommandLine.arguments.contains("--verify") { verify() }
    }
    @objc private func accessibilityChanged(_ note:Notification) { render() }

    @objc private func systemDidWake(_ note:Notification) {
        guard catalog != nil else { return }
        if !screens.isEmpty { position(panel.frame.origin) }
        if !model.asleep && model.taskPose == nil && !paused {
            model.reset(at: now)
        }
        updateFullscreenVisibility()
        render()
    }

    @objc private func activeSpaceOrAppChanged(_ note:Notification) {
        guard catalog != nil else { return }
        updateFullscreenVisibility()
    }

    func updateFullscreenVisibility() {
        let shouldHide = prefs.bool(forKey: "hideFullscreen") && isOtherAppFullscreen()
        guard shouldHide != autoHiddenForFullscreen else { return }
        autoHiddenForFullscreen = shouldHide
        if effectiveVisible {
            panel.orderFrontRegardless()
            if !paused && !model.asleep { model.update(now) }
        } else {
            panel.orderOut(nil)
        }
        render()
    }

    private func isOtherAppFullscreen() -> Bool {
        guard !CommandLine.arguments.contains("--verify"),
              let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              front.bundleIdentifier != "com.apple.finder" else { return false }
        let targetScreen = panel.screen?.frame ?? NSScreen.main?.frame ?? .zero
        guard targetScreen.width > 0 && targetScreen.height > 0 else { return false }
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return false
        }
        let pid = front.processIdentifier
        for entry in list {
            guard (entry[kCGWindowOwnerPID as String] as? Int32) == pid,
                  (entry[kCGWindowLayer as String] as? Int) == 0,
                  let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: boundsDict) else { continue }
            if abs(rect.width - targetScreen.width) <= 2 && abs(rect.height - targetScreen.height) <= 2 {
                return true
            }
        }
        return false
    }

    var launchAtLoginEnabled: Bool {
        guard !CommandLine.arguments.contains("--verify") else { return false }
        return SMAppService.mainApp.status == .enabled
    }

    func setLaunchAtLogin(_ enabled: Bool) -> String? {
        guard !CommandLine.arguments.contains("--verify") else { return nil }
        do {
            if enabled {
                try SMAppService.mainApp.register()
                if SMAppService.mainApp.status == .requiresApproval {
                    return "已在系统登录项登记，请在「系统设置 → 通用 → 登录项」中允许 DeskMuse。"
                }
            } else {
                try SMAppService.mainApp.unregister()
            }
            return nil
        } catch {
            return "更新开机自启动失败：\(error.localizedDescription)"
        }
    }

    private func makeMenuBarIcon() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.labelColor.setFill()
            NSColor.labelColor.setStroke()

            // Left botanical leaf
            let leftLeaf = NSBezierPath()
            leftLeaf.move(to: NSPoint(x: 8.6, y: 4.8))
            leftLeaf.curve(to: NSPoint(x: 2.3, y: 11.4), controlPoint1: NSPoint(x: 4.4, y: 5.0), controlPoint2: NSPoint(x: 2.1, y: 7.7))
            leftLeaf.curve(to: NSPoint(x: 8.6, y: 6.7), controlPoint1: NSPoint(x: 5.4, y: 10.6), controlPoint2: NSPoint(x: 7.9, y: 9.0))
            leftLeaf.close()
            leftLeaf.fill()

            // Right botanical leaf
            let rightLeaf = NSBezierPath()
            rightLeaf.move(to: NSPoint(x: 9.4, y: 4.8))
            rightLeaf.curve(to: NSPoint(x: 15.7, y: 11.4), controlPoint1: NSPoint(x: 13.6, y: 5.0), controlPoint2: NSPoint(x: 15.9, y: 7.7))
            rightLeaf.curve(to: NSPoint(x: 9.4, y: 6.7), controlPoint1: NSPoint(x: 12.6, y: 10.6), controlPoint2: NSPoint(x: 10.1, y: 9.0))
            rightLeaf.close()
            rightLeaf.fill()

            // Short stem joining the twin leaves
            let stem = NSBezierPath()
            stem.lineWidth = 1.45
            stem.lineCapStyle = .round
            stem.move(to: NSPoint(x: 9.0, y: 6.2))
            stem.line(to: NSPoint(x: 8.6, y: 2.2))
            stem.stroke()

            // Four-point muse inspiration spark nestled above the leaves
            let spark = NSBezierPath()
            let cx: CGFloat = 9.0, cy: CGFloat = 13.2
            let outer: CGFloat = 3.6, inner: CGFloat = 1.05
            spark.move(to: NSPoint(x: cx, y: cy + outer))
            spark.curve(to: NSPoint(x: cx + outer, y: cy), controlPoint1: NSPoint(x: cx + inner, y: cy + inner), controlPoint2: NSPoint(x: cx + inner, y: cy + inner))
            spark.curve(to: NSPoint(x: cx, y: cy - outer), controlPoint1: NSPoint(x: cx + inner, y: cy - inner), controlPoint2: NSPoint(x: cx + inner, y: cy - inner))
            spark.curve(to: NSPoint(x: cx - outer, y: cy), controlPoint1: NSPoint(x: cx - inner, y: cy - inner), controlPoint2: NSPoint(x: cx - inner, y: cy - inner))
            spark.curve(to: NSPoint(x: cx, y: cy + outer), controlPoint1: NSPoint(x: cx - inner, y: cy + inner), controlPoint2: NSPoint(x: cx - inner, y: cy + inner))
            spark.close()
            spark.fill()
            return true
        }
        image.isTemplate = true
        return image
    }

    private func showBubblePanel(frame: CGRect, level: NSWindow.Level) {
        let shouldAnimate = !CommandLine.arguments.contains("--verify") && !reduceMotion && !bubble.isVisible
        bubbleVisibleTarget = true
        bubble.setFrame(frame, display: true)
        bubble.level = level
        if shouldAnimate {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0
                bubble.animator().alphaValue = 0
            }
            bubble.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.16
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                bubble.animator().alphaValue = 1
            }
        } else {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0
                bubble.animator().alphaValue = 1
            }
            bubble.orderFrontRegardless()
        }
    }

    private func hideBubblePanel(immediate: Bool = false) {
        bubbleVisibleTarget = false
        guard bubble.isVisible else { return }
        if immediate || CommandLine.arguments.contains("--verify") || reduceMotion {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0
                bubble.animator().alphaValue = 1
            }
            bubble.orderOut(nil)
            return
        }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            bubble.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.bubbleVisibleTarget else { return }
                self.bubble.orderOut(nil)
                self.bubble.alphaValue = 1
            }
        })
    }

    @objc func handleReopenNotification(_ notification: Notification) {
        handleReopen()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        handleReopen()
        return true
    }

    func handleReopen() {
        guard catalog != nil else { return }
        if !visible {
            togglePetVisibility()
        } else {
            panel.orderFrontRegardless()
        }
        if !paused && !model.asleep {
            show(catalog.resolve(.greet))
        }
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        guard catalog != nil, !screens.isEmpty else { return }
        position(panel.frame.origin)
        render()
    }
    func position(_ point: CGPoint?) {
        let origin = Geometry.fit(point,size,screens)
        panel.setFrame(NSRect(origin:origin,size:NSSize(width:size,height:size)),display:true)
        prefs.set(NSStringFromPoint(origin),forKey:"origin")
    }
    func reset() {
        customBubbleLine = nil
        suppressBubble = false
        model.expressions = catalog.choices(prefs)
        taskMapping = taskLibrary.mapping(for:catalog)
        model.random = prefs.bool(forKey:"idle")
        model.sleepMinutes = prefs.integer(forKey:"sleep")
        model.reset(at:now,taskPose:taskMapping.active(taskCenter.engine.foreground))
        render(restart:true)
    }
    func show(_ p:Pose) {
        customBubbleLine = nil
        suppressBubble = false
        model.send(.userInteraction(p),at:now)
        render(restart:true)
    }
    func setBoolPreference(_ key: String, _ value: Bool) {
        prefs.set(value, forKey: key)
        if key == "hideFullscreen" {
            updateFullscreenVisibility()
        } else if key == "pause" {
            if !paused && !model.asleep { model.update(now) }
            render()
        } else if ["top","pass","lines","reduce","blink","accent","typing","dream","gesture","wander"].contains(key) {
            render()
        } else {
            reset()
        }
        syncSettingsUI()
    }
    func setPetOpacity(_ percent: Int) {
        let clamped = max(60, min(100, percent))
        prefs.set(clamped, forKey: "opacity")
        panel.alphaValue = petOpacity
        syncSettingsUI()
    }
    func setPetSize(_ pt: Int) {
        let clamped = max(100, min(280, pt))
        var point = panel.frame.origin
        point.x += (size - CGFloat(clamped)) / 2
        prefs.set(clamped, forKey: "size")
        position(point)
        if model.asleep || model.pose == .working || model.pose == .sleeping {
            if effectiveVisible && !paused && !model.asleep { model.update(now) }
            render()
        } else {
            reset()
        }
        syncSettingsUI()
    }
    func setSleepTimeout(_ minutes: Int) {
        prefs.set(minutes, forKey: "sleep")
        reset()
        syncSettingsUI()
    }
    func togglePetVisibility() {
        visible.toggle()
        if effectiveVisible { panel.orderFrontRegardless() } else { panel.orderOut(nil) }
        if model.asleep || model.pose == .working || model.pose == .sleeping {
            if effectiveVisible && !paused && !model.asleep { model.update(now) }
            render()
        } else {
            reset()
        }
        syncSettingsUI()
    }
    func movePetHome() {
        visible = true
        autoHiddenForFullscreen = false
        position(nil)
        panel.orderFrontRegardless()
        if model.asleep || model.pose == .working || model.pose == .sleeping {
            if !paused && !model.asleep { model.update(now) }
            render()
        } else {
            reset()
        }
        syncSettingsUI()
    }
    private func installEditShortcuts() {
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        appMenu.addItem(withTitle: "退出 DeskMuse", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = NSMenuItem(title: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redo)
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)
        NSApp.mainMenu = mainMenu
    }
    func startTrip(_ kind:Trip, automatic:Bool = false) {
        guard catalog.travel, mayMove, let screen = panel.screen?.visibleFrame,
              let route = Route(kind,origin:panel.frame.origin,size:size,screen:screen),
              let journey = Journey(route,root:catalog.root,now:{ self.now }) else {
            nextWalk = .infinity
            render()
            return
        }
        if !automatic { model.reset(at:now) }
        timer?.invalidate()
        timer = nil
        nextWalk = .infinity
        hideBubblePanel(immediate: true)
        motion = Motion()
        view.displayFrame(nil)
        view.breathe(false)
        trip = journey
        drawStep()
    }

    private func drawStep() {
        guard let trip else { return }
        panel.setFrameOrigin(CGPoint(x:trip.frame.x,y:trip.route.origin.y))
        view.showStill(trip.picture)
        schedule()
    }

    private func interruptTrip() {
        guard trip != nil else { return }
        trip = nil
        prefs.set(NSStringFromPoint(panel.frame.origin),forKey:"origin")
        view.showStill(nil)
    }

    func render(restart:Bool = false) {
        interruptTrip()
        if !mayMove || !prefs.bool(forKey:"wander") || model.asleep {
            nextWalk = .infinity
        } else if restart || !nextWalk.isFinite {
            nextWalk = now + .random(in:120...240)
        }
        timer?.invalidate()
        timer = nil
        let active = effectiveVisible && !held && !paused && !model.asleep
        panel.level = prefs.bool(forKey:"top") ? .floating : .normal
        panel.ignoresMouseEvents = prefs.bool(forKey:"pass")
        panel.alphaValue = petOpacity
        let visual = catalog.resolve(model.pose)
        let style = catalog.styles[visual.rawValue]!
        view.frame = CGRect(x:0,y:-style.offset*size/512,width:size,height:size)
        view.image = catalog.pictures[visual]
        let bodyEnabled = effectiveVisible && !held && !paused && !reduceMotion &&
            animation.clips[visual]?[.body] != nil && (!model.asleep || visual == .sleeping) &&
            (visual != .working || prefs.bool(forKey:"typing")) &&
            (visual != .sleeping || prefs.bool(forKey:"dream"))
        view.setBody(bodyEnabled ? visual : nil,using:animation)
        view.breathe(active && !reduceMotion && model.pose != .sleeping && view.loopPose == nil)
        refreshMotion(restart:restart)
        if !model.speaking {
            customBubbleLine = nil
            suppressBubble = false
        }
        guard active else {
            hideBubblePanel(immediate: held || !effectiveVisible)
            return
        }
        let bubbleText = customBubbleLine ?? style.line
        if model.speaking && !suppressBubble && !bubbleText.isEmpty && prefs.bool(forKey:"lines") {
            label.stringValue = bubbleText
            label.sizeToFit()
            let w = ceil(label.frame.width)+26
            label.setFrameOrigin(.init(x:13,y:8))
            let f = panel.frame
            let s = panel.screen?.visibleFrame ?? screens.first ?? f
            let y = f.maxY+34 > s.maxY ? f.minY-34 : f.maxY
            showBubblePanel(frame: CGRect(x:max(s.minX,min(f.midX-w/2,s.maxX-w)),y:y,width:w,height:32), level: panel.level)
        } else {
            hideBubblePanel()
        }
        schedule()
    }

    func refreshMotion(restart:Bool = false) {
        let visual = catalog.resolve(model.pose)
        let active = effectiveVisible && !held && !paused && !model.asleep && !reduceMotion
        let enabled = Set([Action.blink,.accent,.gesture].filter { active && prefs.bool(forKey:$0.rawValue) })
        let clips = animation.playbackClips(for:visual,gestures:enabled.contains(.gesture))
        let wasGesturing = motion.gestureFrame != nil
        motion.update(pose:visual, clips:clips, enabled:enabled, at:now, restart:restart)
        if motion.gestureFrame != nil || (wasGesturing && view.loopPose == nil) {
            view.showStill(animation.layer(for:visual,action:.gesture,frame:motion.gestureFrame))
        }
        view.displayFrame(animation.layer(for:visual,action:motion.current,frame:motion.overlayFrame))
    }

    private func schedule() {
        let deadline = min(model.deadline,trip?.deadline ?? min(autoDeadline,motion.deadline))
        guard deadline.isFinite else { return }
        timer = Timer.scheduledTimer(withTimeInterval:max(0.001,deadline-now),repeats:false) { [weak self] fired in
            MainActor.assumeIsolated {
                guard let self, self.timer === fired else { return }
                self.timer = nil
                let time = self.now
                if time >= self.model.deadline {
                    self.model.update(time)
                    self.render()
                } else if self.trip != nil {
                    if self.mayMove && self.trip?.advance(at:time) == true {
                        self.drawStep()
                    } else {
                        self.render(restart:true)
                    }
                } else if time >= self.autoDeadline {
                    self.startTrip(.stroll,automatic:true)
                } else {
                    // An animation tick must not reorder the panel or the speech bubble.
                    self.refreshMotion()
                    self.schedule()
                }
            }
        }
    }

}
