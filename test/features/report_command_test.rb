# frozen_string_literal: true

require_relative "../test_helper"
require "stringio"
require "capybara/lightpanda/cli"

# `capybara-lightpanda report` is the whole ask we make of a beta tester: one
# command, then a link. These run it against two tiny real suites, because the
# promises that matter can only break at the seams with the test framework:
# the numbers must cover the examples that drove Lightpanda and no others, and
# nothing that names the tester's app may reach the public issue link.
describe "capybara-lightpanda report" do
  def self.fixture(name) = File.expand_path("../fixtures/report/#{name}", __dir__)

  def report(*command)
    out = StringIO.new
    status = nil
    capture_subprocess_io { status = Capybara::Lightpanda::CLI.run(["report", "--", *command], out: out) }
    [status, out.string]
  end

  def link_in(output) = URI.decode_www_form_component(output[%r{https://github\.com/\S+}])

  { "Minitest" => ["ruby", fixture("minitest_suite.rb")],
    "RSpec" => ["bundle", "exec", "rspec", fixture("rspec_suite_spec.rb")], }.each do |framework, command|
    describe "on a #{framework} suite" do
      before { @status, @output = report(*command) }

      it "counts the examples that opened a page, not the one that never did" do
        assert_includes @output, "Lightpanda ran 2 examples: 1 passed, 1 failed"
      end

      it "names the error class, which is what lets us group reports" do
        assert_includes @output, "1 × Capybara::ElementNotFound"
      end

      it "exits with the suite's failure, so a CI step wrapping it still fails" do
        refute_equal 0, @status
      end

      it "keeps test names and page content out of the link" do
        link = link_in(@output)

        assert_includes link, "template=beta-feedback.yml"
        refute_match(/acme|billing|secret|fails|fixtures/i, link)
      end

      it "fills in the versions the form asks for" do
        link = link_in(@output)

        assert_includes link, "gem-version=#{Capybara::Lightpanda::VERSION}"
        assert_match(/lightpanda-version=\d/, link)
      end
    end
  end
end
