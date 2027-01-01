# frozen_string_literal: true

require "digest"
require "fileutils"
require "json"
require "minitest/autorun"
require "open3"
require "rbconfig"
require "shellwords"
require "tmpdir"
require "process_helper"

# Drives Scripts/release-local.sh in a scratch checkout: a clone of a bare repository in a temporary folder, with copies
# of the scripts and a small project. gh, security, bundle and caffeinate are fakes that log their calls, and a
# stand-in takes the place of the publish script, so no test reaches GitHub, the keychain or a build. The key folder
# holds made-up files.
class InvoicesTrackerReleaseLocalScriptTest < Minitest::Test
  include InvoicesTrackerProcessHelper

  REPO_ROOT = File.expand_path("../..", __dir__)
  SCRIPT = "Scripts/release-local.sh"

  # The folders of one test: the bare repository that stands for GitHub, the repository that pushes to it, the clone
  # the script runs in, the folder of the fakes and the log of their calls.
  Checkout = Struct.new(:root, :origin, :seed, :path, :bin, :log, keyword_init: true)

  # A release that ran to its end: what it printed, its status, and the process ID it had.
  Release = Struct.new(:stdout, :stderr, :status, :pid, keyword_init: true) do
    # The lines of its own, without what they start with.
    def own_lines
      stdout.lines(chomp: true).grep(/\Arelease-local: /).map { |line| line.delete_prefix("release-local: ") }
    end
  end

  # Git without the settings of the machine, with an identity for the commits.
  GIT_ENVIRONMENT = {
    "GIT_CONFIG_GLOBAL" => File::NULL, "GIT_CONFIG_NOSYSTEM" => "1",
    "GIT_AUTHOR_NAME" => "Test", "GIT_AUTHOR_EMAIL" => "test@example.invalid",
    "GIT_COMMITTER_NAME" => "Test", "GIT_COMMITTER_EMAIL" => "test@example.invalid"
  }.freeze

  # The variables of these tests that the script gets, too. Nothing else gets through: no token that gh would sign in
  # with, no file that a shell would run first, and nothing of Bundler, which runs these tests. Bundler also keeps the
  # PATH from before, which a release goes back to and which leads to the real tools.
  INHERITED = %w[TMPDIR USER].freeze

  # How the script is started, and how the tools that it will find are looked up: with the variables it is given alone.
  ISOLATED = { unsetenv_others: true }.freeze

  # The tools that a test must never start for real.
  FAKED_TOOLS = %w[bundle caffeinate gh security].freeze

  # Prints where the tools it is given the names of are found in a release, which goes back to the environment from
  # before Bundler: one path a line, empty when a tool is not found. It starts none of them.
  FIND_TOOLS = <<~'RUBY'
    require "bundler"
    Bundler.with_unbundled_env do
      folders = ENV.fetch("PATH", "").split(File::PATH_SEPARATOR)
      ARGV.each { |name| puts folders.map { |folder| File.join(folder, name) }.find { |path| File.executable?(path) } }
    end
  RUBY

  # A stand-in for gh. The tag of the release is there when FAKE_GH_TAG is found, the account may push unless
  # FAKE_GH_PUSH says false, and FAKE_GH_RUNS is the answer about the runs of the workflow. Nothing is published and
  # no branch has workflow files. FAKE_GH_DOWN makes every call fail.
  FAKE_GH = <<~'SH'
    #!/bin/sh
    printf 'gh %s\n' "$*" >> "$FAKE_LOG"
    not_found() {
      echo 'gh: Not Found (HTTP 404)' >&2
      exit 1
    }
    if [ -n "${FAKE_GH_DOWN:-}" ]; then
      echo 'gh: Bad Gateway (HTTP 502)' >&2
      exit 1
    fi
    case "$*" in
      "api repos/Chlup/InvoicesTracker") printf '{"permissions":{"push":%s}}\n' "$FAKE_GH_PUSH" ;;
      "api repos/Chlup/InvoicesTracker/git/ref/tags/"*) [ "$FAKE_GH_TAG" = found ] && echo '{}' || not_found ;;
      "api repos/Chlup/InvoicesTracker/releases/latest") not_found ;;
      "api repos/Chlup/InvoicesTracker/contents/"*) not_found ;;
      "api repos/Chlup/InvoicesTracker/actions/workflows/release.yml/runs?per_page=100")
        printf '%s\n' "$FAKE_GH_RUNS" ;;
      *)
        echo "fake gh: no answer for: $*" >&2
        exit 99 ;;
    esac
  SH

  # A stand-in for caffeinate.
  FAKE_CAFFEINATE = <<~'SH'
    #!/bin/sh
    printf 'caffeinate %s\n' "$*" >> "$FAKE_LOG"
  SH

  # A stand-in for security, which prints FAKE_KEY. Without one it fails as for an item that is not there, and with
  # FAKE_SECURITY_WAITS it waits like one whose dialog nobody answers.
  FAKE_SECURITY = <<~'SH'
    #!/bin/sh
    printf 'security %s\n' "$*" >> "$FAKE_LOG"
    [ -z "${FAKE_SECURITY_WAITS:-}" ] || sleep 20
    if [ -z "$FAKE_KEY" ]; then
      echo 'security: made-up reason' >&2
      exit 44
    fi
    printf '%s\n' "$FAKE_KEY"
  SH

  # A stand-in for bundle and for the publish script. It logs its call, and with it in FAKE_DETAILS, one JSON object a
  # line, what it was given: its folder, the names of its variables, the values of a few, only a digest of the key, and
  # the links in fastlane/. For release_dmg it makes the DMG, for sparkle_feed the feed. FAKE_FAILS names the steps that
  # fail, which they do once they have made their files, and FAKE_WAITS the one that waits until the file FAKE_GO is
  # there. The steps in FAKE_MAKES_NOTHING make no files, and release_dmg adds a line to the file FAKE_CHANGES.
  FAKE_STEP = <<~'RUBY'
    require "digest"
    require "fileutils"
    require "json"

    $stdout.sync = true
    publishing = File.basename($PROGRAM_NAME) == "publish-release.sh"
    step = if publishing then "publish"
           else ARGV.first == "exec" ? ARGV[2] : ARGV.first
           end
    call = publishing ? "publish #{ARGV.join(' ')}" : "bundle #{ARGV.join(' ')}"
    links = Dir.children("fastlane").sort.select { |name| File.symlink?("fastlane/#{name}") }
    details = {
      "step" => step, "pid" => $$, "folder" => Dir.pwd, "names" => ENV.keys,
      "values" => ENV.to_h.slice(
        "BUNDLE_FROZEN", "FASTLANE_XCODEBUILD_SETTINGS_TIMEOUT", "GITHUB_REPOSITORY", "LANG", "LC_ALL",
        "RELEASE_CHANGELOG"
      ),
      "key" => ENV["SPARKLE_PRIVATE_KEY"] && Digest::SHA256.hexdigest(ENV["SPARKLE_PRIVATE_KEY"]),
      "head" => `/usr/bin/git rev-parse HEAD`.strip, "files" => Dir.children("."),
      "links" => links.to_h { |name| [name, File.read("fastlane/#{name}")] },
      "ignored" => %w[INT TERM HUP].select { |name| trap(name, "DEFAULT") == "IGNORE" }
    }
    File.write(ENV.fetch("FAKE_DETAILS"), "#{JSON.generate(details)}\n", mode: "a")
    File.write(ENV.fetch("FAKE_LOG"), "#{call}\n", mode: "a")
    puts "the fake runs #{step}"

    400.times { File.exist?(ENV.fetch("FAKE_GO")) ? break : sleep(0.05) } if ENV["FAKE_WAITS"] == step
    if ENV["FAKE_LEAVES_A_PROCESS"] && step == "release_dmg"
      left = spawn("sleep", "20", in: File::NULL, out: File::NULL, err: File::NULL, pgroup: true)
      File.write(ENV.fetch("FAKE_LEAVES_A_PROCESS"), left.to_s)
    end
    File.write(ENV["FAKE_CHANGES"], "# changed\n", mode: "a") if ENV["FAKE_CHANGES"] && step == "release_dmg"
    numbers = ARGV.grep(/\A(version|build):/).map { |argument| argument.split(":", 2).last }
    dmg = "build/InvoicesTracker-#{numbers.join('-')}.dmg"
    case ENV["FAKE_MAKES_NOTHING"].to_s.split.include?(step) ? nil : step
    when "release_dmg"
      FileUtils.mkdir_p("build")
      ENV["FAKE_DMG_PIPE"] ? File.mkfifo(dmg) : File.write(dmg, "the image of #{details['head']}")
    when "sparkle_feed"
      FileUtils.mkdir_p("build/feed")
      FileUtils.cp(dmg, "build/feed")
      File.write("build/feed/release.json", "{}")
    end
    abort "the fake fails" if ENV["FAKE_FAILS"].to_s.split.include?(step)
  RUBY

  NO_RUNS = '{"workflow_runs":[]}'
  NO_KEYS = "fastlane/.env is missing — copy fastlane/.env.example and fill it in"
  STALE_SCRIPTS = "the release scripts of this checkout are not those of main — update the checkout"

  UNREACHABLE = "GitHub could not be asked — git ls-remote origin failed; check the network and git's access to origin"

  # A git that fails the subcommand FAKE_GIT_FAILS names and hands every other call to the real one.
  FAKE_GIT = <<~'SH'
    #!/bin/sh
    for argument in "$@"; do
      if [ "$argument" = "$FAKE_GIT_FAILS" ]; then
        echo 'fatal: made up for a test' >&2
        exit 128
      fi
    done
    exec /usr/bin/git "$@"
  SH

  # A git whose removal of a worktree takes a moment, and says when it starts.
  SLOW_GIT = <<~'SH'
    #!/bin/sh
    case "$*" in
      *"worktree remove"*) echo 'git worktree remove' >> "$FAKE_LOG"; sleep 0.5 ;;
    esac
    exec /usr/bin/git "$@"
  SH

  # A git that waits for an answer of the remote, and says so with its process ID.
  WAITING_GIT = <<~'SH'
    #!/bin/sh
    case "$*" in
      *ls-remote*) echo "git ls-remote $$" >> "$FAKE_LOG"; exec sleep 20 ;;
    esac
    exec /usr/bin/git "$@"
  SH

  # A git whose comparison of files fails once the folder FAKE_FEED is there, so only the one before the hand-over does.
  LATE_FAILING_GIT = <<~'SH'
    #!/bin/sh
    case "$*" in
      *" diff "*) if [ -d "$FAKE_FEED" ]; then echo 'fatal: made up for a test' >&2; exit 128; fi ;;
    esac
    exec /usr/bin/git "$@"
  SH

  # The pair that the scratch project builds.
  NUMBERS = ["--version", "1.18.0", "--build", "22"].freeze

  # A release of it that is published, too.
  DEPLOY = [*NUMBERS, "--deploy", "--changelog", "Fixes"].freeze

  # A made-up key in the form of a real one.
  KEY = ["made up for these tests, no key."].pack("m0").freeze

  # The DMG of the pair, and the copy that it is built in, as paths inside the checkout.
  DMG = "build/InvoicesTracker-1.18.0-22.dmg"
  COPY = "build/release-local/copy"

  def test_a_form_that_fits_is_ready_and_names_the_commit
    with_checkout do |checkout|
      answer, stderr, status = check(checkout, *NUMBERS)

      assert_equal 0, status.exitstatus, stderr
      assert_equal(
        { "ready" => true, "problems" => [], "branch" => "main", "commit" => head_of(checkout, "main"),
          "subject" => "Start the app", "version" => "1.18.0", "build" => "22", "skip_tests" => false,
          "deploy" => false, "tag" => "v1.18.0-22", "changelog" => "" },
        answer
      )
      assert_empty stderr
    end
  end

  def test_every_problem_is_reported_at_once
    with_checkout do |checkout|
      File.delete(key_file(checkout))

      answer, _stderr, status = check(checkout, "--version", "1.19.0", "--build", "23")

      assert_equal 1, status.exitstatus
      assert_equal false, answer["ready"]
      assert_equal [
        NO_KEYS,
        "the branch's MARKETING_VERSION is 1.18.0, not the typed 1.19.0 — bump it in a PR first",
        "the branch's CURRENT_PROJECT_VERSION is 22, not the typed 23 — bump it in a PR first"
      ], answer["problems"]
    end
  end

  def test_without_deploy_gh_is_never_asked
    with_checkout do |checkout|
      answer, _stderr, status = check(checkout, *NUMBERS)

      assert_equal 0, status.exitstatus, answer.inspect
      assert_empty calls(checkout)
    end
  end

  def test_a_deploy_needs_a_changelog_a_new_tag_write_access_and_no_unfinished_run
    runs = JSON.generate(workflow_runs: [
      { status: "in_progress", display_title: "InvoicesTracker 1.18.0 (22)", html_url: "https://example.test/runs/2" },
      { status: "completed", display_title: "InvoicesTracker 1.17.0 (21)", html_url: "https://example.test/runs/1" }
    ])
    env = { "FAKE_GH_TAG" => "found", "FAKE_GH_PUSH" => "false", "FAKE_GH_RUNS" => runs }

    with_checkout do |checkout|
      answer, _stderr, status = check(checkout, *NUMBERS, "--deploy", env: env)

      assert_equal 1, status.exitstatus
      assert_equal [
        "the changelog is empty — a deploy needs release notes",
        "the release v1.18.0-22 already exists — choose a new build number",
        "gh is signed in to an account that may not write to Chlup/InvoicesTracker",
        "the GitHub workflow is still running: InvoicesTracker 1.18.0 (22) (https://example.test/runs/2) — " \
        "wait for it or cancel it"
      ], answer["problems"]

      answer, _stderr, status = check(checkout, *NUMBERS, "--deploy", "--changelog", "- One\\n- Two")

      assert_equal 0, status.exitstatus, answer.inspect
      assert_equal [true, "- One  \n- Two\n"], answer.values_at("deploy", "changelog")
    end
  end

  def test_a_deploy_from_a_checkout_with_changed_release_scripts_is_refused
    with_checkout do |checkout|
      ["Scripts/release-local.sh", "Scripts/ci/publish-release.sh",
       "fastlane/lib/invoices_tracker/release_notes.rb"].each do |name|
        with_the_file(checkout, name, "#{File.read(in_checkout(checkout, name))}# changed\n") do
          assert_equal [STALE_SCRIPTS], check(checkout, *DEPLOY).first["problems"], "#{name} changed"
        end
      end
      # A file that only the lanes load, so that the script still starts without it.
      with_the_file(checkout, "fastlane/lib/invoices_tracker/dmg_tool.rb", nil) do
        assert_equal [STALE_SCRIPTS], check(checkout, *DEPLOY).first["problems"], "a missing file"
      end
      with_the_file(checkout, "fastlane/lib/extra.rb", "# new\n") do
        assert_equal [STALE_SCRIPTS], check(checkout, *DEPLOY).first["problems"], "a new file"
      end

      push(checkout, "Scripts/ci/publish-release.sh", "# changed on main\n")
      assert_equal [STALE_SCRIPTS], check(checkout, *DEPLOY).first["problems"], "main moved on"
    end
  end

  # Every bundle call of a release is made in the copy, and no release runs the other scripts.
  def test_a_deploy_is_not_refused_for_files_of_the_checkout_that_no_release_runs
    with_checkout do |checkout|
      ["Gemfile", "Gemfile.lock", "Scripts/release.sh", "Scripts/extra.sh"].each do |name|
        File.write(in_checkout(checkout, name), "# changed\n", mode: "a")
      end
      push(checkout, "Gemfile", "# changed on main\n")

      answer, _stderr, status = check(checkout, *DEPLOY)

      assert_equal [0, []], [status.exitstatus, answer["problems"]]
    end
  end

  # As the notes of a file that an old editor saved in Windows-1250, and a commit of stray bytes.
  def test_release_notes_and_a_commit_that_are_not_utf8_are_problems_like_the_others
    not_utf8 = "the changelog is not UTF-8 text — save the notes as UTF-8 and pass them again"
    options = ["--version", "1.19.0", "--build", "22", "--changelog", "Opraveno \xF8".b]
    other_version = "the branch's MARKETING_VERSION is 1.18.0, not the typed 1.19.0 — bump it in a PR first"
    bad_commit = "the commit '\u{FFFD}' is not a full hash of 40 lower-case hex digits"

    with_checkout do |checkout|
      [[], ["--deploy"]].each do |deploy|
        answer, stderr, status = check(checkout, *options, *deploy, "--commit", "\xF8".b)

        assert_equal [1, ""], [status.exitstatus, stderr], deploy.inspect
        assert_equal [not_utf8, bad_commit, other_version], answer["problems"], deploy.inspect
        assert_nil answer["changelog"], deploy.inspect

        release = release(checkout, *options, *deploy)

        assert_equal [1, ""], [release.status.exitstatus, release.stderr], release.stdout
        assert_includes release.own_lines, "  • #{not_utf8}"
        assert_includes release.own_lines, "  • #{other_version}"
        refute_includes release.stdout.b, "\xF8".b
        assert_empty steps(checkout)
      end

      stdout, _stderr, _status = release_local(checkout, "check", *options, "--commit", "\xF8".b)

      refute_includes stdout.b, "\xF8".b
    end
  end

  def test_a_branch_that_moved_since_it_was_confirmed_is_refused
    with_checkout do |checkout|
      confirmed = head_of(checkout, "main")
      push(checkout, "README", "More\n")
      moved = head_of(checkout, "main")

      answer, _stderr, status = check(checkout, *NUMBERS, "--commit", confirmed)

      assert_equal 1, status.exitstatus
      assert_equal ["the branch main moved since it was confirmed: it was at #{confirmed[0, 7]}, " \
                    "now it is at #{moved[0, 7]}"], answer["problems"]
      assert_equal moved, answer["commit"]
      assert_equal 0, check(checkout, *NUMBERS, "--commit", moved).last.exitstatus
    end
  end

  def test_a_branch_without_the_lane_is_refused
    with_checkout do |checkout|
      git(checkout.seed, "switch", "--quiet", "--create", "old")
      push(checkout, "fastlane/Fastfile", "lane :dmg do\nend\n", branch: "old", append: false)

      answer, _stderr, status = check(checkout, *NUMBERS, "--branch", "old")

      assert_equal 1, status.exitstatus
      assert_equal ["the branch old has no release_dmg lane — merge main into it"], answer["problems"]
    end
  end

  def test_a_branch_that_does_not_exist_is_told_from_a_remote_that_cannot_be_reached
    with_checkout do |checkout|
      answer, _stderr, _status = check(checkout, *NUMBERS, "--branch", "nope")

      assert_equal ["there is no branch nope on GitHub"], answer["problems"]

      File.rename(checkout.origin, "#{checkout.origin}.gone")
      answer, _stderr, status = check(checkout, *NUMBERS, "--branch", "nope")

      assert_equal 1, status.exitstatus
      assert_equal [UNREACHABLE], answer["problems"]
      assert_nil answer["commit"]
    end
  end

  # The ref that the clone still has of a deleted branch `topic` keeps git from writing the one of `topic/new`.
  def test_a_ref_of_a_deleted_branch_in_the_way_is_answered_with_how_to_prune_it
    advised = "GitHub could not be asked — git fetch origin failed; run git remote prune origin, as the ref of a " \
              "deleted branch may be in the way, or check the network and git's access to origin"

    with_checkout do |checkout|
      push_branch(checkout, "topic", 1)
      git(checkout.path, "fetch", "--quiet", "origin")
      [checkout.origin, checkout.seed].each { |folder| git(folder, "branch", "--quiet", "-D", "topic") }
      push_branch(checkout, "topic/new", 2)

      answer, _stderr, status = check(checkout, *NUMBERS, "--branch", "topic/new")

      assert_equal 1, status.exitstatus
      assert_equal [advised], answer["problems"]
      stdout, _stderr, _status = release_local(checkout, "suggest-branches")
      assert_equal [[], advised], JSON.parse(stdout).values_at("branches", "note")
      release = release(checkout, *NUMBERS, "--branch", "topic/new")
      assert_includes release.own_lines, "  • #{advised}"
      assert_includes git(checkout.path, "branch", "--remotes"), "origin/topic", "the script never prunes"

      git(checkout.path, "remote", "prune", "origin")
      answer, _stderr, status = check(checkout, *NUMBERS, "--branch", "topic/new")

      assert_equal [0, []], [status.exitstatus, answer["problems"]]
    end
  end

  def test_a_worktree_finds_the_key_files_of_the_main_checkout
    with_checkout do |checkout|
      worktree = File.join(checkout.root, "work tree")
      git(checkout.path, "worktree", "add", "--quiet", "--detach", worktree)

      answer, stderr, status = check(checkout, *NUMBERS, dir: worktree)

      assert_equal 0, status.exitstatus, "#{answer.inspect} #{stderr}"

      File.delete(key_file(checkout))
      assert_equal [NO_KEYS], check(checkout, *NUMBERS, dir: worktree).first["problems"]
    end
  end

  def test_check_and_suggestions_leave_the_checkout_as_it_was
    with_checkout do |checkout|
      File.write(File.join(checkout.path, "notes.txt"), "not committed\n")
      git(checkout.seed, "tag", "v1.0-1")
      git(checkout.seed, "push", "--quiet", "origin", "v1.0-1")
      push(checkout, "README", "More\n")
      before = state_of(checkout)

      [["check", *NUMBERS, "--deploy"], ["suggest-branches"], ["suggest-numbers", "--branch", "main"]].each do |argv|
        stdout, stderr, _status = release_local(checkout, *argv)

        refute_empty JSON.parse(stdout), stderr
      end

      assert_equal before, state_of(checkout)
      assert_empty calls(checkout).grep_v(/\Agh /), "a check starts no other tool, and reads no keychain"
    end
  end

  def test_suggested_branches_start_with_main_and_leave_out_branches_deleted_on_github
    with_checkout do |checkout|
      %w[a-old b-mid c-new d-newest gone].each_with_index { |name, month| push_branch(checkout, name, month + 1) }
      git(checkout.path, "fetch", "--quiet", "origin")
      git(checkout.path, "config", "fetch.prune", "true")
      git(checkout.origin, "branch", "--quiet", "-D", "gone")
      push_branch(checkout, "e-unfetched", 6)

      stdout, stderr, status = release_local(checkout, "suggest-branches")

      assert_equal 0, status.exitstatus, stderr
      assert_equal({ "branches" => ["main", "e-unfetched", "d-newest", "c-new"], "note" => nil }, JSON.parse(stdout))
      assert_includes git(checkout.path, "branch", "--remotes"), "origin/gone", "nothing is pruned"

      File.rename(checkout.origin, "#{checkout.origin}.gone")
      stdout, _stderr, status = release_local(checkout, "suggest-branches")

      assert_equal 0, status.exitstatus
      assert_equal [[], UNREACHABLE], JSON.parse(stdout).values_at("branches", "note")
    end
  end

  # git takes names that the release workflow does not, and such a branch could not be built once chosen.
  def test_suggested_branches_leave_out_names_a_release_would_refuse
    with_checkout do |checkout|
      %w[a-old b-mid c-new with+plus with#hash].each_with_index do |name, month|
        push_branch(checkout, name, month + 1)
      end

      stdout, stderr, _status = release_local(checkout, "suggest-branches")

      assert_equal ["main", "c-new", "b-mid", "a-old"], JSON.parse(stdout)["branches"], stderr
    end
  end

  def test_suggested_numbers_say_when_the_pair_cannot_be_deployed
    with_checkout do |checkout|
      expected = { "branch" => "main", "commit" => head_of(checkout, "main"), "version" => "1.18.0", "build" => "22",
                   "deployable" => true, "problems" => [], "note" => nil }

      stdout, stderr, status = release_local(checkout, "suggest-numbers", "--branch", "main")

      assert_equal 0, status.exitstatus, stderr
      assert_equal expected, JSON.parse(stdout)

      stdout, _stderr, status = release_local(
        checkout, "suggest-numbers", "--branch", "main", env: { "FAKE_GH_TAG" => "found" }
      )

      assert_equal 0, status.exitstatus
      assert_equal expected.merge(
        "deployable" => false, "problems" => ["the release v1.18.0-22 already exists — choose a new build number"]
      ), JSON.parse(stdout)
    end
  end

  def test_suggested_numbers_come_with_a_note_when_a_question_cannot_be_answered
    with_checkout do |checkout|
      stdout, _stderr, status = release_local(checkout, "suggest-numbers", "--branch", "nope")

      assert_equal 0, status.exitstatus
      assert_equal(
        { "branch" => "nope", "commit" => nil, "version" => nil, "build" => nil, "deployable" => false,
          "problems" => [], "note" => "there is no branch nope on GitHub" },
        JSON.parse(stdout)
      )

      stdout, _stderr, status = release_local(
        checkout, "suggest-numbers", "--branch", "main", env: { "FAKE_GH_DOWN" => "yes" }
      )
      answer = JSON.parse(stdout)

      assert_equal 0, status.exitstatus
      assert_equal ["1.18.0", "22", false, []], answer.values_at("version", "build", "deployable", "problems")
      assert_includes answer["note"], "GitHub could not be asked — gh api "
      assert_includes answer["note"], "failed (HTTP 502); sign in with gh auth login"

      stdout, _stderr, _status = release_local(checkout, "suggest-numbers", "--branch", "a..b")

      assert_includes JSON.parse(stdout)["note"], "is not a branch name"
    end
  end

  # A branch without numbers has no tag to ask about, which must not read as nothing in the way.
  def test_suggested_numbers_are_not_deployable_when_the_branch_sets_none
    with_checkout do |checkout|
      project = "InvoicesTracker.xcodeproj/project.pbxproj"
      unset = project_file.gsub("MARKETING_VERSION = 1.18.0; ", "")
      push(checkout, project, unset, append: false)

      stdout, stderr, _status = release_local(checkout, "suggest-numbers", "--branch", "main")

      assert_equal [nil, "22", false, [], "MARKETING_VERSION is not set"],
                   JSON.parse(stdout).values_at("version", "build", "deployable", "problems", "note"), stderr
    end
  end

  def test_a_mac_without_gh_is_told_to_install_it
    with_checkout do |checkout|
      File.delete(File.join(checkout.bin, "gh"))

      answer, _stderr, _status = check(checkout, *NUMBERS, "--deploy", "--changelog", "Fixes")

      assert_equal ["gh is not installed — brew install gh"], answer["problems"]

      stdout, _stderr, status = release_local(checkout, "suggest-numbers", "--branch", "main")

      assert_equal 0, status.exitstatus
      assert_equal ["1.18.0", "22", false, "gh is not installed — brew install gh"],
                   JSON.parse(stdout).values_at("version", "build", "deployable", "note")
    end
  end

  def test_a_git_failure_of_the_checkout_itself_is_one_line_and_no_answer
    cases = {
      "rev-parse" => [["check", *NUMBERS], ["suggest-numbers", "--branch", "main"]],
      "log" => [["check", *NUMBERS]],
      "diff" => [["check", *DEPLOY]],
      "for-each-ref" => [["suggest-branches"]]
    }

    with_checkout do |checkout|
      write_tool(File.join(checkout.bin, "git"), FAKE_GIT)
      cases.each do |subcommand, command_lines|
        command_lines.each do |argv|
          stdout, stderr, status = release_local(checkout, *argv, env: { "FAKE_GIT_FAILS" => subcommand })

          assert_equal ["", "git #{subcommand} failed\n", 1], [stdout, stderr, status.exitstatus], argv.join(" ")
        end
      end

      write_tool(File.join(checkout.bin, "git"), "#!/nonexistent\n")
      stdout, stderr, status = release_local(checkout, "suggest-branches")

      assert_equal ["", 1], [stdout, status.exitstatus], stderr
      assert_equal ["git could not be run — No such file or directory - git\n"], stderr.lines
    end
  end

  def test_a_git_failure_of_the_checkout_itself_ends_a_release
    with_checkout do |checkout|
      write_tool(File.join(checkout.bin, "git"), FAKE_GIT)
      { "rev-parse" => NUMBERS, "diff" => DEPLOY, "add" => NUMBERS }.each do |subcommand, options|
        release = release(checkout, *options, env: { "FAKE_GIT_FAILS" => subcommand })

        assert_equal 1, release.status.exitstatus, subcommand
        assert_includes release.own_lines, "git #{subcommand == 'add' ? 'worktree add' : subcommand} failed"
        assert_empty steps(checkout)
      end
    end
  end

  # Automatic maintenance packs refs and prunes the records of worktrees, which is more than a look may do.
  def test_a_fetch_starts_no_maintenance_of_the_repository
    with_checkout do |checkout|
      trace = File.join(checkout.root, "trace.log")
      [["check", *NUMBERS], ["suggest-branches"]].each do |argv|
        release_local(checkout, *argv, env: { "GIT_TRACE" => trace })
      end

      lines = File.readlines(trace)
      assert_equal 2, lines.grep(/built-in: git fetch /).size, "the trace shows both fetches"
      assert_empty lines.grep(/maintenance run|gc --auto/)
    end
  end

  def test_czech_text_comes_through_whatever_the_locale
    with_checkout do |checkout|
      push(checkout, "README", "Víc\n", message: "Přidat české texty")

      answer, stderr, status = check(
        checkout, *NUMBERS, "--changelog", "Opraveno žluté pole", env: { "LANG" => "C", "LC_ALL" => "C" }
      )

      assert_equal 0, status.exitstatus, stderr
      assert_equal ["Přidat české texty", "Opraveno žluté pole\n"], answer.values_at("subject", "changelog")
    end
  end

  def test_a_build_without_deploy_leaves_the_dmg_and_asks_neither_gh_nor_the_keychain
    with_checkout do |checkout|
      before = state_of(checkout)
      release = release(checkout, *NUMBERS, "--skip-tests")

      assert_equal [0, ""], [release.status.exitstatus, release.stderr], release.stdout
      assert_equal "the image of #{head_of(checkout, 'main')}", File.read(in_checkout(checkout, DMG))
      assert_equal ["InvoicesTracker-1.18.0-22.dmg"], Dir.children(in_checkout(checkout, "build"))
      assert_equal [
        "bundle check", "bundle exec fastlane release_dmg version:1.18.0 build:22 deploy:false skip_tests:true"
      ], calls(checkout).grep_v(/\Acaffeinate /)
      assert_includes release.own_lines, "commit: #{head_of(checkout, 'main')}"
      assert_includes release.own_lines, "release: 1.18.0 (22)"
      assert_includes release.own_lines, "DMG: #{File.realpath(in_checkout(checkout, DMG))}"
      refute_includes release.stdout, "publish"
      assert_equal before, state_of(checkout)
    end
  end

  def test_a_deploy_builds_makes_the_feed_and_publishes_in_this_order
    with_checkout do |checkout|
      FileUtils.mkdir_p(in_checkout(checkout, "build/feed"))
      File.write(in_checkout(checkout, "build/feed/old"), "of an earlier release")
      release = release(checkout, *DEPLOY)

      assert_equal [0, ""], [release.status.exitstatus, release.stderr], release.stdout
      assert_equal [
        "security find-generic-password -s https://sparkle-project.org -a InvoicesTracker -w",
        "bundle check",
        "bundle exec fastlane release_dmg version:1.18.0 build:22 deploy:true skip_tests:false",
        "bundle exec fastlane sparkle_feed version:1.18.0 build:22",
        "publish build/feed"
      ], calls(checkout).grep_v(/\A(gh|caffeinate) /)
      published = step(checkout, "publish")
      assert_equal release.pid, published["pid"], "the script takes the place of the run"
      assert_equal "Chlup/InvoicesTracker", published["values"]["GITHUB_REPOSITORY"]
      assert_equal File.realpath(checkout.path), published["folder"]
      assert_equal ["InvoicesTracker-1.18.0-22.dmg", "release.json"],
                   Dir.children(in_checkout(checkout, "build/feed")).sort
      assert_gone(checkout)
    end
  end

  def test_the_status_of_the_publish_script_is_that_of_the_run
    with_checkout do |checkout|
      assert_equal 1, release(checkout, *DEPLOY, env: { "FAKE_FAILS" => "publish" }).status.exitstatus
      assert_path_exists in_checkout(checkout, DMG)
      assert_path_exists in_checkout(checkout, "build/feed/release.json")
    end
  end

  # What a run says and what its tools print reach a file in the order in which they happen.
  def test_the_run_says_what_it_does_before_it_does_it
    with_checkout do |checkout|
      lines = release(checkout, *DEPLOY).stdout.lines(chomp: true)
      order = [
        /\Arelease-local: .*no other local release/, /\Arelease-local: .*awake/,
        /\Arelease-local: checking 1\.18\.0 \(22\)/,
        /\Arelease-local: .*choose Allow, not Always Allow/, /\Arelease-local: .*copy of main/,
        /\Arelease-local: .*key files/, /\Arelease-local: .*gems/, /\Athe fake runs check/,
        /\Arelease-local: building/, /\Athe fake runs release_dmg/, /\Arelease-local: .*DMG/,
        /\Arelease-local: .*feed/, /\Athe fake runs sparkle_feed/, /\Arelease-local: removing the copy/,
        /\Arelease-local: commit: /, /\Arelease-local: publishing/, /\Athe fake runs publish/
      ]

      found = order.map { |pattern| lines.index { |line| pattern.match?(line) } }
      refute_includes found, nil, lines.join("\n")
      assert_equal found.sort, found, lines.join("\n")
    end
  end

  def test_a_release_with_problems_names_them_all_and_starts_nothing
    with_checkout do |checkout|
      release = release(checkout, "--version", "1.19.0", "--build", "23")

      assert_equal 1, release.status.exitstatus
      assert_includes release.own_lines, "  • the branch's MARKETING_VERSION is 1.18.0, not the typed 1.19.0 — " \
                                         "bump it in a PR first"
      assert_includes release.own_lines, "  • the branch's CURRENT_PROJECT_VERSION is 22, not the typed 23 — " \
                                         "bump it in a PR first"
      assert_empty calls(checkout).grep_v(/\Acaffeinate /)
      refute_path_exists in_checkout(checkout, "build")
    end
  end

  def test_the_lanes_run_in_a_copy_of_the_branch_on_github_not_in_the_checkout
    with_checkout do |checkout|
      File.write(in_checkout(checkout, "unpushed.txt"), "committed here only\n")
      git(checkout.path, "add", "unpushed.txt")
      git(checkout.path, "commit", "--quiet", "--message", "Stay here")
      File.write(in_checkout(checkout, "dirty.txt"), "not committed\n")
      # A hook of the checkout would run in the copy, too.
      write_tool(in_checkout(checkout, ".git/hooks/post-checkout"), "#!/bin/sh\ntouch hook-ran\n")
      before = state_of(checkout)

      assert_equal 0, release(checkout, *NUMBERS).status.exitstatus
      %w[check release_dmg].each do |name|
        lane = step(checkout, name)
        assert_equal File.join(File.realpath(checkout.path), COPY), lane["folder"]
        assert_equal head_of(checkout, "main"), lane["head"]
        assert_empty lane["files"] & %w[unpushed.txt dirty.txt hook-ran]
      end
      assert_equal before, state_of(checkout)
      assert_equal "not committed\n", File.read(in_checkout(checkout, "dirty.txt"))
    end
  end

  def test_the_key_files_are_linked_and_survive_the_run
    with_checkout do |checkout|
      keys = key_files(checkout)

      assert_equal 0, release(checkout, *NUMBERS).status.exitstatus
      assert_equal keys, step(checkout, "release_dmg")["links"], "the links in the copy, and what they lead to"
      assert_equal keys, key_files(checkout)
      refute File.symlink?(key_file(checkout))
    end
  end

  def test_the_sparkle_key_reaches_only_the_two_lanes_and_is_never_printed
    with_checkout do |checkout|
      release = release(checkout, *DEPLOY)

      digest = Digest::SHA256.hexdigest(KEY)
      assert_equal({ "check" => nil, "release_dmg" => digest, "sparkle_feed" => digest, "publish" => nil },
                   steps(checkout).to_h { |step| [step["step"], step["key"]] })
      refute_includes release.stdout, KEY
      refute_includes release.stderr, KEY
      written = Dir.glob("**/*", File::FNM_DOTMATCH, base: checkout.root).map { |name| File.join(checkout.root, name) }
      assert_empty written.select { |path| File.file?(path) && File.binread(path).include?(KEY) },
                   "neither a file nor a logged command line has the key"
    end
  end

  # A key that the shell exports is not the one of the keychain, and a build without deploy needs none.
  def test_a_key_or_a_changelog_exported_by_the_shell_goes_nowhere
    exported = { "SPARKLE_PRIVATE_KEY" => "exported", "RELEASE_CHANGELOG" => "exported" }

    with_checkout do |checkout|
      assert_equal 0, release(checkout, *NUMBERS, env: exported).status.exitstatus
      assert_equal [nil, nil], steps(checkout).map { |step| step["key"] }
      assert_equal "", step(checkout, "release_dmg")["values"]["RELEASE_CHANGELOG"]
      refute_includes step(checkout, "check")["names"], "RELEASE_CHANGELOG"
    end
  end

  def test_a_changelog_with_shell_syntax_diacritics_and_line_breaks_arrives_as_typed
    changelog = "- Žluťoučký kůň `id` $(id) $HOME \"x\" 'y' \\n\n- druhý; řádek\n"

    with_checkout do |checkout|
      release = release(checkout, *NUMBERS, "--deploy", "--changelog", changelog)

      assert_equal 0, release.status.exitstatus, release.stdout
      assert_equal [changelog] * 2, %w[release_dmg sparkle_feed].map { |name|
        step(checkout, name)["values"]["RELEASE_CHANGELOG"]
      }
      refute_includes step(checkout, "publish")["names"], "RELEASE_CHANGELOG"
    end
  end

  def test_missing_gems_are_installed_in_the_copy
    with_checkout do |checkout|
      assert_equal 0, release(checkout, *NUMBERS, env: { "FAKE_FAILS" => "check" }).status.exitstatus
      assert_equal %w[check install release_dmg], steps(checkout).map { |step| step["step"] }
      assert_equal File.join(File.realpath(checkout.path), COPY), step(checkout, "install")["folder"]
    end

    with_checkout do |checkout|
      assert_equal 1, release(checkout, *NUMBERS, env: { "FAKE_FAILS" => "check install" }).status.exitstatus
      assert_equal %w[check install], steps(checkout).map { |step| step["step"] }
      assert_gone(checkout)
    end
  end

  def test_a_failed_build_publishes_nothing_and_removes_the_copy
    with_checkout do |checkout|
      keys = key_files(checkout)
      release = release(checkout, *DEPLOY, env: { "FAKE_FAILS" => "release_dmg" })

      assert_equal 1, release.status.exitstatus
      assert_equal %w[check release_dmg], steps(checkout).map { |step| step["step"] }
      refute_path_exists in_checkout(checkout, DMG)
      refute_includes release.stdout, "publish-release.sh"
      assert_gone(checkout)
      assert_equal keys, key_files(checkout)
    end
  end

  def test_a_failed_feed_keeps_the_dmg_and_publishes_nothing
    with_checkout do |checkout|
      release = release(checkout, *DEPLOY, env: { "FAKE_FAILS" => "sparkle_feed" })

      assert_equal 1, release.status.exitstatus
      assert_equal %w[check release_dmg sparkle_feed], steps(checkout).map { |step| step["step"] }
      assert_path_exists in_checkout(checkout, DMG)
      refute_path_exists in_checkout(checkout, "build/feed")
      refute_includes release.stdout, "publish-release.sh"
      assert_gone(checkout)
    end
  end

  def test_a_lane_that_says_it_is_done_but_made_nothing_is_a_failure
    { "release_dmg" => "the build made no DMG", "sparkle_feed" => "the lane made no update feed" }.each do |name, text|
      with_checkout do |checkout|
        release = release(checkout, *DEPLOY, env: { "FAKE_MAKES_NOTHING" => name })

        assert_equal 1, release.status.exitstatus, release.stdout
        assert_includes release.own_lines, text
        refute_includes steps(checkout).map { |step| step["step"] }, "publish"
        assert_gone(checkout)
      end
    end
  end

  # The person may go on working in the checkout while the build runs, and the publish script is the checkout's.
  def test_release_scripts_that_change_during_the_build_keep_a_deploy_from_publishing
    with_checkout do |checkout|
      script = in_checkout(checkout, "Scripts/ci/publish-release.sh")
      changed = "#{File.read(script)}# changed\n"
      release = release(checkout, *DEPLOY, env: { "FAKE_CHANGES" => script })

      assert_equal [1, ""], [release.status.exitstatus, release.stderr], release.stdout
      assert_equal %w[check release_dmg sparkle_feed], steps(checkout).map { |step| step["step"] }
      assert_equal [
        "the release scripts of the checkout changed during the build, nothing was published",
        "once they are those of main again, publish it with: " \
        "GITHUB_REPOSITORY=Chlup/InvoicesTracker Scripts/ci/publish-release.sh build/feed"
      ], release.own_lines.last(2)
      assert_path_exists in_checkout(checkout, DMG)
      assert_path_exists in_checkout(checkout, "build/feed/release.json")
      assert_equal changed, File.read(script)
      assert_gone(checkout)
    end
  end

  def test_release_scripts_that_cannot_be_compared_after_the_build_keep_a_deploy_from_publishing
    with_checkout do |checkout|
      write_tool(File.join(checkout.bin, "git"), LATE_FAILING_GIT)
      release = release(checkout, *DEPLOY, env: { "FAKE_FEED" => in_checkout(checkout, "build/feed") })

      assert_equal [1, ""], [release.status.exitstatus, release.stderr], release.stdout
      assert_equal %w[check release_dmg sparkle_feed], steps(checkout).map { |step| step["step"] }
      assert_equal [
        "git diff failed, so the release scripts could not be compared and nothing was published",
        "if they are still those of main, publish it with: " \
        "GITHUB_REPOSITORY=Chlup/InvoicesTracker Scripts/ci/publish-release.sh build/feed"
      ], release.own_lines.last(2)
      assert_path_exists in_checkout(checkout, DMG)
      assert_path_exists in_checkout(checkout, "build/feed/release.json")
      assert_gone(checkout)
    end
  end

  def test_main_that_moves_on_during_the_build_does_not_keep_a_deploy_from_publishing
    with_checkout do |checkout|
      release = release(checkout, *DEPLOY, env: { "FAKE_WAITS" => "release_dmg" }) do
        wait_for_step(checkout, "release_dmg")
        push(checkout, "fastlane/lib/more.rb", "# new on main\n")
        git(checkout.path, "fetch", "--quiet", "origin")
        File.write(go_file(checkout), "")
      end

      assert_equal 0, release.status.exitstatus, release.stdout
      assert_equal "publish", steps(checkout).last["step"]
    end
  end

  def test_a_run_that_is_stopped_ends_its_build_and_removes_the_copy
    { "TERM" => 143, "INT" => 130 }.each do |signal, status|
      with_checkout do |checkout|
        keys = key_files(checkout)
        release = release(checkout, *DEPLOY, env: { "FAKE_WAITS" => "release_dmg" }) do |pid|
          wait_for_step(checkout, "release_dmg")
          Process.kill(signal, pid)
        end

        assert_equal status, release.status.exitstatus, release.stdout
        refute running?(step(checkout, "release_dmg")["pid"]), "the build goes on"
        assert_equal %w[check release_dmg], steps(checkout).map { |step| step["step"] }
        refute_path_exists in_checkout(checkout, DMG)
        assert_gone(checkout)
        assert_equal keys, key_files(checkout)
      end
    end
  end

  # Unlike the dmg lane, which removes it as its build starts.
  def test_an_earlier_dmg_stays_until_a_new_one_is_complete
    with_checkout do |checkout|
      earlier = in_checkout(checkout, DMG)
      FileUtils.mkdir_p(File.dirname(earlier))
      File.write(earlier, "an earlier image")

      assert_equal 1, release(checkout, *NUMBERS, env: { "FAKE_FAILS" => "release_dmg" }).status.exitstatus
      assert_equal "an earlier image", File.read(earlier), "after a build that failed"

      stopped = release(checkout, *NUMBERS, env: { "FAKE_WAITS" => "release_dmg" }) do |pid|
        assert wait_until { steps(checkout).count { |step| step["step"] == "release_dmg" } == 2 }, "no second build"
        Process.kill("TERM", pid)
      end
      assert_equal 143, stopped.status.exitstatus, stopped.stdout
      assert_equal "an earlier image", File.read(earlier), "after a run that was stopped"

      assert_equal 0, release(checkout, *NUMBERS).status.exitstatus
      assert_equal "the image of #{head_of(checkout, 'main')}", File.read(earlier), "after a run that made one"
    end
  end

  def test_a_second_signal_does_not_cut_the_removal_of_the_copy_short
    with_checkout do |checkout|
      write_tool(File.join(checkout.bin, "git"), SLOW_GIT)
      removals = -> { calls(checkout).count("git worktree remove") }
      release = release(checkout, *NUMBERS, env: { "FAKE_WAITS" => "release_dmg" }) do |pid|
        wait_for_step(checkout, "release_dmg")
        before = removals.call
        Process.kill("TERM", pid)
        assert wait_until { removals.call > before }, "the copy is not removed"
        # Ctrl-C in a terminal reaches the whole group.
        Process.kill("INT", -pid)
      end

      assert_equal 143, release.status.exitstatus, release.stdout
      assert_gone(checkout)
    end
  end

  def test_a_stop_while_the_copy_of_a_failed_build_is_removed_is_told_and_gives_its_status
    with_checkout do |checkout|
      write_tool(File.join(checkout.bin, "git"), SLOW_GIT)
      removals = -> { calls(checkout).count("git worktree remove") }
      release = release(checkout, *DEPLOY, env: { "FAKE_FAILS" => "release_dmg" }) do |pid|
        assert wait_until { removals.call == 2 }, "the copy is not removed after the build"
        Process.kill("TERM", pid)
      end

      assert_equal 143, release.status.exitstatus, release.stdout
      assert_equal ["the build failed", "stopped by SIGTERM, nothing was published"], release.own_lines.last(2)
      assert_gone(checkout)
    end
  end

  # The DMG is a named pipe here, so the run itself waits while it copies it, and no tool is there to end.
  def test_a_stop_while_no_tool_runs_ends_the_run_the_same_way
    with_checkout do |checkout|
      release = release(checkout, *DEPLOY, env: { "FAKE_DMG_PIPE" => "yes" }) do |pid|
        pipe = in_checkout(checkout, File.join(COPY, DMG))
        writer = wait_until { open_pipe(pipe) }
        assert writer, "the run never reads the DMG"
        Process.kill("TERM", pid)
        sleep 0.1
        writer.close
      end

      assert_equal 143, release.status.exitstatus, release.stdout
      refute_path_exists in_checkout(checkout, DMG)
      assert_equal %w[check release_dmg], steps(checkout).map { |step| step["step"] }
      assert_gone(checkout)
    end
  end

  def test_a_stop_while_github_is_asked_ends_the_question
    with_checkout do |checkout|
      write_tool(File.join(checkout.bin, "git"), WAITING_GIT)
      asking = -> { calls(checkout).grep(/\Agit ls-remote /).first&.split&.last&.to_i }
      release = release(checkout, *NUMBERS) do |pid|
        assert wait_until(&asking), "the remote is not asked"
        Process.kill("TERM", pid)
      end

      assert_equal 143, release.status.exitstatus, release.stdout
      refute running?(asking.call), "git still waits"
    end
  end

  # As when the window of the terminal is closed: nobody reads what the run prints from then on.
  def test_a_run_whose_output_is_gone_still_removes_the_copy
    with_checkout do |checkout|
      reader, writer = IO.pipe
      release = release(checkout, *NUMBERS, env: { "FAKE_WAITS" => "release_dmg" }, stdout: writer) do |pid|
        wait_for_step(checkout, "release_dmg")
        reader.close
        Process.kill("HUP", pid)
      end

      assert_equal [129, ""], [release.status.exitstatus, release.stderr]
      assert_gone(checkout)
    ensure
      [reader, writer].each(&:close)
    end
  end

  def test_a_stop_while_the_keychain_waits_for_an_answer_builds_nothing
    with_checkout do |checkout|
      release = release(checkout, *DEPLOY, env: { "FAKE_SECURITY_WAITS" => "yes" }) do |pid|
        assert wait_until { calls(checkout).grep(/\Asecurity /).any? }, "the keychain is not asked"
        Process.kill("INT", pid)
      end

      assert_equal 130, release.status.exitstatus, release.stdout
      assert_empty steps(checkout)
    end
  end

  def test_a_copy_left_by_a_killed_run_is_cleared
    with_checkout do |checkout|
      keys = key_files(checkout)
      copy = in_checkout(checkout, COPY)
      away = File.join(checkout.root, "away")
      git(checkout.path, "worktree", "add", "--quiet", "--detach", away)
      FileUtils.rm_rf(away)
      leftovers = {
        "a copy" => -> {},
        "a copy that git still holds locked" => -> { git(checkout.path, "worktree", "lock", copy) },
        "the record of a copy whose folder is gone" => -> { FileUtils.rm_rf(in_checkout(checkout, "build")) }
      }

      leftovers.each do |name, change|
        git(checkout.path, "worktree", "add", "--quiet", "--detach", copy)
        FileUtils.ln_s(key_file(checkout), File.join(copy, "fastlane"))
        File.write(File.join(copy, "stale.txt"), "of an earlier run")
        change.call
        release = release(checkout, *NUMBERS)

        assert_equal 0, release.status.exitstatus, "#{name}: #{release.stdout}#{release.stderr}"
        refute_includes step(checkout, "release_dmg")["files"], "stale.txt", name
        refute_path_exists copy, name
        assert_equal keys, key_files(checkout), name
      end
      worktrees = git(checkout.path, "worktree", "list", "--porcelain").scan(/^worktree (.+)$/).flatten
      assert_equal ["away", "clone"], worktrees.map { |path| File.basename(path) }.sort,
                   "another worktree whose folder is away keeps its record"
    end
  end

  def test_a_second_run_at_the_same_time_is_refused
    with_checkout do |checkout|
      worktree = File.join(checkout.root, "work tree")
      git(checkout.path, "worktree", "add", "--quiet", "--detach", worktree)
      refuse = lambda do |step|
        wait_for_step(checkout, step)
        second = release(checkout, *NUMBERS, dir: worktree)
        assert_equal 1, second.status.exitstatus
        assert_includes second.own_lines, "another local release is running"
      end

      first = release(checkout, *NUMBERS, env: { "FAKE_WAITS" => "release_dmg" }) do
        refuse.call("release_dmg")
        assert_path_exists in_checkout(checkout, COPY)
        File.write(go_file(checkout), "")
      end
      assert_equal 0, first.status.exitstatus, first.stdout

      File.delete(go_file(checkout))
      first = release(checkout, *DEPLOY, env: { "FAKE_WAITS" => "publish" }) do
        refuse.call("publish")
        File.write(go_file(checkout), "")
      end
      assert_equal 0, first.status.exitstatus, first.stdout
    end
  end

  def test_a_tool_that_outlives_the_run_does_not_keep_the_lock
    with_checkout do |checkout|
      pid_file = File.join(checkout.root, "left")
      assert_equal 0, release(checkout, *NUMBERS, env: { "FAKE_LEAVES_A_PROCESS" => pid_file }).status.exitstatus
      assert running?(File.read(pid_file).to_i), "nothing outlived the run"

      release = release(checkout, *NUMBERS)
      assert_equal 0, release.status.exitstatus, release.stdout
    ensure
      kill(File.read(pid_file).to_i) if File.exist?(pid_file)
    end
  end

  def test_a_key_that_cannot_be_read_stops_a_deploy_before_anything_is_built
    ["", "not base64!", ["too short"].pack("m0")].each do |key|
      with_checkout do |checkout|
        release = release(checkout, *DEPLOY, env: { "FAKE_KEY" => key })

        assert_equal 1, release.status.exitstatus, key
        assert_empty steps(checkout), key
        refute_path_exists in_checkout(checkout, "build"), key
        refute_includes release.stdout + release.stderr, key unless key.empty?
        refute_includes release.stdout + release.stderr, "made-up reason"
      end
    end
  end

  # As when it is started with `bundle exec`: with what Bundler gave these tests, but the PATH of the fakes as the one
  # from before.
  def test_the_children_do_not_inherit_the_bundle_of_the_checkout
    with_checkout do |checkout|
      bundled = ENV.select { |name, _value| name.match?(/\ABUNDLE|\ARUBY(LIB|OPT)\z/) }.merge(
        "BUNDLER_ORIG_PATH" => path_with_fakes(checkout), "BUNDLE_JOBS" => "1", "LANG" => "C", "LC_ALL" => "C"
      )
      release = release(checkout, *DEPLOY, env: bundled)

      assert_equal 0, release.status.exitstatus, release.stdout + release.stderr
      assert_equal %w[check release_dmg sparkle_feed publish], steps(checkout).map { |step| step["step"] }
      steps(checkout).each do |step|
        assert_empty step["names"] & %w[BUNDLE_GEMFILE BUNDLE_JOBS BUNDLER_VERSION RUBYOPT], step["step"]
        next if step["step"] == "publish"

        assert_equal({ "BUNDLE_FROZEN" => "true", "FASTLANE_XCODEBUILD_SETTINGS_TIMEOUT" => "60",
                       "LANG" => "en_US.UTF-8", "LC_ALL" => "en_US.UTF-8" },
                     step["values"].except("RELEASE_CHANGELOG"), step["step"])
      end
    end
  end

  def test_the_command_to_repeat_the_publishing_is_printed_before_it_starts
    command = "GITHUB_REPOSITORY=Chlup/InvoicesTracker Scripts/ci/publish-release.sh build/feed"

    with_checkout do |checkout|
      lines = release(checkout, *DEPLOY).stdout.lines(chomp: true)
      printed = lines.index("release-local: If only the publishing fails, repeat it with: #{command}")

      assert printed, lines.join("\n")
      assert_operator printed, :<, lines.index("the fake runs publish")
    end
  end

  # A shell that starts a program in the background may have it ignore Ctrl-C, and bash cannot trap what is ignored.
  def test_the_publish_script_can_trap_every_signal
    with_checkout do |checkout|
      wrapper = File.join(checkout.root, "ignoring")
      write_tool(wrapper, "#!/bin/sh\ntrap '' HUP INT TERM\nexec \"$@\"\n")

      assert_equal 0, release(checkout, *DEPLOY, wrapper: [wrapper]).status.exitstatus
      assert_empty step(checkout, "publish")["ignored"]
      assert_empty step(checkout, "release_dmg")["ignored"]
    end
  end

  def test_the_mac_is_kept_awake_for_the_process_of_the_run
    with_checkout do |checkout|
      release = release(checkout, *NUMBERS)

      assert wait_until { calls(checkout).include?("caffeinate -dis -w #{release.pid}") }, calls(checkout).join("\n")
    end
  end

  # Every start of the script takes its environment from `environment`, which is all that is called here: the script
  # itself must not start with a real tool in reach.
  def test_a_real_tool_in_reach_fails_a_test_before_the_script_starts
    with_checkout do |checkout|
      error = assert_raises(Minitest::Assertion) { environment(checkout, "BUNDLER_ORIG_PATH" => "/usr/bin:/bin") }
      assert_includes error.message, "a real tool would run"

      File.delete(File.join(checkout.bin, "security"))
      error = assert_raises(Minitest::Assertion) { environment(checkout, "LANG" => "C") }
      assert_includes error.message, "/usr/bin/security"
    end
  end

  def test_the_script_gets_no_variable_of_the_tests_that_is_not_listed
    exported = { "GH_TOKEN" => "made up", "GITHUB_TOKEN" => "made up", "BASH_ENV" => "/nonexistent" }
    before = ENV.to_h
    ENV.update(exported)

    with_checkout do |checkout|
      assert_equal 0, release(checkout, *NUMBERS).status.exitstatus
      assert_empty step(checkout, "release_dmg")["names"] & exported.keys
    end
  ensure
    ENV.replace(before)
  end

  def test_help_prints_the_usage_and_exits_zero
    with_checkout do |checkout|
      ["--help", "-h"].each do |flag|
        stdout, stderr, status = release_local(checkout, flag)

        assert_equal 0, status.exitstatus, stderr
        assert_includes stdout, "Usage: Scripts/release-local.sh --version X --build N"
        assert_empty stderr
      end
      assert_empty calls(checkout)
    end
  end

  def test_a_command_line_that_cannot_be_read_prints_the_usage_to_standard_error
    with_checkout do |checkout|
      [["--frobnicate"], ["check", "--version"], ["--deploy", "--deploy"]].each do |argv|
        stdout, stderr, status = release_local(checkout, *argv)

        assert_equal 2, status.exitstatus, argv.inspect
        assert_empty stdout, argv.inspect
        assert_includes stderr, "Usage: Scripts/release-local.sh", argv.inspect
        assert_includes stderr, argv.last, argv.inspect
      end
      assert_empty calls(checkout)
    end
  end

  def test_the_wrapper_runs_from_the_repository_root_with_a_utf8_locale
    Dir.mktmpdir do |dir|
      write_tool(File.join(dir, "ruby"), "#!/bin/sh\necho \"$$|$PWD|$LANG|$LC_ALL|$*\"\n")
      env = { "PATH" => "#{dir}:/usr/bin:/bin", "LANG" => nil, "LC_ALL" => nil }

      pid, output = Open3.popen2(env, File.join(REPO_ROOT, SCRIPT), "check", "a b", chdir: dir) do |_, stdout, thread|
        [thread.pid, stdout.read]
      end
      process, folder, lang, lc_all, arguments = output.chomp.split("|", 5)

      assert_equal pid.to_s, process, "ruby takes the place of the shell, so that signals reach it"
      assert_equal File.realpath(REPO_ROOT), File.realpath(folder)
      assert_equal ["en_US.UTF-8", "en_US.UTF-8"], [lang, lc_all]
      assert arguments.start_with?("-Ifastlane/lib "), arguments
      assert arguments.end_with?("-- check a b"), arguments
    end
  end

  def test_shellcheck_has_nothing_to_report
    output, status = Open3.capture2e("shellcheck", File.join(REPO_ROOT, SCRIPT))

    assert_equal 0, status.exitstatus, output
  rescue Errno::ENOENT
    skip "shellcheck is not installed"
  end

  private

  # Yields a Checkout in a temporary folder whose path has a space. main of the bare repository has copies of the
  # scripts, a Fastfile with the lane, and a project with 1.18.0 (22) for the app and 1.0 (1) for its tests.
  def with_checkout
    Dir.mktmpdir("release local ") do |root|
      checkout = Checkout.new(
        root: root, origin: File.join(root, "origin.git"), seed: File.join(root, "seed"),
        path: File.join(root, "clone"), bin: File.join(root, "bin"), log: File.join(root, "calls.log")
      )
      write_seed(checkout.seed)
      git(root, "clone", "--quiet", "--bare", checkout.seed, checkout.origin)
      git(checkout.seed, "remote", "add", "origin", checkout.origin)
      git(root, "clone", "--quiet", checkout.origin, checkout.path)
      File.write(key_file(checkout), "# made up for a test\n")
      File.write(in_checkout(checkout, "fastlane/AuthKey_TEST.p8"), "made up for a test, too\n")
      write_fakes(checkout)
      assert_only_fakes_are_found(checkout, environment(checkout, {}))
      yield checkout
      finished = true
    ensure
      # A test that failed may have found a tool that goes on after its release.
      steps(checkout).each { |step| kill(step["pid"]) } unless finished
    end
  end

  def write_seed(seed)
    FileUtils.mkdir_p(File.join(seed, "fastlane"))
    FileUtils.mkdir_p(File.join(seed, "InvoicesTracker.xcodeproj"))
    FileUtils.cp_r(File.join(REPO_ROOT, "Scripts"), seed, preserve: true)
    FileUtils.cp_r(File.join(REPO_ROOT, "fastlane/lib"), File.join(seed, "fastlane"))
    write_tool(File.join(seed, "Scripts/ci/publish-release.sh"), fake_step)
    %w[Gemfile Gemfile.lock .gitignore].each { |name| FileUtils.cp(File.join(REPO_ROOT, name), seed) }
    File.write(File.join(seed, "fastlane/Fastfile"), "lane :release_dmg do |options|\nend\n")
    File.write(File.join(seed, "InvoicesTracker.xcodeproj/project.pbxproj"), project_file)
    git(seed, "init", "--quiet", "--initial-branch", "main")
    git(seed, "add", "--all")
    git(seed, "commit", "--quiet", "--message", "Start the app")
  end

  # A project file in the old style of plist that Xcode writes, with the configurations of the app and of its tests.
  def project_file
    configurations = [
      ["info.chlup.InvoicesTracker", "Debug", "1.18.0", 22],
      ["info.chlup.InvoicesTracker", "Release", "1.18.0", 22],
      ["com.michalfousek.TaxesTrackerTests", "Release", "1.0", 1]
    ].each_with_index.map do |(bundle_id, name, version, build), index|
      "\t\tA#{index} = {isa = XCBuildConfiguration; buildSettings = {CURRENT_PROJECT_VERSION = #{build}; " \
        "MARKETING_VERSION = #{version}; PRODUCT_BUNDLE_IDENTIFIER = #{bundle_id}; }; name = #{name}; };\n"
    end
    "// !$*UTF8*$!\n{\n\tarchiveVersion = 1;\n\tobjects = {\n#{configurations.join}\t};\n}\n"
  end

  def write_fakes(checkout)
    Dir.mkdir(checkout.bin)
    Dir.mkdir(File.join(checkout.root, "home"))
    write_tool(File.join(checkout.bin, "gh"), FAKE_GH)
    write_tool(File.join(checkout.bin, "caffeinate"), FAKE_CAFFEINATE)
    write_tool(File.join(checkout.bin, "security"), FAKE_SECURITY)
    write_tool(File.join(checkout.bin, "bundle"), fake_step)
    # The running Ruby, without its folder, which could hold a real gh.
    write_tool(File.join(checkout.bin, "ruby"), "#!/bin/sh\nexec #{RbConfig.ruby.shellescape} \"$@\"\n")
  end

  # FAKE_STEP as a program of the running Ruby.
  def fake_step
    "#!#{RbConfig.ruby} --disable-gems\n#{FAKE_STEP}"
  end

  def write_tool(path, text)
    File.write(path, text)
    File.chmod(0o755, path)
  end

  def key_file(checkout)
    File.join(checkout.path, "fastlane/.env")
  end

  # The made-up key files of the clone and what they hold, by their names.
  def key_files(checkout)
    [".env", "AuthKey_TEST.p8"].to_h { |name| [name, File.read(in_checkout(checkout, "fastlane/#{name}"))] }
  end

  def in_checkout(checkout, path)
    File.join(checkout.path, path)
  end

  # Yields with the file `name` of the clone holding `text`, or gone when that is nil, and puts it back.
  def with_the_file(checkout, name, text)
    path = in_checkout(checkout, name)
    original = File.read(path) if File.exist?(path)
    text ? File.write(path, text) : File.delete(path)
    yield
  ensure
    original ? File.write(path, original) : FileUtils.rm_f(path)
  end

  # Runs git in `folder` and gives what it printed.
  def git(folder, *args, env: {})
    output, status = Open3.capture2e(GIT_ENVIRONMENT.merge(env), "git", "-C", folder, *args)
    raise "git #{args.join(' ')} failed in #{folder}: #{output}" unless status.success?

    output
  end

  # Adds `text` to the file `name` of the seed, or replaces it, commits that and pushes it to `branch`.
  def push(checkout, name, text, branch: "main", append: true, message: "Change #{name}", env: {})
    File.write(File.join(checkout.seed, name), text, mode: append ? "a" : "w")
    git(checkout.seed, "add", name)
    git(checkout.seed, "commit", "--quiet", "--message", message, env: env)
    git(checkout.seed, "push", "--quiet", "origin", "HEAD:refs/heads/#{branch}")
  end

  # Pushes a branch `name` with one commit of its own on top of main, made in the month `month` of 2030.
  def push_branch(checkout, name, month)
    date = format("2030-%02d-01T12:00:00Z", month)
    git(checkout.seed, "switch", "--quiet", "--create", name, "main")
    push(checkout, "README", "#{name}\n", branch: name, env: { "GIT_COMMITTER_DATE" => date })
    git(checkout.seed, "switch", "--quiet", "main")
  end

  def head_of(checkout, branch)
    git(checkout.origin, "rev-parse", "refs/heads/#{branch}").strip
  end

  # What a check must not change in the clone.
  def state_of(checkout)
    [
      git(checkout.path, "status", "--porcelain", "--untracked-files=all"),
      git(checkout.path, "rev-parse", "HEAD"),
      git(checkout.path, "branch", "--show-current"),
      git(checkout.path, "for-each-ref", "refs/heads", "refs/tags", "refs/stash"),
      git(checkout.path, "worktree", "list", "--porcelain")
    ]
  end

  # Runs the script of `dir`, the clone unless given, with the fakes first in PATH.
  def release_local(checkout, *args, env: {}, dir: checkout.path)
    whole = environment(checkout, env)
    stdout, stderr, status = Open3.capture3(whole, File.join(dir, SCRIPT), *args, chdir: dir, **ISOLATED)
    [stdout.force_encoding(Encoding::UTF_8), stderr.force_encoding(Encoding::UTF_8), status]
  end

  # The whole environment of the script, with `env` on top. The home folder is an empty one, so that even the real gh
  # and security would find neither an account nor a keychain. Fails the test, before the script starts, when a release
  # would find another tool than a fake.
  def environment(checkout, env)
    whole = ENV.to_h.slice(*INHERITED).merge(GIT_ENVIRONMENT).merge(
      "PATH" => path_with_fakes(checkout), "HOME" => File.join(checkout.root, "home"), "FAKE_LOG" => checkout.log,
      "FAKE_GH_TAG" => "missing", "FAKE_GH_PUSH" => "true", "FAKE_GH_RUNS" => NO_RUNS, "FAKE_KEY" => KEY,
      "FAKE_GO" => go_file(checkout), "FAKE_DETAILS" => details_file(checkout)
    ).merge(env)
    assert_only_fakes_are_found(checkout, whole) unless env.keys.all? { |name| name.start_with?("FAKE_") }
    whole
  end

  # That a release with the environment `whole` finds the fakes and nothing else.
  def assert_only_fakes_are_found(checkout, whole)
    output, status = Open3.capture2e(
      whole, File.join(checkout.bin, "ruby"), "-e", FIND_TOOLS, *FAKED_TOOLS, chdir: checkout.path, **ISOLATED
    )

    assert status.success?, output
    assert_equal FAKED_TOOLS.map { |name| File.join(checkout.bin, name) }, output.lines(chomp: true),
                 "a real tool would run"
  end

  # A PATH in which the fakes come first.
  def path_with_fakes(checkout)
    [checkout.bin, "/usr/bin", "/bin"].join(File::PATH_SEPARATOR)
  end

  # Runs a release of `dir` with `options`, its output in files, and gives the Release. It is in a group of its own, as
  # in a terminal, and `wrapper` starts it when given. Its standard output goes to `stdout` instead when given. The
  # block gets its process ID while it runs. Whatever fails, and when it takes too long, nothing of it stays behind.
  def release(checkout, *options, env: {}, dir: checkout.path, wrapper: [], stdout: nil)
    files = %w[stdout stderr].map { |name| File.join(Dir.mktmpdir(nil, checkout.root), name) }
    files.each { |file| File.write(file, "") }
    pid = spawn(environment(checkout, env), *wrapper, File.join(dir, SCRIPT), *options,
                chdir: dir, in: File::NULL, out: stdout || files.first, err: files.last, pgroup: true,
                **ISOLATED)
    waiter = Process.detach(pid)
    yield pid if block_given?
    assert waiter.join(TIME_LIMIT), "the release hangs: #{files.map { |file| File.read(file) }.join}"
    printed, complaints = files.map { |file| File.read(file, encoding: "UTF-8") }
    Release.new(stdout: printed, stderr: complaints, status: waiter.value, pid: pid)
  ensure
    [pid, *descendants_of(pid)].each { |process| kill(process) } if waiter&.alive?
  end

  # The processes that `pid` started, and those that they did.
  def descendants_of(pid)
    parents = Open3.capture2("/bin/ps", "-axo", "pid=,ppid=").first.lines.to_h { |line| line.split.map(&:to_i) }
    parents.keys.select do |process|
      process = parents[process] until process.nil? || process.zero? || parents[process] == pid
      process.to_i.positive?
    end
  end

  # What the fakes of bundle and of the publish script were given, in the order of their calls.
  def steps(checkout)
    file = details_file(checkout)
    File.exist?(file) ? File.readlines(file, encoding: "UTF-8").map { |line| JSON.parse(line) } : []
  end

  # The last call of the step `name`.
  def step(checkout, name)
    steps(checkout).reverse.find { |step| step["step"] == name } || flunk("#{name} never ran")
  end

  def details_file(checkout)
    File.join(checkout.root, "details.jsonl")
  end

  # The file that lets a fake go on which waits.
  def go_file(checkout)
    File.join(checkout.root, "go")
  end

  # That a run left neither its copy nor git's record of it.
  def assert_gone(checkout)
    refute_path_exists in_checkout(checkout, "build/release-local")
    assert_equal 1, git(checkout.path, "worktree", "list").lines.size
  end

  def wait_for_step(checkout, name)
    assert wait_until { steps(checkout).any? { |step| step["step"] == name } }, "#{name} never ran"
  end

  # The named pipe `path` open for writing, nil while nobody reads it.
  def open_pipe(path)
    File.open(path, File::WRONLY | File::NONBLOCK)
  rescue Errno::ENOENT, Errno::ENXIO
    nil
  end

  # Runs `check` with `options`, and gives its answer read from JSON, its standard error and its status.
  def check(checkout, *options, env: {}, dir: checkout.path)
    stdout, stderr, status = release_local(checkout, "check", *options, env: env, dir: dir)
    refute_empty stdout, stderr
    [JSON.parse(stdout), stderr, status]
  end

  def calls(checkout)
    File.exist?(checkout.log) ? File.readlines(checkout.log, chomp: true) : []
  end
end
