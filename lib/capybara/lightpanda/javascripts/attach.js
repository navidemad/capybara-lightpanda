// --- Public surface ---
// The one place that names window._lightpanda. References the function/var
// declarations from turbo.js, navigation.js and predicates.js (hoisted into the same IIFE
// scope by AutoScripts). Runs last in the concatenation order.
window._lightpanda = {
  turbo: {
    pending: function() { return _pendingTurboOps; },
    idle: function() { return _pendingTurboOps <= 0; },
    restoringFocus: function() { return _pendingFocusRestorations > 0; }
  },
  navigation: {
    takeRequests: takeNavigationRequests
  },

  isVisible: isVisible,
  isObscured: isObscured,
  isDisabled: isDisabled,
  contentEditableState: contentEditableState,
  isContentEditable: isContentEditable,
  pointerFocusTarget: pointerFocusTarget,
  hasTextareaText: hasTextareaText,
  visibleText: visibleText,
  findHints: findHints
};
