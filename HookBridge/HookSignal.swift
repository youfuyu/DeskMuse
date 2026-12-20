import Foundation
import CryptoKit

/// The only data crossing the process boundary. Never pass the original hook
/// input to the application, including prompts, paths, model output or commands.
public struct HookSignal: Codable, Sendable, Equatable {
    public enum Phase:String, Codable, Sendable {
        case thinking, working, completed, failedAttempt, failed, interrupted, sessionEnd
    }
    public let client:String
    public let phase:Phase
    public let session:String
    public let turn:String?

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

    public static func make(client:String, phase:Phase, session:String, turn:String? = nil) -> Self? {
        let normalizedClient = client.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        guard validClientID(normalizedClient), !session.isEmpty, session.utf8.count <= 512 else { return nil }
        let hashedSession = token(session)
        // Only the receiving process can correlate separate helper invocations.
        // A missing turn on a non-Codex client denotes a session-scoped run.
        if phase == .sessionEnd || (normalizedClient != "codex" && turn == nil) {
            return Self(client:normalizedClient,phase:phase,session:hashedSession,turn:nil)
        }
        guard let turn, !turn.isEmpty, turn.utf8.count <= 512 else { return nil }
        return Self(client:normalizedClient,phase:phase,session:hashedSession,turn:token(hashedSession+"|"+turn))
    }

    private struct AntigravityHook: Decodable {
        let hookEventName: String
        let conversationId: String
        let rootConversationId: String?
        let terminationReason: String?
        let fullyIdle: Bool?

        var signal: HookSignal? {
            // Child conversations must not finish or replace the parent task.
            guard rootConversationId == nil || rootConversationId == conversationId else { return nil }
            let phase: Phase
            switch hookEventName {
            case "PreInvocation": phase = .thinking
            case "PreToolUse": phase = .working
            case "Stop":
                switch terminationReason {
                case "USER_CANCELED": phase = .interrupted
                case "ERROR", "MAX_INVOCATIONS", "MAX_FORCED_INVOCATIONS", "MAX_TOKEN_BUDGET_EXCEEDED":
                    phase = .failed
                default:
                    guard fullyIdle != false else { return nil }
                    phase = .completed
                }
            default: return nil
            }
            // invocationNum increments within a single turn, so correlate by conversation.
            return HookSignal.make(client: "antigravity", phase: phase, session: conversationId)
        }
    }

    public static func parse(_ input: Data, client: String? = nil) -> Self? {
        decodeHook(input, client: client).signal
    }

    public static func decodeHook(_ input: Data, client: String?) -> (signal: Self?, response: String) {
        if client == "antigravity", let hook = try? JSONDecoder().decode(AntigravityHook.self, from: input) {
            return (hook.signal, hook.hookEventName == "Stop" ? #"{"decision":"stop"}"# : "{}")
        }
        return (parseEnvelope(input, client: client), "{}")
    }

    private static func parseEnvelope(_ input:Data, client explicitClient:String?) -> Self? {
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

        let resolvedClient = explicitClient ?? hook.client ?? "codex"
        return make(client:resolvedClient,phase:phase,session:rawSession,turn:hook.turn_id)
    }

    private static func token(_ value:String) -> String {
        SHA256.hash(data:Data(value.utf8)).prefix(16).map { String(format:"%02x",$0) }.joined()
    }

    public var valid:Bool {
        func matches(_ value:String) -> Bool {
            value.utf8.count == 32 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
        }
        guard Self.validClientID(client), matches(session) else { return false }
        if phase == .sessionEnd { return turn == nil }
        return turn.map(matches) ?? (client != "codex")
    }
}
