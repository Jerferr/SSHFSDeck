<div align="center">

<h1>SSHFS Deck</h1>

<p>轻量、简约美观的 macOS 原生 <code>sshfs</code> 挂载管理客户端</p>

<p>
  <a href="./README.en.md">English</a> ·
  <a href="#功能亮点">功能亮点</a> ·
  <a href="#环境依赖">环境依赖</a> ·
  <a href="#构建与安装">构建与安装</a> ·
  <a href="#常见问题">常见问题</a>
</p>

<p>
  <img src="https://img.shields.io/badge/macOS-14.0%2B-blue?logo=apple" alt="macOS 14.0+">
  <img src="https://img.shields.io/badge/Swift-SwiftUI%20%2B%20AppKit-orange?logo=swift" alt="SwiftUI">
  <img src="https://img.shields.io/badge/Backend-FUSE--T%20%7C%20macFUSE-teal" alt="FUSE-T | macFUSE">
  <img src="https://img.shields.io/badge/License-MIT-green" alt="MIT License">
</p>

</div>

---

## 为什么做这个工具？

在 macOS 上使用 `sshfs` 挂载远程目录时，现有的图形工具大多需要手动逐台重新录入主机地址、端口和私钥，或者体积偏重、只支持 `macFUSE`。

**SSHFS Deck** 直接读取你已有的 `~/.ssh/config`，首次点击即可自动创建挂载目录并完成挂载，同时提供 **启动台（Launchpad）主窗口 + 顶部菜单栏** 双入口，原生编译体积仅约 **2.6 MB**，零第三方依赖。

## 功能亮点

- **自动同步 `~/.ssh/config`**：
  - 完整支持 `Include` 递归展开、`Host *` 通配符默认项继承（按 OpenSSH 首个匹配优先语义）、多别名、`Port`、`IdentityFile`、`ProxyJump` 等。
  - 实时监听配置文件变更，保存后自动刷新主机列表。
- **首次一键自动配置挂载**：
  - 未配置过的服务器直接标记「首次自动配置」，点击 **挂载** 自动创建本地目录（默认 `~/Mounts/<别名>`）、写入默认参数并立即连接。
- **快捷挂载 / 解挂管理**：
  - 直接通过内核 `getfsstat(..., MNT_NOWAIT)` 非阻塞读取真实挂载状态，搭配纯字符串路径规范化（`MountPath`），**彻底避免断网或挂载点僵死时 `stat()` 卡死界面或访达**。
  - 支持 **搜索**、**筛选**（`全部` / `已挂载` / `常用`）、**星标置顶**、**隐藏/恢复指定主机**（过滤 `github.com`、纯跳板机等）、**在访达中打开**、**在终端中打开**、**用编辑器打开**、**复制路径**、**一键重连**、**强制卸载** 与 **全部卸载**。
- **网络切换感知 & 真实掉线检测**：
  - 使用 `NWPathMonitor` 实时监听网络切换/断开，并通过 **「`ssh -s sftp` 子会话存活检测 + 真实 `SSH-` 协议 Banner 校验」** 双重健康探测（不碰 NFS 挂载目录、不刷 SSH 登录日志），准确识破假 TCP / 代理 / 半开死连接。
  - 远端失联时诚实显示 **🟠「已掉线」** 状态（顶部状态栏图标同步告警），自动隐藏访达/编辑器快捷按钮防止连带卡死，并提供一键 **「重连」** 与 **「强制卸载」**。
  - 挂载失败、超时或强制卸载时自动清理残留的孤立 `go-nfsv4` / `sshfs` 进程。
- **自动检测编辑器 & 默认打开方式**：
  - 自动扫描本机已安装的终端（Terminal / iTerm2 / Warp / Ghostty / kitty / Alacritty）与编辑器（VS Code / Cursor / Zed / Windsurf / VSCodium / Sublime Text / Antigravity），可在「偏好设置」中自定义默认终端与默认编辑器。
- **菜单栏场景模式（一键挂载组）**：
  - 支持为服务器分配「场景组」（如 `实验室` / `工作`），菜单栏一键挂载/卸载整个场景组或全部常用主机。
- **轻量系统通知 & 掉线提醒**：
  - 意外掉线（区别于手动卸载）时推送 macOS 原生通知，支持点击通知上的 **「重新挂载」** 按钮一键重连（可在设置中关闭）。
- **配置导入 / 导出（JSON）**：
  - 支持导出与导入全部偏好及主机挂载配置（不含私钥/密码），换机迁移无缝衔接。
- **双入口体验**：
  - 标准 `.app` 应用，可直接放入 `/Applications`，通过 **启动台（Launchpad）** 或 **Spotlight** 快速打开。
  - 内置简约菜单栏图标（可在设置中关闭），随时一键挂载/卸载。
- **友好报错与终端兜底**：
  - 后台静默挂载使用 `BatchMode=yes` 防止卡死，自动将常见 SSH / SSHFS 报错（认证失败、超时、目录非空、主机指纹校验等）翻译为清晰提示。
  - 遇到需要输入密码或二次验证（2FA）的服务器，可一键点击 **「终端挂载」** 在终端中交互完成。
- **单机自定义配置 & 命令预览**：
  - 支持单独配置远端路径（自动将 `~` / `~/path` 归一化为 SFTP 相对路径）、本地挂载路径、访达卷标名 `volname`、`reconnect`、`defer_permissions`、`auto_cache`、`follow_symlinks`、SSH 压缩 `-C`、启动时自动挂载及额外 `-o` 参数。
  - 内置完整 `sshfs` 命令预览与一键复制。
- **自动适配与引导安装后端**：
  - 自动检测本机 `FUSE-T`（无内核扩展）或 `macFUSE` 以及 `sshfs` 可执行文件路径。
  - 若未安装依赖，主界面顶部与「偏好设置」会自动展示引导横幅，支持 **一键在终端安装 `FUSE-T + fuse-t-sshfs`**（缺 Homebrew 时自动补装）、复制命令及重新检测。
- **连接诊断与免密认证向导**：
  - 针对每台主机提供分步诊断（本机环境 → `ProxyJump` 跳板机连通/认证 → 目标主机连通/认证 → 本地挂载目录），精准定位超时与认证报错。
  - 内置 `ssh-add --apple-use-keychain`、`ssh-copy-id` 与 `ssh -v` 一键复制/终端执行入口，并支持复制完整诊断报告。

## 环境依赖

- macOS 14.0+（当前构建脚本默认目标为 Apple Silicon `arm64`）
- Apple Command Line Tools（`xcode-select --install`）
- 已安装以下任一 SSHFS 运行环境：
  - **推荐：FUSE-T（免内核扩展）**
    ```bash
    brew tap macos-fuse-t/homebrew-cask
    brew install fuse-t fuse-t-sshfs
    ```
  - **或：macFUSE + sshfs**
    ```bash
    brew install --cask macfuse
    brew install gromgit/fuse/sshfs-mac
    ```

## 构建与安装

```bash
git clone https://github.com/Jerferr/SSHFSDeck.git
cd SSHFSDeck
./scripts/build.sh
```

构建完成后，应用包会生成在 `build/SSHFS Deck.app`。将其复制到 `/Applications` 即可自动出现在**启动台（Launchpad）**与 **Spotlight**：

```bash
rm -rf "/Applications/SSHFS Deck.app"
cp -R "build/SSHFS Deck.app" "/Applications/SSHFS Deck.app"
open "/Applications/SSHFS Deck.app"
```

## 运行测试

运行 SSH 配置解析器、挂载参数拼装与报错映射测试：

```bash
./scripts/test.sh
```

## 目录结构

```text
SSHFSDeck/
├── Sources/SSHFSDeck/
│   ├── App.swift                 # 应用入口、单窗口与菜单栏 Extra
│   ├── AppLauncher.swift         # 自动检测并调用终端 / 编辑器打开
│   ├── AppViewModel.swift        # 状态管理、文件监听、通知与导入导出
│   ├── ConfigStore.swift         # 本地 JSON 配置持久化
│   ├── Models.swift              # 数据模型定义（向后兼容旧版配置）
│   ├── MountEngine.swift         # 后端检测、getfsstat 挂载监控、SSH Banner 探测与卸载清理
│   ├── MountPath.swift           # 纯词法路径规范化（零 stat 系统调用，防 NFS 卡死）
│   ├── NotificationManager.swift # macOS 原生系统通知与掉线重连操作
│   ├── SSHConfigParser.swift     # OpenSSH 配置解析器（支持 Include / 通配符）
│   └── Views/
│       ├── ContentView.swift     # 主窗口界面（含缺依赖引导横幅）
│       ├── DiagnosticsSheet.swift # 连接诊断与免密认证向导弹窗
│       ├── HostConfigSheet.swift # 单机挂载配置与命令预览弹窗
│       ├── MenuBarView.swift     # 菜单栏快捷弹窗
│       └── SettingsSheet.swift   # 偏好设置、手动添加主机与日志弹窗
├── scripts/
│   ├── build.sh                  # 一键生成图标、编译、打包并 ad-hoc 签名
│   ├── generate_icon.swift       # 使用 CoreGraphics 原生生成 .icns 应用图标
│   └── test.sh                   # 运行单元测试
├── tests/
│   └── test_parser.swift         # 解析器与挂载参数单元测试
├── LICENSE
├── README.md
└── README.en.md
```

## 配置与数据位置

- **应用配置**：`~/Library/Application Support/SSHFSDeck/config.json`
- **默认挂载根目录**：`~/Mounts/`（可在「偏好设置」中修改）
- **SSH 配置文件**：`~/.ssh/config`（可在「偏好设置」中修改，亦可通过 `+` 手动添加服务器）

所有数据均仅保存在本地，不收集或上传任何遥测与主机信息。

## 常见问题

**Q: 点击挂载提示「认证失败（需要免密密钥或加载 ssh-agent）」？**  
为了避免 GUI 后台无 TTY 永久挂起，应用默认使用 `BatchMode=yes`。请将私钥加入 `ssh-agent`（如 `ssh-add --apple-use-keychain ~/.ssh/id_ed25519`），或点击错误条上的 **「终端挂载」** 在终端里输入密码 / 2FA。

**Q: 睡眠唤醒或断网后目录无法卸载（提示 busy）？**  
点击该主机右侧 `...` 菜单 → **「强制卸载」**，应用会调用 `diskutil unmount force` / `umount -f` 清理。

**Q: 不希望显示顶部菜单栏图标？**  
在「偏好设置」中关闭 **「显示菜单栏快捷图标」** 即可。

**Q: `swiftc` 提示 `redefinition of module 'SwiftBridging'`？**  
这是部分跨版本升级 macOS Command Line Tools 后遗留的重复 modulemap 问题。`scripts/build.sh` 与 `scripts/test.sh` 会自动使用临时 `-vfsoverlay` 在内存中绕过，**不会修改任何系统文件**。

**Q: 首次打开提示「无法验证开发者」？**  
本地自行编译的 `.app` 采用 ad-hoc 签名，首次打开可在终端执行一次 `xattr -cr "/Applications/SSHFS Deck.app"`，或在「系统设置 → 隐私与安全性」中点击允许。

## 参与贡献

欢迎提交 Issue 或 Pull Request！建议改动后运行 `./scripts/build.sh` 与 `./scripts/test.sh` 确保编译和测试通过。

## 开源协议

基于 [MIT License](./LICENSE) 开源。
