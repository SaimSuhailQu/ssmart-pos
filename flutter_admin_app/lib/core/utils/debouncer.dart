import 'dart:async';

/// Coalesces rapid repeat calls (keystrokes) into one delayed action.
///
/// A search field that re-filters a full list and rebuilds on EVERY
/// keystroke stutters while typing. Routing the filter state update
/// through a [Debouncer] waits until typing pauses, then applies the
/// latest value once. The text field itself stays uncontrolled, so
/// typed characters always appear at once — only the list filtering
/// lags, by [delay].
///
/// Callers must [cancel] in `dispose` (a pending timer firing after
/// dispose would call `setState` on a dead widget) and cancel in any
/// clear button (otherwise a pending keystroke value resurrects a
/// just-cleared search).
class Debouncer {
  Debouncer({this.delay = const Duration(milliseconds: 200)});

  final Duration delay;
  Timer? _timer;

  void call(void Function() action) {
    _timer?.cancel();
    _timer = Timer(delay, action);
  }

  void cancel() {
    _timer?.cancel();
    _timer = null;
  }
}
