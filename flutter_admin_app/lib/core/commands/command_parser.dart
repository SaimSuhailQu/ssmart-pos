/// Natural-language command parser for Quick Entry.
///
/// Turns shop-floor shorthand into structured actions:
///   "jamshad mamu loan 700"   -> khata LOAN  Rs 700 to Jamshad Mamu
///   "wasool jamshad mamu 700" -> khata PAYMENT Rs 700 from Jamshad Mamu
///   "walls merchant order 7000" -> vendor PO Rs 7,000 (unpaid)
///   "falak naz pay 3000 cash"  -> vendor PAYMENT Rs 3,000 (Cash)
///   "falak got 5000"          -> vendor PAYMENT Rs 5,000 (Cash)
///   "jamshad got 500"         -> khata LOAN Rs 500 to Jamshad (he got it)
///   "coca cola bill 8520"      -> vendor BILL Rs 8,520 on the open PO
///   "electricity bill kharcha 2500" -> expense Rs 2,500
///   "jamshad ko 2.5k udhaar"   -> khata LOAN Rs 2,500 (k = thousand)
///   "jamshad se 500rs wapas"   -> khata PAYMENT Rs 500 (rs suffix)
///   "bijli 2500"               -> expense Rs 2,500
///
/// Rule-based (not AI): keyword + fuzzy name + trailing amount. English and
/// Roman-Urdu keywords both work. Pure Dart — no Flutter dependency, so it
/// is unit-testable. NEVER executes anything; it only describes intent.
/// The UI must always show [preview] and get explicit confirm before writing.
///
/// Dates: "yesterday" or an explicit DD-MM-YYYY / YYYY-MM-DD anywhere in
/// the text books the entry on that day (past dates stamp at noon local,
/// the same rule the dialogs use). No date mentioned means today. Future
/// dates are refused. "kal" is deliberately NOT a date word — in Roman
/// Urdu it means both yesterday and tomorrow.
library;

enum CommandAction {
  khataLoan, // udhaar diya — customer owes more
  khataWasool, // wasool hua — payment received, customer owes less
  vendorOrder, // purchase order to a vendor (unpaid -> payable)
  vendorPayment, // payment TO a vendor (reduces what the shop owes)
  vendorBill, // bill/delivery added to a vendor's open PO (shop owes more)
  expense, // shop expense
  sale, // word-based sale entry (v2.7.122, step 4 of the deep-AI program)
  unknown,
}

/// The six payment methods the vendor Pay dialog stores. Command parsing
/// canonicalises to exactly these strings so Daily Cash predicates agree.
const vendorPaymentMethods = [
  'Cash',
  'Cash (Previous Day)',
  'Bank Transfer',
  'JazzCash',
  'EasyPaisa',
  'Cheque',
];

/// One catalog product the sale parser can match against
/// (v2.7.122, step 4). The price is the catalog selling price (0
/// when unset); the stock is the on-hand count the card warns about
/// when the sale asks for more than is left.
class ProductEntry {
  final int id; // catalog product id
  final String name;
  final double price;
  final int stock;
  const ProductEntry(this.id, this.name, this.price, this.stock);
}

/// One parsed sale line: a catalog product, a quantity, and the
/// per-unit price actually charged. [priceFromWords] is true when
/// the shopkeeper named the total ("for 500") and the unit price is
/// total / quantity; false when the total comes from the catalog
/// price. [ambiguous] is true when several catalog products match
/// the words closely — [candidates] are the other close matches and
/// the card must ask which one before Confirm. Never guessed: an
/// ambiguous item is refused by the executor until it is picked.
class ParsedSaleItem {
  final int productId;
  final String productName;
  final int quantity;
  final double unitPrice;
  final bool priceFromWords;
  final int stock;
  final bool ambiguous;
  final List<ProductEntry> candidates;

  const ParsedSaleItem({
    required this.productId,
    required this.productName,
    required this.quantity,
    required this.unitPrice,
    required this.priceFromWords,
    required this.stock,
    this.ambiguous = false,
    this.candidates = const [],
  });

  ParsedSaleItem copyWith({
    int? productId,
    String? productName,
    double? unitPrice,
    int? stock,
    bool? ambiguous,
    bool? priceFromWords,
    List<ProductEntry>? candidates,
  }) {
    return ParsedSaleItem(
      productId: productId ?? this.productId,
      productName: productName ?? this.productName,
      quantity: quantity,
      unitPrice: unitPrice ?? this.unitPrice,
      priceFromWords: priceFromWords ?? this.priceFromWords,
      stock: stock ?? this.stock,
      ambiguous: ambiguous ?? this.ambiguous,
      candidates: candidates ?? this.candidates,
    );
  }
}

/// One line of a photographed vendor bill (v2.7.133, step 10 of
/// the deep-AI program). [amount] is the LINE total as read from the
/// photo; null when the figure could not be read — the line is then
/// named on the card as not added, never guessed. [uncertain] is
/// true when the vision read marked the line unsure.
class BillPhotoLine {
  final String name;
  final int quantity;
  final double? amount;
  final bool uncertain;

  const BillPhotoLine({
    required this.name,
    this.quantity = 1,
    this.amount,
    this.uncertain = false,
  });
}

class ParsedCommand {
  final CommandAction action;
  final String? entityName; // best fuzzy match (customer or vendor name)
  final String? entityId; // matched record id/key when available
  final List<String> candidates; // other close matches (disambiguation)
  final double? amount;
  final String preview; // human sentence, e.g. "Add Rs 700 loan to Jamshad Mamu"
  final bool confident; // true only when action + entity + amount all resolved

  /// The parsed sale lines, [CommandAction.sale] only. For a sale,
  /// [entityId]/[entityName] are the matched PRODUCT (so the
  /// corrections memory can learn "sold 2 atta" -> that product);
  /// [saleCustomerId]/[saleCustomerName] are the khata customer,
  /// when the words put the sale on credit.
  final List<ParsedSaleItem> saleItems;

  /// The khata customer a credit sale is owed to, sale only.
  final String? saleCustomerId;
  final String? saleCustomerName;

  /// The checkout-attempt id minted once per entry (v2.7.122): the
  /// executor claims it before writing, so a Confirm retried after
  /// a flaky save can never write the sale twice. Null when the
  /// caller did not mint one — the executor mints one for that
  /// single call instead.
  final String? clientTxId;

  /// The merge entry id for a vendor order (v2.7.159): minted once
  /// when the entry is born — the photo read, or the typed parse —
  /// and carried across every rebuild and every Confirm tap, so the
  /// merge path in [saveVendorPurchaseOrder] can tell a retried
  /// Confirm from a new bill. Before this, the executor passed no
  /// id, so every Confirm minted a fresh one and a manual
  /// double-Confirm added the same bill twice (the v2.7.140
  /// duplicate guard warned on the card first, but the write itself
  /// had no defence). Null for every other action, and for legacy
  /// callers that never minted one — the service then mints per
  /// call, as before.
  final int? billEntryId;

  /// Canonical payment method.
  ///
  /// vendorPayment: always set (default 'Cash'). khataWasool: the
  /// channel the words named (v2.7.120) — 'Cash', 'Bank Transfer',
  /// 'JazzCash', 'EasyPaisa', 'Cheque' or 'Card'; null when the words
  /// name no channel, and the card asks Cash or Online then instead
  /// of silently writing Cash. Other actions carry no method.
  final String? method;

  /// Book date for the entry, date-only local. Null means today.
  final DateTime? entryDate;

  /// The photographed bill's lines, [CommandAction.vendorOrder]
  /// only (v2.7.133, step 10). Empty for every other entry — a
  /// typed order carries no lines. Lines with a null amount are
  /// named on the card as not added; the executor skips them.
  final List<BillPhotoLine> billLines;

  /// Close vendor matches for a photographed bill, when the read
  /// vendor name matches several vendors closely — the card shows
  /// them as picks, never guesses. Empty when the vendor matched
  /// clearly or not at all.
  final List<NameEntry> billVendorCandidates;

  /// True when any field of the photographed bill was read unsure —
  /// the card marks those fields with "?" and Confirm stays blocked
  /// until the shopkeeper taps "Checked".
  final bool billUncertain;

  /// True when the bill's own total could not be read, so [amount]
  /// is the lines added up — the card says so plainly.
  final bool billTotalFromLines;

  /// The photographed bill as a base64 data URL (the same shape the
  /// vendor PO sheet stores in `bill_url`), so the photo stays with
  /// the purchase order. Null for every non-photo entry.
  final String? billPhotoDataUrl;

  /// True when the shopkeeper confirmed the read vendor name as a
  /// NEW vendor (the card's "Add as new vendor" tap) — the write
  /// then creates a purchase order under that name. False for a
  /// matched vendor and for every non-photo entry.
  final bool billVendorIsNew;

  const ParsedCommand({
    required this.action,
    this.entityName,
    this.entityId,
    this.candidates = const [],
    this.amount,
    required this.preview,
    required this.confident,
    this.method,
    this.entryDate,
    this.saleItems = const [],
    this.saleCustomerId,
    this.saleCustomerName,
    this.clientTxId,
    this.billEntryId,
    this.billLines = const [],
    this.billVendorCandidates = const [],
    this.billUncertain = false,
    this.billTotalFromLines = false,
    this.billPhotoDataUrl,
    this.billVendorIsNew = false,
  });

  factory ParsedCommand.unknown(String why) => ParsedCommand(
        action: CommandAction.unknown,
        preview: why,
        confident: false,
      );

  /// An edit of the parsed entry — the Ask sheet's Change step
  /// (v2.7.110) amends the amount or method before Confirm, and the
  /// dashboard records the change as a correction.
  ParsedCommand copyWith({
    double? amount,
    String? method,
    String? entityName,
    String? entityId,
    String? preview,
    List<ParsedSaleItem>? saleItems,
    List<String>? candidates,
    String? clientTxId,
    int? billEntryId,
    bool? confident,
  }) {
    return ParsedCommand(
      action: action,
      amount: amount ?? this.amount,
      entityName: entityName ?? this.entityName,
      entityId: entityId ?? this.entityId,
      method: method ?? this.method,
      preview: preview ?? this.preview,
      confident: confident ?? this.confident,
      candidates: candidates ?? this.candidates,
      entryDate: entryDate,
      saleItems: saleItems ?? this.saleItems,
      saleCustomerId: saleCustomerId,
      saleCustomerName: saleCustomerName,
      clientTxId: clientTxId ?? this.clientTxId,
      billEntryId: billEntryId ?? this.billEntryId,
      billLines: billLines,
      billVendorCandidates: billVendorCandidates,
      billUncertain: billUncertain,
      billTotalFromLines: billTotalFromLines,
      billPhotoDataUrl: billPhotoDataUrl,
      billVendorIsNew: billVendorIsNew,
    );
  }

  /// A copy with an explicit method, including null — clearing a
  /// method the words never named (v2.7.120: the brain's wasool
  /// channel ask). [copyWith] cannot clear, it keeps the old value
  /// when passed null.
  ParsedCommand withMethod(String? method) {
    return ParsedCommand(
      action: action,
      amount: amount,
      entityName: entityName,
      entityId: entityId,
      method: method,
      preview: preview,
      confident: confident,
      candidates: candidates,
      entryDate: entryDate,
      saleItems: saleItems,
      saleCustomerId: saleCustomerId,
      saleCustomerName: saleCustomerName,
      clientTxId: clientTxId,
      billEntryId: billEntryId,
      billLines: billLines,
      billVendorCandidates: billVendorCandidates,
      billUncertain: billUncertain,
      billTotalFromLines: billTotalFromLines,
      billPhotoDataUrl: billPhotoDataUrl,
      billVendorIsNew: billVendorIsNew,
    );
  }

  /// A photographed bill whose vendor the shopkeeper just picked
  /// from the card's candidates (v2.7.133): the vendor is resolved,
  /// the candidates clear, and the entry is confident when it has
  /// a total — the executor's guard then lets it write.
  ParsedCommand withBillVendor(NameEntry vendor) {
    return ParsedCommand(
      action: action,
      amount: amount,
      entityName: vendor.name,
      entityId: vendor.id,
      method: method,
      preview: preview,
      confident: amount != null,
      candidates: candidates,
      entryDate: entryDate,
      saleItems: saleItems,
      saleCustomerId: saleCustomerId,
      saleCustomerName: saleCustomerName,
      clientTxId: clientTxId,
      billEntryId: billEntryId,
      billLines: billLines,
      billVendorCandidates: const [],
      billUncertain: billUncertain,
      billTotalFromLines: billTotalFromLines,
      billPhotoDataUrl: billPhotoDataUrl,
      billVendorIsNew: false,
    );
  }

  /// A photographed bill whose read vendor name the shopkeeper
  /// confirmed as a NEW vendor (v2.7.133): the write creates a
  /// purchase order under that name. The name stays the read name;
  /// there is no record id yet, so [billVendorIsNew] is what the
  /// executor's guard checks.
  ParsedCommand withBillNewVendor() {
    return ParsedCommand(
      action: action,
      amount: amount,
      entityName: entityName,
      entityId: null,
      method: method,
      preview: preview,
      confident: amount != null,
      candidates: candidates,
      entryDate: entryDate,
      saleItems: saleItems,
      saleCustomerId: saleCustomerId,
      saleCustomerName: saleCustomerName,
      clientTxId: clientTxId,
      billEntryId: billEntryId,
      billLines: billLines,
      billVendorCandidates: const [],
      billUncertain: billUncertain,
      billTotalFromLines: billTotalFromLines,
      billPhotoDataUrl: billPhotoDataUrl,
      billVendorIsNew: true,
    );
  }

  /// A photographed bill whose total the shopkeeper just corrected
  /// in the Change step (v2.7.133): the total is now their figure,
  /// not the lines added up — the "total from the lines" note no
  /// longer applies. [copyWith] cannot clear a bool, hence this.
  ParsedCommand withBillTotalFromLines(bool value) {
    return ParsedCommand(
      action: action,
      amount: amount,
      entityName: entityName,
      entityId: entityId,
      method: method,
      preview: preview,
      confident: confident,
      candidates: candidates,
      entryDate: entryDate,
      saleItems: saleItems,
      saleCustomerId: saleCustomerId,
      saleCustomerName: saleCustomerName,
      clientTxId: clientTxId,
      billEntryId: billEntryId,
      billLines: billLines,
      billVendorCandidates: billVendorCandidates,
      billUncertain: billUncertain,
      billTotalFromLines: value,
      billPhotoDataUrl: billPhotoDataUrl,
      billVendorIsNew: billVendorIsNew,
    );
  }
}

/// A named record the parser can match against (customer or vendor).
class NameEntry {
  final String id; // record key for writes
  final String name;
  const NameEntry(this.id, this.name);
}

class CommandParser {
  static const loanWords = {
    'loan', 'udhaar', 'udhar', 'qarza', 'qarz', 'karz', 'diya', 'diye',
    'dia', 'dena', 'deni', 'debit'
  };
  static const wasoolWords = {
    'wasool', 'wasuli', 'wasooli', 'vasool', 'received', 'receive',
    'collection', 'jama', 'payment received', 'liya', 'wapas'
  };
  static const orderWords = {'order', 'po', 'purchase', 'maal', 'stock'};
  static const payWords = {
    'pay', 'paid', 'payment', 'payments', 'ada', 'adaigi'
  };
  static const billWords = {'bill', 'bills', 'invoice'};
  static const expenseWords = {
    'expense', 'kharcha', 'kharch', 'rent', 'salary',
    'utilities', 'chaai', 'chai', 'bijli', 'gas'
  };
  /// Sale words (v2.7.122, step 4): "sold 2 atta for 500 cash",
  /// "sold 3 Lays 150", "2 atta bech diya 500". Checked before every
  /// other action word — "sold 2 atta udhaar" is a sale on credit,
  /// not a loan.
  static const saleWords = {
    'sold', 'sell', 'sale', 'becha', 'bech', 'bechna', 'beche', 'bechay',
  };
  /// Credit words for a sale on udhaar: the sale is owed to the
  /// shop, so it needs a customer (matched in the sale branch).
  static const khataWords = {'khata', 'udhaar', 'udhar', 'credit'};

  /// Fillers allowed after the amount in step 2 (the same words
  /// [_stripKeywords] strips as noise: postpositions and verb tails).
  /// Kept in sync with that list by hand — if a filler is added
  /// there, add it here too, or verb-after-amount phrasings using
  /// it will stay unknown.
  static const _tailFillers = {
    'paisay', 'paisa', 'rupees', 'rupee', 'got', 'hua', 'hue', 'gaya', 'gayi',
    'kiya', 'kar', 'hai', 'ko', 'ka', 'ki', 'se', 'ne',
    // v2.7.122: 'each'/'per' after the amount ("sold 2 atta 250
    // each") means the amount is per unit — the tail must accept it
    // or the amount fails to parse.
    'each', 'per',
  };

  /// Step-2 amount pattern: the amount, then optionally a tail of
  /// ONLY known words (action words + the fillers above), e.g.
  /// 'jamshad ko 500 dena', 'jamshad ko 2.5k udhaar diya'. A tail
  /// containing any other word does not match at all, so the input
  /// stays unknown instead of mis-parsing ('jamshad 500 xyz' is
  /// still unknown). Group 1 = digits, group 3 = the k/rs/rps//-
  /// suffix, group 4 = the tail (null when absent).
  static final RegExp _amountPattern = _buildAmountPattern();

  static RegExp _buildAmountPattern() {
    final words = <String>{
      ...loanWords,
      ...wasoolWords,
      ...orderWords,
      ...billWords,
      ...expenseWords,
      ..._tailFillers,
    }.map(RegExp.escape).toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    // Longest first so the two-word phrase 'payment received'
    // (in wasoolWords) wins over its single-word parts.
    final unit = r'\b(?:' + words.join('|') + r')\b';
    final tail = '(?:$unit(?:\\s+$unit)*)';
    return RegExp(
      r'(?:^|\s)(\d[\d,]*(\.\d{1,2})?)\s*(k|rs|rps|/-)?(?:\s+(' +
          tail +
          r'))?\s*$',
      caseSensitive: false,
    );
  }

  /// Parse [raw] against known [customers], [vendors] and catalog
  /// [products].
  ///
  /// If [actionHint] is given (e.g. from a widget button) and the text
  /// contains no action keyword of its own, the hint wins.
  ParsedCommand parse(
    String raw, {
    List<NameEntry> customers = const [],
    List<NameEntry> vendors = const [],
    List<ProductEntry> products = const [],
    CommandAction? actionHint,
  }) {
    final text = raw.trim();
    if (text.isEmpty) {
      return ParsedCommand.unknown('Type a command, e.g. "jamshad mamu loan 700"');
    }

    // 1. date words — explicit date first, then "yesterday". Either way
    // the word is removed so it can't pollute the name match.
    var working = text;
    DateTime? entryDate;
    final dateMatch = _firstExplicitDate(working);
    if (dateMatch != null) {
      final parsed = _parseExplicitDate(dateMatch);
      if (parsed == null) {
        return ParsedCommand.unknown(
            'Could not read that date — use DD-MM-YYYY, e.g. "02-12-2026".');
      }
      if (parsed.isAfter(_today())) {
        return ParsedCommand.unknown(
            'That date is in the future — commands can only be dated today or earlier.');
      }
      entryDate = parsed;
      working = working.replaceRange(dateMatch.start, dateMatch.end, ' ');
    } else if (RegExp(r'\byesterday\b', caseSensitive: false)
        .hasMatch(working)) {
      entryDate = _today().subtract(const Duration(days: 1));
    }
    working = working.replaceAll(
        RegExp(r'\byesterday\b', caseSensitive: false), ' ');

    // 1b. trailing method words ("… 3000 cash", "… 3000 previous day")
    // sit AFTER the amount, so strip them before the amount regex runs
    // and remember the first (rightmost) one as the payment method.
    // Middle-of-text method words are still picked up in step 4.
    String? tailMethod;
    var strippedTail = true;
    while (strippedTail) {
      strippedTail = false;
      for (final entry in _tailMethodPhrases) {
        final m = RegExp(
          r'\b' + RegExp.escape(entry.$1) + r'\s*$',
          caseSensitive: false,
        ).firstMatch(working);
        if (m != null) {
          tailMethod ??= entry.$2;
          working = working.substring(0, m.start).trimRight();
          strippedTail = true;
          break;
        }
      }
    }

    // 2. amount = last number-like token (supports 700 / 7,000 /
    // 7000.50, plus counter shorthand: 2.5k = 2500, 500rs = 500,
    // 500/- = 500). The amount must start on a word boundary so a
    // stray digit inside a word can never be read as the amount.
    // The amount may be followed by a tail of ONLY known words
    // (action words + fillers, see [_amountPattern]): Roman Urdu
    // puts the verb after the amount ('jamshad ko 500 dena',
    // 'jamshad ko 2.5k udhaar diya'), and the tail is folded back
    // into the text below so those words still drive the action.
    // Inputs that previously failed here (e.g. "… 2.5k") now parse;
    // every input that parsed before parses identically — the suffix
    // group is empty for plain amounts, and a missing tail is
    // exactly the old end-of-string match.
    //
    // A sale may name NO amount ("sold 2 atta") — the total then
    // comes from the catalog price in the sale branch, so a missing
    // amount is not a failure when a sale word is present. Every
    // other action still needs its amount.
    final amountMatch = _amountPattern.firstMatch(working);
    double? amount;
    String rest;
    String combinedRest;
    if (amountMatch == null) {
      if (!_hasWord(working.toLowerCase(), saleWords)) {
        return ParsedCommand.unknown(
            'No amount found — end with a number, e.g. "… 700"');
      }
      amount = null;
      rest = working.trim().toLowerCase();
      combinedRest = rest;
    } else {
      amount =
          double.tryParse(amountMatch.group(1)!.replaceAll(',', ''));
      if (amount == null || amount <= 0) {
        return ParsedCommand.unknown('Could not read the amount.');
      }
      if (amountMatch.group(3)?.toLowerCase() == 'k') {
        amount *= 1000;
      }
      rest = working.substring(0, amountMatch.start).trim().toLowerCase();
      if (rest.isEmpty) {
        return ParsedCommand.unknown(
            'Who is this for? Add a name, e.g. "jamshad mamu loan 700"');
      }
      // The tail (capture group 4) carries the action words when the
      // verb follows the amount ('500 dena', '2.5k udhaar diya'):
      // fold it back in for action/method detection and keyword
      // stripping, so the name still strips cleanly. No tail =
      // exactly the old behaviour.
      final tail = amountMatch.group(4);
      combinedRest = tail == null ? rest : '$rest ${tail.toLowerCase()}';
    }

    // 3. action keyword (may appear anywhere); fall back to hint.
    // 'bill' is resolved separately below: it means a vendor bill when
    // the name matches a vendor, an expense otherwise.
    final hasBill = _hasWord(combinedRest, billWords);
    var action = _detectAction(combinedRest);
    if (action == CommandAction.unknown && actionHint != null) {
      action = actionHint;
    }
    // 'got' with no other action word is resolved by who got it
    // (step 5): a vendor who got money was paid; a customer who got
    // something took it on credit. 'bill' is resolved the same way
    // in step 6.
    final gotPending = action == CommandAction.unknown &&
        !hasBill &&
        _hasWord(combinedRest, {'got'});
    if (action == CommandAction.unknown && !hasBill && !gotPending) {
      return ParsedCommand.unknown(
          'Unknown action — use loan/udhaar, wasool, order, pay, bill, or kharcha.');
    }

    // 3b. A sale takes its own branch: quantity + item + catalog
    // price, the khata customer when the words put it on credit,
    // and the method ask — the shared name/entity flow below is for
    // people, not products.
    if (action == CommandAction.sale) {
      return _parseSale(
        rest: combinedRest,
        tailMethod: tailMethod,
        amount: amount,
        entryDate: entryDate,
        customers: customers,
        products: products,
      );
    }
    // Past here the amount is always present: the only amount-less
    // path is a sale, and sales returned above.
    if (amount == null) {
      return ParsedCommand.unknown(
          'No amount found — end with a number, e.g. "… 700"');
    }

    // 4. payment method (vendor payments and wasool), then strip
    // all keywords so only the name remains. A trailing method word
    // (step 1b) wins over one in the middle of the text. Wasool
    // (v2.7.120) detects its channel the same way, but null when the
    // words name none — the card asks Cash or Online then, instead
    // of silently writing Cash.
    String? method;
    if (action == CommandAction.vendorPayment) {
      method = _vendorTailMethod(tailMethod) ?? _detectMethod(combinedRest);
    } else if (action == CommandAction.khataWasool) {
      method = _wasoolTailMethod(tailMethod) ??
          CommandParser.detectWasoolChannel(combinedRest);
    }
    rest = _stripKeywords(combinedRest);

    // 5. entity name via fuzzy match (customers for khata, vendors for
    // vendor actions).
    final pool = action == CommandAction.vendorOrder ||
            action == CommandAction.vendorPayment ||
            action == CommandAction.vendorBill
        ? vendors
        : customers;
    final namePart = rest.trim();
    // A bare 'bill' with no other action word is resolved in step 6
    // (vendor bill vs expense), so it must not fail name matching here
    // against the customer pool before it gets there.
    final billPending = hasBill && action == CommandAction.unknown;
    if (namePart.isEmpty &&
        action != CommandAction.expense &&
        !billPending) {
      return ParsedCommand.unknown('Who is this for? Add a name.');
    }
    NameEntry? match;
    List<String> candidates = [];
    if (!billPending &&
        action != CommandAction.expense &&
        action != CommandAction.unknown &&
        pool.isNotEmpty) {
      final scored = _rankMatches(namePart, pool);
      if (scored.isEmpty) {
        return ParsedCommand.unknown(
            'No match for "$namePart" — check the spelling or add them first.');
      }
      match = scored.first;
      candidates = scored.skip(1).take(2).map((e) => e.name).toList();
    }
    // 'got' deferred from step 3: resolve by who got it. A vendor
    // match means they were paid; a customer match means they took
    // it on credit. The method is detected here, now that the
    // action is known (step 4 ran while it was still unknown).
    if (gotPending && !billPending && namePart.isNotEmpty) {
      if (vendors.isNotEmpty) {
        final vScored = _rankMatches(namePart, vendors);
        if (vScored.isNotEmpty) {
          action = CommandAction.vendorPayment;
          match = vScored.first;
          candidates =
              vScored.skip(1).take(2).map((e) => e.name).toList();
        }
      }
      if (action == CommandAction.unknown && customers.isNotEmpty) {
        final cScored = _rankMatches(namePart, customers);
        if (cScored.isNotEmpty) {
          action = CommandAction.khataLoan;
          match = cScored.first;
          candidates =
              cScored.skip(1).take(2).map((e) => e.name).toList();
        }
      }
      if (action == CommandAction.unknown) {
        return ParsedCommand.unknown(
            'No match for "$namePart" — check the spelling or add them first.');
      }
      if (action == CommandAction.vendorPayment) {
        method = _vendorTailMethod(tailMethod) ?? _detectMethod(combinedRest);
      }
    }

    // 6. 'bill' with no other action: vendor bill when the name matches
    // a vendor, expense otherwise ("electricity bill 2500" stays an
    // expense; "coca cola bill 8520" becomes a vendor bill).
    if (hasBill && action == CommandAction.unknown) {
      if (vendors.isNotEmpty) {
        // Rank against the vendor list (not the pool above, which is
        // the customer list while the bill action is still unresolved).
        final scored = _rankMatches(namePart, vendors);
        if (scored.isNotEmpty) {
          action = CommandAction.vendorBill;
          match = scored.first;
          candidates = scored.skip(1).take(2).map((e) => e.name).toList();
        } else {
          action = CommandAction.expense;
        }
      } else {
        action = CommandAction.expense;
      }
    }
    if (action == CommandAction.unknown) {
      // Bill path with an empty vendor list lands here only via the
      // expense fallback above; anything else is genuinely unknown.
      return ParsedCommand.unknown(
          'Unknown action — use loan/udhaar, wasool, order, pay, bill, or kharcha.');
    }

    // 7. build preview
    final amt = _fmt(amount);
    final dateSuffix =
        entryDate == null ? '' : ' (dated ${_fmtDate(entryDate)})';
    switch (action) {
      case CommandAction.khataLoan:
        return ParsedCommand(
          action: action,
          entityName: match?.name,
          entityId: match?.id,
          candidates: candidates,
          amount: amount,
          preview: 'Add Rs $amt loan to ${match!.name}\u2019s khata',
          confident: true,
          entryDate: entryDate,
        );
      case CommandAction.khataWasool:
        return ParsedCommand(
          action: action,
          entityName: match?.name,
          entityId: match?.id,
          candidates: candidates,
          amount: amount,
          preview: 'Record Rs $amt received (wasool) from ${match!.name}',
          confident: true,
          method: method,
          entryDate: entryDate,
        );
      case CommandAction.vendorOrder:
        return ParsedCommand(
          action: action,
          entityName: match?.name,
          entityId: match?.id,
          candidates: candidates,
          amount: amount,
          preview: 'Create Rs $amt purchase order to ${match!.name} (unpaid)',
          confident: true,
          entryDate: entryDate,
          // Minted once per parse (v2.7.159): the card carries this
          // id across Confirm taps, so a retried Confirm reuses it
          // and the merge path can tell it from a new bill.
          billEntryId: DateTime.now().millisecondsSinceEpoch,
        );
      case CommandAction.vendorPayment:
        return ParsedCommand(
          action: action,
          entityName: match?.name,
          entityId: match?.id,
          candidates: candidates,
          amount: amount,
          preview: 'Pay Rs $amt to ${match!.name} ($method)$dateSuffix',
          confident: true,
          method: method,
          entryDate: entryDate,
        );
      case CommandAction.vendorBill:
        return ParsedCommand(
          action: action,
          entityName: match?.name,
          entityId: match?.id,
          candidates: candidates,
          amount: amount,
          preview:
              'Add Rs $amt bill to ${match!.name}\u2019s account$dateSuffix',
          confident: true,
          entryDate: entryDate,
        );
      case CommandAction.expense:
        final label = namePart.isEmpty ? 'expense' : namePart;
        return ParsedCommand(
          action: action,
          entityName: label,
          amount: amount,
          preview: 'Record Rs $amt expense ($label)',
          confident: true,
          entryDate: entryDate,
        );
      case CommandAction.sale:
        // Unreachable: sales return from the sale branch (step 3b)
        // before this switch. Present only so the switch stays
        // exhaustive now that the enum has a sale case.
        return ParsedCommand.unknown(
            'A sale takes the sale path — this should not be reached.');
      case CommandAction.unknown:
        return ParsedCommand.unknown('Unknown action.');
    }
  }

  CommandAction _detectAction(String rest) {
    // 'payment received' is a wasool phrase — check it before the
    // pay words, or every wasool would read as a vendor payment.
    if (rest.contains('payment received')) return CommandAction.khataWasool;
    // Sale first (v2.7.122): "sold 2 atta udhaar" is a sale on
    // credit, not a loan — the sale word wins over 'udhaar'.
    if (_hasWord(rest, saleWords)) return CommandAction.sale;
    if (_hasWord(rest, payWords)) return CommandAction.vendorPayment;
    if (_hasWord(rest, loanWords)) return CommandAction.khataLoan;
    if (_hasWord(rest, wasoolWords)) return CommandAction.khataWasool;
    if (_hasWord(rest, orderWords)) return CommandAction.vendorOrder;
    if (_hasWord(rest, expenseWords)) return CommandAction.expense;
    return CommandAction.unknown;
  }

  /// The sale branch (v2.7.122, step 4): "sold 2 atta for 500 cash",
  /// "sold 3 Lays 150", "sold 2 atta" (catalog price), "sold 2 atta
  /// udhaar to Jamshad 500" (on credit). One item per command — the
  /// shopkeeper says one sale at a time, and the card confirms it
  /// before anything is written.
  ///
  /// The amount rule, stated on the card: a named amount is the
  /// TOTAL ("for 500" = Rs 500 for the lot; "250 each" = Rs 250 per
  /// piece). No amount means the catalog price × quantity. The
  /// method is Cash/Online when the words name a channel, 'Khata
  /// (Udhaar)' when the words put it on credit (a customer must
  /// match), and null when the words name none — the card asks Cash
  /// or Online then, never silently Cash.
  ParsedCommand _parseSale({
    required String rest,
    required String? tailMethod,
    required double? amount,
    required DateTime? entryDate,
    required List<NameEntry> customers,
    required List<ProductEntry> products,
  }) {
    final perUnit = RegExp(r'\b(each|per)\b').hasMatch(rest);
    final isKhata = _hasWord(rest, khataWords);
    // Strip every keyword so only names and the quantity remain.
    var namePart = _stripKeywords(rest);
    // A credit sale needs its customer first: match them, then
    // take their words out so the item match sees only the item
    // ("2 atta jamshad" -> customer Jamshad, item "2 atta"). The
    // customer's name can sit anywhere in the words and the item
    // words pollute a whole-text fuzzy match ("atta jamshad"
    // scores 0.33 against "Jamshad Mamu", below the bar), so every
    // contiguous run of words is tried against the customers and
    // the best run wins — highest score, then longest run, then
    // latest in the text (the customer usually comes last). The
    // winning run's words — as typed, so a typo'd name still comes
    // out — are removed by position, so the item match sees only
    // the item.
    NameEntry? customer;
    if (isKhata) {
      final words = namePart.split(' ');
      NameEntry? best;
      var bestScore = 0.0;
      var bestLen = 0;
      var bestStart = -1;
      for (var len = words.length; len >= 1; len--) {
        for (var start = 0; start + len <= words.length; start++) {
          final window = words.sublist(start, start + len).join(' ');
          for (final c in customers) {
            final s = _scoreMatch(_norm(window), _norm(c.name));
            if (s < 0.55) continue;
            if (s > bestScore ||
                (s == bestScore && len > bestLen) ||
                (s == bestScore && len == bestLen && start > bestStart)) {
              best = c;
              bestScore = s;
              bestLen = len;
              bestStart = start;
            }
          }
        }
      }
      if (best == null) {
        return ParsedCommand.unknown(
            'Who is this on credit for? Add their name, e.g. "sold 2 atta udhaar to Jamshad 500".');
      }
      customer = best;
      namePart = [
        ...words.sublist(0, bestStart),
        ...words.sublist(bestStart + bestLen),
      ].join(' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    }
    // Quantity: a bare number leading the item ("2 atta") or
    // trailing it ("atta 2") — but only when the name without it
    // still matches a product, so "atta 5kg" never reads its 5 as
    // a quantity. No number means one.
    var qty = 1;
    var itemPart = namePart;
    final tokens = itemPart.split(' ');
    if (tokens.isNotEmpty && int.tryParse(tokens.first) != null) {
      qty = int.parse(tokens.first);
      itemPart = tokens.skip(1).join(' ').trim();
    } else if (tokens.length > 1 && int.tryParse(tokens.last) != null) {
      final withoutLast = tokens.take(tokens.length - 1).join(' ').trim();
      if (_rankProducts(withoutLast, products).isNotEmpty) {
        qty = int.parse(tokens.last);
        itemPart = withoutLast;
      }
    }
    if (qty <= 0) qty = 1;
    final itemName = itemPart.trim();
    if (itemName.isEmpty) {
      return ParsedCommand.unknown(
          'What did you sell? Add an item, e.g. "sold 2 atta for 500".');
    }
    if (products.isEmpty) {
      return ParsedCommand.unknown(
          'No catalog loaded — open the POS once so the catalog syncs, then try again.');
    }
    final ranked = _rankProducts(itemName, products);
    if (ranked.isEmpty) {
      return ParsedCommand.unknown(
          'No match for "$itemName" in the catalog — check the spelling or add it first.');
    }
    final best = ranked.first;
    final second = ranked.length > 1 ? ranked[1] : null;
    // Ambiguous when a rival is close (within 0.10) or the best is
    // only a weak fuzzy hit (below 0.75) — the card asks which one,
    // and Confirm stays blocked until it is picked. Never guessed.
    final ambiguous =
        (second != null && (best.$2 - second.$2) < 0.10) || best.$2 < 0.75;
    // Price: a named amount is the total (or per-unit with 'each');
    // no amount means the catalog price × quantity. The unit price
    // is rounded to the paisa and the total is the sum of the
    // rounded lines, so the card, the sale record and the stock
    // lines all carry the same figure — a spoken total that does
    // not divide evenly (500 / 3) shows as Rs 500.01 on the card
    // before Confirm, never silently after.
    double unitPrice;
    double total;
    var priceFromWords = false;
    if (amount != null) {
      priceFromWords = true;
      if (perUnit) {
        unitPrice = _round2(amount);
        total = _round2(unitPrice * qty);
      } else {
        unitPrice = _round2(amount / qty);
        total = _round2(unitPrice * qty);
      }
    } else {
      unitPrice = _round2(best.$1.price);
      if (unitPrice <= 0) {
        return ParsedCommand.unknown(
            '${best.$1.name} has no price in the catalog — add a price first.');
      }
      total = _round2(unitPrice * qty);
    }
    // Method: credit wins over any channel word; a channel the
    // words named (cash / by JazzCash / online) is the method; none
    // named means null and the card asks.
    String? method;
    if (isKhata) {
      method = 'Khata (Udhaar)';
    } else {
      method = _saleTailMethod(tailMethod) ??
          CommandParser.detectWasoolChannel(rest);
    }
    final item = ParsedSaleItem(
      productId: best.$1.id,
      productName: best.$1.name,
      quantity: qty,
      unitPrice: unitPrice,
      priceFromWords: priceFromWords,
      stock: best.$1.stock,
      ambiguous: ambiguous,
      candidates: ambiguous
          ? ranked.skip(1).take(2).map((e) => e.$1).toList()
          : const [],
    );
    final amt = _fmt(total);
    final methodSuffix = method == null
        ? ''
        : isKhata
            ? ' on udhaar to ${customer!.name}'
            : ' ($method)';
    return ParsedCommand(
      action: CommandAction.sale,
      entityName: best.$1.name,
      entityId: best.$1.id.toString(),
      candidates: ambiguous
          ? ranked.skip(1).take(2).map((e) => e.$1.name).toList()
          : const [],
      amount: total,
      saleItems: [item],
      saleCustomerId: customer?.id,
      saleCustomerName: customer?.name,
      preview: 'Sell $qty × ${best.$1.name} for Rs $amt$methodSuffix',
      confident: true,
      method: method,
      entryDate: entryDate,
    );
  }

  /// A trailing method word, kept only when it is a sale method
  /// (Cash or an online channel). 'Cash (Previous Day)' is a
  /// money-out source, never a sale method.
  String? _saleTailMethod(String? tailMethod) {
    const channels = {
      'Cash',
      'Bank Transfer',
      'JazzCash',
      'EasyPaisa',
      'Cheque',
      'Card',
    };
    return tailMethod != null && channels.contains(tailMethod)
        ? tailMethod
        : null;
  }

  bool _hasWord(String rest, Set<String> words) {
    // Phrases first ('cash tomorrow'), then single words, all on
    // word boundaries so 'paid' never matches inside another word.
    final ordered = words.toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    return ordered.any(
        (w) => RegExp(r'\b' + RegExp.escape(w) + r'\b').hasMatch(rest));
  }

  /// Trailing method phrases, longest first. Only the rightmost one
  /// decides the method; the rest are stripped as noise.
  /// (v2.7.120) Preposition variants ("by JazzCash", "through
  /// EasyPaisa") so a channel named after the amount still parses,
  /// plus 'Card' and 'in hand' — wasool channels, not vendor
  /// methods. A preposition variant always precedes its bare form:
  /// 'by cash' must win over 'cash', or the 'by' would be left
  /// behind and the amount would fail to parse.
  static const _tailMethodPhrases = [
    ('cash tomorrow', 'Cash (Previous Day)'),
    ('tomorrow', 'Cash (Previous Day)'),
    ('cash previous day', 'Cash (Previous Day)'),
    ('previous day', 'Cash (Previous Day)'),
    ('by bank transfer', 'Bank Transfer'),
    ('through bank transfer', 'Bank Transfer'),
    ('via bank transfer', 'Bank Transfer'),
    ('bank transfer', 'Bank Transfer'),
    ('by jazz cash', 'JazzCash'),
    ('through jazz cash', 'JazzCash'),
    ('via jazz cash', 'JazzCash'),
    ('jazz cash', 'JazzCash'),
    ('by easy paisa', 'EasyPaisa'),
    ('through easy paisa', 'EasyPaisa'),
    ('via easy paisa', 'EasyPaisa'),
    ('easy paisa', 'EasyPaisa'),
    ('by bank', 'Bank Transfer'),
    ('through bank', 'Bank Transfer'),
    ('via bank', 'Bank Transfer'),
    ('bank', 'Bank Transfer'),
    ('by online', 'Bank Transfer'),
    ('through online', 'Bank Transfer'),
    ('via online', 'Bank Transfer'),
    ('online', 'Bank Transfer'),
    ('by jazzcash', 'JazzCash'),
    ('through jazzcash', 'JazzCash'),
    ('via jazzcash', 'JazzCash'),
    ('jazzcash', 'JazzCash'),
    ('by easypaisa', 'EasyPaisa'),
    ('through easypaisa', 'EasyPaisa'),
    ('via easypaisa', 'EasyPaisa'),
    ('easypaisa', 'EasyPaisa'),
    ('by cheque', 'Cheque'),
    ('through cheque', 'Cheque'),
    ('via cheque', 'Cheque'),
    ('cheque', 'Cheque'),
    ('by check', 'Cheque'),
    ('through check', 'Cheque'),
    ('via check', 'Cheque'),
    ('check', 'Cheque'),
    ('by card', 'Card'),
    ('through card', 'Card'),
    ('via card', 'Card'),
    ('card', 'Card'),
    ('in hand', 'Cash'),
    ('by cash', 'Cash'),
    ('through cash', 'Cash'),
    ('via cash', 'Cash'),
    ('in cash', 'Cash'),
    ('cash', 'Cash'),
  ];

  /// Canonical vendor payment method from method words in [rest].
  /// 'tomorrow' alone means Cash (Previous Day) (the "kal" word: the
  /// previous day, the day that went away); 'previous day' likewise.
  /// Default is Cash. 'yesterday' is NOT handled here — step 1 already
  /// consumed it as the entry DATE (booking the entry yesterday), so
  /// mapping it to the method as well would shift the entry twice.
  String _detectMethod(String rest) {
    bool has(String phrase) =>
        RegExp(r'\b' + RegExp.escape(phrase) + r'\b').hasMatch(rest);
    if (has('cash tomorrow') ||
        has('tomorrow') ||
        has('cash previous day') ||
        has('previous day')) {
      return 'Cash (Previous Day)';
    }
    if (has('bank transfer') || has('bank') || has('online')) {
      return 'Bank Transfer';
    }
    if (has('jazzcash') || has('jazz cash')) return 'JazzCash';
    if (has('easypaisa') || has('easy paisa')) return 'EasyPaisa';
    if (has('cheque') || has('check')) return 'Cheque';
    return 'Cash';
  }

  /// The wasool channel the words name, or null when they name none
  /// (v2.7.120). 'Cash' for cash / in-hand, an online channel for
  /// bank / JazzCash / EasyPaisa / card / cheque. 'tomorrow' and
  /// 'previous day' are NOT channels — wasool today/older is asked
  /// separately. Word-boundary matched, longest phrases first, so
  /// 'jazz cash' wins over 'cash' and 'bank transfer' over 'bank'.
  static String? detectWasoolChannel(String text) {
    final lower = text.toLowerCase();
    bool has(String phrase) =>
        RegExp(r'\b' + RegExp.escape(phrase) + r'\b').hasMatch(lower);
    if (has('bank transfer') || has('bank') || has('online')) {
      return 'Bank Transfer';
    }
    if (has('jazz cash') || has('jazzcash')) return 'JazzCash';
    if (has('easy paisa') || has('easypaisa')) return 'EasyPaisa';
    if (has('cheque') || has('check')) return 'Cheque';
    if (has('card')) return 'Card';
    if (has('in hand') || has('cash')) return 'Cash';
    return null;
  }

  /// A trailing method word, kept only when it is one of the six
  /// vendor Pay-dialog methods — 'Card' is a wasool channel, not a
  /// vendor method, so it never leaks into a vendor payment.
  String? _vendorTailMethod(String? tailMethod) =>
      tailMethod != null && vendorPaymentMethods.contains(tailMethod)
          ? tailMethod
          : null;

  /// A trailing method word, kept only when it is a wasool channel
  /// (Cash or an online channel). 'Cash (Previous Day)' is a
  /// money-out source, never a wasool channel.
  String? _wasoolTailMethod(String? tailMethod) {
    const channels = {
      'Cash',
      'Bank Transfer',
      'JazzCash',
      'EasyPaisa',
      'Cheque',
      'Card',
    };
    return tailMethod != null && channels.contains(tailMethod)
        ? tailMethod
        : null;
  }

  String _stripKeywords(String rest) {
    var out = ' $rest ';
    // Longest phrases first so 'cash tomorrow' goes before 'cash'.
    final phrases = [
      ...payWords,
      ...loanWords,
      ...wasoolWords,
      ...orderWords,
      ...billWords,
      ...expenseWords,
      'cash tomorrow',
      'cash previous day',
      'bank transfer',
      'jazz cash',
      'easy paisa',
      'previous day',
      'tomorrow',
      'online',
      'bank',
      'jazzcash',
      'easypaisa',
      'cheque',
      'check',
      'cash',
      // v2.7.120: channel prepositions and wasool channels, so
      // "by JazzCash" / "in hand" never pollute the name match.
      'in hand',
      'through',
      'card',
      'via',
      'by',
      // v2.7.122: sale words and their fillers ("sold 2 atta for
      // 500", "sold 2 atta udhaar to Jamshad") — 'to'/'on'/'for'
      // carry no name of their own, and 'khata'/'credit' mark the
      // sale as on-credit (resolved in the sale branch, not here).
      'sold',
      'sell',
      'sale',
      'becha',
      'bech',
      'bechna',
      'beche',
      'bechay',
      'for',
      'to',
      'on',
      'credit',
      'khata',
      'each',
      'per',
      // Roman Urdu fillers: postpositions and verb tails that carry
      // no action of their own ("jamshad ko 500 dena", "wasool hua").
      // 'got' strips here too — it decides the action by who got it
      // (step 5), so it must not pollute the name. Word-boundary
      // matched, so names are never clipped.
      'paisay',
      'paisa',
      'rupees',
      'rupee',
      'got',
      'hua',
      'hue',
      'gaya',
      'gayi',
      'kiya',
      'kar',
      'hai',
      'ko',
      'ka',
      'ki',
      'se',
      'ne',
    ]..sort((a, b) => b.length.compareTo(a.length));
    for (final w in phrases) {
      out = out.replaceAll(RegExp(r'\b' + RegExp.escape(w) + r'\b'), ' ');
    }
    return out.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static final _dmyPattern =
      RegExp(r'\b(\d{1,2})[-/](\d{1,2})[-/](\d{4})\b');
  static final _ymdPattern =
      RegExp(r'\b(\d{4})[-/](\d{1,2})[-/](\d{1,2})\b');

  RegExpMatch? _firstExplicitDate(String text) =>
      _dmyPattern.firstMatch(text) ?? _ymdPattern.firstMatch(text);

  /// Validates a regex date match as a real calendar date; null when the
  /// day/month combination does not exist (DateTime rolls over, so the
  /// round-trip check is what catches 30 Feb).
  DateTime? _parseExplicitDate(RegExpMatch m) {
    final isYmd = m.group(1)!.length == 4;
    final y = int.parse(isYmd ? m.group(1)! : m.group(3)!);
    final mo = int.parse(m.group(2)!);
    final d = int.parse(isYmd ? m.group(3)! : m.group(1)!);
    if (mo < 1 || mo > 12 || d < 1 || d > 31) return null;
    final dt = DateTime(y, mo, d);
    if (dt.year != y || dt.month != mo || dt.day != d) return null;
    return DateTime(dt.year, dt.month, dt.day);
  }

  DateTime _today() {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  /// Rank pool by similarity to [query]; returns best-first matches above bar.
  List<NameEntry> _rankMatches(String query, List<NameEntry> pool) {
    final q = _norm(query);
    final scored = <(NameEntry, double)>[];
    for (final e in pool) {
      final s = _scoreMatch(q, _norm(e.name));
      if (s >= 0.55) scored.add((e, s));
    }
    scored.sort((a, b) => b.$2.compareTo(a.$2));
    return scored.map((e) => e.$1).toList();
  }

  /// Rank catalog products by similarity to [query]; returns
  /// best-first (product, score) pairs above bar, scores kept so the
  /// sale branch can tell an ambiguous match from a clear one.
  /// Same bar and scoring as [_rankMatches] — one matcher, so a
  /// product and a person with the same name score the same.
  List<(ProductEntry, double)> _rankProducts(
      String query, List<ProductEntry> pool) {
    final q = _norm(query);
    final scored = <(ProductEntry, double)>[];
    for (final e in pool) {
      final s = _scoreMatch(q, _norm(e.name));
      if (s >= 0.55) scored.add((e, s));
    }
    scored.sort((a, b) => b.$2.compareTo(a.$2));
    return scored;
  }

  /// One match score, 0..1, for a normalised query against a
  /// normalised name: exact 1.0, substring 0.85, else a token-overlap
  /// + edit-distance blend. An empty query never matches: every
  /// string contains "" (v2.7.124 — a bare quantity window like "2"
  /// normalises to "" and would otherwise score 0.85 against every
  /// customer in the sale branch's window search).
  double _scoreMatch(String q, String n) => scoreNameMatch(q, n);

  /// The same scorer, public and static, so the bill-photo module
  /// (v2.7.133) matches a read vendor name with the same bar and
  /// the same scores as the typed paths — one matcher, never two
  /// that can drift apart. [query] and [name] are normalised here;
  /// callers pass the raw strings.
  static double scoreNameMatch(String query, String name) {
    final q = normalizeName(query);
    final n = normalizeName(name);
    if (q.isEmpty || n.isEmpty) return 0;
    if (n == q) return 1.0;
    if (n.contains(q) || q.contains(n)) return 0.85;
    return _similarity(q, n);
  }

  String _norm(String s) => normalizeName(s);

  /// Lowercase, letters and spaces only, single spaces — the
  /// normal form every fuzzy match in this file compares.
  static String normalizeName(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'[^a-z ]'), '').replaceAll(RegExp(r'\s+'), ' ').trim();

  /// Jaro-Winkler-ish: token overlap + edit distance blend, 0..1.
  static double _similarity(String a, String b) {
    if (a.isEmpty || b.isEmpty) return 0;
    final at = a.split(' ').toSet(), bt = b.split(' ').toSet();
    final overlap = at.intersection(bt).length / at.union(bt).length;
    final dist = _lev(a, b);
    final edit = 1.0 - dist / (a.length > b.length ? a.length : b.length);
    return overlap * 0.6 + edit * 0.4;
  }

  static int _lev(String a, String b) {
    final m = a.length, n = b.length;
    var prev = List.generate(n + 1, (j) => j);
    for (var i = 1; i <= m; i++) {
      var curr = [i, ...List.filled(n, 0)];
      for (var j = 1; j <= n; j++) {
        curr[j] = a[i - 1] == b[j - 1]
            ? prev[j - 1]
            : 1 + [prev[j], curr[j - 1], prev[j - 1]].reduce((x, y) => x < y ? x : y);
      }
      prev = curr;
    }
    return prev[n];
  }

  String _fmt(double v) =>
      v.toStringAsFixed(v.truncateToDouble() == v ? 0 : 2);

  /// Money to the paisa (v2.7.122): the same rounding the executor
  /// applies, so a parsed sale and its written lines agree.
  double _round2(double v) => double.parse(v.toStringAsFixed(2));

  String _fmtDate(DateTime d) =>
      '${d.day} ${_months[d.month - 1]} ${d.year}';

  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
}
