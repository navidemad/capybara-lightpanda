# frozen_string_literal: true

require "minitest/autorun"
require_relative "../../.github/real-apps/forem_benchmark"

describe ForemBenchmark do
  examples = [8, 3, 5, 1].map.with_index do |time, index|
    { "file_path" => %w[a b c b][index], "run_time" => time, "id" => index,
      "status" => index.zero? ? "pending" : "passed", }
  end
  benchmark = ForemBenchmark.new(examples)
  report = lambda do |rows, errors = 0|
    { "examples" => rows, "summary" => { "errors_outside_of_examples_count" => errors } }
  end

  it "balances by total file time without splitting files or running them twice" do
    assert_equal [%w[a], %w[c b]], benchmark.shards(2)
  end

  it "accepts reordered shards but rejects skipped work even if totals still match" do
    assert benchmark.equivalent?([report.call(examples.last(2)), report.call(examples.first(2))])
    refute benchmark.equivalent?([report.call(examples.first(3) + [examples[1]])])
    refute benchmark.equivalent?([report.call(examples.first(3) + [examples.last.merge("status" => "pending")])])
    refute benchmark.equivalent?([report.call(examples, 1)])
  end
end
