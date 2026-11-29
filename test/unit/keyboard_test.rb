# frozen_string_literal: true

require_relative "../test_helper"

# Captures Input.* CDP params so tests can assert the exact key events the
# browser would receive.
class FakeKeyboardBrowser
  attr_reader :events

  def initialize
    @events = []
  end

  def prepare_user_input; end

  def page_command(method, **params)
    @events << [method, params]
    {}
  end
end

describe Capybara::Lightpanda::Keyboard do
  let(:browser) { FakeKeyboardBrowser.new }
  let(:keyboard) { Capybara::Lightpanda::Keyboard.new(browser) }

  def key_events
    browser.events.filter_map { |method, params| params if method == "Input.dispatchKeyEvent" }
  end

  # Issue #222. A key in the chord that raises (an unknown key name here; a
  # CDP timeout in the wild) used to skip the release: Shift's keyDown went out
  # with no keyUp, and page code tracking modifier state saw it stuck down.
  describe "when a key in the chord raises" do
    it "still releases the held modifiers, then re-raises" do
      assert_raises(ArgumentError) { keyboard.type(:shift, :no_such_key) }

      assert_equal([%w[keyDown Shift], %w[keyUp Shift]], key_events.map { |e| [e[:type], e[:key]] })
    end

    it "releases an array group's modifiers too" do
      assert_raises(ArgumentError) { keyboard.type(%i[ctrl no_such_key]) }

      assert_equal %w[keyUp Control], key_events.last.values_at(:type, :key)
    end

    it "keeps the original error when the release fails as well" do
      browser.define_singleton_method(:page_command) do |method, **params|
        raise Capybara::Lightpanda::DeadBrowserError, "gone" if params[:type] == "keyUp"

        @events << [method, params]
        {}
      end

      assert_raises(ArgumentError) { keyboard.type(:shift, :no_such_key) }
    end
  end

  describe "#type" do
    # MODIFIERS has always advertised :ctrl (Capybara's send_keys spelling),
    # but KEYS lacked the entry — send_keys(:ctrl, "a") crashed with
    # NoMethodError on nil instead of typing. The alias must stay paired,
    # like :command/:meta.
    it "accepts :ctrl as a modifier (held form)" do
      keyboard.type(:ctrl, "a")

      down = key_events.first
      assert_equal "keyDown", down[:type]
      assert_equal "Control", down[:key]

      modified = key_events.find { |e| e[:modifiers] }
      assert_equal 2, modified[:modifiers]

      up = key_events.last
      assert_equal %w[keyUp Control], [up[:type], up[:key]]
    end

    it "accepts :ctrl inside an array group" do
      keyboard.type([:ctrl, "a"])

      assert(key_events.any? { |e| e[:key] == "Control" && e[:type] == "keyDown" })
      assert(key_events.any? { |e| e[:modifiers] == 2 })
      assert_equal %w[keyUp Control], key_events.last.values_at(:type, :key)
    end

    # Ctrl/Meta chords are commands; since upstream #3542 (build 9580)
    # Lightpanda inserts any keyDown `text`, so carrying it typed a stray
    # character. The key itself must still be named for shortcut handlers.
    it "sends no text for a Ctrl chord, but still names the key" do
      keyboard.type([:ctrl, "a"])

      chord = key_events.find { |e| e[:type] == "keyDown" && e[:modifiers] == 2 }
      assert_equal "a", chord[:key]
      refute chord.key?(:text), "a Ctrl chord must not carry text"
    end

    it "sends no text for a Meta chord" do
      keyboard.type([:meta, "c"])

      chord = key_events.find { |e| e[:type] == "keyDown" && e[:modifiers] == 4 }
      refute chord.key?(:text)
    end

    it "keeps text for a Shift chord — Shift changes the character, it is not a command" do
      keyboard.type([:shift, "a"])

      chord = key_events.find { |e| e[:type] == "keyDown" && e[:modifiers] == 8 }
      assert_equal "A", chord[:text]
    end

    it "applies shift mapping to held-modifier chars" do
      keyboard.type(:shift, "1")

      modified = key_events.find { |e| e[:modifiers] && e[:type] == "keyDown" }
      assert_equal "!", modified[:key]
      assert_equal "1", modified[:unmodifiedText]
    end

    # Suites are written against Selenium, whose Keys.encode types any key
    # that is not a Symbol or an Array as its to_s. A real-app spec's
    # `send_keys [1, :tab]` used to drop the 1 and send only the Tab, so the
    # field never changed and its change listener had nothing to report.
    it "types an Integer in an array group, before the key that follows it" do
      keyboard.type([1, :tab])

      insert_one = browser.events.index { |_, params| params[:type] == "keyDown" && params[:text] == "1" }
      tab_down = browser.events.index { |method, params| method == "Input.dispatchKeyEvent" && params[:key] == "Tab" }
      refute_nil insert_one, "the 1 was dropped"
      assert insert_one < tab_down, "the 1 must be typed before the Tab moves focus away"
    end

    it "types a top-level Integer as its digits" do
      keyboard.type(42)

      typed = key_events.filter_map { |params| params[:text] if params[:type] == "keyDown" }
      assert_equal %w[4 2], typed
    end

    it "types nothing for nil" do
      keyboard.type(nil, [nil, :tab])

      assert_equal(%w[Tab Tab], key_events.map { |e| e[:key] })
    end

    # A beta suite's table filter listened on `keyup` and never ran: plain
    # text went through Input.insertText, which fires `input` and no key
    # event. A character a US keyboard types must reach the page as a key
    # press, naming the physical key Chrome names.
    it "types a US-layout character as a key press, not as inserted text" do
      keyboard.type("a!")

      assert_equal(
        [["keyDown", "a", "KeyA", 65, "a"], ["keyUp", "a", "KeyA", 65, "a"],
         ["keyDown", "!", "Digit1", 49, "!"], ["keyUp", "!", "Digit1", 49, "!"],],
        key_events.map { |e| e.values_at(:type, :key, :code, :windowsVirtualKeyCode, :text) }
      )
      refute(browser.events.any? { |method, _| method == "Input.insertText" })
    end

    # No US key produces these, so there is no honest key event to send: they
    # are inserted the way an IME or a paste would.
    it "inserts a character no US key produces as text" do
      keyboard.type("é")

      assert_equal([["Input.insertText", { text: "é" }]], browser.events)
    end

    # chromedriver and Ferrum type "\n" as Enter. As inserted text it vanished
    # from an input with no Enter keydown, so `send_keys("query\n")` neither
    # ran an Enter handler nor submitted the form.
    it "types a newline as the Enter key" do
      keyboard.type("\n")

      events = key_events.map { |e| e.values_at(:type, :key, :code) }
      assert_equal [%w[keyDown Enter Enter], %w[keyUp Enter Enter]], events
      assert_equal "\r", key_events.first[:text]
      refute(browser.events.any? { |method, _| method == "Input.insertText" })
    end

    it "raises ArgumentError (not NoMethodError) for an unknown key symbol" do
      error = assert_raises(ArgumentError) { keyboard.type(:no_such_key) }
      assert_includes error.message, ":no_such_key"
    end

    it "releases array-grouped modifiers before the next argument — they don't leak" do
      keyboard.type([:shift, "a"], "b")

      # "b" arrives after the Shift keyUp, as an unmodified key press.
      shift_up_index = browser.events.index do |method, params|
        method == "Input.dispatchKeyEvent" && params[:type] == "keyUp" && params[:key] == "Shift"
      end
      insert_b_index = browser.events.index do |_, params|
        params[:type] == "keyDown" && params[:text] == "b" && !params[:modifiers]
      end
      assert shift_up_index < insert_b_index, "Shift release must precede the unmodified 'b'"
    end
  end

  describe ".shifted" do
    it "maps digits to their US-keyboard shifted symbols" do
      assert_equal "!", Capybara::Lightpanda::Keyboard.shifted("1")
      assert_equal "@", Capybara::Lightpanda::Keyboard.shifted("2")
      assert_equal ")", Capybara::Lightpanda::Keyboard.shifted("0")
    end

    it "maps punctuation to shifted symbols" do
      assert_equal "_", Capybara::Lightpanda::Keyboard.shifted("-")
      assert_equal "+", Capybara::Lightpanda::Keyboard.shifted("=")
      assert_equal "?", Capybara::Lightpanda::Keyboard.shifted("/")
      assert_equal "~", Capybara::Lightpanda::Keyboard.shifted("`")
    end

    it "uppercases letters via String#upcase fallback" do
      assert_equal "A", Capybara::Lightpanda::Keyboard.shifted("a")
      assert_equal "Z", Capybara::Lightpanda::Keyboard.shifted("z")
    end

    it "passes characters with no shifted variant through unchanged" do
      assert_equal " ", Capybara::Lightpanda::Keyboard.shifted(" ")
    end
  end
end
