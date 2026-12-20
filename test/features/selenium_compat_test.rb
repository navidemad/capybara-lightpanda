# frozen_string_literal: true

require_relative "../test_helper"

# Selenium-named entry points on Browser/Node.
#
# These exist because real suites put them in *shared* helpers, where a
# NoMethodError takes out every example in the file before any real assertion
# runs — so the cost of missing them is far larger than the one call site
# suggests. All three cases below are lifted from failures in the real-apps
# matrix (run 30116365373):
#
#   browser.logs.get(:browser)  — decidim's `expect_no_js_errors`
#                                 (decidim-dev/.../rspec_support/frontend.rb)
#   browser.execute_async_script — decidim's axe-core matcher, which gates the
#                                 whole shared "accessible page" example group
#   element.native.send_keys    — solidus's return_authorizations_spec.rb
#
# The point of these tests is the *foreign* API shape, not the underlying
# capability (console capture and async evaluation have their own coverage in
# console_logs_test.rb / driver_test.rb). So they assert what the callers
# actually touch: `.level` strings, `.message`, and that a driver node comes
# back from `native`.
describe "Capybara::Lightpanda selenium compatibility" do
  let(:session) { TestSessions::Lightpanda }
  let(:browser) { session.driver.browser }

  after { session.reset_session! }

  it "reads the current computed accessible name from the browser" do
    session.visit("/lightpanda/simple")
    session.execute_script('document.body.innerHTML = `<button aria-label="Save">+</button>`')
    button = session.find("button").native

    assert_equal "Save", button.accessible_name
    session.execute_script('document.querySelector("button").removeAttribute("aria-label")')
    assert_equal "+", button.accessible_name
  end

  describe "Browser#logs" do
    before do
      session.visit("/lightpanda/console_logs")
      Capybara::Lightpanda::Utils::Wait.until(timeout: 2) { browser.console_logs.size >= 3 }
    end

    # The helper's whole contract is `error.level != "SEVERE"` — map the CDP
    # console type onto Selenium's severity vocabulary, not our own.
    it "maps console types onto Selenium severities" do
      entries = browser.logs.get(:browser)

      by_message = entries.to_h { |e| [e.message, e.level] }
      assert_equal "SEVERE", by_message["boom"], entries.inspect
      assert_equal "WARNING", by_message["careful"], entries.inspect
      assert_equal "INFO", by_message["hello 42 false"], entries.inspect
    end

    it "exposes the LogEntry accessors the helper reads" do
      entry = browser.logs.get(:browser).find { |e| e.level == "SEVERE" }

      refute_nil entry, "no SEVERE entry captured: #{browser.logs.get(:browser).inspect}"
      assert_equal "boom", entry.message
      assert_kind_of Numeric, entry.timestamp
      assert_includes entry.to_s, "boom"
    end

    # Selenium's LogEntry#timestamp is epoch milliseconds and helpers print or
    # compare `entry.time`. Lightpanda's CDP timestamp is seconds since the host
    # booted, so passing it through would date every entry in January 1970.
    it "dates entries with the wall clock, as Selenium's LogEntry does" do
      entries = browser.logs.get(:browser)
      refute_empty entries

      entries.each do |entry|
        assert_in_delta Time.now, entry.time, 60, "#{entry.inspect} is not wall-clock epoch ms"
        assert_equal({ "timestamp" => entry.timestamp, "level" => entry.level, "message" => entry.message },
                     entry.as_json)
        assert_equal "#{entry.time} #{entry.level}: #{entry.message}", entry.to_s
      end
    end

    it "orders console output and page errors by when they happened" do
      session.execute_script("setTimeout(function () { throw new Error('late'); }, 50)")
      Capybara::Lightpanda::Utils::Wait.until(timeout: 2) { browser.page_errors.any? }

      assert_equal "late", browser.logs.get(:browser).last.message[/late\z/]
    end

    # Chrome's getLog drains; ours deliberately doesn't, so a helper that reads
    # the log early can't swallow an error a later assertion should have seen.
    it "does not drain the buffer between reads" do
      first = browser.logs.get(:browser)
      refute_empty first
      assert_equal first.map(&:message), browser.logs.get(:browser).map(&:message)
    end

    # A helper probing several Selenium log types must not blow up on the ones
    # that have no analogue here.
    it "returns empty for log types this driver has no source for" do
      assert_empty browser.logs.get(:driver)
      assert_equal [:browser], browser.logs.available_types
    end
  end

  describe "Browser#execute_async_script" do
    # The axe-core shape: the completion callback arrives as the last argument.
    it "resolves through the trailing callback argument" do
      session.visit("/lightpanda/form_test")

      result = browser.execute_async_script(<<~JS)
        var done = arguments[arguments.length - 1];
        setTimeout(function () { done({ ok: true, tag: document.body.tagName }); }, 10);
      JS

      assert_equal({ "ok" => true, "tag" => "BODY" }, result)
    end
  end

  it "queues a click at an offset from the element center and hit-tests the destination" do
    session.visit("/lightpanda/simple")
    session.execute_script <<~JS
      document.body.innerHTML = '<button style="position:fixed;left:100px;top:100px;width:40px;height:40px">Origin</button>';
      window.clicks = [];
      document.addEventListener("click", e => window.clicks.push([e.clientX, e.clientY, e.target.tagName]));
    JS
    actions = browser.action.move_to(session.find("button").native, -60, 10).click
    assert_empty session.evaluate_script("window.clicks")
    actions.perform
    actions.perform
    assert_equal [[60, 130]], session.evaluate_script("window.clicks.map(c => c.slice(0, 2))")
    refute_equal "BUTTON", session.evaluate_script("window.clicks[0][2]")
  end

  it "rejects a foreign pointer target before either session receives input" do
    other = Capybara::Session.new(:lightpanda, TestApp)
    [session, other].each do |page|
      page.visit("/lightpanda/simple")
      page.execute_script <<~JS
        document.body.innerHTML = '<button style="position:fixed;left:100px;top:100px">Target</button>';
        window.events = [];
        for (const type of ["mousemove", "click"]) {
          document.addEventListener(type, () => window.events.push(type));
        }
      JS
    end
    target = other.find("button").native

    assert_raises(ArgumentError) { browser.action.click(target).perform }
    assert_raises(ArgumentError) { browser.action.move_to(target).click.perform }
    assert_empty session.evaluate_script("window.events")
    assert_empty other.evaluate_script("window.events")
  ensure
    other&.driver&.quit
  end

  describe "Browser#execute_cdp" do
    before { session.visit("/lightpanda/form_test") }

    it "sends a raw CDP command against the page session" do
      result = browser.execute_cdp("Runtime.evaluate", expression: "6 * 7", returnByValue: true)

      assert_equal 42, result.dig("result", "value")
    end

    # The point of an escape hatch is reaching CDP without the gem's wrappers.
    # Emulation.setDeviceMetricsOverride is a convenient witness: its effect is
    # readable from the page (`innerWidth`), and here it goes out raw rather
    # than through Browser#set_viewport, which the `ensure` uses to restore it.
    it "sends a raw command whose effect the page sees" do
      browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 640, height: 480)

      assert_equal 640, session.evaluate_script("window.innerWidth")
    ensure
      browser.set_viewport
    end

    # Unknown methods must surface Lightpanda's own error, not a wrapper of
    # ours — otherwise the hatch lies about what the browser supports.
    it "propagates the browser's error for an unknown method" do
      assert_raises(Capybara::Lightpanda::BrowserError) do
        browser.execute_cdp("Nonexistent.method")
      end
    end
  end

  describe "Browser#switch_to" do
    it "acknowledges each observed alert once after JavaScript resumes" do
      session.visit("/lightpanda/form_test")
      session.execute_script("alert('saved'); window.resumed = true")
      assert session.evaluate_script("window.resumed")
      alert = browser.switch_to.alert
      assert_equal "saved", alert.text
      browser.switch_to.alert.accept
      assert_raises(Capybara::ModalNotFound) { alert.accept }
      assert_raises(Capybara::ModalNotFound) { browser.switch_to.alert }
    end

    it "acknowledges an alert closed with dismiss, as with accept" do
      session.visit("/lightpanda/form_test")
      session.execute_script("alert('closing')")
      alert = browser.switch_to.alert
      assert_equal "closing", alert.text
      assert_nil alert.dismiss
      assert_raises(Capybara::ModalNotFound) { alert.dismiss }
      assert_raises(Capybara::ModalNotFound) { browser.switch_to.alert }
    end

    it "keeps repeated notifications distinct and pre-armed alerts out of the queue" do
      session.visit("/lightpanda/form_test")
      session.accept_alert { session.execute_script("alert('wrapped')") }
      assert_raises(Capybara::ModalNotFound) { browser.switch_to.alert }
      session.execute_script("alert('same'); alert('same')")
      first = browser.switch_to.alert
      assert_equal "same", session.accept_alert("same", wait: 0)
      assert_raises(Capybara::ModalNotFound) { first.accept }
      assert_equal "same", browser.switch_to.alert.text
      browser.switch_to.alert.accept
      assert_raises(Capybara::ModalNotFound) { browser.switch_to.alert }
    end

    it "requires a pre-armed response for confirms" do
      session.visit("/lightpanda/form_test")
      refute session.evaluate_script("confirm('continue?')")
      assert_raises(Capybara::NotSupportedByDriverError) { browser.switch_to.alert }
    end
  end

  describe "Node#native" do
    before { session.visit("/lightpanda/form_test") }

    # Regression: Capybara::Driver::Node#native returned the CDP objectId
    # String, so `.native.send_keys` raised NoMethodError on String.
    it "returns the driver node so .native.send_keys works" do
      element = session.find(:css, "#name")
      element.set("Hello")

      assert_kind_of Capybara::Lightpanda::Node, element.native
      element.native.send_keys(" World")

      assert_equal "Hello World", element.value
    end

    # #native returning self would make Capybara::Driver::Node#== recurse
    # forever; our #== overrides it and must keep comparing by node identity.
    it "keeps node equality intact" do
      one = session.find(:css, "#name")
      same = session.find(:css, "#name")
      other = session.find(:css, "#readonly-input")

      assert_equal one.base, same.base
      refute_equal one.base, other.base
    end
  end
end

describe "Selenium keyboard focus" do
  let(:session) { TestSessions::Lightpanda }

  after { session.reset_session! }

  it "resolves the active element after Tab and sends input to it" do
    session.visit("/lightpanda/simple")
    session.execute_script('document.body.innerHTML = "<input id=first><input id=second>"')
    browser = session.driver.browser
    target = browser.switch_to
    browser.action.send_keys(:tab).perform
    assert_equal "first", target.active_element.attribute("id")
    browser.action.send_keys(:tab).perform
    target.active_element.send_keys("hello")
    assert_equal "hello", session.find("#second").value
  end
end
