# frozen_string_literal: true

require "minitest/autorun"
require "open3"
require "yaml"

# The skill /release-local tells Claude how to make a release from this Mac. The checks look for the facts the text has
# to carry (names, options, warnings), not for its wording or where it wraps a line.
class InvoicesTrackerReleaseSkillTest < Minitest::Test
  REPO_ROOT = File.expand_path("../..", __dir__)
  SKILL = File.join(REPO_ROOT, ".claude", "skills", "release-local", "SKILL.md")

  # The script the skill drives. Its help names every option and subcommand it has.
  SCRIPT = File.join(REPO_ROOT, "Scripts", "release-local.sh")

  # What prints the names of the tests that a second run is given.
  SECOND_RUN = File.join(REPO_ROOT, "fastlane", "lib", "invoices_tracker", "second_run.rb")

  # The headings of the skill, in their order.
  SECTIONS = [
    "## Scope", "## 1. Gather the request", "## 2. Check it", "## 3. Confirm with the user", "## 4. Run it",
    "## 5. Report", "## What this skill never does"
  ].freeze

  # The questions the skill asks, in their order.
  QUESTIONS = ["**Branch.**", "**Version and build.**", "**Tests.**", "**Deploy.**", "**Changelog.**"].freeze

  # The choices that are offered word for word.
  CHOICES = [
    "`main` (default)", "Stop, I need other numbers", "Build the DMG without publishing", '"Stop"',
    "Run tests (default)", "Skip tests", "DMG only (default)", "Publish the release", "Start the release",
    "Change something"
  ].freeze

  # What the skill never does, each rule as a whole sentence, so that one that is turned around does not pass.
  NEVER = [
    "It never reads `fastlane/.env`, a `.p8` file or anything in the keychain.",
    "It never releases without the confirmation.",
    "It never runs a deploy again by itself.",
    "It never deletes a release, a draft or a tag.",
    "It never cancels a run on GitHub by itself.",
    "It never changes `.claude/settings.json`.",
    "It never raises, commits or pushes a version or build number.",
    "It never fills in a value that the user did not give or pick."
  ].freeze

  # The lines by which a run names what it made. The build prints a line with `DMG:` of its own before any test, with
  # the path in the temporary copy, so only the script's prefix tells them apart.
  OWN_LINES = ["commit: ", "release: ", "DMG: "].freeze

  def test_the_skill_is_there_under_its_name
    assert File.file?(SKILL), "there is no #{SKILL}"
    assert_equal "release-local", front_matter["name"]
    assert_kind_of String, front_matter["argument-hint"]
  end

  # The description is all that decides whether the skill is loaded, so it has to keep it away from other requests.
  def test_the_description_says_when_to_use_it_and_what_it_is_not_for
    description = front_matter.fetch("description")

    assert description.start_with?("Use when"), description
    assert_match(/explicit/, description)
    assert_match(/this Mac/, description)
    assert_match(/Not for the GitHub/, description)
    assert_match(/compil/, description)
    assert_match(/verif/, description)
    assert_match(/local build or a local release/, description.gsub(/\s+/, " "))
  end

  # "Local build" also reads as compiling the app, which is not what is meant.
  def test_a_request_for_a_local_build_of_a_branch_means_the_dmg_of_the_skill
    scope = section("## Scope")

    assert_includes scope, '"Make a local build of main, skip the tests."'
    assert_match(/means the DMG of this skill\. Compiling the app and verifying a change are not meant\./, scope)
  end

  def test_a_waiting_run_on_github_starts_nothing_and_cancelling_it_is_the_users_decision
    scope = section("## Scope")

    assert_match(/waits for a runner, you may say that this skill exists, but start nothing\./, scope)
    assert_match(/deploy from this Mac is refused while a run of the workflow "Release" is unfinished/, scope)
    assert_match(/cancelling that run is the user's decision/, scope)
  end

  def test_the_skill_names_no_option_and_no_subcommand_that_the_script_lacks
    assert_empty options_in(skill) - options_in(help), "options that the script does not have"
    assert_empty subcommands_in(skill) - subcommands_in(help), "subcommands that the script does not have"
  end

  def test_the_skill_names_every_option_and_subcommand_of_the_script
    assert_empty options_in(help) - options_in(skill), "options that the skill leaves out"
    assert_equal %w[check suggest-branches suggest-numbers], subcommands_in(help)
    assert_empty subcommands_in(help) - subcommands_in(skill), "subcommands that the skill leaves out"
  end

  def test_the_skill_has_its_sections_in_order
    assert_equal SECTIONS, skill.lines(chomp: true).grep(/\A## /)
  end

  def test_the_skill_asks_its_questions_in_order_and_offers_the_choices_with_their_defaults
    places = QUESTIONS.map { |question| skill.index(question) }

    refute_includes places, nil, "a question is missing"
    assert_equal places.sort, places, "the questions are not in order"
    CHOICES.each { |choice| assert_includes prose, choice }
  end

  def test_the_skill_fills_in_nothing_by_itself
    assert_includes section("## 1. Gather the request"), "fill in nothing silently, a default included."
  end

  # Only the command tells that a branch is missing, that it has other numbers or that they cannot be deployed, so it
  # runs also for a request that gives the numbers.
  def test_the_branchs_numbers_are_asked_every_time_and_their_question_skipped_only_for_that_pair
    gather = section("## 1. Gather the request")

    assert_includes gather, "Always run, also when the request gives the version and the build:"
    assert_includes gather, "Skip the question only when the request names the pair that it prints."
    assert_includes gather, "When the request names another pair, say which pair the branch has before you ask."
    refute_includes gather, "skip this question"
  end

  def test_a_deploy_of_numbers_that_cannot_be_deployed_asks_whether_to_build_without_publishing
    gather = section("## 1. Gather the request")

    assert_match(/asks for a deploy and `problems` says that the pair cannot be deployed/, gather)
    assert_includes gather, '"Build the DMG without publishing" or "Stop".'
    assert_includes gather, "drops the deploy and the changelog"

    question = gather[/When the request asks for a deploy.*?(?=3\. \*\*Tests)/].to_s
    assert_includes question, "also when the question would be skipped"
    assert_includes question, "`<version> (<build>)`", "the question does not name its numbers"
  end

  # Raising the numbers is not the only way past a tag that only a failed publish left.
  def test_the_skill_points_to_the_other_way_past_a_tag_that_a_failed_publish_left
    assert_match(/tag that a failed publish left[^:]*: raising the numbers is one way out, and `fastlane\/README\.md`, \
"When it fails", describes the other\./, section("## 1. Gather the request"))
  end

  # A note also says that there is no such branch, which is no matter of numbers.
  def test_the_skill_asks_for_the_branch_again_when_the_note_is_about_the_branch
    assert_match(/no such branch, or that the name is not a branch name, ask for the branch again\./,
                 section("## 1. Gather the request"))
  end

  def test_the_skill_asks_for_confirmation_every_time
    confirm = section("## 3. Confirm with the user")

    assert_includes confirm, "Ask it every time: a yes in the request does not replace it."
    assert_includes confirm, 'Without "Start the release", release nothing.'
  end

  # Whether a prompt comes depends on the permission mode of the session.
  def test_the_skill_promises_no_permission_prompt
    assert_match(/session may ask for permission/, section("## 4. Run it"))
  end

  # macOS asks for the Sparkle key with a button that would let every program read it from then on.
  def test_the_skill_says_to_allow_the_sparkle_key_once_and_never_for_good
    assert_match(/login password[^.]*Allow, never Always Allow/, prose)
  end

  def test_the_skill_releases_the_commit_that_was_confirmed
    assert_includes section("## 4. Run it"), "--commit"
    assert_match(/background/, section("## 4. Run it"))
  end

  def test_the_report_reads_the_lines_of_the_script_by_their_prefix
    OWN_LINES.each do |line|
      assert_includes section("## 5. Report"), "`release-local: #{line}`"
      refute_includes prose, "`#{line}`", "without the prefix a line of the build reads the same"
    end
  end

  def test_the_skill_takes_a_dmg_for_new_only_when_the_run_named_it
    report = section("## 5. Report")

    assert_match(/new one only when the run named it, in its `release-local: DMG: ` line or in "the update feed could \
not be made, the DMG is"\./, report)
    assert_includes report, "Otherwise do not take a DMG there for the new one."
  end

  # A host that stops a background task may kill the script before it has removed the copy.
  def test_the_report_says_when_the_copy_may_still_be_there
    report = section("## 5. Report")

    assert_match(/no line `release-local: stopped by`[^.]*may still be in `build\/release-local\/`/, report)
    assert_match(/until the next release that passes its checks clears it/, report)
    assert_match(/links to the key files and no key/, report)
  end

  # A kill ends the publish script before it can delete the draft and the tag, or say that it did not.
  def test_the_report_says_what_a_run_that_was_killed_while_it_published_may_leave
    report = section("## 5. Report")

    assert_match(/killed while it published[^.]*no word[^.]*draft[^.]*tag[^.]*published release/, report)
    assert_match(/Look at the releases and the tags on GitHub/, report)
  end

  def test_the_report_names_the_tests_of_a_second_run_after_a_failure_too
    report = section("## 5. Report")

    assert_includes report, "Tests that needed a second run:"
    assert_match(/After a failure or a stop report[^:]*second run/, report)
  end

  # That line comes only after a second run that passed.
  def test_the_report_takes_the_names_of_a_failed_second_run_from_the_line_before_it
    heading = "Running the failed tests once more:"

    assert_includes File.read(SECOND_RUN, encoding: "UTF-8"), heading
    assert_includes section("## 5. Report"),
                    "only when the second run passed. After a failed one the names are under `#{heading}`."
  end

  def test_the_skill_says_what_it_never_does
    rules = section("## What this skill never does").split(" - ").drop(1).map(&:strip)

    assert_equal NEVER, rules
  end

  private

  # The whole text, read as UTF-8 whatever the locale of the process is. Empty without the file.
  def skill
    @skill ||= File.file?(SKILL) ? File.read(SKILL, encoding: "UTF-8") : ""
  end

  # The settings between the two lines of dashes at the head of the file.
  def front_matter
    YAML.safe_load(skill[/\A---\n(.*?)^---$/m, 1].to_s) || {}
  end

  # The text with every run of white space made one space, for sentences that wrap.
  def prose
    skill.gsub(/\s+/, " ")
  end

  # The text between the heading `heading` and the next heading of its level, on one line.
  def section(heading)
    skill[/^#{Regexp.escape(heading)}$.*?(?=^## |\z)/m].to_s.gsub(/\s+/, " ")
  end

  # What the script prints for --help, which starts nothing else.
  def help
    @help ||= begin
      stdout, stderr, status = Open3.capture3(SCRIPT, "--help")
      assert status.success?, "the help of the script failed: #{stderr}"
      stdout
    end
  end

  # The long options that `text` names, sorted.
  def options_in(text)
    text.scan(/(?<![\w-])--[a-z][a-z-]*/).uniq.sort
  end

  # The subcommands that `text` names, sorted: the word behind the script's name, and any word that starts with
  # `suggest-`.
  def subcommands_in(text)
    (text.scan(/release-local\.sh ([a-z][a-z-]*)/).flatten + text.scan(/\bsuggest-[a-z]+/)).uniq.sort
  end
end
