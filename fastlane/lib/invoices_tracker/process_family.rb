# frozen_string_literal: true

require "open3"

module InvoicesTracker
  # The processes that a command started, in whatever way: the command runs in a
  # session of its own, and every session that begins below it is noted when it
  # is seen. A process cannot join a session of others, so one that lost its
  # parent is still found by its session, also in a group of its own. No process
  # of a session that began elsewhere ever counts, whoever its parent is.
  #
  # A session that begins and loses its parent between two looks is not seen.
  class ProcessFamily
    # How `ps` is asked for every process, and what Entry holds of each.
    LIST_PROCESSES = ["/bin/ps", "-axo", "pid=,ppid=,stat=,lstart="].freeze

    # One process: its ID, that of its parent and of its session, its state, and
    # when it started, which tells it from a later one with the same ID.
    Entry = Struct.new(:pid, :parent, :session, :state, :start, keyword_init: true) do
      # Whether the process has ended and only waits for its parent to ask.
      def zombie?
        state.start_with?("Z")
      end

      # What stays the same for as long as the process runs.
      def identity
        [pid, start]
      end
    end

    # Every process of the Mac as an Entry. `ps` runs in a group of its own, so
    # that a second Ctrl-C does not cut the list short. Its own column of the
    # session is empty on macOS, so each process is asked for its session.
    def self.list
      output, = Open3.capture2(*LIST_PROCESSES, pgroup: true)
      output.lines(chomp: true).map do |line|
        pid, parent, state, start = line.split(" ", 4)
        Entry.new(pid: pid.to_i, parent: parent.to_i, session: session_of(pid.to_i), state: state, start: start)
      end
    end

    # The session of the process `pid`, nil when it is gone.
    def self.session_of(pid)
      Process.getsid(pid)
    rescue SystemCallError
      nil
    end
    private_class_method :session_of

    # The family of the command `pid`, which began a session and was started by
    # the process `starter` of the session `own_session`. `list` gives the
    # entries of all processes.
    def initialize(pid, starter: Process.pid, own_session: Process.getsid, list: self.class.method(:list))
      @starter = starter
      @own_session = own_session
      @list = list
      @sessions = [pid]
      @seen = []
    end

    # The entries of the family that run now, in one look at all processes. It
    # notes them, with their sessions, for the next look.
    def running
      processes = @list.call.reject(&:zombie?)
      forget_ended_sessions(processes)
      found = {}
      until (more = processes.select { |process| !found.key?(process.pid) && member?(process, found) }).empty?
        more.each { |process| found[process.pid] = process }
        @sessions |= more.map(&:session)
      end
      @seen |= found.values.map(&:identity)
      found.values
    end

    private

    # Forgets the sessions whose ID belongs to another session by now: it is led
    # by a process that was not seen before. Only the command itself can lead
    # one unseen, and its parent tells that it is the command.
    def forget_ended_sessions(processes)
      processes.each do |process|
        next if process.pid != process.session || @seen.include?(process.identity) || process.parent == @starter

        @sessions.delete(process.session)
      end
    end

    # Whether `process` is of a noted session, or begins one below the command:
    # it leads its session, and was seen before or has its parent among those
    # `found` so far. The session of the run itself never counts.
    def member?(process, found)
      return false if process.session == @own_session
      return true if @sessions.include?(process.session)

      process.pid == process.session && (@seen.include?(process.identity) || found.key?(process.parent))
    end
  end
end
