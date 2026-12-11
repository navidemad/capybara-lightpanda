# frozen_string_literal: true

require_relative "../test_helper"
require "capybara/lightpanda/errors"
require "capybara/lightpanda/options"
require "capybara/lightpanda/binary"
require "capybara/lightpanda/process"

describe Capybara::Lightpanda::Process do
  let(:options) { Capybara::Lightpanda::Options.new }
  let(:process) { Capybara::Lightpanda::Process.new(options) }
  let(:floor) { Capybara::Lightpanda::Process::MINIMUM_NIGHTLY_BUILD }
  let(:release_floor) { Capybara::Lightpanda::Process::MINIMUM_RELEASE }

  describe "READY_PATTERN" do
    it "captures the bound address from the server-ready log line" do
      line = "info(server): server running address=127.0.0.1:43117"
      match = line.match(Capybara::Lightpanda::Process::READY_PATTERN)
      assert_equal "127.0.0.1:43117", match[1]
    end

    it "matches when 'server running' and the address arrive in different chunks" do
      # wait_for_ready accumulates chunked output; the /m flag lets the
      # pattern span intervening log lines.
      output = "info(server): server running\ninfo(other): noise\naddress = 127.0.0.1:9222"
      match = output.match(Capybara::Lightpanda::Process::READY_PATTERN)
      assert_equal "127.0.0.1:9222", match[1]
    end
  end

  describe "#wait_for_ready" do
    # Wire real pipes in place of the spawned process's stdout/stderr so the
    # actual select/read loop runs against scripted output.
    def wire_pipes(process)
      stdout_r, stdout_w = IO.pipe
      stderr_r, stderr_w = IO.pipe
      process.instance_variable_set(:@stdout_r, stdout_r)
      process.instance_variable_set(:@stderr_r, stderr_r)
      process.instance_variable_set(:@stdout_w, stdout_w)
      process.instance_variable_set(:@stderr_w, stderr_w)
      [stdout_w, stderr_w]
    end

    after { process.send(:cleanup_pipes) }

    it "derives ws_url from the OS-assigned address, not the requested port" do
      # With the port-0 default the bound port is only knowable from the
      # ready line — the contract parallel test workers rely on.
      stdout_w, = wire_pipes(process)
      stdout_w.write("info(server): server running address=127.0.0.1:43117\n")
      stdout_w.flush

      process.send(:wait_for_ready)

      assert_equal "ws://127.0.0.1:43117/", process.ws_url
    end

    describe "when the address is already in use" do
      let(:options) { Capybara::Lightpanda::Options.new(port: 9222) }

      it "raises PortInUseError naming the port" do
        _, stderr_w = wire_pipes(process)
        stderr_w.write("err(server): listen err=AddressInUse\n")
        stderr_w.flush

        error = assert_raises(Capybara::Lightpanda::PortInUseError) do
          process.send(:wait_for_ready)
        end
        assert_includes error.message, "port 9222 is already in use"
        # Subclass contract: callers that `rescue ProcessTimeoutError` (the
        # class raised before PortInUseError existed) must keep catching it.
        assert_kind_of Capybara::Lightpanda::ProcessTimeoutError, error
      end
    end

    describe "when the ready line never arrives" do
      let(:options) { Capybara::Lightpanda::Options.new(process_timeout: 0.3) }

      it "raises ProcessTimeoutError carrying the captured output" do
        stdout_w, = wire_pipes(process)
        stdout_w.write("info(browser): still booting\n")
        stdout_w.flush

        error = assert_raises(Capybara::Lightpanda::ProcessTimeoutError) do
          process.send(:wait_for_ready)
        end
        assert_includes error.message, "failed to start within 0.3 seconds"
        assert_includes error.message, "still booting"
      end
    end
  end

  # The zone must reach the browser through the child's environment only:
  # setting ENV["TZ"] in the test process would also move Ruby's clock and the
  # in-process app server's, which is the bug the option exists to avoid.
  describe "#spawn_env" do
    it "leaves TZ alone by default" do
      assert_equal({ "LIGHTPANDA_DISABLE_TELEMETRY" => "true" }, process.send(:spawn_env))
    end

    describe "with timezone" do
      let(:options) { Capybara::Lightpanda::Options.new(timezone: "America/New_York") }

      it "hands the zone to the browser process as TZ, without touching this process" do
        before = ENV.fetch("TZ", nil)

        assert_equal "America/New_York", process.send(:spawn_env)["TZ"]
        assert_equal "true", process.send(:spawn_env)["LIGHTPANDA_DISABLE_TELEMETRY"]
        assert before == ENV.fetch("TZ", nil), "spawn_env must not write TZ into this process"
      end
    end
  end

  describe "#build_args" do
    before { @extra_args = ENV.delete("LIGHTPANDA_EXTRA_ARGS") }

    # Restore-or-delete: a plain `ENV[...] = @extra_args if @extra_args` would
    # leak the value set inside the test below into the rest of the test:all
    # process — and poison every later test that spawns a real Lightpanda.
    after do
      if @extra_args
        ENV["LIGHTPANDA_EXTRA_ARGS"] = @extra_args
      else
        ENV.delete("LIGHTPANDA_EXTRA_ARGS")
      end
    end

    # `--load-resources stylesheet` is the post-#3305 (build 8946) spelling of
    # the always-on external-CSS fetch; the old --enable-external-stylesheets
    # alias still parses upstream but warns on every boot.
    it "builds the full serve command line, message-size + stylesheet flags included" do
      assert_equal %w[serve --host 127.0.0.1 --port 0 --log_level info
                      --cdp-max-message-size 104857600 --load-resources stylesheet
                      --experimental-features animation --experimental-features serviceworker],
                   process.send(:build_args)
    end

    describe "with explicit host and port" do
      let(:options) { Capybara::Lightpanda::Options.new(host: "0.0.0.0", port: 9333) }

      it "passes them through" do
        assert_equal %w[serve --host 0.0.0.0 --port 9333 --log_level info
                        --cdp-max-message-size 104857600 --load-resources stylesheet
                        --experimental-features animation --experimental-features serviceworker],
                     process.send(:build_args)
      end
    end

    describe "with load_images" do
      let(:options) { Capybara::Lightpanda::Options.new(load_images: true) }

      # Lightpanda's CLI fills the LoadResources packed struct from ONE
      # comma-separated value — the flag is not repeatable — so opting into
      # images must widen the existing value, not add a second flag. And it
      # must stay two argv entries: "--load-resources stylesheet,image" as one
      # string would not parse.
      it "joins image onto the stylesheet value" do
        load_resources = process.send(:build_args).each_cons(2).find { |flag, _| flag == "--load-resources" }
        assert_equal %w[--load-resources stylesheet,image], load_resources
      end
    end

    it "never asks the CLI for iframes or workers — Browser#configure_loading owns those over CDP" do
      value = process.send(:build_args).each_cons(2).find { |flag, _| flag == "--load-resources" }.last

      refute_match(/iframe|worker/, value)
    end

    # Without the flag a build that supports runtime zones still ignores
    # Emulation.setTimezoneOverride, so a Cuprite suite's per-test zone raises.
    # With it, a binary below #4701 exits at boot: the gate must hold exactly
    # at 12374 for a nightly, and at 1.0.6 (the first release cut after 12374)
    # for a release, which prints no counter.
    describe "runtime timezone override" do
      flag = "--cdp-allow-timezone-override"

      it "is passed from build 12374" do
        process.instance_variable_set(:@nightly_build, Gem::Version.new("12374"))
        assert_includes process.send(:build_args), flag
      end

      it "is withheld from the build before" do
        process.instance_variable_set(:@nightly_build, Gem::Version.new("12373"))
        refute_includes process.send(:build_args), flag
      end

      it "is passed from release 1.0.6" do
        process.instance_variable_set(:@release, Gem::Version.new("1.0.6"))
        assert_includes process.send(:build_args), flag
      end

      # A default install must get per-test zones, or a Cuprite suite's
      # page.command("Emulation.setTimezoneOverride") raises out of the box.
      it "is passed to the release a default install downloads" do
        process.instance_variable_set(:@release, Gem::Version.new(Capybara::Lightpanda::Binary::DEFAULT_VERSION))
        assert_includes process.send(:build_args), flag
      end

      it "is withheld from release 1.0.5, which exits on the flag" do
        process.instance_variable_set(:@release, Gem::Version.new("1.0.5"))
        refute_includes process.send(:build_args), flag
      end

      it "is withheld when the version is unknown" do
        refute_includes process.send(:build_args), flag
      end
    end

    describe "experimental browser features" do
      def experimental_features
        process.send(:build_args).each_cons(2).filter_map do |flag, value|
          value if flag == "--experimental-features"
        end
      end

      it "keeps the minimum release bootable while enabling animation and service workers" do
        process.instance_variable_set(:@release, release_floor)
        assert_equal %w[animation serviceworker], experimental_features
      end

      it "enables the WebGL stub on 1.0.7 without passing the unsupported computed-style flag" do
        process.instance_variable_set(:@release, Gem::Version.new("1.0.7"))
        assert_equal %w[animation serviceworker webgl], experimental_features
      end

      # 1.0.8 is the first release with #4935: pinned users get the same
      # stylesheet reads as nightly users, and 1.0.7 never sees the flag it
      # would reject at startup.
      it "enables computed styles from release 1.0.8" do
        process.instance_variable_set(:@release, Gem::Version.new("1.0.8"))
        assert_equal %w[animation serviceworker webgl computedstyle], experimental_features
      end

      it "leaves WebGL off before its nightly build" do
        process.instance_variable_set(:@nightly_build, Gem::Version.new("12540"))
        assert_equal %w[animation serviceworker], experimental_features
      end

      it "enables WebGL at its nightly build" do
        process.instance_variable_set(:@nightly_build, Gem::Version.new("12541"))
        assert_equal %w[animation serviceworker webgl], experimental_features
      end

      it "keeps the previous nightly bootable when computed styles are unavailable" do
        process.instance_variable_set(:@nightly_build, Gem::Version.new("12853"))
        assert_equal %w[animation serviceworker webgl], experimental_features
      end

      it "enables stylesheet computed values at build 12854" do
        process.instance_variable_set(:@nightly_build, Gem::Version.new("12854"))
        assert_equal %w[animation serviceworker webgl computedstyle], experimental_features
      end
    end

    # Two caps that drift apart kill the session on messages between them:
    # the reader once stopped at 64 MiB while the browser accepted 100.
    it "gives the browser the same message cap the reader enforces" do
      cap = process.send(:build_args).each_cons(2).find { |flag, _| flag == "--cdp-max-message-size" }.last

      assert_equal Capybara::Lightpanda::Client::WebSocket::MAX_MESSAGE_SIZE.to_s, cap
    end

    it "appends LIGHTPANDA_EXTRA_ARGS split on whitespace" do
      ENV["LIGHTPANDA_EXTRA_ARGS"] = "--log-format pretty --log-filter telemetry"
      assert_equal %w[--log-format pretty --log-filter telemetry],
                   process.send(:build_args).last(4)
    end
  end

  describe "#check_minimum_version" do
    it "accepts a nightly build at the floor" do
      Open3.stubs(:capture3).with("/bin/lp",
                                  "version").returns(["Lightpanda nightly.#{floor}\n", "", stub(success?: true)])

      process.send(:check_minimum_version, "/bin/lp")

      assert_equal floor, process.nightly_build
      assert_equal "Lightpanda nightly.#{floor}", process.version
    end

    it "accepts dev builds — locally compiled trees use the same build counter" do
      Open3.stubs(:capture3).returns(["Lightpanda dev.99999\n", "", stub(success?: true)])

      process.send(:check_minimum_version, "/bin/lp")

      assert_equal Gem::Version.new("99999"), process.nightly_build
    end

    it "rejects builds below the floor with the tailored update hint" do
      Open3.stubs(:capture3).returns(["Lightpanda nightly.6352\n", "", stub(success?: true)])
      Capybara::Lightpanda::Binary.stubs(:update_hint).returns("brew update && brew upgrade lightpanda")

      error = assert_raises(Capybara::Lightpanda::BinaryError) do
        process.send(:check_minimum_version, "/bin/lp")
      end
      assert_includes error.message, "too old"
      assert_includes error.message, "nightly build >= #{floor}"
      assert_includes error.message, "brew update && brew upgrade lightpanda"
    end

    # Release channel. Tagged builds print a bare semver with no commit
    # counter, so they're gated on MINIMUM_RELEASE instead. Without this the
    # gem rejected every stable release — including ones strictly newer than
    # the nightly floor — leaving the rolling `nightly` tag as the only
    # installable version and making reproducible CI impossible.
    it "accepts a tagged release at the floor" do
      Open3.stubs(:capture3).returns(["#{release_floor}\n", "", stub(success?: true)])

      process.send(:check_minimum_version, "/bin/lp")

      assert_equal release_floor, process.release
      assert_nil process.nightly_build, "a release carries no build counter"
    end

    it "accepts a tagged release above the floor" do
      Open3.stubs(:capture3).returns(["9.9.9\n", "", stub(success?: true)])

      process.send(:check_minimum_version, "/bin/lp")

      assert_equal Gem::Version.new("9.9.9"), process.release
    end

    it "rejects a tagged release below the floor" do
      Open3.stubs(:capture3).returns(["0.3.4\n", "", stub(success?: true)])
      Capybara::Lightpanda::Binary.stubs(:update_hint).returns("hint")

      error = assert_raises(Capybara::Lightpanda::BinaryError) do
        process.send(:check_minimum_version, "/bin/lp")
      end
      assert_includes error.message, "release >= #{release_floor}"
    end

    # Release-candidate channel (upstream #4480): tags like 1.0.4-rc1 print
    # "1.0.4-rc1.<git rev-list --count>+<hash>". Before this branch an RC fell
    # through both patterns and raised "too old" even when newer than the floor.
    it "accepts a release candidate at the floor and exposes its build counter" do
      Open3.stubs(:capture3).returns(["1.0.4-rc1.#{floor}+1b60dcc7a\n", "", stub(success?: true)])

      process.send(:check_minimum_version, "/bin/lp")

      assert_equal floor, process.nightly_build
      assert_nil process.release, "an RC is not the release it leads up to"
      assert_equal "1.0.4-rc1.#{floor}+1b60dcc7a", process.version
    end

    # The x.y.z of an RC names a release that does not exist yet, so it must not
    # be compared with MINIMUM_RELEASE: only the commit counter says how new
    # the binary is. A high semver with an old counter is still too old.
    it "rejects a release candidate below the floor even when its semver is above MINIMUM_RELEASE" do
      below = floor.segments.first - 1
      Open3.stubs(:capture3).returns(["9.9.9-rc1.#{below}+1b60dcc7a\n", "", stub(success?: true)])
      Capybara::Lightpanda::Binary.stubs(:update_hint).returns("hint")

      error = assert_raises(Capybara::Lightpanda::BinaryError) do
        process.send(:check_minimum_version, "/bin/lp")
      end
      assert_includes error.message, "too old"
      assert_nil process.nightly_build
    end

    it "rejects malformed rc strings — an RC without its build counter is unidentifiable" do
      Capybara::Lightpanda::Binary.stubs(:update_hint).returns("hint")

      malformed = ["1.0.4-rc1", "1.0.4-rc.99999+1b60dcc7a", "1.0.4-rc1.99999",
                   "1.0.4-rcX.99999+1b60dcc7a", "garbage 1.0.4-rc1.99999+1b60dcc7a",]
      malformed.each do |raw|
        Open3.stubs(:capture3).returns(["#{raw}\n", "", stub(success?: true)])

        assert_raises(Capybara::Lightpanda::BinaryError, "expected #{raw.inspect} to be rejected") do
          process.send(:check_minimum_version, "/bin/lp")
        end
      end
    end

    # The two floors gate the same trunk, so they must stay in lockstep: a
    # release is acceptable precisely because its own commit count clears
    # MINIMUM_NIGHTLY_BUILD. If a floor bump moves one without the other, the
    # release channel starts accepting binaries the nightly channel rejects.
    it "keeps the release floor at or above the nightly floor" do
      release_builds = {
        Gem::Version.new("0.3.5") => Gem::Version.new("8165"),
        Gem::Version.new("0.3.6") => Gem::Version.new("8318"),
        Gem::Version.new("0.3.7") => Gem::Version.new("8671"),
        Gem::Version.new("0.4.0") => Gem::Version.new("9058"),
        Gem::Version.new("0.4.1") => Gem::Version.new("9463"),
        Gem::Version.new("1.0.0") => Gem::Version.new("9994"),
        Gem::Version.new("1.0.1") => Gem::Version.new("10641"),
        Gem::Version.new("1.0.2") => Gem::Version.new("10965"),
        Gem::Version.new("1.0.3") => Gem::Version.new("11647"),
        Gem::Version.new("1.0.4") => Gem::Version.new("12015"),
      }
      build = release_builds[release_floor]

      refute_nil build, "MINIMUM_RELEASE #{release_floor} has no recorded build number — " \
                        "add it here (git rev-list --count <tag>) when bumping the pin"
      assert_operator build, :>=, floor,
                      "MINIMUM_RELEASE #{release_floor} is build #{build}, below the nightly floor #{floor}"
    end

    it "rejects versions it cannot parse — never assume an unknown build is new enough" do
      Open3.stubs(:capture3).returns(["weird-version-string\n", "", stub(success?: true)])
      Capybara::Lightpanda::Binary.stubs(:update_hint).returns("hint")

      assert_raises(Capybara::Lightpanda::BinaryError) { process.send(:check_minimum_version, "/bin/lp") }
      assert_nil process.nightly_build
    end

    it "names the failing executable when the configured path cannot run" do
      error = assert_raises(Capybara::Lightpanda::BinaryError) do
        process.send(:check_minimum_version, "/missing/lp")
      end
      assert_includes error.message, "/missing/lp"
    end
  end

  describe "#kill_process_on_port" do
    it "no-ops on port 0 — the ephemeral default has no fixed port to free" do
      process.expects(:pids_listening_on).never
      process.send(:kill_process_on_port, 0)
    end

    it "TERMs every pid holding the port" do
      process.stubs(:pids_listening_on).with(9222).returns([123, 456])
      process.stubs(:sleep)
      Process.expects(:kill).with("TERM", 123)
      Process.expects(:kill).with("TERM", 456)

      process.send(:kill_process_on_port, 9222)
    end

    it "ignores pids that exited between lookup and kill" do
      process.stubs(:pids_listening_on).returns([123])
      process.stubs(:sleep)
      Process.stubs(:kill).raises(Errno::ESRCH)

      process.send(:kill_process_on_port, 9222)
    end

    it "raises BinaryError when lsof is unavailable to identify the holder" do
      process.stubs(:pids_listening_on).returns(nil)

      error = assert_raises(Capybara::Lightpanda::BinaryError) do
        process.send(:kill_process_on_port, 9222)
      end
      assert_includes error.message, "lsof"
    end
  end

  describe "#pids_listening_on" do
    let(:success_status) { stub(success?: true) }
    let(:failure_status) { stub(success?: false) }

    it "parses newline-separated pids from lsof output" do
      Open3.stubs(:capture3).with("lsof", "-ti", "tcp:9222").returns(["123\n456\n", "", success_status])
      assert_equal [123, 456], process.send(:pids_listening_on, 9222)
    end

    it "treats exit != 0 with empty output as 'port not held'" do
      Open3.stubs(:capture3).returns(["", "", failure_status])
      assert_equal [], process.send(:pids_listening_on, 9222)
    end

    it "returns nil on a real lsof failure (stderr present) so the caller can raise" do
      Open3.stubs(:capture3).returns(["", "lsof: permission denied\n", failure_status])
      assert_nil process.send(:pids_listening_on, 9222)
    end

    it "returns nil when lsof is not installed" do
      Open3.stubs(:capture3).raises(Errno::ENOENT)
      assert_nil process.send(:pids_listening_on, 9222)
    end
  end

  # A crash or a panic only shows up on the browser's own output, and the drain
  # thread used to throw it away. #output is what DeadBrowserError quotes.
  describe "#output" do
    let(:out) { Object.new }
    let(:err) { Object.new }

    it "keeps a line cut across two reads whole, per pipe" do
      process.send(:record_output, out, "info(page): navigate url=ht")
      process.send(:record_output, err, "warn(page_error): Uncaught TypeError\n")
      process.send(:record_output, out, "tp://x/\n")

      assert_equal ["warn(page_error): Uncaught TypeError", "info(page): navigate url=http://x/"], process.output
    end

    it "keeps only the last OUTPUT_LINES lines" do
      limit = Capybara::Lightpanda::Process::OUTPUT_LINES
      process.send(:record_output, err, (1..(limit + 5)).map { |i| "line #{i}\n" }.join)

      assert_equal limit, process.output.size
      assert_equal "line 6", process.output.first
      assert_equal "line #{limit + 5}", process.output.last
    end

    it "survives bytes that aren't UTF-8" do
      process.send(:record_output, err, "bad \xff byte\n".b)

      assert_equal ["bad \uFFFD byte"], process.output
    end
  end

  # Issue #219. A crashed Lightpanda stays a zombie until it is reaped, and
  # kill(0) succeeds on a zombie: alive? reported the dead browser as alive,
  # so Browser#restart_process_if_dead never restarted it and crash recovery
  # in go_to dialled a dead port. A real child process, because the bug lives
  # in how the OS reports an exited, unreaped child.
  describe "after the browser process exits on its own" do
    before do
      pid = Process.spawn("sh", "-c", "exit 0", pgroup: true)
      process.instance_variable_set(:@pid, pid)
      sleep 0.2 # exited by now, but not reaped: the state a crash leaves behind
    end

    it "is not alive, so a crashed browser gets restarted" do
      refute process.alive?
    end

    it "stops without signalling the reaped pid, which may now be someone else's" do
      refute process.alive?
      Capybara::Lightpanda::Process.expects(:terminate).never

      process.stop

      assert_nil process.pid
    end
  end

  it "is alive while the child runs" do
    pid = Process.spawn("sleep", "5", pgroup: true)
    process.instance_variable_set(:@pid, pid)

    assert process.alive?
  ensure
    Process.kill("KILL", pid)
    Process.wait(pid)
  end

  # A stopped Process is garbage once Browser drops it. Its finalizer still
  # held the old pid and TERMed whatever owned that pid by the time GC ran.
  it "disarms the GC finalizer when stopped" do
    pid = Process.spawn("sleep", "5", pgroup: true)
    process.instance_variable_set(:@pid, pid)
    process.send(:register_finalizer, pid)
    ObjectSpace.expects(:undefine_finalizer).with(process)

    process.stop
  ensure
    begin
      Process.kill("KILL", pid)
      Process.wait(pid)
    rescue Errno::ESRCH, Errno::ECHILD
      nil
    end
  end
end
