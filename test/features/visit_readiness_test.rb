# frozen_string_literal: true

require_relative "../test_helper"

# `visit` must not return before the page's own scripts ran: Stimulus, Turbo
# and Bootstrap's data-api load as module scripts, and an action sent before
# they wire their handlers is lost. go_to waits 2 s for Page.loadEventFired,
# then polls document.readyState. Since Lightpanda #4554 (11988) the document
# is `interactive` from the end of parsing, while deferred and module scripts
# are still pending, so `interactive` alone no longer proves the page ran.
#
# The other half: a page whose load event never comes (a subresource that
# hangs) must still count as loaded once DOMContentLoaded has fired, or
# every such visit costs the whole timeout.
describe "Browser#go_to readiness fallback" do
  let(:session) { TestSessions::Lightpanda }

  after { session.reset_session! }

  it "lets a load callback finish its fetch before the first click in each document" do
    session.visit("/lightpanda/visit_wait/initial_fetch")
    2.times do |iteration|
      session.refresh if iteration.positive?
      button = session.find(:css, "button")
      button.click

      assert_equal "ready", button.text
    end
  end

  it "waits for a module script that arrives after the load-event wait" do
    session.visit("/lightpanda/visit_wait/late_module")

    assert_equal "ran", session.evaluate_script("document.getElementById('result').textContent"),
                 "visit returned while the module script was still pending"
  end

  it "returns once DOMContentLoaded fired when the load event is held back" do
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    session.visit("/lightpanda/visit_wait/slow_iframe")
    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started

    assert_operator elapsed, :<, TestApp::VISIT_IFRAME_DELAY - 2,
                    "visit waited for the held-back load event (#{elapsed.round(2)} s)"
    assert_equal "ready", session.find(:css, "#ready").text
  end

  # From Lightpanda #5022 (13027, in 1.0.8) a visit to another fragment of
  # the current page stays in the document, like Chrome: only
  # Page.navigatedWithinDocument follows, never the main frame's
  # frameStoppedLoading. Waiting on the load alone made every such visit
  # (anchor links, hash routers) cost the 2 s wait before the readyState
  # poll. On 1.0.7 the visit reloads the page and returns at once.
  it "returns promptly from a visit to a fragment of the current page" do
    session.visit("/lightpanda/visit_wait/fragment")
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    session.visit("/lightpanda/visit_wait/fragment#section")
    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started

    assert_operator elapsed, :<, 1, "the fragment visit waited out the load fallback (#{elapsed.round(2)} s)"
    assert session.current_url.end_with?("/lightpanda/visit_wait/fragment#section"), session.current_url
  end

  # From Lightpanda #5455 (13773) a 204 keeps the current document, like
  # Chrome: no main-frame load follows and the URL never changes, so the visit
  # cost the whole timeout. Older browsers commit an empty page at the new URL.
  it "returns promptly from a visit answered by 204 No Content" do
    session.visit("/lightpanda/visit_wait/fragment")
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    session.visit("/lightpanda/visit_wait/no_content")
    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started

    assert_operator elapsed, :<, 1, "the visit waited for a load that never comes (#{elapsed.round(2)} s)"

    session.visit("/lightpanda/visit_wait/fragment")

    assert_equal "Section", session.find(:css, "#section").text
  end

  # The replaced visit fails too, but the page that replaces it still has to
  # load before the next action.
  it "waits for the page that replaces the visited one" do
    session.visit("/lightpanda/visit_wait/leaves_soon")
    session.visit("/lightpanda/visit_wait/replaced")

    assert session.evaluate_script("document.getElementById('replacement') !== null"),
           "visit returned before the replacement page loaded"
  end

  # Lightpanda reports an iframe's load as Page.loadEventFired, without a
  # frameId. Taking it for the page's own load let `visit` return while a
  # deferred script was still pending, and the next click hit a page whose
  # handlers weren't attached (forem's comment dropdown, real-apps 2026-11-16).
  it "does not take an iframe's load event for the page's" do
    session.visit("/lightpanda/visit_wait/fast_iframe")

    assert_equal "ran", session.evaluate_script("document.getElementById('result').textContent"),
                 "visit returned on the iframe's load, before the page's deferred script ran"
  end

  # Same events after a click: an iframe's DOMContentLoaded or load must not
  # end the wait for the new page, or the next action can be lost on it.
  it "does not end a click navigation on an iframe's events" do
    session.visit("/lightpanda/visit_wait/link_to_fast_iframe")
    session.find(:css, "#go").click

    assert_equal "ran", session.evaluate_script("document.getElementById('result')?.textContent"),
                 "the click returned on the iframe's events, before the page's deferred script ran"
  end
end
