import AppKit
import Foundation

enum AppLauncher {
    private struct AppSpec {
        let id: String
        let name: String
        let bundleID: String
        let paths: [String]
        let supportsCommandExecution: Bool
    }

    private static let terminalSpecs: [AppSpec] = [
        AppSpec(
            id: "terminal",
            name: "终端 (Terminal)",
            bundleID: "com.apple.Terminal",
            paths: ["/System/Applications/Utilities/Terminal.app"],
            supportsCommandExecution: true
        ),
        AppSpec(
            id: "iterm2",
            name: "iTerm2",
            bundleID: "com.googlecode.iterm2",
            paths: ["/Applications/iTerm.app", "~/Applications/iTerm.app"],
            supportsCommandExecution: true
        ),
        AppSpec(
            id: "warp",
            name: "Warp",
            bundleID: "dev.warp.Warp-Stable",
            paths: ["/Applications/Warp.app", "~/Applications/Warp.app"],
            supportsCommandExecution: false
        ),
        AppSpec(
            id: "ghostty",
            name: "Ghostty",
            bundleID: "com.mitchellh.ghostty",
            paths: ["/Applications/Ghostty.app", "~/Applications/Ghostty.app"],
            supportsCommandExecution: false
        ),
        AppSpec(
            id: "kitty",
            name: "kitty",
            bundleID: "net.kovidgoyal.kitty",
            paths: ["/Applications/kitty.app", "~/Applications/kitty.app"],
            supportsCommandExecution: false
        ),
        AppSpec(
            id: "alacritty",
            name: "Alacritty",
            bundleID: "org.alacritty",
            paths: ["/Applications/Alacritty.app", "~/Applications/Alacritty.app"],
            supportsCommandExecution: false
        )
    ]

    private static let editorSpecs: [AppSpec] = [
        AppSpec(
            id: "vscode",
            name: "VS Code",
            bundleID: "com.microsoft.VSCode",
            paths: ["/Applications/Visual Studio Code.app", "~/Applications/Visual Studio Code.app"],
            supportsCommandExecution: false
        ),
        AppSpec(
            id: "cursor",
            name: "Cursor",
            bundleID: "com.todesktop.230313mzl4w4u92",
            paths: ["/Applications/Cursor.app", "~/Applications/Cursor.app"],
            supportsCommandExecution: false
        ),
        AppSpec(
            id: "zed",
            name: "Zed",
            bundleID: "dev.zed.Zed",
            paths: ["/Applications/Zed.app", "~/Applications/Zed.app"],
            supportsCommandExecution: false
        ),
        AppSpec(
            id: "windsurf",
            name: "Windsurf",
            bundleID: "com.exafunction.windsurf",
            paths: ["/Applications/Windsurf.app", "~/Applications/Windsurf.app"],
            supportsCommandExecution: false
        ),
        AppSpec(
            id: "vscodium",
            name: "VSCodium",
            bundleID: "com.vscodium",
            paths: ["/Applications/VSCodium.app", "~/Applications/VSCodium.app"],
            supportsCommandExecution: false
        ),
        AppSpec(
            id: "sublime",
            name: "Sublime Text",
            bundleID: "com.sublimetext.4",
            paths: ["/Applications/Sublime Text.app", "~/Applications/Sublime Text.app"],
            supportsCommandExecution: false
        ),
        AppSpec(
            id: "antigravity",
            name: "Antigravity",
            bundleID: "com.google.antigravity",
            paths: ["/Applications/Antigravity.app", "~/Applications/Antigravity.app"],
            supportsCommandExecution: false
        )
    ]

    static func detectTerminals() -> [ExternalAppOption] {
        detectApps(from: terminalSpecs)
    }

    static func detectEditors() -> [ExternalAppOption] {
        detectApps(from: editorSpecs)
    }

    private static func detectApps(from specs: [AppSpec]) -> [ExternalAppOption] {
        let fm = FileManager.default
        let ws = NSWorkspace.shared
        var found: [ExternalAppOption] = []

        for spec in specs {
            var resolvedURL: URL?
            for rawPath in spec.paths {
                let expanded = (rawPath as NSString).expandingTildeInPath
                if fm.fileExists(atPath: expanded) {
                    resolvedURL = URL(fileURLWithPath: expanded)
                    break
                }
            }
            if resolvedURL == nil {
                resolvedURL = ws.urlForApplication(withBundleIdentifier: spec.bundleID)
            }
            if let url = resolvedURL {
                found.append(ExternalAppOption(
                    id: spec.id,
                    name: spec.name,
                    bundleID: spec.bundleID,
                    url: url,
                    supportsCommandExecution: spec.supportsCommandExecution
                ))
            }
        }
        return found
    }

    static func resolveTerminal(preferredID: String, installed: [ExternalAppOption]) -> ExternalAppOption? {
        if let match = installed.first(where: { $0.id == preferredID }) {
            return match
        }
        return installed.first
    }

    static func resolveEditor(preferredID: String, installed: [ExternalAppOption]) -> ExternalAppOption? {
        if preferredID == "none" {
            return nil
        }
        if preferredID == "auto" {
            return installed.first
        }
        return installed.first(where: { $0.id == preferredID }) ?? installed.first
    }

    static func openDirectoryInTerminal(path: String, preferredID: String, installed: [ExternalAppOption]) {
        guard let app = resolveTerminal(preferredID: preferredID, installed: installed) else {
            runAppleScript("""
            tell application "Terminal"
                activate
                do script "cd \(escapeAppleScript(MountEngine.shellQuote(path)))"
            end tell
            """)
            return
        }

        let dirURL = URL(fileURLWithPath: path, isDirectory: true)
        switch app.id {
        case "terminal":
            runAppleScript("""
            tell application "Terminal"
                activate
                do script "cd \(escapeAppleScript(MountEngine.shellQuote(path)))"
            end tell
            """)
        case "iterm2":
            runAppleScript("""
            tell application "iTerm"
                activate
                if (count of windows) = 0 then
                    create window with default profile
                else
                    tell current window to create tab with default profile
                end if
                tell current session of current window
                    write text "cd \(escapeAppleScript(MountEngine.shellQuote(path)))"
                end tell
            end tell
            """)
        default:
            let cfg = NSWorkspace.OpenConfiguration()
            cfg.activates = true
            NSWorkspace.shared.open([dirURL], withApplicationAt: app.url, configuration: cfg, completionHandler: nil)
        }
    }

    static func runCommandInTerminal(command: String, preferredID: String, installed: [ExternalAppOption]) {
        let escapedCmd = escapeAppleScript(command)
        let targetApp = resolveTerminal(preferredID: preferredID, installed: installed)

        if targetApp?.id == "iterm2" {
            runAppleScript("""
            tell application "iTerm"
                activate
                if (count of windows) = 0 then
                    create window with default profile
                else
                    tell current window to create tab with default profile
                end if
                tell current session of current window
                    write text "\(escapedCmd)"
                end tell
            end tell
            """)
        } else {
            // Fall back to Apple Terminal for reliable interactive command execution (sshfs, ssh -v, brew install)
            runAppleScript("""
            tell application "Terminal"
                activate
                do script "\(escapedCmd)"
            end tell
            """)
        }
    }

    static func openDirectoryInEditor(path: String, editor: ExternalAppOption) {
        let dirURL = URL(fileURLWithPath: path, isDirectory: true)
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        NSWorkspace.shared.open([dirURL], withApplicationAt: editor.url, configuration: cfg, completionHandler: nil)
    }

    private static func escapeAppleScript(_ value: String) -> String {
        value.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    private static func runAppleScript(_ source: String) {
        var error: NSDictionary?
        if let script = NSAppleScript(source: source) {
            script.executeAndReturnError(&error)
        }
    }
}
