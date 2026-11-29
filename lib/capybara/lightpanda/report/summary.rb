# frozen_string_literal: true

require "json"
require_relative "issue"

module Capybara
  module Lightpanda
    module Report
      # Turns the lines a run recorded into what `capybara-lightpanda report`
      # prints. Test names and locations are printed on the terminal only; what
      # goes into the link is Issue's business.
      class Summary
        MAX_ERRORS = 8
        MAX_FAILED = 20

        def self.load(dir, seconds: nil)
          lines = Dir[File.join(dir, "*.jsonl")].flat_map { |file| File.readlines(file, chomp: true) }
          new(lines.filter_map { |line| parse(line) }, seconds: seconds)
        end

        def self.parse(line)
          JSON.parse(line)
        rescue JSON::ParserError
          nil # a worker killed mid-write leaves a cut line
        end

        def initialize(records, seconds: nil)
          @records = records
          @seconds = seconds
        end

        def empty? = @records.empty?
        def total = @records.size
        def count(status) = @records.count { |record| record["status"] == status }
        def all_passed? = !empty? && count("failed").zero?

        def errors
          @records.select { |record| record["status"] == "failed" }
                  .map { |record| record["error"] || "unknown error" }
                  .tally.sort_by { |name, n| [-n, name] }
        end

        def versions
          @versions ||= @records.each_with_object({}) { |record, all| all.merge!(record["versions"] || {}) }
        end

        def to_s
          return no_examples if empty?

          [headline, *error_lines, *failed_lines, "", "Versions: #{version_line}", "", *send_lines].join("\n")
        end

        def issue_url = Issue.new(self).url

        def counts
          parts = ["#{count('passed')} passed", "#{count('failed')} failed"]
          parts << "#{count('skipped')} skipped" if count("skipped").positive?
          parts.join(", ")
        end

        def duration = @seconds ? " (#{@seconds.round(1)} s, boot included)" : ""
        def noun = total == 1 ? "example" : "examples"
        def frameworks = @records.filter_map { |record| record["framework"] }.uniq.sort.join(", ")

        def version_line
          { "Rails" => "rails", "Turbo" => "turbo", "Ruby" => "ruby", "Capybara" => "capybara",
            "capybara-lightpanda" => "gem", "Lightpanda" => "lightpanda", }
            .filter_map { |label, key| "#{label} #{versions[key]}" if versions[key] }
            .push(versions["platform"]).compact.join(" · ")
        end

        private

        def no_examples
          <<~TEXT.chomp
            No example visited a page with Lightpanda, so there is nothing to report.
            Check that your suite picks the :lightpanda driver when BROWSER=lightpanda:
            https://navidemad.github.io/capybara-lightpanda/docs/#install
          TEXT
        end

        def headline
          "Lightpanda ran #{total} #{noun}: #{counts}#{duration}."
        end

        def error_lines
          return [] if errors.empty?

          ["", "Failures by error:", *errors.first(MAX_ERRORS).map { |name, n| "  #{n} × #{name}" }]
        end

        def failed_lines
          failed = @records.select { |record| record["status"] == "failed" }.map { |record| record["id"] }
          return [] if failed.empty?

          more = failed.size - MAX_FAILED
          ["", "Failed (shown here only, not in the link):", *failed.first(MAX_FAILED).map { |id| "  #{id}" },
           *("  … and #{more} more" if more.positive?),]
        end

        def send_lines
          [
            "Send this result (a pre-filled GitHub issue; you read it before you post it):",
            "  #{issue_url}",
            "The link holds the counts, the error classes and the versions. No test name, path or page content.",
          ]
        end
      end
    end
  end
end
