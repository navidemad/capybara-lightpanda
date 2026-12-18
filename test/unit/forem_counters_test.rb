# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require_relative "../../.github/real-apps/limits/forem_counters"

describe ForemCounters do
  it "excludes database setup, counts partial stalls and distinguishes OOM kills from hitting the cap" do
    Dir.mktmpdir do |dir|
      write = lambda do |cpu, pressure, kills|
        File.write("#{dir}/cpu.stat", "usage_usec #{cpu}\nuser_usec 30\n")
        File.write("#{dir}/memory.events", "max 410\noom 8\noom_kill #{kills}\noom_group_kill 0\n")
        %w[cpu memory io].each_with_index do |kind, i|
          File.write("#{dir}/#{kind}.pressure", "some avg10=0.01 total=#{pressure * i}\nfull avg10=0 total=4\n")
        end
      end
      counters = ForemCounters.new(dir)
      write.call(100, 30, 0)
      baseline = counters.snapshot
      write.call(310, 80, 1)
      assert_equal({ "cpu_us" => 210, "cpu_stall_us" => 0, "memory_stall_us" => 50,
                     "io_stall_us" => 100, "oom_kills" => 1, }, counters.delta(baseline))
    end
  end
end
