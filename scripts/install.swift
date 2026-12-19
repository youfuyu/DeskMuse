// Publish a verified app using an atomic swap on the destination volume.
import AppKit

private let fm = FileManager.default
private let identifier = "local.deskmuse.DeskMuse"
private let applications = fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications")
private let target = applications.appendingPathComponent("DeskMuse.app")
private let legacy = URL(fileURLWithPath:fm.currentDirectoryPath).appendingPathComponent("dist/DeskMuse.app")

struct InstallError: LocalizedError {
    let reason:String
    init(_ reason:String) { self.reason = reason }
    var errorDescription:String? { reason }
}

func checkIdentity(_ url:URL) throws {
    let properties = try url.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey])
    guard properties.isDirectory == true, properties.isSymbolicLink == false,
          let plist = NSDictionary(contentsOf:url.appendingPathComponent("Contents/Info.plist")),
          plist["CFBundleIdentifier"] as? String == identifier,
          plist["CFBundleExecutable"] as? String == "DeskMuse" else {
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

func running(_ url:URL) -> [NSRunningApplication] {
    NSRunningApplication.runningApplications(withBundleIdentifier:identifier).filter {
        $0.bundleURL?.resolvingSymlinksInPath().path == url.resolvingSymlinksInPath().path && !$0.isTerminated
    }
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
    if replacing { try checkIdentity(target) }

    let stage = applications.appendingPathComponent(".DeskMuse-stage-"+UUID().uuidString)
    try fm.createDirectory(at:stage,withIntermediateDirectories:false)
    var keepStage = false
    defer {
        if !keepStage {
            do { try fm.removeItem(at:stage) }
            catch { fputs("临时安装目录清理失败：\(stage.path)\n",stderr) }
        }
    }
    let candidate = stage.appendingPathComponent("DeskMuse.app")
    try fm.copyItem(at:source,to:candidate)
    try execute("/usr/bin/codesign",["--verify","--strict",candidate.path])
    let old = running(target)
    let project = running(legacy)
    let restart = !old.isEmpty ? target : (!project.isEmpty ? legacy : nil)
    try stop(old + project)
    var published = false
    do {
        if replacing { try swap(candidate,target) }
        else { try fm.moveItem(at:candidate,to:target) }
        published = true
        try execute("/usr/bin/codesign",["--verify","--strict",target.path])
        try execute("/usr/bin/open",["-n","-g",target.path])
        guard waitUntil({ running(target).contains(where:{ $0.isFinishedLaunching }) }) else {
            throw InstallError("新版未能从用户应用程序目录启动。")
        }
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
