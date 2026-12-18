# frozen_string_literal: true

# axe-core-capybara's own entry file requires selenium-webdriver, which a
# Lightpanda bundle may not have. The configuration is all this needs.
require "axe/configuration"

# Axe's partial runner opens a second window to combine frame results.
# Lightpanda has one window, so use axe.run in the current document.
Axe::Configuration.instance.legacy_mode = true
