# frozen_string_literal: true

require "capybara"
require "capybara-lightpanda"

Capybara::Lightpanda.configure { |config| config.browser_path = ENV.fetch("LIGHTPANDA_PATH") } if ENV["LIGHTPANDA_PATH"]

app = lambda do |_env|
  [200, { "content-type" => "text/html" }, ['<button onclick="this.textContent=42">Compute</button>']]
end
session = Capybara::Session.new(:lightpanda, app)
begin
  session.visit("/")
  session.click_button("Compute")
  raise "Click did not update the page" unless session.has_button?("42")

  puts "Local visit, JavaScript click and DOM assertion passed (browser #{session.driver.browser.version})"
ensure
  session.driver.quit
end
