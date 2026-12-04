import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/deep_link/pending_deep_link.dart';

/// Buffering/drain rules for cold-start deep links (Phase 3). The
/// buffer is pure Dart, so these run without the app-links plugin or
/// a widget tree: they pin the exact-once replay the handler relies
/// on. Widget-level timing (post-frame drain, license-gate
/// placement) is verified on the device — see the Phase 3 report.

Uri _link(String action) =>
    Uri.parse('ssmartpos://quick-entry?action=$action');

void main() {
  test('empty buffer takes null', () {
    final buffer = PendingDeepLink();
    expect(buffer.hasPending, isFalse);
    expect(buffer.take(), isNull);
  });

  test('offer then take returns the link exactly once', () {
    final buffer = PendingDeepLink();
    buffer.offer(_link('loan'));
    expect(buffer.hasPending, isTrue);
    expect(buffer.take(), _link('loan'));
    expect(buffer.hasPending, isFalse);
    expect(buffer.take(), isNull);
  });

  test('a newer offer replaces the pending link', () {
    final buffer = PendingDeepLink();
    buffer.offer(_link('loan'));
    buffer.offer(_link('wasool'));
    expect(buffer.take(), _link('wasool'));
    expect(buffer.take(), isNull);
  });

  test('an identical pending offer is ignored', () {
    final buffer = PendingDeepLink();
    buffer.offer(_link('loan'));
    buffer.offer(_link('loan'));
    expect(buffer.take(), _link('loan'));
    expect(buffer.take(), isNull);
  });

  test('the launch-link echo is suppressed until the first drain', () {
    final buffer = PendingDeepLink();
    buffer.offer(_link('loan'));
    expect(buffer.take(), _link('loan'));
    // getInitialLink + the first stream event both deliver the launch
    // link: the echo must not re-queue it.
    buffer.offer(_link('loan'));
    expect(buffer.hasPending, isFalse);
  });

  test('after the first drain a repeat tap navigates again', () {
    final buffer = PendingDeepLink();
    buffer.offer(_link('loan'));
    expect(buffer.take(), _link('loan'));
    buffer.suppressEcho = false;
    buffer.offer(_link('loan'));
    expect(buffer.take(), _link('loan'));
  });

  test('a different link resets echo suppression for the old one', () {
    final buffer = PendingDeepLink();
    buffer.offer(_link('loan'));
    expect(buffer.take(), _link('loan'));
    buffer.offer(_link('expense'));
    expect(buffer.take(), _link('expense'));
    // The replayed link is now the expense one; the loan echo is
    // still suppressed while suppression is on.
    buffer.offer(_link('loan'));
    expect(buffer.take(), _link('loan'));
  });

  test('clear drops the pending link', () {
    final buffer = PendingDeepLink();
    buffer.offer(_link('order'));
    buffer.clear();
    expect(buffer.hasPending, isFalse);
    expect(buffer.take(), isNull);
  });
}
