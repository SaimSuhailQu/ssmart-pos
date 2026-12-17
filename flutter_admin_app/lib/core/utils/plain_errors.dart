/// Plain-words failure messages for user-facing surfaces
/// (v2.7.210, selling-ready audit).
///
/// Raw exceptions (`Failed: $e`) leaked Firebase/SDK wording to the
/// shopkeeper at five sites. Every failure the user can see should
/// say what did not happen, the likely cause in plain words, and
/// the next step — never a stack-flavoured string. The technical
/// detail is deliberately dropped from the surface; it belongs in
/// logs, not in front of a customer at the counter.
String plainFailureMessage(String action, Object error) {
  final lower = error.toString().toLowerCase();
  if (lower.contains('permission') ||
      lower.contains('denied') ||
      lower.contains('unauthorized') ||
      lower.contains('unauthenticated')) {
    return "Couldn't $action — the server refused it. "
        'Check you are signed in with the shop account, then try again.';
  }
  if (lower.contains('timeout') ||
      lower.contains('timed out') ||
      lower.contains('network') ||
      lower.contains('socket') ||
      lower.contains('unavailable') ||
      lower.contains('connection') ||
      lower.contains('offline')) {
    return "Couldn't $action — the server didn't answer. "
        'Check the internet connection and try again; '
        'nothing was changed.';
  }
  if (lower.contains('not found')) {
    return "Couldn't $action — that record is no longer there. "
        'Refresh and check the current list.';
  }
  return "Couldn't $action. Nothing was changed — try again, "
      'and if it keeps happening, note what you tapped and report it.';
}
