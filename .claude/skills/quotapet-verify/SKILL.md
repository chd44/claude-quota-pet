---
name: quotapet-verify
description: 验证 QuotaPet（Swift 写的 macOS 菜单栏 App）的改动真的能用：编译所有 target、跑自检和运行测试、把正常模式的面板、首次引导卡片、活动圆点和宠物渲染成 PNG 来看，必要时启动 App 让用户对照官方读数。只要改了 QuotaPet/ 下的 Swift 代码、宠物的图、界面文字或额度读取解析逻辑，收尾前都用它；用户说「跑一下」「看看效果」「能用吗」「截个图」「验证一下」「提交前检查」时也用它，即使没点名这个技能。不适用于 iOS 模拟器：这是 macOS App，构建走 SwiftPM，不用 xcodebuild 或 iOS 模拟器。
---

# QuotaPet 改动验证

目标是用最少的构建次数、最少的图片 token，确认改动能编译、自检和测试通过、界面也对。下面的命令都在 `QuotaPet/` 目录下跑，除非另外写明。

正常模式只显示官方读数（Claude、agy 用官方 CLI 的交互式 `/usage`，Codex 读本机会话日志里的 `rate_limits`），规则以仓库根目录的 `CLAUDE.md` 为准。旧的估算、提醒、动态心情只用于 `--demo` 和合成预览，验证时不要把它们当成正常模式。

## 1. 先看改了什么，决定做到哪一步

用 `git status --short` 和 `git diff --stat` 看改动范围，再按下表决定做哪几步：

| 改了什么 | 做哪几步 |
|---|---|
| 任何 Swift 文件 | 第 2 步（编译 + 自检 + 运行测试），每次必做 |
| 正常模式界面：`Views/OfficialOverviewView.swift`、`Views/OfficialSettingsView.swift`、`ActivityEffect.swift`、菜单栏 `MenuBarLayout`、界面文字 | 再做第 3 步的官方面板预览 |
| 宠物美术和动画：`Pet/`、`Resources/Pets/` | 再做第 3 步的宠物预览 |
| 读数解析：`QuotaPetCore/Claude/`（`ClaudeUsageParser` 等）、agy `/usage` 解析、Codex `rate_limits` 解析、`AgySetup.swift` / `ClaudeSetup.swift` 的阶段判断 | 再做第 4 步（合成样本，必要时请用户对照） |
| 运行时行为：`OfficialMenuController`（含 `ActivityWatch`）、`AgyQuotaMonitor.swift` 里的 `CLIQuotaMonitor`、`ClaudeQuotaProbe` / `AgyQuotaProbe`、`AppUpdater`、`QuotaPetLauncher`、`quotapet-shell.sh` | 预览图看不到，做第 5 步 |

## 2. 编译 + 自检 + 运行测试

```bash
swift build 2>&1 | grep -E "error:|warning:|Build complete" | head -40
make check
```

- `make check` 依次跑四项：`swift run QuotaPetChecks`（核心自检）、`swift test`（`Tests/QuotaPetRuntimeTests` 里的 XCTest 运行测试）、`python3 scripts/check-shell-integration.py`（shell 集成测试）、`python3 scripts/check-legacy-imports.py`（App、Core、启动助手和运行测试不得 import 历史估算代码 `QuotaPetLegacy`）。汇报时各项的结果分开说。
- `swift test` 要用完整 Xcode 里的 XCTest（本机 2026-12-01 已装 Xcode 27.2；Command Line Tools 里没有 XCTest）。`xcode-select -p` 指向 `CommandLineTools` 时它会失败：这时单独跑另外三项，并如实说明运行测试没跑，不要当成通过。
- 仍然先 `swift build`：它编译全部 target（包括 `QuotaPetLauncher`），编译错误比 `make check` 的输出更好找。
- 编译输出很长，只看 error、warning 和最后的 `Build complete`，省 token；有错误时再看完整输出。
- 改了核心逻辑就在 `Sources/QuotaPetChecks/main.swift` 对应的 `// MARK:` 分组里补一条 `check(...)`；改了 App 里的运行时行为（调度、活动判断、首次引导）就在 `Tests/QuotaPetRuntimeTests/` 里补测试。自检不能只跑某一项，失败时会打印行号。不要加 `-c release`：自检和测试用了 `@testable import`，只有 debug 构建能用。
- 构建缓存可以放 `.build/<任务名>`（`--scratch-path`），避免和别的任务争用；放在 `QuotaPet/.build/` 下才能找到图片资源。

## 3. 渲染预览图并查看

预览都只用合成数据，不读本机账户、不跑官方 CLI。用 Read 工具打开 PNG 来看。每张图都要花不少 token，所以**只看跟改动有关的几张**：先看中文浅色版，改了颜色再看 `-dark`，改了文字再看英文版（英文比中文长，容易折行、截断）。

**正常模式面板**（改了 `Official*View`、首次引导、设置页、更新条时看）：

```bash
swift run -c release QuotaPet --render-official-previews build/official-previews
```

| 文件 | 内容 |
|---|---|
| `official-claude.png` / `official-codex.png` / `official-agy.png` | 三家有读数时的面板；README 首屏配图就是这三张（及 `-en`、`-dark` 版） |
| `official-agy-gardener.png` / `official-agy-unknown.png` | agy 换成绣球花匠形象、没读数 |
| `official-agy-tight-reset[-dark].png` | 边界：读数 14 分钟前（仍有效），最紧张的五小时窗口 5 分钟前已重置（只有中文） |
| `official-claude-empty.png` | Claude 上次读数是 40 分钟前，超过 15 分钟算未知 |
| `setup-<阶段>-<语言>[-dark].png` | agy 首次引导卡片，阶段是 `missing`、`login`、`confirm`、`retry`、`checking`，语言是 `zh-Hans` / `en` |
| `claude-setup-<阶段>-<语言>[-dark].png` | Claude 首次引导卡片，阶段同上 |
| `official-settings.png` | 设置页 |
| `official-update.png` / `official-update-failed.png` | 有新版、更新失败时的更新条 |

没带语言后缀的是中文，带 `-en` 的是英文。

**切换条圆点**（改了 `ActivityEffect.swift` 或 `OfficialTabs` 时看）：

```bash
swift run -c release QuotaPet --render-activity-previews build/activity-previews
```

生成 `light-000.png` … `light-107.png`、`dark-000.png` … `dark-107.png`（第 9 帧变成正在用，第 96 帧停止），以及 `reduced-light.png` / `reduced-dark.png`（减弱动态效果）。只抽看几帧：0、9、30、60、96、107。要确认：圆点呼吸约 3.2 秒一个周期、只在圆点后面、不改布局；**菜单栏头像保持静态原图，不能出现轮廓光、背光或活动动画**（2026-12-01 用户确认）。

**宠物美术**（改了 `Pet/`、`Resources/Pets/` 时看）：

```bash
make previews   # 输出到 build/previews/
```

主要看 `pet-sheet[-<形象>].png`（每种表情一行）、`pet-poke[-<形象>].png`（被戳的反应）、`menubar[-<形象>].png`（菜单栏头像）、`styles[-en][-dark].png`（各款并排）。这里的 `popover-*.png` 是旧估算界面的假数据，只作美术参考，不代表正常模式。agy 三款的图另外按 `QuotaPet/README.md`「agy 静态美术与发布」核对。

看的时候检查：文字有没有被截断、对齐和间距对不对、深浅色下是不是都看得清、表情和额度状态对不对得上、没读数时是不是用中性形象。

如果改动影响了 README 首屏配图，就把 `build/official-previews/` 里对应的 `official-{claude,codex,agy}[-en][-dark].png` 复制到 `docs/images/`（只能是合成数据的图）。复制之前先告诉用户。

## 4. 读数解析（改了解析或阶段判断时）

- 先用合成样本：在 `QuotaPetChecks` 或 `Tests/QuotaPetRuntimeTests/` 里加一段假的 CLI 画面、假的 `rate_limits` 记录，覆盖新格式、登录提示、超时、过期等情况。不要读取真实日志、凭据或对话内容来做测试，也不要把真实画面贴进 fixtures。
- `make dump` 只列三家官方入口，不读真实额度，不能拿来对账；旧的 `usage_lab.py` 对账属于估算时代，不要再用。
- 真要确认和账户一致时，启动 App（第 5 步），请用户自己对照：Claude 和 agy 在官方 CLI 里输入 `/usage`，或打开 [Claude 用量页](https://claude.ai/settings/usage)、[Codex 用量页](https://chatgpt.com/codex/settings/usage)。真实数字只在本地看，不写进提交、PR、文档或截图。

## 5. 运行时的行为（预览图看不到的）

能写成测试的先写测试：调度和重试看 `QuotaMonitorTests`，活动判断和自查不误亮看 `ActivityWatchTests`，首次引导看 `AgySetupTests` / `ClaudeSetupTests`，启动方式和 shell 集成用 `scripts/check-shell-integration.py`（只用临时假 CLI、假助手）。

需要真的启动 App 时：

```bash
make run                        # 打包并启动 build/QuotaPet.app；会先关掉正在运行的 QuotaPet，包括 ~/Applications 里装的那个
pgrep -lx QuotaPet              # 确认启动了
defaults read dev.quotapet.app  # 看设置有没有存上（不要打印或转述里面的真实读数缓存）
```

- 正常模式由 `OfficialMenuController` 管：启动后会真的运行官方 CLI 查 Claude 和 agy 的额度。只想看界面时用第 3 步的预览，不要为了看界面反复启动。
- 改了启动方式时，在有图形会话的 Mac 上 `make app` 后跑 `python3 scripts/check-launch-activation.py --run-gui`，它只用临时 App。
- `--demo` 和 `--watch-bundle-id` 只用于旧的演示模式，不能用来验证正常模式。
- 桌面控制拿不到菜单栏 App 的窗口，菜单栏点击、面板弹出、切换条拖动、首次引导按钮要靠人眼看：告诉用户点哪里、应该看到什么。除非用户要求，不要为了截屏去开 computer-use，它又慢又费 token。
- `make run` 会替换掉正在运行的已安装版本。测完提醒一句：`make install` 装上新版（会替换 `~/Applications` 里的 App），或者 `open ~/Applications/QuotaPet.app` 换回原来的。没有用户要求不要 `make install`。

## 6. 汇报

几句话说清楚：编译有没有通过；自检、运行测试、shell 测试各多少项通过（哪项没跑、为什么）；看了哪几张图，看到了什么；哪些没法自己验证（比如菜单栏实际点击、真实安装和登录流程要用户自己看）。
