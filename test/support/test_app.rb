# frozen_string_literal: true

require "socket"
require "capybara/spec/test_app"

class TestApp
  configure do
    set :protection, except: :frame_options
  end

  # -- Simple navigation pages --

  get "/lightpanda/simple" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head><title>Simple Page</title></head>
        <body>
          <h1>Simple Page</h1>
          <p id="content">Hello from Lightpanda</p>
          <a href="/lightpanda/other">Go to other page</a>
        </body>
      </html>
    HTML
  end

  get "/lightpanda/other" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head><title>Other Page</title></head>
        <body>
          <h1>Other Page</h1>
          <p id="content">This is the other page</p>
          <a href="/lightpanda/simple">Back to simple</a>
        </body>
      </html>
    HTML
  end

  # -- Event trigger test page --
  # Attaches focus / blur / change / submit / custom listeners that mark the
  # DOM so Node#trigger dispatch can be observed.

  get "/lightpanda/shadow_obscured" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <body>
          <div id="host" style="width:200px;height:200px"></div>
          <script>
            document.getElementById('host').attachShadow({ mode: 'open' }).innerHTML =
              '<button style="width:100px;height:100px">Shadow</button>';
          </script>
        </body>
      </html>
    HTML
  end

  get "/lightpanda/finder_hints" do
    items = (1..300).map do |i|
      (i % 3).zero? ? %(<li style="display:none">Item #{i}</li>) : "<li>Item #{i}</li>"
    end
    <<~HTML
      <!DOCTYPE html>
      <html>
        <body>
          <ul id="list">#{items.join}</ul>
          <p id="spaced">Spaced&nbsp;out words</p>
        </body>
      </html>
    HTML
  end

  get "/lightpanda/trigger_test" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head><title>Trigger Test</title></head>
        <body>
          <input id="focusable" type="text">
          <form id="submittable" action="javascript:void(0)"><button type="submit">go</button></form>
          <div id="custom-target"></div>
          <div id="result"></div>
          <script>
            document.getElementById('focusable').addEventListener('focus', function() {
              document.getElementById('result').textContent = 'focus-fired';
            });
            document.getElementById('submittable').addEventListener('submit', function(e) {
              var marker = (typeof SubmitEvent !== 'undefined' && e instanceof SubmitEvent)
                ? 'submit-fired:SubmitEvent'
                : 'submit-fired:Event';
              document.getElementById('result').textContent = marker;
            });
            document.getElementById('focusable').addEventListener('input', function(e) {
              var kind = (typeof InputEvent !== 'undefined' && e instanceof InputEvent) ? 'InputEvent' : 'Event';
              document.getElementById('result').textContent = 'input-fired:' + kind + ':' + e.inputType;
            });
            document.getElementById('custom-target').addEventListener('lp:custom', function() {
              document.getElementById('result').textContent = 'custom-fired';
            });
          </script>
        </body>
      </html>
    HTML
  end

  # -- JavaScript test page --

  get "/lightpanda/js_test" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head><title>JS Test</title></head>
        <body>
          <div id="result"></div>
          <button id="click-me" onclick="document.getElementById('result').textContent = 'clicked'">Click Me</button>
          <button id="dbl-click" ondblclick="document.getElementById('result').textContent = 'double-clicked'">Double Click</button>
          <button id="ctx-menu" oncontextmenu="document.getElementById('result').textContent = 'context-menu'; return false;">Right Click</button>
          <div id="hoverable" onmouseover="document.getElementById('result').textContent = 'hovered'">Hover me</div>
          <!-- select2-style: a helper clicks the outer wrapper, but the handler
               lives on an inner node; an offscreen-but-not-display:none sibling
               (like select2's .select2-focusser) sits next to the trigger. -->
          <div id="s2-wrapper">
            <a id="s2-trigger" href="javascript:void(0)"><span>Picked</span><span>v</span></a>
            <input id="s2-focusser" style="position:absolute;width:1px;height:1px;clip:rect(0 0 0 0)">
            <div id="s2-drop" style="display:none">drop</div>
          </div>
          <!-- a wrapper that carries its OWN click handler (role=button): the
               click must land here, not descend into the inner span. -->
          <div id="rb-wrapper" role="button"><span id="rb-inner">Press</span></div>
          <script>
            document.getElementById('s2-trigger').addEventListener('mousedown', function(e) {
              document.getElementById('result').textContent = 'inner:' + e.target.closest('a').id;
            });
            document.getElementById('rb-wrapper').addEventListener('click', function(e) {
              document.getElementById('result').textContent = 'rb:' + e.currentTarget.id + ':' + e.target.id;
            });
            window.testValue = 42;
            window.asyncValue = function() {
              return new Promise(function(resolve) {
                setTimeout(function() { resolve('async result'); }, 50);
              });
            };
          </script>
        </body>
      </html>
    HTML
  end

  # -- Form test page --

  get "/lightpanda/form_test" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head><title>Form Test</title></head>
        <body>
          <form id="test-form" action="/lightpanda/form_result" method="post">
            <label for="name">Name</label>
            <input type="text" id="name" name="name" placeholder="Enter name">

            <label for="email">Email</label>
            <input type="email" id="email" name="email">

            <label for="password">Password</label>
            <input type="password" id="password" name="password">

            <label for="bio">Bio</label>
            <textarea id="bio" name="bio"></textarea>

            <label for="agree">I agree</label>
            <input type="checkbox" id="agree" name="agree" value="yes">

            <label for="newsletter">Newsletter</label>
            <input type="checkbox" id="newsletter" name="newsletter" value="yes" checked>

            <fieldset>
              <legend>Gender</legend>
              <label><input type="radio" name="gender" value="male" id="gender-male"> Male</label>
              <label><input type="radio" name="gender" value="female" id="gender-female"> Female</label>
              <label><input type="radio" name="gender" value="other" id="gender-other"> Other</label>
            </fieldset>

            <label for="color">Favorite Color</label>
            <select id="color" name="color">
              <option value="">Choose...</option>
              <option value="red">Red</option>
              <option value="blue">Blue</option>
              <option value="green">Green</option>
            </select>

            <label for="hobbies">Hobbies</label>
            <select id="hobbies" name="hobbies[]" multiple>
              <option value="reading">Reading</option>
              <option value="coding">Coding</option>
              <option value="gaming">Gaming</option>
            </select>

            <label for="disabled-input">Disabled</label>
            <input type="text" id="disabled-input" name="disabled" disabled value="can't touch this">

            <label for="readonly-input">Read Only</label>
            <input type="text" id="readonly-input" name="readonly" readonly value="read only value">

            <div id="editable" contenteditable="true">Edit me</div>
            <div id="bogus-editable" contenteditable="bogus">Keep me</div>
            <div contenteditable="true"><div id="bogus-in-host" contenteditable="bogus">Edit me too</div></div>
            <div id="plaintext-editable" contenteditable="plaintext-only">Edit me plainly</div>
            <p id="plain-paragraph">Not editable</p>

            <input type="hidden" id="secret" name="secret" value="hidden_value">

            <input type="submit" id="submit-btn" value="Submit">
          </form>
        </body>
      </html>
    HTML
  end

  post "/lightpanda/form_result" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head><title>Form Result</title></head>
        <body>
          <h1>Form Submitted</h1>
          <pre id="results">#{Rack::Utils.escape_html(params.inspect)}</pre>
        </body>
      </html>
    HTML
  end

  # -- Visibility test page --

  get "/lightpanda/visibility" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head>
          <title>Visibility Test</title>
          <style>
            #hidden-display-class { display: none; }
            #hidden-visibility-class { visibility: hidden; }
            #hidden-collapse-class { visibility: collapse; }
            #visible { display: block; }
          </style>
        </head>
        <body>
          <div id="visible">I am visible</div>
          <div id="hidden-display-inline" style="display: none">inline display none</div>
          <div id="hidden-display-upper" style="display: NONE">upper display none</div>
          <div id="hidden-visibility-upper" style="visibility: HIDDEN">upper visibility hidden</div>
          <div id="hidden-visibility-inline" style="visibility: hidden">inline visibility hidden</div>
          <div id="hidden-collapse-inline" style="visibility: collapse">inline visibility collapse</div>
          <div id="hidden-display-class">class display none</div>
          <div id="hidden-visibility-class">class visibility hidden</div>
          <div id="hidden-collapse-class">class visibility collapse</div>
          <div id="hidden-attr" hidden="hidden">hidden attribute</div>
          <div id="hidden-ancestor" hidden="hidden">
            <span id="hidden-via-ancestor">descendant of hidden ancestor</span>
          </div>
          <input type="hidden" id="hidden-input" value="secret">
          <details id="closed-details">
            <summary id="closed-summary">Click to open</summary>
            <p id="details-body">details body content</p>
          </details>
          <details id="open-details" open>
            <summary id="open-summary">Already open</summary>
            <p id="open-body">open body content</p>
          </details>
          <div id="text-with-hidden">
            Visible part
            <em style="display: none" id="hidden-em">SECRET</em>
            and more
          </div>
        </body>
      </html>
    HTML
  end

  # -- Page with nested elements for scoped finding --

  get "/lightpanda/nested" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head><title>Nested Elements</title></head>
        <body>
          <div id="parent">
            <span class="child">First child</span>
            <span class="child">Second child</span>
            <div class="nested">
              <span class="child">Nested child</span>
            </div>
          </div>
          <div id="sibling">
            <span class="child">Sibling child</span>
          </div>
        </body>
      </html>
    HTML
  end

  # -- Frame pages --

  get "/lightpanda/with_frame" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head><title>Page with Frame</title></head>
        <body>
          <h1 id="main-heading">Main Page</h1>
          <iframe id="test-frame" src="/lightpanda/frame_content"></iframe>
        </body>
      </html>
    HTML
  end

  # Records, from the page's own first script, whether init scripts ran
  # before it. A script that ran later would leave "undefined".
  get "/lightpanda/init_script_probe" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head>
          <title>Init script probe</title>
          <script>window.seenByPage = String(window.initValue) + "/" + String(window.initOrder);</script>
        </head>
        <body><p id="seen"></p><script>document.getElementById("seen").textContent = window.seenByPage;</script></body>
      </html>
    HTML
  end

  get "/lightpanda/frame_content" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head><title>Frame Content</title></head>
        <body>
          <p id="frame-text">Inside the frame</p>
          <a id="frame-link" href="#">Frame link</a>
        </body>
      </html>
    HTML
  end

  # A frame whose document changes on navigation: `?v=N` renders version N
  # and links to N+1 (in the frame, and with target=_top).
  get "/lightpanda/with_versioned_frame" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head><title>Page with Versioned Frame</title></head>
        <body>
          <iframe id="versioned-frame" src="/lightpanda/frame_versioned?v=1"></iframe>
        </body>
      </html>
    HTML
  end

  get "/lightpanda/frame_versioned" do
    version = params.fetch("v", "1").to_i
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head><title>Frame v#{version}</title></head>
        <body>
          <p id="version">v#{version}</p>
          <a id="next" href="/lightpanda/frame_versioned?v=#{version + 1}">Next</a>
          <a id="jump" href="#bottom">Jump</a>
          <a id="top" href="/lightpanda/frame_versioned?v=#{version + 1}" target="_top">Leave frame</a>
          <p id="bottom">Bottom</p>
        </body>
      </html>
    HTML
  end

  # Links that open somewhere other than their own window. `base` sets the
  # page's `<base target>`. Opening the page resets the destination's counter.
  set :link_target_loads, 0

  get "/lightpanda/link_targets" do
    settings.link_target_loads = 0
    base = %(<base target="#{Rack::Utils.escape_html(params['base'])}">) if params["base"]
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head><title>Link targets</title>#{base}</head>
        <body>
          <iframe id="results" name="results" src="/lightpanda/frame_content"></iframe>
          <a href="/lightpanda/link_target_destination" target="results">Show in frame</a>
          <a href="/lightpanda/link_target_destination" target="_blank">Open in new window</a>
          <a href="/lightpanda/link_target_destination">Follow the base target</a>
        </body>
      </html>
    HTML
  end

  get "/lightpanda/link_target_destination" do
    settings.link_target_loads += 1
    "<!DOCTYPE html><title>Destination</title><p id='destination'>Destination</p>"
  end

  # Same frame shape with a text field inside, for send_keys into an iframe.
  get "/lightpanda/with_input_frame" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head><title>Page with Input Frame</title></head>
        <body>
          <iframe id="input-frame" src="/lightpanda/frame_input_content"></iframe>
        </body>
      </html>
    HTML
  end

  get "/lightpanda/frame_input_content" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head><title>Frame Input</title></head>
        <body><input id="frame-input" type="text"></body>
      </html>
    HTML
  end

  # The same two frames from another origin: the page is served from the
  # host Capybara visits (127.0.0.1), the frames from `localhost`, so the page
  # can't reach their documents, as with a payment field or a video embed.
  get "/lightpanda/with_cross_origin_frames" do
    other_origin = "http://localhost:#{request.port}"
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head><title>Page with Cross-Origin Frames</title></head>
        <body>
          <p id="outside">Outside the frames</p>
          <iframe id="versioned-frame" src="#{other_origin}/lightpanda/frame_versioned?v=1"></iframe>
          <iframe id="input-frame" src="#{other_origin}/lightpanda/frame_input_content"></iframe>
        </body>
      </html>
    HTML
  end

  # -- Cookie test pages --

  get "/lightpanda/set_test_cookie" do
    response.set_cookie("lightpanda_test", value: "cookie_value", path: "/")
    "Cookie set"
  end

  get "/lightpanda/get_test_cookie" do
    request.cookies["lightpanda_test"] || "No cookie"
  end

  # -- Cookie round-trip through redirect (tests PR #1889 HttpClient rework) --

  get "/lightpanda/set_cookie_and_redirect" do
    response.set_cookie("redirect_test", value: "survived_redirect", path: "/")
    redirect "/lightpanda/echo_redirect_cookie"
  end

  get "/lightpanda/echo_redirect_cookie" do
    request.cookies["redirect_test"] || "No cookie"
  end

  get "/lightpanda/set_samesite_cookie" do
    response["Set-Cookie"] = "ss_strict=strict_val; Path=/; SameSite=Strict"
    "SameSite cookie set"
  end

  get "/lightpanda/check_cookies" do
    cookies = request.cookies.map { |k, v| "#{k}=#{v}" }.sort.join("; ")
    cookies.empty? ? "No cookies" : cookies
  end

  # -- Dynamic content page --

  get "/lightpanda/dynamic" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head><title>Dynamic Page</title></head>
        <body>
          <div id="container"></div>
          <button id="add-element" onclick="
            var el = document.createElement('p');
            el.id = 'dynamic-element';
            el.textContent = 'I was added dynamically';
            document.getElementById('container').appendChild(el);
          ">Add Element</button>
          <button id="remove-element" onclick="
            var el = document.getElementById('dynamic-element');
            if (el) el.remove();
          ">Remove Element</button>
        </body>
      </html>
    HTML
  end

  # -- Page with various link types --

  get "/lightpanda/links" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head><title>Links Page</title></head>
        <body>
          <a id="absolute-link" href="/lightpanda/simple">Absolute link</a>
          <a id="anchor-link" href="#section">Anchor link</a>
          <a id="external-link" href="https://example.com">External link</a>
          <img id="test-image" src="/lightpanda/image.png" alt="Test image">
          <div id="section">Target section</div>
        </body>
      </html>
    HTML
  end

  # 1x1 transparent PNG referenced by /lightpanda/links. Lightpanda only
  # requests it when spawned with `--load-resources image` (the gem's
  # `load_images: true`), which image_loading_test.rb asserts both ways.
  # Echoes the request's User-Agent (emulation_test.rb).
  get "/lightpanda/user-agent" do
    content_type "text/plain"
    request.user_agent.to_s
  end

  # Echoes the headers Ferrum 0.21's go_to(referrer:) and network.emulate set
  # (ferrum_021_api_test.rb).
  get "/lightpanda/request-headers" do
    content_type "text/plain"
    [request.referer, request.env["HTTP_ACCEPT_LANGUAGE"], request.user_agent].join("|")
  end

  get "/lightpanda/image.png" do
    content_type "image/png"
    Base64.decode64("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")
  end

  # -- Turbo-compatible form submission test --
  # Simulates Turbo intercepting a form submit event (prevents default, updates DOM).
  # Verifies that clicking a submit button fires the submit event with correct submitter.

  get "/lightpanda/turbo_form" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head><title>Turbo Form Test</title></head>
        <body>
          <form id="turbo-form" action="/lightpanda/form_result" method="post">
            <input type="text" id="turbo-name" name="name" value="test">
            <button type="submit" id="btn-save">Save</button>
            <button type="submit" id="btn-publish" formaction="/lightpanda/publish">Publish</button>
            <input type="submit" id="input-submit" value="Submit">
          </form>
          <div id="submit-result"></div>
          <script>
            document.getElementById('turbo-form').addEventListener('submit', function(e) {
              e.preventDefault();
              var submitterId = e.submitter ? e.submitter.id : 'none';
              document.getElementById('submit-result').textContent = 'intercepted:' + submitterId;
            });
          </script>
        </body>
      </html>
    HTML
  end

  # -- Turbo compatibility test pages --
  # Uses a mock Turbo global to test the gem's Turbo workarounds without a CDN dependency.

  get "/lightpanda/turbo_drive" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head><title>Turbo Drive Test</title></head>
        <body>
          <h1 id="page-title">Drive Page</h1>
          <a href="/lightpanda/other" id="drive-link">Go to Other</a>
          <script>
            window.Turbo = { session: { drive: true } };
          </script>
        </body>
      </html>
    HTML
  end

  get "/lightpanda/turbo_form_submit" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head><title>Turbo Form Test</title></head>
        <body>
          <h1>Turbo Form</h1>
          <form id="turbo-test-form" action="/lightpanda/turbo_form_result" method="post">
            <input type="text" id="turbo-name" name="name" value="">
            <button type="submit" id="turbo-submit">Submit</button>
            <button type="submit" id="turbo-save" name="action" value="save">Save</button>
            <button type="submit" id="turbo-alt" formaction="/lightpanda/turbo_form_alt_result">Alt Submit</button>
          </form>
          <script>
            window.Turbo = { session: { drive: false } };
          </script>
        </body>
      </html>
    HTML
  end

  post "/lightpanda/turbo_form_result" do
    name = Rack::Utils.escape_html(params["name"] || "")
    action = Rack::Utils.escape_html(params["action"] || "")
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head><title>Form Result</title></head>
        <body>
          <h1>Result</h1>
          <p id="result-name">#{name}</p>
          <p id="result-action">#{action}</p>
        </body>
      </html>
    HTML
  end

  post "/lightpanda/turbo_form_alt_result" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head><title>Alt Result</title></head>
        <body>
          <h1 id="alt-result">Alt action reached</h1>
        </body>
      </html>
    HTML
  end

  # -- Page with multiple element types for tag_name testing --

  # ─────────────────────────────────────────────────────────────────────
  # Upstream-bug fixtures.
  # Each page exposes a minimal scenario where a real browser succeeds and
  # Lightpanda failed natively without the gem-side workaround. The bugs
  # exercised here (#1, #3, #4) are now fixed or retracted upstream; the
  # fixtures stay to back the regression tests in upstream_bugs_test.rb.
  # ─────────────────────────────────────────────────────────────────────

  # Bug #3 — synthetic clicks must bubble to document so delegated handlers
  # (Stimulus, Turbo) see the event. The test inspects window.__hits which
  # records every click that reached document.
  get "/lightpanda/upstream/event_delegation" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head><title>Event delegation</title></head>
        <body>
          <button id="leaf-btn" type="button">Leaf</button>
          <script>
            window.__hits = [];
            document.addEventListener('click', function(e) {
              window.__hits.push({ phase: 'doc', target: e.target && e.target.id });
            });
            document.body.addEventListener('click', function(e) {
              window.__hits.push({ phase: 'body', target: e.target && e.target.id });
            });
          </script>
        </body>
      </html>
    HTML
  end

  # Bug #4 — native <dialog>. Page exposes a button that calls showModal()
  # and another that calls close(). Tests assert the [open] attribute.
  get "/lightpanda/upstream/dialog" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head><title>Dialog</title></head>
        <body>
          <dialog id="d">
            <p>I am modal</p>
            <button id="dialog-close" type="button" onclick="document.getElementById('d').close('done')">Close</button>
          </dialog>
          <button id="open-modal" type="button" onclick="document.getElementById('d').showModal()">Open modal</button>
          <button id="open-show" type="button" onclick="document.getElementById('d').show()">Open non-modal</button>
          <script>
            window.__closeEvents = [];
            document.getElementById('d').addEventListener('close', function() {
              window.__closeEvents.push(document.getElementById('d').returnValue);
            });
          </script>
        </body>
      </html>
    HTML
  end

  # Bug #1 — Element.click() via callFunctionOn. Local handler must run for
  # plain buttons; submit-button click must POST the form.
  get "/lightpanda/upstream/click_target" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head><title>Click target</title></head>
        <body>
          <button id="counter-btn" type="button">Count</button>
          <p id="counter">0</p>
          <form id="submit-form" action="/lightpanda/upstream/click_submitted" method="post">
            <input type="hidden" name="payload" value="from-button">
            <button id="submit-btn" type="submit">Submit</button>
          </form>
          <a id="nav-link" href="/lightpanda/other">Go elsewhere</a>
          <script>
            (function() {
              var n = 0;
              document.getElementById('counter-btn').addEventListener('click', function() {
                n += 1;
                document.getElementById('counter').textContent = String(n);
              });
            })();
          </script>
        </body>
      </html>
    HTML
  end

  post "/lightpanda/upstream/click_submitted" do
    "<!DOCTYPE html><html><body><h1 id='ok'>Got payload=#{Rack::Utils.escape_html(params['payload'].to_s)}</h1></body></html>"
  end

  # ─────────────────────────────────────────────────────────────────────
  # Hotwire-zone probe fixtures (separate from upstream/* — these check
  # whole-API surfaces required by Turbo Drive / Stimulus, not specific bugs).
  # ─────────────────────────────────────────────────────────────────────

  get "/lightpanda/probe/page" do
    "<!DOCTYPE html><html><head><title>Probe</title></head><body><h1 id='hello'>hi</h1></body></html>"
  end

  # Echoes back the request so the probe can verify fetch + FormData round-trip.
  post "/lightpanda/probe/echo" do
    content_type :json
    {
      method: request.request_method,
      content_type: request.content_type,
      params: params.to_h,
      raw_body_len: request.body.tap(&:rewind).read.bytesize,
    }.to_json
  end

  # Pure side-channel : every POST here increments a settings-stored counter.
  # Lets the probe distinguish "fetch never sent the HTTP request" vs
  # "request landed but Promise.then() never fired".
  set :hit_count, 0

  post "/lightpanda/probe/hit" do
    settings.hit_count += 1
    content_type :json
    { hits: settings.hit_count }.to_json
  end

  get "/lightpanda/probe/hit_count" do
    content_type :json
    { hits: settings.hit_count }.to_json
  end

  post "/lightpanda/probe/reset_hits" do
    settings.hit_count = 0
    "ok"
  end

  # Records every document lifecycle signal from a head script, so the probe
  # can assert which events actually reached page listeners (readystatechange
  # is fired natively since nightly 6736, lightpanda-io/browser#2708).
  # Emits one console call per level so Browser#console_logs capture can be
  # asserted: types, multi-arg text joining, falsy values, and the exclusion
  # of the Turbo activity-tracker sentinels.
  get "/lightpanda/console_logs" do
    <<~HTML
      <!DOCTYPE html>
      <html>
      <head><title>console logs</title></head>
      <body>
        <p>console fixture</p>
        <script>
          console.log("hello", 42, false);
          console.error("boom");
          console.warn("careful");
          // Same prefix the gem's Turbo tracker uses — must NOT be captured.
          // "idle" is safe to emit here: the turbo event is set (idle) by default.
          console.debug("__lightpanda_turbo_idle");
        </script>
      </body>
      </html>
    HTML
  end

  # Exceptions thrown outside an addEventListener listener or a top-level
  # script: a timer, an animation frame, an inline on* handler. Lightpanda
  # only reports these to window's error event from build 10049 (#3755).
  # The closed popover must read as hidden (#3757, build 10052).
  get "/lightpanda/callback_errors" do
    <<~HTML
      <!DOCTYPE html>
      <html>
      <head><title>callback errors</title></head>
      <body>
        <button id="timer" onclick="setTimeout(function() { throw new Error('timer boom'); }, 0)">timer</button>
        <button id="raf" onclick="requestAnimationFrame(function() { throw new Error('raf boom'); })">raf</button>
        <button id="inline" onclick="throw new Error('inline boom')">inline</button>
        <button id="microtask" onclick="queueMicrotask(function() { throw new Error('microtask boom'); })">microtask</button>
        <input id="prefilled" value="hello world">
        <div id="pop" popover>popover secret</div>
        <button id="show-pop" onclick="document.getElementById('pop').showPopover()">show</button>
      </body>
      </html>
    HTML
  end

  # Uncaught page errors, for Browser#page_errors. The whole point is that none
  # of these go through console.* — they're thrown, not logged, which is exactly
  # what console_logs cannot see (Lightpanda emits no Runtime.exceptionThrown).
  # A click triggers the throw so the test can assert the buffer was empty
  # beforehand, mirroring how a real handler dies mid-interaction.
  get "/lightpanda/page_errors" do
    <<~HTML
      <!DOCTYPE html>
      <html>
      <head><title>page errors</title></head>
      <body>
        <button id="thrower">throw</button>
        <button id="rejecter">reject</button>
        <p id="marker">page errors fixture</p>
        <script>
          document.getElementById('thrower').addEventListener('click', function() {
            var absent;
            // Same shape as the solidus taxon-tree failure: a handler reading a
            // property off undefined, with nothing logged anywhere.
            absent.id.toString();
          });
          document.getElementById('rejecter').addEventListener('click', function() {
            Promise.reject(new Error("rejected on purpose"));
          });
        </script>
      </body>
      </html>
    HTML
  end

  get "/lightpanda/probe/lifecycle" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head>
          <title>Lifecycle Probe</title>
          <script>
            window.__lifecycle_log = ["script-eval:" + document.readyState];
            document.addEventListener("readystatechange", function() { window.__lifecycle_log.push("readystatechange:" + document.readyState); });
            document.addEventListener("DOMContentLoaded", function() { window.__lifecycle_log.push("DOMContentLoaded:" + document.readyState); });
            window.addEventListener("load", function() { window.__lifecycle_log.push("window.load:" + document.readyState); });
          </script>
        </head>
        <body><h1>lifecycle probe</h1></body>
      </html>
    HTML
  end

  # Real @hotwired/turbo bundle (vendored UMD build) — NOT the mock Turbo
  # global used by the /lightpanda/turbo_* fixtures above. Serves the
  # end-to-end turbo:load regression in test/features/turbo_load_test.rb.
  get "/lightpanda/probe/turbo_dist.js" do
    content_type "text/javascript"
    File.read(File.expand_path("../fixtures/turbo-8.0.23.umd.js", __dir__))
  end

  # Mirrors the beta-tester pattern that exposed A36: the server renders
  # html[data-turbo-not-loaded] and only Turbo's own turbo:load callback
  # removes it. If Turbo's PageObserver never completes, the attribute sticks.
  get "/lightpanda/probe/turbo_load" do
    <<~HTML
      <!DOCTYPE html>
      <html data-turbo-not-loaded="1">
        <head>
          <title>Turbo Load Probe</title>
          <script>
            window.__turbo_load_fired = false;
            document.addEventListener("turbo:load", function() {
              window.__turbo_load_fired = true;
              document.documentElement.removeAttribute("data-turbo-not-loaded");
            });
          </script>
          <script src="/lightpanda/probe/turbo_dist.js"></script>
        </head>
        <body><h1>Turbo load probe</h1></body>
      </html>
    HTML
  end

  # Kills the browser serving this request, once: the pid is consumed, so the
  # driver's retry after crash recovery loads the page normally.
  class << self
    attr_accessor :crash_pid
  end

  get "/lightpanda/probe/crash_browser" do
    pid = TestApp.crash_pid
    TestApp.crash_pid = nil
    if pid
      Process.kill("KILL", pid)
      sleep 0.5
    end
    "<html><body><p id='recovered'>served</p></body></html>"
  end

  # A turbo-frame whose fetch is aborted mid-flight: the page points the frame
  # at a slow endpoint, then removes its src, which makes Turbo cancel the
  # request (FrameController#sourceURLChanged).
  get "/lightpanda/probe/turbo_frame_abort" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head>
          <title>Turbo Frame Abort</title>
          <script src="/lightpanda/probe/turbo_dist.js"></script>
        </head>
        <body>
          <turbo-frame id="slow-frame"></turbo-frame>
          <button id="plain" onclick="document.body.dataset.clicked = '1'">Plain</button>
        </body>
      </html>
    HTML
  end

  # Fields for typing while Turbo's withPreservedFocus is about to give focus
  # back. renderStream(id) renders a stream with the page's animation frames
  # held until just after `id` takes focus: the moment the restoration lands
  # between the driver's focus call and its first key. If nothing focuses it,
  # the frames run after 100 ms.
  get "/lightpanda/probe/turbo_focus" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head>
          <title>Turbo Focus</title>
          <script src="/lightpanda/probe/turbo_dist.js"></script>
          <script>
            function renderStream(id, target, html) {
              var native = window.requestAnimationFrame;
              var held = [];
              var release = function() {
                window.requestAnimationFrame = native;
                held.splice(0).forEach(function(callback) { callback(performance.now()); });
              };
              window.requestAnimationFrame = function(callback) { return held.push(callback); };
              document.getElementById(id).addEventListener("focus", function() { setTimeout(release, 0); }, { once: true });
              setTimeout(release, 100);
              Turbo.renderStreamMessage('<turbo-stream action="update" target="' + (target || "out") +
                '"><template>' + (html || "rendered") + '</template></turbo-stream>');
            }
          </script>
        </head>
        <body>
          <input id="a">
          <input id="max" maxlength="50">
          <input id="keys" value="draft">
          <div id="editor" contenteditable="true"><p>draft</p></div>
          <div id="swap"><input id="swapped"></div>
          <div id="otp">
            <input id="otp1" maxlength="1"><input id="otp2" maxlength="1"><input id="otp3" maxlength="1">
          </div>
          <p id="out"></p>
          <script>
            document.getElementById("otp").addEventListener("input", function(event) {
              var next = event.target.nextElementSibling;
              if (next) next.focus();
            });
          </script>
        </body>
      </html>
    HTML
  end

  get "/lightpanda/probe/slow_frame" do
    sleep 3
    '<turbo-frame id="slow-frame">late</turbo-frame>'
  end

  get "/lightpanda/elements" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head><title>Elements Page</title></head>
        <body>
          <h1 id="heading">Heading</h1>
          <p id="paragraph">Paragraph text</p>
          <span id="inline">Inline text</span>
          <div id="block">Block text</div>
          <ul id="list">
            <li class="item">Item 1</li>
            <li class="item">Item 2</li>
            <li class="item">Item 3</li>
          </ul>
          <table id="data-table">
            <thead><tr><th>Name</th><th>Value</th></tr></thead>
            <tbody>
              <tr class="row"><td>A</td><td>1</td></tr>
              <tr class="row"><td>B</td><td>2</td></tr>
            </tbody>
          </table>
        </body>
      </html>
    HTML
  end

  # -- HTML5 drag-and-drop dropzone --
  # A vanilla-JS dropzone that reports what a real upload widget reads off the
  # dropped DataTransfer: each item's kind/getAsFile/getAsString/type, plus the
  # files count and types list. Node#drop fires dragenter -> dragover -> drop
  # carrying a DataTransfer, so this records the payload for assertions.

  get "/lightpanda/drop_test" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head><title>Drop Test</title></head>
        <body>
          <div id="dropzone">Drop here</div>
          <ul id="result"></ul>
          <div id="summary"></div>
          <script>
            var dz = document.getElementById('dropzone');
            var result = document.getElementById('result');
            var summary = document.getElementById('summary');
            function add(text) {
              var li = document.createElement('li');
              li.textContent = text;
              result.appendChild(li);
            }
            ['dragenter', 'dragover'].forEach(function(name) {
              dz.addEventListener(name, function(e) { e.preventDefault(); });
            });
            dz.addEventListener('drop', function(e) {
              e.preventDefault();
              var dt = e.dataTransfer;
              for (var i = 0; i < dt.items.length; i++) {
                var item = dt.items[i];
                if (item.kind === 'file') {
                  add('file: ' + item.getAsFile().name);
                } else {
                  (function(type) {
                    item.getAsString(function(s) { add('string: ' + type + ' ' + s); });
                  })(item.type);
                }
              }
              summary.textContent = 'files=' + dt.files.length + ' types=' + dt.types.join(',');
            });
          </script>
        </body>
      </html>
    HTML
  end

  # -- HTML5 drag_to source/target --
  # A draggable source whose dragstart handler stashes a payload, and a
  # dropzone that accepts (preventDefault on dragover) and logs what arrived.
  # Node#drag_to's HTML5 simulation must carry ONE DataTransfer across the
  # whole event sequence for the payload to survive dragstart -> drop.
  # `#not_draggable` exercises the legacy-path detection.
  get "/lightpanda/drag_test" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head><title>Drag Test</title></head>
        <body>
          <div id="drag_source" draggable="true">Drag me</div>
          <div id="not_draggable">Plain text</div>
          <div id="dropzone">Drop here</div>
          <div id="log"></div>
          <script>
            document.getElementById('drag_source').addEventListener('dragstart', function(e) {
              e.dataTransfer.setData('text/plain', 'from-source');
            });
            var dz = document.getElementById('dropzone');
            dz.addEventListener('dragover', function(e) { e.preventDefault(); });
            dz.addEventListener('drop', function(e) {
              e.preventDefault();
              document.getElementById('log').textContent =
                'dropped: ' + e.dataTransfer.getData('text/plain');
            });
          </script>
        </body>
      </html>
    HTML
  end

  # A drag inside a page taller than the viewport: the source sits right
  # above the dropzone, so centering the dropzone can't scroll anywhere, and
  # every dragover's client position must stay inside the viewport.
  get "/lightpanda/drag_scroll_test" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head><title>Drag Scroll Test</title></head>
        <body>
          <div id="drag_source" draggable="true">Drag me</div>
          <div id="dropzone">Drop here</div>
          <div style="height: 4000px">tall page</div>
          <div id="log"></div>
          <script>
            var dz = document.getElementById('dropzone');
            dz.addEventListener('dragover', function(e) {
              e.preventDefault();
              var line = document.createElement('p');
              line.className = 'dragover';
              line.textContent = e.clientX + ',' + e.clientY;
              document.getElementById('log').appendChild(line);
            });
          </script>
        </body>
      </html>
    HTML
  end

  # How a drag ends: `#accepting` cancels dragover (accepts the drop),
  # `#refusing` doesn't. Each logs every drag event it sees, in order.
  get "/lightpanda/drag_end_test" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head><title>Drag End Test</title></head>
        <body>
          <div id="drag_source" draggable="true">Drag me</div>
          <div id="accepting">Accepts drops</div>
          <div id="refusing">Refuses drops</div>
          <div id="log"></div>
          <script>
            ['accepting', 'refusing'].forEach(function(id) {
              var zone = document.getElementById(id);
              ['dragenter', 'dragover', 'dragleave', 'drop'].forEach(function(type) {
                zone.addEventListener(type, function(e) {
                  if (type === 'dragover' && id === 'accepting') e.preventDefault();
                  var line = document.createElement('p');
                  line.className = id + ' ' + type;
                  line.textContent = type;
                  document.getElementById('log').appendChild(line);
                });
              });
            });
          </script>
        </body>
      </html>
    HTML
  end

  get "/lightpanda/hover_test" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head>
          <title>Hover Test</title>
          <style>
            .reveal { display: none; }
            .box { width: 120px; height: 24px; }
            .box:hover .reveal { display: block; }
          </style>
        </head>
        <body>
          <div id="box" class="box"><span id="reveal" class="reveal">revealed</span></div>
          <div id="log"></div>
          <div id="enter_log"></div>
          <button id="outside">Outside</button>
          <script>
            document.getElementById('box').addEventListener('mouseover', function() {
              document.getElementById('log').textContent = 'mouseover-fired';
            });
            // The `mouseenter->controller#open` idiom: a non-bubbling listener
            // on the hovered element itself, which mouseover alone never reaches.
            document.getElementById('box').addEventListener('mouseenter', function() {
              document.getElementById('enter_log').textContent = 'mouseenter-fired';
            });
          </script>
        </body>
      </html>
    HTML
  end

  # A pointer-driven sortable list, as Dragula or jQuery UI build one: the
  # press picks an item, moves with the button held follow the pointer, and
  # the release drops before the item under it.
  get "/lightpanda/pointer_sortable" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head><style>body { margin: 0 } li { height: 40px }</style></head>
        <body>
          <ul id="list"><li id="a">A</li><li id="b">B</li><li id="c">C</li></ul>
          <script>
            var held = null;
            document.addEventListener('mousedown', function(e) {
              if (e.isTrusted && e.target.tagName === 'LI') held = e.target;
            });
            document.addEventListener('mousemove', function(e) {
              if (held && !(e.buttons & 1)) held = null;
            });
            document.addEventListener('mouseup', function(e) {
              var over = document.elementFromPoint(e.clientX, e.clientY);
              if (held && over && over.tagName === 'LI' && over !== held) over.parentNode.insertBefore(held, over);
              held = null;
            });
          </script>
        </body>
      </html>
    HTML
  end

  # Length-limited fields with a live counter and an event log: what a
  # signup form's "too short" message and character counter read.
  get "/lightpanda/length_validity" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <body>
          <form><input id="code" minlength="4" maxlength="6"><input id="free"></form>
          <p id="log"></p>
          <script>
            var log = document.getElementById('log');
            ['code', 'free'].forEach(function(id) {
              var el = document.getElementById(id);
              ['keydown', 'input', 'keyup', 'change'].forEach(function(t) {
                el.addEventListener(t, function() { log.textContent += id + ':' + t + ' '; });
              });
            });
          </script>
        </body>
      </html>
    HTML
  end

  # A seek bar 400px wide at the page's top-left: the click position
  # decides the value, as in media players and range-style widgets.
  get "/lightpanda/click_position" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head><style>body { margin: 0 } #bar { width: 400px; height: 20px }</style></head>
        <body>
          <div id="bar"></div>
          <p id="seek"></p>
          <script>
            document.getElementById('bar').addEventListener('click', function(e) {
              var r = this.getBoundingClientRect();
              document.getElementById('seek').textContent =
                Math.round((e.clientX - r.left) / r.width * 100) + '%';
            });
          </script>
        </body>
      </html>
    HTML
  end

  # A press-and-hold button: it confirms only when the button stays down
  # 300 ms, as delete-confirm and long-press menus do.
  get "/lightpanda/press_and_hold" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <body>
          <button id="hold">Hold to delete</button>
          <p id="result"></p>
          <p id="order"></p>
          <script>
            var btn = document.getElementById('hold'), down = 0;
            ['mousedown', 'contextmenu', 'mouseup', 'click'].forEach(function(t) {
              btn.addEventListener(t, function() { document.getElementById('order').textContent += t + ' '; });
            });
            btn.addEventListener('mousedown', function() { down = Date.now(); });
            btn.addEventListener('mouseup', function() {
              document.getElementById('result').textContent = Date.now() - down >= 300 ? 'deleted' : 'hold longer';
            });
          </script>
        </body>
      </html>
    HTML
  end

  # Click event sequence. `#seq` records every pointer event on the button so
  # tests can assert the mousedown -> mouseup -> click order, and `#widget`
  # mimics select2: the panel opens from a `mousedown` listener (select2 v3
  # binds "mousedown touchstart", never "click").
  get "/lightpanda/click_events_test" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head><title>Click Events Test</title></head>
        <body>
          <button id="btn">Click me</button>
          <div id="seq"></div>
          <div id="widget">choose…</div>
          <div id="panel" style="display: none"><span id="option">Option A</span></div>
          <!-- select2 v3 MULTI with one choice already picked (solidus's
               product taxons picker). select2 opens on a click on the choices
               list but ignores a click inside an existing choice. -->
          <div id="multi" class="select2-container select2-container-multi">
            <ul id="multi-choices" class="select2-choices">
              <li class="select2-search-choice"><div>Brand 1</div><a href="#" class="select2-search-choice-close"></a></li>
              <li class="select2-search-field"><input class="select2-input"></li>
            </ul>
          </div>
          <div id="multi-drop" style="display: none">Clothing</div>
          <!-- select2 v4 single with allowClear and a value: the "×" is the
               first child of the rendered value, next to its text. A press on
               it clears the selection; a press anywhere else only opens. -->
          <span id="clearable" class="select2-selection" role="combobox">
            <span id="clearable-rendered" class="select2-selection__rendered"><span id="clearable-x" class="select2-selection__clear">×</span>Alpha</span>
          </span>
          <div id="clearable-drop" style="display: none">Beta</div>
          <div id="clearable-log"></div>
          <table><tr id="total-row"><th>Total due</th><td>$0.00</td></tr></table>
          <script>
            document.getElementById('multi-choices').addEventListener('click', function(e) {
              if (e.target.closest('.select2-search-choice')) return;
              document.getElementById('multi-drop').style.display = 'block';
            });
            document.getElementById('clearable-x').addEventListener('mousedown', function(e) {
              e.stopPropagation();
              document.getElementById('clearable-log').textContent = 'cleared';
            });
            document.getElementById('clearable').addEventListener('mousedown', function() {
              document.getElementById('clearable-drop').style.display = 'block';
            });
            ['mousedown', 'mouseup', 'click'].forEach(function(name) {
              document.getElementById('btn').addEventListener(name, function() {
                var seq = document.getElementById('seq');
                seq.textContent += (seq.textContent ? ' ' : '') + name;
              });
            });
            document.getElementById('widget').addEventListener('mousedown', function() {
              document.getElementById('panel').style.display = 'block';
            });
          </script>
        </body>
      </html>
    HTML
  end

  # Modal type leniency. The delete button fires `confirm()` (the jquery-ujs /
  # data-confirm idiom), letting tests drive it through `accept_alert` the way
  # real suites (solidus admin) do.
  get "/lightpanda/modal_type_leniency" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head><title>Modal Type Leniency</title></head>
        <body>
          <button id="delete">Delete</button>
          <div id="outcome"></div>
          <script>
            document.getElementById('delete').addEventListener('click', function() {
              var ok = confirm('Are you sure?');
              document.getElementById('outcome').textContent = ok ? 'deleted' : 'kept';
            });
          </script>
        </body>
      </html>
    HTML
  end

  # A 200 page embedding an iframe whose document is a 404.
  get "/lightpanda/with_missing_frame" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head><title>Missing Frame</title></head>
        <body>
          <h1>Top document</h1>
          <iframe src="/lightpanda/missing_frame_document"></iframe>
        </body>
      </html>
    HTML
  end

  get "/lightpanda/missing_frame_document" do
    status 404
    headers "X-Frame-Document" => "1"
    "<p>gone</p>"
  end

  # Pre-arm state across accept/dismiss blocks: an unwrapped alert, a button
  # that opens nothing, and a confirm whose answer the page records.
  get "/lightpanda/modal_prearm" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head><title>Modal Pre-arm</title></head>
        <body>
          <button id="alert" onclick="alert('earlier alert')">Alert</button>
          <button id="noop" onclick="void 0">Nothing</button>
          <button id="delete" onclick="document.getElementById('outcome').textContent = confirm('Delete?') ? 'deleted' : 'kept'">Delete</button>
          <div id="outcome"></div>
        </body>
      </html>
    HTML
  end

  # -- Download page --
  # A link to an attachment response. Unlike Capybara's own /download.csv
  # (text/csv with NO Content-Disposition, which Lightpanda renders rather than
  # downloads), /lightpanda/report.csv sends `Content-Disposition: attachment`,
  # which is what Lightpanda's Browser.setDownloadBehavior keys off (PR #2722).
  get "/lightpanda/download_page" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head><title>Download Page</title></head>
        <body>
          <a id="dl" href="/lightpanda/report.csv" download>Download report</a>
        </body>
      </html>
    HTML
  end

  get "/lightpanda/report.csv" do
    content_type "text/csv"
    attachment "report.csv"
    "name,score\nlightpanda,100\n"
  end

  # -- Viewport / responsive page --
  # Two mutually exclusive CTAs gated by a `@media` width breakpoint, which is
  # the shape `window_size` -> Emulation.setDeviceMetricsOverride has to get
  # right: at a desktop viewport only #desktop-cta is visible, at a narrow one
  # only #mobile-cta. Both carry the same text so a driver that ignores the
  # media query surfaces as Capybara::Ambiguous rather than a silent pass.
  get "/lightpanda/viewport" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head>
          <title>Viewport Page</title>
          <style>
            #mobile-cta { display: none; }
            @media (max-width: 500px) {
              #desktop-cta { display: none; }
              #mobile-cta { display: block; }
            }
          </style>
        </head>
        <body>
          <a id="desktop-cta" href="/lightpanda/other">Get started</a>
          <a id="mobile-cta" href="/lightpanda/other">Get started</a>
          <div id="mq-log"></div>
          <script>
            // Breakpoint listener for the resize pin (upstream #3378): a real
            // browser fires `change` when the viewport crosses 500px.
            window.matchMedia('(max-width: 500px)').addEventListener('change', function(e) {
              document.getElementById('mq-log').textContent += 'change:' + e.matches + ';';
            });
          </script>
        </body>
      </html>
    HTML
  end

  # -- Keyboard activation (upstream #3264, build >= 8842) --
  # Every control here is driven through CDP Input.dispatchKeyEvent, which
  # builds a *trusted* KeyboardEvent — the precondition for the browser's
  # keypress/activation synthesis. The handlers only log, so the assertions
  # stay independent of the anchor default action (upstream #3179, closed).
  get "/lightpanda/keyboard_activation" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head><title>Keyboard Activation</title></head>
        <body>
          <button type="button" id="btn">Press me</button>
          <a id="link" href="/lightpanda/other">A link</a>
          <input type="checkbox" id="cb">
          <form id="f" action="/lightpanda/other" method="get">
            <input type="text" id="field" name="q" value="hello">
            <input type="submit" id="submit-btn" value="Go">
          </form>
          <div id="log"></div>
          <div id="keypress-log"></div>
          <script>
            var log = document.getElementById('log');
            function record(name) { log.textContent = name; }
            document.getElementById('btn').addEventListener('click', function() {
              record('button-clicked');
            });
            document.getElementById('link').addEventListener('click', function(e) {
              // Cancel the default action: this example asserts that the
              // activation event reached the anchor, not that Lightpanda
              // navigates (see upstream #3179).
              e.preventDefault();
              record('link-clicked');
            });
            document.getElementById('field').addEventListener('keypress', function(e) {
              document.getElementById('keypress-log').textContent = 'keypress:' + e.key;
            });
          </script>
        </body>
      </html>
    HTML
  end

  # -- Keyboard editing (upstream #3298, build >= 8937) --
  # Backspace/Delete arriving through CDP Input.dispatchKeyEvent edit the
  # control: a cancelable trusted `beforeinput`, then `input`, both carrying
  # inputType deleteContentBackward / deleteContentForward. The log records
  # every such event so the assertions can prove which fired and which didn't.
  # A filter that only listens for key events, as DataTables column filters
  # and autocompletes commonly do, and an iframe whose <body> is the editing
  # host, as in TinyMCE and CKEditor 4.
  get "/lightpanda/key_listeners" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <body>
          <label for="filter">Province</label> <input id="filter">
          <p id="info">Showing 3 of 3 entries</p>
          <p id="keys"></p>
          <input id="top-field">
          <iframe id="editor" srcdoc="<body contenteditable='true'><p>Draft</p></body>"></iframe>
          <script>
            var provinces = ['ON', 'QC', 'NT'];
            var filter = document.getElementById('filter');
            filter.addEventListener('keyup', function() {
              var shown = provinces.filter(function(p) { return p.indexOf(filter.value) === 0; }).length;
              document.getElementById('info').textContent = 'Showing ' + shown + ' of 3 entries';
            });
            ['keydown', 'keypress', 'keyup'].forEach(function(type) {
              filter.addEventListener(type, function(e) {
                document.getElementById('keys').textContent += type + ':' + e.key + ' ';
              });
            });
          </script>
        </body>
      </html>
    HTML
  end

  get "/lightpanda/keyboard_editing" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head><title>Keyboard Editing</title></head>
        <body>
          <input type="text" id="field" value="abc">
          <textarea id="area">abc</textarea>
          <input type="text" id="veto" value="abc">
          <div id="log"></div>
          <script>
            var log = document.getElementById('log');
            function track(el) {
              el.addEventListener('beforeinput', function(e) { log.textContent += 'beforeinput:' + e.inputType + ';'; });
              el.addEventListener('input', function(e) { log.textContent += 'input:' + e.inputType + ';'; });
            }
            track(document.getElementById('field'));
            track(document.getElementById('area'));
            document.getElementById('veto').addEventListener('beforeinput', function(e) { e.preventDefault(); });
          </script>
        </body>
      </html>
    HTML
  end

  # -- Pointer focus + typing (upstream #3702 / #3424 / #3592) --
  # A click must move focus the way a real pointer press does, and
  # send_keys must type where a user would (caret after a pre-filled value).
  get "/lightpanda/focus" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head><title>Focus</title></head>
        <body>
          <input type="text" id="first">
          <input type="text" id="second">
          <input type="text" id="prefilled" value="foo">
          <textarea id="area">foo</textarea>
          <label id="label" for="labelled">Labelled</label>
          <input type="text" id="labelled">
          <button type="button" id="disabled-button" disabled>Disabled</button>
          <div id="plain">Plain text</div>
          <div id="editor" contenteditable="true"><p id="editor-child">Edit me</p></div>
          <div id="flat-editor" contenteditable="true">Edit me</div>
          <div id="guarded"><span id="guarded-inner">Keeps focus</span></div>
          <select id="pets">
            <option value="cat">Cat</option>
            <option value="dog" disabled>Dog</option>
            <optgroup label="Exotic" disabled><option value="axolotl">Axolotl</option></optgroup>
          </select>
          <select id="dupes">
            <option value="x">First</option>
            <option value="x">Second</option>
          </select>
          <script>
            document.getElementById('guarded').addEventListener('mousedown', function(e) { e.preventDefault(); });
          </script>
        </body>
      </html>
    HTML
  end

  # -- A request that never gets a response (upstream #3654, CORS on by
  # default from build 9883). The page is served from 127.0.0.1; the fetch
  # targets `localhost` on the same port — a different origin — and the app
  # sends no Access-Control-Allow-Origin, so the browser blocks it.
  get "/lightpanda/cross_origin_fetch" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head><title>Cross-origin fetch</title></head>
        <body>
          <div id="result">pending</div>
          <script>
            var target = 'http://localhost:' + location.port + '/lightpanda/cors_target';
            fetch(target)
              .then(function() { document.getElementById('result').textContent = 'allowed'; })
              .catch(function() { document.getElementById('result').textContent = 'blocked'; });
          </script>
        </body>
      </html>
    HTML
  end

  get "/lightpanda/cors_target" do
    "target"
  end

  # -- Click-triggered navigations whose server round-trip outlasts the
  # click's sniff window (Browser#wait_for_idle). Lightpanda announces the
  # navigation (Page.frameStartedLoading, ~5 ms) long before it swaps the
  # execution context (when the response lands), so these pin that the click
  # waits for the new document instead of returning on the old one.
  NAV_WAIT_DELAY = 0.3

  # A loopback port nothing listens on, for a navigation that must fail with a
  # refused connection. Bound then released, so it is free; an ephemeral port is
  # never on the Fetch bad-port list, which Lightpanda blocks before connecting
  # since upstream #4430 (11651). Port 1, used before, is on that list, so the
  # click got net::ERR_UNSAFE_PORT and never tried to connect.
  REFUSED_PORT = TCPServer.open("127.0.0.1", 0) { |server| server.addr[1] }

  get "/lightpanda/nav_wait" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head><title>Nav wait</title></head>
        <body>
          <a id="slow-link" href="/lightpanda/nav_wait/slow">Slow link</a>
          <a id="redirect-link" href="/lightpanda/nav_wait/redirect">Redirect link</a>
          <a id="top-link" href="/lightpanda/nav_wait/slow" target="_top">Top link</a>
          <button id="js-nav" onclick="window.location = '/lightpanda/nav_wait/slow'">JS nav</button>
          <button id="inert">Inert</button>
          <button id="push" onclick="history.pushState({}, '', '/lightpanda/nav_wait/pushed')">Push</button>
          <a id="anchor" href="#section">Anchor</a>
          <a id="refused" href="http://127.0.0.1:#{REFUSED_PORT}/unreachable">Refused</a>
          <a id="module-link" href="/lightpanda/nav_wait/module">Module link</a>
          <a id="turbo-handback-link" href="/lightpanda/nav_wait/slow"
             onclick="document.dispatchEvent(new Event('turbo:before-fetch-request')); setTimeout(function () { document.dispatchEvent(new Event('turbo:before-fetch-response')) }, 20)">Turbo handback link</a>
          <form id="module-form" action="/lightpanda/nav_wait/module" method="post">
            <button id="module-submit" type="submit">Module submit</button>
          </form>
          <div id="section">Section</div>
        </body>
      </html>
    HTML
  end

  get "/lightpanda/nav_wait/slow" do
    sleep NAV_WAIT_DELAY
    <<~HTML
      <!DOCTYPE html>
      <html><head><title>Slow Page</title></head><body><h1>Slow Page</h1></body></html>
    HTML
  end

  get "/lightpanda/nav_wait/redirect" do
    sleep NAV_WAIT_DELAY
    redirect "/lightpanda/other"
  end

  # The page answers at once, but its module script (where apps load
  # Stimulus, Bootstrap's data-api, Turbo) arrives NAV_WAIT_DELAY later and
  # only then arms #armed. A click on #armed before it ran is lost.
  %w[get post].each do |verb|
    send(verb, "/lightpanda/nav_wait/module") do
      <<~HTML
        <!DOCTYPE html>
        <html>
          <head>
            <title>Module Page</title>
            <script type="module" src="/lightpanda/nav_wait/module.js"></script>
          </head>
          <body>
            <button id="armed">Armed</button>
            <div id="result"></div>
          </body>
        </html>
      HTML
    end
  end

  get "/lightpanda/nav_wait/module.js" do
    sleep NAV_WAIT_DELAY
    content_type "text/javascript"
    <<~JS
      document.getElementById("armed").addEventListener("click", () => {
        document.getElementById("result").textContent = "handled";
      });
    JS
  end

  # -- visit readiness. go_to waits 2 s for Page.loadEventFired, then polls
  # document.readyState. A module script arriving after that wait leaves the
  # document `interactive` while it is pending (Lightpanda #4554, 11988), so
  # these delays must exceed the 2 s event wait.
  VISIT_SCRIPT_DELAY = 2.5
  VISIT_IFRAME_DELAY = 8

  # A long page with an anchor: a `visit` to `#section` from here is a
  # same-document navigation from Lightpanda #5022 (13027, in 1.0.8).
  get "/lightpanda/visit_wait/fragment" do
    <<~HTML
      <h1 id="top">Top</h1>
      <div style="height: 3000px"></div>
      <p id="section">Section</p>
      <script>
        window.documentMarker = Math.random();
        addEventListener('hashchange', () => document.body.dataset.hash = location.hash);
      </script>
    HTML
  end

  get "/lightpanda/visit_wait/no_content" do
    status 204
  end

  # The page leaves for /replacement while the test's visit to /replaced is
  # still waiting for its response.
  get "/lightpanda/visit_wait/leaves_soon" do
    "<script>setTimeout(() => { location.href = '/lightpanda/visit_wait/replacement' }, 200)</script>"
  end

  get "/lightpanda/visit_wait/replaced" do
    sleep 1
    "<p id='replaced'>Replaced</p>"
  end

  get "/lightpanda/visit_wait/replacement" do
    sleep 0.5
    "<p id='replacement'>Replacement</p>"
  end

  get "/lightpanda/visit_wait/initial_fetch" do
    <<~HTML
      <button onclick="this.textContent = window.preloaded || 'duplicate preload'">Open</button>
      <script>
        addEventListener('load', () => setTimeout(() => {
          fetch('/lightpanda/visit_wait/avatar').then(r => r.text()).then(value => window.preloaded = value)
        }, 20))
      </script>
    HTML
  end

  get "/lightpanda/visit_wait/avatar" do
    sleep 0.12
    "ready"
  end

  get "/lightpanda/visit_wait/late_module" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head>
          <title>Late module</title>
          <script type="module" src="/lightpanda/visit_wait/late_module.js"></script>
        </head>
        <body><div id="result">pending</div></body>
      </html>
    HTML
  end

  get "/lightpanda/visit_wait/late_module.js" do
    sleep VISIT_SCRIPT_DELAY
    content_type "text/javascript"
    'document.getElementById("result").textContent = "ran";'
  end

  # DOMContentLoaded fires at once, but the iframe holds the load event back
  # for VISIT_IFRAME_DELAY: the document stays `interactive` the whole time.
  get "/lightpanda/visit_wait/slow_iframe" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head><title>Slow iframe</title></head>
        <body>
          <div id="ready">ready</div>
          <iframe src="/lightpanda/visit_wait/slow_iframe_body"></iframe>
        </body>
      </html>
    HTML
  end

  get "/lightpanda/visit_wait/slow_iframe_body" do
    sleep VISIT_IFRAME_DELAY
    "<!DOCTYPE html><html><body>late frame</body></html>"
  end

  # Lightpanda sends Page.loadEventFired and Page.domContentEventFired for
  # every frame, with no frameId. Here the iframe finishes long before the
  # page, whose deferred script holds DOMContentLoaded and load back for
  # VISIT_DEFER_DELAY — under the 2 s event wait, so only an event can end
  # the wait early. Forem's comment permalink page (a Twitter widget iframe,
  # deferred dropdown script) failed exactly this way.
  VISIT_DEFER_DELAY = 1.2

  get "/lightpanda/visit_wait/fast_iframe" do
    <<~HTML
      <!DOCTYPE html>
      <html>
        <head>
          <title>Fast iframe</title>
          <script defer src="/lightpanda/visit_wait/slow_defer.js"></script>
        </head>
        <body>
          <div id="result">pending</div>
          <iframe src="/lightpanda/visit_wait/fast_frame"></iframe>
        </body>
      </html>
    HTML
  end

  get "/lightpanda/visit_wait/fast_frame" do
    "<!DOCTYPE html><html><body>fast frame</body></html>"
  end

  get "/lightpanda/visit_wait/slow_defer.js" do
    sleep VISIT_DEFER_DELAY
    content_type "text/javascript"
    'document.getElementById("result").textContent = "ran";'
  end

  get "/lightpanda/visit_wait/link_to_fast_iframe" do
    <<~HTML
      <!DOCTYPE html>
      <html><head><title>Link</title></head>
      <body><a id="go" href="/lightpanda/visit_wait/fast_iframe">Go</a></body></html>
    HTML
  end

  # -- go_back / go_forward across history entries. /lightpanda/history/*
  # answers every sub-path with the same page so a driver that wrongly
  # *reloads* a pushState entry gets a 200 (and fails on the lost JS state),
  # not a 404 that would hide the real defect.
  # -- Links to schemes the browser can't fetch. The mailto: address points at
  # this server, so a build that mangles it into `http://mailto:someone@<host>/`
  # visibly leaves the page instead of failing a DNS lookup somewhere else.
  get "/lightpanda/external_links" do
    <<~HTML
      <!DOCTYPE html>
      <html><head><title>External links</title></head><body>
        <a id="mail" href="mailto:someone@#{request.host_with_port}"><span>Email us</span></a>
        <a id="phone" href="tel:+15555550100">Call us</a>
        <script>
          window.__kept = true;
          window.__clicks = [];
          document.addEventListener('click', function (e) { window.__clicks.push(e.defaultPrevented); });
        </script>
      </body></html>
    HTML
  end

  # `support` repeats jQuery 1.12's own load-time detection, which decides
  # whether delegated change/submit handlers can work at all.
  get "/lightpanda/global_event_handlers" do
    <<~HTML
      <!DOCTYPE html>
      <html><head><title>Global event handlers</title>
        <script>
          window.support = {change: 'onchange' in window, submit: 'onsubmit' in window,
                            focusin: 'onfocusin' in window};
        </script>
      </head><body>
        <form id="form" action="/lightpanda/global_event_handlers" method="get">
          <select id="country" name="country"><option>France</option><option>Brazil</option></select>
        </form>
        <script>
          window.__seen = [];
          window.__cancelled = [];
          window.onchange = function (e) { window.__seen.push('window:' + e.target.id); };
          document.onchange = function (e) { window.__seen.push('document:' + e.target.id); };
          window.addEventListener('change', function (e) { window.__cancelled.push(e.defaultPrevented); });
        </script>
      </body></html>
    HTML
  end

  get %r{/lightpanda/history(/.*)?} do
    <<~HTML
      <!DOCTYPE html>
      <html><head><title>History</title></head><body><h1>History</h1></body></html>
    HTML
  end
end
