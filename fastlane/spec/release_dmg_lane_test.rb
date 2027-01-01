# frozen_string_literal: true

require "minitest/autorun"
require "open3"

# The lane release_dmg, and what other lanes say of it. Its options are checked by running the lane itself, which
# refuses them before it looks at anything else; its version and build are not the app's, so the preflight would stop a
# run that got past them. What it hands SecondRun is read from the Fastfile, which no test can run that far.
class InvoicesTrackerReleaseDmgLaneTest < Minitest::Test
  REPO_ROOT = File.expand_path("../..", __dir__)

  # The made-up key the lane is given. It must not come out again.
  KEY = "not-a-key-123"

  # The locale fastlane needs, and no update check or usage report, so that fastlane asks nobody anything.
  ENVIRONMENT = {
    "LANG" => "en_US.UTF-8",
    "LC_ALL" => "en_US.UTF-8",
    "FASTLANE_SKIP_UPDATE_CHECK" => "1",
    "FASTLANE_OPT_OUT_USAGE" => "1",
    "SPARKLE_PRIVATE_KEY" => KEY
  }.freeze

  def test_the_lane_refuses_every_wrong_option_at_once_before_it_does_anything_else
    output, status = Open3.capture2e(
      ENVIRONMENT, "bundle", "exec", "fastlane", "release_dmg",
      "version:1.0", "build:1", "deploy:perhaps", "skip_tests:maybe", chdir: REPO_ROOT
    )
    output = output.force_encoding(Encoding::UTF_8)

    refute status.success?, output
    assert_includes output, "deploy must be true or false"
    assert_includes output, "skip_tests must be true or false"
    refute_includes output, "Checking the working copy"
    refute_includes output, KEY
  end

  # A failed build is a sibling of a failed test in fastlane, so a broader class would run a failed build once more.
  def test_the_lane_runs_tests_again_after_a_failed_test_alone
    fastfile = File.read(File.join(REPO_ROOT, "fastlane", "Fastfile"), encoding: "UTF-8")

    assert_match(/^\s+test_failure: FastlaneCore::Interface::FastlaneTestFailure,$/, fastfile)
  end

  # sparkle_feed takes the DMG of either lane, and on a Mac ci_dmg refuses to run.
  def test_the_feed_lane_names_both_lanes_that_make_its_dmg
    fastfile = File.read(File.join(REPO_ROOT, "fastlane", "Fastfile"), encoding: "UTF-8")
    description = fastfile[/^desc "Writes build\/feed\/.*$/].to_s
    missing_dmg = fastfile[/^.*There is no DMG at .*$/].to_s

    assert_includes description, "the DMG that ci_dmg or release_dmg made"
    assert_includes missing_dmg, "the ci_dmg or the release_dmg lane makes it"
  end

  # release_dmg asks GitHub on a Mac, where gh signs in otherwise than on the runner.
  def test_a_question_to_github_that_fails_says_how_gh_signs_in_on_the_runner_and_on_a_mac
    fastfile = File.read(File.join(REPO_ROOT, "fastlane", "Fastfile"), encoding: "UTF-8")
    method = fastfile[/^def asking_github\(errors\)\n.*?^end$/m].to_s

    assert_match(/GH_TOKEN/, method)
    assert_match(/gh auth login/, method)
  end
end
