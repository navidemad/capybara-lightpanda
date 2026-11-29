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

  it "releases on the pressed element when a handler inserts a new button" do
    session.execute_script(<<~JS)
      document.body.insertAdjacentHTML('beforeend',
        '<div id="wrapper"><span id="original">Press</span></div>');
      const wrapper = document.getElementById('wrapper');
      const order = document.getElementById('order');
      for (const type of ['mousedown', 'mouseup', 'click']) {
        wrapper.addEventListener(type, event => {
          order.textContent += type + ':' + event.target.id + ' ';
          if (type === 'mousedown') {
            wrapper.insertAdjacentHTML('afterbegin', '<button id="other">Other action</button>');
          }
        });
      }
    JS

    session.find("#wrapper").click(delay: 0.05)

    assert_equal "mousedown:original mouseup:original click:original", session.find("#order").text
  end

  it "completes a navigation started by the press" do
    session.execute_script(<<~JS)
      document.getElementById('hold').addEventListener('mousedown', () => {
        location.href = '/lightpanda/click_position';
      });
    JS

    session.find("#hold").click(delay: 0.2)

    assert_equal "/lightpanda/click_position", session.current_path
  end

  it "waits for a slow navigation that starts while the button is held" do
    session.execute_script(<<~JS)
      document.getElementById('hold').addEventListener('mousedown', () => {
        location.href = '/lightpanda/nav_wait/slow';
      });
    JS

    session.find("#hold").click(delay: 0.1)

    session.assert_current_path("/lightpanda/nav_wait/slow", wait: 0)
  end

  it "opens the context menu on press, before a delayed release" do
    session.find(:css, "#hold").right_click(delay: 0.4)

    assert_equal "deleted", session.find(:css, "#result").text
    assert_equal "mousedown contextmenu mouseup", session.find(:css, "#order").text
  end
end
