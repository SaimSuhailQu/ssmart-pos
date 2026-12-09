/// The brain's memory of the whole shop (v2.7.110, the alive brain).
///
/// The Ask bar used to see today only ([BrainDayData] + [brainDaySnapshot]),
/// which is why "yesterday cash?" could not be answered and why the brain
/// could never speak about stock, vendors, or pending deliveries. This file
/// carries everything else the brain remembers — yesterday, what the shop
/// owes vendors, what is still to arrive, and what is low on the shelves —
/// built from data the dashboard already holds (all purchase orders, the
/// day totals for today and yesterday, the closing history) plus a one-shot
/// read of the catalog. Nothing here computes a new money figure: every
/// number is a field of the models it reads, so the brain can never
/// disagree with the dashboard, the vendors screen, or the catalog.
///
/// The rules that bind this file:
/// - Never invent a figure, a deadline, or an appointment. A section with
///   no data is omitted from the snapshot, never filled in.
/// - A flag the data cannot prove is never raised. Low stock uses the
///   catalog's own rule (stock < 15, out at 0); a pending delivery is a
///   purchase order that has not been received.
/// - The snapshot is figures only, bounded: top 5 vendor dues, top 5 low
///   stock, top 5 pending deliveries. The full lists live in the caller's
///   streams, never in the prompt.
library;

import 'package:ssmart_pos_admin/core/brain/ai_brain.dart';
import 'package:ssmart_pos_admin/core/brain/brain_reports.dart';
import 'package:ssmart_pos_admin/core/brain/brain_smart_order.dart';
import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/models/product.dart';
import 'package:ssmart_pos_admin/models/vendor.dart';

String _rs(double v) => AppDateUtils.formatCurrency(v);
String _n(double v) => AppDateUtils.formatAmount(v);

/// Group all purchase orders by vendor and sum what is still owed.
/// Only positive dues rank, biggest first, top 5.
List<BrainVendorDue> brainVendorDues(List<PurchaseOrderModel> orders) {
  final byVendor = <String, _VendorAcc>{};
  for (final po in orders) {
    final due = po.balanceDue;
    if (due <= 0) continue;
    final key = po.vendorName.trim().toLowerCase();
    final acc = byVendor.putIfAbsent(
      key,
      () => _VendorAcc(name: po.vendorName.trim(), vendorKey: po.key),
    );
    acc.due += due;
    acc.openOrders += 1;
  }
  final out = byVendor.values
      .map((a) => BrainVendorDue(
            name: a.name,
            key: a.vendorKey,
            due: a.due,
            openOrders: a.openOrders,
          ))
      .toList()
    ..sort((a, b) => b.due.compareTo(a.due));
  return out.take(5).toList();
}

class _VendorAcc {
  final String name;
  final String vendorKey;
  double due = 0;
  int openOrders = 0;
  _VendorAcc({required this.name, required this.vendorKey});
}

DateTime _poStamp(PurchaseOrderModel po) {
  try {
    return DateTime.parse(po.timestamp.replaceAll(' ', 'T'));
  } catch (_) {
    return DateTime.fromMillisecondsSinceEpoch(0);
  }
}

/// Purchase orders not received yet, oldest first, top 5. A received
/// order with a balance is a payable, not a pending delivery.
List<BrainPendingDelivery> brainPendingDeliveries(
  List<PurchaseOrderModel> orders,
) {
  final pending = orders.where((po) => !po.isReceived).toList()
    ..sort((a, b) => _poStamp(a).compareTo(_poStamp(b)));
  return pending.take(5).map((po) {
    final due = po.balanceDue;
    return BrainPendingDelivery(
      vendorName: po.vendorName,
      label: due > 0
          ? '${po.vendorName} — PO #${po.id} · ${_rs(due)} still to pay'
          : '${po.vendorName} — PO #${po.id} · not received yet',
    );
  }).toList();
}

/// Low and out-of-stock items from the catalog, lowest stock first.
/// Returns (low list, out-of-stock count).
({List<BrainLowStock> low, int out}) brainLowStock(
  List<Product> products,
) {
  var out = 0;
  final low = <BrainLowStock>[];
  for (final p in products) {
    if (p.stock <= 0) {
      out += 1;
    } else if (p.stock < brainLowStockThreshold) {
      low.add(BrainLowStock(name: p.name, stock: p.stock));
    }
  }
  low.sort((a, b) => a.stock.compareTo(b.stock));
  return (low: low.take(5).toList(), out: out);
}

/// The whole shop in one snapshot for the cloud fallback: today's
/// figures ([brainDaySnapshot]) plus yesterday, vendor dues, low
/// stock, and pending deliveries. A section with no data is omitted,
/// never invented — the prompt already tells the model to use only
/// what is in the snapshot.
String brainShopSnapshot(BrainDayData d) {
  final buf = StringBuffer(brainDaySnapshot(d));
  final shop = d.shop;
  if (shop == null) return buf.toString();
  final y = shop.yesterdayTotals;
  if (y != null) {
    final yDay = y.accounting;
    buf.writeln(
      'Yesterday: sale ${_n(yDay.totalSale)}, closing cash '
      '${shop.yesterdayClosingCash == null ? 'not counted' : _n(shop.yesterdayClosingCash!)}'
      ', closing online '
      '${shop.yesterdayClosingOnline == null ? 'not counted' : _n(shop.yesterdayClosingOnline!)}.',
    );
  }
  if (shop.vendorDues.isNotEmpty) {
    buf.writeln(
      'Vendors you owe in total ${_n(shop.totalVendorDue)}. Biggest: '
      '${shop.vendorDues.map((e) => '${e.name} ${_n(e.due)}').join(', ')}.',
    );
  } else {
    buf.writeln('Vendors you owe: none on the books.');
  }
  // The recent window totals (v2.7.130): what the shop sold in the
  // last 7 days and this month, from the history rows — so the cloud
  // fallback can answer a reports question the on-device intents
  // missed, with the same figures the on-device report would quote.
  if (d.recentDays.isNotEmpty) {
    final input = BrainReportsInput(
      day: d.day,
      recentDays: d.recentDays,
      historyStart: d.historyStart,
    );
    final last7 = reportSaleWindow(input, BrainReportWindow.last7);
    if (last7 != null) {
      buf.writeln('Sale in the last 7 days ${_n(last7.total)}.');
    }
    final thisMonth =
        reportSaleWindow(input, BrainReportWindow.thisMonth);
    if (thisMonth != null) {
      buf.writeln('Sale this month ${_n(thisMonth.total)}.');
    }
  }
  if (shop.stockLoaded) {
    if (shop.lowStock.isEmpty && shop.outOfStockCount == 0) {
      buf.writeln('Low stock: nothing low right now.');
    } else {
      final parts = <String>[];
      if (shop.outOfStockCount > 0) {
        parts.add('${shop.outOfStockCount} out of stock');
      }
      if (shop.lowStock.isNotEmpty) {
        parts.add(
          'low: ${shop.lowStock.map((e) => '${e.name} (${e.stock} left)').join(', ')}',
        );
      }
      buf.writeln('Low stock: ${parts.join('; ')}.');
    }
  }
  // Smart ordering (v2.7.132): what to order, from whom, when
  // items run out — the same list the on-device answer reads, so
  // the cloud fallback answers an ordering question with the same
  // figures, never a guess.
  if (d.smartOrder != null && d.smartOrder!.stockLoaded) {
    if (d.smartOrder!.order.isEmpty) {
      buf.writeln('Order soon: nothing running out.');
    } else {
      buf.writeln(
        'Order soon: ${d.smartOrder!.order.map((e) => e.title).join('; ')}.',
      );
    }
  }
  if (shop.pendingDeliveries.isNotEmpty) {
    buf.writeln(
      'Pending deliveries: ${shop.pendingDeliveries.map((e) => e.label).join('; ')}.',
    );
  } else {
    buf.writeln('Pending deliveries: none.');
  }
  return buf.toString();
}

/// One thing the assistant noticed, in plain human words, with the
/// question that opens it in the Ask sheet. Worst first: money
/// missing beats a pile gap beats an empty shelf beats a delivery
/// still to come.
class BrainWatchItem {
  final BrainFlagSeverity severity;
  final String title;
  final String detail;
  final String question;

  const BrainWatchItem({
    required this.severity,
    required this.title,
    required this.detail,
    required this.question,
  });
}

/// The watch list: the day's money flags first ([brainFlags]), then
/// the shop's — out of stock, low stock, pending deliveries. Empty
/// when there is nothing to warn about. The banner shows the first
/// item; the full list lives in the statement's flags footer.
List<BrainWatchItem> brainWatchItems(BrainDayData d) {
  final shop = d.shop;
  final out = <BrainWatchItem>[];
  for (final f in brainFlags(d)) {
    out.add(BrainWatchItem(
      severity: f.severity,
      title: f.title,
      detail: f.detail,
      question: f.question ?? 'Is the cash right?',
    ));
  }
  if (shop == null) return out;
  if (shop.outOfStockCount > 0) {
    out.add(BrainWatchItem(
      severity: BrainFlagSeverity.red,
      title: shop.outOfStockCount == 1
          ? 'One item is out of stock'
          : '${shop.outOfStockCount} items are out of stock',
      detail: 'Out of stock right now — check the shelf before the '
          'next customer asks for it.',
      question: 'What is low on stock?',
    ));
  }
  if (shop.lowStock.isNotEmpty) {
    final names = shop.lowStock.map((e) => e.name).join(', ');
    out.add(BrainWatchItem(
      severity: BrainFlagSeverity.amber,
      title: shop.lowStock.length == 1
          ? 'One item is low on stock'
          : '${shop.lowStock.length} items are low on stock',
      detail: 'Low: $names. Order before they run out.',
      question: 'What is low on stock?',
    ));
  }
  if (shop.pendingDeliveries.isNotEmpty) {
    final first = shop.pendingDeliveries.first;
    out.add(BrainWatchItem(
      severity: BrainFlagSeverity.amber,
      title: shop.pendingDeliveries.length == 1
          ? 'One delivery is still pending'
          : '${shop.pendingDeliveries.length} deliveries are still pending',
      detail: 'Oldest: ${first.label}.',
      question: 'What deliveries are pending?',
    ));
  }
  if (shop.vendorDues.isNotEmpty) {
    final top = shop.vendorDues.first;
    out.add(BrainWatchItem(
      severity: BrainFlagSeverity.amber,
      title: 'Vendors are owed ${_rs(shop.totalVendorDue)}',
      detail: 'Most of it is ${top.name} — ${_rs(top.due)}.',
      question: 'What do we owe vendors?',
    ));
  }
  // Worst first: every red item before every amber one, keeping the
  // money flags' own order inside each severity. The enum lists
  // amber before red, so the sort is descending by index.
  out.sort((a, b) => b.severity.index.compareTo(a.severity.index));
  return out;
}
