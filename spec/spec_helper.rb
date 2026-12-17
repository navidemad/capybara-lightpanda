# frozen_string_literal: true

require "bundler/setup"
require "rspec"
require "zlib"
require "capybara/spec/spec_helper"
require "capybara/spec/test_app"
require "capybara-lightpanda"

PROJECT_ROOT = File.expand_path("..", __dir__)

# Worker partitioning: when RSPEC_WORKER_COUNT > 1, each worker process
# (identified by RSPEC_WORKER_INDEX) runs ~1/Nth of the examples, partitioned
# by a CRC32 hash of the example's full description. Stable across runs so
# the same example always lands on the same worker.
WORKER_COUNT = ENV.fetch("RSPEC_WORKER_COUNT", "1").to_i
WORKER_INDEX = ENV.fetch("RSPEC_WORKER_INDEX", "0").to_i

# Per-worker paths so concurrent workers don't stomp on each other's
# tmp files (rspec status persistence, Capybara save_path).
worker_suffix = WORKER_COUNT > 1 ? "_#{WORKER_INDEX}" : ""
Capybara.save_path = File.join(PROJECT_ROOT, "spec", "tmp#{worker_suffix}")
Capybara.server = :puma, { Silent: true }

browser_path = ENV.fetch("LIGHTPANDA_BIN", nil)
resolve_browser_path = -> { browser_path ||= Capybara::Lightpanda::Binary.update }

Capybara.register_driver(:lightpanda) do |app|
  options = {
    timeout: 10,
    browser_path: resolve_browser_path.call,
  }
  Capybara::Lightpanda::Driver.new(app, options)
end

module TestSessions
  Lightpanda = Capybara::Session.new(:lightpanda, TestApp)
end

RSpec.configure do |config|
  config.example_status_persistence_file_path = File.join(PROJECT_ROOT, "tmp", "rspec_status#{worker_suffix}.txt")

  # Worker partitioning: skip examples whose CRC32 bucket doesn't match this
  # worker. Uses before(:each) + skip so the partitioning runs per-example
  # (define_derived_metadata propagates to all examples in a group, which
  # would force every example in a top-level describe onto the same worker).
  if WORKER_COUNT > 1
    config.before(:each) do |example|
      desc = example.full_description
      if (Zlib.crc32(desc) % WORKER_COUNT) != WORKER_INDEX
        skip "partitioned to a different worker (#{WORKER_INDEX} of #{WORKER_COUNT})"
      end
    end
  end

  # AUDIT_SKIPS=1 bypasses the skip blocks below and tags those specs with
  # `:skip_audit` instead, then filter_run_when_matching narrows the run to
  # *just* those specs. Used by sync-upstream to validate which patterns can
  # be dropped after a Lightpanda upgrade.
  audit_skips = ENV["AUDIT_SKIPS"] == "1"
  config.filter_run_when_matching(:skip_audit) if audit_skips

  # Examples that pass from a given release, keyed by the release and the
  # minimum verified build for nightlies and release candidates.
  # 1.0.7 (12734): HTMLDataListElement.options (#4850) and legacy pointer drag
  # modifiers (#4851).
  # 1.0.8 (12925): CSS :hover follows the native pointer (#4984).
  # 1.0.8 (13033): `obscured:` for nodes outside the viewport, found by
  # AUDIT_SKIPS on 2026-12-11. 13033 is the lowest build verified, not the
  # build that fixed it.
  version_gated_examples = {
    /#select input with datalist should select an option/ => %w[1.0.7 12734],
    /node #drag_to should simulate (a single|multiple) held down modifier keys?/ => %w[1.0.7 12734],
    /node #drag_to should support key aliases/ => %w[1.0.7 12734],
    /node #hover / => %w[1.0.8 12925],
    /#all with obscured filter should not find nodes on top outside the viewport when false/ => %w[1.0.8 13033],
    /#all with obscured filter should find top nodes outside the viewport when true/ => %w[1.0.8 13033],
  }.freeze
  browser_version = nil

  # Skip Capybara shared specs that depend on browser features Lightpanda doesn't
  # implement. See `.claude/rules/lightpanda-io.md` for the per-feature rationale.
  # Keep this list narrow — every entry is a known browser-side gap, not a gem bug.
  config.define_derived_metadata do |metadata|
    description = metadata[:full_description]
    next unless description

    # Browser-level limitations whose Capybara shared spec isn't tagged with
    # a `requires:` flag we can pass through `capybara_skip`. Each entry maps
    # to a documented Lightpanda CDP gap in `.claude/rules/lightpanda-io.md`.
    browser_limitation_patterns = [
      # CLICK_JS never hit-tests, so a covered element is clicked anyway
      # rather than raising for Capybara to retry.
      /node #click should not retry clicking when wait is disabled/,
      # Computed style. Narrowed 2026-07-24 (AUDIT_SKIPS run against nightly
      # 8285): getComputedStyle now resolves cascade-aware display/visibility,
      # synthetic width/height, and CSS initial values for
      # color/opacity/background-color, so `node #style`, `#matches_style?` and
      # the counting `#has_css?` spec all pass and their patterns were dropped.
      # Not a browser gap: the computed values are right (display "block",
      # line-height "25px"), but these specs match the error message's Hash
      # literally in the pre-3.4 `{"display"=>"inline"}` form, and Ruby 3.4+
      # prints `{"display" => "inline"}` (verified 2026-11-29 on Ruby 4.0).
      /#assert_matches_style should raise error if the elements style/,
      /#has_css\? :style option should support Hash/,
      # Node #obscured? sub-tests requiring viewport / frame-offset detection.
      # "should see overlapped elements as obscured" was dropped 2026-11-18:
      # AUDIT_SKIPS found it passing on 1.0.4 (the floor) and nightly 12226.
      /node #obscured\? should see elements outside the viewport as obscured/,
      /node #obscured\? should work in frames/,
      /node #obscured\? should work in nested iframes/,
      # One HTML5 drag example that outruns what Lightpanda can drive (11/13
      # HTML5 examples run: this one and the dragover-clientX/Y spec in
      # `non_browser_behavior_patterns` below are skipped; audited 2026-08-25
      # on nightly 8796, recounted 2026-11-18):
      # — SortableJS prevents default on mousedown, steering Selenium's
      #   auto-detect to the LEGACY (real mouse) path — which Selenium can
      #   drive and we cannot; its reordering also needs real hit-testing.
      # (A second skip — fractional clientX/Y in dragover events — was dropped
      # when upstream #3259, build >= 8796, floored the MouseEvent coordinate
      # getters Chrome-style. Needs a >= 8796 binary to pass.)
      /node #drag_to HTML5 should work with SortableJS/,
    ].freeze

    # Shared specs asserting what Capybara's Selenium drag script did rather
    # than what a browser does. Node#drag_to ends a drag with `drop` if the
    # target accepted it, otherwise `dragleave`, never both; this spec wants
    # both events from one drag.
    non_browser_behavior_patterns = [
      %r{node #drag_to HTML5 should preserve clientX/Y from last dragover event},
    ].freeze

    skip_reason = {
      browser_limitation_patterns => "Lightpanda browser limitation",
      non_browser_behavior_patterns => "Expects behavior browsers don't have (dragleave together with drop)",
    }.find { |patterns, _| patterns.any? { |re| description =~ re } }&.last

    gate = version_gated_examples.find { |pattern, _| description.match?(pattern) }&.last
    if gate
      browser_version ||= begin
        path = resolve_browser_path.call
        version = Capybara::Lightpanda::Binary.executable_version!(path)
        Capybara::Lightpanda::Process.check_version!(version) { Capybara::Lightpanda::Binary.update_hint(path) }
      end
      _, build, release = browser_version
      required_release, required_build = gate.map { |version| Gem::Version.new(version) }
      supported = build ? build >= required_build : release >= required_release
      skip_reason = "Requires Lightpanda #{gate[0]} (build #{gate[1]})" unless supported
    end

    if skip_reason
      if audit_skips
        metadata[:skip_audit] = true
      else
        metadata[:skip] = skip_reason
      end
      next
    end

    # Honor `capybara_skip:` from the run_specs caller. The Capybara shared specs
    # tag describe-blocks with `requires: %i[windows js]` etc.; `capybara_skip`
    # marks the feature names this driver explicitly opts out of supporting.
    requires = metadata[:requires]
    skip_list = metadata[:capybara_skip]
    if requires && skip_list && (matched = requires & skip_list).any?
      metadata[:skip] = "Lightpanda doesn't support: #{matched.join(', ')}"
    end
  end

  config.around do |example|
    # Clean up any temp files after each test. Guard against nil: a few
    # Capybara shared specs (save_page, save_screenshot) set save_path to nil
    # in their `before`, and if a Lightpanda failure mid-example prevents
    # their `after` from restoring it, the next example's around lands here
    # with nil. Skip cleanup in that case rather than crashing the around.
    save_path = Capybara.save_path
    FileUtils.rm_rf(save_path) if save_path && File.directory?(save_path)
    example.run
  end

  Capybara::SpecHelper.configure(config)
end
