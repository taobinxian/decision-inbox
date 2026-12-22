import Foundation

public struct AGYHookStatus: Codable, Equatable, Sendable {
    public var exists: Bool
    public var preToolUse: Bool
    public var preInvocation: Bool
    public var stop: Bool

    public init(
        exists: Bool = false,
        preToolUse: Bool = false,
        preInvocation: Bool = false,
        stop: Bool = false
    ) {
        self.exists = exists
        self.preToolUse = preToolUse
        self.preInvocation = preInvocation
        self.stop = stop
    }
}

public enum HookInspector {
    public static func checkAGYHookStatus(hooksPath: String = "~/.gemini/config/hooks.json") -> AGYHookStatus {
        let path = (hooksPath as NSString).expandingTildeInPath
        guard let data = FileManager.default.contents(atPath: path),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let config = json["decision-inbox"] as? [String: Any] else { return AGYHookStatus() }
        func configured(_ value: Any?) -> Bool {
            guard config["enabled"] as? Bool != false, let entries = value as? [[String: Any]] else { return false }
            return entries.contains {
                ($0["command"] as? String)?.isEmpty == false || configured($0["hooks"])
            }
        }
        return AGYHookStatus(exists: true, preToolUse: configured(config["PreToolUse"]),
                             preInvocation: configured(config["PreInvocation"]), stop: configured(config["Stop"]))
    }
}

public enum TerminalAppMapper {
    public static func bundleId(for termProgram: String?) -> String? {
        switch termProgram?.lowercased() {
        case "ghostty": return "com.mitchellh.ghostty"
        case "iterm.app": return "com.googlecode.iterm2"
        case "apple_terminal": return "com.apple.Terminal"
        case "warpterminal": return "dev.warp.Warp-Stable"
        case "vscode": return "com.microsoft.VSCode"
        case "orca": return "com.orca.app"
        default: return nil
        }
    }
}
