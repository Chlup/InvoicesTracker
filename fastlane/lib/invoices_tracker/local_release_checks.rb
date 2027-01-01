# frozen_string_literal: true

require_relative "build_settings"
require_relative "deploy_preflight"
require_relative "github_releases"
require_relative "local_release_repository"
require_relative "local_release_request"
require_relative "release"
require_relative "release_naming"

module InvoicesTracker
  # Everything that can be known about a local release before it is built: the
  # typed values, the key folder, the branch on GitHub and its numbers, and for
  # a deploy what DeployPreflight and GitHub say. All problems are gathered at
  # once, and one that hides a fact leaves out the checks that need it. It
  # changes nothing and reads no keychain. The repository (a
  # LocalReleaseRepository) and `gh`, the callable that GitHubReleases takes,
  # nil when gh is not installed, are passed in.
  module LocalReleaseChecks
    # What the check found:
    # - `problems`: why the release cannot be made, one sentence each, empty
    #   when it can.
    # - `commit`: the head of the branch on GitHub, nil when it could not be
    #   had.
    # - `subject`: the subject of that commit.
    # - `main`: the head of main on GitHub, which the release scripts of this
    #   checkout were compared with. Nil without a deploy, and when it could not
    #   be had.
    Result = Struct.new(:problems, :commit, :subject, :main, keyword_init: true)

    # The workflow file of the release on GitHub, of which no run may be going
    # while a Mac deploys.
    WORKFLOW = "release.yml"

    # A line of a Fastfile that defines the lane a local release builds with.
    LANE = /^\s*lane :release_dmg\b/

    # The problem of a checkout and a main checkout without the key's settings.
    NO_KEY_FILE = "fastlane/.env is missing — copy fastlane/.env.example and fill it in"

    # The problem of a Mac without gh.
    NO_GH = "gh is not installed — brew install gh"

    # What to look at when git gets no answer from origin.
    CHECK_ORIGIN = "check the network and git's access to origin"

    # The same, when the fetch fails: origin has mostly just answered then, and a
    # ref that is left here of a deleted branch is the usual reason, as one of
    # `topic` is for a branch `topic/new`.
    PRUNE_OR_CHECK_ORIGIN =
      "run git remote prune origin, as the ref of a deleted branch may be in the way, or #{CHECK_ORIGIN}"

    # The problem of an account that cannot publish a release.
    MAY_NOT_WRITE = "gh is signed in to an account that may not write to #{Release::REPOSITORY}"

    # The problem of a checkout whose own scripts would deploy another way than
    # those of main do.
    STALE_SCRIPTS = "the release scripts of this checkout are not those of main — update the checkout"

    module_function

    # The Result for `request`. The problems are those of the formats, the key
    # folder, the branch and its numbers, and, for a deploy only, those of a
    # deploy and of the release scripts of this checkout, which must be those of
    # main, in that order. Only a deploy asks gh anything.
    def gather(request, repository:, gh:)
      problems = LocalReleaseRequest.format_errors(request)
      problems << NO_KEY_FILE unless repository.key_folder
      commit = if LocalReleaseRequest.branch_errors(request.branch).empty?
                 head_of(request.branch, repository: repository, problems: problems)
               end
      problems.concat(branch_problems(request, commit, repository)) if commit
      if request.deploy
        problems.concat(deploy_problems(request, commit, gh))
        main = head_of("main", repository: repository, problems: problems)
        problems << STALE_SCRIPTS if main && repository.scripts_differ_from?(main)
      end
      Result.new(problems: problems.uniq, commit: commit, subject: commit && repository.subject_of(commit), main: main)
    end

    # The commit at the head of `branch` on GitHub. Nil when GitHub has no such
    # branch or cannot be asked, which adds the problem that says so to
    # `problems`.
    def head_of(branch, repository:, problems:)
      asking_github(problems) do
        commit = repository.fetch_branch(branch)
        problems << "there is no branch #{branch} on GitHub" unless commit
        commit
      end
    end

    # The answer of a question to GitHub, through git or gh. One that fails adds
    # a problem to `problems` and gives nil; the message names the call, quotes
    # nothing of what it printed, and says what to look at: git may reach origin
    # over SSH, where signing in with gh changes nothing. git failing in the
    # checkout itself is no question to GitHub, and is not caught here.
    def asking_github(problems)
      yield
    rescue LocalReleaseRepository::FetchError => e
      not_asked(problems, e, PRUNE_OR_CHECK_ORIGIN)
    rescue LocalReleaseRepository::RemoteError => e
      not_asked(problems, e, CHECK_ORIGIN)
    rescue RuntimeError, SystemCallError => e
      not_asked(problems, e, "sign in with gh auth login")
    end

    # Adds to `problems` that the question which failed with `error` got no
    # answer, and what to do about it. Gives nil, the answer there is none of.
    def not_asked(problems, error, advice)
      problems << "GitHub could not be asked — #{error.message}; #{advice}"
      nil
    end
    private_class_method :not_asked

    # The BuildSettings::Versions of the app at `commit`, nil when they cannot
    # be read, which adds the problem that says why to `problems`.
    def numbers_of(commit, repository:, problems:)
      repository.numbers_at(commit)
    rescue ArgumentError => e
      problems << "cannot read the version from the branch's project: #{e.message}"
      nil
    end

    # The DeployPreflight::Facts that `release_errors` and `branch_errors` read:
    # the typed values, whether the tag is new, the Latest release and the
    # workflow files that `commit` adds or changes. The tag goes into the
    # address of a question, so it is asked about only when both numbers are
    # well formed. Without a commit nothing is asked about its workflow files,
    # and without `gh` nothing is asked at all. A question that fails adds a
    # problem to `problems`.
    def deploy_facts(version:, build:, changelog:, commit:, gh:, problems:)
      facts = DeployPreflight::Facts.new(version: version, build: build, changelog: changelog)
      return facts unless gh

      repository = Release::REPOSITORY
      if BuildSettings.typed_format_errors(version: version, build: build).empty?
        tag = ReleaseNaming.tag(version: version, build: build)
        facts.tag_exists = asking_github(problems) do
          GitHubReleases.tag_exists?(repository: repository, tag: tag, gh: gh)
        end
      end
      facts.latest_release = asking_github(problems) { GitHubReleases.latest(repository: repository, gh: gh) }
      if commit
        facts.workflow_changes = asking_github(problems) do
          GitHubReleases.workflow_changes(repository: repository, commit: commit, gh: gh)
        end
      end
      facts
    end

    # The problems that the branch at `commit` has: it moved since the commit
    # that was confirmed, it lacks the lane, or its numbers are not the typed
    # ones. A confirmed commit that is not in its format is not compared. A
    # typed number that is not in its format is said here in the same words as
    # by the formats, and `gather` keeps one of the two.
    def branch_problems(request, commit, repository)
      found = []
      confirmed = request.commit
      if confirmed && LocalReleaseRequest::COMMIT_FORMAT.match?(confirmed) && confirmed != commit
        found << "the branch #{request.branch} moved since it was confirmed: it was at #{confirmed[0, 7]}, " \
                 "now it is at #{commit[0, 7]}"
      end
      unless repository.file_at(commit, "fastlane/Fastfile").to_s.match?(LANE)
        found << "the branch #{request.branch} has no release_dmg lane — merge main into it"
      end

      versions = numbers_of(commit, repository: repository, problems: found)
      return found unless versions

      found + BuildSettings.mismatch_errors(versions, version: request.version, build: request.build)
    end
    private_class_method :branch_problems

    # The problems of a deploy apart from the release scripts: gh, those of
    # DeployPreflight.release_errors, the account, and the runs of the release
    # workflow that are not over. Release notes that are no UTF-8 are a problem
    # of the formats: scrubbed, they can be read here, and do not count as empty.
    def deploy_problems(request, commit, gh)
      problems = gh ? [] : [NO_GH]
      facts = deploy_facts(
        version: request.version, build: request.build, changelog: request.changelog.scrub, commit: commit, gh: gh,
        problems: problems
      )
      problems.concat(DeployPreflight.release_errors(facts))
      add_github_account_problems(gh, problems) if gh
      problems
    end
    private_class_method :deploy_problems

    # Adds to `problems` what only a deploy from a Mac has to ask: whether the
    # account that gh is signed in to may write, and whether a run of the
    # release workflow is going, which could publish at the same time.
    def add_github_account_problems(gh, problems)
      repository = Release::REPOSITORY
      may_write = asking_github(problems) { GitHubReleases.may_write?(repository: repository, gh: gh) }
      problems << MAY_NOT_WRITE if may_write == false

      runs = asking_github(problems) do
        GitHubReleases.unfinished_runs(repository: repository, workflow: WORKFLOW, gh: gh)
      end
      runs.to_a.each do |run|
        problems << "the GitHub workflow is still running: #{run['title']} (#{run['url']}) — wait for it or cancel it"
      end
    end
    private_class_method :add_github_account_problems
  end
end
