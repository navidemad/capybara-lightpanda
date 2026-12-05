# frozen_string_literal: true

require_relative "../test_helper"
require "open3"

describe "the distro probe runner" do
  it "runs later images and preserves the earlier failure and the caller's command arguments" do
    Dir.mktmpdir do |dir|
      runtime = File.join(dir, "docker")
      File.write(runtime, <<~SH)
        #!/bin/sh
        while [ "$1" != /source/script/distro-probe/setup.sh ]; do
          [ "$#" -gt 0 ] || exit 99
          image=$1
          shift
        done
        shift
        [ "$#" -eq 2 ] && [ "$1" = echo ] && [ "$2" = 'two words' ] || exit 98
        echo "probed $image"
        [ "$image" != incompatible ] || exit 17
      SH
      File.chmod(0o755, runtime)
      runner = File.expand_path("../../script/distro-probe/run", __dir__)
      output, status = Open3.capture2e({ "PATH" => "#{dir}:#{ENV.fetch('PATH')}" }, runner,
                                       "--bare", "incompatible", "compatible", "--", "echo", "two words")

      assert_equal 17, status.exitstatus, output
      assert_includes output, "FAIL incompatible (exit 17)"
      assert_includes output, "probed compatible"
      assert_includes output, "PASS compatible"
    end
  end
end
