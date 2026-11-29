// --- Navigation requests ---
// Counts the cross-document navigations the top page has requested (a link,
// a form submit, a location assignment) through the Navigation API's
// `navigate` event, which fires synchronously when the navigation is
// requested. Lightpanda starts the navigation (Page.frameStartedNavigating)
// a little later, occasionally more than Browser#wait_for_idle's sniff
// window after the click returned; the count lets it keep waiting for that
// start instead of returning on the page being left. Frames don't count:
// wait_for_idle follows the main frame only.
var _navigationRequests = 0;
function _trackNavigationRequests(win) {
  if (win !== win.top || !win.navigation || !win.navigation.addEventListener) return;
  win.navigation.addEventListener('navigate', function(e) {
    if (!(e.destination && e.destination.sameDocument)) _navigationRequests++;
  });
}
function takeNavigationRequests() {
  var count = _navigationRequests;
  _navigationRequests = 0;
  return count;
}
_trackNavigationRequests(window);
