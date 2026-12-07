# AI Token Usage

Your Claude Code, Codex, Grok and Antigravity plan limits in the macOS menu bar. No sign-in, no
tokens to paste, no telemetry.

It asks the `claude`, `codex`, `grok` and `agy` CLIs you already use for their
limits, the way their `/usage` and `/status` show them. Every account you run
from its own config folder shows too, such as `~/.claude-work`,
`~/.codex_personal` or `~/.grok-work`.

## Features

- **The fullest limit in the menu bar.** The app icon's two rings, filled with
  the week and the session, beside the percent of the limit closest to full.
  Show the icon only, the fullest limit, or the two fullest accounts. Pin an
  account to always show it first.
- **Every account in one popover.** Each limit with its percent, when it
  resets, the plan, and any free resets left. Right-click the item for
  Refresh, Settings and Quit.
- **Refreshes as fast as you work.** Every 2 minutes while a CLI is writing a
  session, every 15 minutes while it is idle, and when the Mac wakes.
- **Pace at a glance.** A tick on each bar marks an even pace, and a line
  warns when the limit runs out before it resets at the pace so far.
- **Notifications.** When a limit reaches 80% (or the share you pick) and when
  it is used up; when a limit used that much resets; and when a weekly limit
  resets soon with most of it unused, so you can spend it first.
- **Used or left.** Show percents used or left, in the menu bar and the
  popover. Open the popover from any app with a shortcut such as ⌥⌘U.
- **Tools at a glance.** Settings lists each supported tool: ready, signed
  out (with the command to sign in), not installed or too old (with its
  install page), or failing (with the reason). Turn a tool off and its CLI
  never starts. When a tool needs a step from you, a dot shows on the menu
  bar icon and the popover lists the step.
- **Outage sign.** A warning sign on the icon during a Claude or OpenAI
  incident, with a link to the status page.

## Requirements

- macOS 14 or later.
- Claude Code, Codex, the Grok CLI or the Antigravity CLI (`agy` 1.1.11 or
  later), installed and signed in. The app finds them in the
  usual install folders: Homebrew, npm, Bun, Volta, mise, asdf, fnm and nvm.

## Build and run

```sh
make run        # build a debug app bundle and open it
make app        # build the release bundle in .build/
```

The bundle needs Xcode: its `actool` compiles the Icon Composer icon in
`Resources/AppIcon.icon`.

`SIGN_IDENTITY="Developer ID Application: …" make app` signs with your
identity; by default the bundle is signed ad hoc.

## Privacy and security

- **No credentials.** The app never reads a token, a Keychain item or an auth
  file. From Claude Code's `.claude.json` it decodes only the signed-in
  account (its ids, email and plan tier) and keeps nothing else.
- **No prompts, no tokens spent.** The Claude probe sends Claude Code's
  `get_usage` control request with hooks, MCP servers and session files off
  (under an administrator's `managed-mcp.json`, only the managed servers).
  The Codex probe calls `account/read` and `account/rateLimits/read` on
  `codex app-server`. The Grok probe calls `_x.ai/billing` on
  `grok agent stdio`, and the Antigravity probe runs `agy -p /usage`, its
  usage report, with sign-in in a browser blocked. None runs a model.
- **Contained probes.** Each CLI starts with no shell, in an empty folder, with
  only `HOME`, `PATH`, `USER` and its config folder variable, in a process
  group of its own that stops after 20 seconds at most.
- **One network request of its own:** the public status pages of
  status.claude.com and status.openai.com, without cookies, every 5 minutes
  while the outage sign is on.
- **No telemetry, no analytics, no crash reporting.** Usage stays in memory;
  only your settings are saved.

## Development

```sh
make build       # debug build
make test        # unit tests
make live-test   # read this Mac's real accounts through the CLIs
make lint        # swift format lint
make format      # swift format in place
```

The code has two targets:

| Target | What it holds |
| --- | --- |
| `AITokenUsageCore` | Finding config folders, running the CLIs, parsing their answers, the refresh policy, unused-quota alerts and status pages. No UI, fully tested. |
| `AITokenUsage` | The AppKit menu bar item, the SwiftUI popover and settings, notifications and the FSEvents activity monitor. |

## License

[MIT](LICENSE)
