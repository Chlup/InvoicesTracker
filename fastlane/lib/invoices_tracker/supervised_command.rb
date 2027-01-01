# frozen_string_literal: true

require "open3"

module InvoicesTracker
  # Runs a command so that stopping this process stops the command as well, with
  # everything that it started. A command gets a session of its own, without a
  # terminal: in a mere process group of its own, a tool that changes the
  # settings of the terminal would be stopped for good. The signals of a
  # keyboard therefore reach this process alone, which passes them on.
  #
  # Nothing is interrupted in the middle by a signal: the handlers only note it,
  # and it is raised as `Stopped` where a command starts, runs or ends, or where
  # the caller asks with `Stops#check!`.
  module SupervisedCommand
    # How long in seconds a command may take to end after the signal.
    PATIENCE = 20

    # How long in seconds to wait for killed processes to be gone.
    KILL_PATIENCE = 5

    # How often in seconds a wait looks whether a signal came.
    INTERVAL = 0.05

    # How `ps` is asked for every process, and what ProcessEntry holds of each.
    LIST_PROCESSES = ["/bin/ps", "-axo", "pid=,ppid=,pgid=,stat=,lstart="].freeze

    # One process: its ID, that of its parent and of its group, its state, and
    # when it started, which tells it from a later one with the same ID.
    ProcessEntry = Struct.new(:pid, :parent, :group, :state, :start, keyword_init: true) do
      # Whether the process has ended and only waits for its parent to ask.
      def zombie?
        state.start_with?("Z")
      end

      # What stays the same for as long as the process runs.
      def identity
        [pid, start]
      end
    end

    # A signal asked this process to stop.
    class Stopped < StandardError
      # The name of the signal, such as `TERM`.
      attr_reader :signal

      def initialize(signal)
        @signal = signal
        super("stopped by SIG#{signal}")
      end

      # The status a shell gives for a program that the signal ended.
      def exit_status
        128 + Signal.list.fetch(signal)
      end
    end

    # The signals that ask this process to stop, of which the first one is kept.
    # One that nobody watches for, `Stops.new`, never has any: a command that
    # gets it runs to its end whatever arrives.
    class Stops
      # The signals of Ctrl-C, of `kill` and of a closed terminal.
      SIGNALS = %w[INT TERM HUP].freeze

      # The name of the first signal that came, nil before one does.
      attr_reader :signal

      # Yields a Stops that notes the signals for as long as the block runs, and
      # puts the handlers from before back.
      def self.watch
        stops = new
        previous = SIGNALS.to_h { |name| [name, trap(name) { stops.note(name) }] }
        yield stops
      ensure
        previous&.each { |name, handler| trap(name, handler || "DEFAULT") }
      end

      # Notes that the signal `name` came.
      def note(name)
        @signal ||= name
      end

      # Raises Stopped when a signal came.
      def check!
        raise Stopped, signal if signal
      end

      # Ends the watch before this process turns into another program: from now
      # on the signals do what they do by default, also one that was ignored
      # when this process started. Raises Stopped when one came before.
      def release!
        SIGNALS.each { |name| trap(name, "DEFAULT") }
        check!
      end
    end

    module_function

    # Runs `argv`, without a shell and with nothing to read, in the folder
    # `chdir`, with `env` added to the environment, where nil takes a variable
    # out. Gives its Process::Status. Raises Stopped when a signal of `stops`
    # came before or while it ran: the command gets the signal and `patience`
    # seconds to end, and then whatever it started is killed. Without `stops` it
    # watches for the signals itself. Raises a SystemCallError when the command
    # cannot be started.
    def run(argv, env: {}, chdir: Dir.pwd, stops: nil, patience: PATIENCE)
      return Stops.watch { |own| run(argv, env: env, chdir: chdir, stops: own, patience: patience) } unless stops

      supervise(argv, env, { in: File::NULL, chdir: chdir }, stops: stops, patience: patience)
    end

    # Runs `argv` like `run`, with `input` to read, and gives what it printed on
    # standard output and on standard error, and its status. What it prints goes
    # through pipes alone and is shown nowhere.
    def capture(argv, input: "", env: {}, chdir: Dir.pwd, stops: nil, patience: PATIENCE)
      unless stops
        return Stops.watch do |own|
          capture(argv, input: input, env: env, chdir: chdir, stops: own, patience: patience)
        end
      end

      pipes = Array.new(3) { IO.pipe }
      (stdin, to_stdin), (from_stdout, stdout), (from_stderr, stderr) = pipes
      options = { in: stdin, out: stdout, err: stderr, chdir: chdir }
      readers = []
      status = supervise(argv, env, options, stops: stops, patience: patience) do
        [stdin, stdout, stderr].each(&:close)
        readers = [from_stdout, from_stderr].map { |pipe| quiet_thread { pipe.read } }
        [*readers, quiet_thread { feed(to_stdin, input) }]
      end
      [*readers.map(&:value), status]
    ensure
      pipes&.flatten&.each(&:close)
    end

    # Starts `argv` and waits until it has ended, and the threads that the block
    # gives once it runs have too. However that wait ends, nothing that the
    # command started stays behind unless the command ended by itself.
    def supervise(argv, env, options, stops:, patience:)
      stops.check!
      pid = start(argv, env, options)
      command = Process.detach(pid)
      threads = [command, *(yield if block_given?)]
      ended = false
      until stops.signal || ended
        ended = threads.all? { |thread| thread.join(INTERVAL) }
      end
      stops.check!
      command.value
    ensure
      end_all(pid, command, stops.signal || "TERM", patience) if command && (stops.signal || !ended)
    end
    private_class_method :supervise

    # Starts `argv` in a session of its own and gives its process ID, once the
    # command itself runs there: a signal sent from then on is the command's to
    # handle. The pipe closes when the command takes over, and brings the number
    # of the error when it cannot.
    def start(argv, env, options)
      started, failed = IO.pipe
      pid = fork do
        Stops::SIGNALS.each { |name| trap(name, "DEFAULT") }
        Process.setsid
        exec(env, [argv.first, argv.first], *argv.drop(1), options)
      rescue SystemCallError => e
        failed.write(e.errno.to_s)
      ensure
        exit!(127)
      end
      failed.close
      error = started.read
      return pid if error.empty?

      Process.wait(pid)
      raise SystemCallError.new(argv.first, Integer(error))
    ensure
      [started, failed].each { |pipe| pipe&.close }
    end
    private_class_method :start

    # A thread that runs the block and prints nothing when it fails, as one that
    # reads does when a stop closes its pipe.
    def quiet_thread
      Thread.new do
        Thread.current.report_on_exception = false
        yield
      end
    end
    private_class_method :quiet_thread

    # Writes `input` to a command that may not want it.
    def feed(pipe, input)
      pipe.write(input)
    rescue Errno::EPIPE
      nil
    ensure
      pipe.close
    end
    private_class_method :feed

    # Ends the command `pid`, whose thread is `command`, and everything that it
    # started. Its processes are noted before the signal goes out: some may be
    # in other sessions, as the xcodebuild of fastlane is, and nothing leads to
    # them any more once their parent is gone.
    def end_all(pid, command, signal, patience)
      noted = family(pid, [])
      deliver(signal, -pid)
      command.join(patience)

      deadline = now + KILL_PATIENCE
      until (left = family(pid, noted)).empty? || now > deadline
        noted |= left
        left.each { |process| deliver("KILL", process.pid) }
        sleep INTERVAL
      end
      command.join(KILL_PATIENCE)
    end
    private_class_method :end_all

    # The processes that still run of the command `pid`: itself and its group,
    # those of `noted`, and all descendants of these.
    def family(pid, noted)
      running = processes.reject(&:zombie?)
      known = noted.map(&:identity)
      found = running.select { |process| process.group == pid || known.include?(process.identity) }
      descendants(found, running.group_by(&:parent))
    end
    private_class_method :family

    # `processes` with all their descendants, each once. `children` has the
    # processes of every parent.
    def descendants(processes, children)
      found = processes.to_h { |process| [process.pid, process] }
      waiting = processes.dup
      until waiting.empty?
        children.fetch(waiting.shift.pid, []).each do |child|
          next if found.key?(child.pid)

          found[child.pid] = child
          waiting << child
        end
      end
      found.values
    end
    private_class_method :descendants

    # Every process of the Mac as a ProcessEntry. `ps` runs in a group of its
    # own, so that a second Ctrl-C does not cut the list short.
    def processes
      output, = Open3.capture2(*LIST_PROCESSES, pgroup: true)
      output.lines(chomp: true).map do |line|
        pid, parent, group, state, start = line.split(" ", 5)
        ProcessEntry.new(pid: pid.to_i, parent: parent.to_i, group: group.to_i, state: state, start: start)
      end
    end
    private_class_method :processes

    # Sends `signal` to the process `pid`, or to the group `-pid`, unless it is
    # gone. macOS answers that it may not when only zombies are left of a group.
    def deliver(signal, pid)
      Process.kill(signal, pid)
    rescue Errno::ESRCH, Errno::EPERM
      nil
    end
    private_class_method :deliver

    # The time in seconds of a clock that never jumps.
    def now
      Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end
    private_class_method :now
  end
end
