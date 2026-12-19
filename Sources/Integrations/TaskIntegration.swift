import AppKit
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

    func syncDeepSeekCharacterContext() {
        deepSeekSession.activeCharacterID = catalog.info.id
        deepSeekSession.availablePoses = Set(catalog.poses)
    }

    func syncGlobalHotkey() {
        guard !CommandLine.arguments.contains("--verify") else {
            globalHotkey.unregister()
            return
        }
        if deepSeekSession.config.globalHotkeyEnabled {
            globalHotkey.register { [weak self] in
                self?.toggleDeepSeekChat()
            }
        } else {
            globalHotkey.unregister()
        }
    }

    func connectTaskSources() {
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
            if let chatOutcome {
                if !wasSpeaking { self.customBubbleLine = chatOutcome.snippet }
                resultPose = chatOutcome.emotion.map { self.catalog.resolve($0) } ?? self.taskMapping.feedback(update.result)
            } else {
                resultPose = self.taskMapping.feedback(update.result)
            }
            self.model.presentTask(self.taskMapping.active(update.foreground), result: resultPose, at: self.now)
            self.render(restart:self.model.speaking && !wasSpeaking)
        }
        taskCenter.connect(localTasks)
        taskCenter.connect(deepSeekTasks)
        syncDeepSeekCharacterContext()
        deepSeekSession.onReplyFinished = { [weak self] outcome in
            self?.pendingChatOutcome = outcome
        }
        deepSeekSession.onConfigChanged = { [weak self] updated in
            guard let self else { return }
            self.syncGlobalHotkey()
            self.syncSettingsStateIfOpen(with: updated)
        }
        syncGlobalHotkey()
        codex.displayStatus = { [weak self] in
            guard let self else { return [:] }
            return ["pose":self.catalog.resolve(self.model.pose).rawValue,
                    "body":self.view.loopPose?.rawValue ?? "-",
                    "gesture":self.motion.gestureFrame == nil ? "off" : "on"]
        }
        if prefs.bool(forKey:"codexEnabled") { taskCenter.connect(codex) }
    }

    func setCodexEnabled(_ enabled:Bool) {
        taskCenter.disconnect(codex.sourceID)
        prefs.set(enabled,forKey:"codexEnabled")
        if enabled { taskCenter.connect(codex) }
    }

    func applicationWillTerminate(_ notification:Notification) {
        globalHotkey.unregister()
        taskCenter.onChange = nil
        taskCenter.stop()
    }
}
