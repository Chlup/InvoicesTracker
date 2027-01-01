# frozen_string_literal: true

require "json"
require "open3"
require_relative "local_release_request"
require_relative "project_numbers"
require_relative "release"

module InvoicesTracker
  # The git repository that a local release is made from: what its remote
  # `origin` on GitHub has, what a fetched commit holds, and where the keys are.
  # It runs git and plutil, and changes nothing but the remote-tracking refs,
  # which it never prunes: no file, no branch, no tag. A question to the remote
  # that fails raises RemoteError, and git failing in the checkout itself raises
  # GitError. Both name the git command and quote nothing of its output, which
  # may hold the address of the remote with a token in it.
  class LocalReleaseRepository
    # The remote `origin` could not be asked or fetched from.
    RemoteError = Class.new(StandardError)

    # The fetch from `origin` failed, which git also does when a
    # remote-tracking ref of a deleted branch is in the way of a new one.
    FetchError = Class.new(RemoteError)

    # git failed at something that asks nobody, or could not be run at all.
    GitError = Class.new(StandardError)

    # What a release runs from the checkout itself, and not from the commit
    # that it builds: the script, the Ruby code it starts, and the script that
    # publishes. Every bundle call is made in the copy, with its Gemfile.
    RELEASE_SCRIPTS = ["Scripts/release-local.sh", "Scripts/ci/publish-release.sh", "fastlane/lib"].freeze

    # What a fetch must leave out, whatever the git configuration says, so that
    # it writes the remote-tracking refs it is asked for and nothing else. The
    # maintenance that a fetch starts by itself would pack refs and prune the
    # records of worktrees.
    FETCH = [
      "fetch", "--quiet", "--no-tags", "--no-prune", "--no-recurse-submodules", "--no-write-fetch-head",
      "--no-auto-maintenance"
    ].freeze

    # How many branches are suggested at most.
    SUGGESTED_BRANCHES = 4

    # The folder of the checkout that the release is started in.
    attr_reader :root

    # `capture` runs git and plutil, and takes and gives what Open3.capture3
    # does.
    def initialize(root, capture: Open3.method(:capture3))
      @root = root
      @capture = capture
    end

    # The commit at the head of the branch `name` on GitHub, fetched into its
    # remote-tracking ref, nil when GitHub has no such branch. Raises
    # RemoteError when the remote cannot be asked or fetched from.
    def fetch_branch(name)
      return nil unless remote_branches("refs/heads/#{name}").include?(name)

      fetch("+refs/heads/#{name}:refs/remotes/origin/#{name}")
      run("rev-parse", "--verify", "refs/remotes/origin/#{name}^{commit}").strip
    end

    # The branches to suggest: `main` first, then those with the newest commits,
    # four at most. None that GitHub no longer has, whatever refs are left here,
    # and none whose name a release would refuse. Raises RemoteError when the
    # remote cannot be asked or fetched from.
    def recent_branches
      existing = remote_branches.select { |name| LocalReleaseRequest.branch_errors(name).empty? }
      fetch
      by_date = run("for-each-ref", "--sort=-committerdate", "--format=%(refname)", "refs/remotes/origin/")
                .lines(chomp: true)
                .map { |ref| ref.delete_prefix("refs/remotes/origin/") }
      (["main"] & existing).concat((by_date & existing) - ["main"]).first(SUGGESTED_BRANCHES)
    end

    # The text of the file `path` as the commit `sha` has it, nil when it has
    # no such file.
    def file_at(sha, path)
      text, status = git("show", "#{sha}:#{path}")
      text if status.success?
    end

    # The BuildSettings::Versions of the app as the project file of the commit
    # `sha` sets them. Raises ArgumentError when there is no project file, when
    # plutil cannot read it and when it has no Release configuration of the app.
    def numbers_at(sha)
      path = "#{Release::PROJECT}/project.pbxproj"
      text = file_at(sha, path)
      raise ArgumentError, "there is no #{path}" unless text

      json, _stderr, status = @capture.call("plutil", "-convert", "json", "-o", "-", "--", "-", stdin_data: text)
      raise ArgumentError, "plutil cannot read #{path}" unless status.success?

      ProjectNumbers.read(JSON.parse(utf8(json)))
    end

    # The subject of the commit `sha`.
    def subject_of(sha)
      run("log", "-1", "--no-show-signature", "--format=%s", sha).chomp
    end

    # Whether the release scripts in the working copy are not those of the
    # commit `sha`: one of them is changed, missing or new. A file that git
    # ignores is no script.
    def scripts_differ_from?(sha)
      _output, status = git("diff", "--quiet", sha, "--", *RELEASE_SCRIPTS)
      raise GitError, "git diff failed" unless [0, 1].include?(status.exitstatus)

      status.exitstatus == 1 || !run("ls-files", "--others", "--exclude-standard", "--", *RELEASE_SCRIPTS).empty?
    end

    # The `fastlane` folder with the `.env` of the App Store Connect key: that
    # of this checkout, else that of the repository's main checkout, which a
    # worktree has no copy of. Nil when neither has the file. Only whether it
    # exists is asked: it is never opened.
    def key_folder
      [root, File.dirname(common_dir)]
        .map { |checkout| File.join(checkout, "fastlane") }
        .find { |folder| File.file?(File.join(folder, ".env")) }
    end

    # The git folder that every worktree of the repository shares, the `.git`
    # of its main checkout.
    def common_dir
      run("rev-parse", "--path-format=absolute", "--git-common-dir").chomp
    end

    private

    # The names of the branches that GitHub has, of those that the ref
    # `patterns` name, all without any. git says with status 2 that it found
    # none; any other failure means that the remote could not be asked.
    def remote_branches(*patterns)
      output, status = git("ls-remote", "--exit-code", "--heads", "origin", *patterns)
      return [] if status.exitstatus == 2
      raise RemoteError, "git ls-remote origin failed" unless status.success?

      output.lines(chomp: true).map { |line| line.split("\t", 2).last.delete_prefix("refs/heads/") }
    end

    # Fetches from `origin` what the `refspecs` name, or without any what the
    # remote is set up to fetch.
    def fetch(*refspecs)
      _output, status = git(*FETCH, "origin", *refspecs)
      raise FetchError, "git fetch origin failed" unless status.success?
    end

    # What git printed for `args`, which must succeed.
    def run(*args)
      output, status = git(*args)
      raise GitError, "git #{args.first} failed" unless status.success?

      output
    end

    # Runs git in the checkout and gives what it printed on stdout, as UTF-8
    # text, and its status.
    def git(*args)
      stdout, _stderr, status = @capture.call("git", "-C", root, *args)
      [utf8(stdout), status]
    rescue SystemCallError => e
      raise GitError, "git could not be run — #{e.message}"
    end

    # `text` labelled as the UTF-8 it is: Open3 puts the locale of the process
    # on it, which may be US-ASCII.
    def utf8(text)
      text.force_encoding(Encoding::UTF_8)
    end
  end
end
