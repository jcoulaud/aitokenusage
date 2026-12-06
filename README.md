# AI Token Usage

Your Claude Code and Codex plan limits in the macOS menu bar. No sign-in, no
tokens to paste, no telemetry.

It asks the `claude` and `codex` CLIs you already use for their limits, the
way `/usage` and `/status` show them. Every account you run from its own config
folder shows too, such as `~/.claude-work` or `~/.codex_personal`.

## Features

- **The fullest limit in the menu bar.** Show the icon only, the fullest limit,
  or the two fullest, stacked. Pin an account to always show it first.
- **Every account in one popover.** Each limit with its percent and the time
  left until it resets.
- **Refreshes as fast as you work.** Every 2 minutes while a CLI is writing a
  session, every 15 minutes while it is idle, and when the Mac wakes.
- **Warnings about unused quota.** A notification when a weekly limit resets
  soon with most of it unused, so you can spend it first.
- **Outage dot.** A dot on the icon during a Claude or OpenAI incident, with a
  link to the status page.

## Requirements

- macOS 14 or later.
- Claude Code or Codex, installed and signed in. The app looks for them in
  `~/.local/bin`, `~/.claude/local`, `~/.bun/bin`, `~/.npm-global/bin`,
  `~/.volta/bin`, `/opt/homebrew/bin`, `/usr/local/bin` and `/usr/bin`.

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
  file. It reads only the account id and email in Claude Code's
  `.claude.json`, and checks that Codex's `auth.json` exists.
- **No prompts, no tokens spent.** The Claude probe sends Claude Code's
  `get_usage` control request with hooks, MCP servers and session files off.
  The Codex probe calls `account/read` and `account/rateLimits/read` on
  `codex app-server`. Neither runs a model.
- **Contained probes.** Each CLI starts with no shell, in an empty folder, with
  only `HOME`, `PATH`, `USER` and its config folder variable, in a process
  group of its own that stops after 20 seconds at most.
- **One network request of its own:** the public status pages of
  status.claude.com and status.openai.com, without cookies, every 5 minutes
  while the outage dot is on.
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
