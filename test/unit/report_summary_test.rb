# frozen_string_literal: true

require_relative "../test_helper"
require "capybara/lightpanda/report/summary"

# The summary decides which form a tester lands on and what is in it. Sending a
# clean run to the bug form, or a failing one to the success form, would make
# the report worse than no report.
describe Capybara::Lightpanda::Report::Summary do
  def versions
    { "rails" => "8.1.0", "ruby" => "4.0.0", "capybara" => "3.40.0", "gem" => "0.21.0",
      "lightpanda" => "1.0.6", }
  end

  def record(status, error: nil, id: "./spec/system/checkout_spec.rb:12")
    { "framework" => "rspec", "id" => id, "status" => status, "error" => error, "versions" => versions }
  end

  def summary(*records, seconds: nil) = Capybara::Lightpanda::Report::Summary.new(records, seconds: seconds)
  def params(summary) = URI.decode_www_form(URI(summary.issue_url).query).to_h

  it "links a clean run to the success form, with the numbers filled in" do
    form = params(summary(record("passed"), record("passed"), record("skipped"), seconds: 12.34))

    assert_equal "it-worked.yml", form["template"]
    assert_includes form["numbers"], "2 / 3 passed (12.3 s"
    assert_includes form["what-app"], "Rails 8.1.0"
  end

  it "links a failing run to the feedback form, most frequent error first" do
    form = params(summary(record("passed"),
                          record("failed", error: "Capybara::ElementNotFound"),
                          record("failed", error: "Capybara::ElementNotFound"),
                          record("failed", error: "Capybara::Lightpanda::TimeoutError")))

    assert_equal "beta-feedback.yml", form["template"]
    assert_equal "[beta] 3 of 4 examples fail", form["title"]
    assert_operator form["what-broke"].index("2 × `Capybara::ElementNotFound`"), :<,
                    form["what-broke"].index("1 × `Capybara::Lightpanda::TimeoutError`")
    assert_equal "1.0.6", form["lightpanda-version"]
  end

  it "shows failed locations on the terminal but never in the link" do
    report = summary(record("failed", error: "RuntimeError", id: "./spec/system/secret_spec.rb:7"))

    assert_includes report.to_s.split("Send this result").first, "./spec/system/secret_spec.rb:7"
    refute_includes URI.decode_www_form_component(report.issue_url), "secret_spec"
  end

  it "says how to fix the setup when no example used Lightpanda" do
    report = summary

    assert_empty report
    assert_includes report.to_s, "BROWSER=lightpanda"
    refute_includes report.to_s, "github.com/navidemad/capybara-lightpanda/issues"
  end

  it "survives a line cut short by a killed worker" do
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "1.jsonl"), "#{JSON.generate(record('passed'))}\n{\"status\":\"pas")

      assert_equal 1, Capybara::Lightpanda::Report::Summary.load(dir).total
    end
  end
end
