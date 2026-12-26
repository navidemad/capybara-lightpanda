# frozen_string_literal: true

require_relative "../test_helper"

# After a stream render, Turbo's withPreservedFocus waits one animation frame,
# then gives focus back to the element that had it before the render. The
# driver focuses a field in one CDP call and types in later ones, so a
# restoration landing in between sent the keys to the other field: "hell" in
# one, "o" in the other (Cuprite #410). Real Turbo bundle; the fixture holds
# the animation frame so that the restoration always lands in that gap.
describe "Typing while Turbo restores focus" do
  let(:session) { TestSessions::Lightpanda }

  before do
    session.visit("/lightpanda/probe/turbo_focus")
    session.find(:css, "#a").click
  end

  after { session.reset_session! }

  def value(id)
    session.evaluate_script("document.getElementById(arguments[0]).value", id)
  end

  def render_stream(*args)
    session.execute_script("renderStream.apply(null, arguments)", *args)
  end

  it "types send_keys into its own field" do
    field = session.find(:css, "#keys")
    render_stream("keys")

    field.send_keys("hello")

    assert_equal ["", "drafthello"], [value("a"), value("keys")]
  end

  # The last character of a length-limited field is a real key.
  it "types the last character of a set on a length-limited field into that field" do
    field = session.find(:css, "#max")
    render_stream("max")

    field.set("hello")

    assert_equal ["", "hello"], [value("a"), value("max")]
  end

  # The page above restores focus too, which takes it away from the <iframe>.
  it "types into an iframe while the page around it restores focus" do
    session.execute_script(<<~JS)
      var frame = document.createElement("iframe");
      frame.id = "frame";
      frame.srcdoc = "<input id='inner'>";
      document.body.append(frame);
    JS
    session.within_frame("frame") do
      field = session.find(:css, "#inner")
      session.execute_script("parent.renderStream('frame')")

      field.send_keys("hello")

      assert_equal "hello", field.value
    end
    assert_equal "", value("a")
  end

  # The wait must not cost the caret rule: a field that already had focus
  # continues where the caret is, although Turbo took its focus in between.
  it "keeps the caret of a field that already had focus" do
    render_stream("out")
    session.execute_script("var k = document.getElementById('keys'); k.focus(); k.setSelectionRange(2, 2)")

    session.send_keys("X")

    assert_equal ["", "drXaft"], [value("a"), value("keys")]
  end

  it "keeps the caret of an editing host that already had focus" do
    render_stream("out")
    session.execute_script(<<~JS)
      var editor = document.getElementById("editor");
      editor.focus();
      getSelection().collapse(editor.querySelector("p").firstChild, 2);
    JS

    session.send_keys("X")

    assert_equal ["", "drXaft"], [value("a"), session.find(:css, "#editor").text]
  end

  # The stream replaces the focused field while the driver waits. Turbo
  # focuses the replacement by id, so page-level keys belong there.
  it "types page-level keys into the replacement of the focused field" do
    session.find(:css, "#swapped").click
    render_stream("out", "swap", '<input id="swapped">')

    session.send_keys("hello")

    assert_equal ["", "hello"], [value("a"), value("swapped")]
  end

  # A one-digit-per-field code moves focus on purpose after every key: the
  # driver must follow the page there, not put focus back.
  it "follows focus that the page moves while typing" do
    session.find(:css, "#otp1").send_keys("123")

    assert_equal %w[1 2 3], [value("otp1"), value("otp2"), value("otp3")]
  end

  it "follows focus that the page moves while typing after a stream render" do
    field = session.find(:css, "#otp1")
    render_stream("otp1")

    field.send_keys("123")

    assert_equal ["", "1", "2", "3"], [value("a"), value("otp1"), value("otp2"), value("otp3")]
  end

  # A page that freezes its animation frames never restores focus.
  it "types after a bounded wait when the animation frame never comes" do
    field = session.find(:css, "#keys")
    session.execute_script(<<~JS)
      window.requestAnimationFrame = function() { return 0; };
      Turbo.renderStreamMessage('<turbo-stream action="update" target="out"><template>x</template></turbo-stream>');
    JS

    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    field.send_keys("hello")

    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 3
    assert_equal "drafthello", value("keys")
  end
end
