# frozen_string_literal: true

require_relative "../test_helper"
require "axe/configuration"
require "axe/matchers/be_axe_clean"

describe "axe-core-capybara" do
  let(:session) { TestSessions::Lightpanda }

  after { session.reset_session! }

  it "reports an unnamed button and accepts the same button once named" do
    previous = Axe::Configuration.instance.legacy_mode
    require "capybara/lightpanda/axe"

    session.visit("/lightpanda/simple")
    session.execute_script('document.body.innerHTML = "<button></button>"')
    matcher = Axe::Matchers.be_axe_clean.checking_only("button-name")
    refute matcher.matches?(session)
    assert_includes matcher.failure_message, "button-name"

    session.execute_script('document.querySelector("button").textContent = "Save"')
    assert Axe::Matchers.be_axe_clean.checking_only("button-name").matches?(session)
  ensure
    Axe::Configuration.instance.legacy_mode = previous
  end
end
