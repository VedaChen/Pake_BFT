# 百分兔 桌面端打包说明

把网页 `https://sc.baifentu.net/web_app/#/`（生产）和 `https://tiku.baifentu.net/web_app/#/`（测试）打成 Windows / macOS 桌面应用。

- 代码仓库：`https://github.com/VedaChen/Pake_BFT`（tw93/Pake 的 fork），分支 `main`
- 打包工具：Pake CLI（本仓库 `bin/`，通过 Tauri v2 生成安装包）
- 产物：Windows `.msi`（x64 / arm64）、macOS `.dmg`（arm64 / x64）

---

## 1. 两种打包方式

| 方式            | 入口                                                                        | 适用                          |
| --------------- | --------------------------------------------------------------------------- | ----------------------------- |
| GitHub Actions  | `.github/workflows/pake-cli.yaml`（workflow 名：`Build App With Pake CLI`） | 不想装环境、要 mac+win 全平台 |
| 本地 PowerShell | `scripts/build.ps1`（交互菜单）                                             | 只打 Windows 精简+全屏包      |

CI 可选窗口模式与是否内嵌 WebView2；**本地脚本固定只打「精简 + 全屏」**（不内嵌 WebView2，窗口 `--fullscreen`），不再单独出 slim 或全屏变体。

---

## 2. 关键参数（两套环境）

| 项                               | 生产                                                                                  | 测试                                   |
| -------------------------------- | ------------------------------------------------------------------------------------- | -------------------------------------- |
| URL                              | `https://sc.baifentu.net/web_app/#/`                                                  | `https://tiku.baifentu.net/web_app/#/` |
| name（产品名/安装目录/快捷方式） | `百分兔`                                                                              | `百分兔测试`                           |
| safe_domain（域锁定）            | `sc.baifentu.net`                                                                     | `tiku.baifentu.net`                    |
| 图标                             | 仓库内 `assets/bft-icon.ico`（CI 用 raw URL）                                         | 同左                                   |
| installer_language               | `zh-CN`（**必须**，见 §5.1）                                                          | `zh-CN`                                |
| app_version                      | 每次发版必须递增（**必须**，见 §5.2）                                                 | 同左                                   |
| window_mode                      | `window`（有最小化/最大化/关闭）/ `fullscreen`（全屏无按钮）/ `frameless`（无标题栏） | 同左                                   |
| bundle_webview                   | `true`（内嵌离线 WebView2 ≈140MB / mac 塞占位资源）                                   | `false`（小包）                        |

> 本地 `scripts/build.ps1` 固定 `bundle_webview=false` + `window_mode=fullscreen`，产物名 `prod_slim_windows<arch>_v<版本>_baifentu.msi`（测试环境为 `test_windows<arch>_v<版本>_baifentu.msi`）。

两个包的 `identifier` 由 `md5(url + "::" + name)` 生成，URL 不同 → identifier 不同 → 可以同时安装、互不覆盖。

---

## 3. GitHub Actions 打包

### 3.1 触发（网页）

仓库 → Actions → `Build App With Pake CLI` → `Run workflow`，填：

```
platform        : windows-latest   （或 macos-latest / ubuntu-24.04）
url             : https://sc.baifentu.net/web_app/#/
name            : 百分兔
icon            : https://raw.githubusercontent.com/VedaChen/Pake_BFT/main/assets/bft-icon.ico
safe_domain     : sc.baifentu.net
installer_language: zh-CN
window_mode     : fullscreen（或 window / frameless）
bundle_webview  : true（正式）/ false（测试）
app_version     : 1.1.0（每次发版必须在此基础 +1，见 §5.2）
width / height  : 1200 / 780
fullscreen/maximize: false（由 window_mode 控制，保持 false）
```

### 3.2 触发（命令行）

```bash
export GH_TOKEN=<有 repo+workflow 权限的 token>

gh workflow run "Build App With Pake CLI" --repo VedaChen/Pake_BFT \
  -f platform="windows-latest" \
  -f url="https://sc.baifentu.net/web_app/#/" \
  -f name="百分兔" \
  -f icon="https://raw.githubusercontent.com/VedaChen/Pake_BFT/main/assets/bft-icon.ico" \
  -f safe_domain="sc.baifentu.net" \
  -f installer_language="zh-CN" \
  -f window_mode="fullscreen" \
  -f app_version="1.1.0" \
  -f width="1200" -f height="780" \
  -f fullscreen=false -f maximize=false
```

### 3.3 取产物

```bash
gh run list  --repo VedaChen/Pake_BFT --workflow "Build App With Pake CLI" --limit 5
gh run watch <run-id> --repo VedaChen/Pake_BFT
gh run download <run-id> --repo VedaChen/Pake_BFT -D ./out
```

产物名：`<name>-Windows-x64`、`<name>-Windows-arm64`、`<name>-macOS-arm64`、`<name>-macOS-x64`。

### 3.4 三个 job

| job       | 条件                         | 矩阵               | 说明                             |
| --------- | ---------------------------- | ------------------ | -------------------------------- |
| `build`   | `platform == ubuntu-24.04`   | —                  | Linux 原有逻辑（本项目不用）     |
| `windows` | `platform == windows-latest` | `arch: x64, arm64` | arm64 由 x64 runner **交叉编译** |
| `macos`   | `platform == macos-latest`   | `arch: arm64, x64` | 一次 dispatch 出两个 dmg         |

Windows 关键步骤与坑（对照 workflow 里的注释）：

1. `rustup target add aarch64-pc-windows-msvc`（仅 arm64，setup-env 只装 x64）
2. `--targets x64|arm64`、`--installer-language zh-CN`
3. `--inject scripts/inject/quit-app.js`（见 §4）
4. 窗口模式：`fullscreen` → `--fullscreen`；`frameless` → `--hide-window-decorations`
5. CLI 把 msi 复制到仓库根目录 → 脚本改名为 `<name>-<arch>.msi`
6. **arm64 兜底**：Pake 按 `_aarch64_` 找 msi，Tauri 实际写 `_arm64_`，会报 `ENOENT`；脚本改为从 `src-tauri/target/**/bundle/msi/*.msi` 取最新的

macOS 关键点：

0. **图标必须 png/icns，不能用 ico**：Pake 在 mac 上用 sharp 把图转 icns，而 sharp 读不了 `.ico`，会静默回退成默认图标（日志：`macOS icon must be .icns type., but you give .ico` / `Icon will remain as default.`）。仓库里有 `assets/bft-icon.png`（从 ico 里抽出的 256px 帧），workflow 会把 `.ico` 自动替换成同名 `.png`
1. `--targets arm64|x64`（原模板没传，只会出 runner 自身架构）
2. `--hide-on-close false`：macOS 默认**关窗只是隐藏**，不加这个网页「退出应用」点了没反应
3. `--inject scripts/inject/quit-app.js`
4. dmg 同样改名 `<name>-<arch>.dmg`，并有产物目录兜底

---

## 4. 网页「退出应用」按钮怎么生效

网页实现（`webpage/src/views/LoginView.vue`，`quitApp`）：

```js
fetch("http://127.0.0.1:19876/quit", { mode: "no-cors" }); // 旧 Chrome 壳的本地退出服务
window.close();
```

在 Pake（Tauri/WebView2）里这两件事都无效。因此仓库内有注入脚本：

- `scripts/inject/quit-app.js`：在页面脚本之前注入，拦截 `fetch` 到 `127.0.0.1:19876`、重写 `window.close()`，统一调用 `__TAURI__.window.getCurrentWindow().close()`
- 关掉最后一个窗口即退出进程（Windows 默认 `hide_on_close=false`；macOS 由 `--hide-on-close false` 保证）
- 依赖：Pake 会给配置的远程域名自动授予 IPC 权限（`src-tauri/src/app/config.rs` 的 `remote_capability`），能力集里已有 `core:window:allow-close`
- 因此**不需要改网页、也不需要改 Pake 的 Rust 代码**

> 页面以后若改成 `window.__TAURI__` 或派发 `pake:quit` 事件，这个脚本也兼容。

---

## 4.1 安装包体积策略

| 环境 | Windows                                                                                                                                      | macOS                                                                                                                                  | 目的                                    |
| ---- | -------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------- |
| 正式 | `bundle_webview=true` → `webviewInstallMode: offlineInstaller`（Tauri 构建时下载对应架构的离线安装包并内嵌，安装时缺失则自动离线安装）≈140MB | 把一个占位资源 `src-tauri/webview2-runtime.cab` 塞进 `bundle.resources`（macOS 的 WKWebView 是系统组件，没有可装的运行时，纯为撑体积） | 用户不用自己装 WebView2，包体也显得正式 |
| 测试 | `bundle_webview=false` → 不内嵌，约 3.5MB                                                                                                    | 不塞资源，约 5MB                                                                                                                       | 内部分发省流量                          |

开关由 `scripts/ci/configure-bundle.mjs` 在打包前改写 `src-tauri/tauri.windows.conf.json` / `tauri.macos.conf.json`，本地脚本在结束后用 `git checkout` 还原。

## 4.2 桌面端在线更新（网页「下载新版」）

网页登录页右上角会在有新版本时出现「下载新版」按钮，点开是**可关闭的非强制弹窗**，确认后由壳负责下载并安装。

### 4.2.1 分工

| 环节                                   | 位置                                                       |
| -------------------------------------- | ---------------------------------------------------------- |
| 读本机版本 / 平台 / 架构               | 壳命令 `app_info`（`src-tauri/src/app/invoke.rs`）         |
| 最新版本号、安装包地址、更新说明       | 静态清单 `<站点>/web_app/download/latest.json`（不走后端） |
| 下载 + 安装                            | 壳命令 `install_update`                                    |
| 读取清单、弹窗、版本比较、更新结果校验 | `webpage/src/api/appUpdate.js` + `LoginView.vue`           |

页面只有在 `window.__TAURI__` 存在时才走这套逻辑，普通浏览器里按钮不出现。

### 4.2.2 清单格式

`<站点>/web_app/download/latest.json`（生产 `https://sc.baifentu.net/web_app/download/latest.json`，
测试 `https://tiku.baifentu.net/web_app/download/latest.json`）：

```json
{
  "windows-x64": {
    "version": "1.1.55",
    "url": "https://tiku.baifentu.net/web_app/download/bft-win-x64-1.1.55.msi",
    "notes": "修复 xxx"
  },
  "windows-arm64": { "version": "1.1.55", "url": "...", "notes": "" },
  "macos-x64": { "version": "1.1.55", "url": "...", "notes": "" },
  "macos-arm64": { "version": "1.1.55", "url": "...", "notes": "" }
}
```

- key 按 `os-arch` 命名，页面用 `app_info()` 的结果选；缺哪个 key 就哪个平台不提示更新
- `version` 必须与打包时的 `app_version` 完全一致，否则会一直提示更新
- 清单请求带 `?t=时间戳` + `cache: no-store`，发布后立即生效

### 4.2.3 两种平台的安装方式

- **Windows**：下载到 `%TEMP%\bft-update\`，校验 `Content-Length` 与落盘字节一致后执行
  `msiexec /i <msi> /passive /norestart AUTOLAUNCHAPP=1`，壳**不主动退出**——
  由 `assets/main.wxs` 里的 `CloseRunningApp` 杀掉旧进程，装完由 `AUTOLAUNCHAPP` 拉起新版。
  用户取消 UAC 时当前 App 仍然可用。
- **macOS**：下载 dmg → `hdiutil attach` 挂载 → `ditto` 把 `.app` 暂存到**同一个父目录** →
  目录 rename 原子替换（失败自动回滚）→ `sleep 1; open -n` 延迟重启。
  延迟是为了避开 `tauri-plugin-single-instance`：新旧进程重叠时新实例会被旧实例挤掉。
  如果 App 正从 dmg 挂载点运行（路径以 `/Volumes` 开头）或所在目录不可写，会直接报错让用户手动装。

### 4.2.4 发版顺序（顺序错了会 404）

1. 递增 `app_version` 打包
2. 安装包上传到 `https://sc.baifentu.net/web_app/download/`（测试环境 `tiku.baifentu.net`）
3. **最后**才更新 `latest.json`（先传包、后改清单，避免用户点到 404）
4. 旧版本客户端重启后出现按钮 → 点击 → 自动更新 → 版本号变化、按钮消失

> 安装包和清单都**不要**放 OSS：网页的 `request.js` 会把 `oss.baifentu.net` 改写成
> `cdn.baifentu.net`，且 OSS 预签名只有 1 小时有效期，用户把弹窗放久了点下载就会 403。

### 4.2.5 更新没装上的兜底

点击下载时网页把目标版本写进 `localStorage.bft_pending_update`；下次启动比对当前版本：
相等则提示「已更新到 vX」，仍小于则提示「上次更新未完成，请重新下载安装」，按钮不会消失。
这样可以覆盖取消 UAC、安装被拦截、包损坏等没有回调的情况。

### 4.2.6 为什么不复用后端的 `app_version` 表

后端 `AppVersionServiceImpl.getSingleUrl()` 会把 `appUrl` 当成 OSS 对象重新预签名，
自有域名会被拼成无效链接，必须改后端（3 行）才能用。改用静态清单后：
后端 0 改动、无 1 小时时效、无 CDN 改写。以后若改成管理端维护，再切回接口即可。

### 4.2.7 老版本客户端（没有 `app_info`）怎么过渡

已经装出去的旧壳没有 `app_info` / `install_update` 命令，**必须手动装一次新包**才能进入自动更新，这是不可绕过的：
旧壳的 `shell:allow-open` 默认只放行 `http(s)` / `mailto` / `tel`（打开本地 msi 会被拒），
也没有 `shell:allow-execute`，页面没有任何办法启动安装器；`core:app:allow-version` 同样没授权，
所以旧壳连自己的版本号都读不到。

页面为此做了一层降级（`LoginView.vue` 的 `initLegacyShellUpdate`）：

1. 调 `app_info` 失败 → 判定为旧壳，用 UA + `navigator.userAgentData` 推断平台/架构
2. 读同一个 `latest.json`，按 `localStorage.bft_legacy_install_notice` 只提示一次
3. 按钮变成「下载安装包」，走 `download_file` 存到系统「下载」目录，弹窗提示双击安装

用户完成这一次手动安装后，后续版本全部走 4.2.3 的自动更新。发版时 `latest.json` 只需维护最新一条。

## 5. 已知坑（都是实际踩过的）

### 5.1 中文应用名必须 `--installer-language zh-CN`

默认 `en-US`（代码页 1252）时，WiX 打包阶段 `light.exe` 直接失败：`failed to bundle project: failed to run light.exe`。换成 `zh-CN`（代码页 936）后正常。

### 5.2 同版本 MSI 不会替换已装的 exe，必须递增版本号

Windows Installer 按文件版本判断是否替换。装过 `1.0.0` 后，再装另一个 `1.0.0`（哪怕内容不同，例如窗口版 → 全屏版）**不会替换 exe**，看起来「装了但没变化」。所以：**每次改配置发版，都要把 `app_version` 加一**（如 1.1.0 → 1.2.0）。

排查方法：控制面板/应用列表里看版本号；版本号没变 = 没替换。想彻底干净就先卸载再装。

### 5.2.1 版本号的唯一准绳：线上 `latest.json`（本地 / CI 共用）

历史问题：本地 `output\version.txt` 与 CI 手动填的 `app_version` 各算各的，CI 到了 1.1.9，本地还从 1.1.1 往后加，打出的 1.1.2 传到生产后**装不上、也不提示更新**（MSI 判定为同版本以下，桌面端比对 `latest.json` 认为已是最新）。

现在两边都以上线清单为准：

| 环节                            | 规则                                                                                                                                                                                                       |
| :------------------------------ | :--------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 本地 `scripts/build.ps1`        | 打包前读 `https://sc.baifentu.net/web_app/download/latest.json`（测试环境读 `tiku` 域名），本次版本至少比它大 1，且不高于 `output\version.txt` / `output\version-ledger.json` 里记录过的版本，否则拒绝打包 |
| CI `pake-cli.yaml` 的 `prepare` | 第一个 step 拉同一份清单，`app_version` 不高于线上就 `::error::` 失败，不进入构建                                                                                                                          |
| 记录文件                        | `output\version.txt`（本地通用，git 忽略）+ `output\version-ledger.json`（按 prod / test 记录最后一个已出包版本），都在 `output\` 下，不提交                                                               |

清单拉不到时本地只提示不拦截（离线也能打自测包），CI 只 `::warning::` 继续；但**永远不要在拉不到清单的情况下把包传生产**。

发布顺序仍是 §4.2.4：先传包，最后改 `latest.json`。

### 5.3 `--maximize` 在 Windows 上会变成极小窗口

Pake 主窗口是「先隐藏创建、页面加载后 show」。Windows 上隐藏态直接最大化会得到空的还原矩形，show 出来是一条很窄的小窗。**不要用 `--maximize`**；需要大窗口就用 `window_mode=fullscreen`，或普通窗口自己点最大化。

### 5.4 arm64 的 msi 复制 bug

见 §3.4 第 6 点。CI 与本地脚本都已兜底，不会失败。

### 5.5 全屏包 vs 普通窗口包容易装错

两种包文件名相同（`百分兔-x64.msi`）。务必按目录/版本号区分，例如 `output/1.1.0-全屏/`。

---

## 6. 本地打包（Windows）

### 6.1 依赖（一次性）

- Node.js 20.9+、pnpm 10
- Rust：`winget install --id Rustlang.Rustup -e`（装完重开终端）
- Visual Studio Build Tools，勾选「使用 C++ 的桌面开发」
- WiX 不用装（Tauri 自带 WixTools）、WebView2 通常系统已有

### 6.2 运行

```powershell
cd <仓库目录>
.\scripts\build.ps1
```

菜单流程：环境（生产/测试）→ 架构（x64 / arm64 / 两个都要）→ 窗口模式（普通 / 全屏 / 无边框）→ 确认。

版本号不再手填：脚本读取 `output\version.txt`（首次缺省 `1.1.0`），把最后一位 +1 作为本次版本，成功出包后写回文件。同一次运行里打多个架构/多个环境共用一个版本号。

脚本自动完成：首次 `pnpm install` → `pnpm run cli:build` → 按架构调 `node dist/cli.js` → arm64 自动加 Rust target → 兜底取回 msi → 汇总到 `output\`。

产物按环境分目录，文件名带版本：`output\正式\百分兔-x64-v1.1.2.msi`、`output\测试\百分兔测试-arm64-v1.1.2.msi`。

**每次出新包会自动删掉同产品、同格式的旧版本文件**（例如打出 `百分兔-x64-v1.1.4.msi` 就删掉 `百分兔-x64-v1.1.3.msi`），不用手动清理。

`output\` 已在 `.gitignore` 中忽略，不会进版本库。

脚本是 UTF-8 BOM + CRLF，Windows PowerShell 5.1 下中文不乱码。

---

## 7. 发版检查清单

1. 确认仓库 `main` 已是最新（`git pull`）
2. 提升 `app_version`（必须，见 §5.2；本地脚本自动 +1，CI 需手填）
3. 两套环境各触发一次 workflow（Windows、macOS 各一次）
4. 运行全绿后 `gh run download` 取四个产物
5. 装机验证：
   - 控制面板版本号 = 本次版本
   - 全屏包：无标题栏按钮，网页「退出应用」能退出
   - 窗口包：最小化/最大化/关闭正常
   - 域锁定：不能导航到 `baifentu.net` 之外的站点

---

## 8. 相关文件

| 文件                              | 作用                                                    |
| --------------------------------- | ------------------------------------------------------- |
| `.github/workflows/pake-cli.yaml` | CI 打包（windows/macos 矩阵、参数映射、产物改名与兜底） |
| `scripts/build.ps1`               | 本地交互式打包                                          |
| `scripts/inject/quit-app.js`      | 网页「退出应用」→ Tauri 关窗                            |
| `src-tauri/src/app/invoke.rs`     | 壳命令（含 `app_info` / `install_update` 在线更新）     |
| `assets/bft-icon.ico`             | 应用图标（CI 用 raw URL 引用）                          |
| `bin/`                            | Pake CLI 源码（一般不需要改）                           |
| `src-tauri/`                      | Tauri 壳（一般不需要改）                                |

---

## 9. 上游同步

本仓库的历史是压平的（根提交为 `6f25f39`），与 `tw93/Pake` 没有共同祖先，直接 `git merge upstream/main` 会把每个文件都当成新增冲突。同步方式：

| 项                   | 值                                                  |
| -------------------- | --------------------------------------------------- |
| 已合并的上游版本     | `V3.21.0`（2026-11-23）                             |
| 上次合并用的基线提交 | `7a034703`（上游 `3.17.7`，与本地改造前的树最接近） |
| 本地备份分支         | `backup/pre-upstream-v3.21.0`（合并前状态）         |

```bash
git remote add upstream https://github.com/tw93/Pake.git   # 只需一次
git fetch upstream --tags --prune
# 把根提交 graft 到本次基线，git 才会以该提交为 merge base
git replace --graft 6f25f39 7a034703
git merge V3.21.0 --no-ff
```

下次同步时把 `7a034703` 换成上一次合并的版本提交（即 `git log --format=%P -1 <上次合并提交>` 的上游父提交），并把替换关系改到新的基线上：`git replace -f --graft 6f25f39 <新基线>`。

冲突集中在少数文件，处理原则：`README.md` 保留本仓库版本；`src-tauri/{Cargo.toml,build.rs,capabilities/default.json,src/lib.rs,src/app/invoke.rs}` 取两边并集（本地的 `app_info`/`install_update` 与上游新增命令都要保留）；`bin/helpers/merge.ts` 保留「图标资源合并而非覆盖」的本地改动；`.github/workflows/quality-and-test.yml` 保持只跑 `pull_request` 与手动触发。合并后必须重新 `pnpm run cli:build` 生成 `dist/cli.js`。
