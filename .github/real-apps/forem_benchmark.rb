# frozen_string_literal: true

require "json"
require "fileutils"
require "open3"

# Run only in the disposable, patched Forem checkout after its normal CI gate.
class ForemBenchmark
  INITIALIZER = "spec/support/initializers/cuprite.rb"

  def initialize(examples)
    @examples = examples
  end

  # Use the smoke run as a timing profile for both drivers. Keep files intact
  # so before(:context) hooks run once and RSpec IDs stay stable.
  def shards(count)
    times = @examples.group_by { |e| e.fetch("file_path") }.transform_values do |examples|
      examples.sum { |e| e.fetch("run_time") }
    end
    loads = Array.new(count, 0.0)
    files = Array.new(count) { [] }
    times.sort_by { |_, seconds| -seconds }.each do |file, seconds|
      index = loads.each_index.min_by { |i| [loads[i], files[i].length] }
      files[index] << file
      loads[index] += seconds
    end
    files
  end

  def equivalent?(reports)
    return false unless reports.all? { |r| r.dig("summary", "errors_outside_of_examples_count")&.zero? }

    outcomes(reports.flat_map { |r| r.fetch("examples") }) == outcomes(@examples)
  end

  def run
    patched = File.read(INITIALIZER)
    original, status = Open3.capture2("git", "show", "HEAD:#{INITIALIZER}")
    abort "Missing Forem initializer" unless status.success?

    drivers = { "Lightpanda" => patched, "Chrome" => original }
    log("Forem on #{`nproc`.strip} CPUs, #{memory_mib('MemTotal')} MiB RAM. Wall time includes Rails boot.")
    log("\n| Driver | Workers | Seconds | Minimum host available MiB | Same outcomes |")
    log("| --- | ---: | ---: | ---: | --- |")
    results = [1, 2, 4, 8].each_with_index.flat_map do |count, index|
      order = index.even? ? drivers.to_a : drivers.to_a.reverse
      order.map do |driver, source|
        File.write(INITIALIZER, source)
        measure(driver, count)
      end
    end
    abort "Invalid benchmark rows. Inspect worker logs." unless results.all?
  ensure
    File.write(INITIALIZER, patched) if patched
  end

  private

  def outcomes(examples)
    examples.map { |e| e.values_at("id", "status") }.sort
  end

  def log(line)
    puts line
    File.open(ENV.fetch("GITHUB_STEP_SUMMARY"), "a") { |file| file.puts(line) }
  end

  def memory_mib(key)
    File.read("/proc/meminfo").match(/^#{key}:\s+(\d+)/)[1].to_i / 1024
  end

  def prepare(driver, count)
    dir = File.join(ENV.fetch("GITHUB_WORKSPACE"), "forem-benchmark", "#{driver}-#{count}")
    FileUtils.mkdir_p(dir)
    shards(count).map.with_index do |files, i|
      database = "bench_#{driver.downcase}_#{count}_#{i}"
      system("createdb", "--template", ENV.fetch("DATABASE_NAME_TEST"), database, exception: true)
      [worker_env(database, i), files, File.join(dir, i.to_s)]
    end
  end

  def measure(driver, count)
    jobs = prepare(driver, count)
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    pids = jobs.map do |env, files, path|
      spawn(env, "bundle", "exec", "rspec", *files, "--seed", "42", "--format", "progress",
            "--format", "json", "--out", "#{path}.json", out: "#{path}.log", err: %i[child out])
    end
    minimum, success = wait_for_workers(pids)
    seconds = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
    valid = success && equivalent?(jobs.map { |_, _, path| JSON.parse(File.read("#{path}.json")) })
    log("| #{driver} | #{count} | #{seconds.round(2)} | #{minimum} | #{valid ? 'yes' : 'INVALID'} |")
    valid
  end

  def worker_env(database, index)
    url = ENV.fetch("DATABASE_URL_TEST").sub(%r{/[^/]+\z}, "/#{database}")
    { "DATABASE_NAME_TEST" => database, "DATABASE_URL_TEST" => url, "DATABASE_URL" => url,
      "REDIS_URL" => "redis://localhost:6379/#{index + 1}", }
  end

  def wait_for_workers(pids)
    minimum = memory_mib("MemAvailable")
    success = true
    until pids.empty?
      minimum = [minimum, memory_mib("MemAvailable")].min
      pids.delete_if do |pid|
        result = Process.wait2(pid, Process::WNOHANG)
        success = false if result && !result.last.success?
        result
      end
      sleep 0.25 unless pids.empty?
    end
    [minimum, success]
  end
end

if $PROGRAM_NAME == __FILE__
  abort "Run from the Forem CI job" unless ENV["GITHUB_ACTIONS"] == "true" && ENV["RAILS_ENV"] == "test"

  report = JSON.parse(File.read(File.join(ENV.fetch("GITHUB_WORKSPACE"), "rspec-report.json")))
  ForemBenchmark.new(report.fetch("examples")).run
end
