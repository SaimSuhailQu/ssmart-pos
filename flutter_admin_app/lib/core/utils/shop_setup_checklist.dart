/// First-run setup checklist for a new shop (v2.7.210,
/// selling-ready bar).
///
/// A shop that just installed the app sees empty screens with no
/// order of operations. This is the order: products, customers,
/// vendors, first sale, admin password, first backup. Each step is
/// judged from data the app already holds — never guessed, never
/// stored separately, so the checklist can never disagree with the
/// shop's actual state. Pure and unit-tested; the Settings surface
/// only renders it.
class ShopSetupStep {
  final String title;
  final String hint;
  final bool done;

  const ShopSetupStep({
    required this.title,
    required this.hint,
    required this.done,
  });
}

class ShopSetupChecklist {
  final List<ShopSetupStep> steps;

  const ShopSetupChecklist(this.steps);

  int get doneCount => steps.where((s) => s.done).length;
  bool get complete => doneCount == steps.length;

  /// One plain-words line for the Settings row.
  String get summaryLine => complete
      ? 'All set — every setup step is done.'
      : '$doneCount of ${steps.length} setup steps done.';
}

ShopSetupChecklist shopSetupChecklist({
  required int productCount,
  required int customerCount,
  required int vendorCount,
  required int saleCount,
  required bool adminPasswordSet,
  required bool hasBackup,
}) {
  return ShopSetupChecklist([
    ShopSetupStep(
      title: 'Add your products',
      hint: 'Catalog tab — name and price for what you sell.',
      done: productCount > 0,
    ),
    ShopSetupStep(
      title: 'Add khata customers',
      hint: 'Khata tab — people who take goods on credit.',
      done: customerCount > 0,
    ),
    ShopSetupStep(
      title: 'Add your vendors',
      hint: 'Vendors tab — suppliers you buy from on account.',
      done: vendorCount > 0,
    ),
    ShopSetupStep(
      title: 'Make your first sale',
      hint: 'Checkout — cash, online or khata, the day sale starts here.',
      done: saleCount > 0,
    ),
    ShopSetupStep(
      title: 'Set the admin password',
      hint: 'Settings — asked before old vendor records can be changed.',
      done: adminPasswordSet,
    ),
    ShopSetupStep(
      title: 'Take your first backup',
      hint: 'Settings — Cloud backup to Google Drive.',
      done: hasBackup,
    ),
  ]);
}
