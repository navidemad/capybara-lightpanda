# frozen_string_literal: true

require "uri"

module Capybara
  module Lightpanda
    module Report
      # The pre-filled GitHub issue a report links to: the success form when
      # every example passed, the feedback form otherwise. Keys are the field
      # ids of .github/ISSUE_TEMPLATE/*.yml.
      #
      # An issue is public once posted, so the link carries counts, error class
      # names and versions only: no test name, path or page content.
      class Issue
        URL = "https://github.com/navidemad/capybara-lightpanda/issues/new"

        def initialize(summary)
          @summary = summary
        end

        def url
          params = @summary.all_passed? ? success : failure
          "#{URL}?#{URI.encode_www_form(params.compact)}"
        end

        private

        def versions = @summary.versions
        def examples = "#{@summary.total} #{@summary.noun}"

        def success
          {
            template: "it-worked.yml",
            title: "[beta-success] #{examples} pass",
            "what-app": [*app, "#{@summary.total} system #{@summary.noun} (#{@summary.frameworks})"].join(" · "),
            numbers: "#{@summary.count('passed')} / #{@summary.total} passed#{@summary.duration}\n" \
                     "#{@summary.version_line}",
          }
        end

        def failure
          {
            template: "beta-feedback.yml",
            title: "[beta] #{@summary.count('failed')} of #{examples} fail",
            "what-broke": what_broke,
            "rails-version": versions["rails"],
            "ruby-version": versions["ruby"],
            "capybara-version": versions["capybara"],
            "gem-version": versions["gem"],
            "lightpanda-version": versions["lightpanda"],
          }
        end

        def what_broke
          tally = @summary.errors.first(Summary::MAX_ERRORS).map { |name, n| "- #{n} × `#{name}`" }
          [
            "Lightpanda ran #{examples} (#{@summary.frameworks}): #{@summary.counts}#{@summary.duration}.",
            "", *tally, "",
            "<!-- From `capybara-lightpanda report`. Add what a failing test does, if you can. -->",
          ].join("\n")
        end

        def app
          [("Rails #{versions['rails']}" if versions["rails"]), ("Turbo #{versions['turbo']}" if versions["turbo"])]
            .compact
        end
      end
    end
  end
end
