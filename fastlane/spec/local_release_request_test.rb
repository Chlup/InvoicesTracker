# frozen_string_literal: true

require "minitest/autorun"
require "invoices_tracker/local_release_request"

class InvoicesTrackerLocalReleaseRequestTest < Minitest::Test
  Request = InvoicesTracker::LocalReleaseRequest

  COMMIT = "0123456789abcdef0123456789abcdef01234567"

  NOT_UTF8 = "the changelog is not UTF-8 text — save the notes as UTF-8 and pass them again"

  def parse(*argv)
    Request.parse(argv)
  end

  # The format errors of a request that fits, but for `overrides`, which are options and their values.
  def format_errors(overrides = {})
    options = { "--version" => "1.18.0", "--build" => "22" }.merge(overrides)
    Request.format_errors(parse(*options.to_a.flatten))
  end

  def test_every_option_is_read
    request = parse("--branch", "topic", "--version", "1.18.0", "--build", "22", "--changelog", "Fixes",
                    "--skip-tests", "--deploy", "--commit", COMMIT)

    assert_equal(
      { command: :release, branch: "topic", version: "1.18.0", build: "22", changelog: "Fixes", skip_tests: true,
        deploy: true, commit: COMMIT },
      request.to_h
    )
  end

  def test_options_that_are_not_given_have_their_defaults
    request = parse("--version", "1.18.0", "--build", "22")

    assert_equal(
      { command: :release, branch: "main", version: "1.18.0", build: "22", changelog: "", skip_tests: false,
        deploy: false, commit: nil },
      request.to_h
    )
  end

  def test_the_branch_the_version_and_the_build_are_trimmed_and_the_changelog_is_not
    request = parse("--branch", " topic\n", "--version", "\t1.18.0 ", "--build", " 22\r\n",
                    "--changelog", "  - Fixes \n")

    assert_equal ["topic", "1.18.0", "22", "  - Fixes \n"],
                 [request.branch, request.version, request.build, request.changelog]
  end

  def test_a_changelog_may_start_with_a_dash
    assert_equal "- Fixes\n- More", parse("--changelog", "- Fixes\n- More").changelog
  end

  def test_the_first_word_names_the_subcommand
    assert_equal :check, parse("check", "--deploy").command
    assert_equal :suggest_branches, parse("suggest-branches").command
    assert_equal "topic", parse("suggest-numbers", "--branch", "topic").branch
    assert_equal :suggest_numbers, parse("suggest-numbers", "--branch", "topic").command
    assert_equal :release, parse.command
  end

  def test_both_help_flags_ask_for_the_usage
    assert_equal :help, parse("--help").command
    assert_equal :help, parse("-h").command
    assert_equal :help, parse("check", "--help").command
    assert_includes Request::USAGE, "Scripts/release-local.sh suggest-numbers --branch"
  end

  def test_an_unknown_argument_is_a_usage_error
    [["--frobnicate"], ["publish"], ["--version=1.18.0"], ["check", "check"], ["suggest-branches", "--branch", "x"],
     ["suggest-numbers", "--version", "1.0"]].each do |argv|
      error = assert_raises(Request::UsageError, argv.inspect) { Request.parse(argv) }

      assert_includes error.message, "unknown argument: ", argv.inspect
    end
  end

  def test_an_option_without_its_value_is_a_usage_error
    [["--version"], ["--branch", "--deploy"], ["check", "--changelog"], ["--commit", "-h"]].each do |argv|
      error = assert_raises(Request::UsageError, argv.inspect) { Request.parse(argv) }

      assert_includes error.message, "needs a value", argv.inspect
    end
  end

  def test_a_repeated_option_is_a_usage_error
    [["--version", "1.0", "--version", "1.0"], ["--deploy", "--deploy"]].each do |argv|
      error = assert_raises(Request::UsageError, argv.inspect) { Request.parse(argv) }

      assert_includes error.message, "is given twice", argv.inspect
    end
  end

  def test_a_request_that_fits_has_no_format_errors
    assert_empty format_errors
    assert_empty format_errors("--branch" => "michal/MOB-1.x_y", "--commit" => COMMIT)
  end

  def test_the_branch_is_held_to_the_rule_of_the_workflow
    ["", "-x", "a..b", "a b", "a:b", "a$b", "a\nb"].each do |branch|
      found = format_errors("--branch" => branch)

      assert_equal 1, found.size, branch.inspect
      assert_includes found.first, "is not a branch name", branch.inspect
    end
  end

  # As the bytes of a file that an old editor saved in Windows-1250.
  def test_release_notes_that_are_not_utf8_are_a_format_error_beside_the_others
    assert_equal [NOT_UTF8], format_errors("--changelog" => "Opraveno \x9Elut\xE9 pole".b)
    assert_empty format_errors("--changelog" => "Opraveno žluté pole".b)
    assert_equal [
      "the typed version 'v1' is not X.Y or X.Y.Z",
      NOT_UTF8,
      "the commit 'ABC' is not a full hash of 40 lower-case hex digits"
    ], format_errors("--version" => "v1", "--changelog" => "\xF8".b, "--commit" => "ABC")
  end

  def test_a_commit_that_is_not_utf8_is_refused_without_its_bytes
    found = format_errors("--commit" => "abc\xF8".b)

    assert_equal ["the commit 'abc\u{FFFD}' is not a full hash of 40 lower-case hex digits"], found
    assert found.first.valid_encoding?
  end

  def test_every_format_error_is_reported_at_once
    found = format_errors("--branch" => "a b", "--version" => "v1", "--build" => "0", "--commit" => "ABC")

    assert_equal [
      "the typed branch 'a b' is not a branch name of letters, digits, '.', '_', '-' and '/' only, " \
      "not starting with '-' and without '..'",
      "the typed version 'v1' is not X.Y or X.Y.Z",
      "the typed build '0' is not a positive whole number",
      "the commit 'ABC' is not a full hash of 40 lower-case hex digits"
    ], found
  end
end
