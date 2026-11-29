import 'dart:io' show InternetAddress, InternetAddressType, NetworkInterface, Platform;

import 'package:ssmart_pos_admin/core/printing/print_relay_discovery.dart';
import 'package:ssmart_pos_admin/core/printing/print_relay_protocol.dart';
import 'package:ssmart_pos_admin/core/printing/print_relay_server.dart';
import 'package:ssmart_pos_admin/core/printing/printer_settings_store.dart';
import 'package:ssmart_pos_admin/core/printing/usb_printer_service.dart';

/// What the settings screen shows about the relay server.
class RelayHostStatus {
  final bool running;
  final String? host;
  final int port;
  final String pin;

  const RelayHostStatus({
    required this.running,
    this.host,
    this.port = PrintRelayProtocol.httpPort,
    this.pin = '',
  });
}

/// The Android side of the print relay, as one process-wide
/// orchestrator: HTTP server + UDP beacon, started and stopped
/// together.
///
/// The server only runs on Android, only while sharing is switched
/// on, and only while this app's process lives. Force-closing the
/// app stops it; reopening the dashboard restarts it when sharing is
/// still on. There is deliberately no background service: a
/// foreground service would keep a port open and a notification up
/// all day for a printer that only matters during shop hours.
class PrintRelayHost {
  PrintRelayHost._({
    PrinterSettingsStore? store,
    UsbPrinterService? printerService,
  })  : _store = store ?? PrinterSettingsStore(),
        _printerService = printerService ?? UsbPrinterService();

  static final PrintRelayHost instance = PrintRelayHost._();

  final PrinterSettingsStore _store;
  final UsbPrinterService _printerService;

  PrintRelayServer? _server;
  PrintRelayBeacon? _beacon;
  RelayHostStatus _status = const RelayHostStatus(running: false);

  RelayHostStatus get status => _status;

  bool get running => _server?.running == true;

  /// Start the relay if sharing is switched on and a printer is
  /// saved. Safe to call on every app start: a no-op when sharing is
  /// off, and a no-op when the server is already running. Never
  /// throws — a failed bind (port taken, no Wi-Fi) just leaves the
  /// relay stopped, and the settings screen says so.
  Future<RelayHostStatus> ensureStartedIfEnabled() async {
    if (!Platform.isAndroid) return _status;
    if (running) return _status;
    PrinterSettings settings;
    try {
      settings = await _store.read();
    } catch (_) {
      return _status;
    }
    if (!settings.relayEnabled) return _status;
    if (settings.device == null || settings.relayPin.isEmpty) {
      return _status;
    }
    return start(settings);
  }

  /// Start the server + beacon for [settings]. Callers must have
  /// checked `relayEnabled`, a saved printer, and a non-empty PIN.
  Future<RelayHostStatus> start(PrinterSettings settings) async {
    if (!Platform.isAndroid) return _status;
    if (running) return _status;
    final host = await localIpv4();
    final server = PrintRelayServer(
      onPrint: _printerService.printRawBytes,
      pin: settings.relayPin,
      printerName: settings.device?.name ?? 'Shop printer',
      paperSize: settings.paperSize,
    );
    try {
      await server.start();
    } catch (_) {
      _status = const RelayHostStatus(running: false);
      return _status;
    }
    _server = server;
    try {
      final ad = RelayPrinter(
        host: host ?? '',
        port: server.port,
        name: settings.device?.name ?? 'Shop printer',
        paperSize: settings.paperSize,
      );
      _beacon = await PrintRelayDiscovery.startBeacon(ad);
    } catch (_) {
      // Beacon failure must not take the server down: the iPhone
      // can still reach it by typed IP.
      _beacon = null;
    }
    _status = RelayHostStatus(
      running: true,
      host: host,
      port: server.port,
      pin: settings.relayPin,
    );
    return _status;
  }

  Future<void> stop() async {
    _beacon?.stop();
    _beacon = null;
    final server = _server;
    _server = null;
    await server?.stop();
    _status = const RelayHostStatus(running: false);
  }

  /// This phone's LAN address, preferring the usual private ranges
  /// so a phone with several interfaces advertises the reachable one.
  /// Null when there is no usable IPv4 address (Wi-Fi off).
  static Future<String?> localIpv4() async {
    try {
      final interfaces = await NetworkInterface.list(
        includeLoopback: false,
        type: InternetAddressType.IPv4,
      );
      final addresses = <String>[];
      for (final interface in interfaces) {
        for (final address in interface.addresses) {
          if (!address.isLoopback) addresses.add(address.address);
        }
      }
      if (addresses.isEmpty) return null;
      bool isPrivate(String ip) =>
          ip.startsWith('192.168.') ||
          ip.startsWith('10.') ||
          RegExp(r'^172\.(1[6-9]|2\d|3[01])\.').hasMatch(ip);
      final privates = addresses.where(isPrivate).toList();
      return privates.isNotEmpty ? privates.first : addresses.first;
    } catch (_) {
      return null;
    }
  }
}
