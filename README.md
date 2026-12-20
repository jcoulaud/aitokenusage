# AI Token Usage

See your Claude Code, Codex and Antigravity plan limits in the macOS menu bar.
Sign in with the CLI you use. The app needs no separate login or tokens.

It asks the `claude`, `codex` and `agy` CLIs you already use for their
limits, the way their `/usage` and `/status` show them. Every account you run
from its own config folder shows too, such as `~/.claude-work` or
`~/.codex_personal`, and any other folder you add in Settings › Tools.

![The menu bar item shows the fullest limit, 93%. Expand a tool in the popover for each account's session and week limits, with when each resets and when it runs out at this pace.](docs/images/menu-bar.png)

## Features

- **The fullest limit in the menu bar.** The app icon's two rings, filled with
  the week and the session, beside the percent of the limit closest to full.
  Choose the rings or the tool's icon. Show either icon on its own,
  with the fullest limit, or with the two fullest accounts, each
  with a short account label. When the CLI reports a plan limit, the menu
  shows that limit. The popover also shows individual model limits. For a
  tool with only model limits, the rings show the model name. If you use
  a tool icon, hover over it to see the model name.
  Once a limit is used up, the percent
  becomes the time until it resets. Pin an account to always show it first. The item can turn orange near a limit and
  red once one is used up.
- **Menu bar layouts.** In Settings › Menu Bar, choose **Per tool** to
  group the tools in one button. Each tool shows its fullest account.
  Click anywhere in the group to see all tools. **Per account** gives
  each account its own button. Click it for details or Command-drag it
  to move it. Both layouts let you hide percents or individual icons.
  Accounts you leave out stay in the popover.
- **Every account in one popover.** Each limit with its percent, when it
  resets, the plan, any free resets left, and Claude's extra usage spent
  while it is on. With one menu bar icon, you can pin an account from its
  menu. Each account's menu copies its limits, opens its
  config folder or hides it. Settings can show one line per account, with
  its limits a click away, for a tool with several accounts. Right-click the item for Refresh, Settings,
  Check for Updates and Quit.
- **One bar per tool.** Click a card to see its accounts. The bar averages
  the fullest limit of each account, giving each account equal weight.
  The card names the limit of a single account or counts the available
  accounts, and tells the next reset. It turns amber when a plan limit of
  an account does. An ≈ marks
  an average that excludes a stale reading or includes an estimated reset
  on a contributing limit. If all readings are stale, it shows “Unknown”.
  When a tool reports only model limits, the card names the fullest one.
- **Refresh times.** Claude Code and Codex refresh every 2 minutes while
  they write session logs. Idle tools and Antigravity refresh every 15
  minutes. The app also checks after wake and just after a limit resets.
  An ≈ marks a reading the app could not refresh or a reset it estimated.
  Hover over it to see when the app last read the account.
- **Pace at a glance.** The tick marks the share of time elapsed in Used
  mode and the share remaining in Left mode. The forecast uses the current
  percentage and the time elapsed at that reading. For example, 60% used
  in two hours projects a full limit after three hours and 20 minutes.
  A limit turns amber near the warning threshold or when it could run out
  early. A full limit turns red.
- **Notifications.** Choose Turn On Notifications at first launch or in
  Settings. The app can warn at 80% used, at 100%, and after a reset.
  Choose your own threshold and which limits to include. Paid extra usage
  and expiring free resets have separate switches. You can also turn on
  reminders for mostly unused weeks and months or a week running out early.
- **Used or left.** Show percents used or left, in the menu bar and the
  popover. Open the popover from any app with a shortcut you record, such as
  ⌃⌥U.
- **Tools at a glance.** Settings lists each supported tool: ready, signed
  out (with the command to sign in), missing (with Locate… to pick an
  existing command), not installed or too old (with its guide), or failing
  (with the reason). Turn a tool or one of its
  account folders off and the app never starts its CLI for it. When a tool
  needs a step from you, a dot shows on the menu bar icon and the popover
  lists the step. Retry checks only that tool. Set a local alias for each
  account in Settings › Tools. Hide email addresses in Settings › General
  to also mask folder paths that contain an address.
- **Outage sign.** A warning sign on the icon during a Claude or OpenAI
  incident, with a link to the status page. If a check fails, the popover
  shows a recent incident with its age, then marks the status unknown.
- **Updates.** Check for Updates in Settings › About or the right-click
  menu, through [Sparkle](https://sparkle-project.org). Automatic checks are
  off until you turn them on there.

### Example notifications

These examples follow one Claude Code account. The last reminder is optional.

| Time | Notification | Details |
| --- | --- | --- |
| Monday, 9:52 PM | Claude Code · work: 81% of the session is used | It resets in 2 hours |
| Monday, 11:54 PM | Claude Code · work: the session limit reset | 96% is left now. |
| Thursday, 7:20 PM | Claude Code · work (Max 5x): 59% of the week is unused | It resets in 11 hours. The rest is lost then. |

## Install

Download the DMG from the [latest release](https://github.com/jcoulaud/aitokenusage/releases/latest),
or with Homebrew:

```sh
brew install --cask jcoulaud/tap/aitokenusage
```

## Requirements

- macOS 14 or later, on Apple silicon or Intel.
- Claude Code, Codex or the Antigravity CLI (`agy` 1.5.22 or
  later), installed and signed in. The app finds them in the usual install
  folders (`~/.local/bin`, `~/.claude/local`, Bun, npm, Volta, pnpm, Yarn,
  Cargo, Homebrew, Nix, version-manager shims and Node versions), as well as
  official signed binaries bundled inside Claude Desktop, Codex, ChatGPT and
  editor extensions (VS Code, Cursor, Windsurf and Antigravity). You can also
  locate a command manually in Settings › Tools.

## Build and run

```sh
make run        # build a debug app bundle and open it
make app        # build the release bundle in .build/
```

The package needs the Swift 6.2 toolchain, which comes with Xcode 26. The
bundle needs Xcode itself: its `actool` compiles the Icon Composer icon in
`Resources/AppIcon.icon`.

`SIGN_IDENTITY="Developer ID Application: …" make app` signs with your
identity, the hardened runtime and a secure timestamp, ready for
notarization. By default the bundle is signed ad hoc.

## Privacy and security

- **No credentials.** The app never reads a token, a Keychain item or an auth
  file. For Codex it only checks that `auth.json` or `config.toml`
  exists. From Claude Code's `.claude.json` it decodes only the signed-in
  account (its ids, email and plan tier) and keeps nothing else. It reads
  that file, or the file a link to it points at, only when it is a regular
  file of at most 32 MB.
- **No prompts, no tokens spent, no background sign-in.** No background probe runs a model, opens
  a browser or starts a sign-in:

  | Tool | What the app runs | Time limit |
  | --- | --- | --- |
  | Claude Code | `claude -p --input-format stream-json --output-format stream-json --verbose --settings {"disableAllHooks":true} --no-session-persistence --strict-mcp-config`, then the `initialize` and `get_usage` control requests (and `claude auth status --json` only when limits are unavailable to tell a signed-out CLI from an outage or API login). Under an administrator's `managed-mcp.json` it leaves out `--strict-mcp-config`, and only the managed servers can start. | 20 s (+ 10 s on missing limits) |
  | Codex | `codex app-server`, then `initialize`, `account/read` and `account/rateLimits/read`. | 20 s |
  | Antigravity | `agy --version`, then `agy usage --json` from version 1.5.22. An older `agy` is never asked. | 10 s, then 60 s |

- **Explicit sign-in.** Only when you click **Sign in** on a signed-out Claude Code, Codex, or Antigravity (1.5.28+) tool, the app runs `claude auth login`, `codex login`, or `agy login` with stdout and stderr discarded so the official CLI can open your browser and save its own login. AI Token Usage never sees the login URL or credentials.

- **Contained probes.** Each CLI starts with no shell, in an empty folder
  (`$TMPDIR/app.aitokenusage/probe`), with stderr discarded, in a process
  group of its own that stops at the time limit or when the app quits. It
  gets `HOME`, `PATH`, `USER` and, for an account's folder other than the
  default, `CLAUDE_CONFIG_DIR` or `CODEX_HOME`. Two tools get
  more:
  - Claude Code: `ENABLE_CLAUDEAI_MCP_SERVERS=false`,
    `CLAUDE_CODE_AUTO_CONNECT_IDE=0`, `CLAUDE_CODE_IDE_SKIP_AUTO_INSTALL=1`,
    and its telemetry and error reporting opt-outs, `DISABLE_TELEMETRY=1` and
    `DISABLE_ERROR_REPORTING=1`.
  - Antigravity: `AGY_CLI_DISABLE_AUTO_UPDATE=true`, and a `BROWSER` and an
    `open` at the front of `PATH` that only fail. The app checks and reuses
    the private launcher folder so an expired login cannot open a browser.
- **Two network requests of its own:** the public status pages of
  status.claude.com and status.openai.com, without cookies, every 5 minutes
  for enabled tools with an account or a failed read. You can turn checks off or
  include enabled tools without accounts. The update check reads the appcast on GitHub releases when you ask, or once a
  day if you turn on automatic checks. Sparkle's system profiling is off, so
  the check sends nothing about the Mac.
- **No telemetry, no analytics, no crash reporting.** The app keeps
  the latest reading to display if a refresh fails and to detect resets.
  It keeps no usage history. It saves settings, including aliases, and
  alert identifiers and expiry times to avoid duplicate notifications.

## Development

```sh
make build       # debug build
make test        # unit tests
make live-test   # read this Mac's real accounts through the CLIs
make lint        # swift format lint
make format      # swift format in place
make release VERSION=0.1.3   # start a release, see Releasing
```

CI checks Swift formatting, builds the app and runs its tests. It also
tests release scripts, checks the website and README examples against the
Swift core, and builds and tests the website.

The code has two targets:

| Target | What it holds |
| --- | --- |
| `AITokenUsageCore` | Finding config folders, running the CLIs, parsing their answers, the refresh policy, alerts, status pages and the words and numbers the UI shows. No UI, with tests. |
| `AITokenUsage` | The AppKit menu bar item, the SwiftUI popover and settings, notifications, the global shortcut and the FSEvents activity monitor. |

## Releasing

`make release VERSION=0.1.3` raises the version, merges it once CI passes and
tags it. The tag starts the **Release** workflow, which builds, signs, notarizes, publishes the GitHub release with the Sparkle
appcast and the notes from [CHANGELOG.md](CHANGELOG.md), and updates the
Homebrew cask. After publication, run `scripts/confirm-release.sh 0.1.3`
with the released version. Merge the dated notes in a follow-up pull
request to show them on the website. [docs/RELEASING.md](docs/RELEASING.md) has the whole
process, the secrets it needs, and how to release from a Mac instead.

## Website

`website/` holds [aitokenusage.app](https://aitokenusage.app), a static
[Astro](https://astro.build) site with Tailwind. Use Node 24 and Bun 1.4.5.

```sh
cd website
bun install --frozen-lockfile
bun run dev      # http://127.0.0.1:4321
bun run check    # type check
bun run build
bun test
```

Cloudflare deploys it on each merge to `main` that changes the website,
changelog or shared logos. See
[docs/RELEASING.md](docs/RELEASING.md#the-website).

## License

The code is under the [MIT license](LICENSE). The logos in
`Resources/Logos` are trademarks of Anthropic, OpenAI and Google, used to
name their tools; they are not under the MIT license.
