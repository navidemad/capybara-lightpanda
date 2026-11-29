# frozen_string_literal: true

# Shared by the two suites `capybara-lightpanda report` is tested against.
require "bundler/setup"
require "capybara"
require "capybara-lightpanda"

Capybara.server = :puma, { Silent: true }
Capybara.app = ->(_env) { [200, { "content-type" => "text/html" }, ["<h1>Secret Acme dashboard</h1>"]] }
Capybara.default_driver = :lightpanda
Capybara.default_max_wait_time = 0.2
