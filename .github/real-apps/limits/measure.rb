# frozen_string_literal: true

require_relative "../forem_benchmark"
require_relative "forem_counters"

class ForemTrial
  WAIT_SQL = <<~SQL
    SELECT coalesce(wait_event_type, 'running') AS kind, count(*) AS n
    FROM pg_stat_activity
    WHERE state = 'active' AND datname ~ '^bench[0-9]+$' AND backend_type = 'client backend'
    GROUP BY 1
  SQL

  def initialize(driver, trial, reference)
    @count = Integer(ENV.fetch("WORKERS"))
    @group = ENV.fetch("GROUP")
    @counters = ForemCounters.new(@group)
    @reference = reference
    @dir = File.join(ENV.fetch("GITHUB_WORKSPACE"), "limits", "#{driver}-#{trial}")
    FileUtils.mkdir_p(@dir)
    @row = { driver: driver, trial: Integer(trial), workers: @count, gib: Integer(ENV.fetch("RAM_GIB")),
             cpus: @counters.read("cpuset.cpus.effective"), limit: Integer(@counters.read("memory.max")),
             swap: Integer(@counters.read("memory.swap.max")), }
  end

  def run
    files = @reference.shards(@count)
    db = PG.connect(dbname: "postgres")
    before = @counters.snapshot
    started = now
    pids = files.map.with_index { |specs, index| launch(specs, index) }
    success = observe(pids, db, started)
    @row[:wall_s] = now - started
    @row.merge!(@counters.delta(before))
    finish(success)
  end

  private

  def finish(success)
    @row[:peak_bytes] = Integer(@counters.read("memory.peak"))
    @row[:boot_s] = Dir["#{@dir}/*.boot"].map { |f| Float(File.read(f)) }
    @row[:result] = outcome(success)
    File.write("#{@dir}/metrics.json", JSON.pretty_generate(@row))
    puts JSON.generate(@row)
    abort "Worker failed to enter the test cgroup" unless Dir["#{@dir}/*.joined"].count { |f| File.size?(f) } == @count
  end

  def now
    Process.clock_gettime(Process::CLOCK_MONOTONIC)
  end

  def launch(files, index)
    url = "postgresql://postgres:postgres@127.0.0.1:55432/bench#{index}"
    path = "#{@dir}/#{index}"
    env = { "DATABASE_NAME_TEST" => "bench#{index}", "DATABASE_URL_TEST" => url, "DATABASE_URL" => url,
            "REDIS_URL" => "redis://127.0.0.1:56379/#{index + 1}", "BOOT_FILE" => "#{path}.boot",
            "SPAWNED_AT" => now.to_s, "JOINED" => "#{path}.joined", }
    spawn(env, "bash", File.join(__dir__, "worker.sh"), "bundle", "exec", "rspec", *files, "--seed", "42",
          "--require", File.join(__dir__, "boot.rb"), "--format", "progress", "--format", "json",
          "--out", "#{path}.json", out: "#{path}.log", err: %i[child out])
  end

  def observe(pids, db, started)
    waits = Hash.new(0)
    samples = 0
    success = true
    until pids.empty?
      pids.delete_if do |pid|
        result = Process.wait2(pid, Process::WNOHANG)
        success = false if result && !result.last.success?
        result
      end
      break if pids.empty?

      check_deadline(started)
      if db
        db = sample(db, waits)
        samples += 1 if db
      end
      sleep 0.1
    end
    @row.merge!(pg_samples: samples, pg_complete: !db.nil?, pg_counts: waits)
    success
  end

  def check_deadline(started)
    return if @row[:timeout] || now - started < 600

    IO.popen(["sudo", "tee", "#{@group}/workers/cgroup.kill"], "w") { |io| io.puts 1 }
    @row[:timeout] = true
  end

  def sample(db, waits)
    db.exec(WAIT_SQL).each { |r| waits[r["kind"]] += r["n"].to_i }
    db
  rescue PG::Error => e
    warn e.message
    nil
  end

  def complete?
    @row[:boot_s].size == @count && @row[:pg_complete] && @row[:pg_samples].positive?
  end

  def matching?(reports)
    reports.size == @count && @reference.equivalent?(reports)
  end

  def outcome(success)
    return "oom" if @row["oom_kills"].positive?
    return "timeout" if @row[:timeout]

    reports = Dir["#{@dir}/[0-9]*.json"].map { |file| JSON.parse(File.read(file)) }
    return "failed" unless success && matching?(reports)

    complete? ? "valid" : "incomplete"
  rescue JSON::ParserError
    "failed"
  end
end

if $PROGRAM_NAME == __FILE__
  require "pg"

  reference = JSON.parse(File.read(File.join(ENV.fetch("GITHUB_WORKSPACE"), "rspec-report.json")))
  examples = reference.fetch("examples")
  tally = examples.map { |e| e.fetch("status") }.tally
  abort "Unexpected reference" unless tally == { "passed" => 210, "pending" => 18 }

  ForemTrial.new(*ARGV, ForemBenchmark.new(examples)).run
end
