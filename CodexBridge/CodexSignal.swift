import Foundation
import CryptoKit

/// The only data crossing the process boundary. Never pass the original hook
/// input to the application, including prompts, paths, model output or commands.
public struct CodexSignal: Codable, Sendable, Equatable {
    public enum Phase:String, Codable, Sendable {
        case thinking, working, completed, failedAttempt, interrupted, sessionEnd
    }
    public let phase:Phase
    public let session:String
    public let turn:String?

    private struct Envelope: Decodable {
        let hook_event_name:String
        let session_id:String
        let turn_id:String?
        let agent_id:String?
        let status:String?
    }

    public static func parse(_ input:Data) -> Self? {
        guard let hook = try? JSONDecoder().decode(Envelope.self,from:input),
              hook.agent_id == nil, !hook.session_id.isEmpty, hook.session_id.utf8.count <= 512 else { return nil }
        let phase:Phase
        switch hook.hook_event_name {
        case "PreModelRequest": phase = .thinking
        case "PreToolUse": phase = .working
        case "Stop": phase = .completed
        case "Interrupt": phase = .interrupted
        case "SessionEnd": phase = .sessionEnd
        case "PostModelRequest":
            switch hook.status {
            case "failed": phase = .failedAttempt
            case "cancelled": phase = .interrupted
            default: return nil
            }
        default: return nil
        }
        let session = token(hook.session_id)
        if phase == .sessionEnd { return Self(phase:phase,session:session,turn:nil) }
        guard let turn = hook.turn_id, !turn.isEmpty, turn.utf8.count <= 512 else { return nil }
        return Self(phase:phase,session:session,turn:token(session+"|"+turn))
    }

    private static func token(_ value:String) -> String {
        SHA256.hash(data:Data(value.utf8)).prefix(16).map { String(format:"%02x",$0) }.joined()
    }

    public var valid:Bool {
        func matches(_ value:String) -> Bool {
            value.utf8.count == 32 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
        }
        return matches(session) && (phase == .sessionEnd ? turn == nil : turn.map(matches) == true)
    }
}
