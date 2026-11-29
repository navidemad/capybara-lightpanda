# frozen_string_literal: true

require_relative "../test_helper"

# Browser#wait_for_idle sniffs SNIFF_WINDOW (50 ms) for the main frame's
# navigation start after an action. Lightpanda usually starts a navigation
# within 10 ms of the click, but was measured starting it 60-125 ms later
# (1.0.6), and the click then returned on the page being left:
# `assert_current_path(wait: 0)` read the old URL ~1 run in 3. When the page
# says the action requested a cross-document navigation
# (javascripts/navigation.js), the sniff keeps going for that start, bounded
# so a navigation the page cancels never costs the full timeout.
describe "Browser#wait_for_idle after a requested navigation" do
  let(:browser) do
    b = Capybara::Lightpanda::Browser.allocate
    b.instance_variable_set(:@default_context_event, Capybara::Lightpanda::Utils::Event.new.tap(&:set))
    b.instance_variable_set(:@navigation_event, Capybara::Lightpanda::Utils::Event.new.tap(&:set))
    b.instance_variable_set(:@turbo_event, Capybara::Lightpanda::Utils::Event.new.tap(&:set))
    b.instance_variable_set(:@options, Capybara::Lightpanda::Options.new(timeout: 5))
    b.define_singleton_method(:check_unhandled_modal!) { nil }
    b.define_singleton_method(:wait_for_document_ready) { @document_ready_waited = true }
    b
  end

  def requested!(value)
    browser.define_singleton_method(:navigation_requested?) { value }
  end

  # The browser starts the navigation `start_after` seconds after the action
  # and finishes it `finish_after` later, as the CDP event handlers do.
  def start_navigation(start_after:, finish_after: 0.05)
    nav = browser.instance_variable_get(:@navigation_event)
    Thread.new do
      sleep start_after
      nav.reset
      sleep finish_after
      nav.set
    end
  end

  def timed
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    yield
    Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
  end

  it "waits for a navigation that starts after the sniff window" do
    requested!(true)
    thread = start_navigation(start_after: 0.15)

    elapsed = timed { browser.wait_for_idle }
    thread.join

    assert_operator elapsed, :>=, 0.2, "returned before the late navigation finished"
    assert browser.instance_variable_get(:@document_ready_waited), "did not wait for the new document"
  end

  it "returns after the sniff window when no navigation was requested" do
    requested!(false)

    elapsed = timed { browser.wait_for_idle }

    assert_operator elapsed, :<, 0.2
    assert_nil browser.instance_variable_get(:@document_ready_waited)
  end

  # The read runs in whichever document is current. When the navigation
  # starts during it, the new document answers 0 and the start must still
  # be noticed.
  it "waits for a navigation that starts while the request count is read" do
    nav = browser.instance_variable_get(:@navigation_event)
    browser.define_singleton_method(:navigation_requested?) do
      nav.reset
      Thread.new do
        sleep 0.05
        nav.set
      end
      false
    end

    browser.wait_for_idle

    assert browser.instance_variable_get(:@document_ready_waited), "returned on the page being left"
  end

  it "gives up on a requested navigation that never starts, well before the timeout" do
    requested!(true)

    elapsed = timed { browser.wait_for_idle }

    assert_operator elapsed, :>=, 1.0
    assert_operator elapsed, :<, 2.0
    assert_nil browser.instance_variable_get(:@document_ready_waited)
  end
end
