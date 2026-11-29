# frozen_string_literal: true

require "English"
require "optparse"
require_relative "errors"
require_relative "binary"
require_relative "process"

module Capybara
  module Lightpanda
    # `capybara-lightpanda` executable: provisions the browser binary from a
    # process of its own. The driver otherwise downloads it lazily, inside the
    # test process, where VCR/WebMock block the request — so a setup script or
    # a CI step calls this first and the suite finds the binary already there.
    #
    # Loads only the binary/process files, not the driver: no Capybara, no
    # Rails, and nothing that stubs HTTP.
    class CLI
      USAGE = <<~TEXT
        Usage: capybara-lightpanda COMMAND [options]

        Commands:
          install [VERSION]  Download the Lightpanda binary into the gem's cache
                             (VERSION: a release tag or "nightly"; default: the
                             release this gem version was validated against)
          version            Print the version of the cached binary
          path               Print where the binary is (or would be) cached
          remove             Delete the cached binary
          report [COMMAND]   Run your system tests on Lightpanda and print a
                             result you can send us (COMMAND: your test command;
                             default: bin/rails test:system, or rspec spec/system)

        Options:
      TEXT

      def self.run(argv, out: $stdout, err: $stderr)
        new(out, err).run(argv.dup)
      end

      def initialize(out, err)
        @out = out
        @err = err
        @force = false
      end

      # Returns the process exit status.
      def run(argv)
        return report(argv.drop(1)) if argv.first == "report"

        parser.parse!(argv)
        command, version = argv
        Binary.required_version = version if version

        case command
        when "install" then install
        when "version" then version_command
        when "path" then @out.puts(Binary.install_path)
        when "remove" then remove
        else
          @err.puts(parser.help)
          return command.nil? ? 0 : 1
        end
        0
      rescue OptionParser::ParseError, LoadError, Error => e
        @err.puts("capybara-lightpanda: #{e.message}")
        1
      end

      private

      def parser
        @parser ||= OptionParser.new(USAGE) do |opts|
          opts.on("-f", "--force", "install: download even if a binary is already cached") { @force = true }
          # A project that configures Binary (install_dir, required_version,
          # a proxy) in a support file points at it here, so the command and
          # the suite agree on what to download and where.
          opts.on("-r", "--require FILE", "Load FILE first (your Binary.configure block)") do |file|
            require File.expand_path(file)
          end
        end
      end

      def install
        path = Binary.install(force: @force)
        @out.puts("Lightpanda #{Binary.current_version || Binary.required_version} ready at #{path}")
      end

      def version_command
        version = Binary.current_version
        raise BinaryNotFoundError, "no cached Lightpanda binary at #{Binary.install_path}" unless version

        @out.puts(version)
      end

      # Everything after `report` is the test command, flags included, so it
      # skips the option parser. The child inherits the terminal: the tester
      # sees their usual output, then the summary.
      def report(command)
        require "tmpdir"
        require_relative "report/summary"

        command = command.drop(1) if command.first == "--"
        command = default_test_command if command.empty?
        provision_browser

        Dir.mktmpdir("capybara-lightpanda-report") do |dir|
          started = ::Process.clock_gettime(::Process::CLOCK_MONOTONIC)
          env = { "BROWSER" => ENV.fetch("BROWSER", "lightpanda"), "CAPYBARA_LIGHTPANDA_REPORT" => dir }
          ran = system(env, *command)
          raise Error, "could not run `#{command.join(' ')}`" if ran.nil?

          seconds = ::Process.clock_gettime(::Process::CLOCK_MONOTONIC) - started
          summary = Report::Summary.load(dir, seconds: seconds)
          @out.puts("", summary.to_s)
          # A signalled child has no exit status: still a failure.
          summary.empty? ? 1 : ($CHILD_STATUS.exitstatus || 1)
        end
      end

      # The driver downloads the browser lazily, inside the test process, where
      # WebMock or VCR block the request. This process stubs nothing, so fetch
      # it here first. A failure is not final: the suite may still find a
      # binary on PATH or at a configured browser_path.
      def provision_browser
        Binary.install
      rescue Error, SystemCallError, SocketError => e
        @err.puts("capybara-lightpanda: could not fetch the browser ahead of the run (#{e.message})")
      end

      def default_test_command
        return %w[bin/rails test:system] if Dir.exist?("test/system")

        dir = %w[spec/system spec/features].find { |path| Dir.exist?(path) }
        return ["bundle", "exec", "rspec", dir] if dir

        raise Error, "no test/system, spec/system or spec/features here; " \
                     "pass your test command: capybara-lightpanda report -- bin/rails test test/system"
      end

      def remove
        removed = Binary.remove
        @out.puts(removed ? "Removed #{removed}" : "Nothing to remove at #{Binary.install_path}")
      end
    end
  end
end
