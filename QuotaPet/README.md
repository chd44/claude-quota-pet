# QuotaPet 开发说明

QuotaPet 启动后立即通过官方 CLI 的交互式 `/usage` 读取 agy 和 Claude 的真实额度，此后每 12 分钟刷新，三家都在后台保持读数，切换页签不清空、不重读；最近一次可用读数缓存在本机设置里，有效期内重启也先显示；只执行专用斜杠命令，不把 `/usage` 交给模型，不调用私有端点。Claude 和 Codex 也显示官方读数（2026-11-20/21 用户同意放开）：Claude 通过官方 Claude Code CLI 的交互式 `/usage` 读取（`--safe-mode --strict-mcp-config --tools ""`，专用空目录，只发这一条斜杠命令，启动时带上代理：终端里已经设了的优先，没有就用 macOS 系统设置里访问 api.anthropic.com 该走的 HTTP 代理（只读开关、地址和端口，不读代理密码；Claude Code 自己的设置里写了代理就以那个为准；SOCKS 和自动配置脚本不支持），给这次查询指定会话编号，读完只删除这个编号的会话文件，共享的会话文件夹保留；CLI 版本过旧、不认这个参数时立即提示更新，不删任何文件；CLI 最后显示的是登录提示时提示登录，屏幕上残留的旧额度文字不算读数），之后每 12 分钟一次；`~/.claude/projects` 里有对话文件写入（只看文件事件，不读内容）时，活动停下 45 秒后自动再读，连续干活时最多每 3 分钟一次；手动刷新两次之间至少 30 秒；读失败（超时、面板没认出）时，有效期内的上一次读数照常显示，并在 1、2、4、8 分钟后重试，最长回到 12 分钟一次；agy 启动时若明确停在登录交互界面直接判为未登录，发出 `/usage` 后只认新出现的登录提示内容，启动横幅里的「not signed in」不算；超过 15 分钟的读数即未知；Codex 逐行解析 `~/.codex` 会话日志，只提取服务器给的 `rate_limits`（百分比和重置时间）、每轮开始记录和用量事件的时间（用来判断正在用），不保存、不展示正文，日志一写入就更新；超过 1 小时的读数仍显示上次的数字，但整体变灰并标明时间，宠物用中性表情。自动跟随正在用的那家（设置页可关，默认开）：Claude 看 `~/.claude/projects` 里会话文件的真实写入和 `~/.claude/history.jsonl`（提交提示词时追加，只看元数据），Codex 看会话日志里每轮的开始记录和用量记录（只取记录类型和时间，带不带额度都算），agy 看 `~/.gemini/antigravity-cli/conversations` 与 `~/.gemini/antigravity/conversations` 里的真实写入（Claude 和 agy 只看文件事件和元数据：文件编号、大小、修改时间和系统的内容代号，不读内容；改权限、只改修改时间、建目录、删除、移走旧文件、只改名字、.DS_Store 等隐藏文件、插件缓存等维护写入不算；整个会话文件夹移进来时核对里面的文件；conversations 是符号链接时跟着它指向的目录），按写入或记录发生的时间算，修改时间在未来的不算，最近 10 分钟有动静的算正在用；同一时刻的按 Claude、Codex、agy 的固定顺序；只有一家时跟它，几家同时在用时跟最近「主动开始」的那家（Codex 新一轮开始、Claude 提交提示词、新建 Claude/agy 会话，新会话按它出生的时间算；已有会话里的后台回复、子任务写入、Codex 子代理和旧任务的用量、旧通知抢不走），只要那家还在用（10 分钟内有动静，长任务也算）就一直跟它，它停下后跟最近有动静的那家；QuotaPet 自己查额度的 CLI 进程运行期间写下的不算主动开始，查询结束后才写的照算；agy 另外逐行读各会话步骤记录 `brain/<会话>/.system_generated/logs/transcript.jsonl` 新追加的行，只看正文（content）之前的来源、类型和时间，正文不解析、不保存：用户自己发的消息（`USER_EXPLICIT`/`USER_INPUT`）算主动开始，回到原会话续聊也认得出，模型回复、系统通知和后台步骤不算（2026-11-22 用户同意放开）；面板或右键菜单开着时不切换，收起后马上按当时的状态补判一次（右键菜单的「立即刷新」刷打开菜单时那家）；重新打开跟随开关、各家读数变化时也会重新判断；手动选择后 10 分钟内不切换；每家最近一次主动开始的时间（只有服务名和时间）记在本机设置里，重启后长任务仍按原来的开始时间排先后；QuotaPet 没运行期间提交的 Claude 提示词、发的 agy 消息即使早于 10 分钟，只要这家在本次运行里有会话写入（启动时仍在写，或之后才恢复写入），也按提交时间算作这家最近一次主动开始（24 小时以内；启动时、第一次查 Claude 额度之前先记下 `history.jsonl` 的修改时间，agy 第一次有会话写入时按 24 小时回看一次步骤记录；只有 QuotaPet 自己查询时 CLI 改写 `history.jsonl` 不算会话写入）；时间在未来的开始记录永久丢弃（先验时间再占保留名额；Codex 的按会话文件名的指纹和记录时间逐条记在本机设置里，最多 512 条、保留 7 天，不存路径和内容，重扫和重启后都不读回来，同一会话之后真正新写的照常算）；QuotaPet 自己查 Claude 额度的起止时间也存在本机，启动时固定上一次运行的那次，本次查询覆盖设置后，重启后的补扫仍不会把那次查询留下的写入当成用户的提示词。agy 有动静时也像 Claude 一样在停下后自动重读。QuotaPet 自己不读凭据和对话内容，不做本机估算；它自己只联网做一件事：每天一次向 GitHub 查询本仓库的最新正式版本号（没拿到答复时有限次退避重试，见下文；两段式：先对 `github.com/chd44/claude-quota-pet/releases/latest` 发不跟随跳转的 HEAD 探测最新 tag，不消耗 `api.github.com` 匿名额度；只有确认有新版或跳转未决时才请求 `api.github.com/repos/chd44/claude-quota-pet/releases/latest` 取 SHA-256 与大小，都不带本机信息，设置页可关，默认开；2026-11-24 用户同意放开检查更新，2026-12-05 用户同意改为两段式），有新版时面板和右键菜单出现更新按钮（跳转已确认有新版但 API 被限流、暂时拿不到安装包信息时按钮也照样出现；查到的新版本号记在本机设置里，重启后按钮还在，装好或 GitHub 说已是最新就清掉），用户点了才从这个仓库的 Release 下载安装包：点「更新」时先按同样的两段式重查一次（最多等 10 秒），装重查到的最新版而不是面板上早先查到的那版（重查没拿到结果或超时就装面板上那版，GitHub 说已是最新就收起按钮，最新版没有可核对的安装包信息就打开最新版发布页；面板上那版还没有安装包信息时也先重查，拿到就直接装，2026-12-14 用户要求；其余 2026-12-06 用户要求），核对大小和 GitHub 给的 SHA-256、解开后核对 App 标识、版本号和签名，退出后由脚本替换并重新打开，失败就还原旧版；任何一项不符（含缺指纹、App 不可写或在系统临时隔离位置）就只打开最新版发布页（`releases/latest`）。查询被 GitHub 限流（429、403 且回复头写明匿名额度已用完或要求稍后再试，或 GitHub JSON 错误体写明次级限流）时，面板和右键菜单说明原因、给出发布页入口和可以重查的时间（按 GitHub 回复头给的恢复时间并结合响应头 `Date` 抵消本机时钟偏差，缺失、已过去或超过 2 小时就按 1 小时），到时间后用户点「重新检查」才再查一次（只由点击触发，不自动重试；查询期间显示检查中、关掉检查开关会取消在途请求，重查遇断网等非限流失败时如实提示并在 1 分钟冷却后可重试）；这个时间记在本机设置里，重启后接着显示，查成功就清掉；已经查到的新版本（含安装失败）不被限流提示盖掉、也不改写限流记录；本机无网时不消耗当天的自动检查窗口；发出去了但没拿到 GitHub 答复（超时、DNS、连不上、TLS、连接中断、5xx）也不算查过，按 15 分钟、30 分钟、1 小时、2 小时退避重试，用完才等第二天（每个 24 小时窗口最多自动检查 1 + 4 轮，每轮一到两个请求；定时器每 15 分钟只比一次本机时间，电脑唤醒 1 分钟后、网络从断开变成连上 15 秒后也各补看一次，没到时间或在退避期就不发请求，唤醒时还没网算无网、不计次数；退避时间和次数记在本机设置里，重启后照样生效，改过时钟或一天以前的记录不当真；跳转已确认有新版而 API 没答复时先显示更新按钮，重试时再补安装包信息；手动重查不动自动重试的记账；2026-12-06 用户同意）；GitHub 答复了但用不上（404、非限流 403、读不懂）照旧不提示，第二天再查。缺少读数、读数过期，或读取失败且没有有效期内的上一次读数时显示未知并使用中性形象；不通过手动选择额度或模拟数据驱动正常模式。Claude 或 agy 缺少官方 CLI、需要初始化或登录时，额度卡片按情况给出官方安装指引、「复制启动命令」（用 QuotaPet 实际找到的 CLI 完整路径，路径里的特殊字符已转义）和「重新检测」，由用户自己安装和登录，QuotaPet 不自动安装 CLI、不代替登录；引导期间每 5 秒只检查本机是否出现 CLI 程序，实际 `/usage` 查询仍至少间隔 30 秒，读到有效额度或满 15 分钟后停止，之后可点「重新检测」再开始，装好后不用重启 QuotaPet；agy CLI 只在 `~/.local/bin`、`~/bin`、`/opt/homebrew/bin`、`/usr/local/bin` 和进程环境里的绝对 PATH 目录查找，Claude CLI 先找独立安装的（`~/.local/bin`、`~/.claude/local`、`/opt/homebrew/bin`、`/usr/local/bin`），再找 Claude 桌面端下载并带 `.verified` 标记的最新一份，都不加载 shell 配置、不搜当前项目目录（2026-12-01 用户同意）。QuotaPet 自己查 Claude 额度时 CLI 写下的 `history.jsonl` 不算活动：不点亮圆点，也不引起补读；查询归属还没确定时先挂起，确认是用户的再补算；同一批里的真实会话写入按它自己的时间算，不被自查写入延长。电脑休眠或切换页签让查询作废时，这次不占正常刷新间隔（失败次数保留），唤醒恢复等待期间正常刷新和首次引导都不提前查询。菜单栏头像只显示静态原图，不加轮廓光、背光或活动动画；切换条上「正在用」（最近 10 分钟有动静，不是实时进程指示灯）的那家圆点带同色呼吸光晕，约 3.2 秒一个周期，系统开了「减弱动态效果」时只亮不呼吸，休眠或面板收起时动画停止（2026-12-01 用户确认）。

## 首次使用：连接 Antigravity 额度

QuotaPet 的反重力额度依赖官方 **agy CLI（命令行工具）**。仅能打开 Antigravity 桌面端，不代表 QuotaPet 所需的 CLI 已安装并初始化。

1. 打开 QuotaPet 的 agy 页签。未找到 CLI 时，在额度卡片中点击「官方安装指引」，按官方步骤安装。
2. 点击「复制启动命令」，粘贴到终端运行，完成首次设置，并登录与桌面端相同的账号。QuotaPet 不代替用户安装或登录。
3. QuotaPet 会检测安装变化，并自动重试读取 `/usage`。只有实际读到有效额度才显示数字，无需重启。首次设置期间每 5 秒检查本机文件，实际查询最短间隔 30 秒；一轮最多持续 15 分钟，超时后可点「重新检测」继续。
4. 仍未成功时，卡片保留具体失败原因；可在终端启动 agy 后输入 `/usage` 检查。

CLI 查找覆盖 `~/.local/bin`、`~/bin`、常见 Homebrew 安装目录，以及 QuotaPet 进程环境中的绝对 PATH 目录；不会加载 shell 配置或搜索当前项目目录。自定义 shell 别名不等于可直接执行的 CLI 文件。

## 首次使用：连接 Claude 额度

Claude 的额度来自官方 Claude Code CLI 的 `/usage`。QuotaPet 优先查找独立安装的 CLI，也识别 Claude 桌面端已下载并带 `.verified` 标记的那份；仅安装桌面端不保证它已准备好。

1. Claude 页签没有额度时，点击「官方安装指引」，按 [Claude Code 官方说明](https://code.claude.com/docs/en/setup#install-claude-code) 安装；已有桌面端的用户也可以先完成 Code 设置。
2. 点击「复制启动命令」，粘贴到终端运行，完成首次确认和登录。命令使用 QuotaPet 实际找到的 CLI 完整路径，桌面端附带程序不在 PATH 中也可以启动。尚未检测到程序时，命令指向官方默认安装位置 `~/.local/bin/claude`。
3. QuotaPet 自动检测并重试。只有读到新鲜、可用的额度才结束引导；安装完成但未登录、查询失败或读数过期均不算成功。仍然失败时，可在该终端输入 `/usage` 检查，也保留浏览器用量入口。

和 agy 相同：引导期间每 5 秒检查一次是否找到程序，实际读取间隔至少 30 秒；休眠、唤醒等待和已有查询期间不另开查询，读到额度或满 15 分钟即结束密集检测。之后可点「重新检测」重新开始。QuotaPet 不自动安装 CLI，也不代替用户登录。

## 活动圆点与菜单栏头像

切换条 `OfficialTabs` 上正在用的那家，圆点由 `ActivityDot`（`Sources/QuotaPet/ActivityEffect.swift`）在原 6pt 圆点后面画同色呼吸光晕，不改布局和点击区域：约 3.2 秒一个周期，「减弱动态效果」开着时只亮不呼吸，休眠或面板收起时停掉计时器。它表示「最近 10 分钟有真实活动」，不是实时进程指示灯；活动结束后暂时仍亮是正常的。QuotaPet 自己查询 Claude `/usage` 产生的历史写入，不点亮圆点，也不引起后续额度补查（`ActivityLedger.lastSessionFinding`、`ActivityWatch`）。

菜单栏头像 `MenuBarLayout.image` 只画静态原图，不接动画驱动，也不加轮廓光、背光或活动动画（2026-12-01 用户确认，不要恢复）。圆点效果可用 `swift run QuotaPet --render-activity-previews <dir>` 渲染 108 帧合成预览查看。

## 正常模式与演示边界

- Claude：[官方用量页](https://claude.ai/settings/usage)。
- Codex：[官方用量页](https://chatgpt.com/codex/settings/usage)。
- agy：[官方 `/usage` 文档](https://antigravity.google/docs/cli/commands/usage)，装有官方桌面 App 时也可以打开它的设置查看额度。启动后及之后每 12 分钟通过官方 CLI 交互式 `/usage` 获取读数（和 Claude 共用 `CLIQuotaMonitor` 调度）。
- Claude：`ClaudeQuotaProbe` 在伪终端里运行官方 Claude Code CLI（固定位置：`~/.local/bin/claude` 等，或桌面端自带且带 `.verified` 的最新版本），用 `VirtualTerminal` 还原屏幕，只在认得的画面上按键（主题、安全须知、只对专用空目录的信任框），读到「Refreshing」消失后的最终面板再由 `ClaudeUsageParser` 解析。agy 和 Claude 共用 `CLIQuotaMonitor` 调度。Codex：`UsageStore` 只跑 `CodexProvider`。不放旧 `ClaudeProvider`，不读 Claude Code 对话日志、不做实时估算，也不接额度提醒。
- `--dump` 只输出入口；`--probe-cli` 拒绝执行。不要为兼容旧参数恢复额度查询。
- `--demo`、`--demo-panel`、`--record-panel-demo`、relay previews、`--render-official-previews` 使用合成数据；`--demo` 是旧界面，`--demo-panel` 是正常模式现在的界面。旧的估算、命令行补查和提醒逻辑只供自检与演示。

「5 小时」不是跨账户不变量。套餐规则及是否存在该窗口以各家官方账户界面为准。agy 使用官方交互式 `/usage`；不得回退为模型提示、CLI 消耗请求、本机日志、第三方中间层或私有端点。

## Codex 重置卡

`CodexResetMonitor` 定时，`CodexResetProbe` 启动官方 Codex CLI，`CodexResetProtocol` 管收发的内容，`CodexResetRow` 画 Codex 页签里那一行。它和额度读数分开：不影响百分比、宠物、菜单栏、自动跟随和活动圆点。

- **启动参数**固定为 `app-server --disable plugins`，只发三条固定消息：`initialize`、`initialized`、`account/rateLimits/read`。不得加入使用重置卡的接口。答复里只取 `availableCount` 和每张卡的 `status`、`expiresAt`，其余不解析、不保存、不写日志。
- **启动限时 10 秒**：启动进程是同步调用，可能被系统卡住，所以放在单独的线程、不握锁。到时间就算这次没读到，按失败重试；迟到的 CLI 启动完立刻结束，不发消息。卡住的线程最多同时留 4 个，到上限后暂停启动，等它们返回再恢复。
- **找 CLI 的顺序**见 `CodexCLILocator.candidates`：先用桌面端自带的，再找独立安装的；不加载 shell 配置，不搜当前项目目录。CLI 所在目录会放到子进程 PATH 最前面，npm 版才找得到 node。没装 CLI，或 Codex 目录下没有 `sessions`（没用过 Codex），就不启动。
- **工作目录**是专用空目录 `~/Library/Application Support/QuotaPet/CodexResetCheck`，里面有东西就不查。一次最多等 20 秒、收 1 MB；结束时先关输入让 CLI 自己退出，不退再结束进程。
- **间隔**：启动时查一次，之后每小时一次；没读到时隔 5、15、30 分钟重试，再回到每小时；查询途中或刚失败时网络恢复，离上次开始满 30 秒就提前重试一次。手动刷新离上次至少 30 秒。睡眠和断网时不查，启动时先等第一次网络状态。
- **缓存**：设置键 `lastCodexResetCredits` 只存张数、到期时间和读取时间，2 小时内有效。关掉设置页的「显示 Codex 重置卡」会取消查询并删掉缓存。
- **显示**：0 张、不适用或还没查完时整行不出现；没读到时写「暂时没读到」，不当成 0 张。

测试用临时的假 CLI 脚本，不运行真正的 `codex`，也不读 `~/.codex`。`--render-official-previews` 会多生成各种情况的 `official-codex-resets-*.png`。

## agy 静态美术与发布

0.4.2（build 15）在 `Resources/Pets/agy` 下包含三款的六张中性 PNG：默认棱镜礼装（Prism Regalia）的 `menu.png` / `panel.png`，反重力飞行员（Zero-G Pilot）的 `pilot-menu.png` / `pilot-panel.png`，绣球花匠（Hydrangea Gardener）的 `gardener-menu.png` / `gardener-panel.png`。每组分别用于菜单栏头像和额度面板半身像。图片在本地加载；有效 agy 真实读数可切换额度状态。切换官方入口时更新，Claude 和 Codex 各自记住选过的形象，切回 agy 也恢复上次 agy 款式。agy 形象参考 ZipZipPipe 的「Gemini 娘」。[角色原设](https://www.bilibili.com/opus/1233069202138464289)

agy 的额度以 Gemini 组为准（`AgyQuotaPresentation.primaryWindow`：这组里用得最多的窗口），菜单栏数字、切换条和宠物表情都用它，面板标题写明是哪个窗口（窗口行上不再另加「菜单栏显示」标签）；面板里仍列出全部模型组。某组每周额度用完时，官方五小时窗口不给百分比，只写「the 5-hour limit does not currently apply」：`AgyQuotaParser` 只认这句官方说明：出现在组内即可（不要求上面有五小时标签），但夹在每周标签和它的进度条之间时不算。认出后这一组只读每周窗口，并把组名记进 `fiveHourDisabledGroups`，面板在这组补一行「五小时窗口 · 暂不适用」（每周窗口过了重置时间就去掉）；其余窗口照常。没有这句时缺窗口仍判未知（0.4.8 及以前会整屏作废并等满 45 秒超时）。三款的补充状态图（刚恢复、歇着、有点慌、有点懵、醒过来中、被戳、闹别扭）都已补齐，「元气满满」「快撑不住」也已重画；提示词见 [design/agy-states](../design/agy-states/README.md)，以后重画仍用 `scripts/import-agy-art.sh` 导入；缺图或登记过的坏图（`OfficialPetChoice.brokenArtDigests`）退回这款的基础图。

`scripts/agy-asset-names.sh` 是打包、归档检查与 CI fixture 共用的唯一清单：三款前缀（空、`pilot-`、`gardener-`）× `menu` / `panel` × 中性或 `energetic` / `tired` / `exhausted` / `sleeping` 后缀，共 30 张必需 PNG；`--optional` 列出 42 张可补充的状态图，有就打包，没有不报错。例如 `pilot-menu-tired.png`。`build-app.sh` 按共享清单显式复制至 App 的 `Contents/Resources/Pets/agy/`，不复制参考图或其他中间产物。`check-release-archive.sh` 在解压后的最终 zip 中检查 30 图存在且格式为 PNG，agy 目录拒绝其他文件，旧形象的 portrait/icon 文件规则保留。发包时还需核对源图与包内图的 SHA-256 一致，并在图形会话查看三款菜单栏和面板实际显示，以及切换服务后是否恢复所选款式。此处版本与图形验收不代表已发布。

## 设置页与自定义形象

设置页 `OfficialSettingsView` 每项一行，说明文字收进 ⓘ（`InfoMark`），只有报错和等系统批准才直接写出来。鼠标停在头像上时，`PetPreviewCard` 盖在下面的设置上，自动轮播这款的全部 `PetState`（十种心情 + 被戳到、闹别扭），每张停 1.3 秒；鼠标在头像或卡片上时，两指滑动或滚轮可以手动翻（`SwipeCatcher` 只在预览可见时接管对应头像或卡片上的滚动手势，`SwipeStepper` 换算成翻几张：左 / 上是下一张，惯性不算），翻过后停 4 秒再接着自动播；排法由「悬停预览」选：「大图」（默认，带她说的话）或「清单」（另列全部状态和对应用量），存在 `petPreviewStyle`；卡片不用嵌套弹窗；鼠标可以移进去，从头像下沿到卡片之间也算在内，在里面停着就一直留着，离开就收起（还在头像那一排时多等 0.3 秒，经过头像之间的空隙不闪），点一下卡片也收起（`PetPreviewHoverTests` 用合成鼠标事件走这几步）。

自定义形象的选择值是 `custom-<claude|codex|agy>-<编号>`：形象三家共用，前缀记下是给哪家选的。`OfficialPetChoice.isAntigravity` 只指 agy 自带的三款，判断是哪家一律用 `entry`。图片和取景在 `~/Library/Application Support/QuotaPet/CustomPets` 中。导入时在后台将首帧转正、缩至最长边不超过 1024 像素，再重新编码。显示时按 `PetCrop` 裁成正方形。没配图的状态用默认图，默认图丢了或菜单图完全透明时用内置形象兜底。预览和测试只用临时文件夹。

`CustomPetStore` 负责导入、缓存和界面状态。`CustomPetFiles` 负责图库文件，只有成功替换 `pets.json` 后，新图和取景才生效。

- 旧记录与首次配图仍可使用 `<编号>-<状态>.png`。换图时使用带 UUID 的新文件名，索引内可选的 `revisions` 按状态标识当前版本。旧版程序不认识新文件名，回退程序前请先备份整个目录。
- 写入图片之前，先把本次涉及的文件登记在 `.pending-images.json`。切换索引前后意外退出，下次读取时以索引为准，只清理已登记、内容校验一致且不再引用的图片。读取与保存会短暂锁定图库目录，避免另一个进程把写到一半的新图当成残留文件。文件锁定或内容变化时，核对后可在设置页重试。
- 某个形象的默认图丢了或打不开时，只影响它自己（`CustomPetStore.isMissing`）：记录和选择都保留，设置页显示问号，点开可以重新选图或删除，放回原文件后恢复；其他形象照常增删改。
- 索引损坏、意外丢失、保存前检测到外部修改，或旧图还没清理完新图就缺失时，暂停写入并保留选择。先备份整个目录，再恢复完整副本，回到设置页点「重试」。不要手动清空索引，也不要根据文件名批量删除图片。若整个目录是有意移除的，可以重启 QuotaPet，把每家记住的自定义形象改回内置形象，再点「重试」重新开始。
- 改名不清图片缓存。换图或调整取景只让对应状态的面板和菜单栏两种尺寸失效。

## 启动方式

正常模式由 `OfficialMenuController` 管理：左键弹出 `OfficialOverviewView`（沿用旧总览的布局与 `UsageBar` 进度条），右键弹出操作菜单；图标不可见时 `reveal()` 改用当前屏幕的浮动面板。面板切换条 `OfficialTabs` 整条只有一颗胶囊：点击直接落位，拖动时按磁吸曲线跟手、过交界轻震，松手停在最近的那家；开了全键盘控制时各格可用 Tab 聚焦，空格 / 回车切换，左右方向键换到相邻那家。三家共用 `RefreshButton`（点了至少转一圈，读取中一直转）；刷新按钮只在点了之后、这次读取结束前转圈（`OfficialPanelState.manualRefreshing`），后台自动读取不转；点刷新的结果由 `RefreshNotice`（QuotaPetCore）判定，在页脚停 4 秒：Claude / agy 要点击之后读到可用读数才算已刷新，30 秒内重复点会提示还要等几秒，Codex 报日志里读数的时间。可用 `swift run QuotaPet --render-official-previews <dir>` 渲染合成读数的面板预览。桌面联动在「宠物菜单 → 启动方式」主动开启，需要时由用户在系统登录项中批准后台助手；成功启用新方式后会关闭旧登录项，待批准时可单独关闭旧选项。

`QuotaPetLauncher` 等待 `NSWorkspace` 进程事件，不循环扫描，不读取额度。只有桌面自动带起的会话随最后一个 Claude/Codex 桌面端关闭；手动或 CLI 唤起后保留运行。退出会暂停桌面自动带起，直到下次手动/CLI 激活。启用与暂停是不同状态。

CLI 集成由用户主动 `source` 当前安装 bundle 的 `Contents/Resources/quotapet-shell.sh`。系统 `/Applications` 与用户 `~/Applications` 均可；不要依赖 PATH 查找助手、写死另一份 App 路径，或自动改用户的 rc 文件。已有 alias/function 不覆盖，CLI 的参数、输入输出、TTY 和退出码必须保持；助手失败不阻塞真实命令。

## 构建与验证

在本目录执行。构建只需 Command Line Tools / SwiftPM；`make check` 里的 `swift test`（`Tests/QuotaPetRuntimeTests`，XCTest）需要完整 Xcode：

```bash
swift build
make check
make app
make dump
make demo
make demo-panel  # 正常模式新界面的假数据演示
make demo-video  # 把它录成中英文视频到 build/demo
make relay-previews
```

在有图形会话的 Mac 上，先用 `make app` 打包，然后运行 `python3 scripts/check-launch-activation.py --run-gui`，可验证随包助手能够冷启动测试 App，并向已打开的同一进程递送第二次终端唤起事件。测试只使用临时 App。

`make check` 依次运行 Swift debug 可执行自检（`swift run QuotaPetChecks`）、运行时 XCTest（`swift test`）、shell 集成测试和历史代码隔离检查（`scripts/check-legacy-imports.py`），使用 `@testable import`，不要加 `-c release`。只有 Command Line Tools、没有 XCTest 时，`swift test` 会失败，可单独运行其余三项，并说明运行测试没跑。

历史估算链路（本机日志估算、换算率学习、命令行补查、用量提醒）在单独的 target `QuotaPetLegacy`，只给 `QuotaPetChecks` 用；App（含演示模式和预览）不依赖它，隔离检查拦住 App、Core、启动助手和运行测试里的任何 import。隔离构建目录宜放在本目录 `.build/` 下，便于图片资源发现。运行前先检查仓库的 `CLAUDE.md` 与当前脚本。

`make app` 生成 `build/QuotaPet.app`，不等于安装或启动。`make install` 是显式安装流程，会替换目标位置的旧 App 并打开新版；先查看 Makefile，不能把它当成无副作用的编译命令。`make release` 生成通用 zip，并要求干净工作树与隐私检查；未获请求不要发布。

推到 main 后，`.github/workflows/release-draft.yml` 会把上一版以来改到 App 本体的提交整理成一份 Release 草稿（版本号读 `Resources/Info.plist`，升级、安装、联网说明照抄上一版正式说明）。发版时在网页上打开草稿：润色中文、补英文、删掉折叠段，拖进 `make release` 生成的 zip 再发布。手动改过的草稿不会再被覆盖。

修改启动逻辑时覆盖桌面关闭、手动保活、CLI 并发激活、待批准登录项与助手失败。shell 集成测试必须用临时假 CLI / 假助手，不启动用户的真实程序。UI 预览须使用合成数据，并检查实际产物。

## 历史与贡献

旧版完整架构、估算实验、重绘说明在[历史开发文档](https://github.com/chd44/claude-quota-pet/blob/8d155d6/QuotaPet/README.md)和[历史 CLAUDE.md](https://github.com/chd44/claude-quota-pet/blob/8d155d6/CLAUDE.md)。历史内容与源码中的旧实现不是正常模式的需求。

请使用合成 fixtures，不提交真实日志、凭据、账户截图或本机绝对路径。不绕过隐私钩子；修改相关规则后运行 `scripts/check-privacy-rules.sh`。反馈与许可证见[首页](../README.md)。
