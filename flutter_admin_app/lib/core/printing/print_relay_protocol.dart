import 'dart:math';

import 'package:ssmart_pos_admin/core/printing/usb_receipt_builder.dart';

/// Wire protocol for the shop print relay: the iPhone sends ESC/POS
/// bytes over the shop Wi-Fi to the Android phone, which writes them
/// to the USB OTG printer.
///
/// No new dependency, no Firebase node, no cloud: plain HTTP on the
/// LAN plus a UDP beacon so the iPhone can find the Android without
/// typing an IP address. The Android must be on the same Wi-Fi, with
/// the app open and sharing switched on — iOS and Android both
/// suspend background sockets, so there is no background printing.
///
/// Security is a 6-digit PIN, set on the Android and entered once on
/// the iPhone. It only gates the LAN endpoint; anyone on the shop
/// Wi-Fi who guesses it can print a receipt. That is the accepted
/// trade-off for a LAN-only feature with no accounts involved.
class PrintRelayProtocol {
  /// HTTP port the Android listens on.
  static const int httpPort = 18089;

  /// UDP port beacons are broadcast on.
  static const int discoveryPort = 18090;

  /// How often the Android re-broadcasts its beacon.
  static const Duration beaconInterval = Duration(seconds: 3);

  /// How long the iPhone listens for beacons during a scan.
  static const Duration scanWindow = Duration(seconds: 5);

  static const String pingPath = '/ping';
  static const String printPath = '/print';

  /// PIN header on POST /print. The PIN is never in the beacon.
  static const String pinHeader = 'x-ssmart-pin';

  /// Largest accepted print body. A receipt is a few KB; anything
  /// bigger is a mistake, not a bill.
  static const int maxBodyBytes = 128 * 1024;

  static const Duration pingTimeout = Duration(seconds: 5);
  static const Duration printTimeout = Duration(seconds: 15);

  /// A fresh 6-digit PIN, as a string so leading zeros survive.
  static String newPin() {
    final random = Random.secure();
    final digits = List.generate(6, (_) => random.nextInt(10));
    return digits.join();
  }

  static bool isValidPin(String pin) =>
      pin.length == 6 && pin.codeUnits.every((c) => c >= 0x30 && c <= 0x39);
}

/// A shop printer shared over the LAN by an Android phone.
///
/// [pin] is only ever populated from the iPhone's own stored pairing —
/// beacons never carry it, and the Android never sends it anywhere.
class RelayPrinter {
  final String host;
  final int port;
  final String name;
  final UsbPaperSize paperSize;
  final String pin;

  const RelayPrinter({
    required this.host,
    this.port = PrintRelayProtocol.httpPort,
    required this.name,
    this.paperSize = UsbPaperSize.mm80,
    this.pin = '',
  });

  String get baseUrl => 'http://$host:$port';

  String get displayLabel => '$name • $host';

  Map<String, dynamic> toJson() => {
        'host': host,
        'port': port,
        'name': name,
        'paperSize': paperSize.name,
        'pin': pin,
      };

  factory RelayPrinter.fromJson(Map<String, dynamic> json) {
    final paper = switch (json['paperSize']) {
      'mm58' => UsbPaperSize.mm58,
      _ => UsbPaperSize.mm80,
    };
    return RelayPrinter(
      host: (json['host'] as String?) ?? '',
      port: (json['port'] as num?)?.toInt() ?? PrintRelayProtocol.httpPort,
      name: (json['name'] as String?) ?? 'Shop printer',
      paperSize: paper,
      pin: (json['pin'] as String?) ?? '',
    );
  }

  /// The beacon payload the Android broadcasts. No PIN in it, ever.
  Map<String, dynamic> toBeaconJson() => {
        'v': 1,
        'type': 'ssmart-print-relay',
        'host': host,
        'port': port,
        'name': name,
        'paperSize': paperSize.name,
        'hasPrinter': true,
      };

  /// Parse one beacon datagram. Returns null for anything that is
  /// not a v1 ssmart-print-relay beacon for a printer.
  static RelayPrinter? fromBeaconJson(Map<String, dynamic> json) {
    if (json['v'] != 1) return null;
    if (json['type'] != 'ssmart-print-relay') return null;
    if (json['hasPrinter'] != true) return null;
    final host = json['host'];
    if (host is! String || host.isEmpty) return null;
    final paper = switch (json['paperSize']) {
      'mm58' => UsbPaperSize.mm58,
      _ => UsbPaperSize.mm80,
    };
    return RelayPrinter(
      host: host,
      port: (json['port'] as num?)?.toInt() ?? PrintRelayProtocol.httpPort,
      name: (json['name'] as String?) ?? 'Shop printer',
      paperSize: paper,
    );
  }
}
