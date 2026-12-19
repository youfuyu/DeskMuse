import Foundation
import CryptoKit

/// The only data crossing the process boundary. Never pass the original hook
/// input to the application, including prompts, paths, model output or commands.
public struct CodexSignal: Codable, Sendable, Equatable {
    public enum Phase:String, Codable, Sendable {
        case thinking, working, completed, failedAttempt, interrupted, sessionEnd
    }
    /// Omitted (nil) for default "codex" payloads to stay wire-compatible with older helpers.
    public let client:String?
    public let phase:Phase
    public let session:String
    public let turn:String?

    public var effectiveClient:String { client ?? "codex" }

    public init(client:String? = nil, phase:Phase, session:String, turn:String?) {
        self.client = client
        self.phase = phase
        self.session = session
        self.turn = turn
    }

    private struct Envelope: Decodable {
        let client:String?
        let hook_event_name:String?
        let phase:String?
        let session_id:String?
        let turn_id:String?
        let agent_id:String?
        let status:String?
    }

    public static func validClientID(_ value:String) -> Bool {
        !value.isEmpty && value.utf8.count <= 32 &&
        value.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95 }
    }

    public static func make(client:String? = nil, phase:Phase, session:String, turn:String? = nil) -> Self? {
        guard !session.isEmpty, session.utf8.count <= 512 else { return nil }
        let normalizedClient:String?
        if let rawClient = client?.trimmingCharacters(in:.whitespacesAndNewlines).lowercased(), !rawClient.isEmpty {
            guard validClientID(rawClient) else { return nil }
            normalizedClient = rawClient == "codex" ? nil : rawClient
        } else {
            normalizedClient = nil
        }
        let hashedSession = token(session)
        if phase == .sessionEnd {
            return Self(client:normalizedClient,phase:phase,session:hashedSession,turn:nil)
        }
        guard let turn, !turn.isEmpty, turn.utf8.count <= 512 else { return nil }
        return Self(client:normalizedClient,phase:phase,session:hashedSession,turn:token(hashedSession+"|"+turn))
    }

    public static func parse(_ input:Data, client explicitClient:String? = nil) -> Self? {
        guard let hook = try? JSONDecoder().decode(Envelope.self,from:input),
              hook.agent_id == nil,
              let rawSession = hook.session_id, !rawSession.isEmpty, rawSession.utf8.count <= 512 else { return nil }

        let phase:Phase
        if let eventName = hook.hook_event_name {
            switch eventName {
            case "PreModelRequest", "UserPromptSubmit", "Thinking":
                phase = .thinking
            case "PreToolUse", "PostToolUse", "Working":
                phase = .working
            case "Stop", "SubagentStop", "Completed":
                phase = .completed
            case "Interrupt", "Cancelled":
                phase = .interrupted
            case "SessionEnd":
                phase = .sessionEnd
            case "PostModelRequest":
                switch hook.status {
                case "failed": phase = .failedAttempt
                case "cancelled": phase = .interrupted
                default: return nil
                }
            default:
                return nil
            }
        } else if let rawPhase = hook.phase {
            switch rawPhase.lowercased() {
            case "thinking": phase = .thinking
            case "working": phase = .working
            case "completed", "success", "done": phase = .completed
            case "failed", "failedattempt", "failed_attempt", "error": phase = .failedAttempt
            case "interrupted", "cancelled", "cancel": phase = .interrupted
            case "sessionend", "session_end", "end": phase = .sessionEnd
            default: return nil
            }
        } else {
            return nil
        }

        let resolvedClient = explicitClient ?? hook.client
        let turn = hook.turn_id ?? (resolvedClient != nil && resolvedClient != "codex" ? "default" : nil)
        return make(client:resolvedClient,phase:phase,session:rawSession,turn:turn)
    }

    private static func token(_ value:String) -> String {
        SHA256.hash(data:Data(value.utf8)).prefix(16).map { String(format:"%02x",$0) }.joined()
    }

    public var valid:Bool {
        func matches(_ value:String) -> Bool {
            value.utf8.count == 32 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
        }
        let clientOK = client.map(Self.validClientID) ?? true
        return clientOK && matches(session) && (phase == .sessionEnd ? turn == nil : turn.map(matches) == true)
    }
}
