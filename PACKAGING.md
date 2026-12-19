# macOS Single-App Build, Cleanup & Launch Hygiene Guide

> **通用工程方案（项目无关）**：适用于任意 macOS 桌面应用（**SwiftPM / Xcode / Tauri / Electron / Flutter**）。  
> 目标：确保本机磁盘与 macOS Launch Services 注册表中**始终只有 `/Applications/<APP_NAME>.app` 一份权威程序**，彻底避免 Spotlight 开错版本、出现重复登录项、或误双击导致双开。

---

## 给 AI Agent 的一键接入步骤（SOP）

如果你是接手任意 macOS 仓库的 AI Agent，按以下 5 步直接落地，无需向用户反复询问细节：

1. **自动识别项目元信息**：
   - `APP_NAME` & `BUNDLE_ID`：依次检查 `Info.plist`（`CFBundleName` / `CFBundleIdentifier`）、`*.xcodeproj/project.pbxproj`、`src-tauri/tauri.conf.json`（`productName` / `identifier`）或 `package.json`（`build.appId`）。
   - 收集曾使用过的旧 Bundle ID（若有）填入 `LEGACY_BUNDLE_IDS`。
2. **落地第 1 层（构建期隔离与注销）**：
   - 测试/校验脚本在系统临时目录组装 `.app`，默认只验证不安装；显式 `--install` 才安装到 `/Applications/<APP_NAME>.app`。
   - 构建脚本启动时清扫上次强杀遗留的临时目录（`lsregister -u` + 删除），结束 `defer`/`trap` 中**先 `lsregister -u` 再删除临时目录**。
   - 在 `.gitignore` 中加入 `*.app/` 及对应技术栈构建目录（`.build/`、`build/`、`dist/`、`target/`）。
3. **落地第 2 层（清理脚本与 `post-commit` 自动钩子）**：
   - 在仓库添加配置驱动的 `scripts/clean` 与 `.githooks/post-commit`，执行 `chmod +x` 并启用 `git config core.hooksPath .githooks`。
4. **落地第 3 层（运行期护栏）**：
   - 在应用入口加入单实例互斥（重开时通知/唤醒已有实例，特别适配 `LSUIElement` 菜单栏应用）及 `/Volumes/`、`/AppTranslocation/` 挂载卷安装引导（测试/无头自检模式下跳过）。
5. **运行末尾的 4 条验证命令**：确认 Launch Services 仅剩唯一 `/Applications/<APP_NAME>.app`。

---

## 为什么 macOS 容易“认出多个 App 并打开错”？

| 根因 | 常见触发场景 | 后果 |
| --- | --- | --- |
| **Launch Services 幽灵记录** | Xcode `DerivedData/Build/Products/`、SwiftPM 临时目录、Tauri `target/`、Electron `dist/`、挂载的 `.dmg` 卷，只要系统扫到或运行过一次 `.app`，`lsregister` 就会登记路径 | 即使目录删了，Spotlight / `open -b` / URL Scheme 仍可能指到旧路径或报错 |
| **双安装路径并存** | 开发脚本装进 `~/Applications/`，用户从 DMG 拖进 `/Applications/` | 磁盘存在两份同 Bundle ID 程序，极易版本错乱或抢占 IPC 端口 |
| **运行期缺少单实例与只读卷保护** | 用户在 App 运行时再次双击图标，或直接从 `/Volumes/<App>/` 镜像窗口启动 | 双开多实例、无 Dock 图标的菜单栏 App 点了像没反应、只读卷导致更新与自启失效 |
| **签名身份漂移（ad-hoc）** | 每次重新编译使用临时 ad-hoc 签名，CDHash 每次都变 | 依赖 TCC（辅助功能/屏幕录制）或 `SMAppService` 登录项的应用会被系统当成“另一个 App”，出现权限失效或灰色重复项 |

---

## 第 1 层：构建期隔离与注销（Build-time Hygiene）

### 通用原则
- **不在仓库根目录或追踪路径组装 `.app`**；使用 `$TMPDIR/<APP_NAME>-build-<UUID>` 或受忽略的构建目录。
- **测试脚本默认只验证、不安装**：日常通过正式 `.dmg` 拖入 `/Applications/<APP_NAME>.app`；仅显式传 `--install` 时才覆盖安装到 `/Applications/<APP_NAME>.app`。
- **启动清残 + 退出注销闭环**：因为 `SIGKILL` / 断电会跳过退出清理，每次构建启动时先清扫早于 5 分钟的同前缀残留目录并 `lsregister -u`；退出前在 `defer` / `trap EXIT` 里**先 `lsregister -u <temp.app>` 再 `rm -rf`**。

### Swift 构建脚本模板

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

// 1) 启动时清理历史异常残留（>5 分钟）
if let entries = try? FileManager.default.contentsOfDirectory(
    at: FileManager.default.temporaryDirectory,
    includingPropertiesForKeys: [.contentModificationDateKey],
    options: [.skipsHiddenFiles]
) {
    let cutoff = Date().addingTimeInterval(-300)
    for dir in entries where dir.lastPathComponent.hasPrefix("<APP_NAME>-build-") {
        let mtime = (try? dir.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        if mtime < cutoff {
            unregisterBundle(dir.appendingPathComponent("<APP_NAME>.app"))
            try? FileManager.default.removeItem(at: dir)
        }
    }
}

// 2) 本次构建退出前先注销再删目录
defer {
    unregisterBundle(work.appendingPathComponent("<APP_NAME>.app"))
    try? FileManager.default.removeItem(at: work)
}
```

### Shell（Xcode / Tauri / Electron）`trap` 模板

```zsh
LSREG="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
cleanup() {
    [ -x "$LSREG" ] && "$LSREG" -u "$TEMP_BUILD_DIR/<APP_NAME>.app" >/dev/null 2>&1 || true
    rm -rf "$TEMP_BUILD_DIR"
}
trap cleanup EXIT INT TERM
```

---

## 第 2 层：配置化清理与 `post-commit` 自动钩子（Clean-time Hygiene）

### 设计原则
1. **顶部参数自动探测**：默认从 `Info.plist` 读取 `APP_NAME` 与 `BUNDLE_ID`，其余配置（历史旧 ID、保留子目录、临时目录前缀）集中放在文件顶部 8 行，脚本主体零硬编码。
2. **只删构建产物，不误删用户文件**：
   - 删除仓库内构建产物（`.build/` 除白名单子目录、`dist/*.app` / `.dmg` / `.zip`、`build/`、`target/`）、临时构建目录、以及与 `/Applications/<APP_NAME>.app` 重复的 `~/Applications/<APP_NAME>.app`（核验 Bundle ID 后才删）；
   - 对于 `~/Downloads/`、`/Volumes/`、`DerivedData/` 里的同名包，**只从 Launch Services 注销（`-u`）不乱删用户文件**。
3. **精准块解析，绝不用全局重建**：
   - 解析 `lsregister -dump` 时按分隔线分块，**只匹配本应用白名单 Bundle ID**，逐条 `-u` 注销所有非 `/Applications/<APP_NAME>.app` 的记录，最后执行 `lsregister -f /Applications/<APP_NAME>.app` 钉死唯一权威入口。
   - **禁止**使用 `lsregister -kill -r ...`（会重置整机所有 App 的文件关联且耗时极长）。

### 托管 Git `post-commit` 钩子

将钩子提交到 `.githooks/post-commit`（所有协作者与新克隆仓库均可复用）：

```zsh
#!/bin/zsh
set -eu
root="$(git rev-parse --show-toplevel)"
if [ -x "$root/scripts/clean" ]; then
    "$root/scripts/clean" --quiet
fi
```

每个克隆仓库只需执行一次即可激活：

```sh
git config core.hooksPath .githooks
```

### 完整可复制的通用 `scripts/clean` 模板

复制到目标仓库的 `scripts/clean`（`chmod +x scripts/clean`），只需按需修改顶部 `# === Project Config ===` 区块：

```zsh
#!/bin/zsh
# Reusable macOS build artifact cleaner & Launch Services deduplicator.
set -euo pipefail
setopt nullglob dotglob

root="${0:A:h:h}"
cd "$root"

# === Project Config (customize only this block) ===
INFO_PLIST="${INFO_PLIST:-$root/Info.plist}"
APP_NAME="${APP_NAME:-$(/usr/libexec/PlistBuddy -c 'Print :CFBundleName' "$INFO_PLIST" 2>/dev/null || basename "$root")}"
BUNDLE_ID="${BUNDLE_ID:-$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$INFO_PLIST" 2>/dev/null || true)}"
LEGACY_BUNDLE_IDS=()                      # e.g. ("com.example.OldAppName")
TMP_PREFIXES=("${APP_NAME}-build-" "${APP_NAME}-release-")
PRESERVE_BUILD_SUBDIRS=()                 # Subdirs inside .build/ to preserve
EXTRA_BUILD_DIRS=("build" "src-tauri/target/release/bundle/macos")
CANONICAL_APP="/Applications/${APP_NAME}.app"
USER_DUPLICATE_APP="$HOME/Applications/${APP_NAME}.app"
# ==================================================

LSREG="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

quiet=0
clean_all=0
for arg in "$@"; do
    case "$arg" in
        --quiet|-q) quiet=1 ;;
        --all) clean_all=1 ;;
        -h|--help) echo "Usage: scripts/clean [--quiet] [--all]"; exit 0 ;;
        *) echo "Unknown option: $arg" >&2; exit 2 ;;
    esac
done

unregister_bundle() {
    [ -x "$LSREG" ] && "$LSREG" -u "$1" >/dev/null 2>&1 || true
}

is_preserved_subdir() {
    local keep
    for keep in "${PRESERVE_BUILD_SUBDIRS[@]}"; do [[ "$1" == "$keep" ]] && return 0; done
    return 1
}

matches_known_bundle_id() {
    [ -n "$1" ] || return 1
    [[ -n "$BUNDLE_ID" && "$1" == "$BUNDLE_ID" ]] && return 0
    local legacy
    for legacy in "${LEGACY_BUNDLE_IDS[@]}"; do [[ "$1" == "$legacy" ]] && return 0; done
    return 1
}

cleaned=()

# 1) Remove local SwiftPM .build/ cache while preserving whitelisted subdirs
if [ -d ".build" ]; then
    for entry in .build/*; do
        is_preserved_subdir "${entry:t}" && continue
        rm -rf "$entry"
        cleaned+=("$entry")
    done
    remaining=(.build/*)
    (( ${#remaining[@]} == 0 )) && rmdir .build 2>/dev/null || true
fi

# 2) Unregister and remove stray .app bundles in repo root, dist/, and extra build dirs
for app in "$root"/*.app; do
    unregister_bundle "$app"; rm -rf "$app"; cleaned+=("${app:t}")
done

if [ -d "dist" ]; then
    for app in dist/*.app dist/*/*.app; do
        unregister_bundle "$app"; rm -rf "$app"; cleaned+=("$app")
    done
    for item in dist/release-* dist/*.dmg dist/*.zip dist/SHA256SUMS.txt; do
        rm -rf "$item"; cleaned+=("$item")
    done
    remaining=(dist/*)
    (( ${#remaining[@]} == 0 )) && rmdir dist 2>/dev/null || true
fi

for extra in "${EXTRA_BUILD_DIRS[@]}"; do
    [ -d "$extra" ] || continue
    for app in "$extra"/*.app "$extra"/*/*.app; do
        unregister_bundle "$app"; rm -rf "$app"; cleaned+=("$app")
    done
done

# 3) Unregister and remove leftover temp build/release scratch dirs
tmp_base="${TMPDIR:-/tmp}"; tmp_base="${tmp_base%/}"
for prefix in "${TMP_PREFIXES[@]}"; do
    for dir in "$tmp_base"/"${prefix}"*; do
        [ -d "$dir" ] || continue
        if (( quiet && !clean_all )) && [ -n "$(find "$dir" -maxdepth 0 -mmin -1 2>/dev/null)" ]; then
            continue
        fi
        for nested_app in "$dir"/*.app "$dir"/*/*.app; do unregister_bundle "$nested_app"; done
        rm -rf "$dir"; cleaned+=("$dir")
    done
done

# 4) Remove duplicate ~/Applications/<App>.app when /Applications/<App>.app exists
if [ -d "$CANONICAL_APP" ] && [ -d "$USER_DUPLICATE_APP" ] && [ ! -L "$USER_DUPLICATE_APP" ]; then
    bid="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$USER_DUPLICATE_APP/Contents/Info.plist" 2>/dev/null || true)"
    if matches_known_bundle_id "$bid"; then
        unregister_bundle "$USER_DUPLICATE_APP"; rm -rf "$USER_DUPLICATE_APP"; cleaned+=("$USER_DUPLICATE_APP")
    fi
fi

# 5) Prune stale Launch Services entries for whitelisted Bundle IDs, then pin canonical app
ls_pruned=0
if [ -x "$LSREG" ] && command -v python3 >/dev/null 2>&1; then
    target_ids=()
    [ -n "$BUNDLE_ID" ] && target_ids+=("$BUNDLE_ID")
    target_ids+=("${LEGACY_BUNDLE_IDS[@]}")

    stale_paths=("${(@f)$(python3 - "$LSREG" "$CANONICAL_APP" "${target_ids[@]}" <<'PY'
import os, re, subprocess, sys

lsreg, canonical_app = sys.argv[1], sys.argv[2]
target_ids = {x for x in sys.argv[3:] if x}
if not target_ids:
    sys.exit(0)
canonical_exists = os.path.isdir(canonical_app)
proc = subprocess.run([lsreg, "-dump"], capture_output=True, text=True)
if proc.returncode != 0:
    sys.exit(0)

ephemeral = ("/DerivedData/", "/Build/Products/", "/var/folders/", "/tmp/", "/Volumes/", "/.build/", "/dist/", "/target/")
seen = set()
for block in re.split(r"-{20,}", proc.stdout):
    ident_m = re.search(r"^\s*identifier:\s*(\S+)\s*$", block, re.MULTILINE)
    if not ident_m or ident_m.group(1) not in target_ids:
        continue
    path_m = re.search(r"^\s*path:\s*(.+?)\s+\(0x[0-9a-fA-F]+\)\s*$", block, re.MULTILINE)
    if not path_m:
        continue
    path = path_m.group(1).strip()
    if path == canonical_app:
        continue
    if canonical_exists or any(m in path for m in ephemeral) or not os.path.exists(path):
        if path not in seen:
            seen.add(path)
            print(path)
PY
)}")
    for stale in "${stale_paths[@]}"; do
        [ -n "$stale" ] || continue
        unregister_bundle "$stale"
        ls_pruned=$((ls_pruned + 1))
    done
    [ -d "$CANONICAL_APP" ] && "$LSREG" -f "$CANONICAL_APP" >/dev/null 2>&1 || true
fi

if (( ${#cleaned[@]} > 0 || ls_pruned > 0 )); then
    if (( quiet )); then
        echo "${APP_NAME} post-commit: cleaned ${#cleaned[@]} artifact(s), ${ls_pruned} Launch Services entry(ies)"
    else
        echo "Cleaned ${#cleaned[@]} artifact(s), unregistered ${ls_pruned} Launch Services entry(ies)."
        [ -d "$CANONICAL_APP" ] && echo "Pinned: $CANONICAL_APP"
    fi
elif (( !quiet )); then
    echo "Clean: workspace and Launch Services only reference canonical installation."
fi
```

---

## 第 3 层：运行期护栏（Runtime LaunchGuard）

### 原生 macOS（Swift / AppKit）

核心要点：
1. **单实例互斥 + 菜单栏 App 重开有反馈**：普通 `existing.activate()` 对 `LSUIElement = true`（无 Dock 图标、常驻后台）的应用没有视觉反馈；新进程退出前通过 `DistributedNotificationCenter` 发送零负载 `<bundleID>.reopen` 通知，老进程收到后（及标准 `applicationShouldHandleReopen` 回调中）主动显示主窗口/气泡。
2. **DMG 挂载卷与 App Translocation 提醒**：检测路径是否以 `/Volumes/` 开头或包含 `/AppTranslocation/`，弹窗引导拖入 `/Applications`，同时保留“仍要继续运行”次按钮不阻断高级用户。
3. **自动化自检豁免**：无头测试 / `--verify` 模式下跳过单实例与弹窗检查。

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

    static func reopenNotificationName(bundleID: String?) -> Notification.Name? {
        guard let bundleID, !bundleID.isEmpty else { return nil }
        return Notification.Name("\(bundleID).reopen")
    }

    static func notifyExistingInstanceAndActivate(_ existing: NSRunningApplication, bundleID: String?) {
        if let name = reopenNotificationName(bundleID: bundleID) {
            DistributedNotificationCenter.default().postNotificationName(
                name, object: nil, userInfo: nil, deliverImmediately: true
            )
        }
        existing.activate()
    }
}
```

### 跨框架等价实现
- **Electron**：使用 `app.requestSingleInstanceLock()` + 监听 `second-instance` 事件唤起主窗；通过 `app.isInApplicationsFolder()`（或检查 `process.execPath` 是否在 `/Volumes/` / `/AppTranslocation/`）提示安装。
- **Tauri v2**：启用官方 `tauri-plugin-single-instance`，在回调里 `window.show()` + `window.set_focus()`；在 `setup` 中检查 `std::env::current_exe()` 路径。

---

## 签名稳定性、TCC 权限与登录项（BTM）避坑

| 签名方式 | CDHash 稳定性 | 适用场景 | 注意事项 |
| --- | --- | --- | --- |
| **Ad-hoc（`--sign -`）** | 每次编译都会变化 | 无敏感权限（无需辅助功能/屏幕录制）的纯本地工具或个人开源项目 | 若应用申请了 TCC 权限，重编后常需重新勾选；切换 Bundle ID 后旧 BTM 登录项会在系统设置残留一条已禁用的历史记录（不建议跑 `sfltool resetbtm`，会清掉整机其他软件登录项） |
| **固定本地自签证书**（Keychain 自建 Code Signing 证书） | **稳定不变** | 本地自用且需要辅助功能/屏幕录制权限或稳定 `SMAppService` 登录项 | 用“钥匙串访问 → 证书助理 → 创建证书（代码签名）”建一张个人证书，构建时 `--sign "My Local Dev Cert"`，可彻底避免重编掉权限 |
| **Apple Developer ID + Notarization** | **稳定且全球可信** | 公开发布给外部用户 | 需要 Apple Developer 账号，配合 `codesign --options runtime --timestamp` + `notarytool` + `stapler` |

---

## 4 条通用一键验证命令

将 `<APP_NAME>`、`<BUNDLE_ID>` 替换为目标项目值运行：

```sh
# 1. Launch Services 中仅剩唯一一条 /Applications/<APP_NAME>.app
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -dump \
  | grep -E "path:.*<APP_NAME>\.app|identifier:.*<BUNDLE_ID>"

# 2. 磁盘上仅 /Applications/<APP_NAME>.app 存在，无 ~/Applications 重复副本
ls -ld "/Applications/<APP_NAME>.app" "$HOME/Applications/<APP_NAME>.app" 2>&1

# 3. 系统临时目录无残留构建目录
ls -d "${TMPDIR%/}"/<APP_NAME>-build-* "${TMPDIR%/}"/<APP_NAME>-release-* 2>/dev/null || echo "OK: temp clean"

# 4. 仓库已启用受版本控制的 post-commit 清理钩子
git config --get core.hooksPath
```
