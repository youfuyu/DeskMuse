import Foundation

struct ReleaseError: LocalizedError {
    let detail: String
    init(_ detail: String) { self.detail = detail }
    var errorDescription: String? { detail }
}

struct Options {
    var version: String?
    var outputDir: String?
    var arch = "arm64"
    var skipTests = false
}

func parseOptions(_ args: [String]) throws -> Options {
    var opts = Options()
    var i = 0
    while i < args.count {
        switch args[i] {
        case "--version":
            i += 1
            guard i < args.count else { throw ReleaseError("缺少 --version 参数值") }
            opts.version = args[i]
        case "--output":
            i += 1
            guard i < args.count else { throw ReleaseError("缺少 --output 参数值") }
            opts.outputDir = args[i]
        case "--arch":
            i += 1
            guard i < args.count else { throw ReleaseError("缺少 --arch 参数值") }
            let value = args[i].lowercased()
            guard value == "arm64" || value == "universal" else {
                throw ReleaseError("--arch 仅支持 arm64 或 universal")
            }
            opts.arch = value
        case "--skip-tests":
            opts.skipTests = true
        case "-h", "--help":
            print("用法：scripts/release [--version 1.2.0] [--output <dir>] [--arch arm64|universal] [--skip-tests]")
            exit(0)
        default:
            throw ReleaseError("未知参数：\(args[i])")
        }
        i += 1
    }
    return opts
}

func normalizedVersion(_ raw: String?) throws -> String {
    let plistURL = URL(fileURLWithPath: "Info.plist")
    let plist = NSDictionary(contentsOf: plistURL)
    let fallback = (plist?["CFBundleShortVersionString"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    let source = (raw ?? fallback ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    let cleaned = source.hasPrefix("v") || source.hasPrefix("V") ? String(source.dropFirst()) : source
    guard !cleaned.isEmpty,
          cleaned.range(of: #"^[0-9A-Za-z][0-9A-Za-z._-]*$"#, options: .regularExpression) != nil else {
        throw ReleaseError("无效的版本号：\(source)")
    }
    return cleaned
}

func buildRelease() throws {
    let opts = try parseOptions(Array(CommandLine.arguments.dropFirst()))
    let version = try normalizedVersion(opts.version)
    let fm = FileManager.default
    let env = ProcessInfo.processInfo.environment

    let lsregister = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
    func unregisterBundle(_ url: URL) {
        guard fm.fileExists(atPath: lsregister) else { return }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: lsregister)
        proc.arguments = ["-u", url.path]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try? proc.run()
        proc.waitUntilExit()
    }
    if let entries = try? fm.contentsOfDirectory(
        at: fm.temporaryDirectory,
        includingPropertiesForKeys: [.contentModificationDateKey],
        options: [.skipsHiddenFiles]
    ) {
        let cutoff = Date().addingTimeInterval(-300)
        for dir in entries where dir.lastPathComponent.hasPrefix("DeskMuse-release-") {
            let modified = (try? dir.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            if modified < cutoff {
                unregisterBundle(dir.appendingPathComponent("DeskMuse.app"))
                unregisterBundle(dir.appendingPathComponent("dmg-root/DeskMuse.app"))
                try? fm.removeItem(at: dir)
            }
        }
    }
    let work = fm.temporaryDirectory.appendingPathComponent("DeskMuse-release-" + UUID().uuidString)
    try fm.createDirectory(at: work, withIntermediateDirectories: false)
    defer {
        unregisterBundle(work.appendingPathComponent("DeskMuse.app"))
        unregisterBundle(work.appendingPathComponent("dmg-root/DeskMuse.app"))
        do { try fm.removeItem(at: work) }
        catch { fputs("未能清理临时目录 \(work.path)\n", stderr) }
    }

    let outputURL: URL = {
        if let dir = opts.outputDir {
            return URL(fileURLWithPath: dir, isDirectory: true)
        }
        return URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true)
            .appendingPathComponent("dist/release-\(version)", isDirectory: true)
    }()
    try fm.createDirectory(at: outputURL, withIntermediateDirectories: true)

    @discardableResult
    func run(_ arguments: [String], cwd: URL? = nil, capture: Bool = false) throws -> String {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        child.arguments = arguments
        if let cwd { child.currentDirectoryURL = cwd }
        var childEnv = env
        childEnv["DESKMUSE_WORK"] = work.path
        child.environment = childEnv
        let pipe = Pipe()
        if capture { child.standardOutput = pipe }
        try child.run()
        let data = capture ? pipe.fileHandleForReading.readDataToEndOfFile() : Data()
        child.waitUntilExit()
        guard child.terminationStatus == 0 else {
            throw ReleaseError("步骤失败：\(arguments.joined(separator: " "))")
        }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    let scratch = ["--scratch-path", work.appendingPathComponent("swiftpm").path]
    let archFlags: [String] = opts.arch == "universal"
        ? ["--arch", "arm64", "--arch", "x86_64"]
        : ["--arch", "arm64"]

    if !opts.skipTests {
        try run(["swift", "test"] + scratch)
    }

    let releaseBuild = ["swift", "build", "-c", "release"] + archFlags + scratch
    try run(releaseBuild)
    let binDir = URL(fileURLWithPath: try run(releaseBuild + ["--show-bin-path"], capture: true))

    // Assemble DeskMuse.app
    let app = work.appendingPathComponent("DeskMuse.app")
    let mac = app.appendingPathComponent("Contents/MacOS")
    let helpers = app.appendingPathComponent("Contents/Helpers")
    let resources = app.appendingPathComponent("Contents/Resources")
    try fm.createDirectory(at: mac, withIntermediateDirectories: true)
    try fm.createDirectory(at: helpers, withIntermediateDirectories: true)
    try fm.createDirectory(at: resources, withIntermediateDirectories: true)

    let helper = helpers.appendingPathComponent("DeskMuseHook")
    try fm.copyItem(at: binDir.appendingPathComponent("DeskMuseHook"), to: helper)
    try fm.createSymbolicLink(
        atPath: helpers.appendingPathComponent("DeskMuseCodex").path,
        withDestinationPath: "DeskMuseHook"
    )
    try fm.copyItem(at: binDir.appendingPathComponent("DeskMuse"), to: mac.appendingPathComponent("DeskMuse"))

    let bundledPlist = app.appendingPathComponent("Contents/Info.plist")
    try fm.copyItem(at: URL(fileURLWithPath: "Info.plist"), to: bundledPlist)
    try run(["plutil", "-replace", "CFBundleShortVersionString", "-string", version, bundledPlist.path])

    try run(["scripts/packs", "stage", resources.appendingPathComponent("Characters").path])
    if !opts.skipTests {
        try run(["scripts/packs", "check", "--strict"])
        try run(["scripts/test-packs"])
    }
    try run(["scripts/icon", resources.path])

    // Code signing (Developer ID if APPLE_SIGNING_IDENTITY is configured, otherwise ad-hoc)
    let signingIdentity = (env["APPLE_SIGNING_IDENTITY"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    let useDeveloperID = !signingIdentity.isEmpty
    if useDeveloperID {
        try run([
            "codesign", "--force", "--options", "runtime", "--timestamp",
            "--sign", signingIdentity,
            "--identifier", "io.github.youfuyu.DeskMuse.helper",
            helper.path
        ])
        try run([
            "codesign", "--force", "--options", "runtime", "--timestamp",
            "--sign", signingIdentity,
            app.path
        ])
    } else {
        try run([
            "codesign", "--force", "--sign", "-",
            "--identifier", "io.github.youfuyu.DeskMuse.helper",
            helper.path
        ])
        try run(["codesign", "--force", "--sign", "-", app.path])
    }
    try run(["codesign", "--verify", "--deep", "--strict", app.path])

    // Archive paths
    let baseName = "DeskMuse-\(version)-macos-\(opts.arch)"
    let zipURL = outputURL.appendingPathComponent("\(baseName).zip")
    let dmgURL = outputURL.appendingPathComponent("\(baseName).dmg")
    if fm.fileExists(atPath: zipURL.path) { try fm.removeItem(at: zipURL) }
    if fm.fileExists(atPath: dmgURL.path) { try fm.removeItem(at: dmgURL) }

    // 1) ZIP via ditto (preserves symlinks, code signature, and resource metadata)
    try run(["ditto", "-c", "-k", "--keepParent", app.path, zipURL.path])

    // 2) Optional Apple Notarization + Stapling
    let appleID = (env["APPLE_ID"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    let applePassword = (env["APPLE_APP_PASSWORD"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    let appleTeamID = (env["APPLE_TEAM_ID"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    let canNotarize = useDeveloperID && !appleID.isEmpty && !applePassword.isEmpty && !appleTeamID.isEmpty

    if canNotarize {
        try run([
            "xcrun", "notarytool", "submit", zipURL.path,
            "--apple-id", appleID,
            "--password", applePassword,
            "--team-id", appleTeamID,
            "--wait"
        ])
        try run(["xcrun", "stapler", "staple", app.path])
        try fm.removeItem(at: zipURL)
        try run(["ditto", "-c", "-k", "--keepParent", app.path, zipURL.path])
    }

    // 3) DMG with drag-to-Applications symlink
    let dmgRoot = work.appendingPathComponent("dmg-root")
    try fm.createDirectory(at: dmgRoot, withIntermediateDirectories: true)
    try run(["ditto", app.path, dmgRoot.appendingPathComponent("DeskMuse.app").path])
    try fm.createSymbolicLink(
        atPath: dmgRoot.appendingPathComponent("Applications").path,
        withDestinationPath: "/Applications"
    )
    try run([
        "hdiutil", "create",
        "-volname", "DeskMuse \(version)",
        "-srcfolder", dmgRoot.path,
        "-ov",
        "-format", "UDZO",
        dmgURL.path
    ])

    if useDeveloperID {
        try run(["codesign", "--force", "--timestamp", "--sign", signingIdentity, dmgURL.path])
    }
    if canNotarize {
        try run([
            "xcrun", "notarytool", "submit", dmgURL.path,
            "--apple-id", appleID,
            "--password", applePassword,
            "--team-id", appleTeamID,
            "--wait"
        ])
        try run(["xcrun", "stapler", "staple", dmgURL.path])
    }

    // 4) SHA-256 checksums (filenames only for portable `shasum -a 256 -c SHA256SUMS.txt`)
    let sums = try run(["shasum", "-a", "256", dmgURL.lastPathComponent, zipURL.lastPathComponent], cwd: outputURL, capture: true)
    let sumsURL = outputURL.appendingPathComponent("SHA256SUMS.txt")
    try (sums + "\n").write(to: sumsURL, atomically: true, encoding: .utf8)

    print("PASS: packaged DeskMuse \(version) (\(opts.arch), \(canNotarize ? "notarized" : (useDeveloperID ? "developer-id" : "ad-hoc")))")
    print("  DMG: \(dmgURL.path)")
    print("  ZIP: \(zipURL.path)")
    print("  SHA: \(sumsURL.path)")
}

do { try buildRelease() }
catch { fputs("DeskMuse Release · \(error.localizedDescription)\n", stderr); exit(1) }
