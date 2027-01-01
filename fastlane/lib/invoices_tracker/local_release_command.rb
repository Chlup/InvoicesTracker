# frozen_string_literal: true

require "json"
require "open3"
require_relative "build_settings"
require_relative "deploy_preflight"
require_relative "local_release_checks"
require_relative "local_release_repository"
require_relative "local_release_request"
require_relative "log_text"
require_relative "release_naming"
require_relative "release_notes"

module InvoicesTracker
  # The program behind Scripts/release-local.sh. What is for a program goes to
  # standard output as one line of JSON, which is all that `check` and the
  # suggestions print; what is for a person goes to standard error. It needs
  # only Ruby's standard library, so it runs before any gem is installed.
  module LocalReleaseCommand
    # The checkout this program is part of.
    ROOT = File.expand_path("../../..", __dir__)

    module_function

    # Does what the command line `argv` asks for and gives the status to exit
    # with: 0 when it is done, 1 when the release cannot be made or git fails in
    # the checkout, and 2 for a command line that cannot be read.
    def main(argv)
      request = LocalReleaseRequest.parse(argv)
      return help if request.command == :help

      repository = LocalReleaseRepository.new(ROOT)
      case request.command
      when :check then check(request, repository)
      when :suggest_branches then answer(suggested_branches(repository))
      when :suggest_numbers then answer(suggested_numbers(request.branch, repository))
      else release(request, repository)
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

    # The release itself, which cannot be run yet: it says what stands in its
    # way and fails.
    def release(request, repository)
      result = LocalReleaseChecks.gather(request, repository: repository, gh: gh_cli)
      result.problems.each { |problem| $stderr.puts "  • #{LogText.line(problem)}" }
      $stderr.puts "a release from this Mac is not available yet"
      1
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
          "changelog" => ReleaseNotes.normalize(request.changelog)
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
    # is, not found in PATH.
    def gh_cli
      folders = ENV.fetch("PATH", "").split(File::PATH_SEPARATOR)
      return unless folders.any? { |folder| File.executable?(File.join(folder, "gh")) }

      lambda do |args|
        stdout, stderr, status = Open3.capture3("gh", *args)
        [stdout, stderr, status.success?]
      end
    end
    private_class_method :gh_cli
  end
end
