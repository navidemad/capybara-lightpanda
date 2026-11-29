# frozen_string_literal: true

require "capybara"

require_relative "capybara/lightpanda/version"
require_relative "capybara/lightpanda/errors"
require_relative "capybara/lightpanda/logger"
require_relative "capybara/lightpanda/options"
require_relative "capybara/lightpanda/binary"
require_relative "capybara/lightpanda/process"
require_relative "capybara/lightpanda/utils/event"
require_relative "capybara/lightpanda/utils/attempt"
require_relative "capybara/lightpanda/utils/wait"
require_relative "capybara/lightpanda/client"
require_relative "capybara/lightpanda/headers"
require_relative "capybara/lightpanda/request_headers"
require_relative "capybara/lightpanda/network"
require_relative "capybara/lightpanda/downloads"
require_relative "capybara/lightpanda/cookies"
require_relative "capybara/lightpanda/keyboard"
require_relative "capybara/lightpanda/mouse"
require_relative "capybara/lightpanda/browser"
require_relative "capybara/lightpanda/auto_scripts"
require_relative "capybara/lightpanda/node"
require_relative "capybara/lightpanda/element_extension"
require_relative "capybara/lightpanda/report"
require_relative "capybara/lightpanda/driver"
require_relative "capybara/lightpanda/cuprite_driver"
require_relative "capybara/lightpanda/railtie" if defined?(Rails::Railtie)

module Capybara
  module Lightpanda
    class << self
      def configure
        yield(options) if block_given?
      end

      def options
        @options ||= Options.new
      end

      def reset_options!
        @options = nil
      end
    end
  end
end

Capybara.register_driver(:lightpanda) do |app|
  Capybara::Lightpanda::Driver.new(app, Capybara::Lightpanda.options.to_h)
end
