# frozen_string_literal: true

require_relative "../test_helper"

# A click carries the pointer position. Seek bars, sliders, canvas editors and
# image maps read `clientX`/`clientY` to decide what the click means; when
# every click reported 0,0 they all acted as if clicked at the far left edge,
# whatever `x:`/`y:` the test passed. The position comes from the element's
# rect: its center by default, as a real pointer.
describe "Capybara::Lightpanda::Node#click pointer position" do
  let(:session) { TestSessions::Lightpanda }

  before { session.visit("/lightpanda/click_position") }

  after do
    session.reset_session!
    Capybara.w3c_click_offset = true
  end

  it "clicks the middle of the element by default" do
    session.find(:css, "#bar").click

    assert_equal "50%", session.find(:css, "#seek").text
  end

  it "offsets from the center when w3c_click_offset is on" do
    Capybara.w3c_click_offset = true
    session.find(:css, "#bar").click(x: 100, y: 0)

    assert_equal "75%", session.find(:css, "#seek").text
  end

  it "offsets from the top-left corner when w3c_click_offset is off" do
    Capybara.w3c_click_offset = false
    session.find(:css, "#bar").click(x: 100, y: 10)

    assert_equal "25%", session.find(:css, "#seek").text
  end
end
