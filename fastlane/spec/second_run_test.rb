# frozen_string_literal: true

require "json"
require "minitest/autorun"
require "invoices_tracker/second_run"

class InvoicesTrackerSecondRunTest < Minitest::Test
  SecondRun = InvoicesTracker::SecondRun

  # Failures as fastlane raises them: a failed test and a failed build are two kinds of one parent.
  RunFailure = Class.new(StandardError)
  TestFailure = Class.new(RunFailure)
  BuildFailure = Class.new(RunFailure)

  # How the fake UI stops the lane, as UI.user_error! does.
  Stopped = Class.new(StandardError)

  # Records what is printed, and stops as the lane's UI does.
  class FakeUI
    attr_reader :lines

    def initialize
      @lines = []
    end

    def message(text)
      @lines << text
    end

    def important(text)
      @lines << text
    end

    def user_error!(text)
      raise Stopped, text
    end
  end

  WORK_DIR = "/work"
  FIRST_BUNDLE = "/work/tests.xcresult"
  SECOND_BUNDLE = "/work/tests-second-run.xcresult"
  FIRST_RUN = { skip_testing: InvoicesTracker::CiBuild.skip_testing, result_bundle_path: FIRST_BUNDLE }.freeze
  NAMES = ["InvoicesTrackerTests/ScreenTests/opens()", "InvoicesTrackerTests/Outer/Inner/deep()"].freeze
  SECOND_RUN = { only_testing: NAMES, result_bundle_path: SECOND_BUNDLE }.freeze
  NEEDED_A_SECOND_RUN = "Tests that needed a second run:"

  def setup
    @ui = FakeUI.new
    @runs = []
    @read = []
  end

  def test_a_first_run_that_passes_leaves_out_the_timing_suites_and_is_the_only_one
    run_tests_with(outcomes: [nil])

    assert_equal [FIRST_RUN], @runs
    assert_empty @read
    assert_equal ["Leaving out the timing suites: #{InvoicesTracker::CiBuild::SKIPPED_TEST_SUITES.join(', ')}"],
                 @ui.lines
  end

  def test_failed_tests_run_again_alone_and_are_named_when_they_pass
    run_tests_with(outcomes: [TestFailure, nil], summaries: [failed_summary, passed_summary(total: 2)])

    assert_equal [FIRST_RUN, SECOND_RUN], @runs
    assert_equal [FIRST_BUNDLE, SECOND_BUNDLE], @read
    assert_equal ["Running the failed tests once more:\n* #{NAMES[0]}\n* #{NAMES[1]}",
                  "Tests that needed a second run: #{NAMES[0]}, #{NAMES[1]}"],
                 @ui.lines.drop(1)
  end

  def test_a_name_cannot_break_the_line_that_names_the_tests
    summary = failed_summary(identifiers: ["ScreenTests/`a\n::error::b`()"])

    run_tests_with(outcomes: [TestFailure, nil], summaries: [summary, passed_summary(total: 1)])

    assert_equal "Tests that needed a second run: InvoicesTrackerTests/ScreenTests/`a\\n::error::b`()", @ui.lines.last
  end

  def test_a_second_run_that_fails_stops_the_release
    assert_raises(TestFailure) { run_tests_with(outcomes: [TestFailure, TestFailure], summaries: [failed_summary]) }

    assert_equal [FIRST_RUN, SECOND_RUN], @runs
    assert_empty needed_lines
  end

  def test_a_second_run_that_ran_nothing_stops_the_release
    error = assert_raises(Stopped) do
      run_tests_with(outcomes: [TestFailure, nil], summaries: [failed_summary, passed_summary(total: 0)])
    end

    assert_equal "The second run does not settle the failed tests: the second run ran 0 of 2 tests", error.message
    assert_empty needed_lines
  end

  def test_a_crash_stops_the_release_without_a_second_run
    assert_stops_without_a_second_run(failed_summary(text: "Crash: InvoicesTracker at main"), "crashed")
  end

  def test_a_test_process_that_was_killed_stops_the_release_without_a_second_run
    assert_stops_without_a_second_run(failed_summary(text: "Test crashed with signal kill."), "was killed")
  end

  def test_a_failed_run_that_names_no_test_stops_the_release_without_a_second_run
    assert_stops_without_a_second_run(failed_summary(identifiers: []), "names no failed test")
  end

  # Its summaries would let a second run pass, so only the kind of the failure keeps the release from going on.
  def test_a_build_that_fails_is_never_run_again
    assert_raises(BuildFailure) do
      run_tests_with(outcomes: [BuildFailure, nil], summaries: [failed_summary, passed_summary(total: 2)])
    end

    assert_equal [FIRST_RUN], @runs
    assert_empty @read
  end

  private

  # Runs SecondRun with fakes: each run of the tests raises the next of `outcomes`, or passes when that is nil, and
  # each read of a summary gives the next of `summaries`.
  def run_tests_with(outcomes:, summaries: [])
    SecondRun.run(
      work_dir: WORK_DIR,
      run_tests: lambda do |**choice|
        @runs << choice
        outcome = outcomes.fetch(@runs.size - 1)
        raise outcome if outcome
      end,
      read_summary: lambda do |bundle|
        @read << bundle
        summaries.fetch(@read.size - 1)
      end,
      test_failure: TestFailure,
      ui: @ui,
      bullet_list: ->(items) { items.map { |item| "* #{item}" }.join("\n") }
    )
  end

  def assert_stops_without_a_second_run(summary, reason)
    error = assert_raises(Stopped) { run_tests_with(outcomes: [TestFailure], summaries: [summary]) }

    assert_match(/\AThe tests failed and are not run again: .*#{reason}/, error.message)
    assert_equal [FIRST_RUN], @runs
    assert_empty needed_lines
  end

  def needed_lines
    @ui.lines.grep(/#{NEEDED_A_SECOND_RUN}/)
  end

  # The summary of a run in which the tests `identifiers` failed, each with the failure text `text`.
  def failed_summary(identifiers: ["ScreenTests/opens()", "Outer/Inner/deep()"], text: "Expectation failed")
    failures = identifiers.map do |identifier|
      { "targetName" => "InvoicesTrackerTests", "testIdentifierString" => identifier, "failureText" => text }
    end
    JSON.generate("totalTestCount" => 900, "failedTests" => failures.size, "testFailures" => failures)
  end

  # The summary of a run of `total` tests that all passed.
  def passed_summary(total:)
    JSON.generate("totalTestCount" => total, "failedTests" => 0, "testFailures" => [])
  end
end
