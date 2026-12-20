# Changelog

What changed in each version of AI Token Usage, newest first.

<!-- Public: shown on aitokenusage.app/changelog, in the GitHub release notes
and in the app's update prompt. docs/RELEASING.md says when and how to add a
line under Unreleased. -->

## Unreleased

## 0.8.2 - 2026-12-20

- In the Per tool layout, all tools share one menu bar button. Click
  anywhere in the group to see all tools.
- Codex now uses the ChatGPT logo in the menu bar.

## 0.8.1 - 2026-12-20

- The menu bar no longer shows model names beside tool icons. Hover over
  the icon to see the model name.

## 0.8.0 - 2026-12-20

- Fixes a black menu bar icon when the warning color should be orange or red.
- Settings has a slimmer scroll bar.
- In Settings › Menu Bar, choose one icon for all accounts, one per tool,
  or one per account. For a single icon, choose the rings or the tool’s
  symbol. Click a tool or account icon to open its limits.

## 0.7.1 - 2026-12-19

- Finds Codex inside newer ChatGPT desktop app builds, without nagging in the
  menu bar when you have not set up Codex.
- Adds a one-click **Sign in** button for signed-out Claude Code, Codex, and
  Antigravity (1.5.28+) tools that opens the official browser sign-in flow and
  refreshes automatically once you finish (with a Terminal command fallback if
  needed).
- Recognizes when Claude Code is signed out or uses an API/third-party login
  instead of saying its answer had no limits.
- Fits longer outage banners on one line without cutting off the end, and keeps
  each tool's command controls grouped with its row in Settings › Tools.

## 0.7.0 - 2026-12-19

- Finds Claude Code and Codex automatically inside Claude Desktop, Codex,
  ChatGPT, editor extensions and more package-manager folders, without needing
  a separate CLI install.
- When a command cannot be found, you can locate it directly instead of being
  sent to documentation, and the popover re-checks missing tools as soon as
  you open it.
- Outage banners in the popover stay on a single line instead of wrapping.

## 0.6.0 - 2026-12-17

- A closed tool shows when its limit resets, in place of the free reset
  count. Free resets still show with the account.
- A tool with one account opens straight to its limits, even with one
  line per account turned on.
- A tool’s bar turns amber when one of its limits does.
- A used-up account no longer points to another account or tool, in the
  popover or in its notification.
- The popover’s arrow has the same color as the popover.

## 0.5.1 - 2026-12-17

- Hide the “At this pace, runs out …” line or the “Used up until …” line
  under a limit in Settings › General. Point at the limit to still see it.

## 0.5.0 - 2026-12-12

- The popover shows one bar per tool, with the average across accounts
  and the number of free resets. Click a tool to see each account’s limits.

## 0.4.0 - 2026-12-12

- Forecasts use only your current reading and the time since the limit
  started. The app keeps no usage history.
- The menu bar shows your plan limit even if one model is already full.
  The popover still shows each model’s limits.
- A limit with a fraction left shows “>99% used” or “<1% left”.
- The app uses the newest reading when two folders share an account.
  Switching accounts clears the previous reading even if the command is missing.
- A slow tool no longer makes the app skip another tool’s reset check.
- The ≈ symbol in the menu bar marks an old reading or an estimated reset.
  The tooltip and copied limits tell you when the app last read the account.
- Give accounts local names in Settings › Tools. “Hide email addresses”
  also hides addresses in folder names and paths.
- If one folder fails, the popover shows the problem. Retry checks only
  that tool. Codex explains when an API key has no plan limits.
- Antigravity keeps its last reading during a sign-in service outage.
- Claude shows spending even without a budget. A problem with free reset
  details no longer hides the rest of your limits.
- Alerts can appear while the app is active. If you choose “Not Now”,
  the app waits for you to turn on notifications in Settings.
- A small change to a reset time no longer repeats a warning. A new
  session near its limit gets one warning without a conflicting reset alert.
- Usage warnings work even when the reset time is unknown.
- Reminders for unused limits and expiring free resets have separate
  switches. You can set the warning threshold even with alerts off.
- Outage checks default to tools with accounts. A failed check shows the
  last known incident briefly, then says the status is unavailable.
- Account actions stay visible. VoiceOver names the tool, and the pace
  mark explains the time left in Left mode.
- Settings lists only supported tools. The app tells you if it cannot
  change Open at Login.

## 0.3.0 - 2026-12-10

- Once a limit is used up, the menu bar counts down to its reset, such as
  "1h 12m", and the popover says "Used up until 14:20".
- While an account is used up, the popover and the alert name the account
  with the most room, such as "Claude Code · work has 65% of its week left".
- The forecast follows a recent burst: a heavy stretch now warns even after a
  quiet start of the session or the week.
- New alerts tell you when Claude's paid extra usage starts, nears its budget
  and uses it up, and when a free reset is about to expire.
- Settings › Notifications can keep the alerts for a limit almost used up
  and for its reset to sessions only, or to weeks and months only.
- Settings › General can show one line per account in the popover, with its
  limits a click away.
- With two accounts in the menu bar, each percent shows two letters of its
  account, such as "Wo 82%".
- The first launch offers notifications and the login item up front. Before,
  macOS asked for notifications only at the first alert.
- Quit left the popover: it is in the right-click menu, and ⌘Q still works.
- The popover closes when a menu bar manager such as Ice or Bartender hides
  the app's icon, instead of staying open at the edge of the screen.
- When the daily check finds a new version, the app tells you with a
  notification, a dot on the menu bar icon and a line in the popover. Before,
  the update window could open hidden behind your other apps.
- The Settings window opens taller, so General and Notifications fit without
  scrolling.
- The amber line under a limit now reads "At this pace, runs out …", so it
  reads as a forecast. Hover over a limit to see what the tick on its bar
  marks: the share of the window's time that has passed.

## 0.2.0 - 2026-12-08

- An account the app could not refresh tells why and how old its numbers
  are, such as "Last read 2 h ago: it did not answer in time".
- ⌘W closes the Settings window, and ⌘Q quits the app from it.
- The menu bar drops a limit to 0% the moment it resets, even when the next
  refresh fails.
- The popover fits the screen it opens on when you use more than one display.
- Settings stops asking you to approve the login item once you approved it
  in System Settings.
- The app finds CLIs installed with pnpm, Yarn, nodenv, Nix or MacPorts, and
  under a Node version you install with nvm while it runs.
- An account near its limit moves to the top of the popover, as one about to
  run out does.
- Turning a tool back on shows its outage at once.
- Each account shows as soon as its tool answers: a slow tool no longer
  holds back the others.
- While you use Claude Code or Codex, only that tool refreshes every 2
  minutes. The others keep their 15-minute pace.
- Refreshes start fewer CLIs: once per Claude account even when two config
  folders share it, and the Antigravity version check runs only after an
  update. A large `.claude.json` is read once per change.
- The app waits while your Mac is offline or its displays sleep, and
  refreshes when the network or the displays come back.
- Turning a tool or a folder off stops its refresh at once.
- Claude extra usage shows what you spent and your budget, such as
  "Extra usage: €10.00 of €40.00 this month".
- The pace mark shows with Left percents too, where an even pace would leave
  the bar.
- Monthly limits get the pace mark and the warning when they run out before
  the reset.
- Bars get longer when your limits have short names, and long names such as
  a model's week no longer get cut.
- A nearly empty bar stays inside its track, and bars slide to their new
  value unless Reduce Motion is on.
- The pinned account shows a pin in the popover.
- The Settings window can be made taller, and About links to the changelog
  and to the issue tracker.
- The Copy button in Settings › Tools reads Copy again two seconds after a
  copy.
- Each account in the popover has a menu, under the pointer or on a right
  click: pin it to the menu bar, copy its limits as text, open its config
  folder, or hide it. A hidden account is no longer read; turn its folder
  back on in Settings › Tools to show it again.
- Settings › General can hide email addresses, for a shared screen, and can
  show reset times as a countdown, such as "2h 41m".
- Hover a limit to see its reset as a time and as a countdown.
- A new alert warns when a week is on pace to run out a day or more before
  it resets. Turn it on in Settings › Notifications.
- Settings › Notifications tells you when macOS has notifications turned off
  for the app, with a button to turn them on.
- Clicking an alert opens the popover.
- Record a shortcut to open the popover in Settings › General, in place of
  the two choices. A shortcut you picked before stays.
- Settings › Tools can add a Claude Code or Codex config folder outside your
  home folder, such as one `CLAUDE_CONFIG_DIR` or `CODEX_HOME` names.
- The menu bar item can turn orange near a limit and red once one is used
  up. Turn it on in Settings › General.
- VoiceOver reads each account's menu commands as actions of the account.

## 0.1.2 - 2026-12-08

- The global shortcut choices no longer include ⌥⌘U, which browsers use to
  view a page's source.
- The release also ships as `AITokenUsage.dmg`, so aitokenusage.app always
  links to the latest version.

## 0.1.1 - 2026-12-07

- The app inside the DMG is notarized on its own, so it opens offline once
  copied to Applications.

## 0.1.0 - 2026-12-07

- First release: Claude Code, Codex and Antigravity limits in the menu bar,
  with alerts before a limit runs out and updates through Sparkle.
