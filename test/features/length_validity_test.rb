# frozen_string_literal: true

require_relative "../test_helper"

# minlength/maxlength only judge a value the user typed (HTML: "last changed
# by a user edit"). fill_in wrote `.value` from script, so a too-short value
# stayed valid: `have_field(valid: false)` failed and a form's "too short"
# message never showed. Typing the last character marks the value as edited.
describe "Capybara::Lightpanda::Node#set on a length-limited field" do
  let(:session) { TestSessions::Lightpanda }

  before { session.visit("/lightpanda/length_validity") }
  after { session.reset_session! }

  def validity(id)
    session.evaluate_script("[document.getElementById('#{id}').validity.tooShort, " \
                            "document.getElementById('#{id}').checkValidity()]")
  end

  it "makes a value shorter than minlength invalid" do
    session.fill_in("code", with: "abc")

    assert_equal "abc", session.find_field("code").value
    assert_equal [true, false], validity("code")
    assert session.has_field?("code", valid: false)
  end

  it "keeps a long enough value valid" do
    session.fill_in("code", with: "abcd")

    assert_equal [false, true], validity("code")
  end

  it "fires one keydown, input, keyup and change, as before" do
    session.fill_in("code", with: "abcd")
    session.fill_in("free", with: "xy")

    assert_equal "code:keydown code:input code:keyup code:change " \
                 "free:keydown free:input free:keyup free:change",
                 session.find(:css, "#log").text
  end

  it "still truncates to maxlength" do
    session.fill_in("code", with: "abcdefgh")

    assert_equal "abcdef", session.find_field("code").value
  end
end
