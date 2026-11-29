import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/printing/print_relay_client.dart';
import 'package:ssmart_pos_admin/core/printing/print_relay_protocol.dart';
import 'package:ssmart_pos_admin/core/printing/print_relay_server.dart';
import 'package:ssmart_pos_admin/core/printing/printer_settings_store.dart';
import 'package:ssmart_pos_admin/core/printing/usb_printer_service.dart';
import 'package:ssmart_pos_admin/core/printing/usb_receipt_builder.dart';

void main() {
  group('PrintRelayProtocol', () {
    test('new PINs are 6 digits', () {
      for (var i = 0; i < 20; i++) {
        final pin = PrintRelayProtocol.newPin();
        expect(PrintRelayProtocol.isValidPin(pin), isTrue, reason: pin);
      }
      expect(PrintRelayProtocol.isValidPin('12345'), isFalse);
      expect(PrintRelayProtocol.isValidPin('1234567'), isFalse);
      expect(PrintRelayProtocol.isValidPin('12345a'), isFalse);
      expect(PrintRelayProtocol.isValidPin(''), isFalse);
    });

    test('beacon JSON round-trips and never carries the PIN', () {
      const printer = RelayPrinter(
        host: '192.168.1.5',
        name: 'BC97AC',
        paperSize: UsbPaperSize.mm80,
        pin: '123456',
      );
      final beacon = printer.toBeaconJson();
      expect(beacon.containsKey('pin'), isFalse);
      final parsed = RelayPrinter.fromBeaconJson(beacon)!;
      expect(parsed.host, '192.168.1.5');
      expect(parsed.port, PrintRelayProtocol.httpPort);
      expect(parsed.name, 'BC97AC');
      expect(parsed.paperSize, UsbPaperSize.mm80);
      expect(parsed.pin, isEmpty);
    });

    test('fromBeaconJson rejects foreign payloads', () {
      expect(RelayPrinter.fromBeaconJson({'v': 2}), isNull);
      expect(RelayPrinter.fromBeaconJson(
          {'v': 1, 'type': 'other', 'host': '1.2.3.4'}), isNull);
      expect(RelayPrinter.fromBeaconJson(
          {'v': 1, 'type': 'ssmart-print-relay'}), isNull);
      expect(
          RelayPrinter.fromBeaconJson({
            'v': 1,
            'type': 'ssmart-print-relay',
            'host': '1.2.3.4',
            'hasPrinter': false,
          }),
          isNull);
    });

    test('paired relay JSON round-trips including the PIN', () {
      const printer = RelayPrinter(
        host: '192.168.1.5',
        port: 18089,
        name: 'BC97AC',
        paperSize: UsbPaperSize.mm80,
        pin: '654321',
      );
      final parsed = RelayPrinter.fromJson(printer.toJson());
      expect(parsed.host, '192.168.1.5');
      expect(parsed.port, 18089);
      expect(parsed.name, 'BC97AC');
      expect(parsed.paperSize, UsbPaperSize.mm80);
      expect(parsed.pin, '654321');
      expect(parsed.baseUrl, 'http://192.168.1.5:18089');
    });
  });

  group('PrinterSettingsStore relay fields', () {
    test('round-trips relay sharing and the paired relay', () async {
      final backing = <String, String>{};
      final store = PrinterSettingsStore(
        read: (key) async => backing[key],
        write: (key, value) async {
          backing[key] = value;
        },
        delete: (key) async {
          backing.remove(key);
        },
      );
      await store.write(const PrinterSettings(
        relayEnabled: true,
        relayPin: '123456',
        pairedRelay: RelayPrinter(
          host: '192.168.1.5',
          name: 'BC97AC',
          paperSize: UsbPaperSize.mm80,
          pin: '123456',
        ),
      ));
      final readBack = await store.read();
      expect(readBack.relayEnabled, isTrue);
      expect(readBack.relayPin, '123456');
      expect(readBack.pairedRelay?.host, '192.168.1.5');
      expect(readBack.pairedRelay?.pin, '123456');
      expect(readBack.pairedRelay?.paperSize, UsbPaperSize.mm80);
    });

    test('settings saved before the relay existed read back with relay off',
        () async {
      final backing = <String, String>{
        'ssmart_usb_printer_settings_v1': jsonEncode({
          'version': 1,
          'paperSize': 'mm80',
          'autoPrint': false,
        }),
      };
      final store = PrinterSettingsStore(
        read: (key) async => backing[key],
        write: (key, value) async {
          backing[key] = value;
        },
        delete: (key) async {
          backing.remove(key);
        },
      );
      final settings = await store.read();
      expect(settings.relayEnabled, isFalse);
      expect(settings.relayPin, isEmpty);
      expect(settings.pairedRelay, isNull);
      expect(settings.paperSize, UsbPaperSize.mm80);
    });
  });

  group('PrintRelayServer over loopback', () {
    late List<int> printed;
    late PrintRelayServer server;

    setUp(() async {
      printed = [];
      server = PrintRelayServer(
        onPrint: (bytes) async {
          printed = bytes;
          return UsbPrintResult.success();
        },
        pin: '123456',
        printerName: 'BC97AC',
        paperSize: UsbPaperSize.mm80,
      );
      await server.start(port: 0);
    });

    tearDown(() async {
      await server.stop();
    });

    Future<HttpClientResponse> raw(String method, String path,
        {Map<String, String>? headers, List<int>? body}) async {
      final client = HttpClient();
      final request = await client.openUrl(
          method, Uri.parse('http://127.0.0.1:${server.port}$path'));
      headers?.forEach(request.headers.set);
      if (body != null) request.add(body);
      final response = await request.close();
      // Drain so the client socket can close cleanly.
      await response.drain<void>();
      client.close();
      return response;
    }

    test('ping answers with name and paper size', () async {
      final response = await raw('GET', '/ping');
      expect(response.statusCode, HttpStatus.ok);
    });

    test('ping with a wrong PIN header is rejected', () async {
      final response = await raw('GET', '/ping',
          headers: {PrintRelayProtocol.pinHeader: '000000'});
      expect(response.statusCode, HttpStatus.unauthorized);
    });

    test('ping with the right PIN header is accepted', () async {
      final response = await raw('GET', '/ping',
          headers: {PrintRelayProtocol.pinHeader: '123456'});
      expect(response.statusCode, HttpStatus.ok);
    });

    test('print with the right PIN reaches the handler', () async {
      final response = await raw('POST', '/print',
          headers: {PrintRelayProtocol.pinHeader: '123456'},
          body: [0x1B, 0x40, 0x41]);
      expect(response.statusCode, HttpStatus.ok);
      expect(printed, [0x1B, 0x40, 0x41]);
    });

    test('print with a wrong or missing PIN never reaches the handler',
        () async {
      final wrong = await raw('POST', '/print',
          headers: {PrintRelayProtocol.pinHeader: '000000'}, body: [1]);
      expect(wrong.statusCode, HttpStatus.unauthorized);
      final missing =
          await raw('POST', '/print', body: [1]);
      expect(missing.statusCode, HttpStatus.unauthorized);
      expect(printed, isEmpty);
    });

    test('print with an empty body is rejected', () async {
      final response = await raw('POST', '/print',
          headers: {PrintRelayProtocol.pinHeader: '123456'}, body: []);
      expect(response.statusCode, HttpStatus.badRequest);
      expect(printed, isEmpty);
    });

    test('unknown paths are 404', () async {
      final response = await raw('GET', '/nope');
      expect(response.statusCode, HttpStatus.notFound);
    });

    test('handler failure surfaces as 502 with the message', () async {
      final failing = PrintRelayServer(
        onPrint: (_) async =>
            UsbPrintResult.failure('Printer not found. Check the OTG cable.'),
        pin: '123456',
        printerName: 'BC97AC',
        paperSize: UsbPaperSize.mm80,
      );
      await failing.start(port: 0);
      try {
        final client = HttpClient();
        final request = await client.postUrl(
            Uri.parse('http://127.0.0.1:${failing.port}/print'));
        request.headers.set(PrintRelayProtocol.pinHeader, '123456');
        request.add([1, 2, 3]);
        final response = await request.close();
        final body = await response.fold<List<int>>(
            <int>[], (all, chunk) => all..addAll(chunk));
        expect(response.statusCode, HttpStatus.badGateway);
        expect(utf8.decode(body), contains('OTG cable'));
        client.close();
      } finally {
        await failing.stop();
      }
    });
  });

  group('PrintRelayClient over loopback', () {
    late PrintRelayServer server;
    late List<int> printed;

    setUp(() async {
      printed = [];
      server = PrintRelayServer(
        onPrint: (bytes) async {
          printed = bytes;
          return UsbPrintResult.success();
        },
        pin: '123456',
        printerName: 'BC97AC',
        paperSize: UsbPaperSize.mm80,
      );
      await server.start(port: 0);
    });

    tearDown(() async {
      await server.stop();
    });

    RelayPrinter relay({String pin = '123456'}) => RelayPrinter(
          host: '127.0.0.1',
          port: server.port,
          name: 'BC97AC',
          paperSize: UsbPaperSize.mm80,
          pin: pin,
        );

    test('probe returns the relay as the server describes it', () async {
      final found = await PrintRelayClient().probe(relay());
      expect(found, isNotNull);
      expect(found!.name, 'BC97AC');
      expect(found.paperSize, UsbPaperSize.mm80);
      expect(found.port, server.port);
    });

    test('probe with a wrong PIN returns null', () async {
      final found =
          await PrintRelayClient().probe(relay(pin: '000000'));
      expect(found, isNull);
    });

    test('printBytes delivers the exact bytes', () async {
      final result =
          await PrintRelayClient().printBytes(relay(), [0x1B, 0x40, 0x41]);
      expect(result.ok, isTrue);
      expect(printed, [0x1B, 0x40, 0x41]);
    });

    test('printBytes with a wrong PIN fails without delivering', () async {
      final result = await PrintRelayClient()
          .printBytes(relay(pin: '000000'), [0x1B, 0x40]);
      expect(result.ok, isFalse);
      expect(result.message, contains('PIN'));
      expect(printed, isEmpty);
    });

    test('unreachable relay fails with an actionable message', () async {
      const dead = RelayPrinter(
        host: '127.0.0.1',
        port: 1,
        name: 'gone',
        pin: '123456',
      );
      final result = await PrintRelayClient().printBytes(dead, [1]);
      expect(result.ok, isFalse);
      expect(result.message, contains('not reachable'));
    });
  });
}
