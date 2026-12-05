# frozen_string_literal: true

require_relative "../test_helper"
require "stringio"
require "capybara/lightpanda/cli"

# The executable is what setup scripts and CI steps call, so its contract is
# the exit status and where the binary lands — a wrong status would let a
# setup step "succeed" with no browser installed.
describe Capybara::Lightpanda::CLI do
  before do
    @version = Capybara::Lightpanda::Binary.instance_variable_get(:@required_version)
    @install_dir = Capybara::Lightpanda::Binary.instance_variable_get(:@install_dir)
    Capybara::Lightpanda::Binary.required_version = nil
    Capybara::Lightpanda::Binary.install_dir = Dir.mktmpdir
    @out = StringIO.new
    @err = StringIO.new
  end

  after do
    Capybara::Lightpanda::Binary.instance_variable_set(:@required_version, @version)
    Capybara::Lightpanda::Binary.instance_variable_set(:@install_dir, @install_dir)
  end

  def run_cli(*argv)
    Capybara::Lightpanda::CLI.run(argv, out: @out, err: @err)
  end

  it "installs the requested version and reports where it landed" do
    Capybara::Lightpanda::Binary.expects(:install).with(force: false).returns("/cache/lightpanda-9.9.9")

    Capybara::Lightpanda::Binary.expects(:executable_version!).with("/cache/lightpanda-9.9.9").returns("9.9.9")
    assert_equal 0, run_cli("install", "9.9.9")
    assert_equal "9.9.9", Capybara::Lightpanda::Binary.required_version
    assert_includes @out.string, "/cache/lightpanda-9.9.9"
  end

  it "passes --force through so a cached binary is replaced" do
    Capybara::Lightpanda::Binary.expects(:install).with(force: true).returns("/cache/lightpanda")

    Capybara::Lightpanda::Binary.expects(:executable_version!).with("/cache/lightpanda").returns("1.0.6")
    assert_equal 0, run_cli("install", "--force")
  end

  it "shows the loader failure during provisioning and diagnosis on an incompatible host" do
    path = Capybara::Lightpanda::Binary.install_path
    File.write(path, "#!/bin/sh\necho 'GLIBC_2.38 not found' >&2\nexit 1\n")
    File.chmod(0o755, path)

    %w[install version].each do |command|
      @err.truncate(0)
      @err.rewind
      assert_equal 1, run_cli(command)
      assert_includes @err.string, path
      assert_includes @err.string, "GLIBC_2.38 not found"
      assert_includes @err.string, "ws_url"
      assert_empty @out.string
    end
  end

  it "exits 1 with the reason when the download fails" do
    Capybara::Lightpanda::Binary.expects(:install).raises(
      Capybara::Lightpanda::BinaryError, "Failed to download binary: 404 Not Found"
    )

    assert_equal 1, run_cli("install")
    assert_includes @err.string, "404 Not Found"
  end

  it "exits 1 when asked for the version of a binary that isn't cached" do
    assert_equal 1, run_cli("version")
    assert_includes @err.string, Capybara::Lightpanda::Binary.install_path
  end

  it "prints the cache path for the version in effect" do
    assert_equal 0, run_cli("path", "nightly")
    assert_equal "#{File.join(Capybara::Lightpanda::Binary.install_dir, 'lightpanda')}\n", @out.string
  end

  it "exits 1 on an unknown command" do
    assert_equal 1, run_cli("bogus")
    assert_includes @err.string, "Usage:"
  end

  describe "report" do
    before { Capybara::Lightpanda::Binary.stubs(:install) }

    def script(body) = ["ruby", "-e", body]

    it "fetches the browser first, from this process, where no HTTP stub can block the download" do
      Capybara::Lightpanda::Binary.expects(:install).once

      run_cli("report", "--", *script("exit 0"))
    end

    it "still runs the suite when the download fails, since a binary may be on PATH" do
      Capybara::Lightpanda::Binary.stubs(:install).raises(Capybara::Lightpanda::BinaryNotFoundError, "offline")

      run_cli("report", "--", *script(<<~RUBY))
        File.write(File.join(ENV["CAPYBARA_LIGHTPANDA_REPORT"], "1.jsonl"), %({"status":"passed","id":"x"}\n))
      RUBY

      assert_includes @out.string, "Lightpanda ran 1 example: 1 passed"
      assert_includes @err.string, "could not fetch the browser"
    end

    it "passes the test command through untouched, flags included" do
      run_cli("report", "--", *script(<<~RUBY), "--", "--tag", "js")
        exit 3 unless ARGV == %w[--tag js]
        File.write(File.join(ENV["CAPYBARA_LIGHTPANDA_REPORT"], "1.jsonl"), %({"status":"passed","id":"x"}\n))
      RUBY

      assert_includes @out.string, "Lightpanda ran 1 example: 1 passed"
    end

    it "fails when no example drove Lightpanda, rather than report an empty success" do
      assert_equal 1, run_cli("report", "--", *script("exit 0"))
      assert_includes @out.string, "No example visited a page"
    end

    it "selects Lightpanda for the suite unless the tester chose a driver name" do
      run_cli("report", "--", *script(<<~RUBY))
        File.write(File.join(ENV["CAPYBARA_LIGHTPANDA_REPORT"], "1.jsonl"),
                   %({"status":"failed","id":"BROWSER=\#{ENV["BROWSER"]}"}\n))
      RUBY

      assert_includes @out.string, "BROWSER=lightpanda"
    end

    it "returns the suite's exit status so CI still sees a red run" do
      status = run_cli("report", "--", *script(<<~RUBY))
        File.write(File.join(ENV["CAPYBARA_LIGHTPANDA_REPORT"], "1.jsonl"), %({"status":"failed","id":"x"}\n))
        exit 7
      RUBY

      assert_equal 7, status
    end

    it "explains what to pass when it cannot guess the test command" do
      Dir.mktmpdir { |dir| Dir.chdir(dir) { assert_equal 1, run_cli("report") } }

      assert_includes @err.string, "pass your test command"
    end
  end
end
