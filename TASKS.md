# DeskMuse 任务与事件源

桌宠把任务类型、运行实例和事件来源分开。一个来源可以同时运行多个“工作”任务，不同来源也可使用相同的运行 ID。内置“工作”“调研”和“AI 对话”均可在「设置 → 客户端钩子 → 本地任务演示与任务目录」中查看、手动演示或管理个人任务目录。手动演示只改变桌宠的状态，不会请求模型执行工作。

## 新增任务

每个任务一个目录。文件夹名是稳定的任务类型 ID。比如 `review/task.json` 可以这样写。

```json
{
  "name": "审阅",
  "working": "reading",
  "thinking": "thinking",
  "success": "idea",
  "failure": "confused"
}
```

只需 `name` 就能创建任务。名称长度为 1～32 个字符。任务类型 ID 使用 1～64 个小写英文字母、数字、连字符或下划线。四个表情字段都可省略。

| 用途 | 位置 | 生效方式 |
| --- | --- | --- |
| 仅自己使用 | `~/Library/Application Support/DeskMuse/Tasks/review/task.json` | 设置 → 客户端钩子 → 本地任务演示 → 打开任务目录…，添加文件后点“重新载入任务” |
| 随应用发布 | `Tasks/review/task.json` | 通过 `scripts/test` 验证，随下一次安装更新 |
| 仅为某角色修改 | `Characters/<角色ID>/character.json` 的 `tasks.review` | 角色包的原有机制，保留该条目的 name，按需填写表情字段 |

用户目录里同 ID 的定义可替换内置定义。删除自定义目录后重新载入即可恢复。重载前会校验全部本地任务，遇到错误时当前配置保持不变。启动时如果自定义任务加载失败，会提示错误并保留内置任务。新增任务请另建目录，避免在 Tasks 下放置无关文件。

同名任务的角色配置优先，省略的阶段继承共享定义。若该角色缺少共享表情，依次尝试该阶段的通用表情与角色默认表情。工作、思考、成功、失败的通用表情依次为 `working`、`thinking`、`happy`、`confused`。角色专用的显式引用必须在该角色中存在。项目的共享引用至少应由一个内置角色提供。个人任务可引用本机角色的表情。旧角色包中的专属任务继续可用。导出角色仅携带它自己的配置，独立任务目录另行管理。

## 项目工具

从项目根目录运行，首条命令会创建新文件，遇到同名任务会停止。

```sh
scripts/packs add-task review "审阅" --working reading --success idea
scripts/packs list-tasks chatgpt
scripts/packs inspect chatgpt idea
scripts/packs check --strict
scripts/packs diff
scripts/packs replay chatgpt Examples/tasks.jsonl
```

`list-tasks` 显示该角色每阶段实际使用的表情。无参数 `diff` 会比较项目任务与已安装应用的内置任务。工具使用项目配置，用户目录仅在桌宠应用中加载。可参考 [任务格式](Schemas/task.schema.json) 与 [调研任务](Tasks/research/task.json)。

## 接入新的 AI 来源

[DeskMuseTasks](TaskSystem) 是独立的 SwiftPM 库，仅处理事件和任务生命周期。把适配器放进 `Sources/Integrations/`，实现 [TaskSource](TaskSystem/TaskSources.swift)，并在 [connectTaskSources()](Sources/Integrations/TaskIntegration.swift) 中调用 `taskCenter.connect(实例)`。同一个 sourceID 同时只能连接一次。可直接参考 [本地适配器](Sources/Integrations/LocalTaskSource.swift)。

以下示例展示如何把一个来源的状态回调映射为统一事件。真实服务需要另行确认公开接口并取得用户授权。

```swift
import DeskMuseTasks

@MainActor final class ReviewSource: TaskSource {
    let sourceID = "review-agent"
    private var emit: TaskEmitter?

    func start(emit: @escaping TaskEmitter) { self.emit = emit }

    func update(run: String, action: TaskEvent.Action) {
        emit?(TaskEvent(task: "review", run: run, action: action))
    }

    func stop() {
        // 在此取消本来源的订阅和后台工作。
        emit = nil
    }
}
```

网络和解析工作放在后台。后台回调可捕获本次连接提供的 `emit`，调用 `await emit(event)` 交给主线程。保持同一运行内的事件顺序。切换账号或停用来源时调用 `taskCenter.disconnect(sourceID)`。断开连接会移除该来源的运行项并丢弃旧连接的迟到回调。其他来源不受影响。应用退出时统一停止来源。

## 事件与并发规则

- `source` 由已注册的来源绑定，命名规则与任务类型相同。真实事件只传任务类型 `task`、运行 ID `run` 和动作 `action`。每次执行分配新的不透明运行 ID，可用 UUID。长度上限为 256 个 UTF-8 字节，避免空白和控制字符。不要传入对话文本、文件内容或密钥。
- `start` 进入工作，`thinking` 进入思考，`progress` 回到工作。`success`、`failure`、`cancel` 结束这次运行。相同来源的一个运行 ID 只能属于一个任务类型。未注册类型使用通用表情。
- 工作优先于思考。同阶段依次按任务类型、来源、运行 ID 的字典序选取前台任务。前台结束后立即接管，只有最后一个任务正常完成或失败才显示短反馈。取消和来源断开不触发成功或失败。用户点击反馈优先显示到结束。
- 重复状态、未知运行的结束事件、类型不符的更新会被忽略。最近 256 个已结束的运行标识只在内存中用于过滤重复开始通知，来源断开后清除对应记录。应用不持久化进行中的任务。
- [离线样例](Examples/tasks.jsonl) 每行一个 JSON 对象，额外写出 `source` 用于模拟多个适配器。回放命令会打印各步是否接受、活动数量、前台实例和表情。它不会操控已启动的应用，不模拟反馈超时、用户点击或个人设置。

当前内置三个任务来源：[LocalTaskSource](Sources/Integrations/LocalTaskSource.swift)（设置页内的本地演示）、[ClientHookSource](Sources/Integrations/ClientHookSource.swift)（通过本机用户级 Mach IPC 接收 `DeskMuseHook` 转发的多客户端脱敏阶段事件，支持 Codex CLI、Antigravity、Claude Code、Cursor 及自定义客户端，并按角色独立配置启用状态与任务映射）以及 [AIChatTaskSource](Sources/Integrations/AIChatClient.swift)（在用户主动发送 AI 对话时驱动 `chat` 任务的思考、输出、完成与出错状态，不绑定具体大模型服务商）。无后台公网监听端口，也不读取其他应用私有数据。

对于没有提供 `turn_id` 的非 Codex 客户端，DeskMuse 在收到思考或工作事件时为当前客户端和会话分配一次运行 ID，直到收到结束事件或超时。下一轮会分配新 ID。仅有会话 ID 时，无法区分同一会话中重叠运行的不同轮次。能提供 `turn_id` 的客户端请为每轮指定唯一值，并在该轮的所有阶段沿用。Codex 仍要求显式轮次 ID，`SessionEnd` 除外。
