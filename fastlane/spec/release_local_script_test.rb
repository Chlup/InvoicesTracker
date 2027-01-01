# frozen_string_literal: true

require "fileutils"
require "json"
require "minitest/autorun"
require "open3"
require "rbconfig"
require "shellwords"
require "tmpdir"

# Drives Scripts/release-local.sh in a scratch checkout: a clone of a bare repository in a temporary folder, with copies
# of the scripts and a small project. gh, security, bundle and caffeinate are fakes that log their calls, so no test
# reaches GitHub, the keychain or a build, and the key folder holds a made-up file.
class InvoicesTrackerReleaseLocalScriptTest < Minitest::Test
  REPO_ROOT = File.expand_path("../..", __dir__)
  SCRIPT = "Scripts/release-local.sh"

  # The folders of one test: the bare repository that stands for GitHub, the repository that pushes to it, the clone
  # the script runs in, the folder of the fakes and the log of their calls.
  Checkout = Struct.new(:root, :origin, :seed, :path, :bin, :log, keyword_init: true)

  # Git without the settings of the machine, with an identity for the commits.
  GIT_ENVIRONMENT = {
    "GIT_CONFIG_GLOBAL" => File::NULL, "GIT_CONFIG_NOSYSTEM" => "1",
    "GIT_AUTHOR_NAME" => "Test", "GIT_AUTHOR_EMAIL" => "test@example.invalid",
    "GIT_COMMITTER_NAME" => "Test", "GIT_COMMITTER_EMAIL" => "test@example.invalid"
  }.freeze

  # What Bundler, which runs these tests, leaves in the environment. The script is started without it.
  WITHOUT_BUNDLER = %w[BUNDLE_BIN_PATH BUNDLE_GEMFILE BUNDLER_SETUP BUNDLER_VERSION RUBYLIB RUBYOPT]
                    .to_h { |name| [name, nil] }.freeze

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

  # A stand-in for a tool that a check never starts.
  FAKE_TOOL = <<~'SH'
    #!/bin/sh
    printf '%s %s\n' "$(basename "$0")" "$*" >> "$FAKE_LOG"
    exit 1
  SH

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

  # The pair that the scratch project builds.
  NUMBERS = ["--version", "1.18.0", "--build", "22"].freeze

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
    deploy = [*NUMBERS, "--deploy", "--changelog", "Fixes"]

    with_checkout do |checkout|
      changed = File.join(checkout.path, "fastlane/lib/invoices_tracker/release_notes.rb")
      original = File.read(changed)
      File.write(changed, "# changed\n", mode: "a")
      assert_equal [STALE_SCRIPTS], check(checkout, *deploy).first["problems"], "a changed file"

      File.write(changed, original)
      File.write(File.join(checkout.path, "Scripts/extra.sh"), "true\n")
      assert_equal [STALE_SCRIPTS], check(checkout, *deploy).first["problems"], "a new file"

      File.delete(File.join(checkout.path, "Scripts/extra.sh"))
      push(checkout, "Gemfile", "# changed on main\n")
      assert_equal [STALE_SCRIPTS], check(checkout, *deploy).first["problems"], "main moved on"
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
    deploy = [*NUMBERS, "--deploy", "--changelog", "Fixes"]
    cases = {
      "rev-parse" => [["check", *NUMBERS], ["suggest-numbers", "--branch", "main"], NUMBERS],
      "log" => [["check", *NUMBERS]],
      "diff" => [["check", *deploy], deploy],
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

  def test_the_release_itself_is_not_available_yet
    with_checkout do |checkout|
      stdout, stderr, status = release_local(checkout, "--version", "1.19.0", "--build", "22")

      assert_equal 1, status.exitstatus
      assert_empty stdout
      assert_includes stderr, "the branch's MARKETING_VERSION is 1.18.0, not the typed 1.19.0"
      assert_includes stderr, "not available yet"
      assert_empty calls(checkout)
    end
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
      write_fakes(checkout)
      yield checkout
    end
  end

  def write_seed(seed)
    FileUtils.mkdir_p(File.join(seed, "fastlane"))
    FileUtils.mkdir_p(File.join(seed, "InvoicesTracker.xcodeproj"))
    FileUtils.cp_r(File.join(REPO_ROOT, "Scripts"), seed, preserve: true)
    FileUtils.cp_r(File.join(REPO_ROOT, "fastlane/lib"), File.join(seed, "fastlane"))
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
    write_tool(File.join(checkout.bin, "gh"), FAKE_GH)
    %w[security bundle caffeinate].each { |name| write_tool(File.join(checkout.bin, name), FAKE_TOOL) }
    # The running Ruby, without its folder, which could hold a real gh.
    write_tool(File.join(checkout.bin, "ruby"), "#!/bin/sh\nexec #{RbConfig.ruby.shellescape} \"$@\"\n")
  end

  def write_tool(path, text)
    File.write(path, text)
    File.chmod(0o755, path)
  end

  def key_file(checkout)
    File.join(checkout.path, "fastlane/.env")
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
    path = [checkout.bin, "/usr/bin", "/bin"].join(File::PATH_SEPARATOR)
    environment = GIT_ENVIRONMENT.merge(WITHOUT_BUNDLER).merge(
      "PATH" => path, "FAKE_LOG" => checkout.log, "FAKE_GH_TAG" => "missing", "FAKE_GH_PUSH" => "true",
      "FAKE_GH_RUNS" => NO_RUNS, "FAKE_GH_DOWN" => nil
    ).merge(env)
    stdout, stderr, status = Open3.capture3(environment, File.join(dir, SCRIPT), *args, chdir: dir)
    [stdout.force_encoding(Encoding::UTF_8), stderr.force_encoding(Encoding::UTF_8), status]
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
