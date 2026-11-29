# frozen_string_literal: true

require "json"
require "fileutils"

module Capybara
  module Lightpanda
    # Records, for `capybara-lightpanda report`, how each example that drove
    # Lightpanda ended. Off unless the command set CAPYBARA_LIGHTPANDA_REPORT
    # to a directory: a normal run pays one ENV read per driver.
    #
    # An example counts once it visits a page (Driver#visit), so unit tests and
    # system tests on another driver stay out of the numbers. Each test process
    # appends to its own file, one JSON line per example, as it goes: parallel
    # workers need no coordination and a crashed run keeps what it finished.
    module Report
      ENV_KEY = "CAPYBARA_LIGHTPANDA_REPORT"
      VISITED = :capybara_lightpanda_report_visited

      class << self
        # Called from Driver#initialize: both test frameworks are loaded by
        # then, which is not certain when the gem itself is required.
        def install
          return if @recorder

          dir = ENV.fetch(ENV_KEY, nil)
          return if dir.to_s.empty?

          @recorder = Recorder.new(dir)
          hook_minitest
          hook_rspec
        end

        # The flag is per thread: a threaded runner must not credit one test
        # with another's visit.
        def visited(driver)
          return unless @recorder

          Thread.current[VISITED] = true
          @recorder.driver = driver
        end

        def record(framework:, id:, status:, error: nil)
          visited = Thread.current[VISITED]
          Thread.current[VISITED] = false
          return unless @recorder && visited

          @recorder.write(framework: framework, id: id, status: status, error: error)
        end

        def reset!
          @recorder = nil
          Thread.current[VISITED] = false
        end

        private

        # after_teardown, not a reporter: Rails' parallel workers send results
        # to the parent process, where a reporter would see none of the visits.
        # A hook also covers the test already running when it is installed.
        def hook_minitest
          return unless defined?(::Minitest::Test)

          ::Minitest::Test.prepend(MinitestHook)
        end

        def hook_rspec
          return unless defined?(::RSpec::Core::Reporter) && ::RSpec.respond_to?(:configuration)

          ::RSpec.configuration.reporter.register_listener(
            RSpecListener.new, :example_passed, :example_failed, :example_pending
          )
        end
      end

      class Recorder
        attr_writer :driver

        def initialize(dir)
          @dir = dir
          @mutex = Mutex.new
        end

        def write(record)
          line = JSON.generate(record.compact.merge(versions: versions))
          @mutex.synchronize do
            FileUtils.mkdir_p(@dir)
            File.write(File.join(@dir, "#{::Process.pid}.jsonl"), "#{line}\n", mode: "a")
          end
        rescue SystemCallError
          # A report must never fail the suite it measures.
        end

        private

        def versions
          {
            ruby: RUBY_VERSION,
            platform: RUBY_PLATFORM,
            gem: VERSION,
            capybara: ::Capybara::VERSION,
            rails: (::Rails.version if defined?(::Rails) && ::Rails.respond_to?(:version)),
            turbo: (::Turbo::VERSION if defined?(::Turbo::VERSION)),
            lightpanda: lightpanda_version,
          }.compact
        end

        # Only from a live browser: asking a dead one would spawn a new process
        # from inside a teardown hook.
        def lightpanda_version
          return @lightpanda_version if @lightpanda_version
          return unless @driver&.browser_alive?

          @lightpanda_version = @driver.browser.version
        rescue Error
          nil
        end
      end

      module MinitestHook
        def after_teardown
          super
        ensure
          Report.record(
            framework: "minitest",
            id: "#{self.class}##{name}",
            status: report_status,
            error: failures.first&.then { |failure| (failure.respond_to?(:error) ? failure.error : failure).class.name }
          )
        end

        private

        def report_status
          return "skipped" if skipped?

          passed? ? "passed" : "failed"
        end
      end

      class RSpecListener
        def example_passed(notification) = record(notification.example, "passed")
        def example_pending(notification) = record(notification.example, "skipped")
        def example_failed(notification) = record(notification.example, "failed")

        private

        def record(example, status)
          Report.record(
            framework: "rspec",
            id: example.location,
            status: status,
            error: (example.exception.class.name if status == "failed" && example.exception)
          )
        end
      end
    end
  end
end
