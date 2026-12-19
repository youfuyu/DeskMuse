import SwiftUI
import UniformTypeIdentifiers

enum LibraryAction {
    case select(String), reload, folder, importCharacter, exportCharacter, add
    case preview(Pose), replaceImage(Pose), replacePose(Pose), exportPose(Pose), restore(Pose)
}

extension App {
    func activate(_ next:Catalog) {
        catalog = next
        prefs.set(next.info.id,forKey:"activeCharacter")
        status.button?.toolTip = "DeskMuse · "+next.info.name
        reset()
        syncDeepSeekCharacterContext()
        if let window = settingsWindow, window.isVisible {
            window.contentView = NSHostingView(rootView:settingsContent())
        }
        if chatWindow?.isVisible == true || deepSeekSettingsWindow?.isVisible == true {
            refreshChatWindowChrome()
        }
    }

    private func pick(_ prompt:String, png:Bool = false) -> URL? {
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.message = prompt
        panel.canChooseDirectories = !png
        panel.canChooseFiles = png
        panel.canCreateDirectories = !png
        if png { panel.allowedContentTypes = [.png] }
        return panel.runModal() == .OK ? panel.url : nil
    }

    func edit(_ action:LibraryAction) {
        do {
            switch action {
            case .select(let id): activate(try store.load(id))
            case .reload: activate(try store.load(catalog.info.id))
            case .folder:
                try FileManager.default.createDirectory(at:store.characters,withIntermediateDirectories:true)
                NSWorkspace.shared.open(store.characters)
            case .importCharacter:
                guard let folder = pick("选择包含 character.json 和 Poses 的角色目录") else { return }
                activate(try store.install(folder))
            case .exportCharacter:
                guard let parent = pick("选择保存位置，将新建以角色 ID 命名的文件夹") else { return }
                let dest = parent.appendingPathComponent(catalog.info.id)
                try store.exportCharacter(catalog,to:dest)
                NSWorkspace.shared.activateFileViewerSelecting([dest])
            case .add:
                guard let folder = pick("选择含 pose.json 和 base.png 的表情文件夹，目录名将作为新 ID") else { return }
                guard let pose = Pose(rawValue:folder.lastPathComponent), catalog.pictures[pose] == nil else {
                    throw PackError("表情 ID 已存在或无效。请用小写字母、数字、短横线或下划线命名新文件夹。")
                }
                activate(try store.change(pose,in:catalog,source:folder))
            case .preview(let p):
                visible = true
                panel.orderFrontRegardless()
                show(p)
            case .replaceImage(let p):
                guard let url = pick("选择 512 × 512 透明 PNG。这张表情将停用原有动作，可随时恢复。",png:true) else { return }
                activate(try store.change(p,in:catalog,source:url))
            case .replacePose(let p):
                guard let folder = pick("选择含 pose.json 和 base.png 的表情文件夹，可包含 Actions 动作目录") else { return }
                activate(try store.change(p,in:catalog,source:folder))
            case .exportPose(let p):
                guard let parent = pick("选择保存位置，将新建以表情 ID 命名的文件夹") else { return }
                let dest = parent.appendingPathComponent(p.rawValue)
                try store.exportPose(p,from:catalog,to:dest)
                NSWorkspace.shared.activateFileViewerSelecting([dest])
            case .restore(let p):
                activate(try store.change(p,in:catalog,source:nil))
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "未能更新角色资源"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }
}
