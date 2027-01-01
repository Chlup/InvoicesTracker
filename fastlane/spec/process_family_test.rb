# frozen_string_literal: true

require "minitest/autorun"
require "invoices_tracker/process_family"

# Which processes count as started by a command, on made-up lists. The command is 100, started by 50, which is in the
# session 40. What is done with real ones is in supervised_command_test.rb.
class InvoicesTrackerProcessFamilyTest < Minitest::Test
  ProcessFamily = InvoicesTracker::ProcessFamily

  COMMAND = [100, 50, 100].freeze

  # A list of processes, each given as its ID, its parent, its session and, unless it is "S", its state. The start is
  # "early" unless given last.
  def list(*processes)
    processes.map do |pid, parent, session, state = "S", start = "early"|
      ProcessFamily::Entry.new(pid: pid, parent: parent, session: session, state: state, start: start)
    end
  end

  # The process IDs of the family in the last of `lists`, which are seen in their order, the last one from then on.
  def family_after(*lists)
    times = lists.size
    next_list = -> { lists.size > 1 ? lists.shift : lists.first }
    family = ProcessFamily.new(100, starter: 50, own_session: 40, list: next_list)
    found = Array.new(times) { family.running }
    found.last.map(&:pid).sort
  end

  def test_the_command_its_session_and_all_descendants_are_the_family
    others = [[1, 0, 1], [50, 40, 40], [60, 1, 60], [61, 60, 60]]

    assert_equal [100, 101, 102, 103, 104],
                 family_after(list(*others, COMMAND, [101, 100, 100], [102, 1, 100], [103, 101, 103], [104, 103, 103]))
  end

  def test_an_orphan_of_a_session_that_was_seen_is_found
    assert_equal [105], family_after(list(COMMAND, [103, 100, 103]), list([105, 1, 103]))
  end

  def test_a_process_that_began_a_session_after_it_was_seen_is_found_with_its_jobs
    assert_equal [101, 106],
                 family_after(list(COMMAND, [101, 100, 100]), list([106, 1, 101], [101, 1, 101]))
  end

  def test_what_has_ended_is_left_out
    assert_empty family_after(list([100, 50, 100, "Z"], [101, 1, 100, "Z+"]))
  end

  # A process that is traced has its tracer as its parent, but it is in a session from elsewhere, such as that of
  # launchd, where most of a person's programs are.
  def test_a_child_from_a_session_that_began_elsewhere_is_left_alone_with_its_own_children
    assert_equal [100],
                 family_after(list([1, 0, 1], [60, 1, 60], [50, 40, 40], COMMAND,
                                   [70, 100, 1], [71, 100, 60], [72, 100, 80], [73, 100, nil],
                                   [74, 70, 74], [75, 74, 74]))
  end

  def test_the_session_of_the_run_itself_is_never_the_family
    assert_equal [100], family_after(list(COMMAND, [40, 100, 40], [72, 40, 40]))
  end

  # It ended after it was listed and before it was asked for its session, and may have started another one until then.
  def test_a_look_that_misses_a_session_is_taken_again
    lists = [list([101, 1, nil]), list([105, 1, 100])]
    family = ProcessFamily.new(100, starter: 50, own_session: 40, list: -> { lists.shift })

    assert_equal [105], family.running.map(&:pid)
  end

  def test_what_an_incomplete_look_finds_is_noted_too
    lists = [list(COMMAND, [103, 100, 103], [101, 1, nil]), list([105, 1, 103])]
    family = ProcessFamily.new(100, starter: 50, own_session: 40, list: -> { lists.shift })

    assert_equal [105], family.running.map(&:pid)
  end

  def test_looks_that_all_miss_a_session_come_to_an_end
    looks = 0
    family = ProcessFamily.new(100, starter: 50, own_session: 40, list: lambda {
      looks += 1
      list(COMMAND, [101, 100, nil])
    })

    assert_equal [100], family.running.map(&:pid)
    assert_equal ProcessFamily::LOOKS, looks
  end

  # A zombie has no session to ask for, and is no reason to look again.
  def test_a_zombie_does_not_make_a_look_incomplete
    lists = [list(COMMAND, [101, 100, nil, "Z"])]
    family = ProcessFamily.new(100, starter: 50, own_session: 40, list: -> { lists.shift })

    assert_equal [100], family.running.map(&:pid)
  end

  def test_the_real_list_leaves_out_the_ps_that_made_it
    commands = Array.new(5) { ProcessFamily.list }.flatten.reject(&:zombie?).select { |process| process.parent == $$ }

    assert_empty commands
  end

  # An ID can be given again once the whole session has ended.
  def test_a_later_session_with_the_same_id_is_left_alone
    later = [[100, 1, 100, "S", "late"], [107, 100, 100, "S", "late"]]

    assert_empty family_after(list(COMMAND), list(*later))
    assert_empty family_after(list, list(*later)), "the command had ended before the first look"
  end
end
