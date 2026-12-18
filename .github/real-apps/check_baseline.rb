# frozen_string_literal: true

# Compares an rspec JSON report against the target's known-failure baseline.
#
# Usage: ruby check_baseline.rb <target> <report.json>
#
# Baseline: .github/real-apps/baselines/<target>.txt (relative to this file),
# one entry per line, sorted: "<file_path> # <full_description>". The file_path
# is workspace-relative — examples from a shared group in a gem report an
# absolute path that this script anchors on $GITHUB_WORKSPACE (see `normalize`).
#
# Exit 1 when:
#   - the report is missing/unreadable (rspec crashed before writing it)
#   - rspec recorded errors outside of examples, or ran 0 examples
#   - any example fails that is NOT in the baseline (a regression)
#   - a pending example or Minitest skip is absent from pending/<target>.txt
#   - STRICT_CAUSES=1 and a baseline example fails with a message no cause in
#     causes.yml matches: the example is known, but this failure is not the
#     diagnosed one, so a different regression may be hiding under its name
#
# Exit 0 otherwise. Baseline entries that now pass are reported as warnings —
# refresh the baseline file to lock in the improvement. To refresh: download
# the rspec-report-<target> artifact and re-run this script with REFRESH=1 and
# GITHUB_WORKSPACE set to the path the report's absolute file_paths were written
# under (the segment before `/target/…`). Don't hand-edit the file or pipe
# rspec's console "Failed examples" list into it — that yields `rspec <path>[id]`
# keys that never match the report.
#
# Targets are pinned to fixed SHAs in real-apps.yml, so file paths and
# descriptions are stable until a deliberate target bump (which is exactly
# when the baseline should be regenerated anyway).

require "json"
require "yaml"
require_relative "pending_review"

target = ARGV[0] or abort "usage: check_baseline.rb <target> <report.json>"
report_path = ARGV[1] or abort "usage: check_baseline.rb <target> <report.json>"

# Specs run from `target/<spec_dir>`, so rspec reports a `./`-relative path for
# examples defined under the dummy app but an ABSOLUTE path for examples pulled
# in from a shared example group living in a gem (e.g. decidim-dev's
# accessibility_examples.rb). Anchoring the absolute one on $GITHUB_WORKSPACE
# keeps the baseline key runner-independent (the prefix is /home/runner/work/…
# on hosted runners but differs elsewhere) and committable.
workspace = ENV.fetch("GITHUB_WORKSPACE", nil)
normalize = lambda do |path|
  return path.delete_prefix("#{workspace}/") if workspace && !workspace.empty?

  path
end

baseline_path = File.expand_path("baselines/#{target}.txt", __dir__)
abort "No baseline for '#{target}' (expected #{baseline_path})" unless File.exist?(baseline_path)

unless File.exist?(report_path)
  abort "rspec report not found at #{report_path} — the spec run crashed before writing it"
end

report = JSON.parse(File.read(report_path))
summary = report.fetch("summary")

if summary["errors_outside_of_examples_count"].to_i.positive?
  abort "rspec recorded #{summary['errors_outside_of_examples_count']} error(s) outside of examples (boot/load failure)"
end
abort "rspec ran 0 examples — suite did not start" if summary["example_count"].to_i.zero?

examples = report.fetch("examples")
counts = examples.map { |e| e.fetch("status") }.tally
passed_count = counts.fetch("passed", 0)
pending_count = counts.fetch("pending", 0)
failed_count = counts.fetch("failed", 0)

# Several examples can share a description. Count each outcome, but compare
# distinct keys with the baseline, and only call an observed pass a fix.
keys = examples.group_by { |e| "#{normalize.call(e['file_path'])} # #{e['full_description']}" }
failed = keys.select { |_, rows| rows.any? { |e| e["status"] == "failed" } }.keys.sort
baseline = File.readlines(baseline_path, chomp: true).reject(&:empty?).sort.uniq

new_failures = failed - baseline
fixed = baseline.select { |key| keys[key]&.all? { |e| e["status"] == "passed" } }

# RSpec's scoped ID distinguishes examples sharing a description. Minitest
# supplies a unique Class#test_name in full_description and has no RSpec ID.
pending_path = File.expand_path("pending/#{target}.txt", __dir__)
known_pending = File.exist?(pending_path) ? File.readlines(pending_path, chomp: true) : []
pending_keys = examples.group_by { |e| "#{normalize.call(e['id'] || e['file_path'])} # #{e['full_description']}" }
pending = pending_keys.select { |_, rows| rows.any? { |e| e["status"] == "pending" } }.keys.sort
new_pending = pending - known_pending
resumed = known_pending.select { |key| pending_keys[key]&.all? { |e| e["status"] == "passed" } }

# Why each baseline entry fails. Kept out of the baseline files themselves
# because REFRESH=1 rewrites those wholesale; see causes.yml for the format.
# An entry matching no cause is one nobody has diagnosed — surfaced below so a
# baseline of understood limitations stays distinguishable from a baseline of
# shrugs.
causes_path = File.expand_path("causes.yml", __dir__)
causes = File.exist?(causes_path) ? YAML.safe_load_file(causes_path) : {}

# Patterns match against the baseline key AND this run's failure message,
# joined. Some causes are only identifiable from the key (which spec file), and
# some only from the message (which exception) — the most discriminating signal
# differs per cause, so both are on the table.
messages = report.fetch("examples").each_with_object({}) do |e, acc|
  next unless e["status"] == "failed"

  acc["#{normalize.call(e['file_path'])} # #{e['full_description']}"] =
    e.dig("exception", "message").to_s.gsub(/\s+/, " ")
end

cause_for = lambda do |key|
  haystack = "#{key}\n#{messages[key]}"
  causes.each do |slug, spec|
    patterns = spec["patterns"] || []
    return slug if patterns.any? { |p| haystack.match?(Regexp.new(p)) }
  end
  nil
end

attributed = Hash.new { |h, k| h[k] = [] }
unattributed = []
(baseline & failed).each do |key|
  slug = cause_for.call(key)
  slug ? attributed[slug] << key : unattributed << key
end

# A strict target's baseline is fully diagnosed, so a known example whose
# message matches no cause now fails for some other reason: treat it as a
# regression instead of letting the baseline hide it.
strict = ENV["STRICT_CAUSES"] == "1"
unexplained = strict ? unattributed : []
failing = !new_failures.empty? || !unexplained.empty? || !new_pending.empty?

# JSON mode: emit the comparison as one machine-readable object and skip the
# human-readable / step-summary output. The cross-target aggregate job
# (real-apps.yml) re-runs this per downloaded report so the roll-up shares this
# script's comparison logic rather than re-deriving it. Exit code is unchanged
# so the mode is also usable as a standalone gate.
if ENV["CHECK_FORMAT"] == "json"
  puts JSON.generate(
    "target" => target,
    "examples" => summary["example_count"].to_i,
    "passed" => passed_count,
    "pending" => pending_count,
    "failed" => failed_count,
    "baseline" => baseline.size,
    "new" => new_failures,
    "new_pending" => new_pending,
    "resumed" => resumed,
    "fixed" => fixed,
    "attributed" => attributed.transform_values(&:size),
    # Per-key attribution, so a caller looking at ONE failing example can name
    # its cause without re-implementing the matcher (script/real-app/spec.sh).
    # The aggregate job reads only the counts above; this is additive.
    "attributions" => attributed.each_with_object({}) { |(slug, keys), acc| keys.each { |k| acc[k] = slug } },
    "unattributed" => unattributed,
    "unexplained" => unexplained
  )
  exit(failing ? 1 : 0)
end

if ENV["REFRESH"] == "1"
  unless new_pending.empty?
    abort "Review newly pending examples before refreshing failures:\n#{new_pending.join("\n")}\n\n" \
          "#{PendingReview.instructions(target)}"
  end

  File.write(baseline_path, failed.empty? ? "" : "#{failed.join("\n")}\n")
  puts "Baseline refreshed: #{baseline_path} (#{failed.size} entries)"
  exit 0
end

outcomes = "#{passed_count} passed, #{pending_count} pending, #{failed_count} failed"
puts "#{target}: #{summary['example_count']} examples, #{outcomes} " \
     "(baseline #{baseline.size}) — #{new_failures.size} new failures, #{new_pending.size} newly pending, " \
     "#{fixed.size} fixed"

step_summary = []
step_summary << "## #{target} — #{outcomes} (baseline #{baseline.size})"

unless new_pending.empty?
  instructions = PendingReview.instructions(target)
  puts "\nNewly pending examples:"
  new_pending.each { |k| puts "  PENDING #{k}" }
  puts "\n#{instructions}"
  step_summary << "\n**#{new_pending.size} newly pending**"
  new_pending.each { |k| step_summary << "- :x: `#{k}`" }
  step_summary << "\n#{instructions}"
end

unless resumed.empty?
  puts "\nPreviously pending examples now passing (remove from #{PendingReview.path(target)}):"
  resumed.each { |k| puts "  PASS #{k}" }
  step_summary << "\n**Previously pending examples now passing** (remove from `#{PendingReview.path(target)}`)"
  resumed.each { |k| step_summary << "- :white_check_mark: `#{k}`" }
end

unless attributed.empty? && unattributed.empty?
  puts "\nKnown failures by cause:"
  step_summary << "\n**Known failures by cause:**"
  attributed.sort_by { |_, keys| -keys.size }.each do |slug, keys|
    confidence = causes.dig(slug, "confidence") || "?"
    hint = causes.dig(slug, "driver_hint")
    puts ["  #{slug.ljust(28)} #{keys.size.to_s.rjust(3)}  (#{confidence})", hint].compact.join(" — ")
    step_summary << ["- `#{slug}` — #{keys.size} (#{confidence})", hint].compact.join(" — ")
  end
  puts "  #{'UNATTRIBUTED'.ljust(28)} #{unattributed.size.to_s.rjust(3)}" unless unattributed.empty?
end

unless unattributed.empty?
  puts "\nNo cause on file (add one to causes.yml):"
  unattributed.each { |k| puts "  ???  #{k}" }
  step_summary << "\n**#{unattributed.size} with no cause on file** (add to `causes.yml`):"
  unattributed.each { |k| step_summary << "- :grey_question: #{k}" }
end

unless fixed.empty?
  puts "\nFixed since baseline (refresh #{File.basename(baseline_path)} to lock in):"
  fixed.each { |k| puts "  PASS #{k}" }
  step_summary << "\n**#{fixed.size} fixed** (refresh the baseline to lock in):"
  fixed.each { |k| step_summary << "- :white_check_mark: #{k}" }
end

unless new_failures.empty?
  puts "\nNEW failures (not in baseline):"
  new_failures.each { |k| puts "  FAIL #{k}" }
  step_summary << "\n**#{new_failures.size} NEW failures:**"
  new_failures.each { |k| step_summary << "- :x: #{k}" }
end

unless unexplained.empty?
  puts "\nKnown examples failing for an undiagnosed reason (STRICT_CAUSES):"
  unexplained.each { |k| puts "  FAIL #{k}" }
  step_summary << "\n**#{unexplained.size} known examples failing for an undiagnosed reason** (STRICT_CAUSES):"
  unexplained.each { |k| step_summary << "- :x: #{k}" }
end

File.write(ENV["GITHUB_STEP_SUMMARY"], "#{step_summary.join("\n")}\n", mode: "a") if ENV["GITHUB_STEP_SUMMARY"]

exit 1 if failing
