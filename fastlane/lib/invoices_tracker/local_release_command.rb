# frozen_string_literal: true

require "json"
require "open3"
require_relative "build_settings"
require_relative "deploy_preflight"
require_relative "local_release_checks"
require_relative "local_release_repository"
require_relative "local_release_request"
require_relative "local_release_run"
require_relative "log_text"
require_relative "release_naming"
require_relative "release_notes"
require_relative "supervised_command"

module InvoicesTracker
  # The program behind Scripts/release-local.sh. `check` and the suggestions
  # print one line of JSON to standard output and nothing else there; why they
  # fail goes to standard error. A release prints its own lines and those of its
  # tools. It needs only Ruby's standard library, so it runs before any gem is
  # installed.
  module LocalReleaseCommand
    # The checkout this program is part of.
    ROOT = File.expand_path("../../..", __dir__)

    # What only the lanes of a release get, and from the release itself: one
    # that the shell exports reaches no tool.
    LANE_VARIABLES = %w[SPARKLE_PRIVATE_KEY RELEASE_CHANGELOG].freeze

    module_function

    # Does what the command line `argv` asks for and gives the status to exit
    # with: 0 when it is done, 1 when the release cannot be made or git fails in
    # the checkout, and 2 for a command line that cannot be read. A release that
    # a signal stops gives 128 and the number of the signal.
    def main(argv)
      request = LocalReleaseRequest.parse(argv)
      return help if request.command == :help
      return release(request) if request.command == :release

      repository = LocalReleaseRepository.new(ROOT)
      case request.command
      when :check then check(request, repository)
      when :suggest_branches then answer(suggested_branches(repository))
      when :suggest_numbers then answer(suggested_numbers(request.branch, repository))
      end
    rescue LocalReleaseRequest::UsageError => e
      $stderr.puts e.message, "", LocalReleaseRequest::USAGE
      2
    rescue LocalReleaseRepository::GitError => e
      $stderr.puts LogText.line(e.message)
      1
    end

    # Prints the usage, which was asked for.
    def help
      puts LocalReleaseRequest::USAGE
      0
    end
    private_class_method :help

    # Prints `object` as JSON and gives `status`.
    def answer(object, status = 0)
      puts JSON.generate(object)
      status
    end
    private_class_method :answer

    # The release itself. Its tools do not get the Bundler environment that this
    # program may have been started with, as the copy has a bundle of its own,
    # and a signal that stops the release stops them, git and gh included.
    def release(request)
      # Loaded here, as nothing else needs it. Its own variables, and what the
      # shell exported, are out of the environment only inside the block.
      require "bundler"
      Bundler.with_unbundled_env do
        LANE_VARIABLES.each { |name| ENV.delete(name) }
        SupervisedCommand::Stops.watch do |stops|
          capture = lambda do |*argv, stdin_data: ""|
            SupervisedCommand.capture(argv, input: stdin_data, stops: stops)
          end
          repository = LocalReleaseRepository.new(ROOT, capture: capture)
          LocalReleaseRun.new(request, repository: repository, gh: gh_cli(capture), stops: stops).call
        end
      end
    end
    private_class_method :release

    # The read-only check: what would be built and whether it can be.
    def check(request, repository)
      result = LocalReleaseChecks.gather(request, repository: repository, gh: gh_cli)
      ready = result.problems.empty?
      numbers = { version: request.version, build: request.build }
      answer(
        {
          "ready" => ready, "problems" => result.problems, "branch" => request.branch, "commit" => result.commit,
          "subject" => result.subject, "version" => request.version, "build" => request.build,
          "skip_tests" => request.skip_tests, "deploy" => request.deploy,
          "tag" => (ReleaseNaming.tag(**numbers) if BuildSettings.typed_format_errors(**numbers).empty?),
          "changelog" => (ReleaseNotes.normalize(request.changelog) if request.changelog.valid_encoding?)
        },
        ready ? 0 : 1
      )
    end
    private_class_method :check

    # The branches to offer, and a note instead when GitHub cannot be asked.
    def suggested_branches(repository)
      notes = []
      branches = LocalReleaseChecks.asking_github(notes) { repository.recent_branches }
      { "branches" => branches.to_a, "note" => notes.first }
    end
    private_class_method :suggested_branches

    # The numbers of `branch` to offer, and whether they can be deployed: the
    # problems are those that the branch and its numbers decide. The note says
    # what could not be found out, and then they are not called deployable.
    def suggested_numbers(branch, repository)
      notes = LocalReleaseRequest.branch_errors(branch)
      commit = LocalReleaseChecks.head_of(branch, repository: repository, problems: notes) if notes.empty?
      versions = LocalReleaseChecks.numbers_of(commit, repository: repository, problems: notes) if commit
      problems = versions ? number_problems(versions, commit, notes) : []
      {
        "branch" => branch, "commit" => commit, "version" => versions&.marketing_version, "build" => versions&.build,
        "deployable" => problems.empty? && notes.empty?, "problems" => problems,
        "note" => (notes.join("; ") unless notes.empty?)
      }
    end
    private_class_method :suggested_numbers

    # What keeps the numbers `versions` of `commit` from being deployed. What
    # cannot be found out, such as the numbers of a project that sets none, or
    # anything without gh, goes to `notes`.
    def number_problems(versions, commit, notes)
      gh = gh_cli
      notes.concat(BuildSettings.errors(versions))
      notes << LocalReleaseChecks::NO_GH unless gh
      facts = LocalReleaseChecks.deploy_facts(
        version: versions.marketing_version, build: versions.build, changelog: "", commit: commit, gh: gh,
        problems: notes
      )
      DeployPreflight.branch_errors(facts)
    end
    private_class_method :number_problems

    # The gh command-line tool as GitHubReleases calls it: the arguments of one
    # call in, [stdout, stderr, success] out. Nil when it is not installed, that
    # is, not found in PATH. `capture` runs it, and takes and gives what
    # Open3.capture3 does.
    def gh_cli(capture = Open3.method(:capture3))
      folders = ENV.fetch("PATH", "").split(File::PATH_SEPARATOR)
      return unless folders.any? { |folder| File.executable?(File.join(folder, "gh")) }

      lambda do |args|
        stdout, stderr, status = capture.call("gh", *args)
        [stdout, stderr, status.success?]
      end
    end
    private_class_method :gh_cli
  end
end
