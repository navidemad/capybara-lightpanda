# frozen_string_literal: true

require_relative "app"
require "capybara/rspec"

RSpec.describe "Acme billing", type: :feature do
  it "passes on a page" do
    visit "/"

    expect(page).to have_text("Secret Acme dashboard")
  end

  it "fails on a page" do
    visit "/"
    find("#missing")
  end

  it "never opens a page" do
    expect(1 + 1).to eq(2)
  end
end
