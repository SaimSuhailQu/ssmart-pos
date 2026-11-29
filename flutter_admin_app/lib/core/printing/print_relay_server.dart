import 'dart:convert';
import 'dart:io';

import 'package:ssmart_pos_admin/core/printing/print_relay_protocol.dart';
import 'package:ssmart_pos_admin/core/printing/usb_printer_service.dart';
import 'package:ssmart_pos_admin/core/printing/usb_receipt_builder.dart';

/// The print job the relay server hands to the USB transport.
/// Implemented by [UsbPrinterService.printRawBytes] on the Android;
/// tests inject a fake.
typedef RelayPrintHandler = Future<UsbPrintResult> Function(List<int> bytes);

/// Tiny HTTP server that runs on the Android phone while printer
/// sharing is on.
///
/// - `GET /ping` → `{ok, name, paperSize, hasPrinter}` so the iPhone
///   can check the relay is alive before sending a bill, and learn
///   the paper width to build the receipt at.
/// - `POST /print` with the PIN in [PrintRelayProtocol.pinHeader] and
///   raw ESC/POS bytes as the body → prints on the saved USB printer.
///
/// Everything else is a 404. Bodies over
/// [PrintRelayProtocol.maxBodyBytes] are rejected before printing.
/// The server binds the loopback-safe `anyIPv4` address: it is only
/// reachable on the LAN the phone is on, never from the internet.
class PrintRelayServer {
  final RelayPrintHandler _onPrint;
  final String _pin;
  final String _printerName;
  final UsbPaperSize _paperSize;

  HttpServer? _server;

  PrintRelayServer({
    required RelayPrintHandler onPrint,
    required String pin,
    required String printerName,
    required UsbPaperSize paperSize,
  })  : _onPrint = onPrint,
        _pin = pin,
        _printerName = printerName,
        _paperSize = paperSize;

  bool get running => _server != null;

  /// The port actually bound (the requested one, or the ephemeral
  /// port when 0 was passed — tests bind 0).
  int get port => _server?.port ?? PrintRelayProtocol.httpPort;

  Future<void> start({int port = PrintRelayProtocol.httpPort}) async {
    if (running) return;
    final server = await HttpServer.bind(InternetAddress.anyIPv4, port);
    _server = server;
    server.listen(_handle, onError: (_) {});
  }

  Future<void> stop() async {
    final server = _server;
    _server = null;
    await server?.close(force: true);
  }

  Future<void> _handle(HttpRequest request) async {
    try {
      if (request.method == 'GET' &&
          request.uri.path == PrintRelayProtocol.pingPath) {
        // A ping with no PIN header is just a reachability check. A
        // ping WITH a PIN header is an authentication check: the
        // iPhone sends one when pairing, so a wrong PIN is caught
        // before the pairing is saved instead of at the first bill.
        final supplied =
            request.headers.value(PrintRelayProtocol.pinHeader);
        if (supplied != null && supplied.isNotEmpty && supplied != _pin) {
          return _json(request, HttpStatus.unauthorized,
              {'ok': false, 'error': 'Wrong printer PIN.'});
        }
        return _json(request, HttpStatus.ok, {
          'ok': true,
          'name': _printerName,
          'paperSize': _paperSize.name,
          'hasPrinter': true,
        });
      }
      if (request.method == 'POST' &&
          request.uri.path == PrintRelayProtocol.printPath) {
        return _handlePrint(request);
      }
      return _json(request, HttpStatus.notFound,
          {'ok': false, 'error': 'Unknown relay path.'});
    } catch (_) {
      // A half-closed socket mid-request must not kill the server.
      try {
        request.response.statusCode = HttpStatus.internalServerError;
        await request.response.close();
      } catch (_) {}
    }
  }

  Future<void> _handlePrint(HttpRequest request) async {
    if (_pin.isEmpty) {
      return _json(request, HttpStatus.serviceUnavailable,
          {'ok': false, 'error': 'Printer sharing has no PIN set.'});
    }
    final supplied = request.headers.value(PrintRelayProtocol.pinHeader) ?? '';
    if (supplied != _pin) {
      return _json(request, HttpStatus.unauthorized,
          {'ok': false, 'error': 'Wrong printer PIN.'});
    }
    final bytes = <int>[];
    await for (final chunk in request) {
      bytes.addAll(chunk);
      if (bytes.length > PrintRelayProtocol.maxBodyBytes) {
        return _json(request, HttpStatus.requestEntityTooLarge,
            {'ok': false, 'error': 'Print job too large.'});
      }
    }
    if (bytes.isEmpty) {
      return _json(request, HttpStatus.badRequest,
          {'ok': false, 'error': 'Empty print job.'});
    }
    final result = await _onPrint(bytes);
    if (result.ok) {
      return _json(request, HttpStatus.ok, {'ok': true});
    }
    final busy = result.message.contains('already in progress');
    return _json(
      request,
      busy ? HttpStatus.conflict : HttpStatus.badGateway,
      {'ok': false, 'error': result.message},
    );
  }

  Future<void> _json(
      HttpRequest request, int status, Map<String, dynamic> body) async {
    final response = request.response
      ..statusCode = status
      ..headers.contentType = ContentType.json;
    response.write(jsonEncode(body));
    await response.close();
  }
}
