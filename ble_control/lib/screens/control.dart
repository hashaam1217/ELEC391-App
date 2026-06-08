import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

class ControlScreen extends StatefulWidget {
  const ControlScreen({super.key});

  @override
  State<ControlScreen> createState() => _ControlScreenState();
}

class _ControlScreenState extends State<ControlScreen> {
  BluetoothDevice? _device;
  List<BluetoothService> _services = [];
  bool _discovering = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_device == null) {
      _device = ModalRoute.of(context)?.settings.arguments as BluetoothDevice?;
      if (_device != null) _discoverServices();
    }
  }

  Future<void> _discoverServices() async {
    setState(() => _discovering = true);
    try {
      final services = await _device!.discoverServices();
      setState(() => _services = services);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Discovery failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _discovering = false);
    }
  }

  Future<void> _disconnect() async {
    await _device?.disconnect();
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final device = _device;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          device != null && device.platformName.isNotEmpty
              ? device.platformName
              : 'Device Control',
        ),
        actions: [
          if (_discovering)
            const Padding(
              padding: EdgeInsets.all(16),
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          else
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: 'Re-discover services',
              onPressed: _discoverServices,
            ),
          IconButton(
            icon: const Icon(Icons.bluetooth_disabled),
            tooltip: 'Disconnect',
            onPressed: _disconnect,
          ),
        ],
      ),
      body: device == null
          ? const Center(child: Text('No device connected'))
          : StreamBuilder<BluetoothConnectionState>(
              stream: device.connectionState,
              builder: (context, snapshot) {
                final state = snapshot.data;
                if (state == BluetoothConnectionState.disconnected) {
                  return const Center(child: Text('Disconnected'));
                }
                if (_discovering) {
                  return const Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircularProgressIndicator(),
                        SizedBox(height: 16),
                        Text('Discovering services…'),
                      ],
                    ),
                  );
                }
                if (_services.isEmpty) {
                  return const Center(child: Text('No services found'));
                }
                return RefreshIndicator(
                  onRefresh: _discoverServices,
                  child: ListView.builder(
                    padding: const EdgeInsets.only(top: 8, bottom: 80),
                    itemCount: _services.length,
                    itemBuilder: (context, i) =>
                        _ServiceTile(service: _services[i]),
                  ),
                );
              },
            ),
    );
  }
}

// ---------------------------------------------------------------------------
// Service tile
// ---------------------------------------------------------------------------

class _ServiceTile extends StatelessWidget {
  final BluetoothService service;

  const _ServiceTile({required this.service});

  @override
  Widget build(BuildContext context) {
    final uuid = service.uuid.str;
    final name = _gattServiceName(uuid);
    return ExpansionTile(
      leading: const Icon(Icons.settings_input_component),
      title: Text(name ?? 'Unknown Service',
          style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text(uuid,
          style: const TextStyle(fontSize: 10, fontFamily: 'monospace')),
      initiallyExpanded: service.characteristics.length <= 4,
      children: service.characteristics
          .map((c) => _CharacteristicTile(characteristic: c))
          .toList(),
    );
  }
}

// ---------------------------------------------------------------------------
// Characteristic tile
// ---------------------------------------------------------------------------

class _CharacteristicTile extends StatefulWidget {
  final BluetoothCharacteristic characteristic;

  const _CharacteristicTile({required this.characteristic});

  @override
  State<_CharacteristicTile> createState() => _CharacteristicTileState();
}

class _CharacteristicTileState extends State<_CharacteristicTile> {
  List<int> _value = [];
  bool _notifying = false;
  bool _reading = false;
  bool _writing = false;
  StreamSubscription<List<int>>? _notifySub;

  BluetoothCharacteristic get c => widget.characteristic;

  @override
  void dispose() {
    _notifySub?.cancel();
    super.dispose();
  }

  Future<void> _read() async {
    setState(() => _reading = true);
    try {
      final val = await c.read();
      setState(() => _value = val);
    } catch (e) {
      _snack('Read failed: $e');
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  Future<void> _toggleNotify() async {
    try {
      if (_notifying) {
        await c.setNotifyValue(false);
        await _notifySub?.cancel();
        _notifySub = null;
        setState(() => _notifying = false);
      } else {
        await c.setNotifyValue(true);
        _notifySub = c.lastValueStream.listen((val) {
          if (mounted) setState(() => _value = val);
        });
        setState(() => _notifying = true);
      }
    } catch (e) {
      _snack('Notify failed: $e');
    }
  }

  Future<void> _showWriteDialog() async {
    final controller = TextEditingController();
    bool asText = false;

    final result = await showDialog<List<int>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          title: const Text('Write Characteristic'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Text('Mode: '),
                  ChoiceChip(
                    label: const Text('Decimal'),
                    selected: !asText,
                    onSelected: (_) => setDlgState(() => asText = false),
                  ),
                  const SizedBox(width: 8),
                  ChoiceChip(
                    label: const Text('Text'),
                    selected: asText,
                    onSelected: (_) => setDlgState(() => asText = true),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: controller,
                autofocus: true,
                decoration: InputDecoration(
                  labelText: asText ? 'ASCII string' : 'Decimal bytes (e.g. 1 255 160)',
                  hintText: asText ? 'hello' : '1 255 160',
                  border: const OutlineInputBorder(),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                final text = controller.text.trim();
                if (text.isEmpty) return;
                List<int> bytes;
                if (asText) {
                  bytes = text.codeUnits;
                } else {
                  try {
                    bytes = text
                        .split(RegExp(r'[\s,]+'))
                        .where((s) => s.isNotEmpty)
                        .map((s) => int.parse(s))
                        .toList();
                  } catch (_) {
                    _snack('Invalid decimal input');
                    return;
                  }
                }
                Navigator.pop(ctx, bytes);
              },
              child: const Text('Write'),
            ),
          ],
        ),
      ),
    );

    if (result == null) return;

    setState(() => _writing = true);
    try {
      final withoutResponse =
          c.properties.writeWithoutResponse && !c.properties.write;
      await c.write(result, withoutResponse: withoutResponse);
      _snack('Written: ${_formatHex(result)}');
    } catch (e) {
      _snack('Write failed: $e');
    } finally {
      if (mounted) setState(() => _writing = false);
    }
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(msg), duration: const Duration(seconds: 2)));
  }

  String _formatHex(List<int> bytes) =>
      bytes.map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase()).join(' ');

  String _formatValue(List<int> bytes) {
    if (bytes.isEmpty) return '—';
    final hex = _formatHex(bytes);
    final ascii = String.fromCharCodes(bytes.where((b) => b >= 32 && b < 127));
    return ascii.length > 1 ? '$hex  "$ascii"' : hex;
  }

  @override
  Widget build(BuildContext context) {
    final props = c.properties;
    final uuid = c.uuid.str;
    final name = _gattCharacteristicName(uuid);

    final propLabels = [
      if (props.read) 'READ',
      if (props.write) 'WRITE',
      if (props.writeWithoutResponse) 'WRITE NR',
      if (props.notify) 'NOTIFY',
      if (props.indicate) 'INDICATE',
      if (props.broadcast) 'BROADCAST',
    ];

    return Padding(
      padding: const EdgeInsets.only(left: 24, right: 8, bottom: 8),
      child: Card(
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: Theme.of(context).dividerColor),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 4, 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header row
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name ?? 'Unknown Characteristic',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        Text(
                          uuid,
                          style: const TextStyle(
                              fontSize: 10, fontFamily: 'monospace', color: Colors.grey),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.copy, size: 16),
                    tooltip: 'Copy UUID',
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: uuid));
                      _snack('UUID copied');
                    },
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                  ),
                ],
              ),
              // Property chips
              if (propLabels.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Wrap(
                    spacing: 4,
                    runSpacing: 0,
                    children: propLabels
                        .map((l) => Chip(
                              label: Text(l,
                                  style: const TextStyle(fontSize: 10)),
                              padding: EdgeInsets.zero,
                              labelPadding:
                                  const EdgeInsets.symmetric(horizontal: 6),
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                              visualDensity: VisualDensity.compact,
                            ))
                        .toList(),
                  ),
                ),
              // Value display
              if (_value.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: SelectableText(
                    _formatValue(_value),
                    style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 12,
                        color: Colors.green),
                  ),
                ),
              // Action buttons
              Row(
                children: [
                  if (props.read)
                    _reading
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2))
                        : TextButton.icon(
                            icon: const Icon(Icons.download, size: 16),
                            label: const Text('Read'),
                            onPressed: _read,
                            style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8)),
                          ),
                  if (props.write || props.writeWithoutResponse)
                    _writing
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2))
                        : TextButton.icon(
                            icon: const Icon(Icons.upload, size: 16),
                            label: const Text('Write'),
                            onPressed: _showWriteDialog,
                            style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8)),
                          ),
                  if (props.notify || props.indicate)
                    TextButton.icon(
                      icon: Icon(
                        _notifying
                            ? Icons.notifications_active
                            : Icons.notifications_none,
                        size: 16,
                        color: _notifying ? Colors.blue : null,
                      ),
                      label: Text(_notifying ? 'Unsubscribe' : 'Subscribe'),
                      onPressed: _toggleNotify,
                      style: TextButton.styleFrom(
                          padding:
                              const EdgeInsets.symmetric(horizontal: 8)),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// GATT UUID name lookup
// ---------------------------------------------------------------------------

String? _gattServiceName(String uuid) {
  final short = _shortUuid(uuid);
  const map = {
    '1800': 'Generic Access',
    '1801': 'Generic Attribute',
    '1802': 'Immediate Alert',
    '1803': 'Link Loss',
    '1804': 'Tx Power',
    '1805': 'Current Time',
    '1806': 'Reference Time Update',
    '1807': 'Next DST Change',
    '1808': 'Glucose',
    '1809': 'Health Thermometer',
    '180a': 'Device Information',
    '180d': 'Heart Rate',
    '180e': 'Phone Alert Status',
    '180f': 'Battery',
    '1810': 'Blood Pressure',
    '1811': 'Alert Notification',
    '1812': 'Human Interface Device',
    '1813': 'Scan Parameters',
    '1814': 'Running Speed & Cadence',
    '1815': 'Automation IO',
    '1816': 'Cycling Speed & Cadence',
    '1818': 'Cycling Power',
    '1819': 'Location & Navigation',
    '181a': 'Environmental Sensing',
    '181b': 'Body Composition',
    '181c': 'User Data',
    '181d': 'Weight Scale',
    '181e': 'Bond Management',
    '181f': 'Continuous Glucose Monitoring',
    '1820': 'Internet Protocol Support',
    '1821': 'Indoor Positioning',
    '1822': 'Pulse Oximeter',
    '1823': 'HTTP Proxy',
    '1824': 'Transport Discovery',
    '1825': 'Object Transfer',
    '1826': 'Fitness Machine',
    '1827': 'Mesh Provisioning',
    '1828': 'Mesh Proxy',
    '1829': 'Reconnection Configuration',
  };
  return map[short];
}

String? _gattCharacteristicName(String uuid) {
  final short = _shortUuid(uuid);
  const map = {
    '2a00': 'Device Name',
    '2a01': 'Appearance',
    '2a02': 'Peripheral Privacy Flag',
    '2a03': 'Reconnection Address',
    '2a04': 'Peripheral Preferred Connection Parameters',
    '2a05': 'Service Changed',
    '2a06': 'Alert Level',
    '2a07': 'Tx Power Level',
    '2a08': 'Date Time',
    '2a09': 'Day of Week',
    '2a0a': 'Day Date Time',
    '2a11': 'Time with DST',
    '2a12': 'Time Accuracy',
    '2a13': 'Time Source',
    '2a14': 'Reference Time Information',
    '2a16': 'Time Update Control Point',
    '2a17': 'Time Update State',
    '2a18': 'Glucose Measurement',
    '2a19': 'Battery Level',
    '2a1c': 'Temperature Measurement',
    '2a1d': 'Temperature Type',
    '2a1e': 'Intermediate Temperature',
    '2a21': 'Measurement Interval',
    '2a22': 'Boot Keyboard Input Report',
    '2a23': 'System ID',
    '2a24': 'Model Number String',
    '2a25': 'Serial Number String',
    '2a26': 'Firmware Revision String',
    '2a27': 'Hardware Revision String',
    '2a28': 'Software Revision String',
    '2a29': 'Manufacturer Name String',
    '2a2a': 'IEEE 11073-20601 Regulatory Cert. Data',
    '2a2b': 'Current Time',
    '2a31': 'Scan Refresh',
    '2a32': 'Boot Keyboard Output Report',
    '2a33': 'Boot Mouse Input Report',
    '2a34': 'Glucose Measurement Context',
    '2a35': 'Blood Pressure Measurement',
    '2a36': 'Intermediate Cuff Pressure',
    '2a37': 'Heart Rate Measurement',
    '2a38': 'Body Sensor Location',
    '2a39': 'Heart Rate Control Point',
    '2a3f': 'Alert Status',
    '2a40': 'Ringer Control Point',
    '2a41': 'Ringer Setting',
    '2a42': 'Alert Category ID Bit Mask',
    '2a43': 'Alert Category ID',
    '2a44': 'Alert Notification Control Point',
    '2a45': 'Unread Alert Status',
    '2a46': 'New Alert',
    '2a47': 'Supported New Alert Category',
    '2a48': 'Supported Unread Alert Category',
    '2a49': 'Blood Pressure Feature',
    '2a4a': 'HID Information',
    '2a4b': 'Report Map',
    '2a4c': 'HID Control Point',
    '2a4d': 'Report',
    '2a4e': 'Protocol Mode',
    '2a4f': 'Scan Interval Window',
    '2a50': 'PnP ID',
    '2a51': 'Glucose Feature',
    '2a52': 'Record Access Control Point',
    '2a53': 'RSC Measurement',
    '2a54': 'RSC Feature',
    '2a55': 'SC Control Point',
    '2a5a': 'Aggregate',
    '2a5b': 'CSC Measurement',
    '2a5c': 'CSC Feature',
    '2a5d': 'Sensor Location',
    '2a63': 'Cycling Power Measurement',
    '2a64': 'Cycling Power Vector',
    '2a65': 'Cycling Power Feature',
    '2a66': 'Cycling Power Control Point',
    '2a67': 'Location & Speed',
    '2a68': 'Navigation',
    '2a69': 'Position Quality',
    '2a6a': 'LN Feature',
    '2a6b': 'LN Control Point',
    '2a6c': 'Elevation',
    '2a6d': 'Pressure',
    '2a6e': 'Temperature',
    '2a6f': 'Humidity',
    '2a70': 'True Wind Speed',
    '2a71': 'True Wind Direction',
    '2a72': 'Apparent Wind Speed',
    '2a73': 'Apparent Wind Direction',
    '2a74': 'Gust Factor',
    '2a75': 'Pollen Concentration',
    '2a76': 'UV Index',
    '2a77': 'Irradiance',
    '2a78': 'Rainfall',
    '2a79': 'Wind Chill',
    '2a7a': 'Heat Index',
    '2a7b': 'Dew Point',
    '2a7d': 'Descriptor Value Changed',
    '2a7e': 'Aerobic Heart Rate Lower Limit',
    '2a7f': 'Aerobic Threshold',
    '2a80': 'Age',
    '2a90': 'Last Name',
    '2a91': 'Maximum Recommended Heart Rate',
    '2a92': 'Resting Heart Rate',
    '2a98': 'Weight',
    '2a99': 'Database Change Increment',
    '2a9a': 'User Index',
    '2a9b': 'Body Composition Feature',
    '2a9c': 'Body Composition Measurement',
    '2a9d': 'Weight Measurement',
    '2a9e': 'Weight Scale Feature',
    '2a9f': 'User Control Point',
  };
  return map[short];
}

String _shortUuid(String uuid) {
  // Full: 0000xxxx-0000-1000-8000-00805f9b34fb  → grab chars 4-8
  final clean = uuid.toLowerCase().replaceAll('-', '');
  if (clean.length == 32 && clean.startsWith('0000') &&
      clean.endsWith('00001000800000805f9b34fb')) {
    return clean.substring(4, 8);
  }
  return uuid.toLowerCase();
}
