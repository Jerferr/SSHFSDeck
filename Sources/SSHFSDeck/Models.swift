import Foundation

enum MountStatus: Equatable {
    case unmounted
    case mounting
    case mounted(source: String?)
    case unmounting
    case error(message: String, detail: String?)

    var isMounted: Bool {
        if case .mounted = self { return true }
        return false
    }

    var isBusy: Bool {
        switch self {
        case .mounting, .unmounting: return true
        default: return false
        }
    }

    var statusLabel: String {
        switch self {
        case .unmounted: return "未挂载"
        case .mounting: return "正在挂载..."
        case .mounted: return "已挂载"
        case .unmounting: return "正在卸载..."
        case .error: return "连接异常"
        }
    }
}

struct SSHHostEntry: Identifiable, Hashable {
    var id: String { alias }
    let alias: String
    let otherAliases: [String]
    let hostName: String?
    let user: String?
    let port: Int?
    let identityFiles: [String]
    let proxyJump: String?
    let proxyCommand: String?
    let sourceFile: String
    let isManual: Bool

    var endpointDisplay: String {
        let host = hostName ?? alias
        let userPrefix = user.map { "\($0)@" } ?? ""
        if let port, port != 22 {
            return "\(userPrefix)\(host):\(port)"
        }
        return "\(userPrefix)\(host)"
    }
}

struct HostMountConfig: Codable, Equatable {
    var alias: String
    var displayName: String?
    var localMountPath: String
    var remotePath: String
    var volumeName: String
    var autoReconnect: Bool
    var deferPermissions: Bool
    var autoCache: Bool
    var followSymlinks: Bool
    var compression: Bool
    var extraOptions: String
    var isPinned: Bool
    var autoMountOnLaunch: Bool
    var isManual: Bool
    var manualHostName: String?
    var manualUser: String?
    var manualPort: Int?
    var manualIdentityFile: String?
    var lastMountedAt: Date?

    static func makeDefault(for alias: String, mountRoot: String) -> HostMountConfig {
        let safeName = alias.replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let rootExpanded = (mountRoot as NSString).expandingTildeInPath
        let fullMountPath = (rootExpanded as NSString).appendingPathComponent(safeName)
        return HostMountConfig(
            alias: alias,
            displayName: nil,
            localMountPath: fullMountPath,
            remotePath: "",
            volumeName: safeName,
            autoReconnect: true,
            deferPermissions: true,
            autoCache: true,
            followSymlinks: false,
            compression: false,
            extraOptions: "",
            isPinned: false,
            autoMountOnLaunch: false,
            isManual: false,
            manualHostName: nil,
            manualUser: nil,
            manualPort: nil,
            manualIdentityFile: nil,
            lastMountedAt: nil
        )
    }

    var expandedLocalMountPath: String {
        let expanded = (localMountPath as NSString).expandingTildeInPath
        return URL(fileURLWithPath: expanded).standardizedFileURL.path
    }

    var compactLocalMountPath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let path = expandedLocalMountPath
        if path.hasPrefix(home) {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }

    var normalizedRemotePath: String {
        let trimmed = remotePath.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "~" || trimmed == "~/" {
            return ""
        }
        if trimmed.hasPrefix("~/") {
            return String(trimmed.dropFirst(2))
        }
        return trimmed
    }

    var remoteDisplay: String {
        let normalized = normalizedRemotePath
        return normalized.isEmpty ? "~" : normalized
    }
}

struct AppPreferences: Codable, Equatable {
    var defaultMountRoot: String
    var sshConfigPath: String
    var customSSHFSPath: String
    var showMenuBarExtra: Bool
    var checkIntervalSeconds: Double

    static let `default` = AppPreferences(
        defaultMountRoot: "~/Mounts",
        sshConfigPath: "~/.ssh/config",
        customSSHFSPath: "",
        showMenuBarExtra: true,
        checkIntervalSeconds: 4.0
    )

    var expandedMountRoot: String {
        (defaultMountRoot as NSString).expandingTildeInPath
    }

    var expandedSSHConfigPath: String {
        (sshConfigPath as NSString).expandingTildeInPath
    }
}

struct PersistedState: Codable {
    var version: Int = 1
    var preferences: AppPreferences = .default
    var hostConfigs: [String: HostMountConfig] = [:]
}

struct BackendInfo: Equatable {
    let sshfsPath: String?
    let sshfsVersion: String?
    let backendName: String
    let isReady: Bool
    let hasFuseLayer: Bool
    let hasHomebrew: Bool
    let detailMessage: String
}

struct DiagnosticStep: Identifiable, Equatable {
    enum State: Equatable {
        case pending
        case running
        case passed
        case warning
        case failed
    }

    let id: String
    let title: String
    var state: State
    var summary: String
    var detail: String?
    var hint: String?
    var actionTitle: String?
    var actionCommand: String?
}

struct LogEntry: Identifiable, Equatable {
    let id = UUID()
    let timestamp: Date
    let hostAlias: String?
    let level: Level
    let message: String

    enum Level {
        case info
        case success
        case warning
        case error
    }
}

enum HostFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case mounted = "已挂载"
    case pinned = "常用"

    var id: String { rawValue }
}

struct CommandResult {
    let exitCode: Int32
    let stdout: String
    let stderr: String
}
