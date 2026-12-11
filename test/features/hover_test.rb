# frozen_string_literal: true

require_relative "../test_helper"

describe "Capybara::Lightpanda::Node#hover" do
  let(:session) { TestSessions::Lightpanda }

  before { session.visit("/lightpanda/hover_test") }
  after { session.reset_session! }

  it "fires a mouseover event on the hovered element" do
    assert_empty session.find(:css, "#log").text

    session.find(:css, "#box").hover

    assert_equal "mouseover-fired", session.find(:css, "#log").text
  end

  # Regression guard: hover used to dispatch `mouseover` only. `mouseenter`
  # doesn't bubble, so a `mouseenter->menu#open` Stimulus action (the dominant
  # hover-menu idiom, and what Floating UI / tippy bind) never fired and the
  # menu stayed closed with no error — the failure surfaced far away, as
  # ElementNotFound on the menu item.
  it "also fires a mouseenter event, which does not bubble" do
    assert_empty session.find(:css, "#enter_log").text

    session.find(:css, "#box").hover

    assert_equal "mouseenter-fired", session.find(:css, "#enter_log").text
  end

  # Lightpanda #4984 (12925, in 1.0.8) matches CSS :hover against the native
  # pointer target, so a menu that only a stylesheet `:hover` rule reveals
  # opens under `hover`. The docs claim it for the default browser.
  it "reveals content shown only by a CSS :hover rule" do
    browser = session.driver.browser
    supported = if browser.nightly_build
                  browser.nightly_build >= Gem::Version.new("12925")
                else
                  browser.release && browser.release >= Gem::Version.new("1.0.8")
                end
    skip "CSS :hover matching needs Lightpanda 1.0.8 or nightly 12925" unless supported
    assert session.has_no_css?("#reveal", visible: true, wait: 0)

    session.find(:css, "#box").hover

    assert session.has_css?("#reveal", visible: true, text: "revealed")
  end

  it "waits for a hidden target to become visible and delivers a trusted hover" do
    session.execute_script(<<~JS)
      const button = document.getElementById("outside");
      button.hidden = true;
      button.addEventListener("mouseenter", event => { button.dataset.entered = event.isTrusted; });
    JS
    button = session.find_button("Outside", visible: :all)
    refute button.visible?

    session.using_wait_time(2) do
      session.execute_script('setTimeout(() => { document.getElementById("outside").hidden = false; }, 300);')
      button.hover
    end

    assert_equal "true", button["data-entered"]
  end

  it "brings an offscreen control into reach before moving the pointer" do
    session.execute_script(<<~JS)
      document.body.innerHTML = '<div style="height:3000px"></div><button>Save</button>';
      document.querySelector("button").onmouseenter = e => { window.entered = e.isTrusted; };
    JS
    session.find_button("Save").hover

    assert session.evaluate_script("window.entered")
  end

  it "sends trusted boundary events as the pointer enters and leaves the box" do
    session.execute_script(<<~JS)
      window.boundaries = [];
      const box = document.getElementById("box");
      for (const type of ["mouseenter", "mouseleave"]) {
        box.addEventListener(type, event => window.boundaries.push([type, event.isTrusted]));
      }
    JS

    session.find(:css, "#box").hover
    session.find(:css, "#box").hover
    session.find_button("Outside").hover

    assert_equal [["mouseenter", true], ["mouseleave", true]], session.evaluate_script("window.boundaries")
  end
end
