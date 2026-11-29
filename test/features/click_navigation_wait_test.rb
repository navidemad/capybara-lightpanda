# frozen_string_literal: true

require_relative "../test_helper"

# A click that starts a full navigation must not return until the new
# document is there. Lightpanda emits Page.frameStartedLoading ~5 ms after
# the click but only swaps the execution context when the response lands, so
# a sniff that watched only Runtime.executionContextsCleared returned on the
# OLD page whenever the server took longer than the sniff window — and
# `current_url` / `assert_current_path(wait: 0)` read the page being left.
# Chrome-based drivers wait here; suites migrating from them rely on it.
#
# The /lightpanda/nav_wait/* routes sleep TestApp::NAV_WAIT_DELAY (0.3 s),
# well past the sniff window.
describe "Node#click waits for the navigation it starts" do
  let(:session) { TestSessions::Lightpanda }

  before { session.visit("/lightpanda/nav_wait") }
  after { session.reset_session! }

  it "waits for a slow link target" do
    session.find(:css, "#slow-link").click

    session.assert_current_path("/lightpanda/nav_wait/slow", wait: 0)
    assert_equal "Slow Page", session.title
  end

  it "waits through a slow server-side redirect" do
    session.find(:css, "#redirect-link").click

    session.assert_current_path("/lightpanda/other", wait: 0)
  end

  it "waits for a target=_top link" do
    session.find(:css, "#top-link").click

    session.assert_current_path("/lightpanda/nav_wait/slow", wait: 0)
  end

  it "waits for a window.location assignment from a click handler" do
    session.find(:css, "#js-nav").click

    session.assert_current_path("/lightpanda/nav_wait/slow", wait: 0)
  end

  # The new document is committed (fresh execution context) before its module
  # scripts run. Returning there let the next click land before the page's
  # JS had wired its handlers, and the click was silently lost. Chrome-based
  # drivers wait for the load event.
  it "waits for the new page's module scripts after a link click" do
    session.find(:css, "#module-link").click
    session.find(:css, "#armed").click

    session.assert_selector(:css, "#result", text: "handled")
  end

  it "waits for the new page's module scripts after a form submit" do
    session.find(:css, "#module-submit").click
    session.find(:css, "#armed").click

    session.assert_selector(:css, "#result", text: "handled")
  end

  # Turbo reports activity on the click, goes idle again a few ms later, and
  # the browser loads the link itself (a link outside Turbo Drive). The busy
  # signal used to end the navigation sniff, so the click returned on the
  # page being left.
  it "waits for a link Turbo hands back to the browser" do
    session.find(:css, "#turbo-handback-link").click

    session.assert_current_path("/lightpanda/nav_wait/slow", wait: 0)
  end

  # The other half of the contract: waiting must be gated on a navigation
  # actually starting, or every click on a plain button pays for it.
  it "keeps an inert click fast" do
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    session.find(:css, "#inert").click
    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started

    assert_operator elapsed, :<, 0.1, "inert click took #{(elapsed * 1000).round} ms"
  end

  # Same-document navigations never replace the execution context; if they
  # counted as "navigation started" the click would sit out the full timeout.
  it "does not block on a pushState click" do
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    session.find(:css, "#push").click
    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started

    session.assert_current_path("/lightpanda/nav_wait/pushed", wait: 0)
    assert_operator elapsed, :<, 0.1, "pushState click took #{(elapsed * 1000).round} ms"
  end

  it "does not block on an in-page anchor click" do
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    session.find(:css, "#anchor").click
    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started

    assert_includes session.current_url, "#section"
    assert_operator elapsed, :<, 0.1, "anchor click took #{(elapsed * 1000).round} ms"
  end

  # A failed navigation emits neither a new context nor
  # Page.frameStoppedLoading — only Network.loadingFailed. Missing it would
  # hang every such click for the full driver timeout (10 s here). Since
  # upstream #3843 (10261, in the floor) an error document is committed at the
  # failed URL, as Chrome does.
  it "does not block on a navigation whose request fails" do
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    session.find(:css, "#refused").click
    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started

    assert_operator elapsed, :<, 1, "failed-navigation click took #{(elapsed * 1000).round} ms"
    session.assert_current_path("/unreachable", wait: 0)
    assert session.has_text?("Navigation failed")
    # A real refused connection, not a port the browser blocks before
    # connecting (net::ERR_UNSAFE_PORT from upstream #4430): TestApp::REFUSED_PORT.
    failure = session.driver.browser.network.traffic.reverse.find { |entry| entry[:url].to_s.end_with?("/unreachable") }
    assert_equal "CouldntConnect", failure&.dig(:error)
  end

  # The page's `navigate` request is what extends the sniff to a 1 s grace
  # (javascripts/navigation.js). A request the page cancels or intercepts
  # never starts a navigation; while it stayed counted, each such click took
  # 1 054 ms against 52 ms, on every link of a Navigation API router.
  def click_slow_link_with(navigate_handler)
    session.execute_script("navigation.addEventListener('navigate', function(e) { #{navigate_handler} });")
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    session.find(:css, "#slow-link").click
    Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
  end

  it "does not wait for a navigation the page cancels" do
    elapsed = click_slow_link_with("e.preventDefault();")

    assert_operator elapsed, :<, 0.5, "cancelled-navigation click took #{(elapsed * 1000).round} ms"
    session.assert_current_path("/lightpanda/nav_wait", wait: 0)
  end

  # NavigateEvent.intercept keeps the navigation in the document from
  # upstream #4243 (12199); below it the link navigates and is awaited.
  it "does not wait for a navigation the page intercepts" do
    intercept = "if (e.canIntercept) e.intercept({ handler: function() { return Promise.resolve(); } });"
    elapsed = click_slow_link_with(intercept)

    assert_operator elapsed, :<, 0.5, "intercepted-navigation click took #{(elapsed * 1000).round} ms"
  end
end
