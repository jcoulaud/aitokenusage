# AI Token Usage

Your Claude Code, Codex and Antigravity plan limits in the macOS menu bar. No sign-in, no
tokens to paste, no telemetry.

It asks the `claude`, `codex` and `agy` CLIs you already use for their
limits, the way their `/usage` and `/status` show them. Every account you run
from its own config folder shows too, such as `~/.claude-work` or
`~/.codex_personal`.

## Features

- **The fullest limit in the menu bar.** The app icon's two rings, filled with
  the week and the session, beside the percent of the limit closest to full.
  Show the icon only, the fullest limit, or the two fullest accounts. Pin an
  account to always show it first.
- **Every account in one popover.** Each limit with its percent, when it
  resets, the plan, any free resets left, and Claude's extra usage spent
  while it is on. Right-click the item for
  Refresh, Settings, Check for Updates and Quit.
- **Refreshes as fast as you work.** Every 2 minutes while a CLI is writing a
  session, every 15 minutes while it is idle, when the Mac wakes, and right
  after a limit in use resets.
- **Pace at a glance.** A tick on each bar marks an even pace. A limit turns
  amber near your alert share or when it runs out before it resets at the
  pace so far, with the time it runs out under it, and red once used up.
  Accounts that need care come first.
- **Notifications.** When a limit reaches 80% (or the share you pick) and when
  it is used up; when a limit used that much resets; and when a weekly or
  monthly limit resets soon with most of it unused, so you can spend it first.
- **Used or left.** Show percents used or left, in the menu bar and the
  popover. Open the popover from any app with a shortcut such as ⌥⌘U.
- **Tools at a glance.** Settings lists each supported tool: ready, signed
  out (with the command to sign in), not installed or too old (with its
  install page), or failing (with the reason). Turn a tool off and its CLI
  never starts. When a tool needs a step from you, a dot shows on the menu
  bar icon and the popover lists the step.
- **Outage sign.** A warning sign on the icon during a Claude or OpenAI
  incident, with a link to the status page.
- **Updates.** Check for Updates in Settings › About or the right-click
  menu, through [Sparkle](https://sparkle-project.org). Automatic checks are
  off until you turn them on there.

## Requirements

- macOS 14 or later, on Apple silicon or Intel.
- Claude Code, Codex or the Antigravity CLI (`agy` 1.5.22 or
  later), installed and signed in. The app finds them in the usual install
  folders: `~/.local/bin`, `~/.claude/local`, Bun, npm, Volta,
  Homebrew, then the shims of mise, asdf and fnm, and the newest nvm Node.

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
- **No prompts, no tokens spent, no sign-in.** No probe runs a model, opens
  a browser or starts a sign-in:

  | Tool | What the app runs | Time limit |
  | --- | --- | --- |
  | Claude Code | `claude -p --input-format stream-json --output-format stream-json --verbose --settings {"disableAllHooks":true} --no-session-persistence --strict-mcp-config`, then the `initialize` and `get_usage` control requests. Under an administrator's `managed-mcp.json` it leaves out `--strict-mcp-config`, and only the managed servers can start. | 20 s |
  | Codex | `codex app-server`, then `initialize`, `account/read` and `account/rateLimits/read`. | 20 s |
  | Antigravity | `agy --version`, then `agy usage --json` from version 1.5.22. An older `agy` is never asked. | 10 s, then 60 s |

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
    `open` at the front of `PATH` that only fail, from a new private folder
    for each read, so an expired login cannot open a browser.
- **Two network requests of its own:** the public status pages of
  status.claude.com and status.openai.com, without cookies, every 5 minutes
  while the outage sign is on and the tool is turned on; and the update
  check, which reads the appcast on GitHub releases when you ask, or once a
  day if you turn on automatic checks. Sparkle's system profiling is off, so
  the check sends nothing about the Mac.
- **No telemetry, no analytics, no crash reporting.** Usage stays in memory;
  only your settings are saved.

## Development

```sh
make build       # debug build
make test        # unit tests
make live-test   # read this Mac's real accounts through the CLIs
make lint        # swift format lint
make format      # swift format in place
make release     # signed, notarized DMG and appcast, see Releasing
```

CI runs `make lint`, `swift build` and `swift test` on every pull request.

The code has two targets:

| Target | What it holds |
| --- | --- |
| `AITokenUsageCore` | Finding config folders, running the CLIs, parsing their answers, the refresh policy, alerts, status pages and the words and numbers the UI shows. No UI, with tests. |
| `AITokenUsage` | The AppKit menu bar item, the SwiftUI popover and settings, notifications, the global shortcut and the FSEvents activity monitor. |

### Adding a provider

A probe asks a CLI the person already uses for the limits it shows them.
It must not run a model, open a browser or start a sign-in, and it must not
read a credential.

1. Add a case to `Provider` in `Sources/AITokenUsageCore/Provider.swift`.
   The compiler then points at each `switch` to fill in: the name, the
   command, the config folder and its variable, the desktop app's folder,
   the sign-in command, the install page, the status page, how
   `ConfigFolder` tells a signed-in folder and where the CLI writes its
   session logs, the probe to call in `UsageReader`, and the logo in
   `ProviderMark`.
2. Write `<Name>Probe.swift` in `AITokenUsageCore`. Build the command with
   `ProbeContext.command(for:arguments:extraEnvironment:input:)`, read the
   answer with `CLIProcess.answer(of:timeout:parser:)` and an
   `AnswerParser`, and return an `AccountUsage`. Throw
   `ProbeError.notSignedIn` only when the answer says the CLI is signed out.
3. Test the parser with recorded answers, and the reader with a fake CLI
   script as in `UsageReaderTests`.
4. Add the logo to `Resources/Logos` with its source, and the probe's row
   to the table above.

## Releasing

`make release` builds the release bundle, signs it with your Developer ID,
notarizes and staples it, puts it in a DMG, signs, notarizes and staples
the DMG, and writes the Sparkle appcast. Both land in `.build/release-assets/`. It publishes
nothing: it ends with the `gh release create` command that does. The app
reads its appcast from the latest GitHub release, so each release carries
the DMG and `appcast.xml`.

Once per Mac:

1. A **Developer ID Application** certificate in the login keychain, from
   the [Apple Developer Program](https://developer.apple.com/support/developer-id/).
2. A notarytool keychain profile named `aitokenusage`, made with an
   [app-specific password](https://support.apple.com/en-us/102654):
   `xcrun notarytool store-credentials aitokenusage --apple-id <Apple ID> --team-id <Team ID>`.
   It prompts for the password and keeps it in the keychain. See
   [Customizing the notarization workflow](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow).
   `NOTARY_PROFILE` picks another profile.
3. Sparkle's EdDSA key, once for the app, not per Mac. After `swift build`,
   `.build/artifacts/sparkle/Sparkle/bin/generate_keys` keeps the private
   key in the login keychain and prints the public key. Add it to
   `Resources/Info.plist` as `SUPublicEDKey`; `make release` refuses to run
   without it. Back the private key up (`generate_keys -x <file>`) somewhere
   safe such as a password manager, and never commit it: losing it means
   no update can be signed. See [Sparkle's setup](https://sparkle-project.org/documentation/#3-segue-for-security-concerns).

For each release:

1. Raise `CFBundleShortVersionString` and `CFBundleVersion` in
   `Resources/Info.plist`, and merge that to `main`. Sparkle compares
   `CFBundleVersion`.
2. On a clean checkout of `main`:
   `SIGN_IDENTITY="Developer ID Application: …" make release`. It builds
   for Apple silicon and Intel.
3. Run the `gh release create` command it prints. It tags the commit the
   DMG was built from.

## License

The code is under the [MIT license](LICENSE). The logos in
`Resources/Logos` are trademarks of Anthropic, OpenAI and Google, used to
name their tools; they are not under the MIT license.
