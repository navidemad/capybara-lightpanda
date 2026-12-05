# frozen_string_literal: true

require_relative "../test_helper"

describe "scrolling to an element" do
  let(:session) { TestSessions::Lightpanda }

  after { session.reset_session! }

  it "moves the viewport to an offscreen control before the page reads scrollY" do
    session.visit("/lightpanda/js_test")
    session.execute_script(<<~JS)
      document.body.innerHTML = '<div style="height: 3000px"></div><button>Save</button>';
    JS
    assert_equal 0, session.evaluate_script("window.scrollY")

    session.scroll_to(session.find_button("Save"))

    assert_operator session.evaluate_script("window.scrollY"), :>, 0
  end
end
