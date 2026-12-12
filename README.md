# QuotaPet

[English](README.en.md)

**住在 macOS 菜单栏里的额度小宠物：Claude、Codex、Antigravity (agy) 还剩多少额度，看一眼就知道。用得越多，它越慌。**

<table>
  <tr>
    <td><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/official-claude-dark.png"><img src="docs/images/official-claude.png" width="260" alt="Claude 页：五小时会话和每周额度"></picture></td>
    <td><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/official-codex-dark.png"><img src="docs/images/official-codex.png" width="260" alt="Codex 页"></picture></td>
    <td><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/official-agy-dark.png"><img src="docs/images/official-agy.png" width="260" alt="agy 页：每个模型组的五小时和每周窗口"></picture></td>
  </tr>
</table>

<sub>截图使用合成演示数据。</sub>

**[⬇ 下载最新版](https://github.com/chd44/claude-quota-pet/releases/latest)** · macOS 14 及以上 · 免费开源（MIT）

## 它能做什么

- **三家放在一起看**：Claude、Codex、agy 的五小时窗口和每周额度，菜单栏直接显示百分比，点开看重置时间和用量节奏。
- **宠物跟着额度变表情**：额度宽裕时元气满满，快见底时开始冒汗、发慌，额度恢复后又满血复活。共 11 款二次元形象，可在设置里换，鼠标停在头像上能看到她的全部 12 种状态；也可以点「＋」用自己的图片当宠物。
- **自动跟随你正在用的那家**：在 Claude Code 里提问，它就切到 Claude；开始一轮 Codex，就切到 Codex（可在设置里关掉）。
- **只看官方读数**：Claude 和 agy 通过官方 CLI 的 `/usage` 命令读取，Codex 取本机会话日志里服务器返回的额度字段。不估算，也不猜你的套餐。

## 安装

1. 从 [Releases](https://github.com/chd44/claude-quota-pet/releases/latest) 下载 `QuotaPet-x.y.z.zip`，解压后把 `QuotaPet.app` 拖进「应用程序」。
2. 第一次打开时，macOS 可能提示无法验证开发者（这个 App 没有经过 Apple 公证）。打开「系统设置 → 隐私与安全性」，在页面底部点「仍要打开」；macOS 14 也可以右键 App 选「打开」。
3. 菜单栏出现宠物后：左键看额度，右键打开菜单。想看哪家，就要装好并登录那家的官方 CLI（Claude Code / Codex / agy）；没装的显示「未知」。
4. Claude 或 agy 的 CLI 还没装好、没初始化或没登录时，对应页签的额度卡片会给出「官方安装指引」和「复制启动命令」：按指引安装，把命令粘贴到终端运行并登录，QuotaPet 会自动检测并读出额度，不用重启。仅安装 Antigravity 桌面端不够，agy 需要单独装官方 CLI。QuotaPet 不会替你安装或登录。

之后有新版本时，面板里会出现更新按钮，点一下就会下载、校验并替换。这里的校验只确认安装包和本仓库 GitHub 发布记录一致、签名完整，不能代替 Apple 公证或开发者身份验证。

## 隐私

- **不读**：登录凭据。
- **不留对话内容**：判断「正在用哪家」时，Claude 只看会话文件的写入时间、大小这类元数据；agy 另读步骤记录里正文之前的来源、类型和时间，正文不解析；Codex 会逐行解析会话日志的 JSON，只取事件类型、时间和服务器给的额度字段。三家的对话正文都不保存、不展示。
- **自定义形象的图片只存本机**。图片会重新编码到 `~/Library/Application Support/QuotaPet/CustomPets`，去掉拍摄地点等信息，不记录原文件路径，也不上传。默认名字取自文件名，可以修改。删除形象时会一起删除本机副本。如果文件被锁定或已被替换，设置页会提示你核对后重试。某个形象的图片丢了时，设置页会标上问号，可以重新选图或删除，不影响其他形象。若图库的记录读不出来，应用会暂停写入以保护原文件。
- **不发**：不向模型发请求，也不调用私有接口。
- **唯一的联网**：每天一次向 GitHub 查询本仓库的最新版本号（网络不通时有限次重试），不带任何本机信息，可以在设置里关掉；被 GitHub 限流时，面板会说明原因，限流解除后可以手动再查一次。
- 代码全部开源。下面「完整行为说明」逐条列出了读哪些文件、多久刷新一次。

agy 的三款形象参考了 ZipZipPipe 的「Gemini 娘」（[角色原设](https://www.bilibili.com/opus/1233069202138464289)）。本项目与 Anthropic、OpenAI、Google 均无隶属关系。

<details>
<summary><b>完整行为说明</b>（刷新频率、自动跟随规则、读哪些文件）</summary>

QuotaPet 启动后立即通过官方 CLI 的交互式 `/usage` 读取 agy 和 Claude 的真实额度，此后每 12 分钟刷新，三家都在后台保持读数，切换页签不清空、不重读；最近一次可用读数缓存在本机设置里，有效期内重启也先显示；只执行专用斜杠命令，不把 `/usage` 交给模型，不调用私有端点。Claude 和 Codex 也显示官方读数（2026-11-20/21 用户同意放开）：Claude 通过官方 Claude Code CLI 的交互式 `/usage` 读取（`--safe-mode --strict-mcp-config --tools ""`，专用空目录，只发这一条斜杠命令，给这次查询指定会话编号，读完只删除这个编号的会话文件，共享的会话文件夹保留；CLI 版本过旧、不认这个参数时立即提示更新，不删任何文件；CLI 最后显示的是登录提示时提示登录，屏幕上残留的旧额度文字不算读数），之后每 12 分钟一次；`~/.claude/projects` 里有对话文件写入（只看文件事件，不读内容）时，活动停下 45 秒后自动再读，连续干活时最多每 3 分钟一次；手动刷新两次之间至少 30 秒；读失败（超时、面板没认出）时，有效期内的上一次读数照常显示，并在 1、2、4、8 分钟后重试，最长回到 12 分钟一次；agy 启动时若明确停在登录交互界面直接判为未登录，发出 `/usage` 后只认新出现的登录提示内容，启动横幅里的「not signed in」不算；超过 15 分钟的读数即未知；Codex 逐行解析 `~/.codex` 会话日志，只提取服务器给的 `rate_limits`（百分比和重置时间）、每轮开始记录和用量事件的时间（用来判断正在用），不保存、不展示正文，日志一写入就更新；超过 1 小时的读数仍显示上次的数字，但整体变灰并标明时间，宠物用中性表情。自动跟随正在用的那家（设置页可关，默认开）：Claude 看 `~/.claude/projects` 里会话文件的真实写入和 `~/.claude/history.jsonl`（提交提示词时追加，只看元数据），Codex 看会话日志里每轮的开始记录和用量记录（只取记录类型和时间，带不带额度都算），agy 看 `~/.gemini/antigravity-cli/conversations` 与 `~/.gemini/antigravity/conversations` 里的真实写入（Claude 和 agy 只看文件事件和元数据：文件编号、大小、修改时间和系统的内容代号，不读内容；改权限、只改修改时间、建目录、删除、移走旧文件、只改名字、.DS_Store 等隐藏文件、插件缓存等维护写入不算；整个会话文件夹移进来时核对里面的文件；conversations 是符号链接时跟着它指向的目录），按写入或记录发生的时间算，修改时间在未来的不算，最近 10 分钟有动静的算正在用；同一时刻的按 Claude、Codex、agy 的固定顺序；只有一家时跟它，几家同时在用时跟最近「主动开始」的那家（Codex 新一轮开始、Claude 提交提示词、新建 Claude/agy 会话，新会话按它出生的时间算；已有会话里的后台回复、子任务写入、Codex 子代理和旧任务的用量、旧通知抢不走），只要那家还在用（10 分钟内有动静，长任务也算）就一直跟它，它停下后跟最近有动静的那家；QuotaPet 自己查额度的 CLI 进程运行期间写下的不算主动开始，查询结束后才写的照算；agy 另外逐行读各会话步骤记录 `brain/<会话>/.system_generated/logs/transcript.jsonl` 新追加的行，只看正文（content）之前的来源、类型和时间，正文不解析、不保存：用户自己发的消息（`USER_EXPLICIT`/`USER_INPUT`）算主动开始，回到原会话续聊也认得出，模型回复、系统通知和后台步骤不算（2026-11-22 用户同意放开）；面板或右键菜单开着时不切换，收起后马上按当时的状态补判一次（右键菜单的「立即刷新」刷打开菜单时那家）；重新打开跟随开关、各家读数变化时也会重新判断；手动选择后 10 分钟内不切换；每家最近一次主动开始的时间（只有服务名和时间）记在本机设置里，重启后长任务仍按原来的开始时间排先后；QuotaPet 没运行期间提交的 Claude 提示词、发的 agy 消息即使早于 10 分钟，只要这家在本次运行里有会话写入（启动时仍在写，或之后才恢复写入），也按提交时间算作这家最近一次主动开始（24 小时以内；启动时、第一次查 Claude 额度之前先记下 `history.jsonl` 的修改时间，agy 第一次有会话写入时按 24 小时回看一次步骤记录；只有 QuotaPet 自己查询时 CLI 改写 `history.jsonl` 不算会话写入）；时间在未来的开始记录永久丢弃（先验时间再占保留名额；Codex 的按会话文件名的指纹和记录时间逐条记在本机设置里，最多 512 条、保留 7 天，不存路径和内容，重扫和重启后都不读回来，同一会话之后真正新写的照常算）；QuotaPet 自己查 Claude 额度的起止时间也存在本机，启动时固定上一次运行的那次，本次查询覆盖设置后，重启后的补扫仍不会把那次查询留下的写入当成用户的提示词。agy 有动静时也像 Claude 一样在停下后自动重读。QuotaPet 自己不读凭据和对话内容，不做本机估算；它自己只联网做一件事：每天一次向 GitHub 查询本仓库的最新正式版本号（没拿到答复时有限次退避重试，见下文；两段式：先对 `github.com/chd44/claude-quota-pet/releases/latest` 发不跟随跳转的 HEAD 探测最新 tag，不消耗 `api.github.com` 匿名额度；只有确认有新版或跳转未决时才请求 `api.github.com/repos/chd44/claude-quota-pet/releases/latest` 取 SHA-256 与大小，都不带本机信息，设置页可关，默认开；2026-11-24 用户同意放开检查更新，2026-12-05 用户同意改为两段式），有新版时面板和右键菜单出现更新按钮（跳转已确认有新版但 API 被限流时直接降级为发布页手动下载），用户点了才从这个仓库的 Release 下载安装包：点「更新」时先按同样的两段式重查一次（最多等 10 秒），装重查到的最新版而不是面板上早先查到的那版（重查没拿到结果或超时就装面板上那版，GitHub 说已是最新就收起按钮，最新版没有可核对的安装包信息就打开最新版发布页；2026-12-06 用户要求），核对大小和 GitHub 给的 SHA-256、解开后核对 App 标识、版本号和签名，退出后由脚本替换并重新打开，失败就还原旧版；任何一项不符（含缺指纹、App 不可写或在系统临时隔离位置）就只打开最新版发布页（`releases/latest`）。查询被 GitHub 限流（429、403 且回复头写明匿名额度已用完或要求稍后再试，或 GitHub JSON 错误体写明次级限流）时，面板和右键菜单说明原因、给出发布页入口和可以重查的时间（按 GitHub 回复头给的恢复时间并结合响应头 `Date` 抵消本机时钟偏差，缺失、已过去或超过 2 小时就按 1 小时），到时间后用户点「重新检查」才再查一次（只由点击触发，不自动重试；查询期间显示检查中、关掉检查开关会取消在途请求，重查遇断网等非限流失败时如实提示并在 1 分钟冷却后可重试）；这个时间记在本机设置里，重启后接着显示，查成功就清掉；已经查到的新版本（含安装失败）不被限流提示盖掉、也不改写限流记录；本机无网时不消耗当天的自动检查窗口；发出去了但没拿到 GitHub 答复（超时、DNS、连不上、TLS、连接中断、5xx）也不算查过，按 15 分钟、30 分钟、1 小时、2 小时退避重试，用完才等第二天（每个 24 小时窗口最多自动检查 1 + 4 轮，每轮一到两个请求；定时器每 15 分钟只比一次本机时间，电脑唤醒 1 分钟后、网络从断开变成连上 15 秒后也各补看一次，没到时间或在退避期就不发请求，唤醒时还没网算无网、不计次数；退避时间和次数记在本机设置里，重启后照样生效，改过时钟或一天以前的记录不当真；跳转已确认有新版而 API 没答复时先显示去发布页的按钮，重试时再补安装包信息；手动重查不动自动重试的记账；2026-12-06 用户同意）；GitHub 答复了但用不上（404、非限流 403、读不懂）照旧不提示，第二天再查。缺少读数、读数过期，或读取失败且没有有效期内的上一次读数时显示未知并使用中性形象；不通过手动选择额度或模拟数据驱动正常模式。Claude 或 agy 缺少官方 CLI、需要初始化或登录时，额度卡片按情况给出官方安装指引、「复制启动命令」（用 QuotaPet 实际找到的 CLI 完整路径，路径里的特殊字符已转义）和「重新检测」，由用户自己安装和登录，QuotaPet 不自动安装 CLI、不代替登录；引导期间每 5 秒只检查本机是否出现 CLI 程序，实际 `/usage` 查询仍至少间隔 30 秒，读到有效额度或满 15 分钟后停止，之后可点「重新检测」再开始，装好后不用重启 QuotaPet；agy CLI 只在 `~/.local/bin`、`~/bin`、`/opt/homebrew/bin`、`/usr/local/bin` 和进程环境里的绝对 PATH 目录查找，Claude CLI 先找独立安装的（`~/.local/bin`、`~/.claude/local`、`/opt/homebrew/bin`、`/usr/local/bin`），再找 Claude 桌面端下载并带 `.verified` 标记的最新一份，都不加载 shell 配置、不搜当前项目目录（2026-12-01 用户同意）。QuotaPet 自己查 Claude 额度时 CLI 写下的 `history.jsonl` 不算活动：不点亮圆点，也不引起补读；查询归属还没确定时先挂起，确认是用户的再补算；同一批里的真实会话写入按它自己的时间算，不被自查写入延长。电脑休眠或切换页签让查询作废时，这次不占正常刷新间隔（失败次数保留），唤醒恢复等待期间正常刷新和首次引导都不提前查询。菜单栏头像只显示静态原图，不加轮廓光、背光或活动动画；切换条上「正在用」（最近 10 分钟有动静，不是实时进程指示灯）的那家圆点带同色呼吸光晕，约 3.2 秒一个周期，系统开了「减弱动态效果」时只亮不呼吸，休眠或面板收起时动画停止（2026-12-01 用户确认）。

左键点菜单栏宠物打开额度面板，右键打开操作菜单（官方入口、宠物形象、启动方式、语言、退出）。面板顶部是宠物和当前状态，下面用 Claude / Codex / agy 切换条选择查看哪家（点一下，或按住胶囊左右拖，松手吸到最近的那家），宠物和菜单栏也跟着这家。agy 页按官方 `/usage` 把每个模型组的五小时和每周窗口都画成进度条，数字是「已用 = 100 − 官方剩余」；某组每周额度用完后，官方不再给这组的五小时百分比，面板在这组标「五小时窗口 · 暂不适用」，其余窗口照常显示；菜单栏和切换条上的 agy 数字取 Gemini 组里用得最多的窗口，面板标题写明是哪个窗口（75% 起标橙、90% 起标红）。Claude 和 Codex 页沿用旧版卡片：官方百分比、读数时间、重置时间、平均节奏，以及按官方读数算的速度；没有可用读数时显示未知并给官方用量页按钮；Claude 和 agy 页按缺 CLI、要初始化或登录、正在读、没读到分别给出指引，附「官方安装指引」「复制启动命令」「重新检测」。切换条上正在用的那家（最近 10 分钟有动静）圆点会轻轻呼吸发光；菜单栏头像保持静态。面板右上的刷新按钮马上重读这家（Claude 和 agy 两次之间至少 30 秒），点了之后箭头一直转到读完（后台自动读取时不转），读完在页脚显示几秒结果：已刷新、没读到（附原因）或还要等几秒；齿轮打开设置页（宠物形象、菜单栏、启动方式、语言、更新），每项一行，说明收在 ⓘ 里；鼠标停在某个头像上，下方会自动播放这款的全部状态，鼠标可以移到预览上，两指左右、上下滑动或滚动滚轮手动翻，点一下就收起，「悬停预览」可以选「大图」或「清单」（另外列出全部状态和对应的用量）。每家头像末尾的「＋」可以加自定义形象：选一张图，拖动和缩放取景，还可以给不同状态各配一张，没配的用默认图；加好的形象三家都能选用，头像右上角的铅笔进编辑页。Claude 和 Codex 各自记住选过的形象，切回 agy 也恢复上次选择的款式。可以在「宠物形象」里选择三款 agy 形象：默认的棱镜礼装（Prism Regalia）、反重力飞行员（Zero-G Pilot）、绣球花匠（Hydrangea Gardener）。0.4.2（build 15）包含三款共 30 张本地 PNG（6 张中性图与 24 张额度状态图）；之后每款补齐到 12 种表情（平时、四个额度档位、刚恢复、歇着、有点慌、有点懵、醒过来中，以及被戳、闹别扭），重画了「元气满满」「快撑不住」，共 72 张；参考了 ZipZipPipe 的「Gemini 娘」。[角色原设](https://www.bilibili.com/opus/1233069202138464289)

</details>

| 服务 | 官方查看入口 |
|---|---|
| Claude | [设置 → 用量](https://claude.ai/settings/usage) |
| Codex | [设置 → 用量](https://chatgpt.com/codex/settings/usage) |
| Antigravity（agy） | [官方 `/usage` 文档](https://antigravity.google/docs/cli/commands/usage)，在 agy CLI 中输入 `/usage` 查看当前账户 |

网页由默认浏览器打开，登录和实际读数由官方页面负责。安装了 Antigravity 时可直接打开官方 App，在设置里查看用量。终端用户可打开 `/usage` 的官方说明。

## 为什么不固定显示「5 小时」

套餐和账户规则会变，五小时窗口并不适用于所有人。按 2026-11-20 核验的[OpenAI 定价说明](https://learn.chatgpt.com/docs/pricing)，Codex Pro 当前没有五小时限制；[Claude Help](https://support.claude.com/en/articles/11647753-how-do-usage-and-length-limits-work) 也说明已验证的 Ultra 账户没有五小时限制。具体限制以当前账户的官方用量页为准。

QuotaPet 不猜测套餐、额度窗口和百分比，不把过期读数当作当前额度。切换账号后只看新账号的读数；升级或降级以官方页面为准。agy 仅使用上述官方 CLI 交互式命令；不使用中间服务、内部接口或本机日志替代。

## 使用与启动

需要 macOS 14 或以上。下载后将 App 放入 `/Applications` 或 `~/Applications`，手动打开即可使用。不会自动替新用户打开登录项。

菜单栏里找不到正在运行的宠物时，在 Finder 里再次打开 QuotaPet：图标可见时在它下面弹出额度面板；被刘海或其他图标挤掉时，同一个面板会浮现在当前屏幕右上角。

- 桌面联动需要主动在「宠物菜单 → 启动方式」开启；系统要求时，在登录项设置中批准后台助手。
- 助手通过 `NSWorkspace` 事件等待 Claude/Codex 桌面端启动，不循环扫描进程，也不查询额度。桌面自动带起的主程序在最后一个相关桌面端退出后关闭；手动或 CLI 唤起的程序保留运行。
- 额度面板可随时手动打开。开启桌面联动成功后，会关闭旧版主程序的登录自启；若 macOS 要求批准，旧设置先保留，可从菜单单独关闭。
- 点「退出」会暂停桌面自动带起；再次手动或 CLI 唤起后恢复。是否启用后台助手仍由启动方式开关决定。

终端用户可在当前交互式 bash/zsh 会话中，主动加载**实际安装的 bundle** 内脚本，例如：

```bash
source "/Applications/QuotaPet.app/Contents/Resources/quotapet-shell.sh"
# 如果装在用户 Applications，改用这一条：
source "$HOME/Applications/QuotaPet.app/Contents/Resources/quotapet-shell.sh"
```

脚本只在运行 `claude` / `codex` 时请求唤起 QuotaPet，保留参数、标准输入输出和返回码；已有同名 alias/function 时会跳过并提示。不会修改 `.zshrc`、`.bashrc` 等启动文件，也不会调用官方 CLI 查询额度。

## 构建与验证

构建只需 SwiftPM + Command Line Tools；`make check` 里的运行测试（`swift test`，用 XCTest）需要完整 Xcode，只有 Command Line Tools 时可分别运行 `swift run QuotaPetChecks`、`python3 scripts/check-shell-integration.py` 和 `python3 scripts/check-legacy-imports.py`。在仓库的 `QuotaPet/` 目录执行：

```bash
swift build
make check
make app       # 生成 build/QuotaPet.app
make dump      # 只列官方入口，不读取真实额度
make demo      # 合成数据演示，不代表当前账户
make relay-previews  # 合成数据接力预览
```

`--probe-cli` 已禁用并拒绝执行，不会发出探测请求。`--demo` 和 relay previews 保留旧额度界面的假数据演示；旧截图不能视为正常模式或真实读数。详见[开发说明](QuotaPet/README.md)。

## 历史、贡献与许可证

原日志估算、额度提醒、动态宠物等设计保留在[历史 README](https://github.com/chd44/claude-quota-pet/blob/8d155d6/README.md)，不代表当前正常模式；[产品规划](docs/PRODUCT_PLAN.md) 已注明新边界。旧实验脚本与核心逻辑供历史研究、自检和合成演示，不接入正常模式。

欢迎[反馈问题](https://github.com/chd44/claude-quota-pet/issues/new?template=feedback.yml)或提交 PR。请说明触发条件，使用合成测试数据，不提交真实日志、凭据或账户截图；修改后运行相关自检。项目与 Anthropic、OpenAI、Google 均无隶属关系。

[MIT License](LICENSE)
