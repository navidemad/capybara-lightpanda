# frozen_string_literal: true

require_relative "../test_helper"

# A link opens where its target says: a named iframe, a new window, or what the
# page's <base target> names.
#
# WHY THIS MATTERS: the click also navigated the link's own window, unless the
# link itself said target="_blank". A link into an iframe (a preview pane, an
# embedded editor) replaced the page under test, and from Lightpanda 1.0.11 a
# link under <base target="_blank"> did so after opening its window, so the
# server saw two requests.
describe "Capybara::Lightpanda clicks on links with a target" do
  let(:session) { TestSessions::Lightpanda }
  let(:page_path) { "/lightpanda/link_targets" }

  after { session.reset_session! }

  def loads
    TestApp.settings.link_target_loads
  end

  def wait_for_load
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 5
    sleep 0.01 while loads.zero? && Process.clock_gettime(Process::CLOCK_MONOTONIC) < deadline
  end

  # Builds before the browser read <base target> open such a link in its own window.
  def skip_without_base_target
    browser = session.driver.browser
    supported = if browser.nightly_build
                  browser.nightly_build >= Gem::Version.new("13442")
                else
                  browser.release >= Gem::Version.new("1.0.11")
                end
    skip "Lightpanda ignores <base target> before 1.0.11" unless supported
  end

  it "loads a link into the iframe it names and keeps the page" do
    session.visit(page_path)
    session.click_link("Show in frame")

    session.within_frame("results") { assert session.has_css?("#destination") }
    assert_equal page_path, session.current_path
    assert_equal 1, loads
  end

  it "keeps the page when the link opens a new window" do
    session.visit(page_path)
    session.click_link("Open in new window")
    wait_for_load

    assert_equal page_path, session.current_path
    assert_equal 1, loads
  end

  it "opens a link once, in a new window, under a base target of _blank" do
    session.visit("#{page_path}?base=_blank")
    skip_without_base_target
    session.click_link("Follow the base target")
    wait_for_load

    assert_equal page_path, session.current_path
    assert_equal 1, loads
  end

  it "loads a link into the iframe the base target names" do
    session.visit("#{page_path}?base=results")
    skip_without_base_target
    session.click_link("Follow the base target")

    session.within_frame("results") { assert session.has_css?("#destination") }
    assert_equal page_path, session.current_path
    assert_equal 1, loads
  end
end
