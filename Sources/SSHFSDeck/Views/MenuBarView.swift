import AppKit
import SwiftUI

struct MenuBarView: View {
    @ObservedObject var viewModel: AppViewModel
    let openMainWindow: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("SSHFS Deck")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Text("在线 \(viewModel.mountedCount)")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                if viewModel.degradedCount > 0 {
                    Text("· 掉线 \(viewModel.degradedCount)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.orange)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)

            if !viewModel.pinnedHosts.isEmpty || !viewModel.sceneGroups.isEmpty {
                sceneQuickBar
            }

            Divider()

            if viewModel.menuBarHosts.isEmpty {
                Text("暂无 SSH 主机配置")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
            } else {
                ScrollView {
                    VStack(spacing: 3) {
                        ForEach(viewModel.menuBarHosts.prefix(15)) { host in
                            let status = viewModel.mountStatuses[host.alias] ?? .unmounted
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(dotColor(for: status))
                                    .frame(width: 7, height: 7)

                                VStack(alignment: .leading, spacing: 1) {
                                    HStack(spacing: 4) {
                                        Text(viewModel.displayTitle(for: host))
                                            .font(.system(size: 12, weight: .medium))
                                            .lineLimit(1)
                                        if let group = viewModel.hostConfigs[host.alias]?.trimmedGroupName {
                                            Text(group)
                                                .font(.system(size: 9))
                                                .padding(.horizontal, 4)
                                                .padding(.vertical, 0.5)
                                                .background(Capsule().fill(Color.teal.opacity(0.14)))
                                                .foregroundColor(.teal)
                                        }
                                    }
                                    Text(status.isDegraded ? "已掉线 · 挂载点残留" : (status.isMounted ? viewModel.effectiveConfig(for: host.alias).compactLocalMountPath : host.endpointDisplay))
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundColor(status.isDegraded ? .orange : .secondary)
                                        .lineLimit(1)
                                }

                                Spacer()

                                if status.isDegraded {
                                    Button {
                                        viewModel.reconnect(host: host)
                                    } label: {
                                        Text("重连")
                                            .font(.system(size: 11, weight: .medium))
                                            .frame(width: 34)
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(.orange)
                                    .controlSize(.mini)

                                    Button {
                                        viewModel.unmount(host: host, force: true)
                                    } label: {
                                        Text("卸载")
                                            .font(.system(size: 11, weight: .medium))
                                            .frame(width: 34)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                                } else {
                                    if status.isMounted {
                                        if let editor = viewModel.preferredEditor {
                                            Button {
                                                viewModel.openInEditor(host: host, editor: editor)
                                            } label: {
                                                Image(systemName: "chevron.left.forwardslash.chevron.right")
                                                    .font(.system(size: 10))
                                            }
                                            .buttonStyle(.borderless)
                                            .help("用 \(editor.name) 打开")
                                        }
                                        Button {
                                            viewModel.openInFinder(host: host)
                                        } label: {
                                            Image(systemName: "folder")
                                                .font(.system(size: 11))
                                        }
                                        .buttonStyle(.borderless)
                                        .help("在访达中打开")
                                    }

                                    Button {
                                        viewModel.toggleMount(host: host)
                                    } label: {
                                        Text(status.isBusy ? "…" : (status.isMounted ? "卸载" : "挂载"))
                                            .font(.system(size: 11, weight: .medium))
                                            .frame(width: 38)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                                    .disabled(status.isBusy)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(status.isDegraded ? Color.orange.opacity(0.10) : (status.isMounted ? Color.green.opacity(0.08) : Color.clear))
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                    }
                    .padding(.horizontal, 6)
                }
                .frame(maxHeight: 280)
            }

            Divider()

            HStack(spacing: 8) {
                Button("打开主界面") {
                    openMainWindow()
                }
                .buttonStyle(.borderless)
                .font(.system(size: 12))

                Spacer()

                if viewModel.activeMountCount > 0 {
                    Button("全部卸载") {
                        viewModel.unmountAll()
                    }
                    .buttonStyle(.borderless)
                    .font(.system(size: 12))
                }

                Button("退出") {
                    NSApp.terminate(nil)
                }
                .buttonStyle(.borderless)
                .font(.system(size: 12))
                .foregroundColor(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 10)
        }
        .frame(width: 310)
    }

    private var sceneQuickBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                if !viewModel.pinnedHosts.isEmpty {
                    let pinnedMounted = viewModel.pinnedHosts.filter { viewModel.mountStatuses[$0.alias]?.isMounted == true }.count
                    let allPinnedMounted = pinnedMounted == viewModel.pinnedHosts.count
                    Button {
                        if allPinnedMounted {
                            for host in viewModel.pinnedHosts {
                                viewModel.unmount(host: host, force: false)
                            }
                        } else {
                            viewModel.mountPinnedHosts()
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "star.fill")
                                .font(.system(size: 9))
                                .foregroundColor(.yellow)
                            Text("常用 \(pinnedMounted)/\(viewModel.pinnedHosts.count)")
                                .font(.system(size: 10.5, weight: .medium))
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(allPinnedMounted ? Color.green.opacity(0.16) : Color.primary.opacity(0.06)))
                    }
                    .buttonStyle(.plain)
                    .help(allPinnedMounted ? "卸载全部常用主机" : "一键挂载全部常用主机")
                }

                ForEach(viewModel.sceneGroups, id: \.name) { group in
                    let allMounted = group.mountedCount == group.hosts.count && !group.hosts.isEmpty
                    Button {
                        viewModel.toggleSceneGroup(group.name)
                    } label: {
                        HStack(spacing: 3) {
                            Circle()
                                .fill(allMounted ? Color.green : Color.teal)
                                .frame(width: 5, height: 5)
                            Text("\(group.name) \(group.mountedCount)/\(group.hosts.count)")
                                .font(.system(size: 10.5, weight: .medium))
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(allMounted ? Color.green.opacity(0.16) : Color.teal.opacity(0.12)))
                    }
                    .buttonStyle(.plain)
                    .help(allMounted ? "卸载场景组「\(group.name)」" : "一键挂载场景组「\(group.name)」")
                }
            }
            .padding(.horizontal, 12)
        }
    }

    private func dotColor(for status: MountStatus) -> Color {
        switch status {
        case .mounted: return .green
        case .degraded: return .orange
        case .mounting, .unmounting: return .orange
        case .error: return .red
        case .unmounted: return .secondary.opacity(0.4)
        }
    }
}
