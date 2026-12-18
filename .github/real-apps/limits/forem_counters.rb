# frozen_string_literal: true

# CPU time and kernel pressure are cumulative. Take differences over the
# measured interval. PSI "some" measures wall time with at least one task stalled.
class ForemCounters
  def initialize(group)
    @group = group
  end

  def read(name)
    File.read(File.join(@group, name)).strip
  end

  def snapshot
    counters = %w[cpu memory io].to_h do |kind|
      ["#{kind}_stall_us", Integer(read("#{kind}.pressure")[/^some .*total=(\d+)/, 1])]
    end
    counters.merge("cpu_us" => Integer(read("cpu.stat")[/^usage_usec (\d+)/, 1]),
                   "oom_kills" => Integer(read("memory.events")[/^oom_kill (\d+)/, 1]))
  end

  def delta(start)
    snapshot.merge(start) { |_, last, first| last - first }
  end
end
