import AppKit
import DeskMuseTasks

extension App {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func item(_ title:String,_ key:String,_ checked:Bool = false,_ parent:NSMenu? = nil) -> NSMenuItem {
            let i = NSMenuItem(title:title,action:#selector(selectItem(_:)),keyEquivalent:"")
            i.target = self
            i.representedObject = key
            i.state = checked ? .on : .off
            (parent ?? menu).addItem(i)
            return i
        }
        func group(_ title:String) -> NSMenu {
            let sub = NSMenu()
            item(title,"").submenu = sub
            return sub
        }
        menu.autoenablesItems = false
        aiSession.reloadConfigIfChanged()
        item("表情设置…","settings").keyEquivalent = ","
        let chatLabel = aiSession.config.globalHotkeyEnabled ? "AI 对话… (⌥⇧D)" : "AI 对话…"
        item(chatLabel,"aiChat").keyEquivalent = "d"
        let activeProvider = aiSession.activeProvider
        let settingsLabel = activeProvider.isReady
            ? "AI 模型设置… · \(activeProvider.name)"
            : "AI 模型设置…（未配置）"
        _ = item(settingsLabel,"aiSettings")
        let characters = group("角色 · "+catalog.info.name)
        for role in store.list() {
            _ = item(role.name,"character:"+role.id,role.id == catalog.info.id,characters)
        }
        characters.addItem(.separator())
        _ = item("导入角色包…","importCharacter",false,characters)
        _ = item("打开角色目录","folder",false,characters)
        _ = item("重新载入","reload",false,characters)
        let integration = group("Codex 联动")
        integration.autoenablesItems = false
        item(codex.summary,"",false,integration).isEnabled = false
        integration.addItem(.separator())
        let enabled = prefs.bool(forKey:"codexEnabled")
        _ = item("跟随 Codex 任务","codexEnabled",enabled,integration)
        item("重置联动状态","codexReset",false,integration).isEnabled = enabled
        let tasks = group("本地任务演示")
        var profiles = taskMapping.profiles
        let local = taskCenter.engine.runs.values.filter { $0.key.source == localTasks.sourceID }
        for run in local where profiles[run.task] == nil { profiles[run.task] = TaskProfile(name:run.task) }
        for id in profiles.keys.sorted() {
            let task = NSMenu()
            task.autoenablesItems = false
            let running = local.first { $0.task == id }
            let run = running?.key.run ?? UUID().uuidString
            item(profiles[id]!.name,"",running != nil,tasks).submenu = task
            let actions:[(TaskEvent.Action,String)] = [(.start,"开始"),(.thinking,"思考"),(.progress,"继续工作"),
                                                      (.success,"完成"),(.failure,"失败"),(.cancel,"取消")]
            for (action,title) in actions {
                let command = item(title,"",false,task)
                command.representedObject = TaskEvent(task:id,run:run,action:action)
                command.isEnabled = (action == .start) == (running == nil)
            }
        }
        tasks.addItem(.separator())
        _ = item("打开任务目录…","taskFolder",false,tasks)
        _ = item("重新载入任务","reloadTasks",false,tasks)
        if trip != nil {
            _ = item("停在这里","stopTrip")
        } else {
            let stroll = item("散步一圈","stroll")
            stroll.isEnabled = catalog.travel && mayMove && panel.screen.flatMap {
                Route(.stroll,origin:panel.frame.origin,size:size,screen:$0.visibleFrame)
            } != nil
            item("原地转身","turn").isEnabled = catalog.travel && mayMove
        }
        item("自动散步","wander",prefs.bool(forKey:"wander")).isEnabled = catalog.travel
        menu.addItem(.separator())
        _ = item(visible ? "隐藏桌宠" : "显示桌宠","visible")
        _ = item("回到主屏幕右下角","home")
        let sizes = group("角色大小 · \(Int(size)) pt")
        for n in stride(from:100,through:280,by:10) { item("\(n) pt","size",Int(size)==n,sizes).tag = n }
        menu.addItem(.separator())
        for (key,name) in [("top","始终置顶"),("pass","鼠标穿透"),("pause","暂停动画与自动动作"),("blink","自然眨眼"),("typing","打字动画"),("dream","睡眠动画"),("gesture","表情手势"),("accent","表情特效"),("reduce","减少动态效果"),("idle","随机闲置"),("lines","显示台词")] {
            _ = item(name,key,prefs.bool(forKey:key))
        }
        let sleep = group("自动小憩")
        for n in [0,1,5,10,20,30,60] { item(n == 0 ? "关闭" : "\(n) 分钟","sleep",n==model.sleepMinutes,sleep).tag = n }
        let poses = group("预览表情")
        for p in catalog.poses { _ = item(catalog.styles[p.rawValue]!.name,"pose:"+p.rawValue,p==catalog.resolve(model.pose),poses) }
        menu.addItem(.separator())
        item("退出 DeskMuse","quit").keyEquivalent = "q"
    }
    @objc func selectItem(_ item:NSMenuItem) {
        if let event = item.representedObject as? TaskEvent {
            localTasks.send(event)
            return
        }
        guard let key = item.representedObject as? String else { return }
        if key.hasPrefix("character:") { edit(.select(String(key.dropFirst(10)))); return }
        switch key {
        case "codexEnabled": setCodexEnabled(!prefs.bool(forKey:"codexEnabled")); return
        case "codexReset": setCodexEnabled(true); return
        case "taskFolder", "reloadTasks":
            do {
                if key == "taskFolder" {
                    try FileManager.default.createDirectory(at:userTasks,withIntermediateDirectories:true)
                    NSWorkspace.shared.open(userTasks)
                } else { try reloadTasks() }
            } catch { NSAlert(error:error).runModal() }
            return
        case "importCharacter": edit(.importCharacter); return
        case "reload": edit(.reload); return
        case "folder": edit(.folder); return
        case "stroll": startTrip(.stroll); return
        case "turn": startTrip(.turn); return
        case "stopTrip": render(restart:true); return
        case "wander":
            prefs.set(!prefs.bool(forKey:key),forKey:key)
            render()
            return
        case "settings": openSettings(); return
        case "aiChat": openAIChat(); return
        case "aiSettings": openAISettings(); return
        case "quit": NSApp.terminate(nil); return
        case "pause":
            prefs.set(!paused,forKey:"pause")
            if !paused && !model.asleep { model.update(now) }
            render()
            return
        case "visible": visible.toggle()
        case "home": visible = true; position(nil)
        case "size":
            var point = panel.frame.origin
            point.x += (size-CGFloat(item.tag))/2
            prefs.set(item.tag,forKey:key)
            position(point)
        case "sleep": prefs.set(item.tag,forKey:key)
        default:
            if key.hasPrefix("pose:"), let p = Pose(rawValue:String(key.dropFirst(5))), catalog.pictures[p] != nil {
                visible = true
                panel.orderFrontRegardless()
                if p == .sleeping { model.send(.sleep,at:now); render() }
                else { show(p) }
                return
            }
            prefs.set(!prefs.bool(forKey:key),forKey:key)
            if ["top","pass","lines","reduce","blink","accent","typing","dream","gesture"].contains(key) { render(); return }
        }
        if visible { panel.orderFrontRegardless() } else { panel.orderOut(nil) }
        if ["visible","home","size"].contains(key) && (model.asleep || model.pose == .working || model.pose == .sleeping) {
            if visible && !paused && !model.asleep { model.update(now) }
            render()
        } else {
            reset()
        }
    }
}
