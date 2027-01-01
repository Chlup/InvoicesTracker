# frozen_string_literal: true

require "minitest/autorun"
require "pty"
require "rbconfig"
require "shellwords"
require "tmpdir"
require "invoices_tracker/supervised_command"

# Runs real processes. What a stop does is seen from outside: a second Ruby runs the command, and the test sends that
# Ruby the signal.
class InvoicesTrackerSupervisedCommandTest < Minitest::Test
  SupervisedCommand = InvoicesTracker::SupervisedCommand
  LIB = File.expand_path("../lib", __dir__)
  RUBY = [RbConfig.ruby, "--disable-gems"].freeze

  # How long a test waits for something that should happen at once.
  TIME_LIMIT = 10

  # Runs the command it is given, which a stop gives half a second, and says how that ended.
  RUNNER = <<~'RUBY'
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
  # its process IDs, and yields the whole output and those IDs.
  def stop_a_command(program)
    Dir.mktmpdir do |dir|
      pid_file = File.join(dir, "pids")
      log = File.join(dir, "log")
      pid = spawn(*runner(*RUBY, "-e", program, "--", pid_file), out: log, err: log)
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

  def wait_until
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + TIME_LIMIT
    until (found = yield)
      return false if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline

      sleep 0.02
    end
    found
  end

  def running?(pid)
    Process.kill(0, pid)
    true
  rescue Errno::ESRCH
    false
  end

  # Kills one process that the test started. 0 and 1 are never one: 0 stands for the group of the test itself.
  def kill(pid)
    return unless pid > 1

    Process.kill("KILL", pid)
  rescue Errno::ESRCH, Errno::EPERM
    nil
  end
end
