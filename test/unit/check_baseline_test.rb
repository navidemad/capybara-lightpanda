# frozen_string_literal: true

require "minitest/autorun"
require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "tmpdir"

# The real-apps gate compares each target's failures with its baseline.
# A known example can start failing for an unrelated reason, such as an
# ElementNotFound, and still match the baseline. STRICT_CAUSES fails the job
# in that case and accepts diagnosed failures with their driver hints.
describe "real-apps check_baseline.rb" do
  root = File.expand_path("../..", __dir__)
  script = File.join(root, ".github/real-apps/check_baseline.rb")
  aggregate = File.join(root, ".github/real-apps/aggregate_baseline.rb")
  baseline = File.readlines(File.join(root, ".github/real-apps/baselines/goodjob.txt"), chomp: true)
  controls = baseline.find { |key| key.include?("standard-size range controls") }

  report = lambda do |failures|
    examples = failures.map do |key, message|
      file, description = key.split(" # ", 2)
      { "status" => "failed", "file_path" => file, "full_description" => description,
        "exception" => { "message" => message }, }
    end
    { "summary" => { "example_count" => 25, "errors_outside_of_examples_count" => 0 }, "examples" => examples }
  end

  # 34 from Lightpanda 1.0.12, 32 on 1.0.11, where borders don't count.
  diagnosed = [34, 32].map { |height| report.call([[controls, "expected: >= 38\n     got:    #{height}"]]) }
  unrelated = report.call([[controls, "Capybara::ElementNotFound: Unable to find the range input"]])

  run = lambda do |payload, env = {}, target = "goodjob"|
    Dir.mktmpdir do |dir|
      path = File.join(dir, "report.json")
      File.write(path, JSON.generate(payload))
      out, status = Open3.capture2e({ "GITHUB_STEP_SUMMARY" => nil, "GITHUB_WORKSPACE" => nil }.merge(env),
                                    RbConfig.ruby, script, target, path)
      [out, status.exitstatus]
    end
  end

  it "accepts the known label heights in strict mode and suggests Cuprite" do
    diagnosed.each do |payload|
      out, code = run.call(payload, "STRICT_CAUSES" => "1")

      assert_equal 0, code, out
      assert_match(/goodjob-label-height .* — Run control size/, out)
      refute_includes out, ".github/real-apps/pending/"
      refute_match(/undiagnosed/, out)
    end
  end

  # The same example can fail for another reason. A different height means the
  # layout moved again, and a missing outline means the browser lost the fix
  # that 1.0.11 brought. Both need a new diagnosis.
  it "rejects another height or a lost focus outline in the same example" do
    shifted = report.call([[controls, "expected: >= 38\n     got:    20"]])
    outline = report.call([[controls, "\nexpected: \"solid\"\n got: \"none\"\n\n(compared using ==)\n"]])

    [shifted, outline].each do |payload|
      out, code = run.call(payload, "STRICT_CAUSES" => "1")
      assert_equal 1, code, out
    end
  end

  it "flags a return of Advent’s reversed comment edit as a regression" do
    description = "Comments with comments user reacts to the answer with the thread open, edits and deletes a comment"
    key = "./spec/system/comments_spec.rb # #{description}"
    expected = 'expected to find visible css ".content" with text "Read it twice (and loved it)"'
    reversed = report.call([[key, %(#{expected} but there were no matches. Also found " (and loved it)Read it twice")]])

    out, code = run.call(reversed, { "CHECK_FORMAT" => "json" }, "advent")
    assert_equal 1, code, out
    assert_equal [key], JSON.parse(out).fetch("new")
  end

  it "lets an unrelated failure of a known example pass only outside strict mode" do
    _, lenient = run.call(unrelated)
    out, strict = run.call(unrelated, "STRICT_CAUSES" => "1")

    assert_equal 0, lenient
    assert_equal 1, strict
    assert_includes out, "undiagnosed reason"
    assert_includes out, controls
    refute_match(/Cuprite/, out)
  end

  it "reports undiagnosed failures in JSON mode for the roll-up" do
    out, code = run.call(unrelated, "STRICT_CAUSES" => "1", "CHECK_FORMAT" => "json")

    assert_equal 1, code
    assert_equal [controls], JSON.parse(out).fetch("unexplained")
  end

  it "requires a recorded pass before calling a baseline failure fixed" do
    payload = report.call([[controls, ""]])
    example = payload.fetch("examples").first
    %w[pending passed].each do |status|
      example["status"] = status
      out, code = run.call(payload, "CHECK_FORMAT" => "json")
      assert_equal(status == "passed" ? 0 : 1, code, out)
      assert_equal(status == "passed" ? [controls] : [], JSON.parse(out).fetch("fixed"))
    end
    out, = run.call(report.call([]), "CHECK_FORMAT" => "json")
    assert_empty JSON.parse(out).fetch("fixed")
  end

  it "catches a pending swap even when both RSpec examples have the same description and the totals match" do
    known = File.readlines(File.join(root, ".github/real-apps/pending/forem.txt"), chomp: true).first
    id, description = known.split(" # ", 2)
    file = id.split("[").first
    other_id = "#{file}[99:1]"
    original = { "id" => id, "file_path" => file, "full_description" => description, "status" => "pending" }
    other = original.merge("id" => other_id, "status" => "passed")
    payload = { "examples" => [original, other], "summary" => { "example_count" => 2 } }
    env = { "CHECK_FORMAT" => "json" }

    out, code = run.call(payload, env, "forem")
    assert_equal 0, code, out
    assert_equal 1, JSON.parse(out).fetch("pending")
    assert_empty JSON.parse(out).fetch("resumed")

    original["status"] = "passed"
    out, code = run.call(payload, env, "forem")
    assert_equal 1, code, out
    assert_equal [known], JSON.parse(out).fetch("resumed")

    other["status"] = "pending"
    out, code = run.call(payload, env, "forem")
    assert_equal 1, code, out
    result = JSON.parse(out)
    assert_equal 1, result.fetch("pending")
    assert_equal ["#{other_id} # #{description}"], result.fetch("new_pending")
    assert_empty result.fetch("new")

    out, code = run.call(payload, {}, "forem")
    assert_equal 1, code, out
    assert_includes out, "PENDING #{other_id} # #{description}"
    assert_includes out, "remove from .github/real-apps/pending/forem.txt"
    assert_includes out, "PASS #{known}"
  end

  it "requires removing a stale entry after a pass but ignores an example missing from a filtered run" do
    known = File.readlines(File.join(root, ".github/real-apps/pending/forem.txt"), chomp: true).first
    id, description = known.split(" # ", 2)
    example = { "id" => id, "file_path" => id.split("[").first, "full_description" => description,
                "status" => "passed", }
    payload = { "examples" => [example], "summary" => { "example_count" => 1 } }

    Dir.mktmpdir do |dir|
      summary = File.join(dir, "summary.md")
      out, code = run.call(payload, { "GITHUB_STEP_SUMMARY" => summary }, "forem")
      assert_equal 1, code, out
      assert_includes out, "PASS #{known}"
      assert_includes File.read(summary), ".github/real-apps/pending/forem.txt"

      FileUtils.mkdir_p(File.join(dir, "rspec-report-forem"))
      File.write(File.join(dir, "rspec-report-forem", "rspec-report.json"), JSON.generate(payload))
      out, status = Open3.capture2e({ "GITHUB_STEP_SUMMARY" => nil }, RbConfig.ruby, aggregate, dir)
      assert_equal 1, status.exitstatus, out
      assert_includes out, known
      assert_includes out, ".github/real-apps/pending/forem.txt"
      assert_includes out, "**1 passed**, **0 pending**, **0 failed**"
    end

    example["id"] = "./other_spec.rb[1:1]"
    out, code = run.call(payload, { "CHECK_FORMAT" => "json" }, "forem")
    assert_equal 0, code, out
    assert_empty JSON.parse(out).fetch("resumed")
  end

  it "refuses to erase a known failure on refresh when that example was skipped" do
    Dir.mktmpdir do |dir|
      FileUtils.cp(script, dir)
      FileUtils.cp(File.join(root, ".github/real-apps/pending_review.rb"), dir)
      FileUtils.mkdir_p(File.join(dir, "baselines"))
      path = File.join(dir, "baselines/goodjob.txt")
      File.write(path, "#{controls}\n")
      payload = report.call([[controls, ""]])
      payload["examples"].first["status"] = "pending"
      File.write(File.join(dir, "report.json"), JSON.generate(payload))

      out, status = Open3.capture2e({ "REFRESH" => "1" }, RbConfig.ruby, "check_baseline.rb", "goodjob",
                                    "report.json", chdir: dir)
      assert_equal 1, status.exitstatus, out
      assert_includes out, controls
      assert_includes out, ".github/real-apps/pending/goodjob.txt"
      assert_includes out, "Only if the skip is intentional"
      assert_equal "#{controls}\n", File.read(path)
    end
  end

  it "explains how to review a skip in both failure messages even when the target has no pending file" do
    payload = report.call([["/runner/test/chat_test.rb # ChatTest#test_send", ""]])
    payload["examples"].first["status"] = "pending"
    payload["summary"]["example_count"] = 1
    Dir.mktmpdir do |dir|
      summary = File.join(dir, "summary.md")
      env = { "GITHUB_WORKSPACE" => "/runner", "GITHUB_STEP_SUMMARY" => summary }
      out, code = run.call(payload, env, "campfire")
      assert_equal 1, code, out
      assert_includes out, "PENDING test/chat_test.rb # ChatTest#test_send"
      [out, File.read(summary)].each do |message|
        assert_includes message, "test/chat_test.rb # ChatTest#test_send"
        assert_includes message, "Check why"
        assert_includes message, "rerun"
        assert_includes message, "passes automatically"
        assert_includes message, "Only if the skip is intentional"
        assert_includes message, "omit the `PENDING` label"
        assert_includes message, ".github/real-apps/pending/campfire.txt"
      end
    end
  end

  it "fails the roll-up on a new skip while counting failures with colliding baseline keys separately" do
    Dir.mktmpdir do |dir|
      payload = report.call([[controls, "a"], [controls, "b"]])
      payload["examples"] << { "status" => "pending", "file_path" => "a", "full_description" => "skipped" }
      payload["examples"] << { "status" => "passed", "file_path" => "b", "full_description" => "ran" }
      payload["summary"]["example_count"] = 4
      FileUtils.mkdir_p(File.join(dir, "rspec-report-goodjob"))
      File.write(File.join(dir, "rspec-report-goodjob", "rspec-report.json"), JSON.generate(payload))
      out, status = Open3.capture2e({ "GITHUB_STEP_SUMMARY" => nil }, RbConfig.ruby, aggregate, dir)
      assert_equal 1, status.exitstatus, out
      assert_includes out, "1 newly pending"
      assert_includes out, "a # skipped"
      assert_includes out, "Only if the skip is intentional"
      assert_includes out, ".github/real-apps/pending/goodjob.txt"
      assert_includes out, "**1 passed**, **1 pending**, **2 failed**"
      assert_includes out, "| goodjob | 4 | 1 | 1 | 2 | 1 | 0 | 0 |"
    end
  end

  it "names the targets that produced no report in the roll-up" do
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "rspec-report-goodjob"))
      File.write(File.join(dir, "rspec-report-goodjob", "rspec-report.json"), JSON.generate(diagnosed.first))
      out, = Open3.capture2e({ "GITHUB_STEP_SUMMARY" => nil, "EXPECTED_TARGETS" => "forem,goodjob,campfire" },
                             RbConfig.ruby, aggregate, dir)

      assert_includes out, "Not run in this workflow run (no report):** forem, campfire"
    end
  end
end
