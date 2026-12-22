---
name: verify
description: >-
  Check a change to the capybara-lightpanda driver by driving a real page through a Capybara session on a real Lightpanda binary, then run the suites that PR CI leaves out. Use after changing lib/ (Ruby or injected JavaScript), before committing, or when asked whether a fix really works.
---

# Verify a driver change

The unit tests stub CDP, so they can pass while the browser behaves differently. A change is verified when a real session shows the new behavior and the shared specs still pass.

## Set up (fresh clone, no display needed)

```bash
bundle install
bundle exec rake lightpanda:binary:update   # downloads into ~/.cache/lightpanda
```

`LIGHTPANDA_BIN=<path>` selects another binary for the probe below and for the suites.

## Drive the changed behavior

Write a throwaway script outside the repo and run it with `bundle exec ruby -Ilib <script>`. Replace the page and the actions with the ones your change affects:

```ruby
require "capybara/dsl"
require "capybara-lightpanda"

html = <<~HTML
  <button onclick="out.textContent = 'clicked'">Go</button><p id="out">idle</p>
HTML
app = ->(_env) { [200, { "content-type" => "text/html" }, [html]] }

Capybara.server = :puma, { Silent: true }
Capybara.register_driver(:probe) do |rack_app|
  Capybara::Lightpanda::Driver.new(rack_app, browser_path: ENV.fetch("LIGHTPANDA_BIN", nil))
end

session = Capybara::Session.new(:probe, app)
session.visit "/"
session.click_button "Go"
puts session.find("#out").text                      # the changed behavior
begin
  session.find("#missing", wait: 0)                 # something that must fail
rescue Capybara::ElementNotFound => e
  puts "refused as expected: #{e.message}"
end
p session.driver.browser.page_errors                # no uncaught page error
```

For a bug fix, run the same script on the code before the change too, and show both outputs. If the behavior depends on the browser version, repeat it on the floor release (`Process::MINIMUM_RELEASE`) and on the pinned one (`Binary::DEFAULT_VERSION`).

## Then the suites

```bash
bundle exec rubocop
bundle exec rake test:incremental
bundle exec rake test:js                 # when javascripts/ changed
bundle exec rake spec:shared:parallel    # PR CI does not run these
```

Report the script's output and the run counts. Name anything you skipped.
