# Releasing and deploying

How changes reach users. Three things ship, each on its own:

| What | Ships when | How |
| --- | --- | --- |
| The app | You run `make release VERSION=<version>` | GitHub Actions builds, signs, notarizes and publishes |
| The Homebrew cask | The same workflow | It points `jcoulaud/homebrew-tap` at the new version |
| The website | A merge to `main` that changes `website/` or `CHANGELOG.md` | Cloudflare builds and deploys it |

Merging app code releases nothing. Users get new app code only from a release.

## The changelog

[CHANGELOG.md](../CHANGELOG.md) is public. Each release's section shows up in
three places: aitokenusage.app/changelog, the GitHub release notes, and the
update prompt in the app. So it is written for people who use the app, not
for us.

**When to add a line.** In the pull request that makes the change, under
`## Unreleased`, whenever someone using the app could notice it:

- something new it does, or a new setting,
- something that works differently, looks different or moved,
- a bug fix someone could have run into,
- something removed, or a new requirement (macOS version, CLI version).

**When not to.** Changes nobody using the app can see: refactors, tests, CI,
the release scripts, the README or docs, and the website.

**How to write it.** One line per change, starting with `- `. Say what
changed for the person, in plain words, in the present tense. No pull
request numbers, file names or internal terms. If a line wraps, indent the
next line by two spaces.

```md
## Unreleased

- Alerts can now warn you an hour before a weekly limit resets.
- The popover no longer jumps when an account finishes refreshing.
```

`make release` refuses to start while Unreleased is empty, and moves its
lines under the new version. Fix a typo in an older section any time: the
website picks it up on the next deploy, but GitHub and the app keep the text
they shipped with.

## Every pull request

CI (`.github/workflows/ci.yml`) runs `make lint`, `swift build` and `swift test`
on macOS for every pull request and every push to `main`. Merge only when it
passes. For `website/` changes, Cloudflare also builds a preview and links it
on the pull request.

## Release the app

From an up-to-date `main` on any machine with `git` and `gh` (the Mac or
beelink):

```sh
make release VERSION=0.1.3
```

It refuses to start unless `main` is clean and current, the version is above
the current one, and CHANGELOG.md has lines under Unreleased. Then it:

1. raises `CFBundleShortVersionString` to the version and `CFBundleVersion`
   (the build number Sparkle compares) by one in `Resources/Info.plist`,
2. moves the Unreleased lines under `## 0.1.3 - <date>`,
3. opens the pull request "Release 0.1.3", waits for CI, and merges it,
4. tags the merge commit `v0.1.3` and pushes the tag.

The tag starts the **Release** workflow right away; follow it under Actions ›
Release. About 15 minutes later it has:

- checked that the tag matches `Info.plist` and is a commit on `main`,
- built the app for Apple silicon and Intel and signed it,
- notarized and stapled the app, then the DMG,
- added the version to the Sparkle appcast, signed with the update key,
- created the GitHub release `v0.1.3` with `AITokenUsage-0.1.3.dmg`,
  `AITokenUsage.dmg` and `appcast.xml`, and the version's CHANGELOG.md
  section as its notes (also shown in the app's update prompt),
- updated the Homebrew cask to the new version and checksum.

The release PR also updates CHANGELOG.md, so the website's changelog page
redeploys with the new version.

Then check the release page, and Settings › About › Check for Updates in the
installed app.

The workflow refuses to publish a version that is already released, or a
`CFBundleVersion` that is not above the last release's, so a mistake fails
before anything ships.

If `make release` stops after opening the pull request (CI failed, or you
interrupted it), fix it on that branch and merge the pull request, then tag
by hand from an up-to-date `main`:

```sh
git tag v0.1.3 && git push origin v0.1.3
```

What users see:

- **The download button** on aitokenusage.app links to
  `releases/latest/download/AITokenUsage.dmg`, so it serves the new version as
  soon as the release exists. No website change is needed.
- **The app** offers the update when it checks: automatically if the user
  turned that on in Settings › About, otherwise when they click Check for
  Updates.
- **Homebrew**: `brew install` gets the new version; existing installs update
  through the app itself (`auto_updates true` in the cask).

### Dry run

Run the workflow by hand: GitHub › Actions › Release › Run workflow, on
`main`, or `gh workflow run release.yml`. It builds, signs and notarizes
everything but publishes nothing, and keeps the DMG and appcast as a run
artifact for a week. Use it after changing `scripts/release.sh`, the workflow
or a secret. The DMG in it is a real signed build to try; its appcast is not
for testing updates, since its links point at the published release, not at
this build.

### If a release fails

The GitHub release is created only after the build, notarization and appcast
all succeed, so a failure before it publishes nothing: fix the cause and run
the workflow again: Re-run jobs on the failed run. If the fix needs a commit,
merge it, then move the tag to the new `main`:
`git tag -f v0.1.3 && git push -f origin v0.1.3`. If the release was created but the cask step failed, run
`scripts/bump-cask.sh <version>` from any checkout; it is safe to run twice.

A release cannot be replaced: Sparkle and Homebrew have seen its version. To
fix a bad release, ship a new version.

## Secrets

The workflow reads these from the `release` environment (GitHub › Settings ›
Environments › release). Keep its one rule if the environment is ever
recreated:

- **Deployment branches and tags**: selected, the branch `main` and the tag
  pattern `v*`. A run from any other ref cannot use the environment, and the
  workflow also checks that a tag is a commit on `main`.

There is no approval step: running `make release` is the decision. That is
safe because only people with write access can push tags, and you are the
only one. Before giving anyone write access, add Required reviewers to the
environment, because a tag run uses the workflow file of the tagged commit.

| Secret | What it is | Where it comes from |
| --- | --- | --- |
| `DEVELOPER_ID_P12` | The Developer ID Application certificate and key, base64 | The Mac's login keychain |
| `DEVELOPER_ID_P12_PASSWORD` | The password of that `.p12` | Generated by the script below |
| `APPLE_ID` | The Apple ID that notarizes | 1Password, "Apple notarytool - AI Token Usage" |
| `APPLE_APP_PASSWORD` | Its app-specific password | Same item |
| `SPARKLE_PRIVATE_KEY` | The EdDSA key that signs updates | The Mac's login keychain |
| `TAP_DEPLOY_KEY` | An SSH key that can push to `jcoulaud/homebrew-tap` | Its deploy keys |

To set or renew the first five, run this in Terminal on the Mac that has the
certificate, from an up-to-date checkout of `main`. 1Password asks to share
the login, then macOS may ask to allow the keychain export. It reads everything
before it sets anything:

```sh
scripts/set-release-secrets.sh
```

Run it again after:

- **The certificate renews.** Developer ID certificates last five years.
- **The app-specific password changes.** Revoke and create one at
  account.apple.com › Sign-In and Security › App-Specific Passwords, and
  update the 1Password item first.

**The Sparkle key is irreplaceable.** Every installed copy accepts only updates
signed with it (`SUPublicEDKey` in `Info.plist`). Keep its backup in 1Password
(`generate_keys -x`). Losing it means no installed app can be updated again.

The tap deploy key is a write deploy key on `jcoulaud/homebrew-tap` named
"aitokenusage release workflow". To replace it, make a new key pair, add the
public key there with write access, and store the private key as
`TAP_DEPLOY_KEY`.

## Release from a Mac instead

The workflow is the normal way. Without it, on a clean checkout of `main`
on a Mac with the certificate, the Sparkle key and a notarytool profile named
`aitokenusage` (`xcrun notarytool store-credentials aitokenusage --apple-id
<Apple ID> --team-id 46DR2RY722`):

```sh
SIGN_IDENTITY="Developer ID Application: Julien Coulaud (46DR2RY722)" PUBLISH=1 scripts/release.sh
scripts/bump-cask.sh <version>
```

Raise the version and update CHANGELOG.md first, as `make release` does.
Without `PUBLISH=1`, `scripts/release.sh` builds everything and prints the
`gh release create` command instead of running it.

## The website

`website/` is served by the Cloudflare Worker `aitokenusage-website`
(`website/wrangler.jsonc`) at aitokenusage.app and www.aitokenusage.app.

- **Automatic.** Cloudflare's Git integration builds every push to `main` that
  changes `website/` or `CHANGELOG.md`: `bun run build`, then `bunx wrangler deploy`. Pull
  requests get a preview URL. Build logs are in the Cloudflare dashboard ›
  Workers & Pages › aitokenusage-website › Deployments.
- **By hand**, if needed: `cd website && bun run deploy`, logged in with
  `bunx wrangler login`.
- **Roll back**: Cloudflare dashboard › aitokenusage-website › Deployments,
  then roll back to an earlier version.

The Git integration settings, if they ever need redoing: Workers & Pages ›
aitokenusage-website › Settings › Build › Connect, repository
`jcoulaud/aitokenusage`, branch `main`, root directory `website`, build command
`bun run build`, deploy command `bunx wrangler deploy`, non-production branch
deploy command `bunx wrangler versions upload`, build watch paths `website/*`
and `CHANGELOG.md` (for both triggers).
