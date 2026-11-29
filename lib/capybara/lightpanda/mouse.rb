# frozen_string_literal: true

module Capybara
  module Lightpanda
    # Trusted CDP mouse input in viewport CSS pixels.
    class Mouse
      BUTTONS = { left: 1, right: 2, middle: 4, back: 8, forward: 16 }.freeze

      def initialize(browser)
        @browser = browser
        reset
      end

      def reset
        @x = @y = 0
        @held = []
      end

      def move(x:, y:, steps: 1) # rubocop:disable Naming/MethodParameterName
        raise ArgumentError, "steps must be a positive integer" unless steps.is_a?(Integer) && steps.positive?

        from_x = @x
        from_y = @y
        1.upto(steps) do |i|
          cx = from_x + ((x - from_x) * i.fdiv(steps))
          cy = from_y + ((y - from_y) * i.fdiv(steps))
          dispatch("mouseMoved", cx, cy, @held.last || :none, @held)
          @x = cx
          @y = cy
        end
        self
      end

      def down(button: :left, count: 1)
        button = button.to_sym
        BUTTONS.fetch(button)
        held = @held | [button]
        dispatch("mousePressed", @x, @y, button, held, clickCount: count)
        @held = held
        self
      end

      def up(button: :left, count: 1)
        button = button.to_sym
        BUTTONS.fetch(button)
        held = @held - [button]
        dispatch("mouseReleased", @x, @y, button, held, clickCount: count)
        @held = held
        self
      end

      private

      def dispatch(type, client_x, client_y, button, held, **)
        @browser.page_command("Input.dispatchMouseEvent", type: type, x: client_x, y: client_y, button: button.to_s,
                                                          buttons: held.sum { |key| BUTTONS.fetch(key) }, **)
      end
    end
  end
end
