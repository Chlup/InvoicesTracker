# frozen_string_literal: true

require "json"
require "minitest/autorun"
require "invoices_tracker/failed_tests"

class InvoicesTrackerFailedTestsTest < Minitest::Test
  FailedTests = InvoicesTracker::FailedTests

  # Failure texts that Xcode writes when the test process ended other than by a crash report: it was killed, it quit,
  # or it ended so often that xcodebuild gave up on it.
  ENDED_PROCESS_TEXTS = [
    "Test crashed with signal kill.",
    "Test crashed with signal term.",
    "The test runner exited with code 0 before finishing running tests. This may be due to your code calling 'exit'.",
    "Exceeded max restart count of 2. (Underlying Error: Test crashed with signal kill.)"
  ].freeze

  # Texts that `xcresulttool get test-results summary` never prints for a run.
  NO_SUMMARIES = ["secret nonsense", "[]", '{"a":1}'].freeze

  def test_each_failed_test_is_named_once_as_only_testing_takes_it
    summary = summary_json(failures: [
                             failure("InvoicesTrackerTests", "ScreenTests/opens()"),
                             failure("InvoicesTrackerTests", "Outer/Inner/deep()"),
                             failure("InvoicesTrackerTests", "ScreenTests/opens()")
                           ])

    assert_equal ["InvoicesTrackerTests/ScreenTests/opens()", "InvoicesTrackerTests/Outer/Inner/deep()"],
                 FailedTests.to_run_again(summary)
  end

  # A crash keeps the tests after it from running, so running the named ones again would prove nothing.
  def test_a_crash_is_never_settled_by_a_second_run
    summary = summary_json(failures: [
                             failure("InvoicesTrackerTests", "ScreenTests/opens()"),
                             failure("InvoicesTrackerTests", "ScreenTests/closes()",
                                     text: "Crash: InvoicesTracker at main")
                           ])

    error = assert_raises(ArgumentError) { FailedTests.to_run_again(summary) }
    assert_includes error.message, "crashed"
  end

  def test_a_test_process_that_was_killed_or_quit_is_never_settled_by_a_second_run
    ENDED_PROCESS_TEXTS.each do |text|
      summary = summary_json(failures: [
                               failure("InvoicesTrackerTests", "ScreenTests/opens()"),
                               failure("InvoicesTrackerTests", "ScreenTests/closes()", text: text)
                             ])

      error = assert_raises(ArgumentError, text) { FailedTests.to_run_again(summary) }
      assert_includes error.message, "crashed, was killed or quit", text
    end
  end

  # Only how a text starts says that the process ended. An expectation may well quote such words.
  def test_a_failure_that_only_quotes_the_words_of_an_ended_process_runs_again
    ["Crash:", *ENDED_PROCESS_TEXTS].each do |text|
      summary = summary_json(failures: [
                               failure("InvoicesTrackerTests", "ScreenTests/opens()",
                                       text: "Expectation failed: message == \"#{text}\"")
                             ])

      assert_equal ["InvoicesTrackerTests/ScreenTests/opens()"], FailedTests.to_run_again(summary), text
    end
  end

  def test_a_failed_run_that_names_no_test_is_never_settled_by_a_second_run
    error = assert_raises(ArgumentError) { FailedTests.to_run_again(summary_json(failures: [])) }

    assert_includes error.message, "names no failed test"
  end

  def test_text_that_is_no_summary_is_refused_without_quoting_it
    no_names = summary_json(failures: [{ "failureText" => "secret nonsense" }])

    [*NO_SUMMARIES, no_names].each do |text|
      error = assert_raises(ArgumentError, text) { FailedTests.to_run_again(text) }

      assert_includes error.message, "cannot be read"
      refute_includes error.message, "nonsense"
    end
  end

  # Open3 labels what a tool prints with the locale's encoding, which may be US-ASCII.
  def test_the_summary_is_read_as_utf8_whatever_its_label
    summary = summary_json(failures: [failure("InvoicesTrackerTests", "ScreenTests/`účet`()")])

    assert_equal ["InvoicesTrackerTests/ScreenTests/`účet`()"],
                 FailedTests.to_run_again(summary.dup.force_encoding(Encoding::US_ASCII))
  end

  def test_a_second_run_that_ran_every_test_and_passed_has_no_problem
    assert_nil FailedTests.second_run_problem(summary_json(total: 2, failed: 0), %w[T/A/a() T/B/b()])
  end

  # An -only-testing name that matches nothing ends the run successfully, having run no test.
  def test_a_second_run_that_ran_fewer_tests_than_asked_is_a_problem
    problem = FailedTests.second_run_problem(summary_json(total: 0, failed: 0), %w[T/A/a() T/B/b()])

    assert_includes problem, "0 of 2"
  end

  def test_a_second_run_with_a_failure_is_a_problem
    problem = FailedTests.second_run_problem(summary_json(total: 2, failed: 1), %w[T/A/a() T/B/b()])

    assert_includes problem, "failed tests in the second run: 1"
  end

  def test_a_second_run_whose_summary_cannot_be_read_is_a_problem
    [*NO_SUMMARIES, '{"totalTestCount":2}'].each do |text|
      problem = FailedTests.second_run_problem(text, %w[T/A/a()])

      assert_includes problem.to_s, "cannot be read", text
      refute_includes problem.to_s, "nonsense"
    end
  end

  private

  # The summary of a run as `xcresulttool get test-results summary` prints it, as far as it matters here.
  def summary_json(failures: [], total: failures.size, failed: failures.size)
    JSON.generate("totalTestCount" => total, "failedTests" => failed, "testFailures" => failures)
  end

  def failure(target, identifier, text: "Expectation failed: 1 == 2")
    { "targetName" => target, "testIdentifierString" => identifier, "failureText" => text }
  end
end
