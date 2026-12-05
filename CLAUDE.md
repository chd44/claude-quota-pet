# CLAUDE.md

本仓库当前产品边界（2026-12-05，0.4.13 / build 26）：正常模式只显示三家的官方读数——Claude 和 agy 通过官方 CLI 的交互式 `/usage`，Codex 取本机会话日志里服务器给的 `rate_limits`；不做本机估算，不读凭据，不保存、不展示对话正文，除每天最多一次向 GitHub 查新版本（被限流时到时间后可由用户点击重查）外不联网。完整规则只维护在下文「官方入口与额度规则」一处，改规则只改那里，不要在这里再复制一份。

## 环境与命令

本机已装完整 Xcode（2026-12-01 确认 27.2），`make check` 里的 `swift test`（XCTest 运行测试）依赖它；只有 Command Line Tools 的机器上 `swift test` 会失败，可单独跑 `swift run QuotaPetChecks`、`python3 scripts/check-shell-integration.py` 和 `python3 scripts/check-legacy-imports.py`，并说明运行测试没跑。这是 macOS 菜单栏 App，构建走 SwiftPM，不要用 `xcodebuild` 或 iOS 模拟器。Swift 命令在 `QuotaPet/` 下运行；SwiftPM 语言模式以 `Package.swift` 为准。

```bash
swift build
make check                    # debug 自检 + swift test + shell 集成测试 + 历史代码隔离检查，不加 -c release
make app                      # 仅构建 bundle
make dump                     # 只列官方入口
make demo                     # 合成额度与动态宠物演示
make relay-previews           # 合成接力预览
```

`--probe-cli`（旧的命令行补查：给模型发请求读响应头）必须拒绝执行，不得恢复。正常模式读 Claude 额度只用交互式 `/usage`（见「官方入口与额度规则」），不发模型请求。`--dump` 不读取真实额度。旧 `usage_lab.py`、providers、估算、提醒与动态心情是历史实验/演示代码，不是正常运行的数据流。不要因兼容旧文档而恢复它们。估算链路在 SwiftPM target `QuotaPetLegacy`（`QuotaPet/Sources/QuotaPetLegacy/`）里，只给自检（`QuotaPetChecks`）用；App（含演示模式和预览）不依赖它，`scripts/check-legacy-imports.py`（在 `make check` 里）拦住任何 import。

构建缓存可放 `QuotaPet/.build/<任务名>`，避免并发争用且保留图片资源发现路径。改代码后运行相称自检；预览使用合成数据并查看产物。`make install` 会安装/替换 App 并打开新版，`make release` 会生成通用包，均不等于只读验证；没有请求不要安装、提交、推送或发布。

## 官方入口与额度规则

- Claude：<https://claude.ai/settings/usage>
- Codex：<https://chatgpt.com/codex/settings/usage>
- agy：<https://antigravity.google/docs/cli/commands/usage>；可打开已安装的 Antigravity 桌面 App，或在官方 CLI 内输入 `/usage`，QuotaPet 启动后及每 12 分钟执行官方 CLI 交互式 `/usage`。

QuotaPet 启动后立即通过官方 CLI 的交互式 `/usage` 读取 agy 和 Claude 的真实额度，此后每 12 分钟刷新，三家都在后台保持读数，切换页签不清空、不重读；最近一次可用读数缓存在本机设置里，有效期内重启也先显示；只执行专用斜杠命令，不把 `/usage` 交给模型，不调用私有端点。Claude 和 Codex 也显示官方读数（2026-11-20/21 用户同意放开）：Claude 通过官方 Claude Code CLI 的交互式 `/usage` 读取（`--safe-mode --strict-mcp-config --tools ""`，专用空目录，只发这一条斜杠命令，给这次查询指定会话编号，读完只删除这个编号的会话文件，共享的会话文件夹保留；CLI 版本过旧、不认这个参数时立即提示更新，不删任何文件；CLI 最后显示的是登录提示时提示登录，屏幕上残留的旧额度文字不算读数），之后每 12 分钟一次；`~/.claude/projects` 里有对话文件写入（只看文件事件，不读内容）时，活动停下 45 秒后自动再读，连续干活时最多每 3 分钟一次；手动刷新两次之间至少 30 秒；读失败（超时、面板没认出）时，有效期内的上一次读数照常显示，并在 1、2、4、8 分钟后重试，最长回到 12 分钟一次；agy 启动时若明确停在登录交互界面直接判为未登录，发出 `/usage` 后只认新出现的登录提示内容，启动横幅里的「not signed in」不算；超过 15 分钟的读数即未知；Codex 逐行解析 `~/.codex` 会话日志，只提取服务器给的 `rate_limits`（百分比和重置时间）、每轮开始记录和用量事件的时间（用来判断正在用），不保存、不展示正文，日志一写入就更新；超过 1 小时的读数仍显示上次的数字，但整体变灰并标明时间，宠物用中性表情。自动跟随正在用的那家（设置页可关，默认开）：Claude 看 `~/.claude/projects` 里会话文件的真实写入和 `~/.claude/history.jsonl`（提交提示词时追加，只看元数据），Codex 看会话日志里每轮的开始记录和用量记录（只取记录类型和时间，带不带额度都算），agy 看 `~/.gemini/antigravity-cli/conversations` 与 `~/.gemini/antigravity/conversations` 里的真实写入（Claude 和 agy 只看文件事件和元数据：文件编号、大小、修改时间和系统的内容代号，不读内容；改权限、只改修改时间、建目录、删除、移走旧文件、只改名字、.DS_Store 等隐藏文件、插件缓存等维护写入不算；整个会话文件夹移进来时核对里面的文件；conversations 是符号链接时跟着它指向的目录），按写入或记录发生的时间算，修改时间在未来的不算，最近 10 分钟有动静的算正在用；同一时刻的按 Claude、Codex、agy 的固定顺序；只有一家时跟它，几家同时在用时跟最近「主动开始」的那家（Codex 新一轮开始、Claude 提交提示词、新建 Claude/agy 会话，新会话按它出生的时间算；已有会话里的后台回复、子任务写入、Codex 子代理和旧任务的用量、旧通知抢不走），只要那家还在用（10 分钟内有动静，长任务也算）就一直跟它，它停下后跟最近有动静的那家；QuotaPet 自己查额度的 CLI 进程运行期间写下的不算主动开始，查询结束后才写的照算；agy 另外逐行读各会话步骤记录 `brain/<会话>/.system_generated/logs/transcript.jsonl` 新追加的行，只看正文（content）之前的来源、类型和时间，正文不解析、不保存：用户自己发的消息（`USER_EXPLICIT`/`USER_INPUT`）算主动开始，回到原会话续聊也认得出，模型回复、系统通知和后台步骤不算（2026-11-22 用户同意放开）；面板或右键菜单开着时不切换，收起后马上按当时的状态补判一次（右键菜单的「立即刷新」刷打开菜单时那家）；重新打开跟随开关、各家读数变化时也会重新判断；手动选择后 10 分钟内不切换；每家最近一次主动开始的时间（只有服务名和时间）记在本机设置里，重启后长任务仍按原来的开始时间排先后；QuotaPet 没运行期间提交的 Claude 提示词、发的 agy 消息即使早于 10 分钟，只要这家在本次运行里有会话写入（启动时仍在写，或之后才恢复写入），也按提交时间算作这家最近一次主动开始（24 小时以内；启动时、第一次查 Claude 额度之前先记下 `history.jsonl` 的修改时间，agy 第一次有会话写入时按 24 小时回看一次步骤记录；只有 QuotaPet 自己查询时 CLI 改写 `history.jsonl` 不算会话写入）；时间在未来的开始记录永久丢弃（先验时间再占保留名额；Codex 的按会话文件名的指纹和记录时间逐条记在本机设置里，最多 512 条、保留 7 天，不存路径和内容，重扫和重启后都不读回来，同一会话之后真正新写的照常算）；QuotaPet 自己查 Claude 额度的起止时间也存在本机，启动时固定上一次运行的那次，本次查询覆盖设置后，重启后的补扫仍不会把那次查询留下的写入当成用户的提示词。agy 有动静时也像 Claude 一样在停下后自动重读。QuotaPet 自己不读凭据和对话内容，不做本机估算；它自己只联网做一件事：每天最多一次向 GitHub 查询本仓库的最新正式版本号（两段式：先对 `github.com/chd44/claude-quota-pet/releases/latest` 发不跟随跳转的 HEAD 探测最新 tag，不消耗 `api.github.com` 匿名额度；只有确认有新版或跳转未决时才请求 `api.github.com/repos/chd44/claude-quota-pet/releases/latest` 取 SHA-256 与大小，都不带本机信息，设置页可关，默认开；2026-11-24 用户同意放开检查更新，2026-12-05 用户同意改为两段式），有新版时面板和右键菜单出现更新按钮（跳转已确认有新版但 API 被限流时直接降级为发布页手动下载），用户点了才从这个仓库的 Release 下载安装包，核对大小和 GitHub 给的 SHA-256、解开后核对 App 标识、版本号和签名，退出后由脚本替换并重新打开，失败就还原旧版；任何一项不符（含缺指纹、App 不可写或在系统临时隔离位置）就只打开发布页。查询被 GitHub 限流（429、403 且回复头写明匿名额度已用完或要求稍后再试，或 GitHub JSON 错误体写明次级限流）时，面板和右键菜单说明原因、给出发布页入口和可以重查的时间（按 GitHub 回复头给的恢复时间并结合响应头 `Date` 抵消本机时钟偏差，缺失、已过去或超过 2 小时就按 1 小时），到时间后用户点「重新检查」才再查一次（只由点击触发，不自动重试；查询期间显示检查中、关掉检查开关会取消在途请求，重查遇断网等非限流失败时如实提示并在 1 分钟冷却后可重试）；这个时间记在本机设置里，重启后接着显示，查成功就清掉；已经查到的新版本（含安装失败）不被限流提示盖掉、也不改写限流记录；本机无网时不消耗当天的自动检查窗口，其他失败照旧不提示，第二天再查。缺少读数、读数过期，或读取失败且没有有效期内的上一次读数时显示未知并使用中性形象；不通过手动选择额度或模拟数据驱动正常模式。Claude 或 agy 缺少官方 CLI、需要初始化或登录时，额度卡片按情况给出官方安装指引、「复制启动命令」（用 QuotaPet 实际找到的 CLI 完整路径，路径里的特殊字符已转义）和「重新检测」，由用户自己安装和登录，QuotaPet 不自动安装 CLI、不代替登录；引导期间每 5 秒只检查本机是否出现 CLI 程序，实际 `/usage` 查询仍至少间隔 30 秒，读到有效额度或满 15 分钟后停止，之后可点「重新检测」再开始，装好后不用重启 QuotaPet；agy CLI 只在 `~/.local/bin`、`~/bin`、`/opt/homebrew/bin`、`/usr/local/bin` 和进程环境里的绝对 PATH 目录查找，Claude CLI 先找独立安装的（`~/.local/bin`、`~/.claude/local`、`/opt/homebrew/bin`、`/usr/local/bin`），再找 Claude 桌面端下载并带 `.verified` 标记的最新一份，都不加载 shell 配置、不搜当前项目目录（2026-12-01 用户同意）。QuotaPet 自己查 Claude 额度时 CLI 写下的 `history.jsonl` 不算活动：不点亮圆点，也不引起补读；查询归属还没确定时先挂起，确认是用户的再补算；同一批里的真实会话写入按它自己的时间算，不被自查写入延长。电脑休眠或切换页签让查询作废时，这次不占正常刷新间隔（失败次数保留），唤醒恢复等待期间正常刷新和首次引导都不提前查询。菜单栏头像只显示静态原图，不加轮廓光、背光或活动动画；切换条上「正在用」（最近 10 分钟有动静，不是实时进程指示灯）的那家圆点带同色呼吸光晕，约 3.2 秒一个周期，系统开了「减弱动态效果」时只亮不呼吸，休眠或面板收起时动画停止（2026-12-01 用户确认）。 不读取第三方额度或凭据，不猜套餐/五小时窗口是否存在（以官方读数里出现的窗口为准；agy 某组每周额度用完、官方写明五小时限制暂不适用时，这组只显示每周窗口并标「五小时窗口 · 暂不适用」，其余窗口照常读出）。旧的估算、命令行补查、提醒等实现只用于合成演示和自检，不得接回正常模式。

五小时限制不适用于所有账户。依据[OpenAI 定价](https://learn.chatgpt.com/docs/pricing)及[Claude Help](https://support.claude.com/en/articles/11647753-how-do-usage-and-length-limits-work)，部分账户没有五小时窗口。套餐变更和切换账号后仍以官方界面为准，正常模式不缓存或推算本地套餐状态。

## 启动与 shell 集成

- 手动打开主程序即可用：左键额度面板，右键操作菜单；新用户不应被静默注册登录项。
- 桌面联动须在「宠物菜单 → 启动方式」主动开启。系统要求批准时提供明确说明/入口；成功切换后注销旧登录项，待批准时保留原选择。
- 后台助手只等待 `NSWorkspace` 事件；不轮询进程、日志或网络。桌面自动带起的主程序随最后一个相关桌面端关闭；手动或 CLI 激活后保活。
- 主动退出暂停桌面自动带起，下一次手动/CLI 激活恢复；后台助手是否启用仍由用户开关控制。
- 用户主动 source 实际 bundle 的 `Contents/Resources/quotapet-shell.sh`，支持 `/Applications` 与 `~/Applications`；不写用户 rc 文件、不从 PATH 选择任意助手、不覆盖既有 alias/function。
- 保留 CLI 参数、标准输入输出、TTY 和退出码；助手失败不阻塞真实 CLI。测试使用临时假程序，覆盖并发唤醒和桌面关闭竞态。

## 隐私与维护

仓库公开。不要读取真实日志/凭据来做测试，不提交 `.jsonl`、真实截图、邮箱或本机路径；使用合成 fixtures。保留 `.githooks` 隐私检查，不使用 `--no-verify` 绕过。发包前验证最终 archive 不含真实数据及本机路径。

功能、命令与启动设置变化时同步 `README.md`、`README.en.md` 和 `QuotaPet/README.md`。当前用法见[开发说明](QuotaPet/README.md)。旧估算架构与美术工作流请查[历史 CLAUDE.md](https://github.com/chd44/claude-quota-pet/blob/8d155d6/CLAUDE.md)，不要把历史行为当成当前需求。

## 什么时候用哪个技能

正常模式不维护模型价格表；`usage_lab.py`（及 `.claude/settings.json` 里放行的 `usage_lab.py` 命令）只用于历史研究，不代表当前数据流。

| 场景 | 技能 |
|---|---|
| 改完代码要确认能用 | `quotapet-verify`（编译 + 自检 + 渲染预览图并查看） |
| 一个功能写完 | `/simplify`；改动较大就用 `/code-review` |
| push 之前 | `/security-review`：重点看有没有联网、读凭据、真实数据进 git |
