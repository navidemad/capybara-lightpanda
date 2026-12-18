# frozen_string_literal: true

require_relative "../test_helper"
require "open3"
require "rbconfig"

# Apps moving to Lightpanda often drop selenium-webdriver from their bundle.
# The opt-in axe setup and the Selenium-shaped cookie helpers must still load
# and raise errors a caller can rescue without Selenium. The test process has
# Selenium loaded, so each check runs in a fresh Ruby.
describe "Lightpanda without selenium-webdriver" do
  def run_ruby(script)
    lib = File.expand_path("../../lib", __dir__)
    out, status = Open3.capture2e(RbConfig.ruby, "-I", lib, "-e", script)
    assert status.success?, out
    out
  end

  it "loads the axe opt-in without loading Selenium" do
    out = run_ruby(<<~RUBY)
      require "capybara-lightpanda"
      require "capybara/lightpanda/axe"
      print [Axe::Configuration.instance.legacy_mode, defined?(::Selenium).inspect].join(" ")
    RUBY
    assert_equal "true nil", out
  end

  it "raises the gem's cookie errors when Selenium is absent" do
    out = run_ruby(<<~RUBY)
      require "capybara-lightpanda"
      browser = Struct.new(:frame_url).new("http://child.example.test/")
      manager = Capybara::Lightpanda::Browser::SeleniumCompat::Manager.new(browser)
      begin
        manager.add_cookie(name: "tenant", value: "acme", domain: "other.test")
      rescue Capybara::Lightpanda::InvalidCookieDomainError => e
        print e.message
      end
    RUBY
    assert_equal 'Cookie domain "other.test" does not cover child.example.test', out
  end
end
