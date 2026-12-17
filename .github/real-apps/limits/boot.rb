# frozen_string_literal: true

# RSpec --require hook. Measure from worker launch through Rails initialization,
# including Bundler, RSpec and the spec helper. No changes to the target specs.
require "active_support/lazy_load_hooks"

ActiveSupport.on_load(:after_initialize) do
  elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - Float(ENV.fetch("SPAWNED_AT"))
  File.write(ENV.fetch("BOOT_FILE"), elapsed.to_s)
end
