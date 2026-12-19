// Publish a verified app using an atomic swap on the destination volume.
import AppKit

private let fm = FileManager.default
private let identifier = "io.github.youfuyu.DeskMuse"
private let legacyIdentifiers: Set<String> = ["local.deskmuse.DeskMuse"]
private let applications = URL(fileURLWithPath: "/Applications", isDirectory: true)
private let target = applications.appendingPathComponent("DeskMuse.app")
private let userLegacy = fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications/DeskMuse.app")
private let legacy = URL(fileURLWithPath:fm.currentDirectoryPath).appendingPathComponent("dist/DeskMuse.app")
private let lsregisterPath = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

func updateLaunchServices(_ flag:String, _ url:URL) {
    guard fm.fileExists(atPath:lsregisterPath) else { return }
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath:lsregisterPath)
    proc.arguments = [flag, url.path]
    proc.standardOutput = FileHandle.nullDevice
    proc.standardError = FileHandle.nullDevice
    try? proc.run()
    proc.waitUntilExit()
}

struct InstallError: LocalizedError {
    let reason:String
    init(_ reason:String) { self.reason = reason }
    var errorDescription:String? { reason }
}

func checkIdentity(_ url:URL, allowLegacy:Bool = false) throws {
    let properties = try url.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey])
    let plist = NSDictionary(contentsOf:url.appendingPathComponent("Contents/Info.plist"))
    let bundleID = plist?["CFBundleIdentifier"] as? String
    let validID = bundleID == identifier || (allowLegacy && bundleID.map { legacyIdentifiers.contains($0) } == true)
    guard properties.isDirectory == true, properties.isSymbolicLink == false,
          validID,
          plist?["CFBundleExecutable"] as? String == "DeskMuse" else {
        throw InstallError("路径不是 DeskMuse 应用，未覆盖 \(url.path)")
    }
}

func execute(_ path:String,_ args:[String]) throws {
    let task = Process()
    task.executableURL = URL(fileURLWithPath:path)
    task.arguments = args
    try task.run()
    task.waitUntilExit()
    if task.terminationStatus != 0 { throw InstallError("\(path) 执行失败") }
}

func running(_ url:URL, includeLegacy:Bool = false) -> [NSRunningApplication] {
    let ids = includeLegacy ? [identifier] + Array(legacyIdentifiers) : [identifier]
    let targetPath = url.resolvingSymlinksInPath().path
    var seen = Set<pid_t>()
    var apps: [NSRunningApplication] = []
    for id in ids {
        for app in NSRunningApplication.runningApplications(withBundleIdentifier:id) {
            guard !app.isTerminated,
                  app.bundleURL?.resolvingSymlinksInPath().path == targetPath,
                  seen.insert(app.processIdentifier).inserted else { continue }
            apps.append(app)
        }
    }
    return apps
}

func waitUntil(_ ready:()->Bool) -> Bool {
    let end = Date().addingTimeInterval(8)
    repeat {
        if ready() { return true }
        RunLoop.current.run(until:Date().addingTimeInterval(0.1))
    } while Date() < end
    return false
}

func stop(_ instances:[NSRunningApplication]) throws {
    for app in instances { _ = app.terminate() }
    guard waitUntil({ instances.allSatisfy { $0.isTerminated } }) else {
        throw InstallError("旧版仍在运行，安装已停止。")
    }
}

func swap(_ first:URL,_ second:URL) throws {
    guard renamex_np(first.path,second.path,UInt32(RENAME_SWAP)) == 0 else {
        throw NSError(domain:NSPOSIXErrorDomain,code:Int(errno))
    }
}

func install(_ source:URL) throws {
    try checkIdentity(source)
    try fm.createDirectory(at:applications,withIntermediateDirectories:true)
    let replacing = fm.fileExists(atPath:target.path)
    if replacing { try checkIdentity(target, allowLegacy:true) }

    let stage = applications.appendingPathComponent(".DeskMuse-stage-"+UUID().uuidString)
    try fm.createDirectory(at:stage,withIntermediateDirectories:false)
    var keepStage = false
    defer {
        if !keepStage {
            updateLaunchServices("-u", stage.appendingPathComponent("DeskMuse.app"))
            do { try fm.removeItem(at:stage) }
            catch { fputs("临时安装目录清理失败：\(stage.path)\n",stderr) }
        }
    }
    let candidate = stage.appendingPathComponent("DeskMuse.app")
    try fm.copyItem(at:source,to:candidate)
    try execute("/usr/bin/codesign",["--verify","--strict",candidate.path])
    let old = running(target, includeLegacy:true)
    let userOld = running(userLegacy, includeLegacy:true)
    let project = running(legacy, includeLegacy:true)
    let restart = !old.isEmpty ? target : (!userOld.isEmpty ? userLegacy : (!project.isEmpty ? legacy : nil))
    try stop(old + userOld + project)
    var published = false
    do {
        if replacing { try swap(candidate,target) }
        else { try fm.moveItem(at:candidate,to:target) }
        published = true
        try execute("/usr/bin/codesign",["--verify","--strict",target.path])
        try execute("/usr/bin/open",["-n","-g",target.path])
        guard waitUntil({ running(target).contains(where:{ $0.isFinishedLaunching }) }) else {
            throw InstallError("新版未能从应用程序目录启动。")
        }
        // Keep only the single canonical copy in /Applications/DeskMuse.app.
        if fm.fileExists(atPath:userLegacy.path), (try? checkIdentity(userLegacy, allowLegacy:true)) != nil {
            updateLaunchServices("-u", userLegacy)
            try? fm.removeItem(at:userLegacy)
        }
        updateLaunchServices("-f", target)
        print("PASS: \(replacing ? "updated" : "installed") and launched \(target.path)")
    } catch {
        if published {
            // If rollback itself fails, retain the previous bundle for recovery.
            keepStage = replacing
            try stop(running(target))
            if replacing { try swap(candidate,target) }
            else { try fm.moveItem(at:target,to:candidate) }
            keepStage = false
        }
        if let restart { try? execute("/usr/bin/open",["-g",restart.path]) }
        throw error
    }
}

do {
    guard CommandLine.arguments.count == 2 else { throw InstallError("请运行 scripts/test") }
    try install(URL(fileURLWithPath:CommandLine.arguments[1]))
} catch { fputs("DeskMuse · \(error.localizedDescription)\n",stderr); exit(1) }
