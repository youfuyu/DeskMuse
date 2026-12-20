import AppKit
import HookBridge
import DeskMuseTasks
import SwiftUI

struct ClientHooksTab: View {
    let catalog: Catalog
    @ObservedObject var state: SettingsCenterState
    let actions: SettingsActions

    var body: some View {
        let _ = state.liveRevision
        let tasks = actions.taskProfiles()
        let defaultHelper = actions.helperPath("antigravity")

        VStack(spacing: 0) {
            tabHeader(
                icon: "cable.connector",
                title: "客户端钩子与任务联动",
                subtitle: "当前角色「\(catalog.info.name)」可独立订阅 Codex CLI、Antigravity、Claude Code、Cursor 或任意本机客户端状态。"
            )
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    card("本机钩子通道") {
                        HStack(spacing: 12) {
                            Toggle(
                                "启用本机客户端钩子监听",
                                isOn: Binding(
                                    get: { state.hooksEnabled },
                                    set: { value in
                                        state.hooksEnabled = value
                                        actions.setHooksEnabled(value)
                                    }
                                )
                            )
                            Spacer()
                            Text(actions.channelSummary())
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .foregroundStyle(SettingsTheme.green)
                                .background(SettingsTheme.softCard, in: Capsule())

                            Button("重置通道") {
                                actions.resetHooks()
                            }
                            .controlSize(.small)
                            .disabled(!state.hooksEnabled)
                        }

                        Text("辅助程序：\(defaultHelper)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)

                        HStack {
                            Text("配置按角色独立保存至 ~/Library/Application Support/DeskMuse/hooks.json（0600 权限）。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button {
                                state.showingAddClient.toggle()
                                state.hookError = nil
                            } label: {
                                Label(state.showingAddClient ? "收起" : "添加自定义客户端", systemImage: state.showingAddClient ? "chevron.up" : "plus")
                                    .font(.caption.weight(.medium))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }

                        if state.showingAddClient {
                            VStack(alignment: .leading, spacing: 8) {
                                Divider()
                                HStack(spacing: 8) {
                                    TextField("客户端 ID（如 windsurf）", text: $state.newClientID)
                                        .textFieldStyle(.roundedBorder)
                                    TextField("显示名称（如 Windsurf）", text: $state.newClientName)
                                        .textFieldStyle(.roundedBorder)
                                }
                                HStack(spacing: 8) {
                                    TextField("简短说明（可选）", text: $state.newClientSummary)
                                        .textFieldStyle(.roundedBorder)
                                    Button("添加") {
                                        addCustomClient()
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(SettingsTheme.green)
                                }
                            }
                            .padding(.top, 4)
                        }

                        if let error = state.hookError {
                            Text(error).font(.caption).foregroundStyle(.red)
                        } else if let notice = state.hookNotice {
                            Label(notice, systemImage: "checkmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(SettingsTheme.green)
                        }
                    }

                    ForEach(state.hookConfig.clients) { client in
                        clientCard(client, tasks: tasks, helperPath: actions.helperPath(client.id))
                    }

                    card("本地任务演示与任务目录") {
                        DisclosureGroup(isExpanded: $state.showLocalTasks) {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack(spacing: 8) {
                                    Button("打开任务目录…") { actions.openTaskFolder() }
                                        .controlSize(.small)
                                    Button("重新载入任务") { actions.reloadTasks() }
                                        .controlSize(.small)
                                    Spacer()
                                }
                                .padding(.top, 6)

                                ForEach(tasks, id: \.id) { task in
                                    let runningRun = actions.runningLocalTask(task.id)
                                    let runID = runningRun ?? UUID().uuidString
                                    HStack(spacing: 6) {
                                        Text(task.name)
                                            .font(.callout.weight(.medium))
                                            .frame(width: 78, alignment: .leading)
                                        let cmds: [(TaskEvent.Action, String)] = [
                                            (.start, "开始"), (.thinking, "思考"), (.progress, "工作"),
                                            (.success, "完成"), (.failure, "失败"), (.cancel, "取消")
                                        ]
                                        ForEach(cmds, id: \.0.rawValue) { action, label in
                                            Button(label) {
                                                actions.sendLocalTaskEvent(TaskEvent(task: task.id, run: runID, action: action))
                                            }
                                            .controlSize(.mini)
                                            .disabled((action == .start) == (runningRun != nil))
                                        }
                                        Spacer()
                                    }
                                }
                            }
                        } label: {
                            Text("手动模拟任务状态 / 管理自定义任务目录")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 18)
            }
        }
        .onAppear {
            actions.refreshInstalledHooks()
        }
    }

    private func clientCard(
        _ client: ClientHookProfile,
        tasks: [(id: String, name: String)],
        helperPath: String
    ) -> some View {
        let binding = state.hookConfig.binding(characterID: catalog.info.id, clientID: client.id)
        let hookCmd = client.hookCommand(helperPath: helperPath)
        let hookKey = "hook:\(client.id)"
        let snippetKey = "snippet:\(client.id)"
        let snippetExpanded = state.expandedSnippetClientIDs.contains(client.id)

        return card {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Toggle(
                        isOn: Binding(
                            get: { binding.enabled },
                            set: { enabled in
                                var updated = binding
                                updated.enabled = enabled
                                saveBinding(updated, clientID: client.id)
                            }
                        )
                    ) {
                        HStack(spacing: 6) {
                            Text(client.name).font(.headline)
                            Text(client.id)
                                .font(.caption2.monospaced())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(SettingsTheme.background, in: Capsule())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .toggleStyle(.switch)

                    Spacer()

                    Text(actions.clientStatus(client.id))
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .foregroundStyle(binding.enabled && state.hooksEnabled ? SettingsTheme.green : .secondary)
                        .background(
                            (binding.enabled && state.hooksEnabled ? SettingsTheme.softCard : SettingsTheme.background),
                            in: Capsule()
                        )

                    if !client.isBuiltIn {
                        Button {
                            removeCustomClient(id: client.id)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .help("删除自定义客户端")
                    }
                }

                Text(client.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if client.id == "antigravity" {
                    Text("一键写入会更新 ~/.gemini/config/hooks.json，对所有项目生效。仅接入当前项目请查看配置示例。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }

                HStack(spacing: 8) {
                    Text("联动任务")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker(
                        "联动任务",
                        selection: Binding(
                            get: { binding.taskID },
                            set: { newTaskID in
                                var updated = binding
                                updated.taskID = newTaskID
                                saveBinding(updated, clientID: client.id)
                            }
                        )
                    ) {
                        ForEach(tasks, id: \.id) { task in
                            Text("\(task.name)（\(task.id)）").tag(task.id)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 150)
                    .disabled(!binding.enabled)

                    Spacer()

                    Button("测试效果") {
                        actions.simulateClientHook(client.id)
                    }
                    .controlSize(.small)
                    .disabled(!state.hooksEnabled || !binding.enabled)

                    if ClientHookInstaller.supportsAutoInstall(client.id) {
                        let installed = state.installedHookClientIDs.contains(client.id)
                        Button(installed ? "移除钩子" : "一键写入") {
                            toggleAutoHookInstall(clientID: client.id, helperPath: helperPath, currentlyInstalled: installed)
                        }
                        .controlSize(.small)
                    }

                    Button(state.copiedClientKey == hookKey ? "已复制命令" : "复制命令") {
                        copyCommand(hookCmd, key: hookKey)
                    }
                    .controlSize(.small)

                    Button(snippetExpanded ? "收起示例" : "配置示例") {
                        if snippetExpanded {
                            state.expandedSnippetClientIDs.remove(client.id)
                        } else {
                            state.expandedSnippetClientIDs.insert(client.id)
                        }
                    }
                    .controlSize(.small)
                }

                if snippetExpanded {
                    let snippet = client.configSnippet(helperPath: helperPath)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(snippet.pathHint)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button(state.copiedClientKey == snippetKey ? "已复制配置" : "复制完整配置") {
                                copyCommand(snippet.content, key: snippetKey)
                            }
                            .buttonStyle(.link)
                            .font(.caption2)
                        }
                        ScrollView(.horizontal, showsIndicators: true) {
                            Text(snippet.content)
                                .font(.system(.caption, design: .monospaced))
                                .textSelection(.enabled)
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .background(SettingsTheme.background, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(SettingsTheme.green.opacity(0.14), lineWidth: 1))
                    }
                    .padding(.top, 2)
                }
            }
        }
    }

    private func saveBinding(_ binding: CharacterHookBinding, clientID: String) {
        state.hookError = nil
        var next = state.hookConfig
        next.setBinding(binding, characterID: catalog.info.id, clientID: clientID)
        do {
            try actions.saveHookConfig(next)
            state.hookConfig = next
        } catch {
            state.hookError = error.localizedDescription
        }
    }

    private func addCustomClient() {
        state.hookError = nil
        var next = state.hookConfig
        do {
            try next.addCustomClient(id: state.newClientID, name: state.newClientName, summary: state.newClientSummary)
            try actions.saveHookConfig(next)
            state.hookConfig = next
            state.newClientID = ""
            state.newClientName = ""
            state.newClientSummary = ""
            state.showingAddClient = false
            showNotice("已添加自定义客户端")
        } catch {
            state.hookError = error.localizedDescription
        }
    }

    private func removeCustomClient(id: String) {
        state.hookError = nil
        var next = state.hookConfig
        next.removeCustomClient(id: id)
        do {
            try actions.saveHookConfig(next)
            state.hookConfig = next
            showNotice("已移除客户端 \(id)")
        } catch {
            state.hookError = error.localizedDescription
        }
    }

    private func copyCommand(_ command: String, key: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(command, forType: .string)
        state.copiedClientKey = key
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
            if state.copiedClientKey == key { state.copiedClientKey = nil }
        }
    }

    private func toggleAutoHookInstall(clientID: String, helperPath: String, currentlyInstalled: Bool) {
        state.hookError = nil
        do {
            if currentlyInstalled {
                let url = try ClientHookInstaller.remove(clientID: clientID, helperPath: helperPath)
                showNotice("已从 \(url.path) 移除 DeskMuse 钩子")
            } else {
                let url = try ClientHookInstaller.install(clientID: clientID, helperPath: helperPath)
                showNotice("已写入 \(url.path)")
            }
            actions.refreshInstalledHooks()
            state.liveRevision &+= 1
        } catch {
            state.hookError = error.localizedDescription
        }
    }

    private func showNotice(_ text: String) {
        state.hookNotice = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            if state.hookNotice == text { state.hookNotice = nil }
        }
    }
}
