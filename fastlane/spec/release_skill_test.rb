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

  # The headings of the skill, in their order.
  SECTIONS = [
    "## Scope", "## 1. Gather the request", "## 2. Check it", "## 3. Confirm with the user", "## 4. Run it",
    "## 5. Report", "## What this skill never does"
  ].freeze

  # The questions the skill asks, in their order.
  QUESTIONS = ["**Branch.**", "**Version and build.**", "**Tests.**", "**Deploy.**", "**Changelog.**"].freeze

  # The choices that are offered word for word.
  CHOICES = [
    "`main` (default)", "Run tests (default)", "Skip tests", "DMG only (default)", "Publish the release",
    "Start the release", "Change something"
  ].freeze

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

  # macOS asks for the Sparkle key with a button that would let every program read it from then on.
  def test_the_skill_says_to_allow_the_sparkle_key_once_and_never_for_good
    assert_match(/login password[^.]*Allow, never Always Allow/, prose)
  end

  def test_the_skill_releases_the_commit_that_was_confirmed
    assert_includes section("## 4. Run it"), "--commit"
    assert_match(/background/, section("## 4. Run it"))
  end

  def test_the_skill_takes_a_dmg_for_new_only_when_the_run_named_it
    assert_includes section("## 5. Report"), "`DMG: `"
    assert_includes section("## 5. Report"), "Tests that needed a second run:"
  end

  def test_the_skill_says_what_it_never_does
    never = section("## What this skill never does")

    ["fastlane/.env", ".p8", "keychain", "draft", "tag", ".claude/settings.json", "without the confirmation"]
      .each { |word| assert_includes never, word }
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
