# frozen_string_literal: true

require "fileutils"
require_relative "download"

module Capybara
  module Lightpanda
    # File-download tracker built on `Browser.setDownloadBehavior` (upstream PR
    # #2722, build >= 7545, guaranteed by MINIMUM_NIGHTLY_BUILD). When a
    # navigation response carries `Content-Disposition: attachment`, Lightpanda
    # streams the body to disk under `downloadPath` and — with
    # `eventsEnabled: true` — emits `Browser.downloadWillBegin` /
    # `Browser.downloadProgress`. We mirror those into a completed-files list +
    # a blocking `wait`, the way ferrum's Downloads does.
    #
    # Navigation downloads require Content-Disposition: attachment, not just a
    # MIME type. The floor also honors an anchor's download attribute (upstream
    # #4124, 11097); Node#click lets that native activation finish.
    # Capybara's MIME-only :download shared spec still stays in capybara_skip.
    #
    # Structure deliberately mirrors Network (same browser ref, same mutex +
    # subscribe/unsubscribe lifecycle, same reset-after-disposeBrowserContext
    # contract) so the two trackers behave identically under create_page/reset.
    class Downloads # rubocop:disable Metrics/ClassLength
      attr_reader :browser, :path

      # How long #wait gives a download to BEGIN (the downloadWillBegin frame
      # can arrive a beat after the click that triggers it, once the click's
      # own wait_for_idle has already returned). Once a download has begun we
      # wait the full `timeout` for it to finish.
      DOWNLOAD_BEGIN_GRACE = 1.0
      # Ferrum 0.21's await_download default.
      DEFAULT_AWAIT_TIMEOUT = 5

      def initialize(browser)
        @browser = browser
        @path = nil
        @enabled = false
        @destination_unknown = false
        @mutex = Mutex.new
        @configuration_mutex = Mutex.new
        @name_by_guid = false # allowAndName: the file on disk is named by its guid
        @pending = {}  # guid => Download, from downloadWillBegin
        @files = []    # completed Downloads (each its absolute path), in order
        @started = 0   # monotonic count of downloads begun this session
        @will_handler = nil
        @progress_handler = nil
      end

      # Opt into downloads, writing completed files under `save_path`. No-op
      # when `save_path` is blank — downloads then stay at Lightpanda's `deny`
      # default. Connection-scoped (browser.command) like Network.enable;
      # Browser#create_page calls this after the context is loaded (the CDP
      # method is a no-op without one). Subscribe BEFORE the wire toggle so no
      # event can slip past, and roll the handlers back if the command fails.
      def enable(save_path)
        @configuration_mutex.synchronize do
          allow_downloads(save_path) unless @enabled || save_path.to_s.empty?
        end
      end

      # Ferrum's `downloads.set_behavior(save_path:, behavior: :allow)`, which
      # Cuprite suites call in setup to pick the download directory. `:allow`
      # (re)points downloads at `save_path`; `:allow_and_name` does too but
      # stores each file under its download guid, so two downloads with one
      # suggested name don't overwrite each other; `:deny` and `:default` turn
      # them off and, as in Ferrum 0.22, need no `save_path`. Files already
      # recorded stay listed. Lasts until the next `reset!`, which goes back to
      # the configured `save_path`, so call it per test as those suites do.
      BEHAVIORS = { allow: "allow", allow_and_name: "allowAndName", deny: "deny", default: "default" }.freeze
      SAVING_BEHAVIORS = %w[allow allowAndName].freeze

      def set_behavior(save_path: nil, behavior: :allow)
        wire = BEHAVIORS.fetch(behavior.to_sym) do
          raise ArgumentError, "unknown download behavior #{behavior.inspect} " \
                               "(use #{BEHAVIORS.keys.map(&:inspect).join(', ')})"
        end
        if SAVING_BEHAVIORS.include?(wire) && save_path.to_s.empty?
          raise ArgumentError, "behavior #{behavior.inspect} needs a save_path to write the files to"
        end

        @configuration_mutex.synchronize do
          next disable_downloads(wire) unless SAVING_BEHAVIORS.include?(wire)

          allow_downloads(save_path, behavior: wire)
        end
      end

      # Chromium accepts the directory when configuring the page. Lightpanda
      # creates it on the browser host when the first attachment arrives.
      def download_path=(destination)
        @configuration_mutex.synchronize { allow_downloads(destination, prepare_directory: false) }
      end

      # Downloads completed this session (newest last). Each is a Download,
      # which is also its file's absolute path.
      def files
        @mutex.synchronize do
          check_destination!
          @files.dup
        end
      end

      # Monotonic count of downloads that have begun this session. Used by
      # #wait to detect "a download started since I was called" even after the
      # event queue has drained and @pending is empty again.
      def started_count
        @mutex.synchronize do
          check_destination!
          @started
        end
      end

      def in_progress?
        @mutex.synchronize do
          check_destination!
          @pending.any?
        end
      end

      # Block until in-flight downloads finish, then return the completed-file
      # list. Non-raising, matching Network#wait_for_idle.
      #
      # The triggering click returns (its wait_for_idle settles on the
      # navigation's network response) slightly BEFORE the downloadWillBegin
      # frame is processed, so a naive `wait until !in_progress?` would see an
      # empty queue and return before the download even registered. Instead:
      # give a download up to DOWNLOAD_BEGIN_GRACE to begin (tracked by the
      # monotonic @started counter, immune to the queue already having drained),
      # then wait up to `timeout` for every in-flight download to finish.
      # With a trigger block the caller expects a new download: record the
      # baseline before yielding and allow the full timeout for it to start.
      def wait(seconds = 5, timeout: seconds)
        baseline = started_count
        yield if block_given?

        deadline = Utils::Wait.deadline(timeout)
        begin_deadline = block_given? ? deadline : Utils::Wait.deadline([timeout, DOWNLOAD_BEGIN_GRACE].min)
        loop do
          now = Utils::Wait.monotonic_time
          @mutex.synchronize do
            check_destination!
            began = @started > baseline
            return @files.dup if now >= deadline || (@pending.empty? && (began || now >= begin_deadline))
          end
          sleep 0.02
        end
      end

      # Ferrum's await_download: runs the block and waits until the download
      # it starts has finished. Returns its Download (Ferrum 0.22's object,
      # also the file's absolute path, as 0.21 callers of ours expect), or nil
      # when `timeout` passes first.
      def await_download(timeout: DEFAULT_AWAIT_TIMEOUT)
        raise ArgumentError, "await_download needs a block that starts the download" unless block_given?

        completed = @mutex.synchronize do
          check_destination!
          @files.size
        end
        yield
        deadline = Utils::Wait.deadline(timeout)
        loop do
          @mutex.synchronize do
            check_destination!
            return @files[completed] if @files.size > completed
          end
          return nil if Utils::Wait.monotonic_time >= deadline

          sleep 0.02
        end
      end

      def await_download!(timeout: DEFAULT_AWAIT_TIMEOUT, &)
        await_download(timeout: timeout, &) ||
          raise(TimeoutError, "No download finished within #{timeout}s")
      end

      def clear
        @mutex.synchronize do
          @files.clear
          @pending.clear
          @started = 0
        end
      end

      # Wipe local state after Target.disposeBrowserContext, which drops both
      # the subscriptions and the per-connection download config — leaving
      # @enabled true would no-op the next #enable. Mirrors Network#reset.
      def reset
        @configuration_mutex.synchronize do
          unsubscribe
          clear
          @enabled = false
          @mutex.synchronize do
            @path = nil
            @name_by_guid = false
            @destination_unknown = false
          end
        end
      end

      private

      def disable_downloads(behavior)
        result = browser.command("Browser.setDownloadBehavior", behavior: behavior, eventsEnabled: false)
        unsubscribe
        @enabled = false
        @mutex.synchronize do
          @path = nil
          @name_by_guid = false
          @destination_unknown = false
          @pending.clear
        end
        result
      rescue TimeoutError
        invalidate_destination
        raise
      end

      def allow_downloads(save_path, prepare_directory: true, behavior: "allow")
        destination = File.expand_path(save_path.to_s)
        FileUtils.mkdir_p(destination) if prepare_directory
        subscribe unless @enabled
        begin
          params = { behavior: behavior, downloadPath: destination, eventsEnabled: true }
          name_by_guid = behavior == "allowAndName"
          applied = lambda do
            @mutex.synchronize do
              @path = destination
              @name_by_guid = name_by_guid
            end
          end
          browser.client.command("Browser.setDownloadBehavior", params, on_success: applied)
        rescue TimeoutError
          invalidate_destination
          raise
        rescue StandardError
          unsubscribe unless @enabled
          raise
        end
        @mutex.synchronize { @destination_unknown = false }
        @enabled = true
      end

      def invalidate_destination
        # The browser may already have applied a command whose reply timed out.
        unsubscribe
        @enabled = false
        @mutex.synchronize do
          @destination_unknown = true
          @path = nil
          @pending.clear
        end
      end

      def check_destination!
        return unless @destination_unknown

        raise Error, "Download destination is unknown after a timeout. Set the destination again or reset the session."
      end

      def subscribe
        @will_handler = build_will_handler
        @progress_handler = build_progress_handler
        browser.on("Browser.downloadWillBegin", &@will_handler)
        browser.on("Browser.downloadProgress", &@progress_handler)
      end

      # downloadWillBegin carries {guid, url, suggestedFilename}. behavior
      # "allow" writes the file under the (path-stripped) suggested name,
      # "allowAndName" under the guid, so record the directory and name here
      # in case the next download uses another setting.
      def build_will_handler
        lambda do |params|
          guid = params["guid"]
          name = File.basename(params["suggestedFilename"].to_s)
          next if guid.nil? || name.empty?

          @mutex.synchronize do
            next unless @path

            @pending[guid] = Download.new(File.join(@path, @name_by_guid ? guid : name), params)
            @started += 1
          end
        end
      end

      # downloadProgress carries {guid, state, receivedBytes, totalBytes}. On
      # "completed" the file is on disk at the recorded path; "canceled" just
      # drops the pending entry.
      def build_progress_handler
        lambda do |params|
          @mutex.synchronize do
            download = @pending[params["guid"]]
            next unless download

            download.update(params)
            next unless download.completed? || download.canceled?

            @pending.delete(download.guid)
            @files << download if download.completed?
          end
        end
      end

      def unsubscribe
        browser.off("Browser.downloadWillBegin", @will_handler) if @will_handler
        browser.off("Browser.downloadProgress", @progress_handler) if @progress_handler
        @will_handler = nil
        @progress_handler = nil
      end
    end
  end
end
