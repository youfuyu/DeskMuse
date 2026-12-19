import Foundation

struct DeliveryError: LocalizedError {
    let detail: String
    init(_ detail: String) { self.detail = detail }
    var errorDescription: String? { detail }
}

func deliver() throws {
    let flags = Set(CommandLine.arguments.dropFirst())
    let allowed: Set<String> = ["--test", "--install"]
    guard flags.count == CommandLine.arguments.count - 1, flags.isSubset(of: allowed) else {
        throw DeliveryError("用法：scripts/build [--test] [--install]")
    }
    let test = flags.contains("--test")
    let shouldInstall = flags.contains("--install")

    let fm = FileManager.default
    let lsregister = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
    func unregisterBundle(_ url: URL) {
        guard fm.fileExists(atPath: lsregister) else { return }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: lsregister)
        proc.arguments = ["-u", url.path]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do { try proc.run(); proc.waitUntilExit() } catch { return }
    }
    // scripts/clean takes the exclusive side before touching repository outputs.
    let projectLock = open(".", O_RDONLY | O_SHLOCK | O_CLOEXEC)
    guard projectLock >= 0 else { throw DeliveryError("无法锁定构建目录。") }
    defer { close(projectLock) }
    let work = fm.temporaryDirectory.appendingPathComponent("DeskMuse-build-" + UUID().uuidString)
    try fm.createDirectory(at: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    let lease = open(work.appendingPathComponent(".deskmuse-build.lock").path,
                     O_CREAT | O_EXCL | O_EXLOCK | O_WRONLY | O_CLOEXEC, 0o600)
    guard lease >= 0 else {
        try? fm.removeItem(at: work)
        throw DeliveryError("无法锁定临时构建目录。")
    }
    defer { close(lease) }
    defer {
        // Always unregister the temporary .app from Launch Services before deleting it
        // so macOS never caches stale build paths under the production Bundle ID.
        unregisterBundle(work.appendingPathComponent("DeskMuse.app"))
        do { try fm.removeItem(at: work) }
        catch { fputs("未能清理临时目录 \(work.path)\n", stderr) }
    }

    @discardableResult
    func run(_ arguments: [String], capture: Bool = false) throws -> String {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        child.arguments = arguments
        var env = ProcessInfo.processInfo.environment
        env["DESKMUSE_WORK"] = work.path
        child.environment = env
        let pipe = Pipe()
        if capture { child.standardOutput = pipe }
        try child.run()
        let data = capture ? pipe.fileHandleForReading.readDataToEndOfFile() : Data()
        child.waitUntilExit()
        guard child.terminationStatus == 0 else {
            throw DeliveryError("步骤失败：\(arguments.joined(separator: " "))")
        }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    try run(["scripts/clean", "--scratch-only"])
    let scratch = ["--scratch-path", work.appendingPathComponent("swiftpm").path]
    if test { try run(["swift", "test"] + scratch) }
    let release = ["swift", "build", "-c", "release"] + scratch
    try run(release)
    let bin = try run(release + ["--show-bin-path"], capture: true)
    let app = work.appendingPathComponent("DeskMuse.app")
    let mac = app.appendingPathComponent("Contents/MacOS")
    let resources = app.appendingPathComponent("Contents/Resources")
    try fm.createDirectory(at: mac, withIntermediateDirectories: true)
    try fm.createDirectory(at: resources, withIntermediateDirectories: true)
    let helpers = app.appendingPathComponent("Contents/Helpers")
    try fm.createDirectory(at: helpers, withIntermediateDirectories: true)
    let helper = helpers.appendingPathComponent("DeskMuseHook")
    try fm.copyItem(at: URL(fileURLWithPath: bin).appendingPathComponent("DeskMuseHook"), to: helper)
    try run(["codesign", "--force", "--sign", "-", "--identifier", "io.github.youfuyu.DeskMuse.helper", helper.path])
    try fm.createSymbolicLink(atPath: helpers.appendingPathComponent("DeskMuseCodex").path, withDestinationPath: "DeskMuseHook")
    let executable = mac.appendingPathComponent("DeskMuse")
    try fm.copyItem(at: URL(fileURLWithPath: bin).appendingPathComponent("DeskMuse"), to: executable)
    try fm.copyItem(at: URL(fileURLWithPath: "Info.plist"), to: app.appendingPathComponent("Contents/Info.plist"))
    try run(["scripts/packs", "stage", resources.appendingPathComponent("Characters").path])
    if test {
        try run(["scripts/test-packs"])
        try run(["python3", "scripts/test-clean"])
    }
    try run(["scripts/icon", resources.path])
    try run(["codesign", "--force", "--sign", "-", app.path])
    try run(["codesign", "--verify", "--strict", app.path])
    if test { try run([executable.path, "--verify"]) }

    if shouldInstall {
        try run(["swift", "scripts/install.swift", app.path])
    } else {
        print("PASS: verified DeskMuse.app (temp build cleaned; not installed — use GitHub Releases DMG or pass --install to update /Applications/DeskMuse.app)")
    }
}

do { try deliver() }
catch { fputs("DeskMuse · \(error.localizedDescription)\n", stderr); exit(1) }
