import AppKit
import SwiftUI

struct SettingsSheet: View {
    @ObservedObject var viewModel: AppViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var prefs: AppPreferences

    init(viewModel: AppViewModel) {
        self.viewModel = viewModel
        self._prefs = State(initialValue: viewModel.preferences)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("偏好设置")
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("保存") {
                    viewModel.updatePreferences(prefs)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
            .padding(16)

            Divider()

            Form {
                Section("路径设置") {
                    HStack {
                        TextField("默认挂载根目录", text: $prefs.defaultMountRoot)
                            .font(.system(.body, design: .monospaced))
                        Button("选择…") { pickMountRoot() }
                    }
                    HStack {
                        TextField("SSH 配置文件路径", text: $prefs.sshConfigPath)
                            .font(.system(.body, design: .monospaced))
                        Button("选择…") { pickSSHConfig() }
                    }
                    TextField("自定义 sshfs 路径（留空自动检测）", text: $prefs.customSSHFSPath)
                        .font(.system(.body, design: .monospaced))
                }

                Section("默认打开方式") {
                    Picker("默认终端", selection: $prefs.defaultTerminalID) {
                        ForEach(viewModel.installedTerminals) { term in
                            Text(term.name).tag(term.id)
                        }
                    }

                    Picker("默认编辑器", selection: $prefs.defaultEditorID) {
                        Text("自动（优先已安装）").tag("auto")
                        ForEach(viewModel.installedEditors) { editor in
                            Text(editor.name).tag(editor.id)
                        }
                        Divider()
                        Text("不显示快捷按钮").tag("none")
                    }

                    HStack {
                        Text(detectedAppsSummary)
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                        Spacer()
                        Button("重新扫描应用") {
                            viewModel.refreshInstalledApps()
                        }
                        .controlSize(.small)
                    }
                }

                Section("界面与通知") {
                    Toggle("显示菜单栏快捷图标", isOn: $prefs.showMenuBarExtra)
                    Toggle("意外掉线时发送系统通知", isOn: $prefs.enableNotifications)
                    Toggle("挂载成功时也发送通知", isOn: $prefs.notifyOnMountSuccess)
                        .disabled(!prefs.enableNotifications)
                    HStack {
                        Text("状态检测间隔（秒）")
                        Spacer()
                        Stepper(value: $prefs.checkIntervalSeconds, in: 2...30, step: 1) {
                            Text("\(Int(prefs.checkIntervalSeconds)) 秒")
                                .monospacedDigit()
                        }
                    }
                }

                if !viewModel.hiddenHosts.isEmpty {
                    Section("已隐藏主机（\(viewModel.hiddenHosts.count)）") {
                        ForEach(viewModel.hiddenHosts) { host in
                            HStack {
                                Text(host.alias)
                                    .font(.system(size: 12, weight: .medium))
                                Text(host.endpointDisplay)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundColor(.secondary)
                                Spacer()
                                Button("恢复显示") {
                                    viewModel.unhideHost(alias: host.alias)
                                }
                                .controlSize(.small)
                            }
                        }
                        if viewModel.hiddenHosts.count >= 2 {
                            Button("全部恢复显示") {
                                viewModel.unhideAllHosts()
                            }
                            .controlSize(.small)
                        }
                    }
                }

                Section("运行环境") {
                    LabeledContent("挂载引擎") {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(viewModel.backendInfo.isReady ? Color.green : Color.orange)
                                .frame(width: 7, height: 7)
                            Text(viewModel.backendInfo.backendName)
                        }
                    }
                    if let path = viewModel.backendInfo.sshfsPath {
                        LabeledContent("sshfs 路径") {
                            Text(path)
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundColor(.secondary)
                        }
                    }
                    if let version = viewModel.backendInfo.sshfsVersion {
                        LabeledContent("版本信息") {
                            Text(version)
                                .font(.system(size: 11.5))
                                .foregroundColor(.secondary)
                        }
                    }
                    LabeledContent("已扫描配置") {
                        Text("\(viewModel.scannedConfigFiles.count) 个文件 / \(viewModel.hosts.count) 台主机")
                            .font(.system(size: 11.5))
                            .foregroundColor(.secondary)
                    }
                    Text(viewModel.backendInfo.detailMessage)
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                    if !viewModel.backendInfo.isReady {
                        HStack(spacing: 8) {
                            Button("在终端安装 FUSE-T + sshfs") {
                                viewModel.installDependenciesInTerminal(useMacFuse: false)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)

                            Button("复制 macFUSE 安装命令") {
                                viewModel.copyToClipboard(MountEngine.macFuseInstallCommand, notice: "已复制 macFUSE 安装命令")
                            }
                            .controlSize(.small)

                            Button("重新检测") {
                                viewModel.refreshAll()
                            }
                            .controlSize(.small)
                        }
                    }
                    Text("认证提示：后台静默挂载使用 BatchMode=yes，建议执行 ssh-add --apple-use-keychain 将私钥加入系统钥匙串；需要密码/2FA 的主机可使用「诊断」或「终端挂载」。")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }

                Section("数据与文件") {
                    HStack(spacing: 8) {
                        Button("导出配置 (JSON)…") {
                            viewModel.exportConfigToFile()
                        }
                        Button("导入配置 (JSON)…") {
                            viewModel.importConfigFromFile()
                        }
                    }
                    HStack(spacing: 8) {
                        Button("在访达中显示 config.json") {
                            viewModel.revealAppConfigInFinder()
                        }
                        Button("打开 ~/.ssh/config") {
                            viewModel.openSSHConfigInEditor()
                        }
                    }
                }
            }
            .formStyle(.grouped)
        }
        .frame(width: 520, height: 610)
    }

    private var detectedAppsSummary: String {
        "已检测：\(viewModel.installedTerminals.count) 个终端，\(viewModel.installedEditors.count) 个编辑器"
    }

    private func pickMountRoot() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            prefs.defaultMountRoot = url.path
        }
    }

    private func pickSSHConfig() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.showsHiddenFiles = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            prefs.sshConfigPath = url.path
        }
    }
}

struct AddManualHostSheet: View {
    @ObservedObject var viewModel: AppViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var alias = ""
    @State private var hostName = ""
    @State private var user = ""
    @State private var port = "22"
    @State private var identityFile = ""
    @State private var remotePath = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("手动添加服务器")
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("添加") {
                    viewModel.addManualHost(
                        alias: alias,
                        hostName: hostName,
                        user: user,
                        port: Int(port.trimmingCharacters(in: .whitespaces)),
                        identityFile: identityFile,
                        remotePath: remotePath
                    )
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(alias.trimmingCharacters(in: .whitespaces).isEmpty || hostName.trimmingCharacters(in: .whitespaces).isEmpty)
                .keyboardShortcut(.defaultAction)
            }
            .padding(16)

            Divider()

            Form {
                TextField("名称 / 别名（如 dev-box）", text: $alias)
                TextField("主机地址 / IP", text: $hostName)
                TextField("用户名", text: $user)
                TextField("端口", text: $port)
                TextField("私钥路径（可选，如 ~/.ssh/id_ed25519）", text: $identityFile)
                    .font(.system(.body, design: .monospaced))
                TextField("远端目录（留空或 ~ 表示主目录）", text: $remotePath)
                    .font(.system(.body, design: .monospaced))
            }
            .formStyle(.grouped)
        }
        .frame(width: 440, height: 360)
    }
}

struct LogsSheet: View {
    @ObservedObject var viewModel: AppViewModel
    @Environment(\.dismiss) private var dismiss

    private let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("操作日志")
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                Button("清空") {
                    viewModel.logs.removeAll()
                }
                .disabled(viewModel.logs.isEmpty)
                Button("关闭") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(16)

            Divider()

            if viewModel.logs.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "text.alignleft")
                        .font(.system(size: 28, weight: .light))
                        .foregroundColor(.secondary.opacity(0.6))
                    Text("暂无日志记录")
                        .foregroundColor(.secondary)
                    Spacer()
                }
            } else {
                List(viewModel.logs) { entry in
                    HStack(alignment: .top, spacing: 8) {
                        Text(formatter.string(from: entry.timestamp))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(.secondary)
                        Circle()
                            .fill(color(for: entry.level))
                            .frame(width: 6, height: 6)
                            .padding(.top, 5)
                        if let alias = entry.hostAlias {
                            Text(alias)
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        Text(entry.message)
                            .font(.system(size: 11.5))
                            .textSelection(.enabled)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .frame(width: 560, height: 420)
    }

    private func color(for level: LogEntry.Level) -> Color {
        switch level {
        case .info: return .secondary
        case .success: return .green
        case .warning: return .orange
        case .error: return .red
        }
    }
}
