# frozen_string_literal: true

module Capybara
  module Lightpanda
    class Browser
      # Navigation lifecycle: go_to / back / forward / refresh and the
      # Page.loadEventFired + readyState-polling machinery behind them
      # (keep the polling fallback — see .agents/rules/driver-invariants.md).
      module Navigation
        # Navigation with readyState fallback.
        #
        # Lightpanda may never fire Page.loadEventFired on complex JS pages
        # (lightpanda-io/browser#1801, #1832). When the event times out,
        # we poll document.readyState as a fallback.
        #
        # Page.navigate is sent asynchronously because Lightpanda may not
        # return the command result until the page is fully loaded (unlike
        # Chrome which returns immediately with frameId/loaderId). If we
        # waited synchronously, the readyState fallback would never be
        # reached on pages that fail to fully load.
        #
        # Uses a single shared deadline so the worst-case wait is 1x timeout,
        # not 2x (lightpanda-io/browser#1849).
        #
        # `referrer:` (Ferrum 0.21) sends a Referer with this navigation only,
        # over one set through `headers.add(permanent: false)`.
        def go_to(url, wait: true, referrer: nil)
          enable_page_events

          result = if wait
                     wait_for_page_load(url, referrer: referrer)
                   else
                     page_command("Page.navigate", **navigation_params(url, referrer))
                   end
          check_unhandled_modal!
          yield result if block_given?
        end
        alias goto go_to

        # Back/forward go through the page's own History API, like the
        # browser's buttons: an entry created by `pushState` is restored in
        # the same document (JS state kept, `popstate` fired synchronously),
        # while an entry from another document starts a real navigation that
        # `wait_for_idle` sniffs and waits out. CDP's
        # `Page.navigateToHistoryEntry` is not an option — Lightpanda reloads
        # the document even for a `pushState` entry. Both are no-ops at either
        # end of the session history.
        def back
          traverse_history("history.back()")
        end

        def forward
          traverse_history("history.forward()")
        end

        def refresh
          wait_for_navigation { page_command("Page.reload") }
        end
        alias reload refresh

        # Observe an outstanding or upcoming main-frame load, including a
        # same-URL reload. Ferrum's return value is truthy even on expiry.
        def wait_for_reload(timeout = 1) # rubocop:disable Naming/PredicateMethod
          enable_page_events
          with_main_frame_load("Page.navigatedWithinDocument") { |loaded| loaded.wait(timeout) }
          true
        end

        # Ferrum 0.21's await_navigation: runs the block and waits until the
        # page it reloads or navigates to has loaded (the main frame's load, or
        # a same-document navigation). Returns true, or nil when `timeout`
        # (the browser timeout by default) passes first. With `watch:`, returns
        # true at once when nothing navigates within that many seconds, for an
        # action that may or may not navigate.
        def await_navigation(watch: nil, timeout: nil)
          raise ArgumentError, "await_navigation needs a block that starts the navigation" unless block_given?

          enable_page_events
          deadline = monotonic_time + (timeout || @options.timeout)
          started = Utils::Event.new
          start_handler = proc { |params| started.set if main_frame_navigation_start?(params) }
          client = @client
          client.on("Page.frameStartedNavigating", &start_handler)
          begin
            with_main_frame_load("Page.navigatedWithinDocument") do |loaded|
              yield
              return true if watch && !navigation_seen?(started, loaded, [monotonic_time + watch, deadline].min)

              loaded.wait([deadline - monotonic_time, 0].max) || nil
            end
          ensure
            client.off("Page.frameStartedNavigating", start_handler)
          end
        end

        def await_navigation!(watch: nil, timeout: nil, &)
          await_navigation(watch: watch, timeout: timeout, &) ||
            raise(TimeoutError, "Navigation did not finish within #{timeout || @options.timeout}s")
        end

        # Ferrum 0.21 delegates these to the page's downloads.
        def await_download(timeout: Downloads::DEFAULT_AWAIT_TIMEOUT, &)
          downloads.await_download(timeout: timeout, &)
        end

        def await_download!(timeout: Downloads::DEFAULT_AWAIT_TIMEOUT, &)
          downloads.await_download!(timeout: timeout, &)
        end

        private

        def navigation_seen?(started, loaded, until_time)
          loop do
            return true if started.set? || loaded.set?
            return false if monotonic_time >= until_time

            sleep 0.02
          end
        end

        def navigation_params(url, referrer = nil)
          { url: url, referrer: referrer || headers&.referrer }.compact
        end

        def wait_for_page_load(url, referrer: nil, retried: false)
          deadline = nil
          result = @client.observe_async_command("Page.navigate", navigation_params(url, referrer),
                                                 session_id: @session_id) do |send|
            deadline = run_navigation(same_document_url: url, &send)
          end
          return result unless @client.closed?

          handle_navigation_crash(url, deadline, referrer: referrer, retried: retried)
        end

        # Lightpanda may kill the WebSocket or crash during complex page
        # navigation (lightpanda-io/browser#1849, #1854). Reconnect and
        # retry once. If the retry also crashes, raise a clear error
        # instead of leaving the client in a dead state.
        def handle_navigation_crash(url, deadline, referrer:, retried:)
          if @client.closed? && !retried
            begin
              reconnect
              remaining = deadline - monotonic_time
              if remaining.positive?
                # Equivalent of re-entering go_to without leaking the retry
                # bookkeeping into its public signature. enable_page_events is
                # needed again: reconnect's clear_session_state reset the flag.
                enable_page_events
                return wait_for_page_load(url, referrer: referrer, retried: true)
              end
            rescue DeadBrowserError
              raise
            rescue StandardError
              # reconnect itself failed (process won't restart, port stuck, etc.).
              # Fall through to the raise below — a second immediate reconnect
              # attempt would just duplicate the failure we already swallowed.
            end
          end

          return unless @client.closed?

          raise DeadBrowserError, "Lightpanda crashed navigating to #{url}#{crash_output}"
        end

        # The browser's own last words, when we spawned it: a panic or an
        # assertion only ever shows up on its stderr.
        def crash_output
          lines = @process&.output&.last(20)
          return "" if lines.nil? || lines.empty?

          "\nLast Lightpanda output:\n#{lines.join("\n")}"
        end

        def safe_current_url
          current_url
        rescue StandardError
          nil
        end

        # Wait for a navigation triggered by the given block.
        # Uses the same loadEventFired + readyState fallback as go_to.
        def wait_for_navigation(&)
          enable_page_events
          run_navigation(&)
        end

        def traverse_history(expression)
          page_command("Runtime.evaluate", expression: expression)
          wait_for_idle
        end

        # Common navigation lifecycle shared by `wait_for_page_load` (fresh
        # `Page.navigate`) and `wait_for_navigation` (reload).
        # Subscribes to the main frame's load, runs the trigger, waits briefly
        # for it, falls back to readyState polling for the remaining budget.
        # The load is Page.frameStoppedLoading for the main frame, which
        # Lightpanda sends right after Page.loadEventFired: that one carries no
        # frameId and comes for every frame, so an iframe that loaded first
        # made `visit` return while the page's deferred scripts were pending
        # (forem's comment dropdown; visit_readiness_test.rb).
        # The handler is unsubscribed via `ensure` so a raising trigger doesn't
        # leak a subscription onto the next navigation. Returns the deadline so
        # the caller can decide whether to attempt crash recovery.
        #
        # `same_document_url` (go_to only) also ends the wait on a main-frame
        # Page.navigatedWithinDocument to that URL: from Lightpanda #5022
        # (13027, in 1.0.8) a Page.navigate to another fragment of the current
        # page stays in the document and never stops loading, as in Chrome.
        # Only that URL counts, so a pushState the old page runs while a
        # cross-document visit is in flight can't end its wait early.
        #
        # A 204 or 205 reply keeps the current document from Lightpanda #5455
        # (13773), as in Chrome. The frame never stops loading and the poll waits
        # for a new URL, so only the aborted document request ends the wait. A
        # navigation replaced by another one fails with a different error
        # ("Shutdown"): the wait must go on until the replacement has loaded.
        def run_navigation(same_document_url: nil)
          starting_url = safe_current_url
          deadline = monotonic_time + @options.timeout
          with_main_frame_load(same_document_url: same_document_url) do |loaded|
            yield

            unless loaded.wait([2, @options.timeout].min)
              remaining = deadline - monotonic_time
              poll_ready_state(remaining, loaded_event: loaded, starting_url: starting_url) if remaining.positive?
            end
          end
          deadline
        end

        NAVIGATION_ABORTED = "net::ERR_ABORTED"
        private_constant :NAVIGATION_ABORTED

        def with_main_frame_load(*additional_events, same_document_url: nil)
          loaded = Utils::Event.new
          handlers = load_end_checks(additional_events, same_document_url).map do |event, ended|
            [event, proc { |params| loaded.set if ended.call(params) }]
          end
          client = @client
          handlers.each { |event, handler| client.on(event, &handler) }
          begin
            yield loaded
          ensure
            handlers.each { |event, handler| client.off(event, handler) }
          end
        end

        # The events that can end a main-frame load, each with the check its
        # params must pass.
        def load_end_checks(additional_events, same_document_url)
          main_frame = ->(params) { params["frameId"] == @target_id }
          checks = ["Page.frameStoppedLoading", *additional_events].map { |event| [event, main_frame] }
          if same_document_url
            checks << ["Page.navigatedWithinDocument",
                       ->(params) { main_frame.call(params) && params["url"] == same_document_url },]
          end
          checks << ["Network.loadingFailed", method(:navigation_aborted?)]
        end

        def navigation_aborted?(params)
          params["requestId"] == @navigation_request_id && params["errorText"] == NAVIGATION_ABORTED
        end

        # Poll document.readyState as a fallback when Page.loadEventFired
        # doesn't fire (keep it — see .agents/rules/driver-invariants.md).
        # When starting_url is provided, the poll ignores
        # readyState values from the old page (e.g. about:blank reports
        # "complete" while the new page is still loading in the background).
        def poll_ready_state(timeout, loaded_event: nil, starting_url: nil)
          # Use a short per-evaluation timeout because Lightpanda may block
          # all commands while navigating. Without this, a single evaluate()
          # call would consume the entire @options.timeout, making the poll
          # loop effectively a single attempt.
          poll_cmd_timeout = [timeout / 5.0, 2].max

          Utils::Wait.until(timeout: timeout, interval: 0.1) do
            loaded_event&.set? || @client.closed? || page_ready?(poll_cmd_timeout, starting_url)
          end
        rescue TimeoutError
          # Expected — readyState fallback exhausted its budget. The caller
          # (run_navigation) keeps going and lets handle_navigation_crash
          # decide whether the session is recoverable.
        end

        # `d` says whether DOMContentLoaded has fired, read from the navigation
        # timing entry (null when the page has none). Since Lightpanda #4554
        # (11988) readyState is `interactive` from the end of parsing, while
        # deferred and module scripts (Stimulus, Turbo) are still pending;
        # DOMContentLoaded waits for them. Legacy `performance.timing` can't
        # stand in: Lightpanda keeps every field at 0.
        POLL_STATE_JS = <<~JS.delete("\n")
          (function(){
          var p=window.performance,e=p&&p.getEntriesByType?p.getEntriesByType("navigation")[0]:null;
          return{r:document.readyState,u:location.href,d:e?e.domContentLoadedEventStart>0:null}
          })()
        JS
        private_constant :POLL_STATE_JS

        def page_ready?(cmd_timeout, starting_url)
          response = @client.command(
            "Runtime.evaluate",
            { expression: POLL_STATE_JS, returnByValue: true, awaitPromise: true },
            session_id: @session_id,
            timeout: cmd_timeout
          )
          state = response.dig("result", "value")
          return false unless state

          url_changed = starting_url.nil? || state["u"] != starting_url
          url_changed && ready_state_loaded?(state["r"], state["d"])
        rescue Error
          false
        end

        # `interactive` still counts once DOMContentLoaded fired: a page whose
        # load event never comes (a hanging subresource) is usable then, and
        # must not cost the whole timeout. Without a timing entry, trust it.
        def ready_state_loaded?(ready_state, dom_content_loaded)
          return true if ready_state == "complete"

          ready_state == "interactive" && dom_content_loaded != false
        end
      end
    end
  end
end
