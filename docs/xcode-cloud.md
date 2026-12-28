# Xcode Cloud: internal TestFlight builds

Two lanes ship Edison, and they answer different questions.

| Lane | Runs on | Produces | Owns |
|---|---|---|---|
| [`release.yml`](../.github/workflows/release.yml) | GitHub-hosted Mac, on every merge to `main` that touches the app | notarized `Edison.dmg` on GitHub Releases, plus `appcast.xml` for Sparkle | the public version number |
| Xcode Cloud, workflow `Default` | Apple's Macs, on every push to `main` | an internal TestFlight build | nothing about the version; it reports what it built |

The Cloud lane exists so a merge to `main` always produces something installable in TestFlight without waiting for
the DMG lane, and without a manual run. It is internal only: the `Default` workflow archives the `Edison` scheme
(the App Store build, no Sparkle), uses Distribution Preparation **TestFlight (Internal Testing Only)**, and its
post-action **TestFlight Internal Testing** distributes the archive to the `Internal Pilot` group. It never touches
GitHub Releases and never publishes to the App Store.

## Versions: one owner, derived everywhere else

`release.yml` derives the version rather than reading it from the project. It takes the newest
`## X.Y[.Z] — YYYY-MM-DD` heading in [`CHANGELOG.md`](../CHANGELOG.md) that is newer than every `v*` tag, and passes
`MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` to `xcodebuild` on the command line. It then checks that the built
app reports that same version before it publishes.

That makes the version in `Edison.xcodeproj` a placeholder, not the truth: it is whatever the last person committed,
which trails the newest release by one. A Cloud build reads the project, so a Cloud build reports the placeholder
unless someone bumps the project on `main` after each release. That is the version stored in two places, and it is
how a Cloud build once shipped to TestFlight reading `2.0` while the release it followed was `2.7.1`.

The durable fix, when the Cloud lane is next touched, is to derive the version there too instead of storing it:

1. Add `ci_scripts/ci_post_clone.sh` to the Cloud lane. It derives the version the same way `release.yml` does
   (newest CHANGELOG heading above the newest `v*` tag) and derives the build number from the commit count.
2. Write both into a generated `.xcconfig` (for example `Config/Version.xcconfig`) that the app target's
   configurations include, so nothing has to rewrite `project.pbxproj`.
3. Confirm with `xcodebuild -showBuildSettings` that `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` came out
   right, and confirm the TestFlight build reports that version.

Until that lands, the rule is: after a release, bump the app target's `MARKETING_VERSION` on `main` in the same
change that opens the next CHANGELOG section. That is what #213 did for 2.7.1.

`VisionService` (the XPC target) still carries `2.0`. It is not the app's version and does not affect the upload,
so leave it alone unless something starts reading it.

## CI must not pin the version

`.github/workflows/ci.yml` archives the app and compares the archive's `CFBundleShortVersionString` and
`CFBundleVersion` against the project's own `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION`, read with
`xcodebuild -showBuildSettings`. It must keep doing that. An earlier version of that check compared against the
literal `2.0`, so every version bump turned CI red for a reason that had nothing to do with the code.

## Changing the Cloud lane

Xcode Cloud keeps its own copy of the workflow configuration in App Store Connect. Editing a setting there does not
reach a build that is already queued, and a change saved while a build is running can be picked up late or not at
all. Toggle the workflow off and on after a configuration change, then run one build and confirm it in TestFlight.

## Release-token PRs wait for a human approval

`release.yml` opens its own PRs with the release token, for example the one that dates the CHANGELOG section.
GitHub starts those runs in `action_required` and they stay there until someone approves them, so the PR sits with
no CI and looks stuck. Nothing is broken: open the run under **Actions**, approve it (**Approve and run**), and CI
proceeds normally. Check for these after a release, because a dating PR that never runs never merges.

## When the ad-hoc export fails (Boaz, December 2026)

Boaz's iOS lane was built the same way and never produced a build. Its two attempts (build 11 on 30 November 2026
and build 12 on 28 December 2026) both failed at the same step:

| Step | Result |
|---|---|
| `xcodebuild archive` | succeeded |
| Export archive for app-store distribution | succeeded |
| Export archive for ad-hoc distribution | failed, `xcodebuild -exportArchive` exited 70 |
| Export archive for development distribution | ran |
| TestFlight Internal Testing post-action | did not run |

What that ruled out:

- **Not the Distribution Preparation setting.** The workflow's own configuration already had
  `archive_config.distribution_type = testFlightInternalOnly`, and Xcode Cloud still exports app-store, ad-hoc and
  development for every archive. Changing the setting does not remove the ad-hoc export.
- **Not missing devices or certificates.** The team had three active iPhones and a Mac registered, and a
  "Distribution Managed (Xcode Cloud)" certificate. The app-store export, which needs a distribution profile for
  every target including the share and widget extensions, worked.
- **Not the build number.** That fix had not been reached yet.

The reason itself is only in the "Logs for Boaz-iOS archive" artifact (2.2 MB). The in-browser log viewer shows the
command line and exit code 70 and nothing more, so that artifact has to be downloaded and read before the next
attempt. The lane was left deactivated rather than failing on every merge; Boaz keeps shipping internal TestFlight
builds through its GitHub lane.
