# frozen_string_literal: true

require_relative "../test_helper"

# A link clicked inside an iframe navigates that iframe, not the whole page.
#
# WHY THIS MATTERS: `CLICK_JS` runs in the top document's context even for a
# node in an iframe. When it navigated links itself, `click_link` inside
# `within_frame` replaced the whole page, `#fragment` links included. The
# browser follows the click now, in the link's own frame, and
# `target="_top"` / `"_parent"` still leave it.
describe "Capybara::Lightpanda link clicks inside an iframe" do
  let(:session) { TestSessions::Lightpanda }

  after { session.reset_session! }

  before { session.visit("/lightpanda/with_versioned_frame") }

  it "navigates the frame and leaves the page around it in place" do
    page_url = session.current_url

    session.within_frame("versioned-frame") do
      session.click_link("Next")
      assert session.has_css?("#version", text: "v2")
    end

    assert_equal page_url, session.current_url
    assert session.has_css?("#versioned-frame", wait: 0)
  end

  it "follows a fragment link within the frame's own document" do
    page_url = session.current_url

    session.within_frame("versioned-frame") do
      session.click_link("Jump")
      assert_equal "#bottom", URI(session.driver.frame_url).fragment&.prepend("#")
      assert session.has_css?("#version", text: "v1", wait: 0)
    end

    assert_equal page_url, session.current_url
  end

  it "navigates the top page for a target=_top link" do
    session.within_frame("versioned-frame") { session.click_link("Leave frame") }

    assert session.has_title?("Frame v2")
    assert session.has_no_css?("#versioned-frame")
  end
end
