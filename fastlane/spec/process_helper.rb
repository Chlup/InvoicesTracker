# frozen_string_literal: true

# What tests share that start real processes: waiting for something with a limit, looking at a process and ending it.
module InvoicesTrackerProcessHelper
  # How long in seconds a test waits for something before it fails.
  TIME_LIMIT = 15

  # Waits until the block gives something, and gives that, or nil when it takes too long.
  def wait_until
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + TIME_LIMIT
    until (found = yield)
      return if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline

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

  # Kills one process that a test started. 0 and 1 are never one: 0 stands for the group of the test itself.
  def kill(pid)
    return unless pid > 1

    Process.kill("KILL", pid)
  rescue Errno::ESRCH, Errno::EPERM
    nil
  end
end
