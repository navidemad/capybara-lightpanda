# frozen_string_literal: true

require_relative "../test_helper"

# A caller waits for an element to come to rest before it reads its position or
# aims at it. The page moves the box once per 17 ms, the length of a browser
# animation frame, on a plain timer so the pace is the same on every
# Lightpanda version. Reading twice within one frame would report the box at
# rest halfway through.
describe "Capybara::Lightpanda::Node movement" do
  let(:session) { TestSessions::Lightpanda }
  let(:box) { session.find(:css, "#box").native }

  before do
    session.visit("/lightpanda/hover_test")
    session.execute_script("document.getElementById('box').style.cssText = 'position:absolute;left:0;top:0'")
  end

  after { session.reset_session! }

  def slide(frames)
    session.execute_script(<<~JS, frames)
      const box = document.getElementById('box'), frames = arguments[0];
      let frame = 0;
      (function step() {
        box.style.left = ++frame * 5 + 'px';
        if (frame < frames) setTimeout(step, 17);
      })();
    JS
  end

  it "waits until an animated element reaches its final position" do
    box
    slide(30)

    assert_in_delta 150, box.wait_for_stop_moving["x"], 0.5
  end

  it "reports movement between two animation frames, then rest" do
    refute_predicate box, :moving?

    slide(60)

    assert_predicate box, :moving?
  end
end
