import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../services/firebase_service.dart';

/// Full-data backup export: the whole business dataset (sales,
/// products, customers, khata, expenses, vendors, purchase orders,
/// daily closings, items to bring, drawer corrections) as one JSON
/// file, shared through the system share sheet. The phone previously
/// had only per-customer / per-vendor PDF statements; this is the
/// first whole-dataset export, and the file doubles as a backup.
///
/// Licensing, user and session nodes are never included (see
/// FirebaseService.fetchBusinessDataForExport). A node that cannot
/// be read degrades to an `_error` entry in the file instead of
/// failing the export, and is reported back to the caller.
class FullDataExportResult {
  final int totalRecords;
  final List<String> failedNodes;

  const FullDataExportResult({
    required this.totalRecords,
    required this.failedNodes,
  });
}

/// Firebase snapshot values use `Map<dynamic, dynamic>`; JSON encoding
/// needs string keys. Converts recursively, dropping nothing else.
dynamic _toJsonable(dynamic value) {
  if (value is Map) {
    return <String, dynamic>{
      for (final e in value.entries) e.key.toString(): _toJsonable(e.value),
    };
  }
  if (value is List) {
    return value.map(_toJsonable).toList();
  }
  return value;
}

Future<FullDataExportResult> exportAndShareFullData(
  BuildContext context, {
  Rect? sharePositionOrigin,
}) async {
  final service = context.read<FirebaseService>();
  final data = await service.fetchBusinessDataForExport();

  var total = 0;
  final failed = <String>[];
  for (final entry in data.entries) {
    final v = entry.value;
    if (v is Map && v.containsKey('_error')) {
      failed.add(entry.key);
    } else if (v is Map) {
      total += v.length;
    } else if (v is List) {
      total += v.where((x) => x != null).length;
    }
  }

  final payload = <String, dynamic>{
    'app': 'SSmart POS',
    'format': 1,
    'exported_at': DateTime.now().toIso8601String(),
    'data': _toJsonable(data),
  };
  final stamp = DateFormat('yyyyMMdd-HHmm').format(DateTime.now());
  final dir = await getTemporaryDirectory();
  final file = File('${dir.path}/ssmart-pos-backup-$stamp.json');
  await file.writeAsString(const JsonEncoder.withIndent('  ').convert(payload));

  await SharePlus.instance.share(
    ShareParams(
      files: [XFile(file.path)],
      text: 'SSmart POS full data backup ($total records).',
      title: 'SSmart POS backup',
      sharePositionOrigin: sharePositionOrigin,
    ),
  );

  return FullDataExportResult(totalRecords: total, failedNodes: failed);
}
