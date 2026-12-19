import AppKit

final class PetPanel: NSPanel {
    init() {
        super.init(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class PetView: NSView {
    // The compositor plays the body even when the app has no scheduled
    // work (sleep). Blinks and short accents are painted independently.
    private let figure = CALayer()
    private let overlay = CALayer()
    private(set) var loopPose: Pose?
    private var still: CGImage?
    var image: NSImage? {
        didSet {
            guard oldValue !== image else { return }
            still = image?.cgImage(forProposedRect:nil,context:nil,hints:nil)
            showStill(still)
        }
    }

    private func withLayers(_ update:()->Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for plane in [figure,overlay] {
            if plane.superlayer == nil {
                plane.contentsGravity = .resizeAspect
                plane.minificationFilter = .trilinear
                layer?.addSublayer(plane)
            }
            plane.frame = bounds
        }
        update()
        CATransaction.commit()
    }

    func showing(_ cel:CGImage) -> Bool { figure.contents as AnyObject? === cel }
    var showingOriginal: Bool { still.map(showing) ?? false }

    func showStill(_ cel:CGImage?) {
        withLayers {
            figure.removeAnimation(forKey:"body")
            loopPose = nil
            figure.contents = cel ?? still
        }
    }

    func setBody(_ pose:Pose?, using library:AnimationLibrary) {
        guard pose != loopPose else { return }
        guard let pose, let clip = library.clips[pose]?[.body], clip.loops,
              let frames = library.bodyFrames(for:pose) else {
            showStill(nil)
            return
        }
        let animation = CAKeyframeAnimation(keyPath:"contents")
        animation.calculationMode = .discrete
        animation.values = frames
        animation.duration = clip.duration
        var elapsed = 0
        animation.keyTimes = clip.milliseconds.map { ms in
            defer { elapsed += ms }
            return NSNumber(value:Double(elapsed)/1000/clip.duration)
        }
        animation.repeatCount = .infinity
        withLayers {
            figure.contents = frames[0]
            figure.add(animation,forKey:"body")
            loopPose = pose
        }
    }

    func displayFrame(_ frame:CGImage?) {
        withLayers { overlay.contents = frame }
    }

    var settings: () -> Void = {}
    var openChat: () -> Void = {}
    var openDeepSeekSettings: () -> Void = {}
    override func rightMouseDown(with event:NSEvent) {
        let menu = NSMenu()
        let chat = NSMenuItem(title: "DeepSeek 对话…", action: #selector(triggerChat), keyEquivalent: "")
        chat.target = self
        menu.addItem(chat)
        let aiSettings = NSMenuItem(title: "DeepSeek 设置…", action: #selector(triggerDeepSeekSettings), keyEquivalent: "")
        aiSettings.target = self
        menu.addItem(aiSettings)
        menu.addItem(.separator())
        let expr = NSMenuItem(title: "表情设置…", action: #selector(triggerSettings), keyEquivalent: "")
        expr.target = self
        menu.addItem(expr)
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }
    @objc private func triggerChat() { openChat() }
    @objc private func triggerDeepSeekSettings() { openDeepSeekSettings() }
    @objc private func triggerSettings() { settings() }
    var begin: () -> Void = {}
    var finish: (Bool) -> Void = {_ in}
    var doubleClick: (() -> Void)?
    private var start = CGPoint.zero, origin = CGPoint.zero
    private var dragged = false
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        start = NSEvent.mouseLocation
        origin = window!.frame.origin
        dragged = false
        begin()
    }
    override func mouseDragged(with event: NSEvent) {
        let p = NSEvent.mouseLocation
        let dx = p.x-start.x, dy = p.y-start.y
        guard dragged || hypot(dx,dy) >= 4 else { return }
        dragged = true
        window?.setFrameOrigin(CGPoint(x:origin.x+dx,y:origin.y+dy))
    }
    override func mouseUp(with event: NSEvent) {
        if !dragged, event.clickCount == 2, let doubleClick {
            doubleClick()
            return
        }
        finish(dragged)
    }
    func breathe(_ active: Bool) {
        guard active else { layer?.removeAnimation(forKey:"breath"); return }
        guard layer?.animation(forKey:"breath") == nil else { return }
        let a = CABasicAnimation(keyPath:"transform.scale")
        a.fromValue = 1
        a.toValue = 0.992
        a.duration = 2.3
        a.autoreverses = true
        a.repeatCount = .infinity
        a.timingFunction = CAMediaTimingFunction(name:.easeInEaseOut)
        layer?.add(a,forKey:"breath")
    }
}

// Only complete, correctly registered clips enter the timeline. Decode the active
// pose's transparent layers on demand and discard them on a change of pose.
final class AnimationLibrary {
    private(set) var clips: [Pose:[Action:Clip]] = [:]
    private var folders: [Pose:[Action:URL]] = [:]
    private var pose: Pose?
    private var cache: [URL:CGImage] = [:]

    func replace(_ pose:Pose, folders:[Action:URL], clips values:[Action:Clip]) {
        self.folders[pose] = folders
        clips[pose] = values
        if pose == self.pose { cache.removeAll() }
    }

    // Validate the whole gesture before its first beat so a damaged hand cel
    // cannot flash the resting pose in the middle of a clap.
    func playbackClips(for pose:Pose, gestures:Bool) -> [Action:Clip] {
        if gestures, let gesture = clips[pose]?[.gesture],
           !gesture.frames.allSatisfy({ layer(for:pose,action:.gesture,frame:$0) != nil }) {
            clips[pose]?[.gesture] = nil
        }
        return clips[pose] ?? [:]
    }

    func bodyFrames(for pose:Pose) -> [CGImage]? {
        guard let clip = clips[pose]?[.body] else { return nil }
        let result = clip.frames.compactMap { layer(for:pose,action:.body,frame:$0) }
        return result.count == clip.frames.count ? result : nil
    }

    func layer(for pose:Pose,action:Action?,frame:String?) -> CGImage? {
        if pose != self.pose {
            cache.removeAll()
            self.pose = pose
        }
        guard let frame, let action, let folder = folders[pose]?[action] else { return nil }
        let url = folder.appendingPathComponent(frame+".png")
        if let stored = cache[url] { return stored }
        guard let source = CGImageSourceCreateWithURL(url as CFURL,nil),
              let image = CGImageSourceCreateImageAtIndex(source,0,[kCGImageSourceShouldCacheImmediately:true] as CFDictionary),
              image.width == 512, image.height == 512,
              [.first,.last,.premultipliedFirst,.premultipliedLast].contains(image.alphaInfo) else { return nil }
        cache[url] = image
        return image
    }
}
