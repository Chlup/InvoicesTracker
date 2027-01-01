# frozen_string_literal: true

require "minitest/autorun"
require "open3"
require "pty"
require "rbconfig"
require "shellwords"
require "tmpdir"
require "invoices_tracker/supervised_command"
require "process_helper"

# Runs real processes. What a stop does is seen from outside: a second Ruby runs the command, and the test sends that
# Ruby the signal.
class InvoicesTrackerSupervisedCommandTest < Minitest::Test
  include InvoicesTrackerProcessHelper

  SupervisedCommand = InvoicesTracker::SupervisedCommand
  LIB = File.expand_path("../lib", __dir__)
  RUBY = [RbConfig.ruby, "--disable-gems"].freeze

  # Runs the command it is given, which a stop gives half a second, and says how that ended. With BESIDE it first starts
  # a job of its own, as a release starts caffeinate.
  RUNNER = <<~'RUBY'
    spawn(*ENV["BESIDE"].split, pgroup: true) if ENV["BESIDE"]
    begin
      status = InvoicesTracker::SupervisedCommand.run(ARGV, patience: 0.5)
      puts "ended with #{status.exitstatus}"
    rescue InvoicesTracker::SupervisedCommand::Stopped => e
      puts "stopped by #{e.signal}, #{e.exit_status}"
    end
  RUBY

  # A command with two processes of its own: one in its group, and one in another session that ignores the signals, as
  # a build that fastlane starts through a pseudo terminal could. It writes its process IDs once all three are there,
  # and says when TERM reaches it.
  FAMILY = <<~'RUBY'
    $stdout.sync = true
    here, away = IO.pipe
    near = fork { sleep }
    far = fork do
      Process.setsid
      %w[HUP INT TERM].each { |name| trap(name, "IGNORE") }
      away.puts "ready"
      sleep
    end
    here.gets
    trap("TERM") do
      puts "the command got TERM"
      exit!(0)
    end
    File.write("#{ARGV.first}.new", [$$, near, far].join(" "))
    File.rename("#{ARGV.first}.new", ARGV.first)
    sleep
  RUBY

  # A command that ignores every signal it can.
  STUBBORN = <<~'RUBY'
    %w[HUP INT TERM].each { |name| trap(name, "IGNORE") }
    File.write("#{ARGV.first}.new", $$.to_s)
    File.rename("#{ARGV.first}.new", ARGV.first)
    sleep
  RUBY

  # A command with the shape of fastlane with its xcodebuild: a builder on a pseudo terminal, so in another session,
  # which keeps starting jobs in groups of their own, and which the end of the terminal ends. The command itself needs a
  # moment to end, and jobs start until then. JOB is the command line of a job.
  BUILDER = <<~'RUBY'
    require "pty"
    PTY.spawn(RbConfig.ruby, "--disable-gems", "-e", <<~'JOBS')
      loop do
        spawn(*ENV.fetch("JOB").split, pgroup: true)
        sleep 0.03
      end
    JOBS
    trap("TERM") do
      sleep 0.3
      exit!(0)
    end
    File.write(ARGV.first, $$.to_s)
    sleep
  RUBY

  # A command that starts a job in a group of its own only when TERM comes, and ends at once.
  LATE_JOB = <<~'RUBY'
    trap("TERM") do
      spawn(*ENV.fetch("JOB").split, pgroup: true)
      exit!(0)
    end
    File.write(ARGV.first, $$.to_s)
    sleep
  RUBY

  # A command that starts a helper in a session of its own only when TERM comes. The helper starts a job in a group of
  # its own and ends before the command does.
  LATE_SESSION = <<~'RUBY'
    trap("TERM") do
      fork do
        Process.setsid
        spawn(*ENV.fetch("JOB").split, pgroup: true)
        sleep 0.25
        exit!(0)
      end
      sleep 0.35
      exit!(0)
    end
    File.write(ARGV.first, $$.to_s)
    sleep
  RUBY

  # A command that starts a helper in a group of its own when TERM comes, and ends at once. The helper lives for as many
  # seconds as the second argument says, starts a job in a group of its own and ends. It may then be listed and be gone
  # before it is asked for its session, when nothing else of the command runs.
  SHORT_HELPER = <<~'RUBY'
    trap("TERM") do
      fork do
        Process.setpgid(0, 0)
        sleep ARGV.last.to_f
        spawn(*ENV.fetch("JOB").split, pgroup: true)
        exit!(0)
      end
      exit!(0)
    end
    File.write(ARGV.first, $$.to_s)
    sleep
  RUBY

  # How often the command with the short helper is stopped, and how many of them at the same time.
  SHORT_HELPER_RUNS = 48
  AT_THE_SAME_TIME = 6

  def test_it_gives_the_status_of_the_command
    Dir.mktmpdir do |dir|
      status = SupervisedCommand.run(
        ["/bin/sh", "-c", 'printf "%s" "$WORD" > here; exit 7'], env: { "WORD" => "žluť" }, chdir: dir
      )

      assert_equal 7, status.exitstatus
      assert_equal "žluť", File.read(File.join(dir, "here"), encoding: "UTF-8")
      assert SupervisedCommand.run(["true"]).success?
    end
  end

  def test_a_command_that_is_not_there_raises
    error = assert_raises(Errno::ENOENT) { SupervisedCommand.run(["no-such-tool"]) }

    assert_equal "No such file or directory - no-such-tool", error.message
  end

  def test_the_output_can_be_captured_and_an_input_given
    stdout, stderr, status = SupervisedCommand.capture(["/bin/sh", "-c", "cat; echo no >&2; exit 3"], input: "yes\n")

    assert_equal ["yes\n", "no\n", 3], [stdout, stderr, status.exitstatus]
  end

  def test_the_signal_handlers_of_the_caller_are_put_back
    previous = trap("TERM", "IGNORE")
    SupervisedCommand.run(["true"])

    assert_equal "IGNORE", trap("TERM", "IGNORE")
  ensure
    trap("TERM", previous)
  end

  # Else a signal that comes right before another program takes over would be noted, and lost with this one.
  def test_after_a_release_a_signal_does_what_it_does_by_default
    program = <<~RUBY
      InvoicesTracker::SupervisedCommand::Stops.watch do |stops|
        stops.release!
        Process.kill("TERM", Process.pid)
        sleep #{TIME_LIMIT}
      end
    RUBY
    pid = spawn(*RUBY, "-I#{LIB}", "-rinvoices_tracker/supervised_command", "-e", program)
    _pid, status = Process.wait2(pid)

    assert_equal Signal.list["TERM"], status.termsig
  end

  def test_nothing_is_started_after_a_stop
    stops = SupervisedCommand::Stops.new
    stops.note("HUP")

    Dir.mktmpdir do |dir|
      error = assert_raises(SupervisedCommand::Stopped) do
        SupervisedCommand.run(["touch", "started"], chdir: dir, stops: stops)
      end

      assert_equal ["HUP", 129], [error.signal, error.exit_status]
      assert_empty Dir.children(dir)
    end
  end

  def test_a_stop_reaches_the_command_and_ends_every_process_it_started
    stop_a_command(FAMILY) do |output, pids|
      assert_equal ["the command got TERM", "stopped by TERM, 143"], output.lines(chomp: true)
      assert_equal 3, pids.size
      assert_empty pids.select { |pid| running?(pid) }
    end
  end

  def test_a_command_that_ignores_the_signal_is_killed
    stop_a_command(STUBBORN) do |output, pids|
      assert_equal "stopped by TERM, 143\n", output
      assert_empty pids.select { |pid| running?(pid) }
    end
  end

  def test_jobs_that_a_builder_in_another_session_starts_after_the_signal_are_ended
    assert_no_job_survives(BUILDER)
  end

  def test_a_job_that_starts_when_the_command_ends_is_ended
    assert_no_job_survives(LATE_JOB)
  end

  def test_a_job_of_a_session_that_begins_after_the_signal_is_ended
    assert_no_job_survives(LATE_SESSION)
  end

  # Most runs end well whatever is done, so there are many, each with another life of the helper.
  def test_the_job_of_a_helper_that_ends_while_it_is_looked_for_is_ended
    job = unique_job
    Dir.mktmpdir do |dir|
      lives = Array.new(SHORT_HELPER_RUNS) { |run| 0.15 * run / SHORT_HELPER_RUNS }
      runs = Queue.new(lives.each_with_index.map { |life, run| [File.join(dir, run.to_s), life] })
      runs.close
      threads = Array.new(AT_THE_SAME_TIME) do
        Thread.new do
          while (pid_file, life = runs.pop)
            stop_from_inside([*RUBY, "-e", SHORT_HELPER, "--", pid_file, life.to_s], pid_file, env: { "JOB" => job })
          end
        end
      end
      threads.each(&:value)
    end
    sleep 0.2 # A helper that was missed may still be about to start its job.

    assert_empty running_jobs(job)
  ensure
    running_jobs(job).each { |pid| kill(pid) }
  end

  # One in another session of the test, and one that the Ruby which runs the command started itself.
  def test_a_process_that_the_command_did_not_start_is_left_alone
    job = unique_job
    elsewhere = unique_job
    beside = unique_job
    pid = spawn(*RUBY, "-e", "Process.setsid; exec(*ARGV)", "--", *elsewhere.split)
    Process.detach(pid)
    assert wait_until { running_jobs(elsewhere).any? }

    stop_a_command(BUILDER, env: { "JOB" => job, "BESIDE" => beside }) do |output, _pids|
      assert_equal "stopped by TERM, 143\n", output
      assert_equal [0, 1, 1], [job, elsewhere, beside].map { |command| running_jobs(command).size }
    end
  ensure
    [job, elsewhere, beside].each { |command| running_jobs(command).each { |process| kill(process) } }
  end

  # In a process group of its own only, a tool that changes the settings of the terminal is stopped for good.
  def test_a_command_that_changes_the_terminal_settings_finishes
    Dir.mktmpdir do |dir|
      pid_file = File.join(dir, "pid")
      change = "echo $$ > #{pid_file.shellescape}; stty -echo <&1 && echo changed"
      output = +""
      reader, writer, pid = PTY.spawn(*runner("/bin/sh", "-c", change))
      begin
        output << reader.readpartial(1024) while !output.include?("ended") && reader.wait_readable(TIME_LIMIT)
      rescue EOFError, Errno::EIO
        nil # The terminal is gone with the last process on it.
      end

      assert_equal ["changed", "ended with 0"], output.lines(chomp: true)
      finished = true
    ensure
      pids = [pid, *(File.read(pid_file).to_i if File.exist?(pid_file))]
      pids.compact.each { |process| kill(process) } unless finished
      [reader, writer].each { |io| io&.close }
      Process.detach(pid) if pid
    end
  end

  private

  def runner(*command)
    [*RUBY, "-I#{LIB}", "-rinvoices_tracker/supervised_command", "-e", RUNNER, "--", *command]
  end

  # Has the Ruby program `program` run as a command, sends TERM to the Ruby that runs it once the program has written
  # its process IDs, and yields the whole output and those IDs. `env` is for both.
  def stop_a_command(program, env: {})
    Dir.mktmpdir do |dir|
      pid_file = File.join(dir, "pids")
      log = File.join(dir, "log")
      pid = spawn(env, *runner(*RUBY, "-e", program, "--", pid_file), out: log, err: log)
      waiter = Process.detach(pid)
      assert wait_until { File.exist?(pid_file) }, "the command did not start: #{File.read(log)}"
      pids = File.read(pid_file).split.map(&:to_i)
      Process.kill("TERM", pid)

      assert waiter.join(TIME_LIMIT), "the stop hangs: #{File.read(log)}"
      yield File.read(log), pids
      finished = true
    ensure
      [pid, *pids].compact.each { |process| kill(process) } unless finished
    end
  end

  # Runs `argv` in this process and stops it once the file `pid_file` is there, without a signal to this process. A
  # command whose file does not appear in time is stopped as well, so that it cannot hang the test, which then fails.
  def stop_from_inside(argv, pid_file, env:)
    stops = SupervisedCommand::Stops.new
    stopper = Thread.new do
      appeared = wait_until { File.exist?(pid_file) }
      stops.note("TERM")
      appeared
    end
    assert_raises(SupervisedCommand::Stopped) { SupervisedCommand.run(argv, env: env, stops: stops) }
    assert stopper.value, "the command did not start: there is no #{pid_file}"
  ensure
    stopper&.join
  end

  # That no job of `program`, which starts some after the signal, runs once the command was stopped.
  def assert_no_job_survives(program)
    job = unique_job
    stop_a_command(program, env: { "JOB" => job }) do |output, _pids|
      assert_equal "stopped by TERM, 143\n", output
      assert_empty running_jobs(job)
    end
  ensure
    running_jobs(job).each { |pid| kill(pid) }
  end

  # The command line of a job that nothing else on this Mac has, so that it can be found by it. It ends by itself.
  def unique_job
    "/bin/sleep 20.#{Random.rand(10**9..10**10)}"
  end

  # The process IDs of the jobs with the command line `job`.
  def running_jobs(job)
    lines = Open3.capture2("/bin/ps", "-axo", "pid=,stat=,command=").first.lines(chomp: true)
    lines.map { |line| line.split(" ", 3) }
         .select { |_pid, state, command| command == job && !state.start_with?("Z") }
         .map { |pid, _state, _command| pid.to_i }
  end
end
