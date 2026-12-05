# QuotaPet

[中文](README.md)

**A tiny pet in your macOS menu bar that shows how much Claude, Codex and Antigravity (agy) quota you have left. The more you use, the more it panics.**

<table>
  <tr>
    <td><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/official-claude-en-dark.png"><img src="docs/images/official-claude-en.png" width="260" alt="Claude page: 5-hour session and weekly quota"></picture></td>
    <td><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/official-codex-en-dark.png"><img src="docs/images/official-codex-en.png" width="260" alt="Codex page"></picture></td>
    <td><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/official-agy-en-dark.png"><img src="docs/images/official-agy-en.png" width="260" alt="agy page: 5-hour and weekly windows for each model group"></picture></td>
  </tr>
</table>

<sub>Screenshots use synthetic demo data.</sub>

**[⬇ Download the latest release](https://github.com/chd44/claude-quota-pet/releases/latest)** · macOS 14 or later · Free and open source (MIT)

## What it does

- **All three in one place**: 5-hour and weekly quotas for Claude, Codex and agy, with the percentage right in the menu bar. Click for reset times and your pace.
- **A pet that reacts to your quota**: cheerful when you have plenty, sweating and nervous as you run low, back to full energy after a reset. 11 anime-style pets to choose from in Settings.
- **Follows what you're using**: send a prompt in Claude Code and it switches to Claude; start a Codex turn and it switches to Codex (can be turned off in Settings).
- **Official numbers only**: Claude and agy are read through each official CLI's `/usage` command; Codex uses the quota fields its server writes into local session logs. No estimates, no guessing your plan.

## Install

1. Download `QuotaPet-x.y.z.zip` from [Releases](https://github.com/chd44/claude-quota-pet/releases/latest), unzip it and drag `QuotaPet.app` into Applications.
2. On first launch macOS may say it can't verify the developer (the app is not notarized by Apple). Open **System Settings → Privacy & Security** and click **Open Anyway** near the bottom; on macOS 14 you can also right-click the app and choose **Open**.
3. Once the pet appears in the menu bar, left-click for quotas and right-click for the menu. To see a service, install and sign in to its official CLI (Claude Code / Codex / agy); services that aren't set up show as unknown.
4. If the Claude or agy CLI is missing, not set up yet or signed out, that service's quota card offers **Install guide** and **Copy start command**: install it, paste the command into Terminal, sign in, and QuotaPet detects it and reads your quota without a relaunch. The Antigravity desktop app alone is not enough; agy needs its official CLI. QuotaPet never installs anything or signs in for you.

When a new version is out, an update button appears in the panel; one click downloads, verifies and installs it. The check only confirms that the download matches this repository's GitHub release and that its signature is intact; it is not a substitute for Apple notarization or developer identity verification.

## Privacy

- **Never reads** your credentials.
- **Keeps no conversation content**: to tell which service you're using, it looks only at file metadata such as write times and sizes for Claude; for agy it also reads the source, type and time that precede the content in step logs, never parsing the content; for Codex it parses each session-log line as JSON and keeps only the event type, time and the quota fields the server reports. Message text from any service is never stored or shown.
- **Never sends** requests to a model or calls private endpoints.
- **Its only network access**: at most once a day it asks GitHub for this repository's latest version number, sending nothing about your Mac. If GitHub rate-limits it, you can check again by hand once the limit lifts. You can turn this off in Settings.
- Everything is open source. “Full behaviour details” below lists exactly which files are read and how often.

The three agy pets are inspired by ZipZipPipe's Gemini catgirl ([original character design](https://www.bilibili.com/opus/1233069202138464289)). This project is not affiliated with Anthropic, OpenAI, or Google.

<details>
<summary><b>Full behaviour details</b> (refresh timing, follow rules, which files are read)</summary>

At startup QuotaPet reads agy and Claude usage through each official CLI’s interactive `/usage` command, then refreshes every 12 minutes; all three services keep their readings in the background, so switching tabs never clears or reloads them, and the last usable reading is cached locally so a relaunch within its validity shows it at once. It executes only that dedicated slash command, never sends `/usage` to a model, and never calls private endpoints. Claude and Codex show official readings too: QuotaPet runs the official Claude Code CLI’s interactive `/usage` (`--safe-mode --strict-mcp-config --tools ""` in a dedicated empty folder, sending only that slash command and giving the query its own session ID and deleting only that session’s file afterwards, keeping the shared session folder; if the CLI is too old for that option it reports this at once and deletes nothing; if the CLI’s last screen is a sign-in prompt it asks you to sign in, and leftover usage text on screen is not taken as a reading), then every 12 minutes, and again 45 seconds after Claude Code activity stops (it watches only file events in `~/.claude/projects`, never contents; at most every 3 minutes during continuous work); manual refreshes are at least 30 seconds apart; if a read fails (timeout or unrecognised panel), the previous reading stays while still valid and the read is retried after 1, 2, 4 and 8 minutes, then every 12 minutes; for agy an explicit startup login menu counts immediately, and after `/usage` is sent only newly appeared sign-in prompt content counts, not the “not signed in” in its start-up banner; a reading older than 15 minutes is unknown. For Codex it parses the local session logs line by line and extracts only the `rate_limits` (percentages and reset times) its server reports and the times of turn-start and usage events (to tell it is in use), without storing or showing any message text, updating whenever the logs change; a reading older than an hour still shows its numbers, greyed out with its age, and the pet stays neutral. It follows the service in use (switchable in Settings, on by default): real writes to Claude Code session files in `~/.claude/projects` plus `~/.claude/history.jsonl` (appended when a prompt is submitted; metadata only), each Codex turn recorded in its session logs (only the record type and time, with or without quota data), and real writes in `~/.gemini/antigravity-cli/conversations` and `~/.gemini/antigravity/conversations` for agy count as activity within 10 minutes, timed by when the write or record happened (for Claude and agy it checks only file events and metadata — file ID, size, modification time and the system’s content generation ID — never contents; permission changes, modification-time-only touches, new folders, deletions, moving old files out, pure renames, hidden files such as .DS_Store, and maintenance writes such as plugins or caches don’t count; a whole session folder moved in is checked file by file; a symlinked conversations folder is followed; modification times in the future don’t count; ties go to Claude, Codex, agy in that order); with one service active it follows that one, with several it follows the one the user most recently started something in (a new Codex turn, a submitted Claude prompt, a new Claude or agy session, timed by when the session was created; background replies, subagent writes, Codex sub-agents and old-task usage, and late notifications can’t take it back) for as long as that service stays active (activity within 10 minutes, long tasks included), then falls back to the latest activity; writes made while QuotaPet’s own usage query process is running never count as a start, writes after it ends do; for agy it also reads newly appended lines of each conversation’s step log `brain/<conversation>/.system_generated/logs/transcript.jsonl`, looking only at the source, type and time that precede the content (the content is never parsed or stored): a message the user sent (`USER_EXPLICIT`/`USER_INPUT`) counts as a start, including when continuing an existing conversation, while model replies, system notices and background steps don’t; it never switches while the panel or the right-click menu is open (it re-checks as soon as they close, and again when you turn following back on or a reading changes; the menu’s Refresh Now refreshes the service shown when the menu opened), or within 10 minutes of a manual choice. The time of each service’s latest active start (service name and time only) is kept in local settings, so a long task keeps its original start order after a restart; a Claude prompt submitted or an agy message sent while QuotaPet was not running still counts as that service’s latest active start at its submission time, even if older than 10 minutes, once that service has session writes during this run (still writing at startup, or resuming later), within 24 hours (at startup, before the first Claude usage query, QuotaPet notes the modification time of `history.jsonl`; agy step records are searched once with a 24-hour look-back at its first session write; the CLI rewriting `history.jsonl` during QuotaPet’s own query is not a session write); start records dated in the future are dropped for good (time is checked before a record takes a kept slot; for Codex each dropped record is remembered in local settings by a fingerprint of its session file name plus its time, at most 512 for 7 days, with no paths or contents, so neither a rescan nor a restart reads it back, while genuinely new records in that session still count); the start and end times of QuotaPet’s own Claude queries are kept locally too, and the previous run’s query is pinned at startup, so even after this run’s query overwrites the setting, writes left by the previous query are not taken for a user prompt after a restart. agy is also re-read after its activity stops. QuotaPet itself reads no credentials or conversation content and estimates nothing locally. Its only network access is checking for updates: at most once a day it asks GitHub for this repository’s latest release version (nothing about your Mac is sent; can be turned off in Settings, on by default). When there’s a new version, an update button appears in the panel and the menu; only after you click it does QuotaPet download the release zip, check its size and GitHub’s SHA-256, check the unpacked app’s identifier, version and signature, then quit, swap in the new version and reopen (restoring the old one if the swap fails). If anything doesn’t match, it just opens the release page. If GitHub rate-limits the check (403/429 with headers saying the anonymous quota is used up or asking to retry later), the panel and the menu say so, offer the release page and show when you can check again (GitHub’s reset time from the headers, or one hour if it is missing, past or more than two hours away); after that time, clicking **Check again** queries once more (only on click, never retried automatically; at least a minute between clicks while a check runs or returns nothing). That time is kept in local settings so the notice survives a restart, and is cleared after a successful check; a version already found is never replaced by the notice; other failures stay silent and are retried the next day. Missing or expired readings, and failed reads with no still-valid previous reading, are unknown and use the neutral appearance; manually selected quotas and simulated data never drive normal mode. When the Claude or agy CLI is missing, needs first-run setup or needs sign-in, the quota card shows what to do next with **Install guide**, **Copy start command** (the full path of the CLI QuotaPet actually found, safely quoted) and **Check again**; you install and sign in yourself, and QuotaPet never installs a CLI or signs in for you. During setup it checks every 5 seconds only whether the CLI file has appeared, while real `/usage` reads stay at least 30 seconds apart; it stops after a valid reading or 15 minutes, **Check again** starts another round, and no relaunch is needed after installing. The agy CLI is looked up only in `~/.local/bin`, `~/bin`, `/opt/homebrew/bin`, `/usr/local/bin` and absolute directories in the app’s own PATH; the Claude CLI is looked up first as a standalone install (`~/.local/bin`, `~/.claude/local`, `/opt/homebrew/bin`, `/usr/local/bin`), then as the newest copy downloaded by the Claude desktop app with a `.verified` marker. Shell profiles are never loaded and the current project folder is never searched. `history.jsonl` writes made by QuotaPet’s own Claude usage query don’t count as activity: they neither light the dot nor trigger another read. While it’s unclear whether a write came from the query it is held, and counted later if it turns out to be yours; real session writes in the same batch keep their own time and are not extended by the query’s write. A query cancelled by sleep or a tab switch doesn’t use up the normal refresh interval (the failure count is kept), and while waiting to recover after wake neither normal refreshes nor setup checks start a query early. The menu-bar pet is the static original image, with no outline glow, backlight or activity animation. In the switcher, the dot of each service in use (activity in the last 10 minutes, not a live process indicator) has a soft breathing glow in its colour, about one cycle every 3.2 seconds; with Reduce Motion on it glows without breathing, and the animation stops during sleep or while the panel is closed.

Left-click the menu-bar pet for the usage panel; right-click for actions (official links, pet appearance, startup, language, quit). The panel shows the pet and current state on top, then a Claude / Codex / agy switcher (click a segment, or press and drag the capsule; it snaps to the nearest service on release); the pet and menu bar follow the service you pick. The agy page draws every 5-hour and weekly window of each model group from the official `/usage` as a progress bar, shown as used = 100 − official remaining; once a group has used up its weekly limit, agy stops giving that group a 5-hour percentage, so the panel marks its 5-hour window **Not in effect** and still shows every other window; the agy number in the menu bar and switcher comes from the most-used window in the Gemini group, named in the panel headline (orange from 75%, red from 90%). The Claude and Codex pages use the original cards: official percentage, reading time, reset time, even-pace marker and the rate computed from official readings; without a usable reading they show unknown and a button to the official usage page. The Claude and agy pages give specific guidance for a missing CLI, first-run setup or sign-in, a read in progress, or no reading yet, with **Install guide**, **Copy start command** and **Check again**. In the switcher, the dot of each service in use (activity in the last 10 minutes) breathes with a soft glow; the menu-bar pet stays still. The refresh button at the top right reads that service again right away (Claude and agy at least 30 seconds apart), spinning until that read finishes (background reads don’t spin it), and the footer briefly shows the result: refreshed, no new reading (with the reason), or how many seconds to wait. The gear opens Settings (pet, menu bar, startup, language). Claude and Codex each remember their pet; switching back to agy restores your last agy choice. Under **Pet appearance**, choose the default **Prism Regalia** (棱镜礼装), **Zero-G Pilot** (反重力飞行员), or **Hydrangea Gardener** (绣球花匠). Version 0.4.2 (build 15) includes 30 local PNGs: six neutral images and 24 usage-state images. Each style has since been completed to 12 expressions (neutral, four usage tiers, recharged, resting, nervous, confused, waking up, plus poke and pout reactions), with “Energized” and “Almost out” redrawn: 72 PNGs in all. They are inspired by ZipZipPipe’s Gemini catgirl. [Original character design](https://www.bilibili.com/opus/1233069202138464289)

</details>

| Service | Official destination |
|---|---|
| Claude | [Settings → Usage](https://claude.ai/settings/usage) |
| Codex | [Settings → Usage](https://chatgpt.com/codex/settings/usage) |
| Antigravity (agy) | [Official `/usage` documentation](https://antigravity.google/docs/cli/commands/usage); run `/usage` inside the agy CLI for your account |

Links open in your default browser. The official page handles sign-in and readings. When Antigravity is installed, open the official app and view usage in Settings. The menu also links to the official CLI guide for `/usage`.

## Plans and five-hour windows

Five-hour limits are not universal. As checked on November 20, 2026, [OpenAI pricing](https://learn.chatgpt.com/docs/pricing) says Pro currently has no five-hour limit; [Claude Help](https://support.claude.com/en/articles/11647753-how-do-usage-and-length-limits-work) says verified Ultra accounts have no five-hour limit. Your account's official usage page determines the limits that apply.

QuotaPet does not guess plans, quota windows, or percentages, and never treats expired readings as current usage. After switching accounts only the new account’s readings count; for plan changes, the official page is the reference. agy readings use only the official interactive CLI command described above; intermediary services, local logs, and internal endpoints are not substitutes.

## Using and starting the app

Requires macOS 14 or later. Install in `/Applications` or `~/Applications`, then open the app manually. New users are not silently enrolled in login items.

If QuotaPet is running and you can’t see its menu bar icon, reopen it in Finder: the usage panel opens under the icon when it is visible, or floats at the top right of the current screen when the notch or other icons hide it.

- Desktop auto-launch is opt-in under **pet menu → Startup**. Approve the background helper in system login settings if requested.
- The helper waits for `NSWorkspace` events from Claude/Codex desktop apps. It does not repeatedly scan processes or request quotas. A desktop-started main app exits after the last relevant desktop closes; manual and CLI activations keep it running.
- You can open the usage panel manually at any time. Enabling desktop startup turns off the old main-app login item once the helper is approved at registration. If approval is pending, you can turn the previous option off in the Startup menu.
- Explicitly quitting pauses desktop auto-launch until a manual or CLI activation resumes it. The startup switch still controls whether the helper is enabled.

For terminal activation, explicitly source the script inside your **actual installed bundle** from an interactive bash/zsh session:

```bash
source "/Applications/QuotaPet.app/Contents/Resources/quotapet-shell.sh"
# For a user Applications installation, use this instead:
source "$HOME/Applications/QuotaPet.app/Contents/Resources/quotapet-shell.sh"
```

The script requests an app launch when you invoke `claude` or `codex`, preserving arguments, input/output, and exit codes. Existing aliases or functions are kept, with a skip message. It does not edit shell startup files or invoke an official CLI to fetch quotas.

## Build and checks

Building needs only SwiftPM and Command Line Tools. The runtime tests in `make check` (`swift test`, using XCTest) need full Xcode; with Command Line Tools only, run `swift run QuotaPetChecks`, `python3 scripts/check-shell-integration.py` and `python3 scripts/check-legacy-imports.py` separately. Run from `QuotaPet/`:

```bash
swift build
make check
make app       # build/QuotaPet.app
make dump      # official destinations only; no real usage reads
make demo      # synthetic data, not your account
make relay-previews  # synthetic relay previews
```

`--probe-cli` is disabled and refuses to run without issuing a probe. `--demo` and relay previews retain synthetic examples of the historical quota UI. Old screenshots do not represent normal mode or real readings. See the [developer guide](QuotaPet/README.md).

## History, contributing, and license

The historical estimator, quota alerts, and animated quota-driven pet are documented in the [old README](https://github.com/chd44/claude-quota-pet/blob/8d155d6/README.en.md). They are not normal-mode features. The [product plan](docs/PRODUCT_PLAN.md) marks the current boundary. Old scripts and core logic remain for historical research, checks, and synthetic demonstrations.

[Report an issue](https://github.com/chd44/claude-quota-pet/issues/new?template=feedback.yml) or open a PR with reproduction steps and synthetic tests. Do not include real logs, credentials, or account screenshots. Run the relevant checks. This project is not affiliated with Anthropic, OpenAI, or Google.

[MIT License](LICENSE)
