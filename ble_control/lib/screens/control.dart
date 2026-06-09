import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ControlScreen extends StatefulWidget {
  const ControlScreen({super.key});

  @override
  State<ControlScreen> createState() => _ControlScreenState();
}

class _ControlScreenState extends State<ControlScreen>
    with SingleTickerProviderStateMixin {
  BluetoothDevice? _device;
  List<BluetoothService> _services = [];
  bool _discovering = false;
  late final TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_device == null) {
      _device = ModalRoute.of(context)?.settings.arguments as BluetoothDevice?;
      if (_device != null) _discoverServices();
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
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
        bottom: TabBar(
          controller: _tabController,
          tabs: const [
            Tab(icon: Icon(Icons.settings_input_component), text: 'Services'),
            Tab(icon: Icon(Icons.gamepad), text: 'D-Pad'),
          ],
        ),
      ),
      body: device == null
          ? const Center(child: Text('No device connected'))
          : StreamBuilder<BluetoothConnectionState>(
              stream: device.connectionState,
              builder: (context, snapshot) {
                if (snapshot.data == BluetoothConnectionState.disconnected) {
                  return const Center(child: Text('Disconnected'));
                }
                return TabBarView(
                  controller: _tabController,
                  children: [
                    _ServicesTab(
                      services: _services,
                      discovering: _discovering,
                      onRefresh: _discoverServices,
                      deviceId: device.remoteId.str,
                    ),
                    _DPadTab(device: device, services: _services),
                  ],
                );
              },
            ),
    );
  }
}

// ---------------------------------------------------------------------------
// Services tab
// ---------------------------------------------------------------------------

class _ServicesTab extends StatelessWidget {
  final List<BluetoothService> services;
  final bool discovering;
  final Future<void> Function() onRefresh;
  final String deviceId;

  const _ServicesTab({
    required this.services,
    required this.discovering,
    required this.onRefresh,
    required this.deviceId,
  });

  @override
  Widget build(BuildContext context) {
    if (discovering) {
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
    if (services.isEmpty) {
      return const Center(child: Text('No services found'));
    }
    return RefreshIndicator(
      onRefresh: onRefresh,
      child: ListView.builder(
        padding: const EdgeInsets.only(top: 8, bottom: 80),
        itemCount: services.length,
        itemBuilder: (context, i) => _ServiceTile(
          service: services[i],
          deviceId: deviceId,
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Service tile
// ---------------------------------------------------------------------------

class _ServiceTile extends StatelessWidget {
  final BluetoothService service;
  final String deviceId;

  const _ServiceTile({required this.service, required this.deviceId});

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
          .map((c) => _CharacteristicTile(
                characteristic: c,
                deviceId: deviceId,
              ))
          .toList(),
    );
  }
}

// ---------------------------------------------------------------------------
// Preset model
// ---------------------------------------------------------------------------

class _Preset {
  final String label;
  final List<int> bytes;

  const _Preset({required this.label, required this.bytes});

  Map<String, dynamic> toJson() => {'label': label, 'bytes': bytes};

  factory _Preset.fromJson(Map<String, dynamic> json) => _Preset(
        label: json['label'] as String,
        bytes: List<int>.from(json['bytes'] as List),
      );
}

// ---------------------------------------------------------------------------
// Characteristic tile
// ---------------------------------------------------------------------------

class _CharacteristicTile extends StatefulWidget {
  final BluetoothCharacteristic characteristic;
  final String deviceId;

  const _CharacteristicTile({
    required this.characteristic,
    required this.deviceId,
  });

  @override
  State<_CharacteristicTile> createState() => _CharacteristicTileState();
}

class _CharacteristicTileState extends State<_CharacteristicTile> {
  List<int> _value = [];
  bool _notifying = false;
  bool _reading = false;
  bool _writing = false;
  StreamSubscription<List<int>>? _notifySub;

  static const _presetCount = 3;
  final List<_Preset?> _presets = List.filled(_presetCount, null);
  bool _presetsLoaded = false;

  BluetoothCharacteristic get c => widget.characteristic;

  String _presetKey(int index) =>
      'preset_${widget.deviceId}_${c.uuid.str}_$index';

  @override
  void initState() {
    super.initState();
    _loadPresets();
  }

  Future<void> _loadPresets() async {
    final prefs = await SharedPreferences.getInstance();
    for (int i = 0; i < _presetCount; i++) {
      final raw = prefs.getString(_presetKey(i));
      if (raw != null) {
        try {
          _presets[i] = _Preset.fromJson(jsonDecode(raw) as Map<String, dynamic>);
        } catch (_) {}
      }
    }
    if (mounted) setState(() => _presetsLoaded = true);
  }

  Future<void> _savePreset(int index, _Preset? preset) async {
    final prefs = await SharedPreferences.getInstance();
    if (preset == null) {
      await prefs.remove(_presetKey(index));
    } else {
      await prefs.setString(_presetKey(index), jsonEncode(preset.toJson()));
    }
    if (mounted) setState(() => _presets[index] = preset);
  }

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

  Future<void> _sendPreset(int index) async {
    final preset = _presets[index];
    if (preset == null) {
      await _showPresetEditDialog(index);
      return;
    }
    setState(() => _writing = true);
    try {
      final withoutResponse =
          c.properties.writeWithoutResponse && !c.properties.write;
      await c.write(preset.bytes, withoutResponse: withoutResponse);
      _snack('Sent "${preset.label}": ${_formatHex(preset.bytes)}');
    } catch (e) {
      _snack('Send failed: $e');
    } finally {
      if (mounted) setState(() => _writing = false);
    }
  }

  Future<void> _showPresetEditDialog(int index) async {
    final existing = _presets[index];
    final labelCtrl = TextEditingController(text: existing?.label ?? '');
    final bytesCtrl = TextEditingController(
      text: existing != null ? existing.bytes.join(' ') : '',
    );

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(existing == null ? 'Set Preset ${index + 1}' : 'Edit Preset ${index + 1}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: labelCtrl,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Button label',
                hintText: 'e.g. Motor On',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: bytesCtrl,
              decoration: const InputDecoration(
                labelText: 'Decimal bytes',
                hintText: 'e.g. 1 255 160',
                border: OutlineInputBorder(),
              ),
              keyboardType: TextInputType.number,
            ),
          ],
        ),
        actions: [
          if (existing != null)
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              style: TextButton.styleFrom(foregroundColor: Colors.red),
              child: const Text('Delete'),
            ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final label = labelCtrl.text.trim();
              final bytesText = bytesCtrl.text.trim();
              if (label.isEmpty || bytesText.isEmpty) {
                ScaffoldMessenger.of(ctx).showSnackBar(
                  const SnackBar(content: Text('Label and bytes are required')),
                );
                return;
              }
              try {
                bytesText
                    .split(RegExp(r'[\s,]+'))
                    .where((s) => s.isNotEmpty)
                    .map((s) => int.parse(s))
                    .toList();
              } catch (_) {
                ScaffoldMessenger.of(ctx).showSnackBar(
                  const SnackBar(content: Text('Invalid decimal bytes')),
                );
                return;
              }
              Navigator.pop(ctx, true);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );

    if (saved == null) return;

    if (saved == false) {
      await _savePreset(index, null);
      return;
    }

    final label = labelCtrl.text.trim();
    final bytes = bytesCtrl.text
        .trim()
        .split(RegExp(r'[\s,]+'))
        .where((s) => s.isNotEmpty)
        .map((s) => int.parse(s))
        .toList();

    await _savePreset(index, _Preset(label: label, bytes: bytes));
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
    final isWritable = props.write || props.writeWithoutResponse;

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
              if (propLabels.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Wrap(
                    spacing: 4,
                    runSpacing: 0,
                    children: propLabels
                        .map((l) => Chip(
                              label: Text(l, style: const TextStyle(fontSize: 10)),
                              padding: EdgeInsets.zero,
                              labelPadding: const EdgeInsets.symmetric(horizontal: 6),
                              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              visualDensity: VisualDensity.compact,
                            ))
                        .toList(),
                  ),
                ),
              if (_value.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: SelectableText(
                    _formatValue(_value),
                    style: const TextStyle(
                        fontFamily: 'monospace', fontSize: 12, color: Colors.green),
                  ),
                ),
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
                                padding: const EdgeInsets.symmetric(horizontal: 8)),
                          ),
                  if (isWritable)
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
                                padding: const EdgeInsets.symmetric(horizontal: 8)),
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
                          padding: const EdgeInsets.symmetric(horizontal: 8)),
                    ),
                ],
              ),
              if (isWritable && _presetsLoaded) ...[
                const Divider(height: 8, thickness: 0.5),
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    children: List.generate(_presetCount, (i) {
                      final preset = _presets[i];
                      return Expanded(
                        child: Padding(
                          padding: EdgeInsets.only(
                            left: i == 0 ? 0 : 4,
                            right: i == _presetCount - 1 ? 4 : 0,
                          ),
                          child: _PresetButton(
                            preset: preset,
                            index: i,
                            onTap: () => _sendPreset(i),
                            onLongPress: () => _showPresetEditDialog(i),
                          ),
                        ),
                      );
                    }),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Preset button widget
// ---------------------------------------------------------------------------

class _PresetButton extends StatelessWidget {
  final _Preset? preset;
  final int index;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  const _PresetButton({
    required this.preset,
    required this.index,
    required this.onTap,
    required this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final isSet = preset != null;
    final colorScheme = Theme.of(context).colorScheme;

    return GestureDetector(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Container(
        height: 36,
        decoration: BoxDecoration(
          color: isSet ? colorScheme.primaryContainer : Colors.transparent,
          border: Border.all(
            color: isSet
                ? colorScheme.primary.withValues(alpha: 0.5)
                : colorScheme.outline.withValues(alpha: 0.4),
            width: 1,
            strokeAlign: BorderSide.strokeAlignInside,
          ),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Center(
          child: Text(
            isSet ? preset!.label : '+ P${index + 1}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              fontWeight: isSet ? FontWeight.w600 : FontWeight.normal,
              color: isSet ? colorScheme.onPrimaryContainer : colorScheme.outline,
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// D-Pad tab
// ---------------------------------------------------------------------------

typedef _CharEntry = ({String serviceUuid, String charUuid, String displayName});

class _DPadConfig {
  final String label;
  final String serviceUuid;
  final String characteristicUuid;
  final List<int> bytes;

  const _DPadConfig({
    required this.label,
    required this.serviceUuid,
    required this.characteristicUuid,
    required this.bytes,
  });

  Map<String, dynamic> toJson() => {
        'label': label,
        'serviceUuid': serviceUuid,
        'characteristicUuid': characteristicUuid,
        'bytes': bytes,
      };

  factory _DPadConfig.fromJson(Map<String, dynamic> json) => _DPadConfig(
        label: json['label'] as String,
        serviceUuid: json['serviceUuid'] as String,
        characteristicUuid: json['characteristicUuid'] as String,
        bytes: List<int>.from(json['bytes'] as List),
      );
}

class _DPadTab extends StatefulWidget {
  final BluetoothDevice device;
  final List<BluetoothService> services;

  const _DPadTab({required this.device, required this.services});

  @override
  State<_DPadTab> createState() => _DPadTabState();
}

class _DPadTabState extends State<_DPadTab> {
  static const _buttonKeys = ['up', 'left', 'center', 'right', 'down'];
  final Map<String, _DPadConfig?> _configs = {};
  bool _loaded = false;
  bool _sending = false;

  String _prefKey(String btn) => 'dpad_${widget.device.remoteId.str}_$btn';

  @override
  void initState() {
    super.initState();
    _loadConfigs();
  }

  Future<void> _loadConfigs() async {
    final prefs = await SharedPreferences.getInstance();
    for (final key in _buttonKeys) {
      final raw = prefs.getString(_prefKey(key));
      if (raw != null) {
        try {
          _configs[key] =
              _DPadConfig.fromJson(jsonDecode(raw) as Map<String, dynamic>);
        } catch (_) {}
      }
    }
    if (mounted) setState(() => _loaded = true);
  }

  Future<void> _saveConfig(String btn, _DPadConfig? config) async {
    final prefs = await SharedPreferences.getInstance();
    if (config == null) {
      await prefs.remove(_prefKey(btn));
    } else {
      await prefs.setString(_prefKey(btn), jsonEncode(config.toJson()));
    }
    if (mounted) setState(() => _configs[btn] = config);
  }

  List<_CharEntry> get _writableChars {
    final list = <_CharEntry>[];
    for (final svc in widget.services) {
      for (final c in svc.characteristics) {
        if (c.properties.write || c.properties.writeWithoutResponse) {
          final charName = _gattCharacteristicName(c.uuid.str);
          final svcName = _gattServiceName(svc.uuid.str);
          final svcShort = svc.uuid.str.length > 8
              ? '${svc.uuid.str.substring(0, 8)}…'
              : svc.uuid.str;
          list.add((
            serviceUuid: svc.uuid.str,
            charUuid: c.uuid.str,
            displayName: '${charName ?? c.uuid.str} · ${svcName ?? svcShort}',
          ));
        }
      }
    }
    return list;
  }

  Future<void> _send(String btn) async {
    if (_sending) return;
    final config = _configs[btn];
    if (config == null) {
      await _editConfig(btn);
      return;
    }

    BluetoothCharacteristic? char;
    outer:
    for (final svc in widget.services) {
      if (svc.uuid.str == config.serviceUuid) {
        for (final c in svc.characteristics) {
          if (c.uuid.str == config.characteristicUuid) {
            char = c;
            break outer;
          }
        }
      }
    }

    if (char == null) {
      _snack('Characteristic not found — reconfigure the button.');
      return;
    }

    setState(() => _sending = true);
    try {
      final withoutResponse =
          char.properties.writeWithoutResponse && !char.properties.write;
      await char.write(config.bytes, withoutResponse: withoutResponse);
      _snack('Sent "${config.label}"');
    } catch (e) {
      _snack('Send failed: $e');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _editConfig(String btn) async {
    final chars = _writableChars;
    if (chars.isEmpty) {
      _snack('No writable characteristics — discover services first.');
      return;
    }

    final existing = _configs[btn];
    final labelCtrl =
        TextEditingController(text: existing?.label ?? _defaultLabel(btn));
    final bytesCtrl = TextEditingController(
      text: existing != null ? existing.bytes.join(' ') : '',
    );

    var selected = chars.first;
    if (existing != null) {
      final found = chars
          .where((e) =>
              e.serviceUuid == existing.serviceUuid &&
              e.charUuid == existing.characteristicUuid)
          .firstOrNull;
      if (found != null) selected = found;
    }

    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          title: Text('Configure ${_defaultLabel(btn)} Button'),
          content: SizedBox(
            width: double.maxFinite,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: labelCtrl,
                  autofocus: true,
                  decoration: const InputDecoration(
                    labelText: 'Button label',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                InputDecorator(
                  decoration: const InputDecoration(
                    labelText: 'Characteristic',
                    border: OutlineInputBorder(),
                    contentPadding:
                        EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  ),
                  child: DropdownButton<_CharEntry>(
                    value: selected,
                    isExpanded: true,
                    underline: const SizedBox(),
                    isDense: true,
                    items: chars
                        .map((e) => DropdownMenuItem(
                              value: e,
                              child: Text(
                                e.displayName,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 13),
                              ),
                            ))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setDlgState(() => selected = v);
                    },
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: bytesCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Decimal bytes (e.g. 1 255 160)',
                    hintText: '1 255 160',
                    border: OutlineInputBorder(),
                  ),
                  keyboardType: const TextInputType.numberWithOptions(decimal: false),
                ),
              ],
            ),
          ),
          actions: [
            if (existing != null)
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                style: TextButton.styleFrom(foregroundColor: Colors.red),
                child: const Text('Clear'),
              ),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final label = labelCtrl.text.trim();
                final bytesText = bytesCtrl.text.trim();
                if (label.isEmpty || bytesText.isEmpty) {
                  ScaffoldMessenger.of(ctx).showSnackBar(
                    const SnackBar(content: Text('Label and bytes are required')),
                  );
                  return;
                }
                try {
                  bytesText
                      .split(RegExp(r'[\s,]+'))
                      .where((s) => s.isNotEmpty)
                      .map((s) => int.parse(s))
                      .toList();
                } catch (_) {
                  ScaffoldMessenger.of(ctx).showSnackBar(
                    const SnackBar(content: Text('Invalid decimal bytes')),
                  );
                  return;
                }
                Navigator.pop(ctx, true);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );

    if (result == null) return;
    if (result == false) {
      await _saveConfig(btn, null);
      return;
    }

    final label = labelCtrl.text.trim();
    final bytes = bytesCtrl.text
        .trim()
        .split(RegExp(r'[\s,]+'))
        .where((s) => s.isNotEmpty)
        .map((s) => int.parse(s))
        .toList();

    await _saveConfig(
      btn,
      _DPadConfig(
        label: label,
        serviceUuid: selected.serviceUuid,
        characteristicUuid: selected.charUuid,
        bytes: bytes,
      ),
    );
  }

  String _defaultLabel(String btn) => switch (btn) {
        'up' => 'Up',
        'down' => 'Down',
        'left' => 'Left',
        'right' => 'Right',
        'center' => 'OK',
        _ => btn,
      };

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), duration: const Duration(seconds: 2)),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) return const Center(child: CircularProgressIndicator());

    Widget btn(String key, IconData icon, {bool isCenter = false}) =>
        _DPadButton(
          config: _configs[key],
          icon: icon,
          defaultLabel: _defaultLabel(key),
          isCenter: isCenter,
          size: isCenter ? 82.0 : 72.0,
          sending: _sending,
          onTap: () => _send(key),
          onLongPress: () => _editConfig(key),
        );

    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          btn('up', Icons.keyboard_arrow_up),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              btn('left', Icons.keyboard_arrow_left),
              btn('center', Icons.circle, isCenter: true),
              btn('right', Icons.keyboard_arrow_right),
            ],
          ),
          btn('down', Icons.keyboard_arrow_down),
          const SizedBox(height: 28),
          Text(
            'Tap to send  ·  Long-press to configure',
            style: Theme.of(context)
                .textTheme
                .bodySmall
                ?.copyWith(color: Colors.grey),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// D-Pad button widget
// ---------------------------------------------------------------------------

class _DPadButton extends StatelessWidget {
  final _DPadConfig? config;
  final IconData icon;
  final String defaultLabel;
  final bool isCenter;
  final double size;
  final bool sending;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  const _DPadButton({
    required this.config,
    required this.icon,
    required this.defaultLabel,
    required this.size,
    required this.sending,
    required this.onTap,
    required this.onLongPress,
    this.isCenter = false,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isConfigured = config != null;

    final Color bg;
    final Color fg;
    final Color border;

    if (isCenter && isConfigured) {
      bg = colorScheme.primary;
      fg = colorScheme.onPrimary;
      border = colorScheme.primary;
    } else if (isConfigured) {
      bg = colorScheme.primaryContainer;
      fg = colorScheme.onPrimaryContainer;
      border = colorScheme.primary.withValues(alpha: 0.55);
    } else {
      bg = colorScheme.surfaceContainerHighest;
      fg = colorScheme.onSurfaceVariant;
      border = colorScheme.outline.withValues(alpha: 0.45);
    }

    return GestureDetector(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Container(
        width: size,
        height: size,
        margin: const EdgeInsets.all(5),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(isCenter ? size / 2 : 14),
          border: Border.all(color: border, width: 1.5),
          boxShadow: isConfigured
              ? [
                  BoxShadow(
                    color: colorScheme.primary.withValues(alpha: 0.18),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  ),
                ]
              : null,
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: isCenter ? 30 : 28, color: fg),
            if (isConfigured) ...[
              const SizedBox(height: 3),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Text(
                  config!.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w700,
                    color: fg,
                    letterSpacing: 0.2,
                  ),
                ),
              ),
            ],
          ],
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
  final clean = uuid.toLowerCase().replaceAll('-', '');
  if (clean.length == 32 &&
      clean.startsWith('0000') &&
      clean.endsWith('00001000800000805f9b34fb')) {
    return clean.substring(4, 8);
  }
  return uuid.toLowerCase();
}
