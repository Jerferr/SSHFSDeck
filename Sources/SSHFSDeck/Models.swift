import Foundation

enum MountStatus: Equatable {
    case unmounted
    case mounting
    case mounted(source: String?)
    case degraded(source: String?, reason: String)
    case unmounting
    case error(message: String, detail: String?)

    var isMounted: Bool {
        if case .mounted = self { return true }
        return false
    }

    var isMountedInKernel: Bool {
        switch self {
        case .mounted, .degraded: return true
        default: return false
        }
    }

    var isDegraded: Bool {
        if case .degraded = self { return true }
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
        case .degraded: return "已掉线"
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
    var isHidden: Bool
    var groupName: String?
    var autoMountOnLaunch: Bool
    var isManual: Bool
    var manualHostName: String?
    var manualUser: String?
    var manualPort: Int?
    var manualIdentityFile: String?
    var lastMountedAt: Date?

    init(
        alias: String,
        displayName: String? = nil,
        localMountPath: String,
        remotePath: String = "",
        volumeName: String,
        autoReconnect: Bool = true,
        deferPermissions: Bool = true,
        autoCache: Bool = true,
        followSymlinks: Bool = false,
        compression: Bool = false,
        extraOptions: String = "",
        isPinned: Bool = false,
        isHidden: Bool = false,
        groupName: String? = nil,
        autoMountOnLaunch: Bool = false,
        isManual: Bool = false,
        manualHostName: String? = nil,
        manualUser: String? = nil,
        manualPort: Int? = nil,
        manualIdentityFile: String? = nil,
        lastMountedAt: Date? = nil
    ) {
        self.alias = alias
        self.displayName = displayName
        self.localMountPath = localMountPath
        self.remotePath = remotePath
        self.volumeName = volumeName
        self.autoReconnect = autoReconnect
        self.deferPermissions = deferPermissions
        self.autoCache = autoCache
        self.followSymlinks = followSymlinks
        self.compression = compression
        self.extraOptions = extraOptions
        self.isPinned = isPinned
        self.isHidden = isHidden
        self.groupName = groupName
        self.autoMountOnLaunch = autoMountOnLaunch
        self.isManual = isManual
        self.manualHostName = manualHostName
        self.manualUser = manualUser
        self.manualPort = manualPort
        self.manualIdentityFile = manualIdentityFile
        self.lastMountedAt = lastMountedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        alias = try c.decode(String.self, forKey: .alias)
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName)
        localMountPath = try c.decode(String.self, forKey: .localMountPath)
        remotePath = try c.decodeIfPresent(String.self, forKey: .remotePath) ?? ""
        volumeName = try c.decodeIfPresent(String.self, forKey: .volumeName) ?? alias
        autoReconnect = try c.decodeIfPresent(Bool.self, forKey: .autoReconnect) ?? true
        deferPermissions = try c.decodeIfPresent(Bool.self, forKey: .deferPermissions) ?? true
        autoCache = try c.decodeIfPresent(Bool.self, forKey: .autoCache) ?? true
        followSymlinks = try c.decodeIfPresent(Bool.self, forKey: .followSymlinks) ?? false
        compression = try c.decodeIfPresent(Bool.self, forKey: .compression) ?? false
        extraOptions = try c.decodeIfPresent(String.self, forKey: .extraOptions) ?? ""
        isPinned = try c.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        isHidden = try c.decodeIfPresent(Bool.self, forKey: .isHidden) ?? false
        groupName = try c.decodeIfPresent(String.self, forKey: .groupName)
        autoMountOnLaunch = try c.decodeIfPresent(Bool.self, forKey: .autoMountOnLaunch) ?? false
        isManual = try c.decodeIfPresent(Bool.self, forKey: .isManual) ?? false
        manualHostName = try c.decodeIfPresent(String.self, forKey: .manualHostName)
        manualUser = try c.decodeIfPresent(String.self, forKey: .manualUser)
        manualPort = try c.decodeIfPresent(Int.self, forKey: .manualPort)
        manualIdentityFile = try c.decodeIfPresent(String.self, forKey: .manualIdentityFile)
        lastMountedAt = try c.decodeIfPresent(Date.self, forKey: .lastMountedAt)
    }

    static func makeDefault(for alias: String, mountRoot: String) -> HostMountConfig {
        let safeName = alias.replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let rootExpanded = (mountRoot as NSString).expandingTildeInPath
        let fullMountPath = (rootExpanded as NSString).appendingPathComponent(safeName)
        return HostMountConfig(
            alias: alias,
            localMountPath: fullMountPath,
            volumeName: safeName
        )
    }

    var trimmedGroupName: String? {
        guard let g = groupName?.trimmingCharacters(in: .whitespacesAndNewlines), !g.isEmpty else {
            return nil
        }
        return g
    }

    var expandedLocalMountPath: String {
        MountPath.normalize(localMountPath)
    }

    var compactLocalMountPath: String {
        MountPath.compact(localMountPath)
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
    var defaultTerminalID: String
    var defaultEditorID: String
    var enableNotifications: Bool
    var notifyOnMountSuccess: Bool

    static let `default` = AppPreferences(
        defaultMountRoot: "~/Mounts",
        sshConfigPath: "~/.ssh/config",
        customSSHFSPath: "",
        showMenuBarExtra: true,
        checkIntervalSeconds: 4.0,
        defaultTerminalID: "terminal",
        defaultEditorID: "auto",
        enableNotifications: true,
        notifyOnMountSuccess: false
    )

    init(
        defaultMountRoot: String,
        sshConfigPath: String,
        customSSHFSPath: String,
        showMenuBarExtra: Bool,
        checkIntervalSeconds: Double,
        defaultTerminalID: String = "terminal",
        defaultEditorID: String = "auto",
        enableNotifications: Bool = true,
        notifyOnMountSuccess: Bool = false
    ) {
        self.defaultMountRoot = defaultMountRoot
        self.sshConfigPath = sshConfigPath
        self.customSSHFSPath = customSSHFSPath
        self.showMenuBarExtra = showMenuBarExtra
        self.checkIntervalSeconds = checkIntervalSeconds
        self.defaultTerminalID = defaultTerminalID
        self.defaultEditorID = defaultEditorID
        self.enableNotifications = enableNotifications
        self.notifyOnMountSuccess = notifyOnMountSuccess
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        defaultMountRoot = try c.decodeIfPresent(String.self, forKey: .defaultMountRoot) ?? "~/Mounts"
        sshConfigPath = try c.decodeIfPresent(String.self, forKey: .sshConfigPath) ?? "~/.ssh/config"
        customSSHFSPath = try c.decodeIfPresent(String.self, forKey: .customSSHFSPath) ?? ""
        showMenuBarExtra = try c.decodeIfPresent(Bool.self, forKey: .showMenuBarExtra) ?? true
        checkIntervalSeconds = try c.decodeIfPresent(Double.self, forKey: .checkIntervalSeconds) ?? 4.0
        defaultTerminalID = try c.decodeIfPresent(String.self, forKey: .defaultTerminalID) ?? "terminal"
        defaultEditorID = try c.decodeIfPresent(String.self, forKey: .defaultEditorID) ?? "auto"
        enableNotifications = try c.decodeIfPresent(Bool.self, forKey: .enableNotifications) ?? true
        notifyOnMountSuccess = try c.decodeIfPresent(Bool.self, forKey: .notifyOnMountSuccess) ?? false
    }

    var expandedMountRoot: String {
        (defaultMountRoot as NSString).expandingTildeInPath
    }

    var expandedSSHConfigPath: String {
        (sshConfigPath as NSString).expandingTildeInPath
    }
}

struct PersistedState: Codable {
    var version: Int = 2
    var preferences: AppPreferences = .default
    var hostConfigs: [String: HostMountConfig] = [:]
}

struct ExportedConfig: Codable {
    var version: Int = 2
    var exportedAt: Date = Date()
    var preferences: AppPreferences
    var hostConfigs: [String: HostMountConfig]
}

struct ExternalAppOption: Identifiable, Hashable {
    let id: String
    let name: String
    let bundleID: String
    let url: URL
    let supportsCommandExecution: Bool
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
