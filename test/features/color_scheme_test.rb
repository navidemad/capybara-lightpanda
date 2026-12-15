# frozen_string_literal: true

require_relative "../test_helper"

describe "Color scheme stylesheets" do
  # Solidus links the same admin stylesheet under both color schemes.
  # Losing both sheets exposes the hidden shipping form and makes Name ambiguous.
  it "finds only the visible Name field when a stylesheet depends on the color scheme" do
    html = <<~HTML
      <!doctype html>
      <link rel="stylesheet" href="/admin.css" media="(prefers-color-scheme: light)">
      <link rel="stylesheet" href="/admin.css" media="(prefers-color-scheme: dark)">
      <label>Name <input id="billing"></label>
      <label class="hidden">Name <input id="shipping"></label>
    HTML
    app = lambda do |env|
      if env["PATH_INFO"] == "/admin.css"
        [200, { "content-type" => "text/css" }, [".hidden { display: none }"]]
      else
        [200, { "content-type" => "text/html" }, [html]]
      end
    end
    session = Capybara::Session.new(:lightpanda, app)
    session.visit("/")

    assert_equal 2, session.all(:field, "Name", visible: :all).size
    browser = session.driver.browser
    supported = if browser.nightly_build
                  browser.nightly_build >= Gem::Version.new("13198")
                else
                  browser.release && browser.release > Gem::Version.new("1.0.9")
                end
    skip "Color scheme media queries need Lightpanda #5128 (build 13198)" unless supported

    assert_equal "billing", session.find_field("Name")[:id]
  ensure
    session&.driver&.quit
  end
end
