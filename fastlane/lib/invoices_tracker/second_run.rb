# frozen_string_literal: true

require_relative "ci_build"
require_relative "failed_tests"
require_relative "log_text"

module InvoicesTracker
  # The tests of a release made from a Mac, which stand between a failing test
  # and a release: they leave out the timing suites, as on CI, since those fail
  # by how busy the Mac is. When tests fail, those alone run once more, and the
  # release goes on if all of them pass then; FailedTests says what a second run
  # may settle. No I/O of its own: the lane gives it what runs the tests, reads
  # their summaries and prints.
  module SecondRun
    # The result bundle of the first run, in the work folder.
    BUNDLE_NAME = "tests.xcresult"

    # The result bundle of the second run, beside it.
    SECOND_BUNDLE_NAME = "tests-second-run.xcresult"

    module_function

    # Returns when the tests pass, at once or on the second run, and stops the
    # lane otherwise.
    #
    # `run_tests` is called with `result_bundle_path:`, a path in `work_dir` that
    # does not exist yet, and with `skip_testing:`, the tests to leave out, or on
    # the second run with `only_testing:`, the only tests to run. It raises when
    # tests do not pass. Only a `test_failure`, which says that tests failed, is
    # settled by a second run: anything else, such as a failed build, goes on to
    # the caller. `read_summary` gives the summary of the run with the result
    # bundle it is called with, as JSON. `ui` prints with `message` and
    # `important` and stops the lane with `user_error!`, and `bullet_list` makes
    # a list of the names it is called with.
    def run(work_dir:, run_tests:, read_summary:, test_failure:, ui:, bullet_list:)
      bundle = File.join(work_dir, BUNDLE_NAME)
      ui.message("Leaving out the timing suites: #{CiBuild::SKIPPED_TEST_SUITES.join(', ')}")
      begin
        run_tests.call(skip_testing: CiBuild.skip_testing, result_bundle_path: bundle)
        return
      rescue test_failure
        # Which of the failed tests may run again is read from the summary below.
      end

      begin
        tests = FailedTests.to_run_again(read_summary.call(bundle))
      rescue ArgumentError => e
        ui.user_error!("The tests failed and are not run again: #{e.message}")
      end

      second_bundle = File.join(work_dir, SECOND_BUNDLE_NAME)
      ui.important("Running the failed tests once more:\n#{bullet_list.call(tests)}")
      run_tests.call(only_testing: tests, result_bundle_path: second_bundle)
      problem = FailedTests.second_run_problem(read_summary.call(second_bundle), tests)
      ui.user_error!("The second run does not settle the failed tests: #{problem}") if problem

      ui.important("Tests that needed a second run: #{LogText.line(tests.join(', '))}")
    end
  end
end
