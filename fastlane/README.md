# Release: the signed, notarized DMG

`bundle exec fastlane dmg` turns the checked-out commit into a disk image that
opens on any Mac without a Gatekeeper warning, even offline. It first checks,
without contacting Apple, that the working copy is clean (untracked files
count), the tools and settings are there, the Developer ID identity of team
3VN358756R is in the keychain and the project's version is usable. Then it runs
the unit tests, registers the App ID if needed, reuses or renews the
`InvoicesTracker Developer ID` provisioning profile, archives the app, exports
it signed with that identity, checks that the working copy is still the clean
one it started from, notarizes and staples the app, puts it in a
drag-to-Applications disk image, signs, notarizes and staples the image, and
verifies the image and the app. The version and build number come from the
Xcode project; nothing is bumped, committed or tagged, and the DMG is not
published anywhere. To build the DMG on GitHub, and to publish it, see
[Release from GitHub](#release-from-github); to do the same from this Mac, see
[Release from this Mac](#release-from-this-mac).

## Prerequisites

- Ruby 4.0.5 through rbenv (`.ruby-version`), then `bundle install` in the
  repository root.
- `brew install python xcbeautify`. Python 3.10 or newer runs dmgbuild, which
  makes the disk image; the lane installs dmgbuild into `build/dmg-env` on its
  first run (see [The first run](#the-first-run)).
- The Developer ID Application certificate of team 3VN358756R, with its private
  key, in the login keychain.
- `fastlane/.env`, copied from `fastlane/.env.example` and filled in, with the
  App Store Connect API key (`AuthKey_<key id>.p8`) beside it in `fastlane/`.
  Both are gitignored. fastlane's own `APP_STORE_CONNECT_API_KEY_*` names for
  the three settings work as well. The key must be an App Store Connect API
  **Team** key of team 3VN358756R whose role can register App IDs, manage
  provisioning profiles and notarize (Admin covers all three); a key whose role
  is too low fails a few minutes into the run with Apple's bare 403.

## Usage

From the repository root, with everything committed:

    bundle exec fastlane dmg [skip_tests:true]
    ./Scripts/release.sh [--skip-tests]

`skip_tests:true` and `--skip-tests` skip the unit tests. Uncommitted changes
stop the lane before anything is built. The lane checks the working copy again
right after the app is archived: if HEAD has moved or a file has changed since
the preflight, it stops before any DMG exists, because the app would then match
no commit. Commit or stash, then run it again. The committed
`fastlane/.env.default` turns off fastlane's update check, whose banner would
bury the lane's result.

## Output

`build/InvoicesTracker-<version>-<build>.dmg`, for example
`build/InvoicesTracker-1.0-1.dmg`. A DMG of that name is deleted when a run
starts, and the new one appears only once it has passed verification, so a
failed run leaves none. The archive, the exported app and the other
intermediate files are in `build/release/`. The Python environment with dmgbuild
is in `build/dmg-env/`, outside `build/release/`, so that it outlasts the runs.
The window of the disk image (its size, the icon positions and the link to
`/Applications`) is laid out by `fastlane/dmg_settings.py`.

The lane names the commit it builds, as the seven-character short SHA: in the
`Building <short sha> …` line after the preflight, and at the end in
`DMG ready: <path> (<short sha>)`, so the run's output says which commit a DMG
was built from. The DMG itself does not carry the SHA.

The lane shows xcodebuild's output through xcbeautify. The full xcodebuild logs
are in `~/Library/Logs/scan` (the tests) and `~/Library/Logs/gym` (archive and
export).

## The first run

The lane installs dmgbuild with pip into a virtual environment in
`build/dmg-env`, from `fastlane/requirements-dmg.txt`, which pins dmgbuild and
what it needs to exact versions with their hashes. That needs network access to
PyPI, and happens again only when that file changes. Delete `build/dmg-env` to
have it installed again, for example after the Python it was made with was
removed.

macOS may ask whether `codesign` may use the Developer ID key in the login
keychain. Enter the login password and choose Always Allow.

A run that has to create or renew the profile shows two `get_provisioning_profile`
steps in fastlane's summary, the first marked 💥: that is the attempt to reuse
the profile failing, as expected, and the second one creates it.

## Release from GitHub

The workflow `.github/workflows/release.yml`, named "Release", makes the same
DMG as `bundle exec fastlane dmg` on a GitHub-hosted Mac, and can publish it. A
run builds the branch you choose and leaves the signed, notarized DMG as the
run's artifact. With the `deploy` box ticked it also publishes a GitHub release
with a signed Sparkle update feed, and installed copies of the app offer that
release as an update. The workflow commits, pushes and bumps nothing: the
version and the build number are bumped in a pull request first.

It runs the lane `ci_dmg` and, for a deploy, `sparkle_feed`. `ci_dmg` refuses to
run anywhere but on a CI runner (`CI=true`); on a Mac, use `dmg`. The build job
runs on GitHub's `xcode-27` runner (macOS 27) and selects Xcode 27.1. Runs go
one at a time: a run started while another is going waits in the queue, and none
is cancelled.

### One-time setup

You need the `gh` command-line tool, signed in (`gh auth login`) to the account
that owns the repository.

Make the environment. In the repository's Settings, open Environments and make a
new environment named `release`. Under "Deployment branches and tags" choose
"Selected branches and tags" and add `main`. The secrets live in this
environment, so a workflow file edited on another branch cannot reach them.

The environment holds six secrets:

- `DEVELOPER_ID_P12`: the Developer ID Application certificate of team
  3VN358756R with its private key, as a .p12 file in base64.
- `DEVELOPER_ID_P12_PASSWORD`: the password of that .p12 file.
- `ASC_KEY_ID`: the ID of the App Store Connect API key.
- `ASC_ISSUER_ID`: the issuer ID of that key.
- `ASC_KEY_P8`: the text of the key file, `AuthKey_<key id>.p8`.
- `SPARKLE_PRIVATE_KEY`: the Sparkle private key, as `generate_keys -x` exports
  it.

The API key is the same kind as the local lane needs: a **Team** key of team
3VN358756R whose role can register App IDs, manage provisioning profiles and
notarize.

The repository is public, so the key files that the steps below make are saved
outside its checkout, and no key goes through the clipboard.

Export the Developer ID identity. In Keychain Access, open My Certificates,
select "Developer ID Application: … (3VN358756R)" together with its private key
and choose File > Export Items…, then save it as a .p12 file with a password in
a folder outside the checkout, the Desktop for example. Send the file as base64
straight into the secret and set the password:

    base64 -i ~/Desktop/DeveloperID.p12 | gh secret set DEVELOPER_ID_P12 --env release --repo Chlup/InvoicesTracker
    gh secret set DEVELOPER_ID_P12_PASSWORD --env release --repo Chlup/InvoicesTracker

`gh` asks for the password with the second command. Delete the .p12 file
afterwards. The App Store Connect secrets are set the same way; `ASC_KEY_P8` is
the key file itself, which sits in `fastlane/`, where git ignores it:

    gh secret set ASC_KEY_ID --env release --repo Chlup/InvoicesTracker
    gh secret set ASC_ISSUER_ID --env release --repo Chlup/InvoicesTracker
    gh secret set ASC_KEY_P8 --env release --repo Chlup/InvoicesTracker < fastlane/AuthKey_<key id>.p8

`generate_keys` is in the `bin` folder of the Sparkle 2.10.1 download, for
example `~/SparkleTools/bin`; set `sparkle_bin` to yours. The Sparkle key sits in
the login keychain, made with `generate_keys --account InvoicesTracker`. Export
it to a file in a temporary folder outside the checkout and set the secret from
that file:

    sparkle_bin=~/SparkleTools/bin
    dir=$(mktemp -d)
    "$sparkle_bin/generate_keys" --account InvoicesTracker -x "$dir/sparkle-key.txt"
    gh secret set SPARKLE_PRIVATE_KEY --env release --repo Chlup/InvoicesTracker < "$dir/sparkle-key.txt"

Before you remove the folder, keep a backup of the Sparkle key: copy
`sparkle-key.txt` from it to a password manager, for example. Installed copies
accept only updates signed with that key, so if it is lost they can never accept
another update. Then remove the folder, in the same terminal window:

    rm -rf "$dir"

### Starting a run

From the web, open the repository's Actions tab, choose "Release" in the list of
workflows and press "Run workflow". Leave "Use workflow from" on `main`: a run
from any other ref stops at its first step. Fill in the form and start it.

From a terminal:

    gh workflow run release.yml -f branch=main -f version=1.7.0 -f build=10 -f deploy=true \
      -f changelog="$(cat notes.md)"

`gh run watch` follows the run. In the form each box is labelled with its
description; the names below are the ones `gh workflow run -f` takes. What the
boxes do:

- `branch`: the branch to build, `main` by default. It only chooses what is
  built; the workflow file always comes from `main`. Spaces around it are
  ignored, and the run stops at its first step when it holds anything but
  letters, digits, `.`, `_`, `-` and `/`, starts with `-` or contains `..`.
- `version` and `build`: the marketing version (X.Y or X.Y.Z) and the build
  number. Spaces around them are ignored. The run stops at its first step when
  one is not of that form, and before anything slow when it is not the one in
  the project on that branch (`MARKETING_VERSION` and `CURRENT_PROJECT_VERSION`).
- `changelog`: the release notes in Markdown. A deploy needs them: they become
  the text of the release and what Sparkle's update window shows. The box in the
  Actions form is one line, so type `\n` where a line break belongs. A text with
  real line breaks passed through `gh workflow run` keeps them. Every line break
  shows, on the release page and in the update window alike: the run ends each
  line that another line follows with two spaces, Markdown's mark for a line
  break, because the update window would otherwise join the lines into one. An
  empty line, `\n\n` in the box, starts a new paragraph.
- `skip_tests`: skips the unit tests.
- `deploy`: also publishes the release and the update feed. Without it the run
  only builds the DMG, and nothing else changes.

The run checks what it can before it builds anything slow, and reports every
problem at once: the typed numbers against the branch's, the working copy, the
tools, the API key and the Developer ID identity. A deploy also checks that the
changelog is not empty, that the tag does not exist yet, that the build number
is higher than the newest published one, and that the app's `SUFeedURL` is the
official feed address and its `SUPublicEDKey` the public half of
`SPARKLE_PRIVATE_KEY`. A branch whose app has no Sparkle cannot be deployed. A
branch that adds or changes a file under `.github/workflows/` compared with
`main`, the default branch, cannot be deployed either: GitHub does not let the
workflow's token publish a release of such a commit. The run reports it with the
other problems before it builds anything, and checks it again when it makes the
feed. Merge `main` into the branch, or land the workflow change on `main` first.

### What a run leaves

Every run, deploy or not, uploads the DMG as the run's artifact,
`InvoicesTracker-<version>-<build>.dmg`: the file itself, not a zip, signed,
notarized and stapled. It is uploaded as soon as it has passed verification, so
a deploy that fails later still leaves it. Find it at the bottom of the run's
page. The run's summary names the commit, the version and the build.

A deploy then makes the update feed, and a second job publishes the release
"InvoicesTracker <version> (<build>)": the changelog as its text, not a
pre-release, with the DMG and `appcast.xml` attached. The job creates it as a
draft and attaches the two files to it. Then it makes the tag
`v<version>-<build>` at the built commit, and only then publishes the draft and
marks it as the Latest release. A tag of that name that exists by then stops the
run before anything is published. Publishing is the moment installed copies can
see the release: they read
`https://github.com/Chlup/InvoicesTracker/releases/latest/download/appcast.xml`,
so a copy with an older build is offered the update within a day, or at once
from "Zkontrolovat aktualizace…". Each release's `appcast.xml` lists only its own
version.

### When a deploy fails

The release is a draft until the very end, and the publish job removes only what
it made. If it fails or is stopped after it created the draft, it asks GitHub
whether the release is still a draft and deletes it if so. It finds the draft by
its ID, the number GitHub gave the release when it was created, and never by its
tag, so a draft of the same tag that someone else made is left alone. It touches
the tag only if the release was a draft, or is gone. Then it deletes the tag
`v<version>-<build>`, but only if it made that tag, the tag still points at the
built commit and no published release uses it. So the next run starts clean.

The job cannot always tell whether a draft or a tag is its own. A request may
fail in a way that does not say whether GitHub did what it was asked, or the job
may be stopped in the middle of one. Then its log says that GitHub may have made
the draft or the tag all the same, and the job does not delete it, because one
of that name could be someone else's. When the job cannot tell whether the
release is a draft, because its question fails or gets no clear answer, it
leaves the release and any tag it made or may have made, and its log names both.
The release may be published, and a published release uses its tag. The log also
says where to look when the job could not delete the draft or the tag. Check the
Releases page (https://github.com/Chlup/InvoicesTracker/releases) or the Tags
page (https://github.com/Chlup/InvoicesTracker/tags), and delete the leftover if
the run made it, before you run again: a run stops at a release or a tag of the
name it wants. A release that is not a draft any more was published. The job
never touches it or its tag; look at it before you do anything else. When the
build job fails nothing is published, and the DMG is still there if it got that
far.

If you cancel the run while the publish job is going, the job cleans up in the
same way, if it gets to. GitHub gives the job 10 seconds after the cancel, and
ends the step's processes if they still run then. A call to GitHub that is
running when you cancel is not interrupted: the cleanup starts when it ends. A
long upload can take all 10 seconds. Then the cleanup is cut short or never
starts, and what it had not removed yet stays. Delete that as above before you
run again.

When creating the draft, making the tag or publishing fails with HTTP 404 or
403, the next line of the job's log names the likely cause. GitHub answers that
way when the built commit adds or changes a file under `.github/workflows/`
compared with `main`, because it does not let the workflow's token publish such
a release. This is the rule from [Starting a run](#starting-a-run): merge `main`
into the branch, or land the workflow change on `main` first, and run the
release again.

### Two warnings

Only the workflow and `Scripts/release-local.sh` should create releases. The app
reads the feed from the Latest release, so a release made by hand and marked
Latest, without an `appcast.xml`, makes the update check of every installed copy
fail, and the next deploy stops at it.

Anyone with write access can build their own branch with these secrets. The
workflow stops unless it was started from `main` by someone with admin, maintain
or write access, and only `main` can reach the `release` environment. But the
`branch` box chooses what is built, and that branch's own build scripts and
tests run on the runner, next to the signing identity and the API key. Give
write access only to people you would trust with the secrets.

### What differs on the runner

The tests are signed ad hoc, because the runner has no Apple Development
certificate: `CODE_SIGN_IDENTITY=-`, manual signing, no team and no profile. The
four suites that fail when an operation takes longer than 500 ms are left out,
because GitHub's shared runners are slower than a Mac: `InvoiceListPerformanceTests`,
`InvoiceNetIncomePerformanceTests`, `InvoiceRepositoryPerformanceTests` and
`SearchPerformanceTests`. The `dmg` lane still runs them.

The archive is signed with the Developer ID identity, from a temporary keychain
with a random password that the run deletes at the end. Only the app target is
switched to manual signing for the archive, and the project file is put back
before the working copy is checked again.

There is no `fastlane/.env` on a runner. The preflight's message about a
missing App Store Connect setting still says "is not set in fastlane/.env", but
there the values come from the secrets of the `release` environment:
`ASC_KEY_ID` and `ASC_ISSUER_ID` are the secrets of those names, and
`ASC_KEY_FILEPATH` is set by the workflow to the key file it writes from
`ASC_KEY_P8`. Look at those secrets when the message appears in a run.

## Release from this Mac

`Scripts/release-local.sh` makes the release of the workflow "Release" on this
Mac, for the times when no GitHub runner picks the job up. It takes what the
workflow's form takes: it builds a branch as GitHub has it, leaves the signed,
notarized DMG in `build/`, and with `--deploy` publishes the GitHub release and
the update feed. It runs the lanes `release_dmg` and, for a deploy,
`sparkle_feed`. Like the workflow it commits, pushes and bumps nothing. In
Claude Code, `/release-local` asks for the inputs, checks them and runs the
script once you confirm.

### What it needs

- All of the [Prerequisites](#prerequisites). `fastlane/.env` is looked for in
  the checkout the script is in and then, for a worktree, in the repository's
  main checkout. The `.env` and the `.p8` files beside it are linked into the
  copy that is built, and the script never opens them. A path in
  `ASC_KEY_FILEPATH` that starts with `/` or `~` works wherever it leads; any
  other has to name a `.p8` file that lies directly in that `fastlane/` folder.
- A branch that has the lane `release_dmg`; to build an older branch, merge
  `main` into it first.
- The network. A release is built in a fresh copy of the branch, so nothing of
  earlier builds is reused, and dmgbuild is installed from PyPI again each time.
- With an SSH `origin` whose key has a passphrase, load the key into the agent
  first (`ssh-add`): the tools of a release have no terminal to ask for it on.

A deploy is checked as one on GitHub is (see [Starting a run](#starting-a-run)),
and also needs:

- `gh`, signed in (`gh auth login`) to an account that may write to the
  repository;
- the Sparkle private key in the login keychain, where
  `generate_keys --account InvoicesTracker` put it;
- the release scripts of your checkout (`Scripts/release-local.sh`,
  `Scripts/ci/publish-release.sh` and `fastlane/lib/`) as they are on `main` on
  GitHub;
- no run of the workflow "Release" that is queued, waiting or going.

### Running it

From the root of the checkout:

    Scripts/release-local.sh --version 1.7.0 --build 10
    Scripts/release-local.sh --version 1.7.0 --build 10 --deploy --changelog "$(cat notes.md)"

The options are the boxes of the workflow's form, with the rules of
[Starting a run](#starting-a-run): `--branch` (`main` unless given),
`--version`, `--build`, `--changelog`, `--skip-tests` and `--deploy`.
`--commit SHA` refuses to build when the branch is no longer at that commit.
`--help` lists them all.
With `check` as its first word, and the same options, the script only says as
JSON whether the release could be made. It builds nothing and does not read the
keychain. `suggest-branches` prints branches to choose from, and
`suggest-numbers --branch B` the version and build of a branch, both as JSON.

macOS may ask two questions about keys, and they have different answers:

- Whether `codesign` may use the Developer ID key: enter the login password and
  choose Always Allow, as on [The first run](#the-first-run).
- With `--deploy`, whether `security` may use the Sparkle key, which the script
  reads at the start of the run: enter the login password and for this Sparkle
  key choose Allow, never Always Allow. With Always Allow any program on the Mac
  could read it without asking, and whoever has that key can sign an update that
  installed copies accept. The script passes the key to its two lanes only, and
  never prints it, writes it to a file or puts it on a command line.

The question about the Sparkle key comes at the start of the run, so stay at the
Mac until then; the one about `codesign`, if it comes, comes during the build.
The script keeps the Mac and its display awake, but do not lock the screen while
the tests run: they open windows, and one of them fails on a locked screen.
Closing the lid or losing the network can stop the run; start it again. Only one
local release runs at a time.

### Tests

The tests leave out the four timing suites, as on the runner. When tests fail,
only those run once more, on their own, and the release goes on if all of them
pass then. It stops if one fails again, if the test process crashed, was killed
or quit, and if the run failed without naming a failed test, as after a build
error. The output names every test that needed the second run, and when they
passed it says so in the line `Tests that needed a second run: …`.

### What a run leaves

The branch is checked out in a temporary git worktree under `build/`, which is
removed however the run ends, unless the script itself is killed (`kill -9`);
then the next release clears it once its checks have passed. Your checkout, its
branch and what is not committed there stay as they are.

The DMG is `build/InvoicesTracker-<version>-<build>.dmg` of your checkout.
Unlike with the `dmg` lane, an earlier DMG of the same name stays there until
the new one is complete. So take a DMG there for the new one only when the run
named it: in its `release-local: DMG: ` line, or in the message
`the update feed could not be made, the DMG is …`.

The script's own lines start with `release-local: `. When everything is built,
it names the commit, the version and build, and the DMG's path. It exits with 0
when done, 1 when it failed, 2 for a command line that it cannot read, and 128
plus the signal's number when it was stopped.

A deploy puts the update feed in `build/feed/` and hands it to
`Scripts/ci/publish-release.sh`, which publishes it as it does for the workflow
and prints the address of the release. The next deploy deletes an earlier
`build/feed/` once its checks have passed and it has read the Sparkle key.

### When it fails

Nothing is published before the line `release-local: publishing`, and Ctrl-C
until then stops the run and removes the temporary copy. The release is also not
published when your release scripts changed during the build, or git could not
compare them: the DMG and `build/feed/` stay, and the output says how to publish
them.

If only the publishing fails, `build/feed/` stays, and this publishes it again
from the root of the checkout:

    GITHUB_REPOSITORY=Chlup/InvoicesTracker Scripts/ci/publish-release.sh build/feed

After a failure the publish script removes only what this run made: the draft if
the release is still a draft, and then the tag if it still points at the built
commit and no published release uses it.
Where it cannot tell, or a delete fails, a draft or a tag may be left, and its
output says which and where to look, as in
[When a deploy fails](#when-a-deploy-fails). A script that is killed while it
publishes (`kill -9`) can leave a draft, a tag or even the published release, and
no word about it: look at the releases and the tags on GitHub then. Before you
publish or deploy again, delete a draft or a tag that the failed publish left:
both stop at it. A release that was published is never touched.

### What differs from the workflow

- The author of the release on GitHub is your account, not
  `github-actions[bot]`.
- The app is built with the Xcode selected on the Mac (`xcode-select -p`). The
  workflow selects Xcode 27.1.
- Signing uses the login keychain, as in the `dmg` lane, not a temporary one.
- Failed tests get the second run described above. The workflow has none.
- The tests open windows on the Mac, and a locked screen makes one of them fail
  in the second run too.
- A branch without the lane `release_dmg` cannot be built this way.
- A branch that adds or changes a file under `.github/workflows/` cannot be
  deployed, as in the workflow, although your account could publish it.
- Instead of checking who started the run, a deploy checks that `gh` may write
  to the repository.

## Tests

    bundle exec rake test

runs the unit tests of the helpers in `fastlane/lib/invoices_tracker/`, of
`Scripts/release.sh`, `Scripts/release-local.sh` and
`Scripts/ci/publish-release.sh`, and checks of the lane `release_dmg`, of the
skill `/release-local` and of the release workflow's file. The workflow checks
run `actionlint` as well when it is installed (`brew install actionlint`);
`.github/actionlint.yaml` tells it about the `xcode-27` runner label and the
`queue` key, which its current version does not know yet. The check of
`Scripts/release-local.sh` with `shellcheck` is skipped without it.
