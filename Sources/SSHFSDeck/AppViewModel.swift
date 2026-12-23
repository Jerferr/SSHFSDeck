import AppKit
import Combine
import Foundation
import Network
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class AppViewModel: ObservableObject {
    @Published var hosts: [SSHHostEntry] = []
    @Published var hostConfigs: [String: HostMountConfig] = [:]
    @Published var mountStatuses: [String: MountStatus] = [:]
    @Published var preferences: AppPreferences = .default
    @Published var backendInfo: BackendInfo = BackendInfo(
        sshfsPath: nil,
        sshfsVersion: nil,
        backendName: "检测中...",
        isReady: false,
        hasFuseLayer: false,
        hasHomebrew: false,
        detailMessage: ""
    )

    @Published var installedTerminals: [ExternalAppOption] = []
    @Published var installedEditors: [ExternalAppOption] = []

    @Published var searchText: String = ""
    @Published var selectedFilter: HostFilter = .all
    @Published var sshConfigExists: Bool = true
    @Published var sshConfigMessage: String?
    @Published var scannedConfigFiles: [String] = []
    @Published var logs: [LogEntry] = []

    @Published var editingHost: SSHHostEntry?
    @Published var diagnosingHost: SSHHostEntry?
    @Published var staleAliases: Set<String> = []
    @Published var showSettings: Bool = false
    @Published var showAddManualHost: Bool = false
    @Published var showLogs: Bool = false
    @Published var toastMessage: String?

    private let store = ConfigStore()
    private let monitorQueue = DispatchQueue(label: "local.sshfsdeck.monitor", qos: .utility)
    private let healthQueue = DispatchQueue(label: "local.sshfsdeck.health", qos: .utility)
    private var isRefreshingStatuses = false
    private var isCheckingHealth = false
    private var lastHealthCheckAt: Date = .distantPast
    private var isNetworkSatisfied = true
    private var networkMonitor: NWPathMonitor?
    private var lastNetworkSignature: String?
    private var pollTimer: Timer?
    private var wakeObserver: NSObjectProtocol?
    private var toastClearTask: Task<Void, Never>?
    private var configWatchSource: DispatchSourceFileSystemObject?
    private var didAutoMount = false
    private var userInitiatedUnmounts = Set<String>()

    init() {
        let saved = store.load()
        self.preferences = saved.preferences
        self.hostConfigs = saved.hostConfigs
        self.installedTerminals = AppLauncher.detectTerminals()
        self.installedEditors = AppLauncher.detectEditors()

        NotificationManager.shared.configure()
        NotificationManager.shared.onRemountRequested = { [weak self] alias in
            Task { @MainActor [weak self] in
                guard let self, let host = self.hosts.first(where: { $0.alias == alias }) else { return }
                self.mount(host: host)
            }
        }
        if self.preferences.enableNotifications {
            NotificationManager.shared.requestAuthorizationIfNeeded()
        }

        refreshAll(initialLaunch: true)
        setupPolling()
        setupWakeObserver()
        setupNetworkMonitor()
        setupConfigFileWatcher()
    }

    deinit {
        pollTimer?.invalidate()
        networkMonitor?.cancel()
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
        configWatchSource?.cancel()
    }

    var configFilePath: String {
        store.configFileURL.path
    }

    var visibleHosts: [SSHHostEntry] {
        hosts.filter { host in
            if mountStatuses[host.alias]?.isMountedInKernel == true { return true }
            return hostConfigs[host.alias]?.isHidden != true
        }
    }

    var hiddenHosts: [SSHHostEntry] {
        hosts.filter { hostConfigs[$0.alias]?.isHidden == true }
    }

    var mountedCount: Int {
        hosts.filter { mountStatuses[$0.alias]?.isMounted == true }.count
    }

    var degradedCount: Int {
        hosts.filter { mountStatuses[$0.alias]?.isDegraded == true }.count
    }

    var activeMountCount: Int {
        hosts.filter { mountStatuses[$0.alias]?.isMountedInKernel == true }.count
    }

    var pinnedHosts: [SSHHostEntry] {
        visibleHosts.filter { hostConfigs[$0.alias]?.isPinned == true }
    }

    var sceneGroups: [(name: String, hosts: [SSHHostEntry], mountedCount: Int)] {
        var map: [String: [SSHHostEntry]] = [:]
        for host in visibleHosts {
            guard let group = hostConfigs[host.alias]?.trimmedGroupName else { continue }
            map[group, default: []].append(host)
        }
        return map.keys.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }.map { key in
            let list = map[key] ?? []
            let active = list.filter { mountStatuses[$0.alias]?.isMounted == true }.count
            return (name: key, hosts: list, mountedCount: active)
        }
    }

    var existingGroupNames: [String] {
        let names = Set(hostConfigs.values.compactMap(\.trimmedGroupName))
        return names.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    var preferredEditor: ExternalAppOption? {
        AppLauncher.resolveEditor(preferredID: preferences.defaultEditorID, installed: installedEditors)
    }

    var preferredTerminal: ExternalAppOption? {
        AppLauncher.resolveTerminal(preferredID: preferences.defaultTerminalID, installed: installedTerminals)
    }

    var filteredHosts: [SSHHostEntry] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = visibleHosts.filter { host in
            let status = mountStatuses[host.alias] ?? .unmounted
            let cfg = hostConfigs[host.alias]

            switch selectedFilter {
            case .all:
                break
            case .mounted:
                if !status.isMountedInKernel { return false }
            case .pinned:
                if cfg?.isPinned != true { return false }
            }

            if q.isEmpty { return true }
            let haystacks: [String] = [
                host.alias,
                host.hostName ?? "",
                host.user ?? "",
                cfg?.displayName ?? "",
                cfg?.trimmedGroupName ?? "",
                cfg?.compactLocalMountPath ?? "",
                host.otherAliases.joined(separator: " ")
            ]
            return haystacks.contains { $0.lowercased().contains(q) }
        }

        return filtered.sorted { a, b in
            let aRank = sortRank(for: mountStatuses[a.alias] ?? .unmounted)
            let bRank = sortRank(for: mountStatuses[b.alias] ?? .unmounted)
            if aRank != bRank { return aRank < bRank }

            let aPinned = hostConfigs[a.alias]?.isPinned == true
            let bPinned = hostConfigs[b.alias]?.isPinned == true
            if aPinned != bPinned { return aPinned }

            return a.alias.localizedCaseInsensitiveCompare(b.alias) == .orderedAscending
        }
    }

    var menuBarHosts: [SSHHostEntry] {
        let sorted = visibleHosts.sorted { a, b in
            let aRank = sortRank(for: mountStatuses[a.alias] ?? .unmounted)
            let bRank = sortRank(for: mountStatuses[b.alias] ?? .unmounted)
            if aRank != bRank { return aRank < bRank }
            let aPinned = hostConfigs[a.alias]?.isPinned == true
            let bPinned = hostConfigs[b.alias]?.isPinned == true
            if aPinned != bPinned { return aPinned }
            return a.alias.localizedCaseInsensitiveCompare(b.alias) == .orderedAscending
        }
        return sorted
    }

    private func sortRank(for status: MountStatus) -> Int {
        switch status {
        case .degraded: return 0
        case .mounted: return 1
        case .mounting, .unmounting: return 2
        case .error: return 3
        case .unmounted: return 4
        }
    }

    func isConfigured(_ alias: String) -> Bool {
        hostConfigs[alias] != nil
    }

    func effectiveConfig(for alias: String) -> HostMountConfig {
        hostConfigs[alias] ?? HostMountConfig.makeDefault(for: alias, mountRoot: preferences.defaultMountRoot)
    }

    func displayTitle(for host: SSHHostEntry) -> String {
        if let custom = hostConfigs[host.alias]?.displayName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !custom.isEmpty {
            return custom
        }
        return host.alias
    }

    func refreshAll(initialLaunch: Bool = false) {
        let currentPrefs = preferences
        monitorQueue.async { [weak self] in
            let backend = MountEngine.detectBackend(customSSHFSPath: currentPrefs.customSSHFSPath)
            let parsed = SSHConfigParser.parse(configPath: currentPrefs.sshConfigPath)
            let activeMounts = MountEngine.listActiveMounts()
            let stalePaths = MountEngine.staleMountPaths(activeMounts: activeMounts)

            DispatchQueue.main.async {
                guard let self else { return }
                self.backendInfo = backend
                self.sshConfigExists = parsed.fileExists
                self.sshConfigMessage = parsed.errorMessage
                self.scannedConfigFiles = parsed.scannedFiles

                var combined = parsed.hosts
                let parsedAliases = Set(parsed.hosts.map(\.alias))

                // Append manual hosts stored in config.json
                let manualConfigs = self.hostConfigs.values
                    .filter { $0.isManual && !parsedAliases.contains($0.alias) }
                    .sorted { $0.alias.localizedCaseInsensitiveCompare($1.alias) == .orderedAscending }

                for cfg in manualConfigs {
                    combined.append(
                        SSHHostEntry(
                            alias: cfg.alias,
                            otherAliases: [],
                            hostName: cfg.manualHostName,
                            user: cfg.manualUser,
                            port: cfg.manualPort,
                            identityFiles: cfg.manualIdentityFile.map { [$0] } ?? [],
                            proxyJump: nil,
                            proxyCommand: nil,
                            sourceFile: "手动添加",
                            isManual: true
                        )
                    )
                }

                self.hosts = combined
                self.applyActiveMounts(activeMounts, stalePaths: stalePaths)
                self.runHealthChecks(force: true)

                if initialLaunch && !self.didAutoMount {
                    self.didAutoMount = true
                    self.triggerAutoMountsIfNeeded()
                }
            }
        }
    }

    func refreshMountStatuses() {
        // Prevent overlapping polls on a dedicated serial queue (never starves Swift cooperative pool).
        guard !isRefreshingStatuses else { return }
        isRefreshingStatuses = true

        monitorQueue.async { [weak self] in
            let activeMounts = MountEngine.listActiveMounts()
            let stalePaths = MountEngine.staleMountPaths(activeMounts: activeMounts)
            DispatchQueue.main.async {
                guard let self else { return }
                self.isRefreshingStatuses = false
                self.applyActiveMounts(activeMounts, stalePaths: stalePaths)
                // Periodically probe real remote TCP reachability (every 12s) without touching NFS VFS
                if Date().timeIntervalSince(self.lastHealthCheckAt) >= 12.0 {
                    self.runHealthChecks(force: false)
                }
            }
        }
    }

    func runHealthChecks(force: Bool) {
        let targets = hosts.filter { mountStatuses[$0.alias]?.isMountedInKernel == true }
        guard !targets.isEmpty else { return }
        if isCheckingHealth && !force { return }
        guard !isCheckingHealth else { return }

        isCheckingHealth = true
        lastHealthCheckAt = Date()
        let allHostsSnapshot = hosts
        let prefsSnapshot = preferences
        let netOK = isNetworkSatisfied

        healthQueue.async { [weak self] in
            let group = DispatchGroup()
            let lock = NSLock()
            var results: [String: String?] = [:]

            for host in targets {
                group.enter()
                DispatchQueue.global(qos: .utility).async {
                    let reason = MountEngine.checkMountConnectivity(
                        host: host,
                        allHosts: allHostsSnapshot,
                        preferences: prefsSnapshot,
                        isNetworkSatisfied: netOK
                    )
                    lock.lock()
                    results[host.alias] = reason
                    lock.unlock()
                    group.leave()
                }
            }

            _ = group.wait(timeout: .now() + 9.0)

            DispatchQueue.main.async {
                guard let self else { return }
                self.isCheckingHealth = false
                for (alias, reason) in results {
                    guard let current = self.mountStatuses[alias], !current.isBusy else { continue }
                    let source: String?
                    switch current {
                    case .mounted(let s): source = s
                    case .degraded(let s, _): source = s
                    default: continue
                    }

                    if let reason {
                        let wasHealthy = current.isMounted
                        self.mountStatuses[alias] = .degraded(source: source, reason: reason)
                        if wasHealthy, let host = self.hosts.first(where: { $0.alias == alias }) {
                            let name = self.displayTitle(for: host)
                            let cfg = self.effectiveConfig(for: alias)
                            self.appendLog(host: alias, level: .warning, message: "连接已掉线：\(reason)")
                            self.showToast("\(name) 已掉线")
                            if self.preferences.enableNotifications {
                                NotificationManager.shared.sendDisconnected(
                                    alias: alias,
                                    displayName: name,
                                    mountPath: cfg.compactLocalMountPath
                                )
                            }
                        }
                    } else if current.isDegraded {
                        self.mountStatuses[alias] = .mounted(source: source)
                        self.appendLog(host: alias, level: .success, message: "远端连接已恢复可达")
                    }
                }
            }
        }
    }

    private func applyActiveMounts(_ activeMounts: [String: String], stalePaths: Set<String> = []) {
        var newStaleAliases = Set<String>()

        for host in hosts {
            let alias = host.alias
            let existing = mountStatuses[alias] ?? .unmounted
            if existing.isBusy { continue }

            let cfg = effectiveConfig(for: alias)
            let stdPath = cfg.expandedLocalMountPath
            if let source = activeMounts[stdPath] {
                if stalePaths.contains(stdPath) {
                    newStaleAliases.insert(alias)
                    mountStatuses[alias] = .error(
                        message: "挂载已失效（后台进程已退出），请点击「强制卸载」清理",
                        detail: "挂载点 \(cfg.compactLocalMountPath) 仍残留在系统挂载表中（\(source)），但对应的 sshfs/go-nfsv4 进程已退出。"
                    )
                    if case .mounted = existing {
                        appendLog(host: alias, level: .warning, message: "检测到失效挂载：\(cfg.compactLocalMountPath)")
                    }
                } else if !isNetworkSatisfied {
                    // Instant honest offline status when macOS reports no network
                    let wasHealthy = existing.isMounted
                    mountStatuses[alias] = .degraded(source: source, reason: "本机网络已断开，挂载连接已失效")
                    userInitiatedUnmounts.remove(alias)
                    if wasHealthy {
                        let name = displayTitle(for: host)
                        appendLog(host: alias, level: .warning, message: "本机网络断开，挂载已标记为掉线")
                        if preferences.enableNotifications {
                            NotificationManager.shared.sendDisconnected(
                                alias: alias,
                                displayName: name,
                                mountPath: cfg.compactLocalMountPath
                            )
                        }
                    }
                } else {
                    // Preserve existing `.degraded` status until health probe confirms recovery!
                    if case .degraded(_, let reason) = existing {
                        mountStatuses[alias] = .degraded(source: source, reason: reason)
                    } else {
                        mountStatuses[alias] = .mounted(source: source)
                    }
                    userInitiatedUnmounts.remove(alias)
                }
            } else if existing.isMountedInKernel {
                let wasHealthy = existing.isMounted
                mountStatuses[alias] = .unmounted
                if userInitiatedUnmounts.contains(alias) {
                    userInitiatedUnmounts.remove(alias)
                } else if wasHealthy {
                    let name = displayTitle(for: host)
                    appendLog(host: alias, level: .warning, message: "检测到连接意外断开：\(cfg.compactLocalMountPath)")
                    showToast("\(name) 已断开连接")
                    if preferences.enableNotifications {
                        NotificationManager.shared.sendDisconnected(
                            alias: alias,
                            displayName: name,
                            mountPath: cfg.compactLocalMountPath
                        )
                    }
                }
            }
        }

        staleAliases = newStaleAliases
    }

    private func triggerAutoMountsIfNeeded() {
        guard backendInfo.isReady else { return }
        for host in hosts {
            guard let cfg = hostConfigs[host.alias], cfg.autoMountOnLaunch else { continue }
            if mountStatuses[host.alias]?.isMounted == true { continue }
            mount(host: host)
        }
    }

    func toggleMount(host: SSHHostEntry) {
        let status = mountStatuses[host.alias] ?? .unmounted
        if status.isBusy { return }
        if status.isDegraded {
            unmount(host: host, force: true)
        } else if status.isMounted {
            unmount(host: host, force: false)
        } else {
            mount(host: host)
        }
    }

    func reconnect(host: SSHHostEntry) {
        let alias = host.alias
        guard backendInfo.isReady, let sshfsPath = backendInfo.sshfsPath else {
            showToast("未检测到 sshfs，请在设置中检查环境")
            return
        }
        var cfg = effectiveConfig(for: alias)
        let prefs = preferences
        userInitiatedUnmounts.insert(alias)
        mountStatuses[alias] = .mounting
        appendLog(host: alias, level: .info, message: "正在强制清理旧挂载并重新连接…")

        monitorQueue.async { [weak self] in
            // 1. Force unmount stale mount and kill orphaned go-nfsv4/sshfs daemons
            _ = MountEngine.unmount(mountPath: cfg.expandedLocalMountPath, force: true)
            // 2. Fresh mount attempt
            let result = MountEngine.mount(
                sshfsPath: sshfsPath,
                host: host,
                config: cfg,
                preferences: prefs
            )
            let refreshed = MountEngine.listActiveMounts()
            DispatchQueue.main.async {
                guard let self else { return }
                self.userInitiatedUnmounts.remove(alias)
                switch result {
                case .success:
                    self.mountStatuses[alias] = .mounted(source: refreshed[cfg.expandedLocalMountPath])
                    cfg.lastMountedAt = Date()
                    self.hostConfigs[alias] = cfg
                    self.persist()
                    self.appendLog(host: alias, level: .success, message: "已重新挂载到 \(cfg.compactLocalMountPath)")
                    self.showToast("已重新挂载 \(self.displayTitle(for: host))")
                case .failure(let err):
                    self.mountStatuses[alias] = .error(message: err.summary, detail: err.detail)
                    self.appendLog(host: alias, level: .error, message: "重连失败：\(err.summary)")
                }
            }
        }
    }

    func mount(host: SSHHostEntry) {
        let alias = host.alias
        guard backendInfo.isReady, let sshfsPath = backendInfo.sshfsPath else {
            let msg = "未检测到 sshfs，请在设置中检查环境"
            mountStatuses[alias] = .error(message: msg, detail: backendInfo.detailMessage)
            appendLog(host: alias, level: .error, message: msg)
            showToast(msg)
            return
        }

        // First-time one-click auto configuration
        let wasFirstTime = (hostConfigs[alias] == nil)
        var cfg = effectiveConfig(for: alias)
        if wasFirstTime {
            hostConfigs[alias] = cfg
            persist()
            appendLog(host: alias, level: .info, message: "首次挂载，已自动创建默认配置：\(cfg.compactLocalMountPath)")
        }

        mountStatuses[alias] = .mounting
        let prefs = preferences

        Task.detached(priority: .userInitiated) {
            let result = MountEngine.mount(
                sshfsPath: sshfsPath,
                host: host,
                config: cfg,
                preferences: prefs
            )
            let refreshedMounts = MountEngine.listActiveMounts()

            await MainActor.run {
                switch result {
                case .success:
                    let src = refreshedMounts[cfg.expandedLocalMountPath]
                    self.mountStatuses[alias] = .mounted(source: src)
                    cfg.lastMountedAt = Date()
                    self.hostConfigs[alias] = cfg
                    self.persist()
                    self.appendLog(host: alias, level: .success, message: "已挂载到 \(cfg.compactLocalMountPath)")
                    let title = self.displayTitle(for: host)
                    self.showToast(wasFirstTime ? "已自动配置并挂载 \(title)" : "已挂载 \(title)")
                    if self.preferences.enableNotifications && self.preferences.notifyOnMountSuccess {
                        NotificationManager.shared.sendMounted(
                            displayName: title,
                            mountPath: cfg.compactLocalMountPath
                        )
                    }
                case .failure(let err):
                    self.mountStatuses[alias] = .error(message: err.summary, detail: err.detail)
                    self.appendLog(host: alias, level: .error, message: "\(err.summary)\(err.detail.map { " — \($0)" } ?? "")")
                }
            }
        }
    }

    func unmount(host: SSHHostEntry, force: Bool = false) {
        let alias = host.alias
        let cfg = effectiveConfig(for: alias)
        userInitiatedUnmounts.insert(alias)
        mountStatuses[alias] = .unmounting

        Task.detached(priority: .userInitiated) {
            let result = MountEngine.unmount(mountPath: cfg.expandedLocalMountPath, force: force)
            await MainActor.run {
                switch result {
                case .success:
                    self.mountStatuses[alias] = .unmounted
                    self.userInitiatedUnmounts.remove(alias)
                    self.appendLog(host: alias, level: .info, message: force ? "已强制卸载 \(cfg.compactLocalMountPath)" : "已卸载 \(cfg.compactLocalMountPath)")
                    self.showToast("已卸载 \(self.displayTitle(for: host))")
                case .failure(let err):
                    self.userInitiatedUnmounts.remove(alias)
                    self.mountStatuses[alias] = .error(message: err.summary, detail: err.detail)
                    self.appendLog(host: alias, level: .error, message: "\(err.summary)\(err.detail.map { " — \($0)" } ?? "")")
                }
            }
        }
    }

    func unmountAll(force: Bool = false) {
        let mountedHosts = hosts.filter { mountStatuses[$0.alias]?.isMountedInKernel == true }
        for host in mountedHosts {
            let isStaleOrDegraded = mountStatuses[host.alias]?.isDegraded == true
            unmount(host: host, force: force || isStaleOrDegraded)
        }
    }

    func mountPinnedHosts() {
        let targets = pinnedHosts.filter { !(mountStatuses[$0.alias]?.isMounted == true) && !(mountStatuses[$0.alias]?.isBusy == true) }
        guard !targets.isEmpty else {
            showToast("常用主机均已挂载")
            return
        }
        for host in targets {
            mount(host: host)
        }
    }

    func toggleSceneGroup(_ groupName: String) {
        guard let group = sceneGroups.first(where: { $0.name == groupName }) else { return }
        if group.mountedCount == group.hosts.count && !group.hosts.isEmpty {
            for host in group.hosts where mountStatuses[host.alias]?.isMounted == true {
                unmount(host: host, force: false)
            }
            showToast("正在卸载场景组「\(groupName)」")
        } else {
            let toMount = group.hosts.filter { !(mountStatuses[$0.alias]?.isMounted == true) && !(mountStatuses[$0.alias]?.isBusy == true) }
            for host in toMount {
                mount(host: host)
            }
            showToast("正在挂载场景组「\(groupName)」")
        }
    }

    func setGroup(for host: SSHHostEntry, groupName: String?) {
        var cfg = effectiveConfig(for: host.alias)
        let clean = groupName?.trimmingCharacters(in: .whitespacesAndNewlines)
        cfg.groupName = (clean?.isEmpty == true) ? nil : clean
        hostConfigs[host.alias] = cfg
        persist()
        if let clean, !clean.isEmpty {
            showToast("已将 \(displayTitle(for: host)) 加入「\(clean)」")
        } else {
            showToast("已将 \(displayTitle(for: host)) 移出场景组")
        }
    }

    func hideHost(_ host: SSHHostEntry) {
        guard mountStatuses[host.alias]?.isMounted != true else {
            showToast("请先卸载该主机再隐藏")
            return
        }
        var cfg = effectiveConfig(for: host.alias)
        cfg.isHidden = true
        hostConfigs[host.alias] = cfg
        persist()
        showToast("已隐藏 \(displayTitle(for: host))，可在「偏好设置」中恢复")
    }

    func unhideHost(alias: String) {
        guard var cfg = hostConfigs[alias] else { return }
        cfg.isHidden = false
        hostConfigs[alias] = cfg
        persist()
        showToast("已恢复显示 \(alias)")
    }

    func unhideAllHosts() {
        var changed = false
        for (alias, var cfg) in hostConfigs where cfg.isHidden {
            cfg.isHidden = false
            hostConfigs[alias] = cfg
            changed = true
        }
        if changed {
            persist()
            showToast("已恢复全部隐藏主机")
        }
    }

    func togglePin(host: SSHHostEntry) {
        var cfg = effectiveConfig(for: host.alias)
        cfg.isPinned.toggle()
        hostConfigs[host.alias] = cfg
        persist()
    }

    func saveHostConfig(_ config: HostMountConfig) {
        hostConfigs[config.alias] = config
        persist()
        showToast("已保存 \(config.alias) 的挂载配置")
        refreshMountStatuses()
        // If manual host, ensure it's in list
        if config.isManual {
            refreshAll()
        }
    }

    func resetHostConfig(for alias: String) {
        hostConfigs.removeValue(forKey: alias)
        persist()
        showToast("已恢复 \(alias) 默认配置")
        refreshMountStatuses()
    }

    func deleteManualHost(alias: String) {
        if mountStatuses[alias]?.isMounted == true, let host = hosts.first(where: { $0.alias == alias }) {
            unmount(host: host, force: false)
        }
        hostConfigs.removeValue(forKey: alias)
        persist()
        refreshAll()
        showToast("已移除手动主机 \(alias)")
    }

    func addManualHost(
        alias: String,
        hostName: String,
        user: String,
        port: Int?,
        identityFile: String,
        remotePath: String
    ) {
        let cleanAlias = alias.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanAlias.isEmpty else { return }
        var cfg = HostMountConfig.makeDefault(for: cleanAlias, mountRoot: preferences.defaultMountRoot)
        cfg.isManual = true
        cfg.manualHostName = hostName.trimmingCharacters(in: .whitespacesAndNewlines)
        cfg.manualUser = user.trimmingCharacters(in: .whitespacesAndNewlines)
        cfg.manualPort = port
        cfg.manualIdentityFile = identityFile.trimmingCharacters(in: .whitespacesAndNewlines)
        cfg.remotePath = remotePath.trimmingCharacters(in: .whitespacesAndNewlines)
        hostConfigs[cleanAlias] = cfg
        persist()
        refreshAll()
        showToast("已添加主机 \(cleanAlias)")
    }

    func setMenuBarExtraVisible(_ visible: Bool) {
        guard preferences.showMenuBarExtra != visible else { return }
        preferences.showMenuBarExtra = visible
        persist()
    }

    func updatePreferences(_ newPrefs: AppPreferences) {
        let oldPrefs = preferences
        guard newPrefs != oldPrefs else { return }
        preferences = newPrefs
        persist()
        if newPrefs.enableNotifications && !oldPrefs.enableNotifications {
            NotificationManager.shared.requestAuthorizationIfNeeded()
        }
        if newPrefs.checkIntervalSeconds != oldPrefs.checkIntervalSeconds {
            setupPolling()
        }
        if newPrefs.sshConfigPath != oldPrefs.sshConfigPath {
            setupConfigFileWatcher()
        }
        if newPrefs.sshConfigPath != oldPrefs.sshConfigPath || newPrefs.customSSHFSPath != oldPrefs.customSSHFSPath {
            refreshAll()
        }
        showToast("设置已保存")
    }

    func openInFinder(host: SSHHostEntry) {
        let path = effectiveConfig(for: host.alias).expandedLocalMountPath
        // Use isDirectory: true so Foundation does NOT invoke blocking stat() on the main thread!
        let url = URL(fileURLWithPath: path, isDirectory: true)
        NSWorkspace.shared.open(url)
    }

    func openInTerminal(path: String) {
        AppLauncher.openDirectoryInTerminal(
            path: path,
            preferredID: preferences.defaultTerminalID,
            installed: installedTerminals
        )
    }

    func openInEditor(host: SSHHostEntry, editor: ExternalAppOption? = nil) {
        guard let targetEditor = editor ?? preferredEditor else {
            showToast("未检测到可用编辑器，请在「偏好设置」中配置")
            return
        }
        let path = effectiveConfig(for: host.alias).expandedLocalMountPath
        AppLauncher.openDirectoryInEditor(path: path, editor: targetEditor)
    }

    func openCommandInTerminal(_ command: String, logHost: String? = nil, notice: String? = nil) {
        AppLauncher.runCommandInTerminal(
            command: command,
            preferredID: preferences.defaultTerminalID,
            installed: installedTerminals
        )
        if let notice {
            showToast(notice)
        }
        appendLog(host: logHost, level: .info, message: "已在终端启动命令：\(command)")
    }

    func refreshInstalledApps() {
        installedTerminals = AppLauncher.detectTerminals()
        installedEditors = AppLauncher.detectEditors()
    }

    func exportConfigToFile() {
        let panel = NSSavePanel()
        panel.title = "导出 SSHFS Deck 配置"
        panel.nameFieldStringValue = "sshfs-deck-config.json"
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true

        guard panel.runModal() == .OK, let url = panel.url else { return }
        let payload = ExportedConfig(preferences: preferences, hostConfigs: hostConfigs)
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(payload)
            try data.write(to: url, options: .atomic)
            showToast("已导出配置至 \(url.lastPathComponent)")
            appendLog(host: nil, level: .success, message: "已导出配置：\(url.lastPathComponent)")
        } catch {
            showToast("导出失败：\(error.localizedDescription)")
            appendLog(host: nil, level: .error, message: "导出配置失败：\(error.localizedDescription)")
        }
    }

    func importConfigFromFile() {
        let panel = NSOpenPanel()
        panel.title = "导入 SSHFS Deck 配置"
        panel.allowedContentTypes = [.json]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let imported = try decoder.decode(ExportedConfig.self, from: data)
            self.preferences = imported.preferences
            for (alias, cfg) in imported.hostConfigs {
                self.hostConfigs[alias] = cfg
            }
            persist()
            setupPolling()
            setupConfigFileWatcher()
            refreshAll()
            showToast("已导入 \(imported.hostConfigs.count) 台主机配置")
            appendLog(host: nil, level: .success, message: "已导入 \(imported.hostConfigs.count) 台主机配置（\(url.lastPathComponent)）")
        } catch {
            showToast("导入失败：JSON 格式无效")
            appendLog(host: nil, level: .error, message: "导入配置失败：\(error.localizedDescription)")
        }
    }

    func installDependenciesInTerminal(useMacFuse: Bool = false) {
        let baseCmd = useMacFuse ? MountEngine.macFuseInstallCommand : MountEngine.fuseTInstallCommand
        let fullCmd = backendInfo.hasHomebrew
            ? baseCmd
            : "\(MountEngine.homebrewInstallCommand) && \(baseCmd)"
        openCommandInTerminal(fullCmd, notice: "已在终端打开安装命令，完成后请点击「重新检测」")
    }

    func mountInteractivelyInTerminal(host: SSHHostEntry) {
        let cfg = effectiveConfig(for: host.alias)
        if hostConfigs[host.alias] == nil {
            hostConfigs[host.alias] = cfg
            persist()
        }
        let sshfsPath = backendInfo.sshfsPath ?? "/usr/local/bin/sshfs"
        let cmd = MountEngine.previewCommand(
            sshfsPath: sshfsPath,
            host: host,
            config: cfg,
            preferences: preferences,
            batchMode: false
        )
        let mountPath = cfg.expandedLocalMountPath
        let prefs = preferences
        let terminals = installedTerminals

        // Create mount dir off the main thread, and skip if already mounted (never stat() a stale NFS mount on main thread).
        DispatchQueue.global(qos: .userInitiated).async {
            if MountEngine.listActiveMounts()[mountPath] == nil {
                try? FileManager.default.createDirectory(atPath: mountPath, withIntermediateDirectories: true)
            }
            DispatchQueue.main.async {
                AppLauncher.runCommandInTerminal(command: cmd, preferredID: prefs.defaultTerminalID, installed: terminals)
                self.appendLog(host: host.alias, level: .info, message: "已在终端启动命令：\(cmd)")
            }
        }
    }

    func copyMountPath(host: SSHHostEntry) {
        let path = effectiveConfig(for: host.alias).expandedLocalMountPath
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(path, forType: .string)
        showToast("已复制路径：\(effectiveConfig(for: host.alias).compactLocalMountPath)")
    }

    func copyToClipboard(_ text: String, notice: String = "已复制到剪贴板") {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        showToast(notice)
    }

    func openSSHConfigInEditor() {
        let path = preferences.expandedSSHConfigPath
        let url = URL(fileURLWithPath: path)
        if FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.open(url)
        } else {
            let parent = url.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: path, contents: Data("# SSH Config\n".utf8))
            NSWorkspace.shared.open(url)
        }
    }

    func revealAppConfigInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([store.configFileURL])
    }

    func clearError(for alias: String) {
        if case .error = mountStatuses[alias] {
            mountStatuses[alias] = .unmounted
        }
    }

    func appendLog(host: String?, level: LogEntry.Level, message: String) {
        let entry = LogEntry(timestamp: Date(), hostAlias: host, level: level, message: message)
        logs.insert(entry, at: 0)
        if logs.count > 200 {
            logs.removeLast(logs.count - 200)
        }
    }

    func showToast(_ message: String) {
        toastMessage = message
        toastClearTask?.cancel()
        toastClearTask = Task {
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            if !Task.isCancelled {
                self.toastMessage = nil
            }
        }
    }

    private func persist() {
        let state = PersistedState(version: 1, preferences: preferences, hostConfigs: hostConfigs)
        store.save(state)
    }

    private func setupPolling() {
        pollTimer?.invalidate()
        let interval = max(2.0, preferences.checkIntervalSeconds)
        pollTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshMountStatuses()
            }
        }
    }

    private func setupWakeObserver() {
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.appendLog(host: nil, level: .info, message: "系统已唤醒，正在校验挂载连接状态")
                self.refreshMountStatuses()
                self.runHealthChecks(force: true)
            }
        }
    }

    private func setupNetworkMonitor() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let satisfied = (path.status == .satisfied)
            let ifaceNames = path.availableInterfaces.map(\.name).sorted().joined(separator: ",")
            let signature = "\(path.status)|\(ifaceNames)|expensive=\(path.isExpensive)"
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.isNetworkSatisfied = satisfied
                let previous = self.lastNetworkSignature
                self.lastNetworkSignature = signature
                guard previous != nil && previous != signature else { return }
                let statusText = satisfied ? "网络已切换/恢复" : "网络已断开"
                self.appendLog(host: nil, level: satisfied ? .info : .warning, message: "\(statusText)，正在校验挂载连接状态")
                self.refreshMountStatuses()
                self.runHealthChecks(force: true)
            }
        }
        monitor.start(queue: monitorQueue)
        self.networkMonitor = monitor
    }

    private func setupConfigFileWatcher() {
        configWatchSource?.cancel()
        configWatchSource = nil

        let path = preferences.expandedSSHConfigPath
        guard FileManager.default.fileExists(atPath: path) else { return }

        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else { return }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete, .attrib],
            queue: DispatchQueue.main
        )
        source.setEventHandler { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.refreshAll()
                // Re-attach if atomic save replaced the file
                let flags = source.data
                if flags.contains(.rename) || flags.contains(.delete) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        self.setupConfigFileWatcher()
                    }
                }
            }
        }
        source.setCancelHandler {
            close(fd)
        }
        source.resume()
        configWatchSource = source
    }
}
