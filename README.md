# DeskMuse 1.3.0

从 GitHub Releases 下载 `.dmg` 并将 `DeskMuse.app` 拖入 `/Applications` 后双击打开。本地构建面向 Apple Silicon、macOS 14 及以上，使用 ad hoc 签名。已在 macOS 27.3 arm64 上运行。可移动整个应用包，资源已内置。应用不显示 Dock 图标。

## 角色包与 AI 维护

- AI 修改入口见 [AGENTS.md](AGENTS.md)，数据格式和可执行示例见 [角色包说明](Characters/README.md)。运行 `scripts/packs list` 查看角色、表情、动作和任务。新增角色放进 `Characters/`，共享任务放进 `Tasks/`，构建时自动发现。
- 每个表情动作放在独立的 `Actions/<动作>/` 中。以 [「灵感来了」的手势](Characters/chatgpt/Poses/idea/Actions/gesture/action.json) 为例，调整动作只需修改这个目录的配置和图片。通过 `check-action` 校验、`replace-action` 单独替换。旧版角色包可直接加载，导出时会升级到 v2。
- 用 `scripts/packs inspect chatgpt idea` 查看「灵感来了」的帧、时长与任务引用。`add-action` 可单独增加动作，`preview-all chatgpt` 生成整套表情预览页。安装前先运行 `scripts/packs check --strict` 和 `scripts/packs diff` 检查配置及相对已安装版的变化。
- 在「角色与表情」里切换角色，通过「角色管理」导入或导出整套角色。点击卡片右上角 `···` 或右键任意表情卡片，可快速预览、设为待机、单独换图、替换整个表情与动作、导出或撤销自定义版本。只换图会停用该表情旧动作，避免错位。
- 应用内导入和替换的数据存放在 `~/Library/Application Support/DeskMuse/`。Characters 存角色，Overrides 存单个表情覆盖，Backups 存之前的自定义版本。项目构建不会覆盖用户文件。同 ID 的内置角色优先于外部角色，单个表情覆盖优先于该角色自带的版本。
- 「本地任务演示」内置“工作”“调研”与“AI 对话”。调研时展示“阅读”，成功后展示“灵感来了”；AI 对话在思考、输出、完成与出错时联动桌宠状态。个人任务可以通过“打开任务目录…”和“重新载入任务”直接添加，无需重新编译。详见 [任务与 AI 适配指南](TASKS.md)。
- 独立的 `DeskMuseTasks` 模块管理多来源、多实例任务。切换角色时保留运行中的任务 ID，使用新角色的映射。当前显示的任务完成、失败或取消后，剩余任务立即接管，用户点击触发的短暂表情优先显示。当前可切换一个桌宠窗口，内置角色为 ChatGPT 与 Claude。

## AI 联动（多服务商 AI 对话与多客户端钩子）

- **厂商无关的 AI 对话与模型设置**：点击菜单栏叶子中的「AI 对话…」、右键桌宠菜单、双击桌宠，或使用全局快捷键 `⌥⇧D`（通过 Carbon `RegisterEventHotKey`，无需辅助功能权限）即可唤起/收起对话窗口，打开后自动聚焦输入框并支持中文输入法防误发与 `Esc` 快捷收起。设置和对话窗口在唤起时会前置到当前桌面，失去焦点后恢复普通窗口层级。
- **多服务商与协议适配**：内置 `OpenAI 兼容`（`/chat/completions`）与 `Anthropic Messages`（`/v1/messages`）两套流式协议适配器，可同时保存并一键切换多套服务商配置（内置 DeepSeek、OpenAI、Claude、Gemini、Ollama 本地模型及任意自定义接口模板；本地模型支持关闭 API Key 必填）。新增其他协议只需实现 `AIProviderAdapter`。
- 支持多会话新建/切换/删除、单条回复重新生成、回复模型与耗时角标、推理模型的折叠「思考过程」（`reasoning_content` / `thinking_delta`，后续轮次不回传推理文本）、50ms 流式合批节流、Markdown 与代码块卡片（一键复制代码）、上下文轮次裁剪（10 / 20 / 40 轮或不限）、按当前角色配置专属人设提示词以及连接测试。
- 提问时桌宠进入「思考」，开始输出正文后切到「认真工作（打字）」，回复完成时默认仅联动情绪表情（「开心 / 灵感来了 / 害羞 / 自信 / 思考」等）不在桌宠旁弹冗长文字气泡（也可按需在设置中开启短句摘录）。
- 配置以 `0600` 权限保存在 `~/Library/Application Support/DeskMuse/ai.json`（仅当前用户可读，拒绝符号链接，不写入项目源码；仅在 `ai.json` 缺失时自动迁移旧版 `deepseek.json`，读取失败会保留原文件并提示检查）。对话历史默认仅保存在本次运行内存中，也支持按需开启本地 `0600` 持久化（`ai-history.json`）并可随时一键清除。
- **多客户端钩子联动（按角色独立配置）**：内置 `HookBridge` 与 `Contents/Helpers/DeskMuseHook`，通过每用户本机 Mach IPC（`CFMessagePort`）接收脱敏阶段信号（仅 SHA-256 哈希后的 session/turn 标识与状态，不传递 prompt、路径或输出）。内置 **Codex CLI、Antigravity、Claude Code、Cursor** 及任意自定义客户端支持；每个角色都可在「设置 → 客户端钩子」中独立勾选要联动的客户端和映射的任务类型，查看最近事件时间、展开完整配置示例、一键写入 Codex / Antigravity / Claude Code 钩子配置或点击测试效果。命令行也可使用 `scripts/hooks install|check|remove codex|antigravity|claude-code` 与 `scripts/hooks status`，钩子绑定配置保存至 `~/Library/Application Support/DeskMuse/hooks.json`（`0600` 权限）。

- **Antigravity** 安装新版 DeskMuse 后，在「设置 → 客户端钩子」打开本机监听和当前角色的 Antigravity 开关，点「一键写入」。它在 `~/.gemini/config/hooks.json` 中添加 `deskmuse`，对所有项目生效。新开对话后可在该卡片查看最近事件时间。仅需单个项目时，将「配置示例」中的 `deskmuse` 合并到项目根目录的 `.agents/hooks.json`，避免重复配置。默认联动「调研」，按 [Antigravity 原生钩子协议](https://antigravity.google/docs/hooks/) 处理模型调用前、工具执行前和任务停止事件。
- 如果从 `~/Applications` 迁到了 `/Applications`，可运行 `scripts/hooks check codex`、`scripts/hooks check antigravity` 或 `scripts/hooks check claude-code` 检查。提示“需重新安装”时，在设置里点一次“一键写入”，或使用对应的 `scripts/hooks install` 命令。安装会合并 DeskMuse 生成的重复项、更新旧路径并保留其他钩子。Codex 如提示审核，请在客户端确认新命令。

## 使用

- **全新统一设置中心与极简菜单**：
  - 点击顶部菜单栏定制双叶星光图标或右键桌宠的「设置…」（`⌘,`）即可打开四标签页统一设置中心：**通用与外观**（尺寸与 60%～100% 不透明度滑块、全屏应用自动隐藏、登录时自动启动、窗口与动画行为、自动小憩、快捷唤起）、**角色与表情**（角色切换/导入导出、13 表情待机/闲置/点击网格与卡片右键菜单）、**客户端钩子**（按角色配置 Codex / Antigravity / Claude Code / Cursor / 自定义客户端、一键写入与配置示例、本地任务演示）和 **AI 模型与对话**（多服务商配置、人设与上下文）。
  - 顶部菜单栏与桌宠右键菜单精简为最常用的实时交互（设置、AI 对话、散步/转身、预览表情、隐藏/显示、归位、暂停动画、鼠标穿透、始终置顶、退出）；启用鼠标穿透后仍可随时从顶部菜单栏取消。双击角色默认快速打开 AI 对话（可在设置中关闭）。

- 首次在主屏幕右下方显示「休息」。升级沿用之前的待机选择，「休息」与其他表情在同一网格中，排在网格首位。轻点触发表情与短句，约 3.5 秒后恢复。按住移动 4 pt 以上可拖动，松手后自动避开菜单栏和 Dock。
- 默认随机闲置每隔 60～120 秒选阅读、品茶、思考或灵感来了，持续 20～60 秒；默认点击互动包含你好、开心、灵感来了、害羞、交给我与生气（角色也可在 `character.json` 中自定义默认闲置与点击表情池，如 Claude 点击互动默认以喝茶替代认真提醒）。默认 10 分钟没有桌宠互动就小憩，点击唤醒。自动小憩可更改或关闭。
- “减少动态效果”停用呼吸、眨眼、打字、睡眠动作、开心与灵感动作、行走、转身和特效，保留自动切换。“暂停动画与自动动作”停止计时和呼吸，手动选择的姿势保留到恢复。预览表情可查看全部 13 张原图，选“困了”后点击角色唤醒。
- 位置和设置存入 io.github.youfuyu.DeskMuse，AI 多服务商配置存入 `~/Library/Application Support/DeskMuse/ai.json`（`0600` 权限）。第一次打开改名后的应用会沿用旧版设置，保留原有偏好备份。重新启动时显示桌宠。核心离线动画、本机客户端钩子联动与 `⌥⇧D` 全局快捷键均无需麦克风、辅助功能或屏幕录制权限；仅在主动发送 AI 对话或测试连接时访问所配置的接口地址。

## 动画与移动

- 打开菜单栏叶子里的「预览表情」，选「开心」或「灵感来了」即可播放，再次选择可从头重播。「开心」拍手两次，笑着轻摆抬起的脚，约 0.89 秒。「灵感来了」先收手再伸出食指，灯泡弹起后回落，约 1.02 秒。每套使用 12 张透明动作帧，结束后回到原图。如果持续停在该表情，间隔 12～22 秒再播放。
- 「表情手势」默认开启。关闭后仍可保留原有的星星和灯泡光效。单独关闭「表情特效」则保留人物动作和原画中的灯泡，去掉额外的光晕和星星。拖动、暂停、隐藏或开启减少动态效果都会立即停止这两套动作。
- 使用 `scripts/packs preview chatgpt happy gesture` 单独检查拍手动作。人物和光效共用同一条时间线。运行 `scripts/preview` 导出 `dist/DeskMuse-happy-idea.gif`，演示中缩短了重播间隔。

- 在菜单栏叶子中选择「散步一圈」，角色会朝当前显示器空位更大的一侧走，转身后沿原路返回。默认大小下单程最多走 195 pt，一圈约 9.4 秒。选择「原地转身」可看约 0.87 秒的完整转身。动作中可选「停在这里」，也可以直接点击或拖动。没有足够空间迈步时，散步菜单会变灰。
- 「自动散步」默认关闭，开启后间隔随机为 2～4 分钟。若到点时正在闲置、互动或即将切换状态，等到合适的待机时段再走。工作和睡眠期间不自动散步，自动散步不重置小憩时间。隐藏、暂停、减少动态效果或显示器变化都会中止移动。
- 使用独立绘制的左右侧身和正背面等 6 个朝向。行走每方向 12 帧，按每秒 12 帧播放，每帧窗口位移与落地脚的移动量同步。正式资源在 `Characters/chatgpt/Assets/Travel`。运行 `scripts/preview` 导出 `dist/DeskMuse-walk.gif`。预览背景和脚下阴影仅供演示。
- `Sources/Travel.swift` 计算路径和每帧时间，移动前先解码本次动作需要的所有帧，缺帧时留在原地。行走和转身复用现有的单次计时器。

- 从叶子菜单的「预览表情」选择「认真工作」，可看双手交替敲键、回弹和停顿。8 张独立姿势按 22 个节拍组合，每轮约 3.19 秒。眨眼和敲键提示线可同时播放。关闭「表情特效」可单独去掉提示线。
- 预览「困了」或到达自动小憩时间后，角色闭眼抱着月牙，头肩轻轻起伏，睡眠符号向上飘。8 帧一轮约 4.3 秒，使用 Core Animation 循环。真正进入小憩时不启动应用计时器，点击唤醒。若将「困了」选作普通待机、闲置或点击表情，仍遵循原来的切换规则。「休息」仍然是坐在软凳上清醒待机。
- 打字和睡眠专用动作分别在 working 和 sleeping 表情包中。前者逐帧绘制手指、手腕和袖口，后者使用原画分层并移动头肩。两套图均保持 512×512 透明画布。运行 `scripts/preview` 可生成并排演示 `dist/DeskMuse-typing-sleep.gif`。

- 菜单栏叶子中的「自然眨眼」「打字动画」「睡眠动画」和「表情特效」可以分别关闭，选择会自动保存。系统开启减少动态效果时，同样停用这些动画。隐藏、拖动或暂停会停播，恢复时循环从头开始。
- 10 个睁眼姿势使用逐张标定的眼睑和睫毛图层。每次眨眼用 4 帧，共 204 毫秒。切换姿势后约 1.2 至 2.6 秒第一次眨眼，之后间隔 4.2 至 8.5 秒。闭眼的「喝茶」「开心」「困了」没有眨眼动画。
- 通过「预览表情」可查看「灵感来了」的灯泡光芒、「开心」的星星、「认真工作」的敲键提示线和「喝茶」的热气。每种特效 8 帧。预览 GIF 将动作间隔缩短以方便查看。
- 底图 `base.png` 与 `pose.json` 在表情目录，图层和时间表在各自动作目录。若替换角色原图，需重新校准坐标。用 `scripts/preview` 导出 `dist/DeskMuse-preview.gif`。
- `Sources/Motion.swift` 负责时长、优先级、循环、完成事件、暂停与恢复。状态、眨眼及短特效共享一个单次计时器。打字和睡眠由独立图层按关键帧时间播放。只缓存当前姿势的图层，缺失的片段自动跳过，无法解码的帧回退到底图。

## 构建与测试

在项目根目录运行以下命令，需要本机 Swift 工具链、Command Line Tools 和图形登录会话。

```sh
scripts/test
```

`scripts/test` 完成 Swift 测试、Release 构建、角色包严格校验、命令行工具测试、签名验证和窗口自检后自动清理临时构建目录，**默认不安装应用副本**。如需本地开发时直接覆盖安装到 `/Applications/DeskMuse.app` 并启动（同时清理任何重复的 `~/Applications/DeskMuse.app` 副本），可显式运行 `scripts/run`（或 `scripts/build --install`）。

清理和构建脚本需要 Python 3。构建期间，清理脚本会跳过仓库产物及仍持锁的临时目录。清理仅回收带本项目锁文件的临时目录，保留未标记的旧目录。

仓库自带 [scripts/clean](scripts/clean) 与 [.githooks/post-commit](.githooks/post-commit)：新克隆仓库后执行一次 `git config core.hooksPath .githooks`，即可在每次 `git commit` 后自动清理 `.build/` 编译缓存（保留 `.build/pack-backups/`）、`dist/` 安装包、临时构建目录、重复副本及 Launch Services 残留记录，配合应用内置的单实例互斥与 DMG 挂载卷提醒，保证本机只在 `/Applications/DeskMuse.app` 保留并打开唯一一份程序。详见可复用工程方案 [PACKAGING.md](PACKAGING.md)。

如需构建供他人下载的安装包（`.dmg`、`.zip` 与 `SHA256SUMS.txt`），可在本地运行 `scripts/release`（支持 `--version`、`--arch arm64|universal`、`--output`），或直接推送版本标签（例如 `git tag v1.2.0 && git push origin v1.2.0`）触发 `.github/workflows/release.yml` 在 GitHub Actions（`macos-15`）上自动构建并发布到 GitHub Releases。未配置签名 Secrets 时默认使用 ad-hoc 签名；在仓库 Secrets 中配置 `APPLE_CERT_P12`、`APPLE_CERT_PASSWORD`、`APPLE_SIGNING_IDENTITY`、`APPLE_ID`、`APPLE_APP_PASSWORD`、`APPLE_TEAM_ID` 后会自动启用 Developer ID 签名与 Apple 公证。

每次构建使用独立临时目录，结束后自动清理。更新时会保留原应用直到确认新版启动，失败时尝试回滚。用户偏好、导入角色和表情备份独立保存。项目目录中的 `dist/` 只供手动导出 GIF 预览使用。

应用打包通过校验的 Characters 角色包、Tasks 共享任务和应用图标。`Tests/Fixtures/Q2/` 保留动画回归样本，Assets、Reference 和 Artwork 保留原始素材。历史绘图脚本在 `Artwork/Generators/`，从项目根目录运行，输出到 `.build/artwork/`。先用 `swift Artwork/Generators/sprites.swift rest greet-reading-tea-thinking shy-happy-idea-working confidence-confused-annoyed-sleeping` 提取原画，再按需运行其余脚本。

## 本机验收和限制

- Swift Testing 覆盖清醒休息、表情偏好保存与恢复、重复点击超时、随机闲置与睡眠唤醒、并发任务及取消、负坐标与移除屏幕、资源加载、动画时序、循环与优先级、状态中断、缺帧、图层范围、动作位置配准、循环并行、拍手和指尖动作、特效同步与损坏回退。另覆盖角色导入导出、偏好隔离、局部覆盖、缺帧拒绝、路径约束及自定义任务。
- 配置测试检查拼写、排序、任务引用、缺帧及 JSON Schema 字段一致性。`scripts/test-packs` 使用临时角色验证新增动作、局部替换、缺帧修复、备份、冲突保护、差异报告和预览，不写入项目角色目录。
- AppKit 自检检查并发任务交接后的实际图片和过期通知。自检通过菜单回调逐项显示 13 个姿态，检查非激活面板、隐藏恢复、穿透开关、暂停恢复、台词超时及退出。图形会话观察到阅读、互动、拖动后位置记录与回到待机。自检会对比实际绘制的睁眼、闭眼和恢复帧。
- 未在真实多屏热拔插、各类全屏应用、Spaces 或 macOS 14 真机上验证。仍需人工核对穿透时底层点击、跨应用键盘焦点和不同桌面背景的合成效果。休眠使用模拟时间测试，未做断网及长时间功耗测试。
- 散步范围限于当前屏幕的水平方向。测试覆盖散步边界、转身顺序、30 张移动动作帧与自动散步条件。系统允许动画时，窗口自检还会运行完整转身、往返及加速触发的自动散步，检查窗口位置与动作中断。
- 任务事件支持本地菜单手动演示、命令行离线回放、本机多客户端钩子联动（`DeskMuseHook`）以及主动触发的多服务商 AI 对话联动。未接入语音、麦克风或常驻公网监听端口。
- 非官方同人角色，仅供本地个人使用。未做 Developer ID 签名或公证，跨机器分发前需处理签名、公证及素材授权。
