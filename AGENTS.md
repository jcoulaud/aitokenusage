# AGENTS.md

A macOS menu bar app, all Swift, built with Swift Package Manager (no Xcode project).

## Commands

- `make build`, `make test`, `make lint` are the checks. Run them before each commit.
- `make run` builds the debug bundle and opens it. Notifications and login items need the bundle, so test those through it, not `swift run`.
- `make release VERSION=x.y.z` starts a release; the Release workflow builds and publishes it. docs/RELEASING.md has the process, secrets and website deploys.
- A change people using the app will notice adds a line under `## Unreleased` in CHANGELOG.md, written for them. It is public: docs/RELEASING.md › The changelog has the rules.
- `make live-test` reads the real accounts on this Mac; it starts the CLIs but sends no prompt.
- `website/` is the aitokenusage.app landing page, a static Astro and Tailwind site built with Bun: `bun run dev` and `bun run check` there. Its rules are the app's: no analytics, no third-party requests, and copy that matches what the app does.

## Rules

- Never read a credential: no Keychain item, no token, no auth file contents. Limits come only from the CLIs.
- The only network requests are the status pages and Sparkle's update check of the appcast on GitHub, with system profiling off. Add no telemetry, analytics or crash reporting.
- Logic goes in `AITokenUsageCore` with tests. The app target only wires it to AppKit and SwiftUI.
- Swift 6 strict concurrency, no warnings. No force unwraps of runtime data, no `try!`.
- Keep it small: no app dependency but Sparkle, no abstraction without a second use, no dead code.
