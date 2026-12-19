# DeskMuse 修改入口

在项目根目录运行 `scripts/packs list` 查看实际角色、表情 ID、动作及任务。格式和最小示例见 [Characters/README.md](Characters/README.md)。

## 按修改范围找文件

| 目标 | 首先编辑 |
| --- | --- |
| 添加角色 | `scripts/packs new-character <角色ID> "<名称>" <待机PNG>` |
| 查表情、动作用时和任务引用 | `scripts/packs inspect chatgpt idea` 输出 JSON |
| 检查单个动作 | `scripts/packs inspect chatgpt idea gesture` 查看实际目录，`scripts/packs check-action gesture <动作目录>` 独立校验 |
| 替换一个动作 | `scripts/packs replace-action <角色ID> <表情ID> <动作> <含action.json的目录>`，旧动作自动备份 |
| 新增一个动作 | `scripts/packs add-action <角色ID> <表情ID> <动作> --ms 100 <帧0.png> <帧1.png>`，已有动作会拒绝覆盖 |
| 增加表情 | `scripts/packs add-pose <角色ID> <表情ID> "<名称>" <PNG>` |
| 换整套表情 | `scripts/packs replace-pose <角色ID> <表情ID> <含pose.json的目录>` |
| 只换底图 | 同一命令传入 PNG，保留名称、台词和偏移，清空旧动作，旧目录备份在 `.build/pack-backups/` |
| 改台词或偏移 | `Characters/<角色ID>/Poses/<表情ID>/pose.json` |
| 改节奏、同步特效或单个动作帧 | `Characters/<角色ID>/Poses/<表情ID>/Actions/<动作>/action.json` 及同目录的 PNG |
| 新增共享任务 | `scripts/packs add-task review "审阅" --working reading --success idea`，生成 `Tasks/review/task.json` |
| 查看任务与表情的实际映射 | `scripts/packs list-tasks chatgpt` |
| 接入新事件来源 | 在 `Sources/Integrations/` 实现 `TaskSource`，在 `TaskIntegration.swift` 注册，参考 [任务指南](TASKS.md) |
| 表情顺序和角色专用任务覆盖 | `Characters/<角色ID>/character.json` 的 `order`、`tasks` |
| 行走或转身原画 | `Characters/<角色ID>/Assets/Travel/` 下的 `left`、`right`、`turn` |

项目中的 `Characters/` 和 `Tasks/` 是打包输入。新增角色、表情和已有阶段的任务映射均可只改数据。新 ID 自动进入菜单和面板。保留稳定 ID，尤其是 `chatgpt`、`rest` 和既有用户偏好引用的 ID。ChatGPT 的「灵感来了」是用户喜欢的造型，「休息」和其他表情同级。

## 单独改动作

1. 用 `scripts/packs inspect chatgpt idea gesture` 查看手势的目录、帧名和节拍。整套动作只需一个子目录，支持 `blink`、`accent`、`gesture`、`body`。新增目录自动加载，无须在角色或表情配置里登记。
2. 只改画稿就原位替换对应 PNG。只改节奏就编辑该动作的 `action.json`。替换完整动作时先在角色包外准备新目录，用 `check-action` 检查，再用 `replace-action` 安装。新增时使用 `add-action`，同样可以传动作目录。只换一个动作时避免调用 `replace-pose`，传底图会清空整套动作。
3. 同步光效归手势自身所有。即使文件同名，`gesture/accent-0.png` 和 `accent/accent-0.png` 也是两张独立图片。修改「灵感来了」时先区分随手势播放的光效和单独播放的光效。
4. 在覆盖安装前预览并用 `scripts/packs diff chatgpt` 核对变化范围。旧版平铺表情第一次通过动作命令编辑时会自动升级并备份整个表情。

## 每次交付

每次完成 DeskMuse 的应用、配置或角色资源修改后，在项目根目录运行 `scripts/test`。它会运行测试、构建 Release、校验角色包、签名与窗口行为，并在销毁临时 `.app` 前自动从 Launch Services 注销临时路径；**默认不会安装应用副本**（全机仅保留 `/Applications/DeskMuse.app` 一份程序，日常通过 GitHub Releases 的 `.dmg` 安装更新，或本地运行 `scripts/release` 打包 DMG；仅在明确需要本地覆盖安装到 `/Applications/DeskMuse.app` 时才执行 `scripts/run` 或 `scripts/build --install`）。仓库已启用 `.githooks/post-commit`（`git config core.hooksPath .githooks`），每次 `git commit` 后会自动运行 `scripts/clean --quiet` 清理 `.build/`（保留 `.build/pack-backups/`）、`dist/` 构建包、临时构建目录、重复的 `~/Applications/DeskMuse.app` 副本及 Launch Services 幽灵记录。完整三层防错开与清理方案见 [PACKAGING.md](PACKAGING.md)。测试失败先修复，成功后检查临时构建目录已清理。

## 验证

1. 先检查单个表情，例如 `scripts/packs check chatgpt idea`。改动作时用 `scripts/packs preview chatgpt idea gesture` 检查 GIF 的关键帧和接缝。只换一张图时不要批量重绘其他表情。
2. 交付命令已经校验全部角色、任务映射和跨文件引用。安装前运行 `scripts/packs check --strict` 和 `scripts/packs diff`，检查未引用文件及相对已安装版的变化。批量检查可运行 `scripts/packs preview-all chatgpt`，打开输出的 index.html。不要在项目里留下 .app 副本、旧版压缩包、临时可执行文件或构建日志。
3. 用户自行导入的版本在 `~/Library/Application Support/DeskMuse/`，其中 `Overrides/<角色ID>/<表情ID>` 优先。若成品与项目不符，先排查覆盖。保留用户设置和外部资源。
4. `dist/` 仅用于主动导出的动画预览。清理编译缓存时保留 `.build/pack-backups/` 中的用户表情备份。`Assets/`、`Reference/`、`Artwork/` 保留原始素材。历史绘图脚本位于 `Artwork/Generators/`，输出到 `.build/artwork/`。修改成品时将目标帧和时间表移到对应表情包。不要直接编辑已签名应用。

## 代码边界

- 动作发现和目录读写在 `Sources/ActionPackage.swift`，包格式与校验在 `Sources/Characters.swift` 和 `Sources/PackValidation.swift`，修改字段时同步 `Schemas/` 和模型 CodingKeys，发现、导入导出和回滚在 `CharacterStore.swift`。命令行工具 `scripts/packs*.swift` 与应用共用读取器。
- 任务核心是独立 SwiftPM 库 `TaskSystem/`。运行实例按来源和运行 ID 隔离。新增任务优先改 `Tasks/<ID>/task.json`。角色映射及个人覆盖在 `Sources/TaskProfiles.swift`，`Behavior.swift` 只接收展示状态。修改事件时运行 `scripts/packs replay chatgpt Examples/tasks.jsonl`，检查交接和重复事件。真实来源需确认支持的公开接口并取得授权。
- 个人任务位于 `~/Library/Application Support/DeskMuse/Tasks/`。工具检查项目任务，应用另加载个人任务。保留本机个人配置。
- 节拍和优先级在 `Motion.swift`，图层与帧缓存归 `Rendering.swift`，路线在 `Travel.swift`。共用 App 的调度器。
- 设置外壳、通用外观与表情面板在 `Sources/Settings.swift`，客户端钩子界面在 `Sources/ClientHooksUI.swift`，AI 对话窗在 `Sources/AIChatUI.swift`，AI 模型设置在 `Sources/AISettingsUI.swift`；角色库操作和菜单分别在 `Sources/LibraryActions.swift`、`Sources/Menu.swift`。
- AI 服务商配置、协议适配与支持工具在 `Sources/Integrations/AIConfig.swift`、`AIChatClient.swift`、`AIChatSupport.swift`，多客户端钩子桥接库与辅助工具在 `HookBridge/`、`HookHelper/`，应用侧接入与一键写入在 `Sources/Integrations/ClientHooks.swift`、`ClientHookSource.swift` 及命令行 `scripts/hooks`（`scripts/codex-hooks` 为兼容封装）。应用图标源文件在 `Assets/AppIcon.png`，由 `scripts/icon` 生成 `.icns`。
- 自检在 `Sources/Verification.swift`。跨角色测试看 `Tests/CharacterTests.swift`，旧画稿精确配准测试使用 `Tests/Fixtures/Q2/` 中的冻结样本。
