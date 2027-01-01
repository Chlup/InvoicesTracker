# frozen_string_literal: true

require "minitest/autorun"
require "stringio"
require "tmpdir"
require "invoices_tracker/local_release_request"
require "invoices_tracker/local_release_run"

# What a stop does in the moment between the last tool and the end of a run, which a signal from outside cannot hit.
# The whole run is in release_local_script_test.rb.
class InvoicesTrackerLocalReleaseRunTest < Minitest::Test
  Stops = InvoicesTracker::SupervisedCommand::Stops

  # A run that has everything behind it but the hand-over to the publish script.
  class HandOver < InvoicesTracker::LocalReleaseRun
    private

    def make
      publish("the commit of main")
    end
  end

  # A checkout without a publish script. Its comparison of the release scripts gets a signal as its last act and then
  # gives `answer`, or raises it when it is an error.
  Repository = Struct.new(:root, :stops, :answer, keyword_init: true) do
    def scripts_differ_from?(_commit)
      stops.note("TERM")
      answer.is_a?(Exception) ? raise(answer) : answer
    end
  end

  def test_a_stop_during_the_last_comparison_gives_its_status_whatever_the_comparison_says
    failure = InvoicesTracker::LocalReleaseRepository::GitError.new("git diff failed")
    [true, failure].each do |answer|
      status, lines = hand_over(answer)

      assert_equal 143, status, lines.join
      assert_equal "release-local: stopped by SIGTERM, nothing was published\n", lines.last
      assert lines.any? { |line| line.end_with?("Scripts/ci/publish-release.sh build/feed\n") }, lines.join
    end
  end

  # The status and the lines of a hand-over whose comparison ends with `answer`.
  def hand_over(answer)
    Dir.mktmpdir do |dir|
      stops = Stops.new
      request = InvoicesTracker::LocalReleaseRequest::Request.new(version: "1.18.0", build: "22", deploy: true)
      repository = Repository.new(root: dir, stops: stops, answer: answer)
      out = StringIO.new
      [HandOver.new(request, repository: repository, gh: nil, stops: stops, out: out).call, out.string.lines]
    end
  end
end
