import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ssmart_pos_admin/core/printing/print_relay_protocol.dart';

/// UDP discovery for the print relay: the Android broadcasts a small
/// beacon every few seconds; the iPhone listens for a few seconds
/// and collects every beacon it hears.
///
/// Broadcast (not multicast) so no iOS multicast entitlement is
/// needed. If a router blocks broadcasts, the iPhone falls back to
/// manual IP entry in the printer settings — the beacon is a
/// convenience, never the only path.
class PrintRelayDiscovery {
  /// Broadcast [printer]'s beacon until the returned handle is
  /// stopped. The socket is bound to an ephemeral port; only the
  /// destination port is fixed ([PrintRelayProtocol.discoveryPort]).
  static Future<PrintRelayBeacon> startBeacon(RelayPrinter printer) async {
    final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    socket.broadcastEnabled = true;
    final payload = utf8.encode(jsonEncode(printer.toBeaconJson()));
    final target =
        InternetAddress('255.255.255.255');
    void send() {
      try {
        socket.send(payload, target, PrintRelayProtocol.discoveryPort);
      } catch (_) {}
    }

    send();
    final timer =
        Timer.periodic(PrintRelayProtocol.beaconInterval, (_) => send());
    return PrintRelayBeacon(() {
      timer.cancel();
      socket.close();
    });
  }

  /// Listen for beacons for [PrintRelayProtocol.scanWindow] and
  /// return the distinct printers heard, nearest-first by arrival.
  /// An empty list means nothing answered — check the Wi-Fi, or
  /// enter the Android's IP by hand.
  static Future<List<RelayPrinter>> scan(
      {Duration? window, int? port}) async {
    final found = <String, RelayPrinter>{};
    RawDatagramSocket? socket;
    try {
      socket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        port ?? PrintRelayProtocol.discoveryPort,
      );
    } catch (_) {
      // Port already in use (e.g. a scan already running) — no scan.
      return const [];
    }
    final subscription = socket.listen((event) {
      if (event != RawSocketEvent.read) return;
      final datagram = socket?.receive();
      if (datagram == null) return;
      try {
        final json = jsonDecode(utf8.decode(datagram.data));
        if (json is! Map<String, dynamic>) return;
        final printer = RelayPrinter.fromBeaconJson(json);
        if (printer == null) return;
        // Trust the sender's address over the beacon's host field:
        // a phone behind NAT or with several interfaces may advertise
        // an address the iPhone cannot reach.
        final reachable = RelayPrinter(
          host: datagram.address.address,
          port: printer.port,
          name: printer.name,
          paperSize: printer.paperSize,
        );
        found['${reachable.host}:${reachable.port}'] = reachable;
      } catch (_) {}
    });
    await Future.delayed(window ?? PrintRelayProtocol.scanWindow);
    await subscription.cancel();
    socket.close();
    return found.values.toList();
  }
}

/// Handle for a running beacon broadcast. Stopping it closes the
/// socket; stopping twice is a no-op.
class PrintRelayBeacon {
  final void Function() _stop;
  bool _stopped = false;

  PrintRelayBeacon(this._stop);

  void stop() {
    if (_stopped) return;
    _stopped = true;
    _stop();
  }
}
