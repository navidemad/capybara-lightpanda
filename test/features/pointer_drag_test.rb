# frozen_string_literal: true

require_relative "../test_helper"

# Drag libraries that aren't HTML5 (Dragula, jQuery UI, jsTree, SortableJS's
# fallback) follow the pointer: they need a trusted press on the item, moves
# with the button held, and a release over the drop spot, hit-tested against
# layout. drag_to raised NotImplementedError for them; it now drives CDP mouse
# input between the two elements' centers.
describe "Capybara::Lightpanda::Node#drag_to a pointer-driven list" do
  let(:session) { TestSessions::Lightpanda }

  before { session.visit("/lightpanda/pointer_sortable") }
  after { session.reset_session! }

  it "moves the item to where it is released" do
    session.execute_script(<<~JS)
      window.presses = [];
      document.addEventListener('mousedown', event => {
        window.presses.push([event.target.id, event.isTrusted]);
      });
    JS
    session.find(:css, "#c").drag_to(session.find(:css, "#a"))

    assert_equal [["c", true]], session.evaluate_script("window.presses")
    assert_equal %w[C A B], session.all(:css, "#list li").map(&:text)
  end
end
