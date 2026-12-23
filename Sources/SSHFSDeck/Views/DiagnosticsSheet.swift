import SwiftUI

struct DiagnosticsSheet: View {
    @ObservedObject var viewModel: AppViewModel
    let host: SSHHostEntry
    @Environment(\.dismiss) private var dismiss

    @State private var steps: [DiagnosticStep] = []
    @State private var isRunning = false
    @State private var showAuthHelpers = true

    private var config: HostMountConfig {
        viewModel.effectiveConfig(for: host.alias)
    }

    private var allPassed: Bool {
        !steps.isEmpty && steps.allSatisfy { $0.state == .passed }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("连接诊断与认证向导")
                        .font(.system(size: 15, weight: .semibold))
                    HStack(spacing: 6) {
                        Text(host.alias)
                            .font(.system(size: 11.5, weight: .medium))
                        Text("·")
                        Text(host.endpointDisplay)
                            .font(.system(size: 11.5, design: .monospaced))
                        if let jump = host.proxyJump, !jump.isEmpty {
                            Text("· 跳板: \(jump)")
                                .font(.system(size: 11.5))
                        }
                    }
                    .foregroundColor(.secondary)
                }
                Spacer()
                Button("关闭") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(16)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if isRunning {
                        HStack(spacing: 10) {
                            ProgressView()
                                .controlSize(.small)
                            Text("正在依次检测本机环境、跳板机与目标主机连通性…")
                                .font(.system(size: 12.5))
                                .foregroundColor(.secondary)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.primary.opacity(0.04))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    } else {
                        ForEach(steps) { step in
                            stepCard(step)
                        }
                    }

                    authHelperSection
                }
                .padding(16)
            }

            Divider()

            HStack(spacing: 8) {
                Button("复制诊断报告") {
                    viewModel.copyToClipboard(buildReportText(), notice: "已复制诊断报告")
                }
                .disabled(steps.isEmpty || isRunning)

                Button("重新诊断") {
                    runChecks()
                }
                .disabled(isRunning)

                Spacer()

                Button("终端交互挂载") {
                    viewModel.mountInteractivelyInTerminal(host: host)
                    dismiss()
                }

                Button("尝试挂载") {
                    viewModel.mount(host: host)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(!viewModel.backendInfo.isReady)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .frame(width: 560, height: 560)
        .onAppear {
            runChecks()
        }
    }

    private func stepCard(_ step: DiagnosticStep) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .center, spacing: 8) {
                stateIcon(step.state)
                Text(step.title)
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Text(stateBadgeText(step.state))
                    .font(.system(size: 10.5, weight: .medium))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(stateColor(step.state).opacity(0.14)))
                    .foregroundColor(stateColor(step.state))
            }

            Text(step.summary)
                .font(.system(size: 12))
                .foregroundColor(step.state == .failed ? .red : .primary.opacity(0.88))

            if let hint = step.hint, !hint.isEmpty {
                Text(hint)
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let detail = step.detail, !detail.isEmpty {
                Text(detail)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundColor(.secondary)
                    .textSelection(.enabled)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.black.opacity(0.045))
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }

            if let actionTitle = step.actionTitle, let cmd = step.actionCommand {
                HStack(spacing: 8) {
                    Button(actionTitle) {
                        viewModel.openCommandInTerminal(cmd, logHost: host.alias)
                    }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)

                    Button("复制命令") {
                        viewModel.copyToClipboard(cmd, notice: "已复制命令")
                    }
                    .controlSize(.small)
                }
                .padding(.top, 2)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(stateColor(step.state).opacity(step.state == .failed ? 0.05 : 0.035))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(stateColor(step.state).opacity(0.22), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var authHelperSection: some View {
        let sshAddCmd = MountEngine.sshAddCommand(host: host)
        let copyIdCmd = MountEngine.sshCopyIdCommand(host: host)
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    showAuthHelpers.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: showAuthHelpers ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                    Text("免密认证快捷配置")
                        .font(.system(size: 12.5, weight: .semibold))
                    Spacer()
                }
                .foregroundColor(.primary.opacity(0.85))
            }
            .buttonStyle(.plain)

            if showAuthHelpers {
                VStack(alignment: .leading, spacing: 8) {
                    Text("后台静默挂载要求 SSH 无需交互即可认证。若需要私钥口令或密码，可使用以下快捷操作：")
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)

                    commandRow(
                        title: "1. 加载私钥到系统钥匙串（避免每次输入口令）",
                        command: sshAddCmd
                    )

                    commandRow(
                        title: "2. 上传本机公钥到服务器（首次免密配置）",
                        command: copyIdCmd
                    )
                }
                .padding(.top, 2)
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.035))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func commandRow(title: String, command: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(.primary.opacity(0.85))
            HStack(spacing: 6) {
                Text(command)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.black.opacity(0.045))
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                Button("复制") {
                    viewModel.copyToClipboard(command, notice: "已复制命令")
                }
                .controlSize(.small)

                Button("终端执行") {
                    viewModel.openCommandInTerminal(command, logHost: host.alias)
                }
                .controlSize(.small)
            }
        }
    }

    private func stateIcon(_ state: DiagnosticStep.State) -> some View {
        switch state {
        case .passed:
            return Image(systemName: "checkmark.circle.fill").foregroundColor(.green)
        case .warning:
            return Image(systemName: "exclamationmark.circle.fill").foregroundColor(.orange)
        case .failed:
            return Image(systemName: "xmark.circle.fill").foregroundColor(.red)
        default:
            return Image(systemName: "circle").foregroundColor(.secondary)
        }
    }

    private func stateColor(_ state: DiagnosticStep.State) -> Color {
        switch state {
        case .passed: return .green
        case .warning: return .orange
        case .failed: return .red
        default: return .secondary
        }
    }

    private func stateBadgeText(_ state: DiagnosticStep.State) -> String {
        switch state {
        case .passed: return "通过"
        case .warning: return "注意"
        case .failed: return "异常"
        case .running: return "检测中"
        case .pending: return "等待"
        }
    }

    private func runChecks() {
        isRunning = true
        steps = []
        let targetHost = host
        let targetCfg = config
        let prefs = viewModel.preferences
        let backend = viewModel.backendInfo

        Task.detached(priority: .userInitiated) {
            let results = MountEngine.runDiagnosticCheck(
                host: targetHost,
                config: targetCfg,
                preferences: prefs,
                backend: backend
            )
            await MainActor.run {
                self.steps = results
                self.isRunning = false
            }
        }
    }

    private func buildReportText() -> String {
        var lines: [String] = [
            "SSHFS Deck 诊断报告",
            "主机: \(host.alias) (\(host.endpointDisplay))",
            "挂载路径: \(config.compactLocalMountPath)"
        ]
        if let jump = host.proxyJump, !jump.isEmpty {
            lines.append("跳板机: \(jump)")
        }
        lines.append("")
        for step in steps {
            lines.append("[\(stateBadgeText(step.state))] \(step.title): \(step.summary)")
            if let detail = step.detail, !detail.isEmpty {
                lines.append("  \(detail.replacingOccurrences(of: "\n", with: "\n  "))")
            }
        }
        return lines.joined(separator: "\n")
    }
}
