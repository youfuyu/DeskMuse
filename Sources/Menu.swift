import AppKit
import DeskMuseTasks

extension App {
    private var canStrollNow: Bool {
        catalog.travel && mayMove && panel.screen.flatMap {
            Route(.stroll, origin: panel.frame.origin, size: size, screen: $0.visibleFrame)
        } != nil
    }

    private func makeMenuItem(
        _ title: String,
        key: String,
        checked: Bool = false,
        in menu: NSMenu
    ) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: #selector(selectItem(_:)), keyEquivalent: "")
        i.target = self
        i.representedObject = key
        i.state = checked ? .on : .off
        menu.addItem(i)
        return i
    }

    /// Streamlined status bar menu: real-time interactions only. Full configuration lives in Settings.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.autoenablesItems = false
        aiSession.reloadConfigIfChanged()

        makeMenuItem("设置…", key: "settings", in: menu).keyEquivalent = ","
        let chatLabel = aiSession.config.globalHotkeyEnabled ? "AI 对话… (⌥⇧D)" : "AI 对话…"
        makeMenuItem(chatLabel, key: "aiChat", in: menu).keyEquivalent = "d"

        menu.addItem(.separator())
        if trip != nil {
            _ = makeMenuItem("停在这里", key: "stopTrip", in: menu)
        } else {
            makeMenuItem("散步一圈", key: "stroll", in: menu).isEnabled = canStrollNow
            makeMenuItem("原地转身", key: "turn", in: menu).isEnabled = catalog.travel && mayMove
        }

        let poses = NSMenu()
        let posesItem = makeMenuItem("预览表情", key: "", in: menu)
        posesItem.submenu = poses
        for p in catalog.poses {
            _ = makeMenuItem(
                catalog.styles[p.rawValue]!.name,
                key: "pose:" + p.rawValue,
                checked: p == catalog.resolve(model.pose),
                in: poses
            )
        }

        menu.addItem(.separator())
        _ = makeMenuItem(visible ? "隐藏桌宠" : "显示桌宠", key: "visible", in: menu)
        _ = makeMenuItem("回到主屏幕右下角", key: "home", in: menu)
        _ = makeMenuItem("暂停动画与自动动作", key: "pause", checked: paused, in: menu)
        _ = makeMenuItem("鼠标穿透", key: "pass", checked: prefs.bool(forKey: "pass"), in: menu)
        _ = makeMenuItem("始终置顶", key: "top", checked: prefs.bool(forKey: "top"), in: menu)

        menu.addItem(.separator())
        makeMenuItem("退出 DeskMuse", key: "quit", in: menu).keyEquivalent = "q"
    }

    /// Minimal pet right-click menu focused on quick live interactions.
    func buildPetContextMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        _ = makeMenuItem("AI 对话…", key: "aiChat", in: menu)
        if trip != nil {
            _ = makeMenuItem("停在这里", key: "stopTrip", in: menu)
        } else {
            makeMenuItem("散步一圈", key: "stroll", in: menu).isEnabled = canStrollNow
            makeMenuItem("原地转身", key: "turn", in: menu).isEnabled = catalog.travel && mayMove
        }
        _ = makeMenuItem("暂停动画与自动动作", key: "pause", checked: paused, in: menu)
        menu.addItem(.separator())
        _ = makeMenuItem("设置…", key: "settings", in: menu)
        _ = makeMenuItem("隐藏桌宠", key: "visible", in: menu)
        return menu
    }

    @objc func selectItem(_ item: NSMenuItem) {
        if let event = item.representedObject as? TaskEvent {
            localTasks.send(event)
            return
        }
        guard let key = item.representedObject as? String else { return }
        switch key {
        case "settings": openSettings(tab: .general)
        case "aiChat": openAIChat()
        case "stroll": startTrip(.stroll)
        case "turn": startTrip(.turn)
        case "stopTrip": render(restart: true)
        case "visible": togglePetVisibility()
        case "home": movePetHome()
        case "pause": setBoolPreference("pause", !paused)
        case "pass": setBoolPreference("pass", !prefs.bool(forKey: "pass"))
        case "top": setBoolPreference("top", !prefs.bool(forKey: "top"))
        case "quit": NSApp.terminate(nil)
        default:
            if key.hasPrefix("pose:"), let p = Pose(rawValue: String(key.dropFirst(5))), catalog.pictures[p] != nil {
                visible = true
                panel.orderFrontRegardless()
                if p == .sleeping { model.send(.sleep, at: now); render() }
                else { show(p) }
                syncSettingsUI()
            }
        }
    }
}
