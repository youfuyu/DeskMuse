# DeskMuse 角色包 v2

每个角色一个文件夹。只要一张待机图即可创建角色。以下示例假设已有对应角色的透明素材，从项目根目录运行。

```sh
scripts/packs new-character claude-girl "Claude 娘" /path/to/rest.png
scripts/packs add-pose claude-girl sketch "画草图" /path/to/sketch.png
scripts/packs check claude-girl
```

目录会自动打包。构建后在叶子菜单的「角色」中切换。角色之间独立保存待机、闲置和点击选择。缺少通用语义表情时显示当前角色的默认图。

```text
Characters/claude-girl/
  character.json
  Poses/
    rest/
      base.png
      pose.json
    sketch/
      base.png
      pose.json
      Actions/
        body/
          action.json
          draw-0.png
          draw-1.png
        blink/
          action.json
          blink-0.png
          blink-1.png
```

## 角色与任务

角色 ID、表情 ID、任务 ID、动作帧文件名主干使用 1～64 个小写英文字母、数字、连字符或下划线。角色目录名与 id 一致。表情目录名即表情 ID。`order` 只决定顺序，未列出的表情按 ID 追加。可选的 `idle` 和 `click` 指定该角色默认的闲置与点击表情池（省略时沿用应用默认集合，非空且不重复）。每个 ID 只能列一次，且必须存在于当前角色的 Poses 目录。

```json
{
  "version": 2,
  "id": "claude-girl",
  "name": "Claude 娘",
  "defaultPose": "rest",
  "order": ["rest", "sketch"],
  "tasks": {
    "illustrate": {
      "name": "绘图",
      "working": "sketch",
      "thinking": "rest",
      "success": "sketch",
      "failure": "rest"
    }
  }
}
```

全角色通用任务放在项目根目录的 `Tasks/<任务ID>/task.json`。上面的 `tasks` 字段可省略，用于角色专属任务或覆盖共享任务的部分阶段。显式指定的表情 ID 必须由当前角色提供。切换角色会重新解析表情，运行实例保持不变。

在菜单栏「本地任务演示」中可以手动触发各阶段。任务类型与运行 ID 分开，同一类型可由多个来源并行执行。用 `scripts/packs list-tasks <角色ID>` 查看每阶段的实际表情。新增任务、重载和适配器示例见 [任务指南](../TASKS.md)。

## 表情与动作

每个表情以 `base.png` 和 `pose.json` 为基础。只需填写名称，`line` 是可选短台词，`offset` 是像素偏移，正值向下。底图与动作帧均使用带透明通道的 512 × 512 PNG，脚底或座位锚点保持一致。静态表情可以省略整个 `Actions` 目录。

`Poses/sketch/pose.json` 示例

```json
{
  "name": "画草图",
  "line": "我先勾一下轮廓。",
  "offset": 0
}
```

`Poses/sketch/Actions/body/action.json` 示例

```json
{
  "frames": ["draw-0", "draw-1", "draw-0"],
  "milliseconds": [160, 140, 450],
  "loops": true,
  "priority": 0,
  "delay": [1, 1]
}
```

`draw-0.png` 和 `draw-1.png` 与这个 `action.json` 放在一起。动作目录名决定播放方式，每类动作在一个表情下最多一个。新增或移走目录即可启用或移除动作。

| 动作 | 图片内容 | 播放规则 |
| --- | --- | --- |
| body | 完整角色 | 循环，loops 为 true，delay 占位 |
| gesture | 完整角色 | 入场播放一次，再按 delay 间隔重播 |
| blink | 透明眼睑图层 | 独立眨眼 |
| accent | 透明特效图层 | 独立播放，或与 gesture 同步 |

除 `body` 外，`loops` 均为 false。同一表情中 `body` 和 `gesture` 二选一。短动作中较大的 `priority` 可抢占较小值。`delay` 是重播间隔的最小和最大秒数，下限为 0.1。`frames` 中的名字省略 .png，不使用保留名 `base`，可重复使用同一帧。`milliseconds` 与节拍一一对应，每拍 1～60000 毫秒。每个表情最多 96 张动作图，每条动作最多 256 拍。

**同步特效随手势一起复制。** 例如[灵感来了](chatgpt/Poses/idea/Actions/gesture/action.json)在手势配置中用 `"overlays": {"gesture-4":"accent-0"}` 让两张图同步显示。两张图都放在 `gesture/` 下。`accent/` 下的同名文件只用于独立播放。开启手势且存在同步映射时，独立特效暂停。未提供映射时，独立特效仍可在手势间隙播放。复制其他表情的动作后请检查位置是否和新底图对齐。

**行走和转身** 是角色级动作。可选的 `Assets/Travel/` 包含 `turn/turn-0.png` 至 `turn-5.png`、`left/left-0.png` 至 `left-11.png`、`right/right-0.png` 至 `right-11.png`。这三组共 30 帧，路线与播放顺序由 `Sources/Travel.swift` 控制。没有行走素材时省略整个 Travel 目录。

## 单独新增或替换一个动作

可在项目外准备一个完整动作目录，内含 `action.json` 和引用的 PNG。先独立校验，再选新增或替换。下面示例使用上文的草图表情，假设它还没有眨眼动作。

```sh
scripts/packs check-action blink /path/to/blink
scripts/packs add-action claude-girl sketch blink /path/to/blink
scripts/packs inspect claude-girl sketch blink
scripts/packs replace-action claude-girl sketch blink /path/to/revised-blink
scripts/packs preview claude-girl sketch blink
scripts/packs diff claude-girl
```

也可直接提供按播放顺序排列的图片。工具会创建新时间表，统一设置每拍时长。默认眨眼每拍 60 毫秒，其他动作 100 毫秒。用 `--ms` 覆盖默认时长，再到 `action.json` 逐拍微调。要保留原有时间表和同步映射，只需替换目标 PNG。

```sh
scripts/packs replace-action claude-girl sketch blink --ms 65 /path/to/lid-0.png /path/to/lid-1.png
```

- `add-action` 遇到已有动作会停止。`replace-action` 要求目标已存在，可以修复缺帧的动作。目录参数不能和 `--ms` 混用。工具会检查新动作、同级动作和互斥规则，替换时备份旧目录到 `.build/pack-backups/`。图片和配置有误时保留旧版。
- 只改一个动作时保留底图、台词及其他动作。使用 `replace-pose` 替换整张底图会同时清空该表情的旧动作，避免原有动作错位。
- 应用和工具兼容 v1 的 `pose.json.clips` 和平铺帧。单个表情不能同时声明非空 `clips` 和 `Actions`。导入和导出会生成新版副本，保留来源。首次编辑旧式动作，或使用无图片参数的 `add-action` 收纳表情根目录的 `blink-数字.png` 等旧式素材时，工具会备份整个表情目录。

## 检查与预览

```sh
scripts/packs list
scripts/packs inspect chatgpt idea gesture
scripts/packs check-action gesture Characters/chatgpt/Poses/idea/Actions/gesture
scripts/packs check --strict chatgpt idea
scripts/packs preview chatgpt idea gesture
scripts/packs preview-all chatgpt
scripts/packs check --strict
scripts/packs diff
scripts/test
```

- `inspect` 输出 JSON，包含表情目录、默认状态、任务阶段引用、每段动作总毫秒数以及完整表情配置。引用含任务省略阶段时的默认映射。追加动作名可单独获取该动作所在目录、时长和配置。
- VS Code 会通过项目设置关联 [角色格式](../Schemas/character.schema.json) 、[表情格式](../Schemas/pose.schema.json) 和 [动作格式](../Schemas/action.schema.json)。应用及命令行都会拒绝未知字段、显式 null、无效映射与错误动作。例子中若把 `success` 拼成 `succes`，报错会指出 `character.json` 和 `tasks.illustrate.succes` 并列出可用字段。可选字段不用时直接省略。
- `check` 可限制到角色或单个表情。单表情检查只验证该目录。全角色检查还会核对排序、任务、默认表情和行走帧。`--strict` 额外检查角色目录中未引用的文件，忽略隐藏文件。构建会自动执行严格检查。编辑器无法检查的跨文件引用和帧数、节拍等约束以 Swift 校验为准。
- `preview` 输出单个动作 GIF。`preview-all` 在 `.build/previews/<角色ID>/index.html` 汇总全部底图和动作，含静态表情。短动作在预览里回到底图后停留 700 毫秒，便于反复检查。
- `diff` 默认优先以 `/Applications/DeskMuse.app`（不存在时回退 `~/Applications/DeskMuse.app`）的内置角色为基准，按文件列出项目的新增 (+)、删除 (-)、修改 (~)。配置按打包后的效果比较，忽略 JSON 缩进、键顺序及 v1 到 v2 的纯目录迁移。可用 `scripts/packs diff chatgpt --against /path/to/Characters` 指定另一份角色集合。对比不含用户覆盖。请在发布或安装前查看变化。

应用的“重新载入”读取已安装的包。修改项目内置包后运行 `scripts/test` 做完整测试与窗口自检，确认无误后可通过 `scripts/release` 或推送标签由 GitHub Actions 构建新版 `.dmg` 安装。
