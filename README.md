> **本仓库是「百分兔」桌面端的打包仓库**（基于 [tw93/Pake](https://github.com/tw93/Pake) fork，用 Pake CLI + Tauri 生成 Windows / macOS 安装包）。
> 完整技术细节、参数含义、踩过的坑见 **[BFT_BUILD.md](./BFT_BUILD.md)**，发版与构建记录见 **[RELEASE_LOG.md](./RELEASE_LOG.md)**。下面是接手同学的快速上手。

---

# 百分兔 桌面端：Fork、打包、下载

## 一、Fork 到自己的账号

1. 打开本仓库页面，右上角 **Fork** → 选择自己的账号 → **Create fork**（保持 `main` 分支即可）
2. 直接用自己的 fork 就能跑打包，**不需要额外配置任何 Secret**（打出来的包不签名、不公证）
3. 如需换图标，替换这两个文件（打包时 CI 通过 raw URL 下载，所以必须提交到仓库）：
   - Windows：`assets/bft-icon.ico`（多尺寸 ico）
   - macOS：`assets/bft-icon.png`（≥256×256，PNG；**macOS 不能用 ico**，Pake 转换会失败并回退成默认图标）
4. 若你的 fork 私有，注意 Actions 在私有仓库有额度限制，且部分 runner（如 `macos-latest`）可能不可用，建议保持公开

## 二、触发打包（手动触发，按需选择平台与环境）

### 2.1 前置检查（一次性）

**Settings → Actions → General**：

- Workflow permissions 选 **Read and write permissions**（发布到 Release 需要）
- 允许 `gh workflow run` 或直接用网页上的 **Run workflow** 按钮

### 2.2 命令行触发

```bash
export GH_TOKEN=<有 workflow 权限的 token>

gh workflow run pake-cli.yaml --repo VedaChen/Pake_BFT --ref main \
  -f app_version=1.1.60 \
  -f platform=windows \
  -f environment=prod \
  -f window_mode=fullscreen \
  -f bundle_webview=auto \
  -f publish_release=true
```

| 参数              | 取值                                  | 说明                                                                                               |
| ----------------- | ------------------------------------- | -------------------------------------------------------------------------------------------------- |
| `app_version`     | 必填，如 `1.1.60`                     | **必须大于线上 `latest.json` 的版本**，否则 `prepare` 阶段直接失败；Windows 也靠它判断是否替换 exe |
| `platform`        | `windows` / `macos` / `linux` / `all` | 一次只出一个平台，省时间                                                                           |
| `environment`     | `prod` / `test` / `all`               | 决定壳加载正式还是测试站点                                                                         |
| `window_mode`     | `fullscreen` / `window` / `frameless` | 默认 `fullscreen`（全屏无按钮，用网页「退出应用」退出）                                            |
| `bundle_webview`  | `auto` / `true` / `false`             | `auto` 时正式版同时产 **完整包**（内嵌 WebView2 ≈300MB）和 **精简包**（≈3.5MB）                    |
| `publish_release` | `true` / `false`                      | `true` 会把产物发到 Release，方便直接下载；tag 不能重复                                            |

### 2.3 等构建完成并取产物

```bash
gh run list --repo VedaChen/Pake_BFT --workflow pake-cli.yaml --limit 3
gh run watch <run-id> --repo VedaChen/Pake_BFT
gh release download v1.1.60 --repo VedaChen/Pake_BFT -D ./out
```

Windows 约 10 分钟（x64 + arm64 各一个）。

### 2.4 产物命名

```
<环境>_windows<架构>_v<版本>_baifentu.msi     # 环境：prod / prod_slim / test；架构：64 / arm64
prod_windows64_v1.1.60_baifentu.msi           # 完整包，内嵌 WebView2
prod_slim_windows64_v1.1.60_baifentu.msi      # 精简包
```

macOS 同名规则，后缀换成 `.dmg`。

## 三、本地打包（Windows）

```powershell
.\scripts\build.ps1
```

交互菜单选环境 → 架构 → 窗口模式即可。脚本会自动：

1. 读取线上 `latest.json`，把本次版本算到**至少比线上大 1**，低于线上或与已出包重复则拒绝打包
2. 安装依赖、切换内嵌/不内嵌 WebView2、编译 CLI 并打包
3. 输出到 `output\<正式|测试>\`，**文件名与 CI 完全一致**，可直接上传

版本记录在 `output\version.txt` 与 `output\version-ledger.json`（都在 gitignore 里）。

## 四、把安装包放到服务器

请阅读 **[BFT_BUILD.md §4.2](./BFT_BUILD.md)**，要点：

- 安装包和 `latest.json` 都放站点根下的 `download/` 目录
- **先传包，最后改 `latest.json`**，避免用户点到 404
- `latest.json` 的 `version` 必须与包内真实版本一致，否则要么不提示更新，要么无限提示
- key 按 `os-arch` 命名（`windows-x64` / `windows-arm64` / `macos-x64` / `macos-arm64`），缺哪个平台该平台就不提示更新

## 五、日常发版流程

1. 确认线上 `latest.json` 的版本号，打包版本必须比它大
2. 触发 GitHub Action（`publish_release=true`），等构建完成
3. 从 Release 下载所需的 msi/dmg，改名为 CI 格式后传到服务器 `download/`
4. 最后更新 `latest.json` 的 `version` 与 `url`
5. 用户下次打开 App，登录页右上角出现「下载新版」，可关闭、可安装

> **包的选择**：发给用户首选**完整包**（几百 MB，内嵌 WebView2，用户无需自己装运行时，也显得专业）；
> 服务器上同时放**精简包**（10MB 以内），自动更新下载快、省流量。两者版本号必须一致。

## 六、常见问题

| 现象               | 原因                                                     |
| ------------------ | -------------------------------------------------------- |
| 装了新包但程序没变 | `app_version` 没递增，Windows Installer 判定同版本不替换 |
| 不提示更新         | `latest.json` 的 `version` 没改，或没大于本机版本        |
| 提示更新但下载 404 | 先改了清单、后传包                                       |
| Win7 打不开        | 已明确不支持，启动时直接弹窗提示并退出                   |
| macOS 图标变成默认 | 用了 `.ico`，macOS 必须用 `.png`                         |

更多细节见 [BFT_BUILD.md](./BFT_BUILD.md)。
