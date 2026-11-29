import 'dart:io' show Platform;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/printing/print_relay_client.dart';
import '../../../core/printing/print_relay_discovery.dart';
import '../../../core/printing/print_relay_host.dart';
import '../../../core/printing/print_relay_protocol.dart';
import '../../../core/printing/printer_settings_store.dart';
import '../../../core/printing/usb_printer_channel.dart';
import '../../../core/printing/usb_printer_service.dart';
import '../../../core/printing/usb_receipt_builder.dart';
import '../../../core/theme/graphite_theme.dart';
import '../../../core/widgets/pressable.dart';

/// USB OTG thermal-printer settings (Android), plus the shop print
/// relay.
///
/// Android: plug the 58/80mm thermal printer into the phone with an
/// OTG cable, scan, tap the printer, answer Allow in Android's USB
/// dialog once, then test-print. The chosen printer is remembered,
/// so checkout can print straight to it. Switching "Share on shop
/// Wi-Fi" on also lets the iPhone print on this printer: the iPhone
/// sends the bill over the Wi-Fi, this phone writes it to the USB
/// printer. Sharing only runs while SSmart is open on this phone.
///
/// iPhone: no USB host mode for printers, so this screen pairs the
/// Android relay instead — scan for the shop printer, or type its
/// IP, enter the PIN shown on the Android, and the receipt sheet
/// gains a "Print via Android" button. Direct USB printing stays
/// impossible on iPhone; that is iOS, not the app.
class PrinterSettingsScreen extends StatefulWidget {
  const PrinterSettingsScreen({super.key});

  @override
  State<PrinterSettingsScreen> createState() => _PrinterSettingsScreenState();
}

class _PrinterSettingsScreenState extends State<PrinterSettingsScreen> {
  final _service = UsbPrinterService();
  final _relayClient = PrintRelayClient();

  PrinterSettings? _settings;
  List<UsbPrinterDevice> _devices = const [];
  bool _scanning = false;
  bool _printing = false;
  String? _status;
  bool _statusOk = true;

  RelayHostStatus _relayStatus = const RelayHostStatus(running: false);
  bool _relayBusy = false;

  List<RelayPrinter> _foundRelays = const [];
  bool _scanningRelay = false;
  bool _relayPrinting = false;
  final _manualIpCtrl = TextEditingController();
  final _manualPinCtrl = TextEditingController();

  bool get _isAndroid => Platform.isAndroid;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _manualIpCtrl.dispose();
    _manualPinCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final settings = await _service.loadSettings();
    if (!mounted) return;
    setState(() {
      _settings = settings;
      _relayStatus = PrintRelayHost.instance.status;
    });
    if (_isAndroid) _scan(silent: true);
  }

  Future<void> _scan({bool silent = false}) async {
    if (!_isAndroid) return;
    setState(() {
      _scanning = true;
      if (!silent) _status = null;
    });
    final devices = await _service.scanDevices();
    if (!mounted) return;
    setState(() {
      _devices = devices;
      _scanning = false;
      if (!silent) {
        _status = devices.isEmpty
            ? 'No USB device found. Check the OTG cable, switch the printer on, and scan again.'
            : 'Found ${devices.length} USB device(s). Tap your printer to save it.';
        _statusOk = devices.isNotEmpty;
      }
    });
  }

  Future<void> _select(UsbPrinterDevice device) async {
    final current = _settings ?? const PrinterSettings();
    final next = current.copyWith(device: device);
    await _service.saveSettings(next);
    if (!mounted) return;
    setState(() {
      _settings = next;
      _status =
          'Saved "${device.name}". Tap Test Print — Android will ask for USB permission once.';
      _statusOk = true;
    });
  }

  Future<void> _testPrint() async {
    setState(() {
      _printing = true;
      _status = null;
    });
    final result = await _service.testPrint();
    if (!mounted) return;
    setState(() {
      _printing = false;
      _status = result.message;
      _statusOk = result.ok;
    });
  }

  Future<void> _setPaper(UsbPaperSize size) async {
    final current = _settings ?? const PrinterSettings();
    final next = current.copyWith(paperSize: size);
    await _service.saveSettings(next);
    if (!mounted) return;
    setState(() => _settings = next);
    // The beacon advertises the paper width, so restart sharing for
    // the new width to reach the iPhone.
    if (current.relayEnabled) await _restartRelay(next);
  }

  Future<void> _setAutoPrint(bool value) async {
    final current = _settings ?? const PrinterSettings();
    final next = current.copyWith(autoPrint: value);
    await _service.saveSettings(next);
    if (!mounted) return;
    setState(() => _settings = next);
  }

  Future<void> _forget() async {
    await _service.forgetPrinter();
    if (PrintRelayHost.instance.running) {
      await PrintRelayHost.instance.stop();
    }
    if (!mounted) return;
    final current = _settings ?? const PrinterSettings();
    final next = current.copyWith(clearDevice: true, relayEnabled: false);
    await _service.saveSettings(next);
    if (!mounted) return;
    setState(() {
      _settings = next;
      _relayStatus = PrintRelayHost.instance.status;
      _status = 'Printer forgotten. Scan and tap a printer to set one up again.';
      _statusOk = true;
    });
  }

  // ----- Print relay: Android side (share this printer) -----

  Future<void> _setRelay(bool value) async {
    final current = _settings ?? const PrinterSettings();
    if (value && current.device == null) {
      setState(() {
        _status =
            'Save a USB printer first — sharing needs a printer to share.';
        _statusOk = false;
      });
      return;
    }
    setState(() => _relayBusy = true);
    var pin = current.relayPin;
    if (value && !PrintRelayProtocol.isValidPin(pin)) {
      pin = PrintRelayProtocol.newPin();
    }
    final next = current.copyWith(relayEnabled: value, relayPin: pin);
    await _service.saveSettings(next);
    RelayHostStatus status;
    if (value) {
      status = await PrintRelayHost.instance.start(next);
    } else {
      await PrintRelayHost.instance.stop();
      status = PrintRelayHost.instance.status;
    }
    if (!mounted) return;
    setState(() {
      _settings = next;
      _relayStatus = status;
      _relayBusy = false;
      if (value && !status.running) {
        _status =
            'Sharing did not start. Connect this phone to the shop Wi-Fi and try again.';
        _statusOk = false;
      } else if (value) {
        _status =
            'Sharing on. On the iPhone, open USB Printer settings and find the shop printer.';
        _statusOk = true;
      } else {
        _status = 'Sharing off.';
        _statusOk = true;
      }
    });
  }

  Future<void> _restartRelay(PrinterSettings settings) async {
    await PrintRelayHost.instance.stop();
    final status = await PrintRelayHost.instance.start(settings);
    if (!mounted) return;
    setState(() => _relayStatus = status);
  }

  Future<void> _regeneratePin() async {
    final current = _settings ?? const PrinterSettings();
    final next =
        current.copyWith(relayPin: PrintRelayProtocol.newPin());
    await _service.saveSettings(next);
    if (!mounted) return;
    setState(() => _settings = next);
    if (current.relayEnabled) await _restartRelay(next);
    if (!mounted) return;
    setState(() {
      _status =
          'New PIN set. Enter it again on the iPhone — the old one stops working.';
      _statusOk = true;
    });
  }

  void _copyPin() {
    final pin = _settings?.relayPin ?? '';
    if (pin.isEmpty) return;
    Clipboard.setData(ClipboardData(text: pin));
    setState(() {
      _status = 'PIN copied. Paste it into the iPhone when pairing.';
      _statusOk = true;
    });
  }

  // ----- Print relay: iPhone side (pair the Android) -----

  Future<void> _scanRelay() async {
    setState(() {
      _scanningRelay = true;
      _status = null;
    });
    final found = await PrintRelayDiscovery.scan();
    if (!mounted) return;
    setState(() {
      _foundRelays = found;
      _scanningRelay = false;
      _status = found.isEmpty
          ? 'No shop printer found. Same Wi-Fi on both phones, SSmart open on the Android, sharing on — or type the Android IP below.'
          : 'Found ${found.length} shop printer(s). Tap one and enter its PIN.';
      _statusOk = found.isNotEmpty;
    });
  }

  Future<void> _askPinAndPair(RelayPrinter candidate) async {
    final pinCtrl = TextEditingController();
    final pin = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: GraphiteTheme.graphiteCard,
        title: const Text('Enter printer PIN',
            style: TextStyle(color: Colors.white)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'The 6-digit PIN is shown on the Android phone in USB Printer settings, under sharing.',
              style: const TextStyle(color: Colors.white70, fontSize: 13),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: pinCtrl,
              keyboardType: TextInputType.number,
              maxLength: 6,
              autofocus: true,
              style: const TextStyle(color: Colors.white),
              decoration: const InputDecoration(
                labelText: 'PIN',
                counterText: '',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, pinCtrl.text.trim()),
            child: const Text('Pair'),
          ),
        ],
      ),
    );
    pinCtrl.dispose();
    if (pin == null || pin.isEmpty || !mounted) return;
    await _pairRelay(candidate, pin);
  }

  Future<void> _pairRelay(RelayPrinter candidate, String pin) async {
    setState(() {
      _status = 'Checking ${candidate.host}…';
      _statusOk = true;
    });
    final withPin = RelayPrinter(
      host: candidate.host,
      port: candidate.port,
      name: candidate.name,
      paperSize: candidate.paperSize,
      pin: pin,
    );
    final probed = await _relayClient.probe(withPin);
    if (!mounted) return;
    if (probed == null) {
      setState(() {
        _status =
            'Could not pair. Check the PIN, the Wi-Fi, and that sharing is on, then try again.';
        _statusOk = false;
      });
      return;
    }
    final current = _settings ?? const PrinterSettings();
    final next = current.copyWith(pairedRelay: probed);
    await _service.saveSettings(next);
    if (!mounted) return;
    setState(() {
      _settings = next;
      _status =
          'Paired with "${probed.name}". The receipt sheet now has Print via Android.';
      _statusOk = true;
    });
  }

  Future<void> _pairManual() async {
    final host = _manualIpCtrl.text.trim();
    final pin = _manualPinCtrl.text.trim();
    if (host.isEmpty) {
      setState(() {
        _status = 'Type the Android phone IP address first — it is shown in its USB Printer settings.';
        _statusOk = false;
      });
      return;
    }
    if (!PrintRelayProtocol.isValidPin(pin)) {
      setState(() {
        _status = 'The PIN is 6 digits, as shown on the Android phone.';
        _statusOk = false;
      });
      return;
    }
    await _pairRelay(
      RelayPrinter(host: host, name: 'Shop printer'),
      pin,
    );
  }

  Future<void> _forgetRelay() async {
    final current = _settings ?? const PrinterSettings();
    final next = current.copyWith(clearPairedRelay: true);
    await _service.saveSettings(next);
    if (!mounted) return;
    setState(() {
      _settings = next;
      _status = 'Shop printer unpaired. Scan or type the IP to pair again.';
      _statusOk = true;
    });
  }

  Future<void> _relayTestPrint() async {
    final relay = _settings?.pairedRelay;
    if (relay == null) return;
    setState(() {
      _relayPrinting = true;
      _status = null;
    });
    final result = await _relayClient.testPrint(relay);
    if (!mounted) return;
    setState(() {
      _relayPrinting = false;
      _status = result.message;
      _statusOk = result.ok;
    });
  }

  Future<void> _relayPing() async {
    final relay = _settings?.pairedRelay;
    if (relay == null) return;
    setState(() {
      _status = 'Checking the shop printer…';
      _statusOk = true;
    });
    final result = await _relayClient.ping(relay);
    if (!mounted) return;
    setState(() {
      _status = result.message;
      _statusOk = result.ok;
    });
  }

  @override
  Widget build(BuildContext context) {
    final settings = _settings ?? const PrinterSettings();
    final saved = settings.device;
    final paired = settings.pairedRelay;

    return Scaffold(
      backgroundColor: GraphiteTheme.graphiteDeep,
      appBar: AppBar(
        backgroundColor: GraphiteTheme.graphiteDeep,
        title: Text(_isAndroid
            ? 'USB Printer (OTG)'
            : 'Shop Printer (via Android)'),
        centerTitle: true,
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_isAndroid) ...[
            const Text(
              'Print bills on a USB thermal printer',
              style: TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            const Text(
              'Plug the printer into the phone with an OTG cable, scan, '
              'tap the printer, and choose Allow when Android asks. The '
              'printer is remembered, so the bill can print straight '
              'from Mobile POS.\n\n'
              'Works with most 58mm / 80mm ESC/POS receipt printers '
              '(XPrinter and similar) — no driver app needed, no '
              'PrintShare needed. Names in Urdu script print as ? on '
              'thermal printers, same as the laptop bills.',
              style: TextStyle(color: Colors.white54, fontSize: 13),
            ),
            const SizedBox(height: 16),
          ] else ...[
            const Text(
              'Print on the shop printer through the Android phone',
              style: TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            const Text(
              'iPhones cannot use USB printers directly. Instead, this '
              'phone sends the bill over the shop Wi-Fi to the Android '
              'phone, which prints it on the USB printer.\n\n'
              'Needs: both phones on the same Wi-Fi, SSmart open on the '
              'Android, and sharing switched on there. The Android shows '
              'a 6-digit PIN — enter it once here.',
              style: TextStyle(color: Colors.white54, fontSize: 13),
            ),
            const SizedBox(height: 16),
            if (paired != null) _pairedRelayCard(paired),
            _relayScanButton(),
            const SizedBox(height: 12),
            ..._foundRelayTiles(),
            const SizedBox(height: 8),
            _manualPairCard(),
          ],

          // Saved printer card (Android)
          if (_isAndroid && saved != null) ...[
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: GraphiteTheme.graphiteCard,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                    color: const Color(0xFF34D399).withOpacity(0.4)),
              ),
              child: Row(
                children: [
                  const Icon(CupertinoIcons.printer_fill,
                      color: Color(0xFF34D399), size: 22),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(saved.name,
                            style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.bold,
                                fontSize: 14)),
                        Text(saved.vidPid,
                            style: const TextStyle(
                                color: Colors.white54, fontSize: 12)),
                      ],
                    ),
                  ),
                  TextButton(
                    onPressed: _forget,
                    child: const Text('Forget',
                        style: TextStyle(color: Color(0xFFEF4444))),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],

          // Scan button (Android)
          if (_isAndroid) ...[
            Pressable(
              onTap: !_scanning ? () => _scan() : null,
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 14),
                decoration: BoxDecoration(
                  color: const Color(0xFFD4AF37),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Center(
                  child: _scanning
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                              color: Colors.black, strokeWidth: 2))
                      : const Text('Scan for USB printers',
                          style: TextStyle(
                              color: Colors.black,
                              fontWeight: FontWeight.bold)),
                ),
              ),
            ),
            const SizedBox(height: 12),

            // Device list
            if (_devices.isNotEmpty)
              ..._devices.map((device) {
                final isSaved = saved != null &&
                    saved.vendorId == device.vendorId &&
                    saved.productId == device.productId &&
                    (saved.deviceName.isEmpty ||
                        saved.deviceName == device.deviceName);
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Pressable(
                    onTap: () => _select(device),
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: GraphiteTheme.graphiteCard,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: isSaved
                              ? const Color(0xFF34D399)
                              : Colors.white12,
                        ),
                      ),
                      child: Row(
                        children: [
                          const Icon(CupertinoIcons.printer,
                              color: Colors.white70, size: 20),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(device.name,
                                    style: const TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.w600,
                                        fontSize: 14)),
                                Text(
                                  '${device.vidPid}'
                                  '${device.manufacturerName != null ? ' • ${device.manufacturerName}' : ''}',
                                  style: const TextStyle(
                                      color: Colors.white54, fontSize: 12),
                                ),
                              ],
                            ),
                          ),
                          if (isSaved)
                            const Icon(Icons.check_circle,
                                size: 18, color: Color(0xFF34D399)),
                        ],
                      ),
                    ),
                  ),
                );
              }),
            if (_devices.isEmpty && !_scanning)
              const Padding(
                padding: EdgeInsets.only(bottom: 4),
                child: Text(
                  'No printer found yet. Plug the printer in with the OTG '
                  'cable, switch it on, and tap Scan.',
                  style: TextStyle(color: Colors.white54, fontSize: 13),
                ),
              ),
            const SizedBox(height: 8),
          ],

          // Paper size (Android only — on iPhone the width comes from
          // the paired relay's advertisement).
          if (_isAndroid) ...[
            const Text('Paper width',
                style: TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                    child: _paperChip('58mm (32 cols)', UsbPaperSize.mm58,
                        settings.paperSize)),
                const SizedBox(width: 10),
                Expanded(
                    child: _paperChip('80mm (48 cols)', UsbPaperSize.mm80,
                        settings.paperSize)),
              ],
            ),
            const SizedBox(height: 16),
          ],

          // Auto-print toggle
          Container(
            padding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            decoration: BoxDecoration(
              color: GraphiteTheme.graphiteCard,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Print automatically after each sale',
                          style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                              fontSize: 14)),
                      Text(
                        _isAndroid
                            ? 'Off by default. When on, the bill prints on the '
                                'saved printer as soon as a sale completes.'
                            : 'Off by default. When on, the bill prints on the '
                                'shop printer through the Android phone as soon '
                                'as a sale completes. Needs a paired shop printer.',
                        style: const TextStyle(
                            color: Colors.white54, fontSize: 12),
                      ),
                    ],
                  ),
                ),
                Switch(
                  value: settings.autoPrint,
                  activeColor: const Color(0xFFD4AF37),
                  onChanged: (_isAndroid || paired != null)
                      ? _setAutoPrint
                      : null,
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Relay sharing section (Android)
          if (_isAndroid) ...[
            Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              decoration: BoxDecoration(
                color: GraphiteTheme.graphiteCard,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Share this printer on the shop Wi-Fi',
                            style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w600,
                                fontSize: 14)),
                        Text(
                          'Lets the iPhone print on this USB printer. '
                          'Only runs while SSmart is open on this phone.',
                          style:
                              TextStyle(color: Colors.white54, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  Switch(
                    value: settings.relayEnabled,
                    activeColor: const Color(0xFFD4AF37),
                    onChanged: _relayBusy ? null : _setRelay,
                  ),
                ],
              ),
            ),
            if (settings.relayEnabled) ...[
              const SizedBox(height: 12),
              _relayStatusCard(),
            ],
            const SizedBox(height: 16),
          ],

          // Test print (Android)
          if (_isAndroid) ...[
            Pressable(
              onTap: saved != null && !_printing ? _testPrint : null,
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 14),
                decoration: BoxDecoration(
                  color: saved != null ? Colors.white : Colors.white12,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Center(
                  child: _printing
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                              color: Colors.black, strokeWidth: 2))
                      : const Text('Test print',
                          style: TextStyle(
                              color: Colors.black,
                              fontWeight: FontWeight.bold)),
                ),
              ),
            ),
          ],
          if (_status != null) ...[
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  _statusOk ? Icons.check_circle : Icons.error_outline,
                  size: 16,
                  color: _statusOk
                      ? const Color(0xFF34D399)
                      : const Color(0xFFEF4444),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(_status!,
                      style: TextStyle(
                        color: _statusOk
                            ? const Color(0xFF34D399)
                            : const Color(0xFFEF4444),
                        fontSize: 13,
                      )),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  // ----- Relay widgets -----

  Widget _relayStatusCard() {
    final settings = _settings ?? const PrinterSettings();
    final running = _relayStatus.running;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: GraphiteTheme.graphiteCard,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: running
              ? const Color(0xFF34D399).withOpacity(0.4)
              : Colors.white12,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                running ? Icons.wifi : Icons.wifi_off,
                color:
                    running ? const Color(0xFF34D399) : Colors.white54,
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  running
                      ? 'Sharing on — ${_relayStatus.host ?? 'no Wi-Fi address'}:${_relayStatus.port}'
                      : 'Sharing is on but the server is not running. Check the Wi-Fi.',
                  style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                      fontSize: 14),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              const Text('PIN for the iPhone: ',
                  style: TextStyle(color: Colors.white70, fontSize: 13)),
              Text(
                settings.relayPin.isEmpty ? '—' : settings.relayPin,
                style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                    letterSpacing: 2),
              ),
              const SizedBox(width: 8),
              TextButton(
                onPressed: _copyPin,
                child: const Text('Copy'),
              ),
              const Spacer(),
              TextButton(
                onPressed: _relayBusy ? null : _regeneratePin,
                child: const Text('New PIN',
                    style: TextStyle(color: Color(0xFFD4AF37))),
              ),
            ],
          ),
          const Text(
            'Keep SSmart open on this phone while the iPhone prints. '
            'Closing the app stops sharing.',
            style: TextStyle(color: Colors.white54, fontSize: 12),
          ),
        ],
      ),
    );
  }

  Widget _pairedRelayCard(RelayPrinter paired) {
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: GraphiteTheme.graphiteCard,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
                color: const Color(0xFF34D399).withOpacity(0.4)),
          ),
          child: Row(
            children: [
              const Icon(CupertinoIcons.printer_fill,
                  color: Color(0xFF34D399), size: 22),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(paired.name,
                        style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 14)),
                    Text(
                      '${paired.host}:${paired.port} • '
                      '${paired.paperSize == UsbPaperSize.mm80 ? '80mm' : '58mm'} paper',
                      style: const TextStyle(
                          color: Colors.white54, fontSize: 12),
                    ),
                  ],
                ),
              ),
              TextButton(
                onPressed: _forgetRelay,
                child: const Text('Forget',
                    style: TextStyle(color: Color(0xFFEF4444))),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: Pressable(
                onTap: _relayPrinting ? null : _relayTestPrint,
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Center(
                    child: _relayPrinting
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                                color: Colors.black, strokeWidth: 2))
                        : const Text('Test print via Android',
                            style: TextStyle(
                                color: Colors.black,
                                fontWeight: FontWeight.bold)),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Pressable(
              onTap: _relayPing,
              child: Container(
                padding: const EdgeInsets.symmetric(
                    vertical: 14, horizontal: 16),
                decoration: BoxDecoration(
                  color: Colors.white12,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Text('Check',
                    style: TextStyle(
                        color: Colors.white, fontWeight: FontWeight.bold)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
      ],
    );
  }

  Widget _relayScanButton() {
    return Pressable(
      onTap: _scanningRelay ? null : _scanRelay,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14),
        decoration: BoxDecoration(
          color: const Color(0xFFD4AF37),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Center(
          child: _scanningRelay
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                      color: Colors.black, strokeWidth: 2))
              : const Text('Find shop printer',
                  style: TextStyle(
                      color: Colors.black, fontWeight: FontWeight.bold)),
        ),
      ),
    );
  }

  List<Widget> _foundRelayTiles() {
    return _foundRelays.map((relay) {
      final isPaired = _settings?.pairedRelay?.host == relay.host;
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Pressable(
          onTap: () => _askPinAndPair(relay),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: GraphiteTheme.graphiteCard,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: isPaired
                    ? const Color(0xFF34D399)
                    : Colors.white12,
              ),
            ),
            child: Row(
              children: [
                const Icon(CupertinoIcons.printer,
                    color: Colors.white70, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(relay.name,
                          style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                              fontSize: 14)),
                      Text(
                        '${relay.host}:${relay.port} • '
                        '${relay.paperSize == UsbPaperSize.mm80 ? '80mm' : '58mm'}',
                        style: const TextStyle(
                            color: Colors.white54, fontSize: 12),
                      ),
                    ],
                  ),
                ),
                if (isPaired)
                  const Icon(Icons.check_circle,
                      size: 18, color: Color(0xFF34D399)),
              ],
            ),
          ),
        ),
      );
    }).toList();
  }

  Widget _manualPairCard() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: GraphiteTheme.graphiteCard,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Or type the Android IP by hand',
              style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                  fontSize: 14)),
          const SizedBox(height: 4),
          const Text(
            'Use this if Find does not see the printer. The IP is shown '
            'on the Android in USB Printer settings, under sharing.',
            style: TextStyle(color: Colors.white54, fontSize: 12),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _manualIpCtrl,
            keyboardType: TextInputType.number,
            style: const TextStyle(color: Colors.white),
            decoration: const InputDecoration(
              labelText: 'Android IP, e.g. 192.168.1.5',
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _manualPinCtrl,
            keyboardType: TextInputType.number,
            maxLength: 6,
            style: const TextStyle(color: Colors.white),
            decoration: const InputDecoration(
              labelText: 'PIN (6 digits)',
              counterText: '',
            ),
          ),
          const SizedBox(height: 10),
          Pressable(
            onTap: _pairManual,
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 12),
              decoration: BoxDecoration(
                color: Colors.white12,
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Center(
                child: Text('Pair with this IP',
                    style: TextStyle(
                        color: Colors.white, fontWeight: FontWeight.bold)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _paperChip(
      String label, UsbPaperSize size, UsbPaperSize selected) {
    final isSelected = size == selected;
    return Pressable(
      onTap: () => _setPaper(size),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          color: isSelected
              ? const Color(0xFFD4AF37).withOpacity(0.25)
              : GraphiteTheme.graphiteCard,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isSelected
                ? const Color(0xFFD4AF37)
                : Colors.white12,
          ),
        ),
        child: Center(
          child: Text(label,
              style: TextStyle(
                color: isSelected ? const Color(0xFFD4AF37) : Colors.white70,
                fontWeight:
                    isSelected ? FontWeight.bold : FontWeight.normal,
                fontSize: 13,
              )),
        ),
      ),
    );
  }
}
