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

    func connectTaskSources() {
        taskCenter.onChange = { [weak self] update in
            guard let self else { return }
            // Background events must not interrupt the foreground animation.
            if let active = self.taskMapping.active(update.foreground), active == self.model.taskPose { return }
            let wasSpeaking = self.model.speaking
            self.taskMapping.present(update,on:&self.model,at:self.now)
            self.render(restart:self.model.speaking && !wasSpeaking)
        }
        taskCenter.connect(localTasks)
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
        taskCenter.onChange = nil
        taskCenter.stop()
    }
}
