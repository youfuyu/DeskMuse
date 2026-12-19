import AppKit
import HookBridge
import DeskMuseTasks

extension App {
    var bundledTasks:URL { Bundle.main.resourceURL!.appendingPathComponent("Tasks") }
    var userTasks:URL { store.home.appendingPathComponent("Tasks") }

    func reloadTasks() throws {
        taskLibrary = try TaskLibrary(folder:bundledTasks).includingUserTasks(from:userTasks,store:store)
        taskMapping = taskLibrary.mapping(for:catalog)
        if let active = taskMapping.active(taskCenter.engine.foreground), active != model.taskPose {
            model.presentTask(active,at:now)
            render()
        }
    }

    func syncAICharacterContext() {
        aiSession.activeCharacterID = catalog.info.id
        aiSession.availablePoses = Set(catalog.poses)
    }

    func syncGlobalHotkey() {
        guard !CommandLine.arguments.contains("--verify") else {
            globalHotkey.unregister()
            return
        }
        if aiSession.config.globalHotkeyEnabled {
            globalHotkey.register { [weak self] in
                self?.toggleAIChat()
            }
        } else {
            globalHotkey.unregister()
        }
    }

    func saveClientHookConfig(_ config: ClientHookConfig) throws {
        try hookStore.save(config)
        hookConfig = config
        hooks.syncBindings()
        syncSettingsUI()
    }

    func simulateClientHook(_ clientID: String) {
        guard hooks.isListening else { return }
        let session = "demo-\(UUID().uuidString)"
        let turn = "1"
        if let thinking = HookSignal.make(client: clientID, phase: .thinking, session: session, turn: turn) {
            hooks.receive(thinking, at: now)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
            guard let self, let working = HookSignal.make(client: clientID, phase: .working, session: session, turn: turn) else { return }
            self.hooks.receive(working, at: self.now)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) { [weak self] in
            guard let self, let done = HookSignal.make(client: clientID, phase: .completed, session: session, turn: turn) else { return }
            self.hooks.receive(done, at: self.now)
        }
    }

    func connectTaskSources() {
        hookConfig = hookStore.load()
        taskCenter.onChange = { [weak self] update in
            guard let self else { return }
            let chatOutcome: ChatReplyOutcome?
            if update.result == .success("chat") {
                chatOutcome = self.pendingChatOutcome
                self.pendingChatOutcome = nil
            } else {
                if update.foreground != nil || update.result != nil {
                    self.pendingChatOutcome = nil
                }
                if update.result != nil {
                    self.customBubbleLine = nil
                }
                chatOutcome = nil
            }
            // Background events must not interrupt the foreground animation.
            if let active = self.taskMapping.active(update.foreground), active == self.model.taskPose { return }
            let wasSpeaking = self.model.speaking
            let resultPose: Pose?
            let isChatResult = update.result == .success("chat") || update.result == .failure("chat")
            if let chatOutcome {
                if !wasSpeaking {
                    if let snippet = chatOutcome.snippet {
                        self.customBubbleLine = snippet
                        self.suppressBubble = false
                    } else {
                        self.customBubbleLine = nil
                        self.suppressBubble = true
                    }
                }
                resultPose = chatOutcome.emotion.map { self.catalog.resolve($0) } ?? self.taskMapping.feedback(update.result)
            } else {
                if isChatResult && !wasSpeaking {
                    self.customBubbleLine = nil
                    self.suppressBubble = true
                } else if update.result != nil {
                    self.suppressBubble = false
                }
                resultPose = self.taskMapping.feedback(update.result)
            }
            self.model.presentTask(self.taskMapping.active(update.foreground), result: resultPose, at: self.now)
            self.render(restart:self.model.speaking && !wasSpeaking)
        }
        taskCenter.connect(localTasks)
        taskCenter.connect(aiTasks)
        syncAICharacterContext()
        aiSession.onReplyFinished = { [weak self] outcome in
            self?.pendingChatOutcome = outcome
        }
        aiSession.onConfigChanged = { [weak self] updated in
            guard let self else { return }
            self.syncGlobalHotkey()
            self.syncAISettingsStateIfOpen(with: updated)
        }
        syncGlobalHotkey()
        hooks.routeEvent = { [weak self] clientID in
            guard let self else { return (false, "work") }
            let binding = self.hookConfig.binding(characterID: self.catalog.info.id, clientID: clientID)
            return (binding.enabled, binding.taskID)
        }
        hooks.onStateChanged = { [weak self] in
            self?.bumpSettingsLiveRevision()
        }
        hooks.displayStatus = { [weak self] in
            guard let self else { return [:] }
            return ["pose":self.catalog.resolve(self.model.pose).rawValue,
                    "body":self.view.loopPose?.rawValue ?? "-",
                    "gesture":self.motion.gestureFrame == nil ? "off" : "on"]
        }
        if prefs.bool(forKey:"hooksEnabled") { taskCenter.connect(hooks) }
    }

    func setHooksEnabled(_ enabled:Bool) {
        taskCenter.disconnect(hooks.sourceID)
        prefs.set(enabled,forKey:"hooksEnabled")
        if enabled { taskCenter.connect(hooks) }
        syncSettingsUI()
    }

    func applicationWillTerminate(_ notification:Notification) {
        DistributedNotificationCenter.default().removeObserver(self)
        globalHotkey.unregister()
        taskCenter.onChange = nil
        taskCenter.stop()
    }
}
