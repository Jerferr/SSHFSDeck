import SwiftUI

struct ContentView: View {
    @ObservedObject var viewModel: AppViewModel
    @State private var expandedErrorHost: String?

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                headerBar
                Divider().opacity(0.6)
                if !viewModel.backendInfo.isReady && viewModel.backendInfo.backendName != "检测中..." {
                    missingBackendBanner
                    Divider().opacity(0.6)
                }
                toolbarBar
                hostListArea
                Divider().opacity(0.6)
                footerBar
            }
            .background(Color(nsColor: .windowBackgroundColor))

            if let toast = viewModel.toastMessage {
                toastBanner(toast)
                    .padding(.bottom, 44)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.86), value: viewModel.toastMessage)
        .frame(minWidth: 700, minHeight: 480)
        .sheet(item: $viewModel.editingHost) { host in
            HostConfigSheet(viewModel: viewModel, host: host)
        }
        .sheet(item: $viewModel.diagnosingHost) { host in
            DiagnosticsSheet(viewModel: viewModel, host: host)
        }
        .sheet(isPresented: $viewModel.showSettings) {
            SettingsSheet(viewModel: viewModel)
        }
        .sheet(isPresented: $viewModel.showAddManualHost) {
            AddManualHostSheet(viewModel: viewModel)
        }
        .sheet(isPresented: $viewModel.showLogs) {
            LogsSheet(viewModel: viewModel)
        }
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color(red: 0.14, green: 0.38, blue: 0.92), Color(red: 0.08, green: 0.68, blue: 0.72)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 34, height: 34)
                Image(systemName: "externaldrive.connected.to.line.below")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.white)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text("SSHFS Deck")
                        .font(.system(size: 16, weight: .semibold))
                    backendBadge
                }
                Text(subtitleText)
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            if viewModel.activeMountCount >= 2 {
                Button {
                    viewModel.unmountAll()
                } label: {
                    Label("全部卸载", systemImage: "eject")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            Button {
                viewModel.refreshAll()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12.5, weight: .medium))
            }
            .buttonStyle(.borderless)
            .help("重新读取 ~/.ssh/config 并刷新挂载状态")
            .frame(width: 28, height: 28)
            .background(Color.primary.opacity(0.05))
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

            Button {
                viewModel.showAddManualHost = true
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 13, weight: .medium))
            }
            .buttonStyle(.borderless)
            .help("手动添加服务器")
            .frame(width: 28, height: 28)
            .background(Color.primary.opacity(0.05))
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

            Button {
                viewModel.showSettings = true
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 12.5, weight: .medium))
            }
            .buttonStyle(.borderless)
            .help("偏好设置与环境检测")
            .frame(width: 28, height: 28)
            .background(Color.primary.opacity(0.05))
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 13)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.45))
    }

    private var backendBadge: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(viewModel.backendInfo.isReady ? Color.green : Color.orange)
                .frame(width: 6, height: 6)
            Text(viewModel.backendInfo.backendName)
                .font(.system(size: 10.5, weight: .medium))
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .background(
            Capsule()
                .fill(viewModel.backendInfo.isReady ? Color.green.opacity(0.12) : Color.orange.opacity(0.15))
        )
        .foregroundColor(viewModel.backendInfo.isReady ? .green : .orange)
        .help(viewModel.backendInfo.detailMessage)
    }

    private var subtitleText: String {
        if !viewModel.sshConfigExists {
            return "未找到 \(viewModel.preferences.sshConfigPath)，可点击 + 手动添加"
        }
        if viewModel.hosts.isEmpty {
            return "已读取 \(viewModel.preferences.sshConfigPath)（暂无主机条目）"
        }
        return "自动同步 \(viewModel.preferences.sshConfigPath) · 首次点击自动创建挂载目录"
    }

    private var missingBackendBanner: some View {
        let installCmd = viewModel.backendInfo.hasHomebrew
            ? MountEngine.fuseTInstallCommand
            : "\(MountEngine.homebrewInstallCommand) && \(MountEngine.fuseTInstallCommand)"
        return HStack(spacing: 12) {
            Image(systemName: "wrench.and.screwdriver.fill")
                .font(.system(size: 16))
                .foregroundColor(.orange)

            VStack(alignment: .leading, spacing: 2) {
                Text("尚未检测到 sshfs 运行环境")
                    .font(.system(size: 12.5, weight: .semibold))
                Text(viewModel.backendInfo.detailMessage)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .lineLimit(2)
            }

            Spacer()

            Button("复制命令") {
                viewModel.copyToClipboard(installCmd, notice: "已复制安装命令")
            }
            .controlSize(.small)

            Button("重新检测") {
                viewModel.refreshAll()
            }
            .controlSize(.small)

            Button("在终端安装 FUSE-T") {
                viewModel.installDependenciesInTerminal(useMacFuse: false)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(Color.orange.opacity(0.09))
    }

    private var toolbarBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(.secondary)
                    .font(.system(size: 12))
                TextField("搜索别名、主机、用户或路径…", text: $viewModel.searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                if !viewModel.searchText.isEmpty {
                    Button {
                        viewModel.searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(.secondary)
                            .font(.system(size: 12))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.primary.opacity(0.05))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            Picker("", selection: $viewModel.selectedFilter) {
                ForEach(HostFilter.allCases) { filter in
                    Text(filter.rawValue).tag(filter)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 190)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var hostListArea: some View {
        if viewModel.filteredHosts.isEmpty {
            emptyStateView
        } else {
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(viewModel.filteredHosts) { host in
                        HostRowView(
                            host: host,
                            displayName: viewModel.displayTitle(for: host),
                            config: viewModel.effectiveConfig(for: host.alias),
                            isConfigured: viewModel.isConfigured(host.alias),
                            status: viewModel.mountStatuses[host.alias] ?? .unmounted,
                            isErrorExpanded: expandedErrorHost == host.alias,
                            preferredEditor: viewModel.preferredEditor,
                            preferredTerminalName: viewModel.preferredTerminal?.name ?? "终端",
                            installedEditors: viewModel.installedEditors,
                            existingGroups: viewModel.existingGroupNames,
                            isStale: viewModel.staleAliases.contains(host.alias),
                            onToggleMount: { viewModel.toggleMount(host: host) },
                            onReconnect: { viewModel.reconnect(host: host) },
                            onForceUnmount: { viewModel.unmount(host: host, force: true) },
                            onTogglePin: { viewModel.togglePin(host: host) },
                            onEdit: { viewModel.editingHost = host },
                            onDiagnose: { viewModel.diagnosingHost = host },
                            onOpenFinder: { viewModel.openInFinder(host: host) },
                            onOpenTerminal: {
                                viewModel.openInTerminal(path: viewModel.effectiveConfig(for: host.alias).expandedLocalMountPath)
                            },
                            onOpenEditor: { editor in
                                viewModel.openInEditor(host: host, editor: editor)
                            },
                            onSetGroup: { group in
                                viewModel.setGroup(for: host, groupName: group)
                            },
                            onHideToggle: {
                                if viewModel.hostConfigs[host.alias]?.isHidden == true {
                                    viewModel.unhideHost(alias: host.alias)
                                } else {
                                    viewModel.hideHost(host)
                                }
                            },
                            onMountInTerminal: { viewModel.mountInteractivelyInTerminal(host: host) },
                            onCopyPath: { viewModel.copyMountPath(host: host) },
                            onToggleErrorDetail: {
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    expandedErrorHost = (expandedErrorHost == host.alias) ? nil : host.alias
                                }
                            },
                            onDismissError: { viewModel.clearError(for: host.alias) }
                        )
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 6)
            }
        }
    }

    private var emptyStateView: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: viewModel.selectedFilter == .mounted ? "externaldrive.badge.minus" : "server.rack")
                .font(.system(size: 36, weight: .light))
                .foregroundColor(.secondary.opacity(0.6))
            Text(emptyTitle)
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(.primary.opacity(0.85))
            Text(emptySubtitle)
                .font(.system(size: 12))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 340)

            HStack(spacing: 10) {
                if viewModel.selectedFilter != .all || !viewModel.searchText.isEmpty {
                    Button("显示全部主机") {
                        viewModel.selectedFilter = .all
                        viewModel.searchText = ""
                    }
                    .buttonStyle(.bordered)
                } else {
                    Button("编辑 ~/.ssh/config") {
                        viewModel.openSSHConfigInEditor()
                    }
                    .buttonStyle(.bordered)
                    Button("手动添加服务器") {
                        viewModel.showAddManualHost = true
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(.top, 4)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyTitle: String {
        if !viewModel.searchText.isEmpty {
            return "没有匹配的服务器"
        }
        switch viewModel.selectedFilter {
        case .mounted: return "当前没有已挂载的目录"
        case .pinned: return "还没有收藏的常用服务器"
        case .all: return "未读取到 SSH 主机"
        }
    }

    private var emptySubtitle: String {
        if !viewModel.searchText.isEmpty {
            return "请尝试其他关键词，或清空搜索框。"
        }
        switch viewModel.selectedFilter {
        case .mounted: return "切回「全部」点击任意服务器旁的「挂载」即可一键连接。"
        case .pinned: return "点击主机左侧的星标即可将其置顶为常用。"
        case .all: return "请在 ~/.ssh/config 中添加 Host 条目后点击刷新，或直接手动添加服务器。"
        }
    }

    private var footerBar: some View {
        HStack(spacing: 14) {
            HStack(spacing: 6) {
                Circle()
                    .fill(viewModel.degradedCount > 0 ? Color.orange : (viewModel.mountedCount > 0 ? Color.green : Color.secondary.opacity(0.45)))
                    .frame(width: 7, height: 7)
                Text("在线 \(viewModel.mountedCount) / \(viewModel.visibleHosts.count)")
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
                if viewModel.degradedCount > 0 {
                    Text("· 掉线 \(viewModel.degradedCount)")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(.orange)
                }
            }

            if !viewModel.hiddenHosts.isEmpty {
                Button {
                    viewModel.showSettings = true
                } label: {
                    Text("已隐藏 \(viewModel.hiddenHosts.count)")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary.opacity(0.85))
                }
                .buttonStyle(.plain)
                .help("在偏好设置中恢复已隐藏的主机")
            }

            Text("·")
                .foregroundColor(.secondary.opacity(0.5))

            Text("默认目录：\(viewModel.preferences.defaultMountRoot)")
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundColor(.secondary)
                .lineLimit(1)

            Spacer()

            Button {
                viewModel.showLogs = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "list.bullet.rectangle")
                        .font(.system(size: 11))
                    Text("日志")
                        .font(.system(size: 11.5))
                }
                .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)

            Button {
                viewModel.openSSHConfigInEditor()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "doc.text")
                        .font(.system(size: 11))
                    Text("SSH 配置")
                        .font(.system(size: 11.5))
                }
                .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.35))
    }

    private func toastBanner(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .medium))
            .foregroundColor(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(
                Capsule()
                    .fill(Color.black.opacity(0.82))
            )
            .shadow(color: .black.opacity(0.2), radius: 8, y: 4)
    }
}

private struct HostRowView: View {
    let host: SSHHostEntry
    let displayName: String
    let config: HostMountConfig
    let isConfigured: Bool
    let status: MountStatus
    let isErrorExpanded: Bool
    let preferredEditor: ExternalAppOption?
    let preferredTerminalName: String
    let installedEditors: [ExternalAppOption]
    let existingGroups: [String]
    let isStale: Bool
    let onToggleMount: () -> Void
    let onReconnect: () -> Void
    let onForceUnmount: () -> Void
    let onTogglePin: () -> Void
    let onEdit: () -> Void
    let onDiagnose: () -> Void
    let onOpenFinder: () -> Void
    let onOpenTerminal: () -> Void
    let onOpenEditor: (ExternalAppOption?) -> Void
    let onSetGroup: (String?) -> Void
    let onHideToggle: () -> Void
    let onMountInTerminal: () -> Void
    let onCopyPath: () -> Void
    let onToggleErrorDetail: () -> Void
    let onDismissError: () -> Void

    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                // Status indicator dot
                statusIndicator

                // Main info
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(displayName)
                            .font(.system(size: 13.5, weight: .semibold))
                            .lineLimit(1)

                        if host.isManual {
                            badge("手动", tint: .purple)
                        } else if !isConfigured && !status.isMounted {
                            badge("首次自动配置", tint: .blue)
                        }

                        if let group = config.trimmedGroupName {
                            badge(group, tint: .teal)
                        }

                        if let jump = host.proxyJump, !jump.isEmpty {
                            badge("跳板: \(jump)", tint: .secondary)
                        }
                    }

                    HStack(spacing: 6) {
                        Text(host.endpointDisplay)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundColor(.secondary)
                            .lineLimit(1)

                        Text("→")
                            .font(.system(size: 10.5))
                            .foregroundColor(.secondary.opacity(0.6))

                        Text(config.compactLocalMountPath)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundColor(status.isDegraded ? .orange : (status.isMounted ? .green : .secondary))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }

                Spacer(minLength: 8)

                // Quick actions
                HStack(spacing: 6) {
                    if status.isMounted {
                        iconAction(systemName: "folder", help: "在访达中打开", action: onOpenFinder)
                        iconAction(systemName: "terminal", help: "用 \(preferredTerminalName) 打开", action: onOpenTerminal)
                        if let editor = preferredEditor {
                            iconAction(systemName: "chevron.left.forwardslash.chevron.right", help: "用 \(editor.name) 打开", action: {
                                onOpenEditor(editor)
                            })
                        }
                        iconAction(systemName: "doc.on.doc", help: "复制挂载路径", action: onCopyPath)
                    }

                    Button {
                        onTogglePin()
                    } label: {
                        Image(systemName: config.isPinned ? "star.fill" : "star")
                            .font(.system(size: 11.5))
                            .foregroundColor(config.isPinned ? .yellow : .secondary.opacity(isHovered ? 0.8 : 0.35))
                    }
                    .buttonStyle(.borderless)
                    .frame(width: 24, height: 24)
                    .help(config.isPinned ? "取消常用置顶" : "置顶为常用")

                    mountActionButton

                    Menu {
                        Button("挂载配置…", action: onEdit)
                        Button("连接诊断与认证向导…", action: onDiagnose)
                        Button("在终端交互式挂载", action: onMountInTerminal)
                        Button("复制本地路径", action: onCopyPath)

                        if !existingGroups.isEmpty {
                            Menu("场景组") {
                                ForEach(existingGroups, id: \.self) { group in
                                    Button {
                                        onSetGroup(group)
                                    } label: {
                                        if config.trimmedGroupName == group {
                                            Label(group, systemImage: "checkmark")
                                        } else {
                                            Text(group)
                                        }
                                    }
                                }
                                if config.trimmedGroupName != nil {
                                    Divider()
                                    Button("移出场景组") {
                                        onSetGroup(nil)
                                    }
                                }
                            }
                        }

                        if status.isDegraded {
                            Divider()
                            Button("强制卸载并重新挂载", action: onReconnect)
                            Button("强制卸载", role: .destructive, action: onForceUnmount)
                        } else if status.isMounted {
                            Divider()
                            Button("在访达中打开", action: onOpenFinder)
                            Button("用 \(preferredTerminalName) 打开", action: onOpenTerminal)
                            if !installedEditors.isEmpty {
                                Menu("用编辑器打开") {
                                    ForEach(installedEditors) { editor in
                                        Button(editor.name) {
                                            onOpenEditor(editor)
                                        }
                                    }
                                }
                            }
                            Button("重新挂载", action: onReconnect)
                            Button("强制卸载", role: .destructive, action: onForceUnmount)
                        } else {
                            Divider()
                            Button(config.isHidden ? "取消隐藏" : "隐藏此主机", action: onHideToggle)
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.secondary)
                            .frame(width: 24, height: 26)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .frame(width: 24)
                    .help("更多操作与配置")
                }
            }

            if case .degraded(_, let reason) = status {
                degradedBanner(reason: reason)
            } else if case .error(let message, let detail) = status {
                errorBanner(message: message, detail: detail)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(rowBackground)
        .overlay(rowBorder)
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .onHover { hovering in
            isHovered = hovering
        }
    }

    @ViewBuilder
    private var statusIndicator: some View {
        switch status {
        case .mounted:
            ZStack {
                Circle()
                    .fill(Color.green.opacity(0.22))
                    .frame(width: 16, height: 16)
                Circle()
                    .fill(Color.green)
                    .frame(width: 8, height: 8)
            }
            .frame(width: 18, height: 18)
        case .degraded:
            ZStack {
                Circle()
                    .fill(Color.orange.opacity(0.24))
                    .frame(width: 16, height: 16)
                Circle()
                    .fill(Color.orange)
                    .frame(width: 8, height: 8)
            }
            .frame(width: 18, height: 18)
        case .mounting, .unmounting:
            ProgressView()
                .controlSize(.small)
                .scaleEffect(0.75)
                .frame(width: 18, height: 18)
        case .error:
            Circle()
                .fill(Color.red)
                .frame(width: 8, height: 8)
                .frame(width: 18, height: 18)
        case .unmounted:
            Circle()
                .fill(Color.secondary.opacity(0.32))
                .frame(width: 8, height: 8)
                .frame(width: 18, height: 18)
        }
    }

    @ViewBuilder
    private var mountActionButton: some View {
        if status.isBusy {
            Button {} label: {
                Text(status.statusLabel)
                    .font(.system(size: 12, weight: .medium))
                    .frame(minWidth: 58)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(true)
        } else if status.isDegraded {
            Button(action: onReconnect) {
                Text("重连")
                    .font(.system(size: 12, weight: .medium))
                    .frame(minWidth: 46)
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
            .controlSize(.small)
        } else if status.isMounted {
            Button(action: onToggleMount) {
                Text("卸载")
                    .font(.system(size: 12, weight: .medium))
                    .frame(minWidth: 46)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        } else {
            Button(action: onToggleMount) {
                Text("挂载")
                    .font(.system(size: 12, weight: .medium))
                    .frame(minWidth: 46)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
    }

    private func iconAction(systemName: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 11.5))
                .foregroundColor(.secondary)
                .frame(width: 26, height: 24)
                .background(Color.primary.opacity(0.05))
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.borderless)
        .help(help)
    }

    private func badge(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(Capsule().fill(tint.opacity(0.12)))
            .foregroundColor(tint == .secondary ? .secondary : tint)
            .lineLimit(1)
    }

    private var errorShowsForceUnmount: Bool {
        if case .error(let msg, _) = status {
            return msg.contains("卸载") || msg.contains("失效") || msg.contains("占用") || msg.contains("卡死")
        }
        return false
    }

    private func errorBanner(message: String, detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundColor(.red)
                Text(message)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(.red)
                    .lineLimit(2)
                Spacer()
                if isStale || errorShowsForceUnmount {
                    Button("强制卸载") {
                        onForceUnmount()
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.red)
                    .buttonStyle(.link)
                }

                Button("诊断") {
                    onDiagnose()
                }
                .font(.system(size: 11, weight: .semibold))
                .buttonStyle(.link)

                Button("终端挂载") {
                    onMountInTerminal()
                }
                .font(.system(size: 11))
                .buttonStyle(.link)

                if detail != nil {
                    Button(isErrorExpanded ? "收起" : "详情") {
                        onToggleErrorDetail()
                    }
                    .font(.system(size: 11))
                    .buttonStyle(.link)
                }

                Button {
                    onDismissError()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
            }

            if isErrorExpanded, let detail {
                Text(detail)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundColor(.secondary)
                    .textSelection(.enabled)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.black.opacity(0.05))
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.red.opacity(0.07))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func degradedBanner(reason: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 11.5))
                .foregroundColor(.orange)
            Text("已掉线：\(reason)（为避免访达卡死，已暂停快捷打开）")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(.orange)
                .lineLimit(2)
            Spacer()
            Button("强制卸载") {
                onForceUnmount()
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(.orange)
            .buttonStyle(.link)
            Button("诊断") {
                onDiagnose()
            }
            .font(.system(size: 11))
            .buttonStyle(.link)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.orange.opacity(0.09))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var rowBackground: some View {
        Group {
            if status.isDegraded {
                Color.orange.opacity(isHovered ? 0.08 : 0.05)
            } else if status.isMounted {
                Color.green.opacity(isHovered ? 0.08 : 0.05)
            } else {
                Color(nsColor: .controlBackgroundColor).opacity(isHovered ? 0.92 : 0.72)
            }
        }
    }

    private var rowBorder: some View {
        RoundedRectangle(cornerRadius: 11, style: .continuous)
            .stroke(
                status.isDegraded ? Color.orange.opacity(0.32) : (status.isMounted ? Color.green.opacity(0.28) : Color.primary.opacity(isHovered ? 0.14 : 0.08)),
                lineWidth: 1
            )
    }
}
