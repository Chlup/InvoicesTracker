# frozen_string_literal: true

require "minitest/autorun"
require "open3"

# The README says how to set up and start the release workflow, and AGENTS.md points to it. The checks look for the
# facts the text has to carry (names, commands, warnings), not for its wording or where it wraps a line.
class InvoicesTrackerReleaseDocsTest < Minitest::Test
  REPO_ROOT = File.expand_path("../..", __dir__)
  README = File.join(REPO_ROOT, "fastlane", "README.md")
  AGENTS = File.join(REPO_ROOT, "AGENTS.md")

  # The script that publishes the release. Its help says the same as the README about what it does.
  PUBLISH_SCRIPT = File.join(REPO_ROOT, "Scripts", "ci", "publish-release.sh")

  # The secrets of the environment `release`, the ones the workflow reads.
  SECRETS = %w[
    ASC_ISSUER_ID ASC_KEY_ID ASC_KEY_P8 DEVELOPER_ID_P12 DEVELOPER_ID_P12_PASSWORD SPARKLE_PRIVATE_KEY
  ].freeze

  # What every command that sets a secret of the environment carries.
  SECRET_FLAGS = "--env release --repo Chlup/InvoicesTracker"

  # The suites the CI build leaves out.
  LEFT_OUT_SUITES = %w[
    InvoiceListPerformanceTests InvoiceNetIncomePerformanceTests InvoiceRepositoryPerformanceTests
    SearchPerformanceTests
  ].freeze

  def test_the_readme_has_a_section_on_releasing_from_github
    assert_match(/^## Release from GitHub$/, File.read(README, encoding: "UTF-8"))
  end

  def test_the_readme_says_how_to_create_the_release_environment_and_every_secret
    assert_match(/environment named `release`/, prose)
    assert_match(/Selected branches and tags/, prose)
    assert_match(/add `main`/, prose)
    SECRETS.each do |name|
      assert_match(/\bgh secret set #{name} .*--env release/, section, "no command that sets #{name}")
    end
  end

  # The repository is public and the keys are private: no key may end up in a file that is part of the checkout, and
  # none needs to sit in the clipboard. The .p12 goes from its file straight into the secret, and its file is saved
  # outside the checkout.
  def test_the_readme_pipes_the_developer_id_straight_into_the_secret_and_keeps_it_out_of_the_clipboard
    assert_match(%r{base64 -i (?:~|/)\S*\.p12 \| gh secret set DEVELOPER_ID_P12 #{SECRET_FLAGS}}, section)
    refute_match(/pbcopy|pbpaste/, section)
    assert_match(/\.p12 file[^.]*outside the checkout/, prose)
  end

  # The Sparkle key is exported into a temporary folder that is made for it, set as the secret from there, and the
  # folder is removed, so that the key file is never in the working directory.
  def test_the_readme_exports_the_sparkle_key_into_a_temporary_folder_outside_the_checkout
    commands = section_on_one_line_per_command

    assert_includes commands, "dir=$(mktemp -d)"
    assert_includes commands, '/generate_keys" --account InvoicesTracker -x "$dir/sparkle-key.txt"'
    assert_includes commands, %(gh secret set SPARKLE_PRIVATE_KEY #{SECRET_FLAGS} < "$dir/sparkle-key.txt")
    assert_includes commands, 'rm -rf "$dir"'
    refute_match(/-x sparkle-key\.txt|< sparkle-key\.txt/, section)
    assert_match(/temporary folder outside the checkout/, prose)
  end

  # An interactive zsh does not skip a # comment unless it is set to, so a command with a comment behind it, pasted
  # from the README, would run the comment as a command and leave an assignment before it unset.
  def test_no_command_line_of_the_readme_ends_in_a_comment
    commands = section.lines.select { |line| line.start_with?("    ") }

    refute_empty commands
    commented = commands.grep(/\s#(\s|$)/)
    assert_empty commented, "commands with a comment behind them: #{commented.map(&:strip).join(' | ')}"
  end

  # Sparkle's tools are unpacked in different places on different Macs.
  def test_the_readme_puts_generate_keys_in_the_bin_folder_of_the_sparkle_download_and_fixes_no_path
    assert_match(%r{`bin` folder of the Sparkle 2\.10\.1 download, for example `~/SparkleTools/bin`}, prose)
    refute_match(%r{^\s*~/SparkleTools/bin/generate_keys}, section)
  end

  def test_the_readme_says_to_keep_a_backup_of_the_sparkle_key_and_why
    assert_match(/backup of the Sparkle key/, prose)
    assert_match(/can never accept another update/, prose)
  end

  # The exported file is the only copy outside the keychain, and the folder with it is removed by a command. A block
  # of commands is pasted whole, so the advice to back the file up has to stand before the block that removes the
  # folder, and that command has to be a block of its own, to be pasted once the backup is made.
  def test_the_readme_has_the_backup_of_the_sparkle_key_before_the_command_that_removes_it
    backup = section.index(/backup of the Sparkle key/)
    removal = section.index('rm -rf "$dir"')

    refute_nil backup
    refute_nil removal
    assert_operator backup, :<, removal, "the advice to keep a backup comes after the command that removes the key"
    removal_block = command_blocks.find { |block| block.include?('rm -rf "$dir"') }
    %w[generate_keys mktemp].each do |command|
      refute_includes removal_block, command, "the removal is pasted together with #{command}, before any backup"
    end
    refute_includes removal_block, "gh secret set"
  end

  def test_the_readme_shows_how_to_start_a_run_from_the_web_and_from_a_terminal
    assert_match(/Actions tab/, prose)
    assert_includes section_on_one_line_per_command,
                    'gh workflow run release.yml -f branch=main -f version=1.7.0 -f build=10 -f deploy=true ' \
                    '-f changelog="$(cat notes.md)"'
  end

  def test_the_readme_explains_each_box_and_how_the_changelog_takes_line_breaks
    %w[branch version build changelog skip_tests deploy].each do |name|
      assert_includes section, "`#{name}`", "the box #{name} is not explained"
    end
    assert_includes section, '`\n`'
    assert_match(/spaces around them are ignored/i, prose)
  end

  # The update window reads the notes as plain Markdown and would join the lines of a paragraph, so the run marks each
  # line break. A reader who finds two spaces at the ends of the published lines looks here for the reason.
  def test_the_readme_says_each_line_break_shows_in_the_update_window_too
    assert_match(/every line break shows, on the release page and in the update window alike/i, prose)
    assert_match(/two spaces, Markdown's mark for a line break/, prose)
  end

  # The first step of the run checks the branch, like the numbers, and a reader who is stopped there looks for the rule.
  def test_the_readme_says_what_a_branch_name_may_hold
    assert prose.include?("letters, digits, `.`, `_`, `-` and `/`"), "the README does not say what a branch may hold"
    assert prose.match?(/spaces around it are ignored/i), "the README does not say that spaces around it are ignored"
  end

  # GitHub does not let the workflow's token publish a release of a commit that adds or changes workflow files, so a
  # deploy of such a branch stops before it builds anything. A reader who is stopped there looks for the way out.
  def test_the_readme_says_a_deploy_needs_the_workflow_files_of_main
    assert_match(%r{`\.github/workflows/`}, prose)
    assert_match(/Merge `main` into the branch/, prose)
  end

  def test_the_readme_says_where_the_results_land
    assert_includes section, "InvoicesTracker-<version>-<build>.dmg"
    assert_includes section, "v<version>-<build>"
    assert_includes section, "appcast.xml"
    assert_match(/Latest release/, prose)
  end

  # GitHub would make the tag itself when the draft is published, and take a tag of that name that is there already
  # as it is, whatever commit it names. So the run makes the tag, and a tag that someone pushed meanwhile stops it.
  def test_the_readme_says_the_run_makes_the_tag_itself
    assert_match(/makes the tag `v<version>-<build>` at the built commit/, prose)
  end

  # The publish job deletes what it made, its draft by the release ID and its tag, and leaves what it cannot tell is
  # its own. Its log then says that GitHub may have made the draft or the tag, which is what the reader looks for, and
  # where to look: the Releases page for a draft and the Tags page for a tag.
  def test_the_readme_says_what_to_do_after_a_failed_deploy
    assert_match(/draft/, prose)
    assert_match(/Releases page/, prose)
    assert_match(/by its ID/, prose)
    assert_match(/Tags page/, prose)
    assert_includes section, "https://github.com/Chlup/InvoicesTracker/tags"
    assert_match(/may have made/, prose)
  end

  # The tag is touched only when the release was found to be a draft or is gone: a release that is published, or that
  # the job could not ask about, may use it. When the job cannot tell what the release is, it leaves the release and any
  # tag it made, and its log names both, so a reader who finds a draft there knows that the tag has to go too. The
  # README and the help of the publish script say so.
  def test_the_readme_and_the_help_say_when_the_tag_is_touched_and_what_is_left_when_the_release_is_unknown
    { "README" => failure_prose, "help" => publish_script_help }.each do |where, text|
      assert_match(/only if the release was a draft, or is gone/, text,
                   "the #{where} does not say when the tag is touched")
      assert_match(/cannot tell whether the release is a draft[^.]*leaves the release[^.]*names both/, text,
                   "the #{where} does not say what it leaves when it cannot tell whether the release is a draft")
    end
  end

  # When a job is cancelled GitHub gives it 10 seconds, and the cleanup of the publish script starts only when the call
  # to GitHub that is running has ended. A long upload can use up the time, and then the reader deletes the leftovers.
  def test_the_readme_says_what_a_cancelled_publish_does_and_what_can_stop_its_cleanup
    assert_match(/cancel/i, failure_prose)
    assert_match(/10 seconds/, failure_prose)
    assert_match(/upload/, failure_prose)
  end

  # GitHub answers 404 or 403, and names no reason, when it refuses the workflow's token a release of a commit that
  # changes workflow files. The log of the publish job names the rule after the step that failed, and the README does.
  def test_the_readme_says_what_a_404_or_403_in_the_log_of_the_publish_job_means
    assert_match(/404 or 403/, failure_prose)
    assert_match(%r{`\.github/workflows/`}, failure_prose)
  end

  # The help of the publish script is a third place that says what the script does, so it says the same as the README
  # and the messages of the script: the order of its calls, the release ID, the tag that the script makes itself, what
  # it deletes and what GitHub may have made all the same.
  def test_the_help_of_the_publish_script_says_what_the_script_does_and_cleans_up
    help = publish_script_help

    assert_match(/through the API/, help)
    assert_match(/release ID/, help)
    assert_match(/makes the git tag of the release at the commit the build was made from/, help)
    assert_match(/publishes the draft by its ID/, help)
    assert_match(/this run made it.*points at the built commit.*no published release/, help)
    assert_match(/may have made the draft or the tag/, help)
    assert_match(/404 or 403/, help)
    assert_includes help, ".github/workflows/"
  end

  def test_the_readme_warns_about_hand_made_releases_and_about_who_may_use_the_secrets
    assert_match(%r{Only the workflow and `Scripts/release-local\.sh` should create releases}, prose)
    assert_match(/anyone with write access/i, prose)
  end

  def test_the_readme_names_the_test_signing_of_the_runner_and_the_suites_it_leaves_out
    assert_match(/ad hoc/, prose)
    LEFT_OUT_SUITES.each { |suite| assert_includes section, "`#{suite}`" }
    assert_match(/The `dmg` lane still runs them/, prose)
  end

  # The preflight's message about a missing setting names fastlane/.env, which a runner does not have.
  def test_the_readme_says_that_on_a_runner_the_settings_come_from_the_secrets
    assert_includes section, "`fastlane/.env`"
    assert_match(/secrets of the `release` environment/, prose)
  end

  def test_agents_md_names_the_workflow_and_points_to_the_readme_section
    agents = File.read(AGENTS, encoding: "UTF-8")

    assert_includes agents, ".github/workflows/release.yml"
    assert_match(/`fastlane\/README\.md`, "Release from GitHub"/, agents)
  end

  def test_agents_md_names_the_local_release_and_who_may_publish
    agents = File.read(AGENTS, encoding: "UTF-8").gsub(/\s+/, " ")

    assert_includes agents, "`Scripts/release-local.sh`"
    assert_includes agents, "`/release-local`"
    assert_match(/`fastlane\/README\.md`, "Release from this Mac"/, agents)
    assert_match(%r{only the release workflow and `Scripts/release-local\.sh` publish releases}, agents)
  end

  def test_the_readme_has_a_section_on_releasing_from_this_mac_after_the_one_on_github
    text = File.read(README, encoding: "UTF-8")

    assert_operator text.index(/^## Release from GitHub$/), :<, text.index(/^## Release from this Mac$/).to_i
    assert_includes text[/\A.*?(?=^## )/m], "(#release-from-this-mac)"
  end

  def test_the_local_section_says_what_to_run_and_what_it_needs
    assert_includes local_section, "Scripts/release-local.sh --version"
    assert_includes local_section, "`/release-local`"
    assert_includes local_section, "`fastlane/.env`"
    assert_match(/Sparkle (private )?key[^.]*login keychain/, local_prose)
    assert_includes local_section, "`gh auth login`"
    assert_match(/`release_dmg`[^.]*merge `main`/, local_prose)
  end

  # What a deploy compares with main is what runs from the checkout.
  def test_the_local_section_names_the_release_scripts_that_a_deploy_compares_with_main
    bullet = local_section[/^- the release scripts of your checkout .*?(?=^- )/m].to_s.gsub(/\s+/, " ")

    assert_equal ["Scripts/release-local.sh", "Scripts/ci/publish-release.sh", "fastlane/lib/", "main"],
                 bullet.scan(/`([^`]+)`/).flatten
  end

  # The release's tools run without a terminal, so ssh cannot ask them for a passphrase.
  def test_the_local_section_says_to_load_a_passphrase_key_into_the_agent_first
    assert_match(/SSH `origin`[^.]*passphrase[^.]*into the agent first \(`ssh-add`\)/, local_prose)
  end

  # Only the key files beside the .env are linked into the copy that the lanes run in.
  def test_the_local_section_says_which_key_paths_work
    assert_match(/`ASC_KEY_FILEPATH`[^.]*starts with `\/` or `~`/, local_prose)
    assert_match(/any other has to name a `\.p8` file[^.]*directly in that `fastlane\/` folder/, local_prose)
  end

  def test_the_local_section_says_when_the_copy_stays_and_when_an_earlier_feed_goes
    assert_match(/removed however the run ends, unless the script itself is killed \(`kill -9`\)/, local_prose)
    assert_match(/then the next release clears it once its checks have passed/, local_prose)
    assert_match(/next deploy deletes an earlier `build\/feed\/` once its checks have passed/, local_prose)
  end

  # A kill ends the publish script before it can delete the draft and the tag, or say that it did not.
  def test_the_local_section_says_what_a_kill_during_the_publishing_may_leave
    assert_match(/killed while it publishes[^.]*draft[^.]*tag[^.]*published release[^.]*no word/, local_prose)
  end

  # Two keys, two answers: codesign may keep asking nobody, the key of the update feed must ask every time.
  def test_the_local_section_says_which_key_is_allowed_for_good_and_which_never
    assert_match(/Developer ID key[^.]*Always Allow/, local_prose)
    assert_match(/Sparkle key[^.]*Allow, never Always Allow/, local_prose)
    assert_match(/any program on the Mac[^.]*without asking/, local_prose)
  end

  # Unlike the dmg lane, a run leaves the DMG of an earlier one where it is until the new one is complete.
  def test_the_local_section_says_where_the_dmg_is_and_when_it_is_the_new_one
    assert_includes local_section, "build/InvoicesTracker-<version>-<build>.dmg"
    assert_match(/earlier DMG of the same name stays/, local_prose)
    assert_match(/only when the run named it: in its `release-local: DMG: ` line, or in the message `the update feed \
could not be made, the DMG is …`\./, local_prose)
    refute_includes local_prose, "`DMG: `", "without the prefix a line of the build reads the same"
  end

  def test_the_local_section_says_that_failed_tests_run_once_more
    assert_match(/once more/, local_prose)
    assert_includes local_section, "Tests that needed a second run:"
  end

  def test_the_local_section_names_what_differs_from_the_workflow
    assert_match(/author/, local_prose)
    assert_includes local_section, "`github-actions[bot]`"
    assert_match(/Xcode[^.]*selected on the Mac/, local_prose)
    assert_match(/Xcode 27\.1/, local_prose)
    assert_match(/screen[^.]*lock/i, local_prose)
  end

  # What the publish script does after a failure is its help's to say, and the section promises no more.
  def test_the_local_section_says_what_is_left_after_a_failed_publish
    assert_includes local_section, "GITHUB_REPOSITORY=Chlup/InvoicesTracker Scripts/ci/publish-release.sh build/feed"
    assert_match(/only if the release was a draft, or is gone/, publish_script_help)
    assert_match(/draft[^.]*tag[^.]*may be left/, local_prose)
    assert_match(/publish or deploy again, delete a draft or a tag that the failed publish left/, local_prose)
    assert_includes local_section, "[When a deploy fails](#when-a-deploy-fails)"
  end

  def test_no_command_line_of_the_local_section_ends_in_a_comment
    commands = local_section.lines.select { |line| line.start_with?("    ") }

    refute_empty commands
    assert_empty commands.grep(/\s#(\s|$)/)
  end

  private

  # The text of the README between the heading "Release from GitHub" and the next heading of its level. The files
  # are read as UTF-8 whatever the locale of the process is.
  def section
    @section ||= File.read(README, encoding: "UTF-8")[/^## Release from GitHub$.*?(?=^## |\z)/m].to_s
  end

  # The text of the README between the heading "Release from this Mac" and the next heading of its level.
  def local_section
    @local_section ||= File.read(README, encoding: "UTF-8")[/^## Release from this Mac$.*?(?=^## |\z)/m].to_s
  end

  # The local section with every run of white space made one space, for sentences that wrap.
  def local_prose
    local_section.gsub(/\s+/, " ")
  end

  # The section with each command that continues on the next line (a backslash at the end of the line) joined.
  def section_on_one_line_per_command
    section.gsub(/ \\\n\s*/, " ")
  end

  # The commands of the section as the reader pastes them: each run of lines indented by four spaces is one block.
  def command_blocks
    section.lines.slice_when { |before, after| before.start_with?("    ") != after.start_with?("    ") }
           .select { |lines| lines.first.start_with?("    ") }
           .map(&:join)
  end

  # The section with every run of white space, a line break included, made one space, for sentences that wrap.
  def prose
    section.gsub(/\s+/, " ")
  end

  # The prose of the subsection "When a deploy fails": the text between its heading and the next heading of its level.
  # Some words are in the section elsewhere (the queue "cancels" no run), so such words are looked for only here.
  def failure_prose
    section[/^### When a deploy fails$.*?(?=^### |\z)/m].to_s.gsub(/\s+/, " ")
  end

  # What `publish-release.sh --help` prints, with every run of white space made one space, for sentences that wrap.
  def publish_script_help
    stdout, stderr, status = Open3.capture3(PUBLISH_SCRIPT, "--help")

    assert status.success?, "the help of the publish script failed: #{stderr}"
    stdout.gsub(/\s+/, " ")
  end
end
