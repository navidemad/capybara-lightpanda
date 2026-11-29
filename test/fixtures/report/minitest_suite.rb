# frozen_string_literal: true

require_relative "app"
require "minitest/autorun"
require "capybara/minitest"

class AcmeBillingTest < Minitest::Test
  include Capybara::DSL
  include Capybara::Minitest::Assertions

  def teardown = Capybara.reset_sessions!

  def test_page_passes
    visit "/"

    assert_text "Secret Acme dashboard"
  end

  def test_page_fails
    visit "/"
    find("#missing")
  end

  def test_never_opens_a_page
    assert_equal 2, 1 + 1
  end
end
