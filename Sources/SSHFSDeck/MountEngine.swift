import Foundation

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
        let result = runCommand(executable: "/sbin/mount", arguments: [], timeout: 5)
        guard result.exitCode == 0 else { return [:] }

        var mounts: [String: String] = [:]
        for line in result.stdout.components(separatedBy: .newlines) {
            guard let onRange = line.range(of: " on "),
                  let parenRange = line.range(of: " (", options: .backwards),
                  parenRange.lowerBound > onRange.upperBound else {
                continue
            }
            let source = String(line[..<onRange.lowerBound]).trimmingCharacters(in: .whitespaces)
            let mountPoint = String(line[onRange.upperBound..<parenRange.lowerBound])
            let stdPath = URL(fileURLWithPath: mountPoint).standardizedFileURL.path
            mounts[stdPath] = source
        }
        return mounts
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
        options.append("ServerAliveInterval=15")
        options.append("ServerAliveCountMax=3")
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

        do {
            try fm.createDirectory(atPath: mountPath, withIntermediateDirectories: true)
        } catch {
            return .failure(MountError(
                summary: "无法创建本地挂载目录",
                detail: "\(mountPath)\n\(error.localizedDescription)"
            ))
        }

        if listActiveMounts()[mountPath] != nil {
            return .success(())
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

        let combined = [result.stderr, result.stdout]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")

        return .failure(friendlyError(exitCode: result.exitCode, rawOutput: combined, proxyJump: host.proxyJump))
    }

    static func unmount(mountPath: String, force: Bool = false) -> Result<Void, MountError> {
        let stdPath = URL(fileURLWithPath: (mountPath as NSString).expandingTildeInPath).standardizedFileURL.path

        if !force {
            let r1 = runCommand(executable: "/sbin/umount", arguments: [stdPath], timeout: 10)
            if r1.exitCode == 0 || listActiveMounts()[stdPath] == nil {
                return .success(())
            }
            let r2 = runCommand(executable: "/usr/sbin/diskutil", arguments: ["unmount", stdPath], timeout: 10)
            if r2.exitCode == 0 || listActiveMounts()[stdPath] == nil {
                return .success(())
            }
            let detail = [r2.stderr, r1.stderr].filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.joined(separator: "\n")
            return .failure(MountError(
                summary: detail.localizedCaseInsensitiveContains("busy") ? "目录正被占用，请关闭相关窗口后重试或使用强制卸载" : "卸载失败",
                detail: detail.isEmpty ? "exit code \(r2.exitCode)" : detail
            ))
        } else {
            let r1 = runCommand(executable: "/usr/sbin/diskutil", arguments: ["unmount", "force", stdPath], timeout: 10)
            if r1.exitCode == 0 || listActiveMounts()[stdPath] == nil {
                return .success(())
            }
            let r2 = runCommand(executable: "/sbin/umount", arguments: ["-f", stdPath], timeout: 10)
            if r2.exitCode == 0 || listActiveMounts()[stdPath] == nil {
                return .success(())
            }
            let detail = [r2.stderr, r1.stderr].filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.joined(separator: "\n")
            return .failure(MountError(
                summary: "强制卸载失败",
                detail: detail.isEmpty ? "exit code \(r2.exitCode)" : detail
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
