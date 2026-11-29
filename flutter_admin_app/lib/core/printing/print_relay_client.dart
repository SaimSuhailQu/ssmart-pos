import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ssmart_pos_admin/core/printing/print_relay_protocol.dart';
import 'package:ssmart_pos_admin/core/printing/usb_printer_service.dart';
import 'package:ssmart_pos_admin/core/printing/usb_receipt_builder.dart';
import 'package:ssmart_pos_admin/models/sale.dart';

/// The iPhone side of the print relay: build the same ESC/POS bytes
/// the Android builds locally ([UsbReceiptBuilder] is pure Dart, so
/// it runs on iOS unchanged) and POST them to the Android's relay
/// server, which writes them to the USB printer.
///
/// Results come back as [UsbPrintResult] so the receipt sheet and the
/// settings screen can reuse the same snackbars as local USB prints.
class PrintRelayClient {
  final HttpClient _http;

  PrintRelayClient({HttpClient? http}) : _http = http ?? HttpClient();

  /// Is the relay alive and does it have a printer? A failed ping
  /// means wrong Wi-Fi, the Android app closed, or sharing off.
  Future<UsbPrintResult> ping(RelayPrinter relay) async {
    final found = await probe(relay);
    if (found != null) {
      return UsbPrintResult.ok('Shop printer is reachable.');
    }
    return UsbPrintResult.failure(
      'Android printer not reachable. Same Wi-Fi on both phones, '
      'SSmart open on the Android, and sharing switched on?',
    );
  }

  /// Ask the relay who it is. Returns the printer as the relay
  /// describes itself (name + paper width), or null when it cannot
  /// be reached. Used to confirm a pairing before saving it.
  Future<RelayPrinter?> probe(RelayPrinter relay) async {
    try {
      final request = await _http
          .getUrl(Uri.parse('${relay.baseUrl}${PrintRelayProtocol.pingPath}'))
          .timeout(PrintRelayProtocol.pingTimeout);
      // Send the PIN when one is saved: the relay answers 401 on a
      // mismatch, so pairing catches a wrong PIN up front.
      if (relay.pin.isNotEmpty) {
        request.headers.set(PrintRelayProtocol.pinHeader, relay.pin);
      }
      final response =
          await request.close().timeout(PrintRelayProtocol.pingTimeout);
      final body = await response.fold<List<int>>(
          <int>[], (all, chunk) => all..addAll(chunk));
      if (response.statusCode != HttpStatus.ok) return null;
      final json = jsonDecode(utf8.decode(body));
      if (json is! Map<String, dynamic>) return null;
      if (json['hasPrinter'] != true) return null;
      final paper = switch (json['paperSize']) {
        'mm58' => UsbPaperSize.mm58,
        _ => UsbPaperSize.mm80,
      };
      return RelayPrinter(
        host: relay.host,
        port: relay.port,
        name: (json['name'] as String?) ?? relay.name,
        paperSize: paper,
        pin: relay.pin,
      );
    } catch (_) {
      return null;
    }
  }

  /// Print [sale] on the relay printer, building bytes at the
  /// printer's paper width.
  Future<UsbPrintResult> printSale(RelayPrinter relay, Sale sale) {
    final bytes = UsbReceiptBuilder.buildSaleReceipt(
      sale,
      paperSize: relay.paperSize,
    );
    return printBytes(relay, bytes);
  }

  /// Send the short test receipt to the relay printer.
  Future<UsbPrintResult> testPrint(RelayPrinter relay) {
    final bytes = UsbReceiptBuilder.buildTestPrint(
      paperSize: relay.paperSize,
    );
    return printBytes(relay, bytes);
  }

  /// POST raw ESC/POS [bytes] to the relay server.
  Future<UsbPrintResult> printBytes(RelayPrinter relay, List<int> bytes) async {
    if (relay.pin.isEmpty) {
      return UsbPrintResult.failure(
        'No printer PIN saved. Pair the shop printer again from USB Printer settings.',
      );
    }
    try {
      final request = await _http
          .postUrl(Uri.parse('${relay.baseUrl}${PrintRelayProtocol.printPath}'))
          .timeout(PrintRelayProtocol.printTimeout);
      request.headers.set(PrintRelayProtocol.pinHeader, relay.pin);
      request.headers.contentType = ContentType.binary;
      request.add(bytes);
      final response =
          await request.close().timeout(PrintRelayProtocol.printTimeout);
      final body = await response.fold<List<int>>(
          <int>[], (all, chunk) => all..addAll(chunk));
      if (response.statusCode == HttpStatus.ok) {
        return UsbPrintResult.relaySuccess();
      }
      return UsbPrintResult.failure(_errorFromBody(body, response.statusCode));
    } catch (e) {
      return UsbPrintResult.failure(_unreachable(e));
    }
  }

  String _unreachable(Object e) {
    if (e is SocketException || e is HttpException) {
      return 'Android printer not reachable. Same Wi-Fi on both phones, '
          'SSmart open on the Android, and sharing switched on?';
    }
    if (e is TimeoutException) {
      return 'Android printer did not answer in time. Check the Wi-Fi and try again.';
    }
    return 'Could not reach the Android printer: $e';
  }

  String _errorFromBody(List<int> body, int status) {
    try {
      final json = jsonDecode(utf8.decode(body));
      if (json is Map<String, dynamic>) {
        final error = json['error'];
        if (error is String && error.isNotEmpty) return error;
      }
    } catch (_) {}
    if (status == HttpStatus.unauthorized) {
      return 'Wrong printer PIN. Pair the shop printer again from USB Printer settings.';
    }
    return 'Shop printer answered with status $status.';
  }
}
