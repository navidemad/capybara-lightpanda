# frozen_string_literal: true

module Capybara
  module Lightpanda
    class Browser
      # JS dialog handling via Lightpanda's LP.handleJavaScriptDialog
      # pre-arm model (PR #2261): accept/dismiss are sent BEFORE the
      # triggering action; Page.javascriptDialogOpening supplies the text.
      module Modals
        # -- Modal/Dialog Support --
        # Lightpanda's JS dialogs (alert/confirm/prompt) are driven via the
        # `LP.handleJavaScriptDialog` pre-arm model (PR #2261, nightly ≥5900):
        # the client sends `LP.handleJavaScriptDialog {accept, promptText}`
        # BEFORE the action that triggers the dialog, and the response is
        # consumed when the dialog opens. `Page.javascriptDialogOpening` still
        # fires, so we capture the message text for `find_modal`. Single-shot:
        # `pending_dialog_response` is one slot, so a second pre-arm before
        # the first dialog opens overwrites the first.

        def prepare_modals
          return if @modal_handler_installed

          enable_page_events

          on("Page.javascriptDialogOpening") do |params|
            entry = { type: params["type"], message: params["message"] }
            @modal_messages_mutex.synchronize do
              entry[:recorded_alert] = !@modal_armed && entry[:type] == "alert"
              @modal_messages << entry
              @modal_arrived.broadcast
              # The pre-arm slot is single-shot on both sides: Lightpanda
              # consumes its stashed response on this dialog, so we consume
              # ours. No pre-arm in flight means Lightpanda just applied its
              # silent default — remember it for the main thread; raising here
              # would only die inside the subscriber.
              if @modal_armed
                @modal_armed = false
              else
                @unhandled_modal ||= entry
              end
            end
          end

          @modal_handler_installed = true
        end

        def accept_modal(_type, text: nil)
          prepare_modals
          params = { accept: true }
          params[:promptText] = text if text
          arm_modal { page_command("LP.handleJavaScriptDialog", **params) }
        end

        def dismiss_modal(_type)
          prepare_modals
          arm_modal { page_command("LP.handleJavaScriptDialog", accept: false) }
        end

        # Surface a dialog that opened with no pre-arm. Called from the main
        # thread after every action that can open one (Browser#wait_for_idle,
        # #go_to). Warns by default; raises when the driver was built with
        # `raise_on_unhandled_modal: true`. Either way the dialog is already
        # gone — Lightpanda's default resolved it.
        def check_unhandled_modal!
          entry = @modal_messages_mutex.synchronize do
            e = @unhandled_modal
            @unhandled_modal = nil
            e
          end
          return unless entry

          message = unhandled_modal_message(entry)
          raise UnhandledModalError, message if @options.raise_on_unhandled_modal

          warn "[capybara-lightpanda] #{message}"
        end

        # `type` is accepted for the error message only: like Selenium (where
        # alert/confirm are indistinguishable) and other CDP drivers (whose
        # dialog handler accepts whatever fires), we deliberately do NOT
        # reject a dialog whose reported type differs from the one Capybara
        # asked for. Real suites wrap `data-confirm` deletes in `accept_alert`
        # (e.g. solidus admin) and expect it to work; only the message text is
        # matched.
        #
        # The dialog handler signals @modal_arrived, so a dialog is claimed the
        # moment its event is processed instead of on the next 50 ms poll
        # (cuprite #394). The wait releases the mutex, which is what lets the
        # handler on the message thread queue the entry.
        def find_modal(type, text: nil, wait: options.timeout)
          regexp = text.is_a?(Regexp) ? text : (text && Regexp.new(Regexp.escape(text.to_s)))
          claimed, last_seen_message = wait_for_modal_message(regexp, Utils::Wait.deadline(wait))
          return claimed[:message] if claimed

          disarm_modal
          raise_modal_not_found(type, text, last_seen_message)
        end

        def recorded_alert
          @modal_messages_mutex.synchronize do
            entry = @modal_messages.find { |item| item[:recorded_alert] } || @modal_messages.first
            raise Capybara::ModalNotFound, "No recorded alert" unless entry
            unless entry[:recorded_alert]
              raise Capybara::NotSupportedByDriverError,
                    "Use a pre-armed accept_confirm or accept_prompt for this dialog"
            end

            RecordedAlert.new(entry[:message]) do
              @modal_messages_mutex.synchronize do
                index = @modal_messages.index { |item| item.equal?(entry) }
                raise Capybara::ModalNotFound, "Alert already consumed" unless index

                @modal_messages.delete_at(index)
              end
            end
          end
        end

        def accept_recorded_alert(text: nil, wait: options.timeout)
          regexp = text.is_a?(Regexp) ? text : (text && Regexp.new(Regexp.escape(text.to_s)))
          entry, last = wait_for_modal_message(regexp, Utils::Wait.deadline(wait), recorded: true)
          return entry[:message] if entry

          raise_modal_not_found(:alert, text, last)
        end

        class RecordedAlert
          attr_reader :text

          def initialize(text, &acknowledge)
            @text = text
            @acknowledge = acknowledge
          end

          def accept
            @acknowledge.call
            nil
          end

          # A plain alert() has one button and JavaScript has already resumed,
          # so Selenium's dismiss can only acknowledge it, as accept does.
          # Suites closing an alert with switch_to.alert.dismiss raised
          # NoMethodError.
          alias dismiss accept
        end

        private

        # The dialog find_modal claims must come from the block about to run,
        # so anything queued before the arm (a dialog nobody wrapped, already
        # reported as unhandled) is dropped here. Kept, it satisfied the next
        # accept_* even when that block opened no dialog at all.
        def arm_modal
          @modal_messages_mutex.synchronize do
            @modal_messages.clear
            @modal_armed = true
          end
          yield
        end

        # find_modal gave up while still armed: the block opened no dialog, and
        # Lightpanda still holds the pre-armed answer for the next one — a
        # dialog nobody wrapped would get it silently. LP has no command to
        # clear the slot, so overwrite it with Lightpanda's own default
        # (confirm false, prompt null) and stop claiming it: that next dialog
        # then behaves, and is reported, exactly as if nothing had been armed.
        def disarm_modal
          armed = @modal_messages_mutex.synchronize do
            was = @modal_armed
            @modal_armed = false
            was
          end
          page_command("LP.handleJavaScriptDialog", accept: false) if armed
        rescue Error
          nil # the session is gone; ModalNotFound is the error worth raising
        end

        LIGHTPANDA_DIALOG_DEFAULTS = {
          "confirm" => "cancelled it",
          "prompt" => "answered null",
          "beforeunload" => "cancelled it",
        }.freeze
        private_constant :LIGHTPANDA_DIALOG_DEFAULTS

        def unhandled_modal_message(entry)
          with_text = entry[:message] ? " with text `#{entry[:message]}`" : ""
          default = LIGHTPANDA_DIALOG_DEFAULTS.fetch(entry[:type].to_s, "dismissed it")
          "A #{entry[:type]} dialog#{with_text} opened, but the action was not wrapped in " \
            "accept_alert / accept_confirm / dismiss_confirm / accept_prompt / dismiss_prompt " \
            "— Lightpanda #{default} by default"
        end

        # Claims the first queued dialog matching `regexp` (any dialog when
        # nil), waiting on @modal_arrived until `deadline`. Returns
        # [entry, nil] on a match, or [nil, last queued message] at the
        # deadline, the latter only for the ModalNotFound diagnostic. The
        # loop re-checks after every wake-up: a broadcast can be for a dialog
        # that doesn't match, and ConditionVariable#wait may wake spuriously.
        def wait_for_modal_message(regexp, deadline, recorded: false)
          @modal_messages_mutex.synchronize do
            loop do
              index = @modal_messages.index do |m|
                (!recorded || m[:recorded_alert]) && (regexp.nil? || m[:message].to_s.match?(regexp))
              end
              return [@modal_messages.delete_at(index), nil] if index

              remaining = Utils::Wait.remaining(deadline)
              return [nil, @modal_messages.last&.dig(:message)] if remaining.zero?

              @modal_arrived.wait(@modal_messages_mutex, remaining)
            end
          end
        end

        def raise_modal_not_found(type, text, last_seen_message)
          if last_seen_message
            raise Capybara::ModalNotFound,
                  "Unable to find #{type} modal with #{text} - found '#{last_seen_message}' instead."
          end
          raise Capybara::ModalNotFound, "Unable to find modal dialog#{" with #{text}" if text}"
        end

        private :prepare_modals
      end
    end
  end
end
