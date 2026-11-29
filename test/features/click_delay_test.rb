# frozen_string_literal: true

require_relative "../test_helper"

# click(delay:) holds the button down between press and release, as Selenium
# and Cuprite do. Press-and-hold confirm buttons and long-press menus measure
# that time; dispatching mouseup in the same tick as mousedown made them
# unreachable from a test.
describe "Capybara::Lightpanda::Node#click delay" do
  let(:session) { TestSessions::Lightpanda }

  before { session.visit("/lightpanda/press_and_hold") }
  after { session.reset_session! }

  it "holds the button down for the delay" do
    session.find(:css, "#hold").click(delay: 0.4)

    assert_equal "deleted", session.find(:css, "#result").text
    assert_equal "mousedown mouseup click", session.find(:css, "#order").text
  end

  it "releases at once without a delay" do
    session.find(:css, "#hold").click

    assert_equal "hold longer", session.find(:css, "#result").text
  end

  it "opens the context menu on press, before a delayed release" do
    session.find(:css, "#hold").right_click(delay: 0.4)

    assert_equal "deleted", session.find(:css, "#result").text
    assert_equal "mousedown contextmenu mouseup", session.find(:css, "#order").text
  end
end
