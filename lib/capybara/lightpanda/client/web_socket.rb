# frozen_string_literal: true

require "json"
require "socket"
require "uri"
require "websocket/driver"

require_relative "../utils/attempt"
require_relative "../utils/wait"

module Capybara
  module Lightpanda
    class Client
      class WebSocket
        # One cap for both directions. Process#build_args raises Lightpanda's
        # inbound cap (--cdp-max-message-size, 1 MiB by default) to this, and
        # the reader takes messages up to the same size. Left at
        # websocket-driver's 64 MiB default, a 64–100 MiB result the browser
        # was willing to send killed the session (ferrum #739).
        MAX_MESSAGE_SIZE = 100 * 1024 * 1024
        MAX_MESSAGE_SIZE_LABEL = "#{MAX_MESSAGE_SIZE / 1024 / 1024} MiB".freeze
        # Bytes per read. A large result arrives in fewer reads and parser calls
        # than at 4 KB: about 30% less time for 5 MB.
        READ_CHUNK_SIZE = 64 * 1024
        # Close code for a message over a side's size limit (RFC 6455 §7.4.1).
        MESSAGE_TOO_BIG = 1009
        # websocket-driver's text for a frame over max_length (hybi.rb).
        FRAME_TOO_LARGE = "WebSocket frame length too large"

        attr_reader :url, :messages

        # Why the connection died, when it says more than "closed": set for a
        # message over MAX_MESSAGE_SIZE either way. Client and send_message
        # append it to their DeadBrowserError, which otherwise reads as a crash.
        attr_reader :close_reason

        # A DeadBrowserError for `text`, naming close_reason when there is one.
        def dead_error(text)
          DeadBrowserError.new([text, close_reason].compact.join(": "))
        end

        # The transport opens a TCP socket directly and cannot negotiate TLS.
        def self.endpoint_uri(url)
          uri = URI.parse(url)
          if uri.scheme == "ws" && uri.host && !uri.host.empty? && !uri.fragment && (1..65_535).cover?(uri.port)
            return uri
          end

          raise ArgumentError, "ws_url: requires a ws:// endpoint with a host and valid port (TLS is unsupported)"
        rescue URI::InvalidURIError
          raise ArgumentError, "ws_url: requires a valid ws:// endpoint"
        end

        def initialize(url, options)
          @url = url
          @options = options
          @logger = options.logger
          @socket = nil
          @driver = nil
          @thread = nil
          @status = :closed
          @messages = Queue.new
          @driver_mutex = Mutex.new
          @close_reason = nil

          connect
        end

        # The frame must be sent by `deadline` (monotonic seconds; Client#command
        # passes the command's own deadline) or within `timeout` seconds; both
        # nil fall back to options.timeout. A frame still queued behind the
        # socket lock at the deadline wrote nothing, so it raises TimeoutError
        # and the connection stays usable; one cut off mid-write kills the
        # connection (see #write).
        def send_message(message, timeout: nil, deadline: nil)
          raise dead_error("WebSocket is not open") unless @status == :open

          deadline ||= Utils::Wait.deadline(timeout || @options.timeout)
          @logger&.puts("\n\n▶ #{@logger.elapsed_time} #{message}")
          unless acquire_driver_lock?(deadline)
            raise TimeoutError, "Frame not sent before its deadline: another frame held the socket"
          end

          begin
            @write_deadline = deadline
            @driver.text(message)
          ensure
            @write_deadline = nil
            @driver_mutex.unlock
          end
        end

        # The socket is closed even when the connection is already dead. A
        # browser that dies first makes the reader thread #mark_dead the
        # connection (status :closed or :error) without closing the socket,
        # and an early return here then left the TCPSocket — one descriptor
        # per crashed browser — open until GC finalized it (ferrum #639).
        #
        # A close frame that cannot be written (buffers full, browser not
        # reading) is given up on, not raised: abandon_stalled_write already
        # marked the connection dead, and an error escaping here would cut
        # Client#close short before it released its thread and pending commands.
        #
        # A hung browser never answers the close frame, so the join below waits
        # its full second. An interrupt landing there (Timeout.timeout, Ctrl-C,
        # Thread#raise — none of them StandardError) still reaches the ensure:
        # the reader is killed and the socket released (ferrum #738).
        def close
          shut_down_reader unless @status == :closed
        ensure
          close_socket
          @status = :closed
        end

        # :closing counts: no reply can arrive once close has begun, and a
        # command released by it must report the connection gone
        # (DeadBrowserError), not a timeout that never happened.
        def closed?
          %i[closed closing error].include?(@status)
        end

        # Called by websocket-driver, always under @driver_mutex. A browser
        # that stops reading (hung, stopped, or a page stuck in a sync JS loop
        # on Lightpanda's single thread) would block a plain write forever
        # once the frame outgrows the socket buffers, holding the lock that
        # every other command, the reader's parse and #close need — and the
        # command would never time out. So the write gives up at the frame's
        # deadline even when the peer is still taking bytes: a trickling peer
        # must not hold the lock past the caller's budget (ferrum #644). Close
        # and pong frames have no command deadline; they give up once the
        # browser takes no byte for options.timeout.
        def write(data)
          until data.empty?
            written = @socket.write_nonblock(data, exception: false)
            if written.is_a?(Integer)
              data = data.byteslice(written..)
            elsif !wait_for_socket(written)
              abandon_stalled_write
            end
          end
        rescue Errno::EPIPE, Errno::ECONNRESET, IOError
          mark_dead
        end

        # Single home for the "dead implies queue closed" invariant: every
        # path that gives up on the connection must close @messages so the
        # Client message thread's blocking pop returns. Public because the
        # Client calls it when its own message thread dies — either transport
        # thread dying means the connection is dead.
        def mark_dead(status = :closed)
          @status = status
          @messages.close
        end

        private

        def wait_for_socket(state)
          timeout = @write_deadline ? Utils::Wait.remaining(@write_deadline) : @options.timeout
          return false if timeout <= 0

          state == :wait_readable ? @socket.wait_readable(timeout) : @socket.wait_writable(timeout)
        end

        # The frame was cut off midway, so the connection can't be reused:
        # mark it dead (the reader and message threads stop, pending commands
        # are released) and close the socket.
        def abandon_stalled_write
          reason = if @write_deadline
                     "Browser did not take the whole frame before the command's deadline"
                   else
                     "Browser accepted no data for #{@options.timeout}s"
                   end
          mark_dead(:error)
          close_socket
          raise DeadBrowserError, "#{reason} and is likely stuck; connection closed"
        end

        # Mutex has no timed lock. Poll try_lock with a short capped backoff:
        # the lock is normally held for one frame write or one parse.
        def acquire_driver_lock?(deadline)
          delay = 0.0005
          until @driver_mutex.try_lock
            remaining = Utils::Wait.remaining(deadline)
            return false if remaining <= 0

            sleep([delay, remaining].min)
            delay = [delay * 2, 0.01].min
          end
          true
        end

        # Sends the close frame and gives the reader a second to see the reply.
        # The kill is in an ensure so an interrupted join can't strand it.
        def shut_down_reader
          @status = :closing
          @messages.close
          begin
            @driver_mutex.synchronize { @driver&.close }
          rescue DeadBrowserError
            nil
          end
          joined = @thread&.join(1)
        ensure
          @thread&.kill unless joined
        end

        def close_socket
          @socket&.close unless @socket.nil? || @socket.closed?
        rescue IOError, SystemCallError
          # Already torn down by the peer; nothing left to release.
        end

        # A connection that fails before the reader thread starts closes its
        # socket here: the caller gets an exception, not an object to #close,
        # so the descriptor otherwise stayed open until GC (ferrum #723). The
        # `ensure` also covers Interrupt and Timeout.timeout.
        def connect
          connected = false
          uri = self.class.endpoint_uri(@url)

          @socket = connect_with_retry(uri.hostname, uri.port)
          @driver = ::WebSocket::Driver.client(self, max_length: MAX_MESSAGE_SIZE)

          setup_callbacks

          @driver.start

          read_handshake_response
          start_reader_thread
          connected = true
        ensure
          @socket.close if !connected && @socket && !@socket.closed?
        end

        # The TCP connect shares handshake_timeout. Unbounded, a ws_url on an
        # unreachable host blocked for the OS connect timeout (~75 s on macOS,
        # ~130 s on Linux) before the handshake budget even started (ferrum #723).
        # A refused connection fails at once and is retried, as the spawned
        # browser may not listen yet.
        def connect_with_retry(host, port)
          Utils::Attempt.with_retry(errors: Errno::ECONNREFUSED, max: 10, wait: 0.1) do
            TCPSocket.new(host, port, connect_timeout: @options.handshake_timeout)
          end
        rescue IO::TimeoutError
          raise TimeoutError, "Couldn't connect to the browser at #{host}:#{port} " \
                              "within #{@options.handshake_timeout}s (handshake_timeout)"
        end

        def setup_callbacks
          @driver.on(:open) do
            @status = :open
          end

          @driver.on(:message) do |event|
            @logger&.puts("    ◀ #{@logger.elapsed_time} #{event.data}\n")
            message = parse_message(event.data)
            @messages << message if message
          rescue ClosedQueueError
            # Queue was closed during shutdown
          end

          # A 1009 close frame from the browser means it refused a message of
          # ours over its --cdp-max-message-size. Our own refusal of an
          # oversized message also ends in a 1009 close, but the :error before
          # it has already named the reason, and ||= keeps that one.
          @driver.on(:close) do |event|
            note_close_code(event&.code)
            mark_dead
          end

          @driver.on(:error) do |event|
            # Do NOT raise here. This callback fires synchronously from
            # @driver.parse(data) inside the reader thread. Mark the
            # connection dead and let Client#command surface DeadBrowserError
            # on its next dispatch via closed?. The reason is recorded first:
            # mark_dead wakes the waiters, which read it as they raise.
            @logger&.puts("✗ WebSocket error: #{event.message}")
            note_protocol_error(event.message)
            mark_dead(:error)
          end
        end

        def note_protocol_error(message)
          return unless message == FRAME_TOO_LARGE

          keep_first_close_reason("Browser sent a message larger than the #{MAX_MESSAGE_SIZE_LABEL} receive limit")
        end

        def note_close_code(code)
          return unless code == MESSAGE_TOO_BIG

          keep_first_close_reason(
            "Browser refused a message larger than its #{MAX_MESSAGE_SIZE_LABEL} --cdp-max-message-size"
          )
        end

        def keep_first_close_reason(reason)
          @close_reason = reason if @close_reason.nil?
        end

        # The reader must never take the host process down. With
        # abort_on_exception an error the narrow IO rescue doesn't expect
        # (Errno::ETIMEDOUT is a SystemCallError, not an IOError) was re-raised
        # on the main thread wherever it happened to be: a spec failure blamed
        # on an unrelated call, or a server dying with its `ensure` never
        # reaching browser.quit. Any error here means the connection is dead —
        # report it and let the next command raise DeadBrowserError
        # (mirrors ferrum #632).
        def start_reader_thread
          @thread = Thread.new do
            Thread.current.abort_on_exception = false

            loop do
              break if @status == :closed || @status == :closing

              begin
                next unless @socket.wait_readable(0.1)

                data = @socket.readpartial(READ_CHUNK_SIZE)
                @driver_mutex.synchronize { @driver.parse(data) }
              rescue Errno::ECONNRESET, Errno::EPIPE, IOError
                mark_dead
                break
              rescue StandardError => e
                warn "Capybara::Lightpanda: WebSocket reader died: #{e.class}: #{e.message}"
                mark_dead(:error)
                break
              end
            end
          end
        end

        def read_handshake_response
          started_at = Time.now

          while @status != :open && Time.now - started_at < @options.handshake_timeout
            next unless @socket.wait_readable(0.1)

            begin
              data = @socket.readpartial(READ_CHUNK_SIZE)
              @driver.parse(data)
            rescue Errno::ECONNRESET, Errno::EPIPE, IOError # IOError covers EOFError
              raise DeadBrowserError, "Connection closed during handshake"
            end
          end

          return if @status == :open

          raise TimeoutError, "WebSocket handshake timed out after #{@options.handshake_timeout}s"
        end

        # A JS string can hold a lone UTF-16 surrogate ("😀".slice(0, 1));
        # Lightpanda escapes it as `\ud83d`, which Ruby's json rejects.
        # Dropping that frame left its command waiting out the full timeout,
        # so retry once with every lone surrogate replaced by U+FFFD — what
        # Chrome and Ferrum (#648) hand back for the same value.
        def parse_message(data)
          JSON.parse(data, max_nesting: false)
        rescue JSON::ParserError => e
          begin
            JSON.parse(replace_lone_surrogates(data), max_nesting: false)
          rescue JSON::ParserError
            warn_parse_failure(e.message)

            nil
          end
        end

        # Alternation order matters: a valid lead+trail pair is consumed
        # whole, then a lone surrogate, then any other escape (`\\`, `\"`,
        # a non-surrogate `\uXXXX`) is skipped as-is — scanning left to
        # right so `\\ud800` (an escaped backslash, then text) survives.
        SURROGATE_ESCAPE = /\\u[dD][89abAB]\h{2}\\u[dD][c-fC-F]\h{2}|(\\u[dD][89a-fA-F]\h{2})|\\./m

        def replace_lone_surrogates(data)
          data.gsub(SURROGATE_ESCAPE) { |escape| Regexp.last_match(1) ? "\\uFFFD" : escape }
        end

        # Dedupe identical parse-failure warnings per WebSocket instance.
        # Lightpanda occasionally emits CDP frames that embed a bare
        # `undefined` token (invalid JSON — see upstream-wishlist.md A41)
        # and a complex page reproduces the same frame on every load,
        # which previously flooded test output with one warn per frame.
        # Surface the first occurrence per unique error so the upstream
        # regression stays visible, then suppress repeats.
        def warn_parse_failure(message)
          @parse_warnings ||= {}
          return if @parse_warnings[message]

          @parse_warnings[message] = true
          warn "Failed to parse WebSocket message: #{message}"
        end
      end
    end
  end
end
