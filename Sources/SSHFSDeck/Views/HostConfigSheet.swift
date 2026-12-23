import AppKit
import SwiftUI

struct HostConfigSheet: View {
    @ObservedObject var viewModel: AppViewModel
    let host: SSHHostEntry
    @Environment(\.dismiss) private var dismiss

    @State private var config: HostMountConfig
    @State private var showDeleteConfirm = false

    init(viewModel: AppViewModel, host: SSHHostEntry) {
        self.viewModel = viewModel
        self.host = host
        self._config = State(initialValue: viewModel.effectiveConfig(for: host.alias))
    }

    private var commandPreview: String {
        MountEngine.previewCommand(
            sshfsPath: viewModel.backendInfo.sshfsPath ?? "/usr/local/bin/sshfs",
            host: host,
            config: config,
            preferences: viewModel.preferences,
            batchMode: false
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(host.alias) 挂载配置")
                        .font(.system(size: 15, weight: .semibold))
                    Text(host.endpointDisplay)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundColor(.secondary)
                }
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("保存") {
                    viewModel.saveHostConfig(config)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
            .padding(16)

            Divider()

            Form {
                Section("基础路径") {
                    TextField("显示名称（可选）", text: Binding(
                        get: { config.displayName ?? "" },
                        set: { config.displayName = $0.isEmpty ? nil : $0 }
                    ))

                    VStack(alignment: .leading, spacing: 6) {
                        TextField("场景组（可选，如 实验室 / 工作）", text: Binding(
                            get: { config.groupName ?? "" },
                            set: { config.groupName = $0.isEmpty ? nil : $0 }
                        ))
                        if !viewModel.existingGroupNames.isEmpty {
                            HStack(spacing: 5) {
                                ForEach(viewModel.existingGroupNames.prefix(5), id: \.self) { g in
                                    Button(g) {
                                        config.groupName = g
                                    }
                                    .font(.system(size: 10.5))
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                                }
                            }
                        }
                    }

                    TextField("远端目录（留空或 ~ 表示主目录）", text: $config.remotePath)
                        .font(.system(.body, design: .monospaced))

                    HStack {
                        TextField("本地挂载路径", text: $config.localMountPath)
                            .font(.system(.body, design: .monospaced))
                        Button("选择…") {
                            pickLocalDirectory()
                        }
                    }

                    TextField("访达卷标名 (volname)", text: $config.volumeName)
                }

                if config.isManual {
                    Section("连接参数") {
                        TextField("主机地址 / IP", text: Binding(
                            get: { config.manualHostName ?? "" },
                            set: { config.manualHostName = $0 }
                        ))
                        TextField("用户名", text: Binding(
                            get: { config.manualUser ?? "" },
                            set: { config.manualUser = $0 }
                        ))
                        TextField("端口（默认 22）", text: Binding(
                            get: { config.manualPort.map(String.init) ?? "" },
                            set: { config.manualPort = Int($0.trimmingCharacters(in: .whitespaces)) }
                        ))
                        TextField("私钥路径（可选）", text: Binding(
                            get: { config.manualIdentityFile ?? "" },
                            set: { config.manualIdentityFile = $0 }
                        ))
                    }
                }

                Section("挂载选项") {
                    Toggle("断线自动重连 (reconnect)", isOn: $config.autoReconnect)
                    Toggle("延迟权限检查 (defer_permissions)", isOn: $config.deferPermissions)
                    Toggle("启用属性缓存 (auto_cache)", isOn: $config.autoCache)
                    Toggle("跟随符号链接 (follow_symlinks)", isOn: $config.followSymlinks)
                    Toggle("启用 SSH 压缩 (-C)", isOn: $config.compression)
                    Toggle("启动应用时自动挂载", isOn: $config.autoMountOnLaunch)
                    Toggle("置顶为常用主机", isOn: $config.isPinned)
                    Toggle("在主列表隐藏此主机", isOn: $config.isHidden)

                    TextField("额外 -o 参数（逗号分隔，可选）", text: $config.extraOptions)
                        .font(.system(.body, design: .monospaced))
                }

                Section("命令预览") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(commandPreview)
                            .font(.system(size: 11, design: .monospaced))
                            .textSelection(.enabled)
                            .foregroundColor(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        HStack {
                            Button("复制命令") {
                                viewModel.copyToClipboard(commandPreview, notice: "已复制挂载命令")
                            }
                            .controlSize(.small)
                            Button("在终端中运行") {
                                viewModel.saveHostConfig(config)
                                viewModel.mountInteractivelyInTerminal(host: host)
                                dismiss()
                            }
                            .controlSize(.small)
                        }
                    }
                }
            }
            .formStyle(.grouped)

            Divider()

            HStack {
                if config.isManual {
                    Button("删除此主机", role: .destructive) {
                        showDeleteConfirm = true
                    }
                } else if viewModel.isConfigured(host.alias) {
                    Button("恢复默认配置") {
                        viewModel.resetHostConfig(for: host.alias)
                        dismiss()
                    }
                }
                Spacer()
                if viewModel.mountStatuses[host.alias]?.isMounted == true {
                    Button("强制卸载", role: .destructive) {
                        viewModel.unmount(host: host, force: true)
                        dismiss()
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .frame(width: 520, height: 590)
        .confirmationDialog("确定删除手动主机「\(host.alias)」？", isPresented: $showDeleteConfirm) {
            Button("删除", role: .destructive) {
                viewModel.deleteManualHost(alias: host.alias)
                dismiss()
            }
            Button("取消", role: .cancel) {}
        }
    }

    private func pickLocalDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "选择挂载目录"
        if panel.runModal() == .OK, let url = panel.url {
            config.localMountPath = url.path
        }
    }
}
