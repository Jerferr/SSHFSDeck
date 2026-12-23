import AppKit
import Combine
import Foundation
import SwiftUI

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

    @Published var searchText: String = ""
    @Published var selectedFilter: HostFilter = .all
    @Published var sshConfigExists: Bool = true
    @Published var sshConfigMessage: String?
    @Published var scannedConfigFiles: [String] = []
    @Published var logs: [LogEntry] = []

    @Published var editingHost: SSHHostEntry?
    @Published var diagnosingHost: SSHHostEntry?
    @Published var showSettings: Bool = false
    @Published var showAddManualHost: Bool = false
    @Published var showLogs: Bool = false
    @Published var toastMessage: String?

    private let store = ConfigStore()
    private var pollTimer: Timer?
    private var wakeObserver: NSObjectProtocol?
    private var toastClearTask: Task<Void, Never>?
    private var configWatchSource: DispatchSourceFileSystemObject?
    private var didAutoMount = false

    init() {
        let saved = store.load()
        self.preferences = saved.preferences
        self.hostConfigs = saved.hostConfigs
        refreshAll(initialLaunch: true)
        setupPolling()
        setupWakeObserver()
        setupConfigFileWatcher()
    }

    deinit {
        pollTimer?.invalidate()
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
        configWatchSource?.cancel()
    }

    var configFilePath: String {
        store.configFileURL.path
    }

    var mountedCount: Int {
        hosts.filter { mountStatuses[$0.alias]?.isMounted == true }.count
    }

    var filteredHosts: [SSHHostEntry] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = hosts.filter { host in
            let status = mountStatuses[host.alias] ?? .unmounted
            let cfg = hostConfigs[host.alias]

            switch selectedFilter {
            case .all:
                break
            case .mounted:
                if !status.isMounted { return false }
            case .pinned:
                if cfg?.isPinned != true { return false }
            }

            if q.isEmpty { return true }
            let haystacks: [String] = [
                host.alias,
                host.hostName ?? "",
                host.user ?? "",
                cfg?.displayName ?? "",
                cfg?.compactLocalMountPath ?? "",
                host.otherAliases.joined(separator: " ")
            ]
            return haystacks.contains { $0.lowercased().contains(q) }
        }

        return filtered.sorted { a, b in
            let aMounted = mountStatuses[a.alias]?.isMounted == true
            let bMounted = mountStatuses[b.alias]?.isMounted == true
            if aMounted != bMounted { return aMounted }

            let aPinned = hostConfigs[a.alias]?.isPinned == true
            let bPinned = hostConfigs[b.alias]?.isPinned == true
            if aPinned != bPinned { return aPinned }

            return a.alias.localizedCaseInsensitiveCompare(b.alias) == .orderedAscending
        }
    }

    var menuBarHosts: [SSHHostEntry] {
        let sorted = hosts.sorted { a, b in
            let aMounted = mountStatuses[a.alias]?.isMounted == true
            let bMounted = mountStatuses[b.alias]?.isMounted == true
            if aMounted != bMounted { return aMounted }
            let aPinned = hostConfigs[a.alias]?.isPinned == true
            let bPinned = hostConfigs[b.alias]?.isPinned == true
            if aPinned != bPinned { return aPinned }
            return a.alias.localizedCaseInsensitiveCompare(b.alias) == .orderedAscending
        }
        return sorted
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
        Task.detached(priority: .userInitiated) {
            let backend = MountEngine.detectBackend(customSSHFSPath: currentPrefs.customSSHFSPath)
            let parsed = SSHConfigParser.parse(configPath: currentPrefs.sshConfigPath)
            let activeMounts = MountEngine.listActiveMounts()

            await MainActor.run {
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
                self.applyActiveMounts(activeMounts)

                if initialLaunch && !self.didAutoMount {
                    self.didAutoMount = true
                    self.triggerAutoMountsIfNeeded()
                }
            }
        }
    }

    func refreshMountStatuses() {
        Task.detached(priority: .utility) {
            let activeMounts = MountEngine.listActiveMounts()
            await MainActor.run {
                self.applyActiveMounts(activeMounts)
            }
        }
    }

    private func applyActiveMounts(_ activeMounts: [String: String]) {
        for host in hosts {
            let alias = host.alias
            let existing = mountStatuses[alias] ?? .unmounted
            if existing.isBusy { continue }

            let cfg = effectiveConfig(for: alias)
            let stdPath = cfg.expandedLocalMountPath
            if let source = activeMounts[stdPath] {
                mountStatuses[alias] = .mounted(source: source)
            } else if case .mounted = existing {
                mountStatuses[alias] = .unmounted
            }
        }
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
        if status.isMounted {
            unmount(host: host, force: false)
        } else {
            mount(host: host)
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
                    self.showToast(wasFirstTime ? "已自动配置并挂载 \(self.displayTitle(for: host))" : "已挂载 \(self.displayTitle(for: host))")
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
        mountStatuses[alias] = .unmounting

        Task.detached(priority: .userInitiated) {
            let result = MountEngine.unmount(mountPath: cfg.expandedLocalMountPath, force: force)
            await MainActor.run {
                switch result {
                case .success:
                    self.mountStatuses[alias] = .unmounted
                    self.appendLog(host: alias, level: .info, message: force ? "已强制卸载 \(cfg.compactLocalMountPath)" : "已卸载 \(cfg.compactLocalMountPath)")
                    self.showToast("已卸载 \(self.displayTitle(for: host))")
                case .failure(let err):
                    self.mountStatuses[alias] = .error(message: err.summary, detail: err.detail)
                    self.appendLog(host: alias, level: .error, message: "\(err.summary)\(err.detail.map { " — \($0)" } ?? "")")
                }
            }
        }
    }

    func unmountAll(force: Bool = false) {
        let mountedHosts = hosts.filter { mountStatuses[$0.alias]?.isMounted == true }
        for host in mountedHosts {
            unmount(host: host, force: force)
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
        let url = URL(fileURLWithPath: path)
        NSWorkspace.shared.open(url)
    }

    func openInTerminal(path: String) {
        let quoted = MountEngine.shellQuote(path)
        let script = """
        tell application "Terminal"
            activate
            do script "cd \(quoted)"
        end tell
        """
        runAppleScript(script)
    }

    func openCommandInTerminal(_ command: String, logHost: String? = nil, notice: String? = nil) {
        let escapedCmd = command.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let script = """
        tell application "Terminal"
            activate
            do script "\(escapedCmd)"
        end tell
        """
        runAppleScript(script)
        if let notice {
            showToast(notice)
        }
        appendLog(host: logHost, level: .info, message: "已在终端启动命令：\(command)")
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
        try? FileManager.default.createDirectory(atPath: cfg.expandedLocalMountPath, withIntermediateDirectories: true)
        let sshfsPath = backendInfo.sshfsPath ?? "/usr/local/bin/sshfs"
        let cmd = MountEngine.previewCommand(
            sshfsPath: sshfsPath,
            host: host,
            config: cfg,
            preferences: preferences,
            batchMode: false
        )
        openCommandInTerminal(cmd, logHost: host.alias)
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
                self?.refreshMountStatuses()
            }
        }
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

    private func runAppleScript(_ source: String) {
        var error: NSDictionary?
        if let script = NSAppleScript(source: source) {
            script.executeAndReturnError(&error)
        }
    }
}
