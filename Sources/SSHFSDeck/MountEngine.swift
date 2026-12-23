import Foundation
import Network

enum MountEngine {
    static let standardPathEnv = "/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"

    static let fuseTInstallCommand = "brew tap macos-fuse-t/homebrew-cask && brew install fuse-t fuse-t-sshfs"
    static let macFuseInstallCommand = "brew install --cask macfuse && brew install gromgit/fuse/sshfs-mac"
    static let homebrewInstallCommand = "/bin/bash -c \"$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)\""

    static func detectBackend(customSSHFSPath: String) -> BackendInfo {
        let fm = FileManager.default
        let hasHomebrew = fm.isExecutableFile(atPath: "/opt/homebrew/bin/brew")
            || fm.isExecutableFile(atPath: "/usr/local/bin/brew")

        let hasFuseT = fm.fileExists(atPath: "/Library/Application Support/fuse-t/bin/go-nfsv4")
            || fm.fileExists(atPath: "/Library/Application Support/fuse-t/fuse_t.framework")
        let hasMacFuse = fm.fileExists(atPath: "/Library/Filesystems/macfuse.fs")
            || fm.fileExists(atPath: "/Library/Filesystems/osxfuse.fs")
        let hasFuseLayer = hasFuseT || hasMacFuse

        let candidates = [
            customSSHFSPath.trimmingCharacters(in: .whitespacesAndNewlines),
            "/usr/local/bin/sshfs",
            "/opt/homebrew/bin/sshfs",
            "/usr/bin/sshfs"
        ].filter { !$0.isEmpty }

        var foundPath: String?
        for path in candidates {
            let expanded = (path as NSString).expandingTildeInPath
            if fm.isExecutableFile(atPath: expanded) {
                foundPath = expanded
                break
            }
        }

        if foundPath == nil {
            let whichResult = runCommand(executable: "/usr/bin/which", arguments: ["sshfs"], timeout: 5)
            let trimmed = whichResult.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            if whichResult.exitCode == 0 && !trimmed.isEmpty && fm.isExecutableFile(atPath: trimmed) {
                foundPath = trimmed
            }
        }

        guard let sshfsPath = foundPath else {
            let missingMsg: String
            if !hasHomebrew {
                missingMsg = "未检测到 sshfs 与 Homebrew，可先安装 Homebrew 后再安装 FUSE-T + sshfs"
            } else if !hasFuseLayer {
                missingMsg = "未检测到 FUSE 引擎和 sshfs，点击「一键在终端安装」即可安装 FUSE-T + fuse-t-sshfs"
            } else {
                missingMsg = "已检测到 FUSE 环境，但缺少 sshfs 可执行文件，点击「一键在终端安装」补齐"
            }
            return BackendInfo(
                sshfsPath: nil,
                sshfsVersion: nil,
                backendName: "未检测到 sshfs",
                isReady: false,
                hasFuseLayer: hasFuseLayer,
                hasHomebrew: hasHomebrew,
                detailMessage: missingMsg
            )
        }

        let versionResult = runCommand(executable: sshfsPath, arguments: ["-V"], timeout: 5)
        let versionOutput = (versionResult.stdout + "\n" + versionResult.stderr)
        let versionLine = versionOutput
            .components(separatedBy: .newlines)
            .first { $0.lowercased().contains("sshfs version") }?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if hasFuseT {
            return BackendInfo(
                sshfsPath: sshfsPath,
                sshfsVersion: versionLine,
                backendName: "FUSE-T",
                isReady: true,
                hasFuseLayer: true,
                hasHomebrew: hasHomebrew,
                detailMessage: "无需内核扩展，使用 FUSE-T 用户态 NFS 引擎"
            )
        } else if hasMacFuse {
            return BackendInfo(
                sshfsPath: sshfsPath,
                sshfsVersion: versionLine,
                backendName: "macFUSE",
                isReady: true,
                hasFuseLayer: true,
                hasHomebrew: hasHomebrew,
                detailMessage: "检测到 macFUSE 文件系统扩展"
            )
        } else {
            return BackendInfo(
                sshfsPath: sshfsPath,
                sshfsVersion: versionLine,
                backendName: "sshfs",
                isReady: true,
                hasFuseLayer: false,
                hasHomebrew: hasHomebrew,
                detailMessage: "已找到 sshfs 可执行文件（未检测到已知 FUSE 目录，仍可尝试挂载）"
            )
        }
    }

    static func listActiveMounts() -> [String: String] {
        // Read directly from kernel in-memory mount table with MNT_NOWAIT.
        // NEVER calls stat() or touches remote/NFS mountpoints, so it cannot hang on dead mounts.
        let count = getfsstat(nil, 0, MNT_NOWAIT)
        guard count > 0 else { return [:] }

        var buffer = Array(repeating: statfs(), count: Int(count) + 8)
        let actualCount = buffer.withUnsafeMutableBufferPointer { ptr -> Int32 in
            let byteSize = Int32(ptr.count * MemoryLayout<statfs>.stride)
            return getfsstat(ptr.baseAddress, byteSize, MNT_NOWAIT)
        }
        guard actualCount > 0 else { return [:] }

        var mounts: [String: String] = [:]
        for i in 0..<Int(actualCount) {
            let mountPoint = extractCString(&buffer[i].f_mntonname)
            let source = extractCString(&buffer[i].f_mntfromname)
            guard !mountPoint.isEmpty else { continue }
            mounts[MountPath.normalize(mountPoint)] = source
        }
        return mounts
    }

    private static func extractCString<T>(_ tuple: inout T) -> String {
        withUnsafePointer(to: &tuple) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: MemoryLayout<T>.size) { cStr in
                String(cString: cStr)
            }
        }
    }

    /// Inspect in-memory process table to find sshfs/go-nfsv4 processes bound to a specific mountpoint.
    /// Zero filesystem syscalls — safe even when the mount is hung in kernel NFS loopback.
    static func processIDs(forMountPath mountPath: String) -> [Int32] {
        let target = MountPath.normalize(mountPath)
        let result = runCommand(executable: "/bin/ps", arguments: ["-axo", "pid,args"], timeout: 4)
        guard result.exitCode == 0 else { return [] }

        var pids: [Int32] = []
        for rawLine in result.stdout.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            let parts = line.split(maxSplits: 1, whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count == 2, let pid = Int32(parts[0]) else { continue }
            let cmd = String(parts[1])
            let isMountDaemon = cmd.contains("go-nfsv4") || cmd.contains("/sshfs ") || cmd.hasPrefix("sshfs ")
            guard isMountDaemon else { continue }
            // Match exact path token (followed by end of line or space)
            if cmd.hasSuffix(" " + target) || cmd.contains(" " + target + " ") {
                pids.append(pid)
            }
        }
        return pids
    }

    static func cleanupOrphanedMountProcesses(for mountPath: String) {
        let pids = processIDs(forMountPath: mountPath)
        guard !pids.isEmpty else { return }
        for pid in pids {
            kill(pid, SIGTERM)
        }
        Thread.sleep(forTimeInterval: 0.35)
        for pid in pids {
            if kill(pid, 0) == 0 {
                kill(pid, SIGKILL)
            }
        }
    }

    /// Detect stale `fuse-t:` mounts whose backing `sshfs`/`go-nfsv4` daemon has already died.
    static func staleMountPaths(activeMounts: [String: String]) -> Set<String> {
        let fuseTMounts = activeMounts.filter { $0.value.hasPrefix("fuse-t:") }
        guard !fuseTMounts.isEmpty else { return [] }

        let result = runCommand(executable: "/bin/ps", arguments: ["-axo", "args"], timeout: 4)
        guard result.exitCode == 0 else { return [] }
        let psText = result.stdout

        var stale = Set<String>()
        for (mountPath, _) in fuseTMounts {
            let target = MountPath.normalize(mountPath)
            let hasDaemon = psText.components(separatedBy: .newlines).contains { line in
                let isDaemon = line.contains("go-nfsv4") || line.contains("/sshfs ") || line.hasPrefix("sshfs ")
                return isDaemon && (line.hasSuffix(" " + target) || line.contains(" " + target + " "))
            }
            if !hasDaemon {
                stale.insert(target)
            }
        }
        return stale
    }

    /// Lightweight, zero-VFS SSH banner probe against `host:port`.
    /// Connects via TCP AND verifies the peer actually responds with an `SSH-` protocol banner.
    /// Catches fake-TCP / TUN proxies / half-open NAT drops where TCP connect() succeeds but SSH is dead!
    /// Never touches the NFS/FUSE-T mountpoint and does not generate SSH authentication logs.
    static func probeSSHBanner(host: String, port: Int, timeout: TimeInterval = 3.5) -> Bool {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, port > 0, port <= 65535,
              let nwPort = NWEndpoint.Port(rawValue: UInt16(port)) else {
            return false
        }

        let connection = NWConnection(host: NWEndpoint.Host(trimmed), port: nwPort, using: .tcp)
        let semaphore = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var finished = false
        var reachable = false

        func complete(_ ok: Bool) {
            lock.lock()
            let shouldSignal = !finished
            if shouldSignal {
                finished = true
                reachable = ok
            }
            lock.unlock()
            if shouldSignal {
                connection.cancel()
                semaphore.signal()
            }
        }

        connection.stateUpdateHandler = { state in
            switch state {
            case .ready:
                connection.receive(minimumIncompleteLength: 4, maximumLength: 128) { data, _, _, error in
                    if error != nil {
                        complete(false)
                        return
                    }
                    guard let data, !data.isEmpty,
                          let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .ascii) else {
                        complete(false)
                        return
                    }
                    complete(text.hasPrefix("SSH-"))
                }
            case .failed, .cancelled:
                complete(false)
            default:
                break
            }
        }

        let queue = DispatchQueue(label: "local.sshfsdeck.sshbanner")
        connection.start(queue: queue)
        let waitResult = semaphore.wait(timeout: .now() + timeout)
        if waitResult == .timedOut {
            complete(false)
        }
        return reachable
    }

    /// Checks in-memory process table for an active `ssh ... <alias> -s sftp` session owned by sshfs.
    /// Zero filesystem syscalls — detects disconnected/retrying sshfs mounts instantly!
    static func hasLiveSFTPSession(alias: String) -> Bool {
        let result = runCommand(executable: "/bin/ps", arguments: ["-axo", "args"], timeout: 4)
        guard result.exitCode == 0 else { return true }
        let targetToken = " \(alias) -s sftp"
        let targetQuoted = " '\(alias)' -s sftp"
        return result.stdout.components(separatedBy: .newlines).contains { line in
            let isSSH = line.hasPrefix("ssh ") || line.contains("/ssh ")
            return isSSH && (line.contains(targetToken) || line.contains(targetQuoted))
        }
    }

    /// Non-blocking remote reachability check for an active mount (bypasses NFS/FUSE-T completely).
    /// Returns nil when healthy, or a concise Chinese reason when unreachable/disconnected.
    static func checkMountConnectivity(
        host: SSHHostEntry,
        allHosts: [SSHHostEntry],
        preferences: AppPreferences,
        isNetworkSatisfied: Bool
    ) -> String? {
        guard isNetworkSatisfied else {
            return "本机网络已断开，挂载连接已失效"
        }

        // 0. Instant process-table check: when sshfs is connected, an `ssh ... <alias> -s sftp` process exists.
        if !hasLiveSFTPSession(alias: host.alias) {
            return "SSH/SFTP 子会话已断开（sshfs 处于等待重连或僵死状态）"
        }

        // 1. If host uses ProxyJump, verify first jump hop actually sends an SSH- banner
        if let rawJump = host.proxyJump?.trimmingCharacters(in: .whitespacesAndNewlines), !rawJump.isEmpty {
            let firstHop = rawJump.split(separator: ",").first
                .map { String($0).trimmingCharacters(in: .whitespaces) } ?? rawJump
            let hopAlias = firstHop.split(separator: "@").last.map(String.init) ?? rawJump
            if let jumpEntry = allHosts.first(where: { $0.alias == hopAlias }) {
                let jumpHost = jumpEntry.hostName ?? jumpEntry.alias
                let jumpPort = jumpEntry.port ?? 22
                if !probeSSHBanner(host: jumpHost, port: jumpPort, timeout: 3.5) {
                    return "跳板机 \(hopAlias)（\(jumpHost):\(jumpPort)）未响应 SSH 握手，连接已掉线"
                }
                return nil
            } else {
                let probe = runSSHProbe(target: host.alias, preferences: preferences, timeout: 7)
                if probe.exitCode == 0 && probe.stdout.contains("SSHFS_DECK_OK") {
                    return nil
                }
                return "经过跳板机 \(hopAlias) 无法连通远端，连接可能已掉线"
            }
        }

        // 2. If host uses ProxyCommand (e.g. cloudflared/nc), verify via short SSH probe
        if let proxyCmd = host.proxyCommand?.trimmingCharacters(in: .whitespacesAndNewlines), !proxyCmd.isEmpty {
            let probe = runSSHProbe(target: host.alias, preferences: preferences, timeout: 7)
            if probe.exitCode == 0 && probe.stdout.contains("SSHFS_DECK_OK") {
                return nil
            }
            return "代理连接（ProxyCommand）已断开或不可达"
        }

        // 3. Direct host: require real `SSH-` protocol banner (catches proxy/TUN fake-TCP & dead peers!)
        let targetHost = host.hostName ?? host.alias
        let targetPort = host.port ?? 22
        if !probeSSHBanner(host: targetHost, port: targetPort, timeout: 3.5) {
            return "目标主机 \(targetHost):\(targetPort) 未响应 SSH 握手，网络可能已切换或服务器离线"
        }
        return nil
    }

    static func buildMountArguments(
        host: SSHHostEntry,
        config: HostMountConfig,
        preferences: AppPreferences,
        batchMode: Bool = true
    ) -> [String] {
        let remoteTarget: String
        if config.isManual {
            let addr = (config.manualHostName?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? config.alias
            let userPrefix = (config.manualUser?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : "\($0)@" } ?? ""
            remoteTarget = "\(userPrefix)\(addr):\(config.normalizedRemotePath)"
        } else {
            remoteTarget = "\(host.alias):\(config.normalizedRemotePath)"
        }

        var args: [String] = [remoteTarget, config.expandedLocalMountPath]

        if !config.isManual {
            let configPath = preferences.expandedSSHConfigPath
            if FileManager.default.fileExists(atPath: configPath) {
                args.append(contentsOf: ["-F", configPath])
            }
        } else {
            if let port = config.manualPort, port != 22 {
                args.append(contentsOf: ["-p", String(port)])
            }
            if let idFile = config.manualIdentityFile?.trimmingCharacters(in: .whitespacesAndNewlines), !idFile.isEmpty {
                let expandedKey = (idFile as NSString).expandingTildeInPath
                args.append(contentsOf: ["-o", "IdentityFile=\(expandedKey)"])
            }
        }

        if config.compression {
            args.append("-C")
        }

        let hasJump = !(host.proxyJump?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            || !(host.proxyCommand?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)

        var options: [String] = []
        if config.autoReconnect {
            options.append("reconnect")
        }
        options.append("ServerAliveInterval=10")
        options.append("ServerAliveCountMax=2")
        options.append("TCPKeepAlive=yes")
        options.append("ConnectTimeout=\(hasJump ? 20 : 12)")
        if batchMode {
            options.append("BatchMode=yes")
            options.append("StrictHostKeyChecking=accept-new")
        }
        if config.deferPermissions {
            options.append("defer_permissions")
        }
        if config.autoCache {
            options.append("auto_cache")
        }
        if config.followSymlinks {
            options.append("follow_symlinks")
        }

        let cleanVolName = config.volumeName
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: "_")
        if !cleanVolName.isEmpty {
            options.append("volname=\(cleanVolName)")
        }

        let extraTokens = config.extraOptions
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        options.append(contentsOf: extraTokens)

        if !options.isEmpty {
            args.append(contentsOf: ["-o", options.joined(separator: ",")])
        }

        return args
    }

    static func previewCommand(
        sshfsPath: String,
        host: SSHHostEntry,
        config: HostMountConfig,
        preferences: AppPreferences,
        batchMode: Bool = false
    ) -> String {
        let args = buildMountArguments(host: host, config: config, preferences: preferences, batchMode: batchMode)
        let quotedArgs = args.map { shellQuote($0) }
        return ([shellQuote(sshfsPath)] + quotedArgs).joined(separator: " ")
    }

    static func sshTestCommand(target: String, preferences: AppPreferences, verbose: Bool = true) -> String {
        var parts = ["ssh"]
        if verbose { parts.append("-v") }
        let configPath = preferences.expandedSSHConfigPath
        if FileManager.default.fileExists(atPath: configPath) {
            parts.append("-F")
            parts.append(shellQuote(preferences.sshConfigPath))
        }
        parts.append(shellQuote(target))
        return parts.joined(separator: " ")
    }

    static func sshAddCommand(host: SSHHostEntry) -> String {
        if let firstKey = host.identityFiles.first, !firstKey.isEmpty {
            return "ssh-add --apple-use-keychain \(shellQuote(firstKey))"
        }
        return "ssh-add --apple-use-keychain ~/.ssh/id_ed25519"
    }

    static func sshCopyIdCommand(host: SSHHostEntry) -> String {
        var parts = ["ssh-copy-id"]
        if let port = host.port, port != 22 {
            parts.append("-p")
            parts.append(String(port))
        }
        parts.append(shellQuote(host.alias))
        return parts.joined(separator: " ")
    }

    static func mount(
        sshfsPath: String,
        host: SSHHostEntry,
        config: HostMountConfig,
        preferences: AppPreferences
    ) -> Result<Void, MountError> {
        let fm = FileManager.default
        let mountPath = config.expandedLocalMountPath

        // 1. Check in-memory mount table FIRST before touching the directory (avoids stat() hang on stale mounts!)
        if listActiveMounts()[mountPath] != nil {
            return .success(())
        }

        // 2. Clean up any orphaned go-nfsv4/sshfs daemon left behind by a prior failed/timed-out mount
        cleanupOrphanedMountProcesses(for: mountPath)

        do {
            try fm.createDirectory(atPath: mountPath, withIntermediateDirectories: true)
        } catch {
            return .failure(MountError(
                summary: "无法创建本地挂载目录",
                detail: "\(mountPath)\n\(error.localizedDescription)"
            ))
        }

        if let contents = try? fm.contentsOfDirectory(atPath: mountPath),
           !contents.filter({ $0 != ".DS_Store" }).isEmpty {
            return .failure(MountError(
                summary: "挂载目录非空",
                detail: "目录 \(config.compactLocalMountPath) 内已存在文件。请在配置中更换挂载路径或先清空该目录。"
            ))
        }

        let hasJump = !(host.proxyJump?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            || !(host.proxyCommand?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let args = buildMountArguments(host: host, config: config, preferences: preferences, batchMode: true)
        let result = runCommand(executable: sshfsPath, arguments: args, timeout: hasJump ? 45 : 28)

        if result.exitCode == 0 || result.exitCode == -99 {
            if listActiveMounts()[mountPath] != nil {
                return .success(())
            }
            if result.exitCode == 0 {
                Thread.sleep(forTimeInterval: 0.6)
                if listActiveMounts()[mountPath] != nil {
                    return .success(())
                }
            }
        }

        // 3. Never leak orphaned go-nfsv4/sshfs daemons after a failed or timed-out mount!
        if listActiveMounts()[mountPath] == nil {
            cleanupOrphanedMountProcesses(for: mountPath)
        }

        let combined = [result.stderr, result.stdout]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")

        return .failure(friendlyError(exitCode: result.exitCode, rawOutput: combined, proxyJump: host.proxyJump))
    }

    static func unmount(mountPath: String, force: Bool = false) -> Result<Void, MountError> {
        // Pure lexical normalization — NEVER stat() a potentially hung NFS mountpoint before unmounting!
        let stdPath = MountPath.normalize(mountPath)

        if !force {
            let r1 = runCommand(executable: "/sbin/umount", arguments: [stdPath], timeout: 8)
            if r1.exitCode == 0 || listActiveMounts()[stdPath] == nil {
                cleanupOrphanedMountProcesses(for: stdPath)
                return .success(())
            }
            let r2 = runCommand(executable: "/usr/sbin/diskutil", arguments: ["unmount", stdPath], timeout: 8)
            if r2.exitCode == 0 || listActiveMounts()[stdPath] == nil {
                cleanupOrphanedMountProcesses(for: stdPath)
                return .success(())
            }
            let detail = [r2.stderr, r1.stderr].filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.joined(separator: "\n")
            let isBusy = detail.localizedCaseInsensitiveContains("busy")
            let isTimeout = r1.exitCode == -99 || r2.exitCode == -99
            return .failure(MountError(
                summary: isTimeout ? "卸载超时（挂载可能已卡死），请点击「强制卸载」清理" : (isBusy ? "目录正被占用，可点击「强制卸载」或关闭相关窗口后重试" : "卸载失败"),
                detail: detail.isEmpty ? "exit code \(r2.exitCode)" : detail
            ))
        } else {
            // Try kernel force unmount first; then clean up daemon processes if still stuck, then retry!
            let r1 = runCommand(executable: "/usr/sbin/diskutil", arguments: ["unmount", "force", stdPath], timeout: 8)
            if r1.exitCode == 0 || listActiveMounts()[stdPath] == nil {
                cleanupOrphanedMountProcesses(for: stdPath)
                return .success(())
            }
            let r2 = runCommand(executable: "/sbin/umount", arguments: ["-f", stdPath], timeout: 8)
            if r2.exitCode == 0 || listActiveMounts()[stdPath] == nil {
                cleanupOrphanedMountProcesses(for: stdPath)
                return .success(())
            }
            // Terminate stuck backing daemons and make one final unmount attempt
            cleanupOrphanedMountProcesses(for: stdPath)
            let r3 = runCommand(executable: "/sbin/umount", arguments: ["-f", stdPath], timeout: 6)
            if r3.exitCode == 0 || listActiveMounts()[stdPath] == nil {
                return .success(())
            }
            let detail = [r3.stderr, r2.stderr, r1.stderr].filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.joined(separator: "\n")
            return .failure(MountError(
                summary: "强制卸载失败（如仍有进程占用，可重启访达或稍后重试）",
                detail: detail.isEmpty ? "exit code \(r3.exitCode)" : detail
            ))
        }
    }

    static func friendlyError(exitCode: Int32, rawOutput: String, proxyJump: String? = nil) -> MountError {
        let lower = rawOutput.lowercased()
        let jumpLabel = proxyJump.flatMap { $0.isEmpty ? nil : $0 }

        let summary: String
        if lower.contains("permission denied") || lower.contains("publickey") {
            if let jump = jumpLabel, lower.contains(jump.lowercased()) {
                summary = "跳板机 \(jump) 认证失败，请加载密钥到 ssh-agent 或点击「诊断」"
            } else {
                summary = "认证失败（需要免密密钥或加载 ssh-agent，也可点击「诊断」或「终端挂载」）"
            }
        } else if lower.contains("passphrase") {
            summary = "SSH 私钥需要口令，请先执行 ssh-add --apple-use-keychain"
        } else if lower.contains("could not resolve hostname") || lower.contains("name or service not known") {
            summary = "无法解析主机名，请检查 SSH 配置或网络"
        } else if lower.contains("connection refused") {
            summary = "服务器拒绝连接，请检查 SSH 端口和服务状态"
        } else if lower.contains("host key verification failed") {
            summary = "SSH 主机指纹校验未通过，请先在终端 ssh 连接确认"
        } else if lower.contains("kex_exchange_identification") || lower.contains("connection closed by") {
            summary = jumpLabel.map { "连接被中途关闭（常见于跳板机 \($0) 限流或需要 VPN）" }
                ?? "连接在握手阶段被关闭，请检查 VPN、防火墙或跳板机"
        } else if lower.contains("no such file or directory") {
            summary = "远端目录不存在或不可访问，请在配置中调整远端路径"
        } else if lower.contains("non-empty") {
            summary = "本地挂载目录非空"
        } else if lower.contains("reset by peer") || lower.contains("remote host has disconnected") {
            summary = "连接被远端断开，请检查 SFTP 子系统或跳板机"
        } else if exitCode == -99 || lower.contains("timed out") || lower.contains("no route to host") {
            if let jump = jumpLabel {
                summary = "连接超时（经过跳板机 \(jump)），请点击「诊断」定位卡在跳板机还是目标机"
            } else {
                summary = "连接超时，请检查网络、VPN 或服务器地址（可点击「诊断」查看详情）"
            }
        } else {
            summary = "挂载失败（错误码 \(exitCode)）"
        }

        return MountError(summary: summary, detail: rawOutput.isEmpty ? nil : rawOutput)
    }

    static func runDiagnosticCheck(
        host: SSHHostEntry,
        config: HostMountConfig,
        preferences: AppPreferences,
        backend: BackendInfo
    ) -> [DiagnosticStep] {
        var steps: [DiagnosticStep] = []

        // 1. Local backend
        if backend.isReady, let sshfsPath = backend.sshfsPath {
            steps.append(DiagnosticStep(
                id: "backend",
                title: "本机 SSHFS 运行环境",
                state: .passed,
                summary: "已就绪：\(backend.backendName)",
                detail: [sshfsPath, backend.sshfsVersion].compactMap { $0 }.joined(separator: " · "),
                hint: nil,
                actionTitle: nil,
                actionCommand: nil
            ))
        } else {
            steps.append(DiagnosticStep(
                id: "backend",
                title: "本机 SSHFS 运行环境",
                state: .failed,
                summary: backend.backendName,
                detail: backend.detailMessage,
                hint: "点击下方按钮在终端一键安装 FUSE-T 与 sshfs。",
                actionTitle: "在终端安装 FUSE-T + sshfs",
                actionCommand: backend.hasHomebrew ? fuseTInstallCommand : "\(homebrewInstallCommand) && \(fuseTInstallCommand)"
            ))
        }

        // 2. ProxyJump check (if configured)
        if let rawJump = host.proxyJump?.trimmingCharacters(in: .whitespacesAndNewlines), !rawJump.isEmpty {
            let firstHop = rawJump.split(separator: ",").first.map { String($0).trimmingCharacters(in: .whitespaces) } ?? rawJump
            let jumpResult = runSSHProbe(target: firstHop, preferences: preferences, timeout: 14)
            let jumpOutput = [jumpResult.stderr, jumpResult.stdout]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: "\n")

            if jumpResult.exitCode == 0 && jumpResult.stdout.contains("SSHFS_DECK_OK") {
                steps.append(DiagnosticStep(
                    id: "jump",
                    title: "跳板机连通与认证（\(firstHop)）",
                    state: .passed,
                    summary: "跳板机免密 SSH 正常",
                    detail: nil,
                    hint: nil,
                    actionTitle: nil,
                    actionCommand: nil
                ))
            } else {
                let err = friendlyError(exitCode: jumpResult.exitCode, rawOutput: jumpOutput, proxyJump: nil)
                steps.append(DiagnosticStep(
                    id: "jump",
                    title: "跳板机连通与认证（\(firstHop)）",
                    state: .failed,
                    summary: err.summary,
                    detail: jumpOutput.isEmpty ? "无输出（退出码 \(jumpResult.exitCode)）" : jumpOutput,
                    hint: authHint(for: jumpOutput, target: firstHop, isJump: true),
                    actionTitle: "在终端测试跳板机",
                    actionCommand: sshTestCommand(target: firstHop, preferences: preferences, verbose: true)
                ))
            }
        }

        // 3. Target host SSH check
        let targetResult = runSSHProbe(target: host.alias, preferences: preferences, timeout: host.proxyJump != nil ? 20 : 14)
        let targetOutput = [targetResult.stderr, targetResult.stdout]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")

        if targetResult.exitCode == 0 && targetResult.stdout.contains("SSHFS_DECK_OK") {
            steps.append(DiagnosticStep(
                id: "target",
                title: "目标主机 SSH 连通与认证（\(host.alias)）",
                state: .passed,
                summary: "目标主机免密 SSH 正常",
                detail: "已成功通过 BatchMode 执行远程命令，可直接尝试重新挂载。",
                hint: nil,
                actionTitle: nil,
                actionCommand: nil
            ))
        } else {
            let err = friendlyError(exitCode: targetResult.exitCode, rawOutput: targetOutput, proxyJump: host.proxyJump)
            steps.append(DiagnosticStep(
                id: "target",
                title: "目标主机 SSH 连通与认证（\(host.alias)）",
                state: .failed,
                summary: err.summary,
                detail: targetOutput.isEmpty ? "无输出（退出码 \(targetResult.exitCode)）" : targetOutput,
                hint: authHint(for: targetOutput, target: host.alias, isJump: false),
                actionTitle: "在终端交互测试 SSH",
                actionCommand: sshTestCommand(target: host.alias, preferences: preferences, verbose: true)
            ))
        }

        // 4. Local mount point check
        let fm = FileManager.default
        let mountPath = config.expandedLocalMountPath
        let activeMounts = listActiveMounts()
        if activeMounts[mountPath] != nil {
            steps.append(DiagnosticStep(
                id: "mountpoint",
                title: "本地挂载目录（\(config.compactLocalMountPath)）",
                state: .passed,
                summary: "当前已处于挂载状态",
                detail: activeMounts[mountPath],
                hint: nil,
                actionTitle: nil,
                actionCommand: nil
            ))
        } else if fm.fileExists(atPath: mountPath) {
            let files = ((try? fm.contentsOfDirectory(atPath: mountPath)) ?? []).filter { $0 != ".DS_Store" }
            if files.isEmpty {
                steps.append(DiagnosticStep(
                    id: "mountpoint",
                    title: "本地挂载目录（\(config.compactLocalMountPath)）",
                    state: .passed,
                    summary: "目录存在且为空，可正常挂载",
                    detail: nil,
                    hint: nil,
                    actionTitle: nil,
                    actionCommand: nil
                ))
            } else {
                steps.append(DiagnosticStep(
                    id: "mountpoint",
                    title: "本地挂载目录（\(config.compactLocalMountPath)）",
                    state: .warning,
                    summary: "目录非空（含 \(files.count) 项），sshfs 可能会拒绝挂载",
                    detail: files.prefix(5).joined(separator: ", "),
                    hint: "请在主机配置中更换本地挂载目录，或先清空该目录。",
                    actionTitle: nil,
                    actionCommand: nil
                ))
            }
        } else {
            steps.append(DiagnosticStep(
                id: "mountpoint",
                title: "本地挂载目录（\(config.compactLocalMountPath)）",
                state: .passed,
                summary: "尚未创建，首次挂载时会自动创建",
                detail: nil,
                hint: nil,
                actionTitle: nil,
                actionCommand: nil
            ))
        }

        return steps
    }

    private static func runSSHProbe(target: String, preferences: AppPreferences, timeout: TimeInterval) -> CommandResult {
        var args: [String] = []
        let configPath = preferences.expandedSSHConfigPath
        if FileManager.default.fileExists(atPath: configPath) {
            args.append(contentsOf: ["-F", configPath])
        }
        args.append(contentsOf: [
            "-o", "BatchMode=yes",
            "-o", "StrictHostKeyChecking=accept-new",
            "-o", "ConnectTimeout=\(max(8, Int(timeout - 4)))",
            target,
            "echo SSHFS_DECK_OK"
        ])
        return runCommand(executable: "/usr/bin/ssh", arguments: args, timeout: timeout)
    }

    private static func authHint(for output: String, target: String, isJump: Bool) -> String {
        let lower = output.lowercased()
        if lower.contains("permission denied") || lower.contains("publickey") || lower.contains("passphrase") {
            return isJump
                ? "请先将跳板机密钥加入钥匙串（ssh-add --apple-use-keychain）或确认已在 ~/.ssh/config 中正确配置 IdentityFile；也可点击下方按钮在终端手动输入密码/2FA测试。"
                : "目标机免密认证未通过。建议：1) 执行 ssh-add --apple-use-keychain 加载私钥；2) 使用 ssh-copy-id 上传公钥；3) 或直接点击「终端挂载」输入密码/2FA。"
        }
        if lower.contains("host key verification failed") {
            return "主机指纹发生变化或尚未信任。请点击下方按钮在终端手动执行 ssh，确认并更新 known_hosts。"
        }
        if lower.contains("timed out") || lower.contains("no route to host") || output.isEmpty {
            return isJump
                ? "卡在跳板机 \(target) 连接阶段。请检查 VPN 是否已开启、跳板机 IP/端口是否可达，或点击下方按钮在终端查看完整 SSH 握手日志。"
                : "连接超时。请确认本机网络/VPN 正常，或点击下方按钮在终端查看详细握手日志。"
        }
        if lower.contains("could not resolve") {
            return "DNS 无法解析该主机名，请检查 ~/.ssh/config 中的 HostName 与当前网络环境。"
        }
        return "可点击下方按钮在终端运行 ssh -v 查看完整的握手与认证过程。"
    }

    static func shellQuote(_ value: String) -> String {
        if value.isEmpty { return "''" }
        let safeChars = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_./:=@+,"))
        if value.unicodeScalars.allSatisfy({ safeChars.contains($0) }) {
            return value
        }
        return "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func runCommand(executable: String, arguments: [String], timeout: TimeInterval) -> CommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        var env = ProcessInfo.processInfo.environment
        let existingPath = env["PATH"] ?? ""
        env["PATH"] = existingPath.isEmpty ? standardPathEnv : "\(standardPathEnv):\(existingPath)"
        env["LC_ALL"] = env["LC_ALL"] ?? "en_US.UTF-8"
        process.environment = env

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        process.standardInput = FileHandle.nullDevice

        let lock = NSLock()
        var stdoutData = Data()
        var stderrData = Data()

        stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            lock.lock()
            stdoutData.append(chunk)
            lock.unlock()
        }

        stderrPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            lock.lock()
            stderrData.append(chunk)
            lock.unlock()
        }

        let finishSemaphore = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in
            finishSemaphore.signal()
        }

        do {
            try process.run()
        } catch {
            stdoutPipe.fileHandleForReading.readabilityHandler = nil
            stderrPipe.fileHandleForReading.readabilityHandler = nil
            return CommandResult(exitCode: -1, stdout: "", stderr: error.localizedDescription)
        }

        let waitResult = finishSemaphore.wait(timeout: .now() + timeout)

        if waitResult == .timedOut {
            process.terminate()
            Thread.sleep(forTimeInterval: 0.4)
            if process.isRunning {
                kill(process.processIdentifier, SIGKILL)
            }
        } else {
            // Drain any remaining buffered bytes after normal exit
            Thread.sleep(forTimeInterval: 0.05)
        }

        stdoutPipe.fileHandleForReading.readabilityHandler = nil
        stderrPipe.fileHandleForReading.readabilityHandler = nil

        lock.lock()
        let outCopy = stdoutData
        let errCopy = stderrData
        lock.unlock()

        let stdout = String(data: outCopy, encoding: .utf8) ?? ""
        let stderr = String(data: errCopy, encoding: .utf8) ?? ""

        if waitResult == .timedOut {
            let partial = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            let msg = partial.isEmpty
                ? "命令执行超时（\(Int(timeout)) 秒，无额外错误输出）"
                : "\(partial)\n（命令执行超过 \(Int(timeout)) 秒已终止）"
            return CommandResult(exitCode: -99, stdout: stdout, stderr: msg)
        }

        return CommandResult(exitCode: process.terminationStatus, stdout: stdout, stderr: stderr)
    }

    struct MountError: Error, Equatable {
        let summary: String
        let detail: String?
    }
}
