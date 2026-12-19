# macOS 单应用构建、清理与防错开指南（可复用方案）

本文档沉淀了 DeskMuse 在 macOS 本地开发、测试与 DMG 分发场景下的一套 **“防多份 App 残留 / 防 Launch Services 认错路径 / 防误双击双开”** 工程方案，供本仓库维护者及**其他 macOS 项目 / AI Agent** 直接复用。

---

## 为什么 macOS 容易“认出多个 App 并打开错”？

即使手动删除了项目里的 `.app` 或临时构建目录，macOS 仍常见 3 个隐患：

1. **Launch Services 数据库残留幽灵记录**：本地测试或打包在 `/var/folders/.../build-*/Foo.app` 组装并运行一次 `--verify` 后，系统 `lsregister` 会把临时路径登记到正式 `CFBundleIdentifier` 下。目录删除后，旧记录仍可能滞留在 Launch Services 索引中，导致 Spotlight、`open -b`、URL Scheme 或登录项指向过期路径。
2. **多安装路径并存**：开发脚本装到 `~/Applications/Foo.app`，而用户又从 GitHub Releases 下载 `.dmg` 拖到 `/Applications/Foo.app`，磁盘同时存在两份同 Bundle ID 的程序，极易开错版本或双开抢占 IPC 端口。
3. **运行期缺少单实例与只读卷保护**：用户从挂载的 `/Volumes/Foo 1.x/Foo.app` 直接双击、或在已运行时再次点击图标，如果没有运行期护栏，就会拉起第二个进程或从只读镜像里运行。

---

## 三层防线总览

| 层级 | 触发时机 | 核心动作 | 本仓库参考实现 |
| --- | --- | --- | --- |
| **1. 构建期注销** | `scripts/test` / `scripts/release` / `scripts/install.swift` 退出前 | 临时目录内构建；销毁临时 `.app` **前**先 `lsregister -u` 注销；默认验证不安装 | [scripts/deliver.swift](scripts/deliver.swift)、[scripts/release.swift](scripts/release.swift)、[scripts/install.swift](scripts/install.swift) |
| **2. 清理期钉死** | 手动 `scripts/clean` 或每次 `git commit` 后（`.githooks/post-commit`） | 清 `.build/`（保留用户备份）、清 `dist/` 与临时目录、清重复 `~/Applications` 副本、扫描 `lsregister -dump` 注销一切非 `/Applications` 的幽灵记录、最后 `lsregister -f /Applications/DeskMuse.app` 钉死唯一入口 | [scripts/clean](scripts/clean)、[.githooks/post-commit](.githooks/post-commit) |
| **3. 运行期护栏** | App 启动（`applicationDidFinishLaunching`，跳过 `--verify`） | 同 Bundle ID 单实例互斥（唤醒已有实例并退出重复进程）；检测 `/Volumes/` 或 `AppTranslocation` 路径并引导安装到 `/Applications` | [Sources/App.swift](Sources/App.swift)（`LaunchGuard`） |

---

## 第 1 层：构建期规范（Build-time Hygiene）

1. **绝不在仓库内组装 `.app`**
   - 测试与打包脚本统一在 `FileManager.default.temporaryDirectory` 下创建独立临时目录（如 `DeskMuse-build-<UUID>`），并在 `.gitignore` 中加入 `*.app/`、`.build/`、`dist/`。
2. **测试默认不安装**
   - `scripts/test` 仅完成编译、单元测试、资源校验、代码签名和 `--verify` 自检；正式安装统一通过 GitHub Releases `.dmg` 拖入 `/Applications`。只有显式传入 `--install` 时才本地覆盖安装到 `/Applications/<App>.app`。
3. **销毁临时 `.app` 前先注销 Launch Services**
   - 在 Swift 脚本的 `defer` 中，**先**执行 `lsregister -u` **再** `removeItem`：

```swift
let lsregister = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

func unregisterBundle(_ url: URL) {
    guard FileManager.default.fileExists(atPath: lsregister) else { return }
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: lsregister)
    proc.arguments = ["-u", url.path]
    proc.standardOutput = FileHandle.nullDevice
    proc.standardError = FileHandle.nullDevice
    try? proc.run()
    proc.waitUntilExit()
}

defer {
    unregisterBundle(work.appendingPathComponent("DeskMuse.app"))
    try? FileManager.default.removeItem(at: work)
}
```

---

## 第 2 层：自动清理与 Launch Services 去重（Clean-time & Git Hook）

### 启用受版本控制的 `post-commit` 钩子

将钩子放在仓库的 `.githooks/post-commit` 中（而不是不可提交的 `.git/hooks/`），新克隆仓库后执行一次即可生效：

```sh
git config core.hooksPath .githooks
```

`.githooks/post-commit` 在每次 `git commit` 后静默运行 `scripts/clean --quiet`：

1. 清理 `.build/` 中的编译产物（若项目有数据备份子目录如 `.build/pack-backups/`，按白名单跳过保留；目录为空时连 `.build/` 一并删除）。
2. 清理项目根目录与 `dist/` 中的 `.app`、`.dmg`、`.zip`、`release-*`、`SHA256SUMS.txt` 与 `__pycache__`（删除任何 `.app` 前先 `lsregister -u`）。
3. 清理系统 `$TMPDIR` 中残留的临时构建目录（静默模式下跳过 60 秒内刚写入的目录，避免影响并发构建）。
4. 当 `/Applications/<App>.app` 存在时，核验 `~/Applications/<App>.app` 的 `CFBundleIdentifier` 确属本应用后，先 `lsregister -u` 再删除重复副本。
5. **精准清理 Launch Services 幽灵记录**：解析 `lsregister -dump`（按 `----` 块分割，仅匹配本应用的正式及历史 Bundle ID，绝不误伤其他软件），把所有路径不等于 `/Applications/<App>.app` 的残留记录逐条 `lsregister -u` 注销，最后用 `lsregister -f /Applications/<App>.app` 强制刷新唯一权威路径。

> 注意：**不要**运行全局重建命令 `lsregister -kill -r ...`（会影响整机所有应用的默认打开方式且耗时很长），始终只对本应用 Bundle ID 的冗余路径执行精准 `-u`，再对唯一权威路径执行 `-f`。

---

## 第 3 层：运行期护栏（Runtime LaunchGuard）

即使磁盘与注册表已经很干净，用户仍可能再次双击图标或直接从 `.dmg` 窗口启动。在 `applicationDidFinishLaunching`（非自动化 `--verify` 模式下）加入以下两道轻量护栏：

```swift
enum LaunchGuard {
    static func isUninstalledVolumeOrTranslocated(_ bundlePath: String) -> Bool {
        bundlePath.hasPrefix("/Volumes/") || bundlePath.contains("/AppTranslocation/")
    }

    static func otherRunningInstance(bundleID: String?, currentPID: pid_t) -> NSRunningApplication? {
        guard let bundleID, !bundleID.isEmpty else { return nil }
        return NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first {
            !$0.isTerminated && $0.processIdentifier != currentPID
        }
    }
}
```

启动时按顺序检查：
1. **单实例互斥**：若 `otherRunningInstance` 非空，激活已有实例并立即 `NSApp.terminate(nil)`，避免双开或抢占 Mach IPC / 单例端口。
2. **只读卷与隔离路径提醒**：若 `isUninstalledVolumeOrTranslocated(Bundle.main.bundlePath)` 为真，弹窗提示拖入 `/Applications` 后再打开（默认按钮打开 `/Applications` 并退出，次按钮保留“仍要继续运行”兜底）。

---

## Agent 自检与复用到其他项目清单

### 一键自检命令（验证当前机器是否只剩唯一干净安装）

```sh
# 1. 检查 Launch Services 中本应用是否只剩唯一一条 /Applications 记录
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -dump \
  | grep -E "path:.*DeskMuse\.app|identifier:.*DeskMuse"

# 2. 检查 /Applications 与 ~/Applications 是否只有一份程序
ls -ld /Applications/DeskMuse.app ~/Applications/DeskMuse.app 2>&1

# 3. 检查系统临时构建目录是否清空
ls -d "${TMPDIR%/}"/DeskMuse-build-* "${TMPDIR%/}"/DeskMuse-release-* 2>/dev/null || echo "OK: temp clean"

# 4. 检查本仓库 Git post-commit 自动清理钩子是否启用
git config --get core.hooksPath
```

预期结果：
- 第 1 条只出现 `path: /Applications/DeskMuse.app` 和正式 `identifier`；
- 第 2 条仅 `/Applications/DeskMuse.app` 存在、`~/Applications/DeskMuse.app` 不存在；
- 第 3 条输出 `OK: temp clean`；
- 第 4 条输出 `.githooks`。

### 复用到其他 macOS 项目只需改 3 处

其他 Agent 把本方案搬到新项目时，复制 [scripts/clean](scripts/clean)、[.githooks/post-commit](.githooks/post-commit) 与 `LaunchGuard` 后，只需替换：
1. **应用路径**：`SYS_APP="/Applications/<YourApp>.app"` 与 `USER_APP="$HOME/Applications/<YourApp>.app"`；
2. **Bundle ID 白名单**：`scripts/clean` 中的 `target_ids`（填写正式 Bundle ID 及曾经用过的旧 Bundle ID）；
3. **临时目录前缀**：`DeskMuse-build-*` / `DeskMuse-release-*` 替换为你的项目临时构建前缀，并按需保留 `.build/` 下需要豁免的数据子目录。
