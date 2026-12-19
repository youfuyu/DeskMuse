import Carbon.HIToolbox
import Foundation

enum DeepSeekMarkdownBlock: Equatable, Sendable {
    case paragraph(String)
    case heading(level: Int, text: String)
    case bullet(String)
    case quote(String)
    case code(language: String, content: String)
}

enum DeepSeekMarkdownParser {
    static func parse(_ input: String) -> [DeepSeekMarkdownBlock] {
        let normalized = input
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")

        var blocks: [DeepSeekMarkdownBlock] = []
        var paragraphBuffer: [String] = []
        var inCodeBlock = false
        var codeLanguage = ""
        var codeLines: [String] = []

        func flushParagraph() {
            guard !paragraphBuffer.isEmpty else { return }
            let joined = paragraphBuffer.joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty {
                blocks.append(.paragraph(joined))
            }
            paragraphBuffer.removeAll()
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if inCodeBlock {
                if trimmed.hasPrefix("```") {
                    blocks.append(.code(language: codeLanguage, content: codeLines.joined(separator: "\n")))
                    inCodeBlock = false
                    codeLanguage = ""
                    codeLines.removeAll()
                } else {
                    codeLines.append(line)
                }
                continue
            }

            if trimmed.hasPrefix("```") {
                flushParagraph()
                inCodeBlock = true
                codeLanguage = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                codeLines.removeAll()
                continue
            }

            if trimmed.isEmpty {
                flushParagraph()
                continue
            }

            if let heading = parseHeading(trimmed) {
                flushParagraph()
                blocks.append(heading)
                continue
            }

            if trimmed.hasPrefix(">") {
                flushParagraph()
                let quoteText = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
                if !quoteText.isEmpty {
                    blocks.append(.quote(quoteText))
                }
                continue
            }

            if let bullet = parseBullet(trimmed) {
                flushParagraph()
                blocks.append(.bullet(bullet))
                continue
            }

            paragraphBuffer.append(line)
        }

        if inCodeBlock {
            blocks.append(.code(language: codeLanguage, content: codeLines.joined(separator: "\n")))
        } else {
            flushParagraph()
        }

        return blocks
    }

    private static func parseHeading(_ trimmed: String) -> DeepSeekMarkdownBlock? {
        var hashes = 0
        for ch in trimmed {
            if ch == "#" { hashes += 1 } else { break }
        }
        guard (1...6).contains(hashes) else { return nil }
        let rest = trimmed.dropFirst(hashes)
        guard rest.first == " " else { return nil }
        let text = rest.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        return .heading(level: hashes, text: text)
    }

    private static func parseBullet(_ trimmed: String) -> String? {
        for prefix in ["- ", "* ", "• "] {
            if trimmed.hasPrefix(prefix) {
                let text = String(trimmed.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                if !text.isEmpty { return text }
            }
        }
        return nil
    }

    static func inlineAttributed(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace
        )
        if let parsed = try? AttributedString(markdown: text, options: options) {
            return parsed
        }
        return AttributedString(text)
    }
}

enum DeepSeekEmotionAnalyzer {
    static func preferredPose(for reply: String, available: Set<Pose> = Set(Pose.standard)) -> Pose {
        let text = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = text.lowercased()

        func pick(_ candidates: [Pose]) -> Pose {
            for pose in candidates where available.contains(pose) {
                return pose
            }
            return available.contains(.idea) ? .idea : (available.first ?? .idea)
        }

        let shyKeywords = ["害羞", "不好意思", "过奖", "夸奖", "脸红", "谬赞", "谢谢夸"]
        if shyKeywords.contains(where: { lower.contains($0) }) {
            return pick([.shy, .happy, .idea])
        }

        let confidentKeywords = ["交给我", "包在我身上", "没问题", "放心吧", "一定可以", "肯定能", "搞定"]
        if confidentKeywords.contains(where: { lower.contains($0) }) {
            return pick([.confidence, .happy, .idea])
        }

        let happyKeywords = ["加油", "太棒了", "恭喜", "开心", "祝你", "辛苦啦", "棒棒", "太好了", "哈哈", "欢迎", "🎉", "😊", "✨"]
        if happyKeywords.contains(where: { lower.contains($0) }) {
            return pick([.happy, .idea])
        }

        let cautiousKeywords = ["需要注意", "风险", "谨慎", "不确定", "待确认", "可能存在", "权衡"]
        if cautiousKeywords.contains(where: { lower.contains($0) }) {
            return pick([.thinking, .idea])
        }

        return pick([.idea, .happy])
    }
}

/// System-wide Option+Shift+D shortcut via Carbon HIToolbox (requires no Accessibility permission).
@MainActor
final class GlobalHotkey {
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private var action: (() -> Void)?

    func register(action: @escaping () -> Void) {
        unregister()
        self.action = action

        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let installStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, userData in
                guard let userData else { return noErr }
                let instance = Unmanaged<GlobalHotkey>.fromOpaque(userData).takeUnretainedValue()
                MainActor.assumeIsolated {
                    instance.action?()
                }
                return noErr
            },
            1,
            &eventSpec,
            selfPtr,
            &handlerRef
        )
        guard installStatus == noErr else { return }

        let hotKeyID = EventHotKeyID(signature: OSType(0x444D534B), id: 1) // 'DMSK'
        let modifiers = UInt32(optionKey | shiftKey)
        let status = RegisterEventHotKey(
            UInt32(kVK_ANSI_D),
            modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
        if status != noErr {
            unregister()
        }
    }

    func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        if let handlerRef {
            RemoveEventHandler(handlerRef)
            self.handlerRef = nil
        }
        action = nil
    }
}
