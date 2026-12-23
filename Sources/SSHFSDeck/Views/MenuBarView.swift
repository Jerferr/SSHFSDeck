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
                Text("已挂载 \(viewModel.mountedCount)")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)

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
                                    Text(viewModel.displayTitle(for: host))
                                        .font(.system(size: 12, weight: .medium))
                                        .lineLimit(1)
                                    Text(status.isMounted ? viewModel.effectiveConfig(for: host.alias).compactLocalMountPath : host.endpointDisplay)
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundColor(.secondary)
                                        .lineLimit(1)
                                }

                                Spacer()

                                if status.isMounted {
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
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(status.isMounted ? Color.green.opacity(0.08) : Color.clear)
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

                if viewModel.mountedCount > 0 {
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
        .frame(width: 290)
    }

    private func dotColor(for status: MountStatus) -> Color {
        switch status {
        case .mounted: return .green
        case .mounting, .unmounting: return .orange
        case .error: return .red
        case .unmounted: return .secondary.opacity(0.4)
        }
    }
}
