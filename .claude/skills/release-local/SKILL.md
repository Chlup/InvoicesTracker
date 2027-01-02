---
name: release-local
description: >-
  Use when the user explicitly asks to build or publish a release of this app
  (InvoicesTracker) on this Mac, or asks for a local build or a local release of
  a branch. Not for the GitHub "Release" workflow, for compiling the app or for
  verifying a change.
argument-hint: "[branch] [version (build)] [skip tests] [publish] [release notes]"
---

# Release from this Mac

## Scope

`Scripts/release-local.sh` makes on this Mac the release that the "Release"
workflow makes on GitHub: a signed, notarized DMG and, with deploy, the GitHub
release that installed copies are offered as an update. `fastlane/README.md`,
"Release from this Mac", says what it needs and what it leaves.

A request for a local build or a local release of a branch, such as "Make a
local build of main, skip the tests.", means the DMG of this skill. Compiling
the app and verifying a change are not meant.

Start only on the user's explicit request, never on your own initiative. When a
run on GitHub waits for a runner, you may say that this skill exists, but start
nothing. A deploy from this Mac is refused while a run of the workflow "Release"
is unfinished, and cancelling that run is the user's decision.

Run the script from the root of the checkout or worktree that the session works
in. It builds the branch as GitHub has it, so what is not pushed is not in the
release. The DMG goes to `build/` of that checkout.
`Scripts/release-local.sh --help` lists its commands and options.

## 1. Gather the request

Take from the request what it says: branch, version, build (`1.18.0 (22)` is
version 1.18.0, build 22), tests, deploy and release notes. Ask for everything
it leaves open, and fill in nothing silently, a default included. Ask one
question at a time and wait for the answer. Where there are choices, ask a
choice question (Claude Code: AskUserQuestion) and mark the default with
"(default)". A typed answer is always fine. Never guess what an unclear word
means.

The questions, in this order:

1. **Branch.** Offer `main` (default) and the other branches of:

   ```bash
   Scripts/release-local.sh suggest-branches
   ```

2. **Version and build.** Always run, also when the request gives the version
   and the build:

   ```bash
   Scripts/release-local.sh suggest-numbers --branch 'main'
   ```

   A release takes only the pair that the branch has. Skip the question only
   when the request names the pair that it prints. Otherwise ask one question
   with two choices: that pair, as `<version> (<build>)`, and "Stop, I need
   other numbers". When the request names another pair, say which pair the
   branch has before you ask. Other numbers are raised in a pull request first.

   When `problems` is not empty, say them at once. The pair can still be built
   without deploy, but a deploy needs them solved: when that release is
   published already, or the build is not higher than the newest published one,
   the numbers have to be raised in a pull request. A tag that a failed publish
   left stops a deploy too: raising the numbers is one way out, and
   `fastlane/README.md`, "When it fails", describes the other.

   When the request asks for a deploy and `problems` says that the pair cannot
   be deployed, ask this instead, also when the question would be skipped, and
   name `<version> (<build>)` in it: "Build the DMG without publishing" or
   "Stop". The first drops the deploy and the changelog, which the form in step
   3 shows.

3. **Tests.** "Run tests (default)" or "Skip tests".

4. **Deploy.** "DMG only (default)" or "Publish the release".

5. **Changelog.** Only with "Publish the release". Ask in plain text for the
   release notes. Keep the user's text word for word. Never write or improve it.

Both `suggest-` commands print JSON. A `note` says what got no answer or what is
wrong: mention it in one line. When it says that there is no such branch, or
that the name is not a branch name, ask for the branch again. With any other
note and no `problems`, `deployable: false` does not say that the pair is used
up. Without suggestions, ask in plain text. A command that prints no JSON
failed: report what it printed.

## 2. Check it

Pass every value as a separate argument, in single quotes. Never paste a value
into other shell source. A branch has only letters, digits, `.`, `_`, `-` and
`/`, a version is X.Y or X.Y.Z, and a build is a whole number. Put nothing else
into a command: ask again.

```bash
Scripts/release-local.sh check --branch 'main' --version '1.18.0' --build '22'
```

Add `--skip-tests` for "Skip tests". For "Publish the release" add `--deploy`
and `--changelog` with the user's text. A text without a single quote goes in
single quotes. Any other text goes through a quoted here-document, in the same
command, whose end word is no line of the text:

```bash
IFS= read -r -d '' changelog <<'RELEASE_NOTES'
- The client's address is printed again
RELEASE_NOTES
Scripts/release-local.sh check --branch 'main' --version '1.18.0' --build '22' --deploy --changelog "$changelog"
```

`check` builds and publishes nothing and does not read the keychain. It prints
JSON: `ready`, `problems`, `commit`, `subject`, `changelog`, `tag` and the typed
values. Exit 0 means ready. Otherwise say every problem, solve them with the
user and check again. Without JSON, report what it printed.

## 3. Confirm with the user

Show the whole form once: branch, the commit and its subject, version (build),
tests, deploy and, for a deploy, the `changelog` that `check` printed. Say what
applies:

- A deploy publishes the release to every installed copy of the app. Without
  deploy nothing is published.
- With tests, test windows open on this Mac, and the screen must not be locked
  while the tests run.
- With deploy, macOS may ask, soon after the start, whether `security` may use
  the Sparkle key: enter the login password and choose Allow, never Always
  Allow. With Always Allow any program on the Mac could read the key without
  asking.
- macOS may ask whether `codesign` may use the Developer ID key. That is another
  key: `fastlane/README.md` says Always Allow for it.

Then ask one choice question: "Start the release" or "Change something". Ask it
every time: a yes in the request does not replace it. After a change, run
`check` again and ask again. Without "Start the release", release nothing.

## 4. Run it

Run the script in the background, as a background task of the host (Claude
Code: Bash with `run_in_background`), with the options of the confirmed check,
without the word `check`, and with `--commit` set to the `commit` that check
printed:

```bash
Scripts/release-local.sh --branch 'main' --version '1.18.0' --build '22' --commit '<commit>'
```

A shell variable does not last from one command to the next, so a here-document
for the changelog is written again, in front of the script in the same command.
Do not pipe the script into another program or put another command behind it, so
that its exit status stays visible. The session may ask for permission to run
it, which is intended.

A release takes a while. Wait for the host to report that it ended, and start no
other one meanwhile.

If the run says that the branch moved since it was confirmed, nothing was built.
Check again, show the new commit and ask again.

## 5. Report

Exit status 0 means done, 1 failed, 2 a command line that cannot be read, and
128 plus the signal's number a run that was stopped. The script's own lines
start with `release-local: `. Read the end of the output. Then search all of it
for `Tests that needed a second run:`, which the build prints long before the
end, and only when the second run passed. After a failed one the names are under
`Running the failed tests once more:`.

After a success report:

- the commit, the version and build, from `release-local: commit: ` and
  `release-local: release: `;
- the DMG's path, from `release-local: DMG: `;
- with deploy, the release's address, from the publish script's line
  `Published`;
- the tests that needed a second run, or that none did, or that the tests were
  skipped.

After a failure or a stop report which step stopped, why, which tests needed a
second run, and what is left:

- The temporary copy is removed, and the script says so if it could not remove
  it. A host that stops the background task may kill the script before it gets
  there. Then the output has no line `release-local: stopped by`, and the copy
  may still be in `build/release-local/` until the next release that passes its
  checks clears it. It holds links to the key files and no key.
- A DMG in `build/` is the new one only when the run named it, in its
  `release-local: DMG: ` line or in "the update feed could not be made, the DMG
  is". Otherwise do not take a DMG there for the new one.
- Before the line `release-local: publishing`, nothing was published.
- If the release scripts of the checkout changed or could not be compared, the
  DMG and `build/feed` stay, and the output says how to publish them.
- If the publishing failed, `build/feed` stays. Report the line `If only the
  publishing fails, repeat it with:`, and what the publish script says it
  deleted or left, such as a draft or a tag. `fastlane/README.md`, "When a
  deploy fails", explains it.
- A run that was killed while it published ends with no word about what it left:
  that can be a draft, a tag or even the published release. Look at the releases
  and the tags on GitHub, and report what is there.

Show a command that publishes, and run it only if the user then asks for it.

## What this skill never does

- It never reads `fastlane/.env`, a `.p8` file or anything in the keychain.
- It never releases without the confirmation.
- It never runs a deploy again by itself.
- It never deletes a release, a draft or a tag.
- It never cancels a run on GitHub by itself.
- It never changes `.claude/settings.json`.
- It never raises, commits or pushes a version or build number.
- It never fills in a value that the user did not give or pick.
