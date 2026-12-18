# frozen_string_literal: true

require "axe-capybara"

# Axe's partial runner opens a second window to combine frame results.
# Lightpanda has one window, so use axe.run in the current document.
Axe::Configuration.instance.legacy_mode = true
