# frozen_string_literal: true

require_relative "../test_helper"

# The recorder runs inside the tester's own suite, so its contract is as much
# about what it must not do: cost nothing when the command isn't running, and
# count only the examples that drove Lightpanda.
describe Capybara::Lightpanda::Report do
  before do
    @dir = Dir.mktmpdir
    @env = ENV.fetch(Capybara::Lightpanda::Report::ENV_KEY, nil)
    Capybara::Lightpanda::Report.reset!
  end

  after do
    ENV[Capybara::Lightpanda::Report::ENV_KEY] = @env
    Capybara::Lightpanda::Report.reset!
    FileUtils.rm_rf(@dir)
  end

  def lines = Dir[File.join(@dir, "*.jsonl")].flat_map { |file| File.readlines(file) }.map { |line| JSON.parse(line) }
  def driver = stub(browser_alive?: false)

  it "records nothing outside the report command" do
    ENV.delete(Capybara::Lightpanda::Report::ENV_KEY)
    Capybara::Lightpanda::Report.install
    Capybara::Lightpanda::Report.visited(driver)
    Capybara::Lightpanda::Report.record(framework: "minitest", id: "T#test_a", status: "passed")

    assert_empty lines
  end

  it "records an example that visited a page, once" do
    ENV[Capybara::Lightpanda::Report::ENV_KEY] = @dir
    Capybara::Lightpanda::Report.install
    Capybara::Lightpanda::Report.visited(driver)
    Capybara::Lightpanda::Report.record(framework: "minitest", id: "T#test_a", status: "failed", error: "RuntimeError")
    Capybara::Lightpanda::Report.record(framework: "minitest", id: "T#test_b", status: "passed")

    assert_equal([%w[T#test_a failed RuntimeError]], lines.map { |line| line.values_at("id", "status", "error") })
    assert_equal Capybara::Lightpanda::VERSION, lines.first.dig("versions", "gem")
  end

  it "does not credit a test with a visit made on another thread" do
    ENV[Capybara::Lightpanda::Report::ENV_KEY] = @dir
    Capybara::Lightpanda::Report.install
    Thread.new { Capybara::Lightpanda::Report.visited(driver) }.join
    Capybara::Lightpanda::Report.record(framework: "minitest", id: "T#test_a", status: "passed")

    assert_empty lines
  end
end
