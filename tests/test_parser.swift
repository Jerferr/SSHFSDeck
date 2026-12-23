import Foundation

@main
struct TestMain {
    static func assertTrue(_ cond: Bool, _ msg: String) {
        if !cond {
            fputs("FAIL: \(msg)\n", stderr)
            exit(1)
        }
    }

    static func main() {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("sshfsdeck_test_\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let subConf = tmpDir.appendingPathComponent("sub.conf")
        try! """
        Host lab-gpu
            HostName 192.0.2.10
            User researcher
            Port 2222
            IdentityFile ~/.ssh/id_lab
        """.write(to: subConf, atomically: true, encoding: .utf8)

        let mainConf = tmpDir.appendingPathComponent("config")
        try! """
        # Global defaults
        Include \(subConf.path)

        Host prod-web web-primary
            HostName 203.0.113.10
            ProxyJump bastion
            IdentityFile "~/.ssh/prod key"

        Host dev-*
            User devops

        Host dev-api
            HostName 198.51.100.20

        Host *
            User defaultuser
            Port 22
        """.write(to: mainConf, atomically: true, encoding: .utf8)

        let parsed = SSHConfigParser.parse(configPath: mainConf.path)
        assertTrue(parsed.fileExists, "config should exist")
        assertTrue(parsed.hosts.count == 3, "expected 3 concrete hosts, got \(parsed.hosts.count): \(parsed.hosts.map(\.alias))")

        let byAlias = Dictionary(uniqueKeysWithValues: parsed.hosts.map { ($0.alias, $0) })

        let lab = byAlias["lab-gpu"]!
        assertTrue(lab.hostName == "192.0.2.10", "lab hostName")
        assertTrue(lab.user == "researcher", "lab user")
        assertTrue(lab.port == 2222, "lab port")
        assertTrue(lab.endpointDisplay == "researcher@192.0.2.10:2222", "lab endpoint: \(lab.endpointDisplay)")

        let prod = byAlias["prod-web"]!
        assertTrue(prod.otherAliases == ["web-primary"], "prod otherAliases")
        assertTrue(prod.user == "defaultuser", "prod should inherit Host * user")
        assertTrue(prod.proxyJump == "bastion", "prod proxyJump")
        assertTrue(prod.identityFiles.contains("~/.ssh/prod key"), "prod quoted identity file")

        let dev = byAlias["dev-api"]!
        assertTrue(dev.user == "devops", "dev-api should inherit dev-* user, got \(String(describing: dev.user))")
        assertTrue(dev.port == 22, "dev-api should inherit Host * port")

        // Test remote path normalization & command building
        var cfg = HostMountConfig.makeDefault(for: "lab-gpu", mountRoot: "~/Mounts")
        cfg.remotePath = "~/workspace"
        assertTrue(cfg.normalizedRemotePath == "workspace", "expected ~/workspace -> workspace, got \(cfg.normalizedRemotePath)")
        cfg.remotePath = "~"
        assertTrue(cfg.normalizedRemotePath == "", "expected ~ -> empty")
        cfg.remotePath = "/data/models"
        assertTrue(cfg.normalizedRemotePath == "/data/models", "expected absolute path preserved")

        var prefs = AppPreferences.default
        prefs.sshConfigPath = mainConf.path
        let args = MountEngine.buildMountArguments(host: lab, config: cfg, preferences: prefs, batchMode: true)
        assertTrue(args.first == "lab-gpu:/data/models", "first arg should be lab-gpu:/data/models, got \(String(describing: args.first))")
        assertTrue(args.contains("-F") && args.contains(mainConf.path), "should pass -F configPath")
        assertTrue(args.contains(where: { $0.contains("volname=lab-gpu") }), "should contain volname")
        assertTrue(args.contains(where: { $0.contains("BatchMode=yes") }), "should contain BatchMode=yes")
        assertTrue(args.contains(where: { $0.contains("defer_permissions") }), "should contain defer_permissions")

        // Verify backend detection returns consistent state on any machine (including CI without FUSE)
        let backend = MountEngine.detectBackend(customSSHFSPath: "")
        assertTrue(!backend.backendName.isEmpty, "backendName should not be empty")
        assertTrue(backend.isReady == (backend.sshfsPath != nil), "isReady should match sshfsPath presence")

        // Verify v1.0 JSON backward compatibility (missing v1.1 fields)
        let legacyHostJSON = """
        {
          "alias": "legacy-box",
          "localMountPath": "/tmp/legacy-box",
          "remotePath": "",
          "volumeName": "legacy-box",
          "autoReconnect": true,
          "deferPermissions": true,
          "autoCache": true,
          "followSymlinks": false,
          "compression": false,
          "extraOptions": "",
          "isPinned": false,
          "autoMountOnLaunch": false,
          "isManual": false
        }
        """.data(using: .utf8)!
        let decodedHost = try! JSONDecoder().decode(HostMountConfig.self, from: legacyHostJSON)
        assertTrue(!decodedHost.isHidden, "legacy host should default isHidden=false")
        assertTrue(decodedHost.trimmedGroupName == nil, "legacy host should default groupName=nil")

        let legacyPrefsJSON = """
        {
          "defaultMountRoot": "~/Mounts",
          "sshConfigPath": "~/.ssh/config",
          "customSSHFSPath": "",
          "showMenuBarExtra": true,
          "checkIntervalSeconds": 4.0
        }
        """.data(using: .utf8)!
        let decodedPrefs = try! JSONDecoder().decode(AppPreferences.self, from: legacyPrefsJSON)
        assertTrue(decodedPrefs.defaultTerminalID == "terminal", "legacy prefs defaultTerminalID")
        assertTrue(decodedPrefs.defaultEditorID == "auto", "legacy prefs defaultEditorID")
        assertTrue(decodedPrefs.enableNotifications, "legacy prefs enableNotifications")
        assertTrue(!decodedPrefs.notifyOnMountSuccess, "legacy prefs notifyOnMountSuccess")

        // Verify ExportedConfig JSON round-trip
        var sampleCfg = HostMountConfig.makeDefault(for: "lab-gpu", mountRoot: "~/Mounts")
        sampleCfg.groupName = "实验室"
        sampleCfg.isHidden = true
        let exportPayload = ExportedConfig(preferences: decodedPrefs, hostConfigs: ["lab-gpu": sampleCfg])
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let roundTrip = try! dec.decode(ExportedConfig.self, from: enc.encode(exportPayload))
        assertTrue(roundTrip.hostConfigs["lab-gpu"]?.trimmedGroupName == "实验室", "round-trip groupName")
        assertTrue(roundTrip.hostConfigs["lab-gpu"]?.isHidden == true, "round-trip isHidden")

        // Verify pure-lexical MountPath normalization (zero filesystem stat calls)
        assertTrue(MountPath.normalize("/a/b/../c/./d/") == "/a/c/d", "MountPath normalize complex path")
        assertTrue(MountPath.normalize("///") == "/", "MountPath normalize root")
        assertTrue(MountPath.normalize("~/Mounts/demo/") == NSHomeDirectory() + "/Mounts/demo", "MountPath expand tilde")
        assertTrue(MountPath.compact(NSHomeDirectory() + "/Mounts/demo") == "~/Mounts/demo", "MountPath compact home")
        assertTrue(MountPath.compact("/tmp/demo") == "/tmp/demo", "MountPath compact non-home")

        // Verify non-blocking getfsstat mount reader returns root mount
        let activeMounts = MountEngine.listActiveMounts()
        assertTrue(activeMounts["/"] != nil, "getfsstat should include root mount /")

        // Verify MountStatus degraded semantics
        let degraded = MountStatus.degraded(source: "fuse-t:/demo", reason: "offline")
        assertTrue(!degraded.isMounted, "degraded should not report healthy mounted")
        assertTrue(degraded.isDegraded, "degraded should report isDegraded")
        assertTrue(degraded.isMountedInKernel, "degraded should still report isMountedInKernel")
        assertTrue(degraded.statusLabel == "已掉线", "degraded label should be 已掉线")

        // Verify probeSSHBanner cleanly fails fast on closed port
        let unreachable = MountEngine.probeSSHBanner(host: "127.0.0.1", port: 59999, timeout: 1.0)
        assertTrue(!unreachable, "probeSSHBanner should return false on closed port")

        // Verify friendly error mapping
        let permErr = MountEngine.friendlyError(exitCode: 1, rawOutput: "Permission denied (publickey).")
        assertTrue(permErr.summary.contains("认证失败"), "friendly auth error")
        let timeoutErr = MountEngine.friendlyError(exitCode: -99, rawOutput: "")
        assertTrue(timeoutErr.summary.contains("超时"), "friendly timeout error")

        print("ALL TESTS PASSED (\(parsed.hosts.count) hosts parsed, backend=\(backend.backendName), sshfs=\(backend.sshfsPath ?? "nil"), mounts=\(activeMounts.count))")
    }
}
