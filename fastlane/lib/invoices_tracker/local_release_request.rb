# frozen_string_literal: true

require_relative "build_settings"
require_relative "log_text"

module InvoicesTracker
  # The command line of a local release, read into what is asked for: the
  # release itself, its read-only check, or one of the suggestions made before
  # anything is typed. It takes what the release workflow takes, and holds the
  # typed values to the rules of that workflow. No I/O.
  module LocalReleaseRequest
    # A command line that cannot be read: the message says what is wrong in it.
    UsageError = Class.new(StandardError)

    # What is asked for:
    # - `command`: `:release`, `:check`, `:suggest_branches`, `:suggest_numbers`
    #   or `:help`.
    # - `branch`, `version`, `build`: the typed values, trimmed. The branch is
    #   `main` unless typed, the numbers are empty.
    # - `changelog`: the release notes exactly as typed, empty unless typed.
    # - `skip_tests`, `deploy`: whether the flag was given.
    # - `commit`: the commit of the branch that the person confirmed, nil when
    #   none is named. Bytes of it that are no UTF-8 become U+FFFD.
    Request = Struct.new(
      :command, :branch, :version, :build, :changelog, :skip_tests, :deploy, :commit,
      keyword_init: true
    )

    # The first word of a command line that names something else than the
    # release itself.
    COMMANDS = {
      "check" => :check, "suggest-branches" => :suggest_branches, "suggest-numbers" => :suggest_numbers
    }.freeze

    # The options that are followed by a value, and the field each one fills.
    VALUE_OPTIONS = {
      "--branch" => :branch, "--version" => :version, "--build" => :build, "--changelog" => :changelog,
      "--commit" => :commit
    }.freeze

    # The options that stand alone, and the field each one sets.
    FLAGS = { "--skip-tests" => :skip_tests, "--deploy" => :deploy }.freeze

    # The options that ask for the usage.
    HELP_FLAGS = ["--help", "-h"].freeze

    # Every option there is. None of them is taken for the value of another one.
    OPTIONS = (VALUE_OPTIONS.keys + FLAGS.keys + HELP_FLAGS).freeze

    # The options each command takes, apart from those that ask for the usage.
    OPTIONS_OF = {
      release: VALUE_OPTIONS.keys + FLAGS.keys,
      check: VALUE_OPTIONS.keys + FLAGS.keys,
      suggest_branches: [],
      suggest_numbers: ["--branch"]
    }.freeze

    # The rule of the release workflow for a branch: letters, digits and . _ -
    # /, not starting with `-`. It refuses `..` as well.
    BRANCH_FORMAT = %r{\A[A-Za-z0-9._/][A-Za-z0-9._/-]*\z}

    # A commit named in full, as git prints it.
    COMMIT_FORMAT = /\A[0-9a-f]{40}\z/

    # The problem of release notes whose bytes are no UTF-8, as those of a file
    # in an older encoding are.
    CHANGELOG_NOT_UTF8 = "the changelog is not UTF-8 text — save the notes as UTF-8 and pass them again"

    # The help text of Scripts/release-local.sh.
    USAGE = <<~TEXT
      Usage: Scripts/release-local.sh --version X --build N [--branch B] [--changelog TEXT] [--skip-tests] [--deploy]
                                      [--commit SHA]
             Scripts/release-local.sh check <the options of the release>
             Scripts/release-local.sh suggest-branches
             Scripts/release-local.sh suggest-numbers --branch B
             Scripts/release-local.sh --help | -h

      A release made from this Mac, with the inputs of the GitHub release workflow.
        --version X       the marketing version, X.Y or X.Y.Z; it must be the branch's
        --build N         the build number; it must be the branch's
        --branch B        the branch on GitHub to build, main unless given
        --changelog TEXT  the release notes, needed with --deploy; a typed \\n is a line break
        --skip-tests      leave out the unit tests
        --deploy          also publish the release and the update feed
        --commit SHA      the commit that was confirmed: refused when the branch has moved since

      check             says whether the release could be made, as JSON, and changes nothing
      suggest-branches  the branches to offer, as JSON
      suggest-numbers   the version and build of a branch, and whether they can be deployed, as JSON
    TEXT

    module_function

    # The Request of the command line `argv`. The first word may name a
    # subcommand; every other argument is an option, or the value that follows
    # one. A value is taken as it is, even when it starts with a dash, as
    # release notes in Markdown do, unless it is the name of an option. Raises
    # UsageError for an argument that the command does not take, an option
    # without its value and an option given twice.
    def parse(argv)
      arguments = argv.map { |argument| argument.dup.force_encoding(Encoding::UTF_8) }
      command = COMMANDS.key?(arguments.first) ? COMMANDS.fetch(arguments.shift) : :release
      values = {}
      until arguments.empty?
        option = arguments.shift
        return request(:help, {}) if HELP_FLAGS.include?(option)

        unless OPTIONS_OF.fetch(command).include?(option)
          raise UsageError, "unknown argument: #{LogText.line(option)}"
        end

        name = FLAGS[option] || VALUE_OPTIONS.fetch(option)
        raise UsageError, "#{option} is given twice" if values.key?(name)

        values[name] = FLAGS.key?(option) || value_of(option, arguments)
      end
      request(command, values)
    end

    # The problems with the typed values of `request` that show without asking
    # anyone, all of them: the branch, the version, the build, the release notes
    # and the commit.
    def format_errors(request)
      found = branch_errors(request.branch)
      found.concat(BuildSettings.typed_format_errors(version: request.version, build: request.build))
      found << CHANGELOG_NOT_UTF8 unless request.changelog.valid_encoding?
      if request.commit && !COMMIT_FORMAT.match?(request.commit)
        found << "the commit '#{request.commit}' is not a full hash of 40 lower-case hex digits"
      end
      found
    end

    # The problem with `branch` as the name of a branch, if it is not one that
    # the release workflow takes. It goes to git and into addresses of GitHub,
    # so nothing is asked about a name that is refused here.
    def branch_errors(branch)
      return [] if BRANCH_FORMAT.match?(branch) && !branch.include?("..")

      ["the typed branch '#{branch}' is not a branch name of letters, digits, '.', '_', '-' and '/' only, " \
       "not starting with '-' and without '..'"]
    end

    # The value of `option`, taken from the front of `arguments`.
    def value_of(option, arguments)
      raise UsageError, "#{option} needs a value" if arguments.empty? || OPTIONS.include?(arguments.first)

      arguments.shift
    end
    private_class_method :value_of

    # The Request of `command` with the `values` that were given, and the
    # defaults for the others.
    def request(command, values)
      Request.new(
        command: command,
        branch: trimmed(values.fetch(:branch, "main")),
        version: trimmed(values.fetch(:version, "")),
        build: trimmed(values.fetch(:build, "")),
        changelog: values.fetch(:changelog, ""),
        skip_tests: values.fetch(:skip_tests, false),
        deploy: values.fetch(:deploy, false),
        commit: values[:commit]&.scrub
      )
    end
    private_class_method :request

    # `value` without the white space around it, as the release workflow trims
    # what is typed. Bytes that are no UTF-8 become U+FFFD, which no rule takes.
    def trimmed(value)
      value.scrub.strip
    end
    private_class_method :trimmed
  end
end
