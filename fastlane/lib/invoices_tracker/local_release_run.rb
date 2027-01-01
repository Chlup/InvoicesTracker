# frozen_string_literal: true

require "fileutils"
require_relative "local_release_checks"
require_relative "local_release_repository"
require_relative "log_text"
require_relative "paths"
require_relative "release"
require_relative "sparkle"
require_relative "supervised_command"

module InvoicesTracker
  # A release made from this Mac, from the lock to the hand-over to the script
  # that publishes it. It builds the head of the branch on GitHub in a copy, a
  # git worktree of its own under `build/`, so that the checkout, its branch and
  # what is not committed there stay as they are. However the run ends, the copy
  # is removed, unless this process itself is killed: then the next run clears it.
  #
  # Every line of its own goes to `out` and starts with PREFIX. Every tool runs
  # through SupervisedCommand with `stops`, so a signal that asks the run to stop
  # ends the tool, and then the run as after a failure.
  class LocalReleaseRun
    # Something that the run cannot go on after. The message is for the person.
    Failure = Class.new(StandardError)

    # How every line starts that the run itself prints.
    PREFIX = "release-local: "

    # The folder of the run in the checkout: the copy, and the DMG until all of
    # it is there. Nothing else uses it, so it goes as a whole.
    WORK_DIR = "build/release-local"

    # The copy that the branch is built in.
    COPY = File.join(WORK_DIR, "copy")

    # Where the lane leaves the update feed in the copy, and where the publish
    # script finds it in the checkout.
    FEED = "build/feed"

    # The script that publishes the feed.
    PUBLISH_SCRIPT = "Scripts/ci/publish-release.sh"

    # How the key that signs the update feed is read from the keychain, where
    # Sparkle's own tool put it. It is printed to a pipe.
    READ_KEY = [
      "security", "find-generic-password", "-s", "https://sparkle-project.org", "-a", "InvoicesTracker", "-w"
    ].freeze

    # What Bundler and fastlane get in the copy, as in the release workflow: a
    # lockfile that stays as it is, more time for xcodebuild's settings than the
    # 3 seconds of fastlane, and the UTF-8 locale that fastlane needs.
    ENVIRONMENT = {
      "BUNDLE_FROZEN" => "true", "FASTLANE_XCODEBUILD_SETTINGS_TIMEOUT" => "60",
      "LANG" => "en_US.UTF-8", "LC_ALL" => "en_US.UTF-8"
    }.freeze

    # `request` is the LocalReleaseRequest::Request, `repository` the
    # LocalReleaseRepository, `gh` the callable that GitHubReleases takes, nil
    # without gh, and `stops` the SupervisedCommand::Stops that watches for the
    # signals.
    def initialize(request, repository:, gh:, stops:, out: $stdout)
      @request = request
      @repository = repository
      @gh = gh
      @stops = stops
      @out = out
      # The tools write to the same output, and the order must stay the real one.
      @out.sync = true
    end

    # Makes the release and gives the status to exit with: 0 when it is done, 1
    # when it failed, and 128 and the number of the signal that stopped it. A
    # deploy does not come back: the publish script takes the place of this
    # process.
    def call
      make
    rescue SupervisedCommand::Stopped => e
      stopped(e)
    rescue Failure, LocalReleaseRepository::GitError, SystemCallError => e
      say e.message
      # A signal may have come after the failure, while the copy was removed.
      @stops.signal ? stopped(SupervisedCommand::Stopped.new(@stops.signal)) : 1
    end

    private

    # Says that a signal stopped the run, and gives the status for that.
    def stopped(stop)
      say "#{stop.message}#{', nothing was published' if @request.deploy}"
      stop.exit_status
    end

    # The steps of a release, in their order.
    def make
      take_lock
      keep_awake
      checked = check
      commit = checked.commit
      sparkle_key = read_sparkle_key if @request.deploy
      in_a_copy_of(commit) do
        link_key_files
        install_gems
        build(sparkle_key)
        take_out_dmg
        make_feed(sparkle_key) if @request.deploy
      end
      @stops.check!
      say "commit: #{commit}"
      say "release: #{release_name}"
      say "DMG: #{dmg_in(root)}"
      @request.deploy ? publish(checked.main) : 0
    end

    # Takes the lock that all worktrees of the repository share. The kernel
    # frees it when this process ends, however it ends. Ruby closes the file in
    # every program that it starts, so none of them can keep the lock.
    def take_lock
      @lock = File.open(File.join(@repository.common_dir, "release-local.lock"), File::RDWR | File::CREAT, 0o644)
      step "making sure that no other local release is running"
      raise Failure, "another local release is running" unless @lock.flock(File::LOCK_EX | File::LOCK_NB)
    end

    # Keeps the Mac from sleeping for as long as this process lives, which the
    # publish script goes on with. caffeinate ends by itself then, so it is the
    # one tool that nothing waits for, and no Ctrl-C reaches its group.
    def keep_awake
      step "keeping the Mac awake"
      Process.detach(
        spawn("caffeinate", "-dis", "-w", Process.pid.to_s,
              in: File::NULL, out: File::NULL, err: File::NULL, pgroup: true)
      )
    end

    # The LocalReleaseChecks::Result, once all the checks have passed.
    def check
      step "checking #{release_name} of #{@request.branch}"
      result = LocalReleaseChecks.gather(@request, repository: @repository, gh: @gh)
      return result if result.problems.empty?

      say "the release cannot be made:"
      result.problems.each { |problem| say "  • #{problem}" }
      raise Failure, "nothing was built"
    end

    # The key that signs the update feed. What `security` printed is quoted
    # nowhere, and neither is a text that is no key.
    def read_sparkle_key
      step "reading the Sparkle key from the keychain — if macOS asks for it, choose Allow, not Always Allow"
      output, _stderr, status = SupervisedCommand.capture(READ_KEY, stops: @stops)
      raise Failure, "the Sparkle key could not be read from the keychain" unless status.success?

      key = output.strip
      Sparkle.public_key_for(key)
      key
    rescue ArgumentError
      raise Failure, "what the keychain holds as the Sparkle key is not in the form of one"
    end

    # Makes the copy, with `commit` checked out on no branch, and yields. The
    # copy is gone afterwards, whatever happened. No hook of the checkout runs.
    def in_a_copy_of(commit)
      step "making a copy of #{@request.branch} at #{commit[0, 7]} in #{COPY}"
      remove_copy
      FileUtils.rm_rf(path(FEED)) if @request.deploy
      git = ["git", "-C", root, "-c", "core.hooksPath=/dev/null"]
      run!([*git, "worktree", "add", "--quiet", "--detach", copy, commit], "git worktree add failed")
      yield
    ensure
      say "removing the copy"
      remove_copy
      say "#{path(WORK_DIR)} could not be removed — delete it" if File.exist?(path(WORK_DIR))
    end

    # Removes the copy, and git's record of it, also when a killed run left
    # either. Forced twice, git also removes a copy that is locked, as one is
    # while git makes it. git looks the record up by the path, which takes the
    # folder around the copy. No signal cuts this short. git and FileUtils both
    # delete a link to a key file and never what it leads to.
    def remove_copy
      FileUtils.mkdir_p(path(WORK_DIR))
      SupervisedCommand.capture(
        ["git", "-C", root, "worktree", "remove", "--force", "--force", copy], stops: SupervisedCommand::Stops.new
      )
    rescue SystemCallError
      nil # The folder can go without git, and the next run asks git again.
    ensure
      FileUtils.rm_rf(path(WORK_DIR))
    end

    # Links the settings of the App Store Connect key and the key files next to
    # them into the copy. They are never read or copied here.
    def link_key_files
      step "linking the key files into the copy"
      folder = @repository.key_folder
      raise Failure, LocalReleaseChecks::NO_KEY_FILE unless folder

      Dir.children(folder).select { |name| name == ".env" || name.end_with?(".p8") }.each do |name|
        File.symlink(File.join(folder, name), File.join(copy, "fastlane", name))
      end
    end

    # Installs the gems of the copy unless they are there.
    def install_gems
      step "checking the gems"
      return if run(["bundle", "check"], env: ENVIRONMENT, chdir: copy).success?

      step "installing the gems"
      run!(["bundle", "install"], "the gems could not be installed", env: ENVIRONMENT, chdir: copy)
    end

    # Runs the lane that makes the DMG.
    def build(sparkle_key)
      step "building #{release_name}, which takes a while"
      lane("release_dmg", sparkle_key, "the build failed", deploy: @request.deploy, skip_tests: @request.skip_tests)
    end

    # Copies the DMG to its place in the checkout, where it appears only once
    # all of it is there.
    def take_out_dmg
      step "copying the DMG to build/"
      made = dmg_in(copy)
      raise Failure, "the build made no DMG" unless File.exist?(made)

      partial = File.join(path(WORK_DIR), File.basename(made))
      FileUtils.cp(made, partial)
      @stops.check!
      File.rename(partial, dmg_in(root))
    end

    # Runs the lane that makes the update feed, and moves it to its place in the
    # checkout, all of it at once.
    def make_feed(sparkle_key)
      step "making the update feed"
      lane("sparkle_feed", sparkle_key, "the update feed could not be made, the DMG is #{dmg_in(root)}")
      made = File.join(copy, FEED)
      raise Failure, "the lane made no update feed" unless File.directory?(made)

      File.rename(made, path(FEED))
    end

    # Turns this process into the publish script, which so gets the signals
    # itself, and keeps the lock open in it. The script is the checkout's, where
    # the person may have gone on working or have switched branches during the
    # build: it does not run unless the release scripts are still those of
    # `main`, the commit that the checks compared them with, and git can tell.
    def publish(main)
      step "comparing the release scripts of the checkout with those of main once more"
      again = "GITHUB_REPOSITORY=#{Release::REPOSITORY} #{PUBLISH_SCRIPT} #{FEED}"
      if @repository.scripts_differ_from?(main)
        return not_published("the release scripts of the checkout changed during the build, nothing was published",
                             "once they are those of main again, publish it with: #{again}")
      end

      say "If only the publishing fails, repeat it with: #{again}"
      say "publishing #{release_name}"
      @stops.release!
      script = path(PUBLISH_SCRIPT)
      exec({ "GITHUB_REPOSITORY" => Release::REPOSITORY }, [script, script], FEED, chdir: root, @lock => @lock)
    rescue LocalReleaseRepository::GitError => e
      not_published("#{e.message}, so the release scripts could not be compared and nothing was published",
                    "if they are still those of main, publish it with: #{again}")
    end

    # Says why a finished release is not published, and how the person can do it,
    # and gives the status for that, unless a signal asked the run to stop.
    def not_published(reason, remedy)
      say reason
      say remedy
      @stops.check!
      1
    end

    # Runs the fastlane lane `name` in the copy with the version, the build and
    # `options`. The release notes, and the key of a deploy, reach it through
    # the environment alone.
    def lane(name, sparkle_key, failure, **options)
      options = { version: @request.version, build: @request.build, **options }
      env = ENVIRONMENT.merge("RELEASE_CHANGELOG" => @request.changelog)
      env["SPARKLE_PRIVATE_KEY"] = sparkle_key if sparkle_key
      argv = ["bundle", "exec", "fastlane", name, *options.map { |option, value| "#{option}:#{value}" }]
      run!(argv, failure, env: env, chdir: copy)
    end

    # Runs a tool and gives its status.
    def run(argv, env: {}, chdir: root)
      SupervisedCommand.run(argv, env: env, chdir: chdir, stops: @stops)
    end

    # Runs a tool that must succeed, else the run ends with `failure`.
    def run!(argv, failure, **options)
      raise Failure, failure unless run(argv, **options).success?
    end

    # Says what comes next, unless a signal asked the run to stop.
    def step(text)
      @stops.check!
      say text
    end

    # Prints a line. An output that is gone, as that of a closed terminal is,
    # must not keep the copy from being removed.
    def say(text)
      @out.puts "#{PREFIX}#{LogText.line(text)}"
    rescue SystemCallError, IOError
      nil
    end

    # The version and the build as they read in a line.
    def release_name
      "#{@request.version} (#{@request.build})"
    end

    # The checkout that the release is started in.
    def root
      @repository.root
    end

    # The absolute path of `relative` in the checkout.
    def path(relative)
      File.join(root, relative)
    end

    # The absolute path of the copy.
    def copy
      path(COPY)
    end

    # Where the DMG of this release is in `checkout`.
    def dmg_in(checkout)
      Paths.resolve(repo_root: checkout, version: @request.version, build: @request.build)[:final_dmg]
    end
  end
end
