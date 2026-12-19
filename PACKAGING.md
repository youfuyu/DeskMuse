# macOS Single-App Build, Cleanup & Launch Hygiene Guide

> **通用工程方案（项目无关）**：适用于任意 macOS 桌面应用（**SwiftPM / Xcode / Tauri / Electron / Flutter**）。  
> 目标：确保本机磁盘与 macOS Launch Services 注册表中**始终只有 `/Applications/<APP_NAME>.app` 一份权威程序**，彻底避免 Spotlight 开错版本、出现重复登录项、或误双击导致双开。

---

## 给 AI Agent 的一键接入步骤（SOP）

如果你是接手任意 macOS 仓库的 AI Agent，按以下 5 步直接落地，无需向用户反复询问细节：

1. **自动识别项目元信息**：
   - `APP_NAME` & `BUNDLE_ID`：依次检查 `Info.plist`（`CFBundleName` / `CFBundleIdentifier`）、`*.xcodeproj/project.pbxproj`、`src-tauri/tauri.conf.json`（`productName` / `identifier`）或 `package.json`（`build.appId`）。
   - 收集曾使用过的旧 Bundle ID（若有）加入清理脚本的 `IDS` 集合。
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
- **启动清残 + 退出注销闭环**：每个构建持有自己的临时目录锁。清扫时只处理名字匹配、归当前用户所有且能独占锁文件的目录。退出前先用 `lsregister -u` 注销，再删除目录。未标记的旧目录保留，避免误删。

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
    do { try proc.run(); proc.waitUntilExit() } catch { return }
}

// 在项目根目录的构建函数内执行。发布时将 build 改成 release。
let projectLock = open(".", O_RDONLY | O_SHLOCK | O_CLOEXEC)
guard projectLock >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
defer { close(projectLock) }
let work = FileManager.default.temporaryDirectory.appendingPathComponent("<APP_NAME>-build-" + UUID().uuidString)
try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
let lease = open(work.appendingPathComponent(".build.lock").path,
                 O_CREAT | O_EXCL | O_EXLOCK | O_WRONLY | O_CLOEXEC, 0o600)
guard lease >= 0 else {
    let code = errno
    try? FileManager.default.removeItem(at: work)
    throw NSError(domain: NSPOSIXErrorDomain, code: Int(code))
}
defer { close(lease) }
defer {
    unregisterBundle(work.appendingPathComponent("<APP_NAME>.app"))
    unregisterBundle(work.appendingPathComponent("dmg-root/<APP_NAME>.app"))
    try? FileManager.default.removeItem(at: work)
}
let sweep = Process()
sweep.executableURL = URL(fileURLWithPath: "scripts/clean")
sweep.arguments = ["--scratch-only"]
try sweep.run()
sweep.waitUntilExit()
// 在此构建并验证，持续持锁至退出。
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
1. **顶部参数自动探测**：默认从 `Info.plist` 读取 `APP_NAME` 与 `BUNDLE_ID`，在文件顶部设置旧 ID、保留子目录和临时目录命名规则。
2. **只删构建产物，不误删用户文件**：
   - 跳过符号链接指向的构建目录。回收 `.build/` 缓存时保留白名单。仅处理符合项目命名的发布包。删除应用副本前检查 Bundle ID 和可执行文件名，删除用户目录副本前还需核实系统目录的应用身份。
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

复制到目标仓库的 `scripts/clean` 并执行 `chmod +x scripts/clean`。需要 Python 3 和项目根目录的 `Info.plist`。按实际项目调整 `IDS`、`PRESERVE`、`ARCHIVE` 和可执行文件名。构建进程和清理脚本须使用相同锁文件名。本页通用模板使用 `.build.lock`，DeskMuse 仓库使用 `.deskmuse-build.lock`。

```python
#!/usr/bin/env python3
"""Clean project outputs. Never follow build-root links or guess liveness from mtime."""
import argparse
import fcntl
import os
from pathlib import Path
import plistlib
import re
import shutil
import stat
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parent.parent
LSREG = Path("/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister")
with Path(os.environ.get("INFO_PLIST") or ROOT / "Info.plist").open("rb") as stream:
    INFO = plistlib.load(stream)
NAME = os.environ.get("APP_NAME") or INFO["CFBundleName"]
if not NAME or "/" in NAME or NAME in (".", ".."):
    raise ValueError("无效的应用名称")
IDS = {os.environ.get("BUNDLE_ID") or INFO["CFBundleIdentifier"]}
CANONICAL = Path("/Applications") / (NAME + ".app")
DUPLICATE = Path.home() / "Applications" / CANONICAL.name
SCRATCH = re.compile(re.escape(NAME) + r"-(?:build|release)-[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}")
ARCHIVE = re.compile(re.escape(NAME) + r"-[0-9a-zA-Z._-]+-macos-(?:arm64|universal)\.(?:zip|dmg)")
PRESERVE = {"pack-backups"}


def directory(path):
    return not path.is_symlink() and path.is_dir()


def known_app(path):
    contents = path / "Contents"
    info = contents / "Info.plist"
    if not directory(path) or not directory(contents) or info.is_symlink() or not info.is_file():
        return False
    try:
        with info.open("rb") as stream:
            doc = plistlib.load(stream)
        return isinstance(doc, dict) and doc.get("CFBundleIdentifier") in IDS and doc.get("CFBundleExecutable") == NAME
    except (OSError, ValueError, plistlib.InvalidFileException, TypeError):
        return False


def register(flag, path):
    if os.access(LSREG, os.X_OK):
        subprocess.run([LSREG, flag, path], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def remove_app(path):
    if known_app(path):
        register("-u", path)
        shutil.rmtree(path)
        return 1
    return 0


def sweep(base):
    removed = 0
    for path in base.iterdir():
        if not SCRATCH.fullmatch(path.name) or not directory(path):
            continue
        # The builder creates and exclusively locks this file in one open(2).
        # Directories from unrelated tools and older, unmarked builds are left alone.
        lock = path / ".build.lock"
        try:
            if path.lstat().st_uid != os.getuid() or not stat.S_ISREG(lock.lstat().st_mode):
                continue
            fd = os.open(lock, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
        except OSError:
            continue
        try:
            try:
                fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
                if not os.path.samestat(os.fstat(fd), lock.lstat()):
                    continue
            except OSError:
                continue
            for folder in (path, path / "dmg-root"):
                app = folder / CANONICAL.name
                if directory(folder) and known_app(app):
                    register("-u", app)
            shutil.rmtree(path)
            removed += 1
        finally:
            os.close(fd)
    return removed


def clean_archives(folder):
    removed = 0
    for item in folder.iterdir():
        if not item.is_symlink() and item.is_file() and ARCHIVE.fullmatch(item.name):
            item.unlink()
            removed += 1
    sums = folder / "SHA256SUMS.txt"
    if not sums.is_symlink() and sums.is_file() and sums.stat().st_size < 8192:
        lines = sums.read_text(errors="replace").splitlines()
        if lines and all(re.fullmatch(r"[0-9a-f]{64}  " + ARCHIVE.pattern, line) for line in lines):
            sums.unlink()
            removed += 1
    return removed


def remove_empty(folder):
    if not any(folder.iterdir()):
        folder.rmdir()


def local_outputs(clean_all):
    removed = remove_app(ROOT / CANONICAL.name)
    build = ROOT / ".build"
    if directory(build):
        for item in build.iterdir():
            if item.name in PRESERVE:
                continue
            if item.suffix == ".app":
                removed += remove_app(item)
            else:
                if directory(item):
                    shutil.rmtree(item)
                else:
                    item.unlink()
                removed += 1
        remove_empty(build)
    dist = ROOT / "dist"
    if directory(dist):
        removed += remove_app(dist / CANONICAL.name)
        removed += clean_archives(dist)
        for item in dist.iterdir():
            if item.name.startswith("release-") and directory(item):
                count = clean_archives(item)
                if count:
                    removed += count
                    remove_empty(item)
            elif clean_all and item.suffix == ".gif" and not item.is_symlink() and item.is_file():
                item.unlink()
                removed += 1
        remove_empty(dist)
    cache = ROOT / "scripts/__pycache__"
    if directory(cache.parent) and directory(cache):
        shutil.rmtree(cache)
        removed += 1
    if directory(DUPLICATE.parent) and known_app(CANONICAL) and known_app(DUPLICATE):
        if not DUPLICATE.samefile(CANONICAL):
            removed += remove_app(DUPLICATE)
    return removed


def prune_registrations():
    if not os.access(LSREG, os.X_OK):
        return 0
    proc = subprocess.run([LSREG, "-dump"], capture_output=True, text=True, errors="replace")
    if proc.returncode != 0:
        return 0
    canonical_exists = known_app(CANONICAL)
    markers = ("/DerivedData/", "/Build/Products/", "/var/folders/", "/tmp/", "/Volumes/", "/.build/", "/dist/", "/target/")
    stale = set()
    for block in re.split(r"-{20,}", proc.stdout):
        ident = re.search(r"^\s*identifier:\s*(\S+)\s*$", block, re.MULTILINE)
        if not ident or ident.group(1) not in IDS:
            continue
        match = re.search(r"^\s*path:\s*(.+?)\s+\(0x[0-9a-fA-F]+\)\s*$", block, re.MULTILINE)
        if not match:
            continue
        path = Path(match.group(1).strip())
        if path == CANONICAL or not path.is_absolute():
            continue
        if path.exists() and any(SCRATCH.fullmatch(part) for part in path.parts):
            continue
        if canonical_exists or any(m in str(path) for m in markers) or not path.exists():
            stale.add(path)
    for path in stale:
        register("-u", path)
    if canonical_exists:
        register("-f", CANONICAL)
    return len(stale)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--quiet", "-q", action="store_true")
    parser.add_argument("--all", action="store_true")
    parser.add_argument("--scratch-only", action="store_true")
    args = parser.parse_args()
    removed = sweep(Path(os.environ.get("TMPDIR") or tempfile.gettempdir()))
    if args.scratch_only:
        return
    # Shared by build/release for their whole lifetime, including writing dist/.
    fd = os.open(ROOT, os.O_RDONLY | os.O_DIRECTORY)
    try:
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            if not args.quiet:
                print("构建或清理正在进行，已跳过本地清理。")
            return
        removed += local_outputs(args.all)
        pruned = prune_registrations()
    finally:
        os.close(fd)
    if removed or pruned or not args.quiet:
        print(f"{NAME} 已清理 {removed} 项构建产物，注销 {pruned} 条 Launch Services 记录。")


if __name__ == "__main__":
    main()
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
