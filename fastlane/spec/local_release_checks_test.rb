# frozen_string_literal: true

require "json"
require "minitest/autorun"
require "invoices_tracker/local_release_checks"
require "invoices_tracker/local_release_repository"

# The read-only check of a local release, with a repository and a gh that are made up.
class InvoicesTrackerLocalReleaseChecksTest < Minitest::Test
  Checks = InvoicesTracker::LocalReleaseChecks

  HEAD = "1111111111111111111111111111111111111111"
  MAIN = "2222222222222222222222222222222222222222"
  CONFIRMED = "3333333333333333333333333333333333333333"

  LANE = "lane :release_dmg do |options|\nend\n"

  NO_KEYS = "fastlane/.env is missing — copy fastlane/.env.example and fill it in"
  NO_LANE = "the branch topic has no release_dmg lane — merge main into it"
  MAY_NOT_WRITE = "gh is signed in to an account that may not write to Chlup/InvoicesTracker"
  STALE_SCRIPTS = "the release scripts of this checkout are not those of main — update the checkout"

  REPOSITORY_CALL = ["api", "repos/Chlup/InvoicesTracker"].freeze
  TAG_CALL = ["api", "repos/Chlup/InvoicesTracker/git/ref/tags/v1.18.0-22"].freeze
  LATEST_CALL = ["api", "repos/Chlup/InvoicesTracker/releases/latest"].freeze
  DEFAULT_WORKFLOWS = ["api", "repos/Chlup/InvoicesTracker/contents/.github/workflows"].freeze
  BUILT_WORKFLOWS = ["api", "repos/Chlup/InvoicesTracker/contents/.github/workflows?ref=#{HEAD}"].freeze
  RUNS_CALL = ["api", "repos/Chlup/InvoicesTracker/actions/workflows/release.yml/runs?per_page=100"].freeze
  APPCAST_CALL = [
    "api", "-H", "Accept: application/octet-stream", "repos/Chlup/InvoicesTracker/releases/assets/7"
  ].freeze

  NOT_FOUND = ["", "gh: Not Found (HTTP 404)\n", false].freeze

  # A feed as `generate_appcast` writes it, whose one update is build 10.
  APPCAST = File.read(File.join(__dir__, "fixtures", "appcast.xml"), encoding: Encoding::UTF_8)

  # What the repository answers. `branches` maps a name to its commit, nil for one that is not on GitHub, or to an
  # exception to raise; `numbers` is the branch's pair, or an exception.
  FakeRepository = Struct.new(:key_folder, :branches, :fastfile, :numbers, :scripts_differ, keyword_init: true) do
    def fetch_branch(name)
      found = branches.fetch(name)
      raise found if found.is_a?(Exception)

      found
    end

    def file_at(_sha, path)
      path == "fastlane/Fastfile" ? fastfile : nil
    end

    def numbers_at(_sha)
      raise numbers if numbers.is_a?(Exception)

      InvoicesTracker::BuildSettings::Versions.new(marketing_version: numbers[0], build: numbers[1])
    end

    def subject_of(sha)
      "Subject of #{sha[0, 4]}"
    end

    def scripts_differ_from?(sha)
      raise "compared with #{sha}, not with main" unless sha == MAIN

      scripts_differ
    end
  end

  def repository(**overrides)
    FakeRepository.new(
      **{ key_folder: "/somewhere/fastlane", branches: { "topic" => HEAD, "main" => MAIN }, fastfile: LANE,
          numbers: ["1.18.0", "22"], scripts_differ: false }.merge(overrides)
    )
  end

  # A gh that answers from `answers`, over those in which every check passes, and records its calls in `gh_calls`.
  def fake_gh(answers = {})
    @gh_calls = []
    all = {
      REPOSITORY_CALL => printed(permissions: { push: true }), TAG_CALL => NOT_FOUND, LATEST_CALL => NOT_FOUND,
      DEFAULT_WORKFLOWS => NOT_FOUND, BUILT_WORKFLOWS => NOT_FOUND, RUNS_CALL => printed(workflow_runs: [])
    }.merge(answers)
    lambda do |args|
      @gh_calls << args
      all.fetch(args) { raise "gh was called with #{args.inspect}" }
    end
  end

  attr_reader :gh_calls

  def printed(value)
    [JSON.generate(value), "", true]
  end

  # Checks a request for the branch `topic` that fits, but for the options in `typed`, with the `flags` given.
  def gather(*flags, typed: {}, repository: self.repository, gh: fake_gh)
    options = { "--branch" => "topic", "--version" => "1.18.0", "--build" => "22" }.merge(typed)
    request = InvoicesTracker::LocalReleaseRequest.parse(["check", *options.to_a.flatten, *flags])
    Checks.gather(request, repository: repository, gh: gh)
  end

  def unfinished_run(title)
    { status: "queued", display_title: title, html_url: "https://example.test/runs/1" }
  end

  def test_a_release_that_fits_has_no_problems_and_names_the_commit_of_the_branch
    result = gather

    assert_equal [], result.problems
    assert_equal [HEAD, "Subject of 1111"], [result.commit, result.subject]
  end

  def test_without_deploy_gh_is_never_asked
    gather(repository: repository(numbers: ["2.0", "9"], key_folder: nil))

    assert_empty gh_calls
  end

  def test_a_deploy_names_the_commit_of_main_that_its_scripts_were_compared_with
    assert_equal MAIN, gather("--deploy", typed: { "--changelog" => "Fixes" }).main
    assert_nil gather.main
  end

  def test_every_problem_is_listed_in_the_order_of_the_checks
    answers = {
      TAG_CALL => printed(ref: "refs/tags/v1.18.0-22"),
      REPOSITORY_CALL => printed(permissions: { push: false }),
      RUNS_CALL => printed(workflow_runs: [unfinished_run("First"), unfinished_run("Second")])
    }
    result = gather(
      "--deploy", typed: { "--commit" => CONFIRMED },
      repository: repository(key_folder: nil, fastfile: "lane :dmg do\nend\n", numbers: ["1.19.0", "23"],
                             scripts_differ: true),
      gh: fake_gh(answers)
    )

    assert_equal [
      NO_KEYS,
      "the branch topic moved since it was confirmed: it was at 3333333, now it is at 1111111",
      NO_LANE,
      "the branch's MARKETING_VERSION is 1.19.0, not the typed 1.18.0 — bump it in a PR first",
      "the branch's CURRENT_PROJECT_VERSION is 23, not the typed 22 — bump it in a PR first",
      "the changelog is empty — a deploy needs release notes",
      "the release v1.18.0-22 already exists — choose a new build number",
      MAY_NOT_WRITE,
      "the GitHub workflow is still running: First (https://example.test/runs/1) — wait for it or cancel it",
      "the GitHub workflow is still running: Second (https://example.test/runs/1) — wait for it or cancel it",
      STALE_SCRIPTS
    ], result.problems
  end

  def test_a_malformed_number_is_reported_once_and_the_other_one_is_still_compared
    result = gather(typed: { "--version" => "v1" }, repository: repository(numbers: ["1.18.0", "23"]))

    assert_equal [
      "the typed version 'v1' is not X.Y or X.Y.Z",
      "the branch's CURRENT_PROJECT_VERSION is 23, not the typed 22 — bump it in a PR first"
    ], result.problems
  end

  def test_the_tag_of_a_malformed_number_is_not_asked_about
    result = gather("--deploy", typed: { "--build" => "x", "--changelog" => "Fixes" })

    assert_equal ["the typed build 'x' is not a positive whole number"], result.problems
    refute_includes gh_calls.map(&:last), TAG_CALL.last
  end

  def test_release_notes_that_are_not_utf8_are_one_problem_and_the_others_are_still_named
    not_utf8 = "the changelog is not UTF-8 text — save the notes as UTF-8 and pass them again"
    typed = { "--changelog" => "\xF8".b }
    other_numbers = "the branch's CURRENT_PROJECT_VERSION is 23, not the typed 22 — bump it in a PR first"

    result = gather(typed: typed, repository: repository(numbers: ["1.18.0", "23"]))

    assert_equal [not_utf8, other_numbers], result.problems

    result = gather("--deploy", typed: typed, repository: repository(scripts_differ: true),
                                gh: fake_gh(TAG_CALL => printed(ref: "refs/tags/v1.18.0-22")))

    assert_equal [not_utf8, "the release v1.18.0-22 already exists — choose a new build number", STALE_SCRIPTS],
                 result.problems
  end

  def test_a_branch_that_is_refused_by_its_format_is_not_asked_about
    result = gather(typed: { "--branch" => "a..b", "--commit" => CONFIRMED }, repository: repository(branches: {}))

    assert_equal 1, result.problems.size
    assert_includes result.problems.first, "is not a branch name"
    assert_nil result.commit
    assert_nil result.subject
  end

  def test_what_needs_the_branch_is_left_out_when_it_does_not_exist
    result = gather("--deploy", typed: { "--commit" => CONFIRMED, "--changelog" => "Fixes" },
                    repository: repository(branches: { "topic" => nil, "main" => MAIN }))

    assert_equal ["there is no branch topic on GitHub"], result.problems
    refute_includes gh_calls, BUILT_WORKFLOWS
    assert_nil result.commit
  end

  def test_numbers_that_cannot_be_read_are_a_problem
    result = gather(repository: repository(numbers: ArgumentError.new("there is no project")))

    assert_equal ["cannot read the version from the branch's project: there is no project"], result.problems
  end

  # origin may be reached over SSH, where signing in with gh changes nothing.
  def test_a_remote_that_cannot_be_asked_is_one_problem_with_advice_about_git
    unreachable = InvoicesTracker::LocalReleaseRepository::RemoteError.new("git ls-remote origin failed")
    result = gather("--deploy", typed: { "--changelog" => "Fixes" },
                    repository: repository(branches: { "topic" => unreachable, "main" => unreachable }))

    assert_equal ["GitHub could not be asked — git ls-remote origin failed; " \
                  "check the network and git's access to origin"], result.problems
  end

  # After ls-remote has answered, the network and the access are fine as a rule.
  def test_a_fetch_that_fails_names_the_pruning_of_deleted_branches_too
    refused = InvoicesTracker::LocalReleaseRepository::FetchError.new("git fetch origin failed")
    result = gather(repository: repository(branches: { "topic" => refused }))

    assert_equal ["GitHub could not be asked — git fetch origin failed; " \
                  "run git remote prune origin, as the ref of a deleted branch may be in the way, " \
                  "or check the network and git's access to origin"], result.problems
  end

  def test_a_build_the_latest_release_outruns_and_a_changed_workflow_file_stop_a_deploy
    feed = APPCAST.sub("<sparkle:version>10</sparkle:version>", "<sparkle:version>30</sparkle:version>")
    refute_equal APPCAST, feed
    changed = {
      type: "file", path: ".github/workflows/release.yml", sha: "abc"
    }
    answers = {
      LATEST_CALL => printed(tag_name: "v1.19.0-30", assets: [{ name: "appcast.xml", id: 7 }]),
      APPCAST_CALL => [feed, "", true], BUILT_WORKFLOWS => printed([changed])
    }

    result = gather("--deploy", typed: { "--changelog" => "Fixes" }, gh: fake_gh(answers))

    assert_equal [
      "build 22 is not higher than 30, the newest published build",
      "the branch adds or changes .github/workflows/release.yml compared with the default branch — GitHub would " \
      "refuse to publish the release; merge the default branch into it, or land the workflow change there first"
    ], result.problems
  end

  def test_every_question_to_github_that_fails_is_a_problem_of_its_own
    refused = ["", "gh: Bad credentials (HTTP 401)\n", false]
    calls = [TAG_CALL, LATEST_CALL, DEFAULT_WORKFLOWS, REPOSITORY_CALL, RUNS_CALL]
    result = gather("--deploy", typed: { "--changelog" => "Fixes" }, gh: fake_gh(calls.to_h { |call| [call, refused] }))

    assert_equal(
      calls.map do |call|
        "GitHub could not be asked — gh #{call.join(' ')} failed (HTTP 401); sign in with gh auth login"
      end,
      result.problems
    )
  end

  def test_a_deploy_without_gh_says_to_install_it_and_checks_the_rest
    result = gather("--deploy", repository: repository(scripts_differ: true), gh: nil)

    assert_equal [
      "gh is not installed — brew install gh",
      "the changelog is empty — a deploy needs release notes",
      STALE_SCRIPTS
    ], result.problems
  end
end
