# frozen_string_literal: true

require "json"

module InvoicesTracker
  # Decides what a second run of failed tests may settle, from the summaries
  # that `xcrun xcresulttool get test-results summary` prints for a result
  # bundle: which tests to run again after a failed run, and whether that second
  # run passed them. Pure: the lane runs the tests and reads the summaries.
  module FailedTests
    # How the text of a failure starts when the test process ended while tests
    # ran: it crashed, it was killed, it quit, or it did so again and again
    # until xcodebuild gave up on it.
    ENDED_PROCESS_PREFIXES = [
      "Crash:", "Test crashed with signal", "The test runner exited with code", "Exceeded max restart count"
    ].freeze

    # What each entry of `testFailures` must give, as text.
    FAILURE_FIELDS = %w[targetName testIdentifierString failureText].freeze

    # Why a failed run is not settled by a second one, when its summary is not
    # what xcresulttool prints.
    UNREADABLE = "the summary of the test run cannot be read"

    # The same, when the run failed with no test to run again.
    NONE_NAMED = "the run failed and its summary names no failed test, so a second run cannot settle it"

    # The same, after the test process ended: which tests did not finish cannot
    # be told from those that failed.
    ENDED = "the test process crashed, was killed or quit, so the summary may name tests that never finished, " \
            "and a second run of the named tests cannot settle it"

    module_function

    # The tests of a failed run that are to be run again, each once and in the
    # order of `testFailures`, as `-only-testing` takes them:
    # `<test target>/<test identifier>`. Raises ArgumentError when a second run
    # must not decide: `summary_json` is no summary, it names no failure, or a
    # failure says that the test process ended, as such a summary may list
    # tests that did not finish, and even one that passed. No message quotes the
    # summary.
    def to_run_again(summary_json)
      failures = parse(summary_json)["testFailures"]
      raise ArgumentError, UNREADABLE unless failures.is_a?(Array) && failures.all? { |failure| complete?(failure) }
      raise ArgumentError, NONE_NAMED if failures.empty?
      raise ArgumentError, ENDED if failures.any? { |failure| ended_process?(failure) }

      failures.map { |failure| "#{failure['targetName']}/#{failure['testIdentifierString']}" }.uniq
    end

    # Why the second run, with the summary `summary_json`, did not pass `tests`,
    # the names it was asked to run; nil when it passed them. A name that
    # `-only-testing` matches nothing with ends the run successfully having run
    # no test, so the run must count at least as many tests as were asked for.
    def second_run_problem(summary_json, tests)
      total, failed = parse(summary_json).values_at("totalTestCount", "failedTests")
      return "the summary of the second run cannot be read" unless total.is_a?(Integer) && failed.is_a?(Integer)
      return "the second run ran #{total} of #{tests.size} tests" if total < tests.size

      "failed tests in the second run: #{failed}" unless failed.zero?
    end

    # The summary as a Hash, an empty one when the text is not a JSON object. The
    # text is read as UTF-8, which it is, whatever its string is labelled with,
    # as BuildSettings reads the build settings.
    def parse(summary_json)
      summary = JSON.parse(summary_json.to_s.dup.force_encoding(Encoding::UTF_8))
      summary.is_a?(Hash) ? summary : {}
    rescue JSON::ParserError
      {}
    end
    private_class_method :parse

    # Whether an entry of `testFailures` says that the test process ended. Only
    # how its text starts says so: a failed expectation may quote such words.
    def ended_process?(failure)
      failure["failureText"].start_with?(*ENDED_PROCESS_PREFIXES)
    end
    private_class_method :ended_process?

    # Whether an entry of `testFailures` gives everything asked of it.
    def complete?(failure)
      failure.is_a?(Hash) && FAILURE_FIELDS.all? { |field| failure[field].is_a?(String) }
    end
    private_class_method :complete?
  end
end
