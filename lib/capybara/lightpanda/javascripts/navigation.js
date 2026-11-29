// --- Navigation requests ---
// Counts the cross-document navigations the top page has requested (a link,
// a form submit, a location assignment) through the Navigation API's
// `navigate` event, which fires synchronously when the navigation is
// requested. Lightpanda starts the navigation (Page.frameStartedNavigating)
// a little later, occasionally more than Browser#wait_for_idle's sniff
// window after the click returned; the count lets it keep waiting for that
// start instead of returning on the page being left. Frames don't count:
// wait_for_idle follows the main frame only.
//
// A request the page cancels (preventDefault) or takes over (intercept)
// never starts a navigation, so it is taken back out of the count: left in,
// every link click of a Navigation API router would wait out the grace.
// This listener is registered before the page's own, so it can't read the
// outcome yet; it wraps the event's two methods instead, and they run
// during the same dispatch, before the count can be read.
var _navigationRequests = 0;
function _watchNavigateOutcome(e) {
  var dropped = false;
  function drop() {
    if (dropped) return;
    dropped = true;
    if (_navigationRequests > 0) _navigationRequests--;
  }
  var preventDefault = e.preventDefault;
  var intercept = e.intercept;
  if (typeof preventDefault === 'function') {
    e.preventDefault = function() {
      var result = preventDefault.apply(e, arguments);
      // A non-cancelable request (a traversal to another document) goes on.
      if (e.defaultPrevented) drop();
      return result;
    };
  }
  if (typeof intercept === 'function') {
    e.intercept = function() {
      // Throws when the request can't be intercepted: it then goes on.
      var result = intercept.apply(e, arguments);
      drop();
      return result;
    };
  }
}
function _trackNavigationRequests(win) {
  if (win !== win.top || !win.navigation || !win.navigation.addEventListener) return;
  win.navigation.addEventListener('navigate', function(e) {
    if (e.destination && e.destination.sameDocument) return;
    _navigationRequests++;
    _watchNavigateOutcome(e);
  });
}
function takeNavigationRequests() {
  var count = _navigationRequests;
  _navigationRequests = 0;
  return count;
}
_trackNavigationRequests(window);
