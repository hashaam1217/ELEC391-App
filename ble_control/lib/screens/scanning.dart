import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:permission_handler/permission_handler.dart';

class BluetoothScreen extends StatefulWidget {
  @override
  _BluetoothScreenState createState() => _BluetoothScreenState();
}

class _BluetoothScreenState extends State<BluetoothScreen> {
  @override
  void initState() {
    super.initState();
    _initBluetooth();
  }

  Future<void> _initBluetooth() async {
    await [Permission.bluetoothScan, Permission.bluetoothConnect].request();
    FlutterBluePlus.adapterState.listen((state) {
      if (state == BluetoothAdapterState.on && !FlutterBluePlus.isScanningNow) {
        FlutterBluePlus.startScan(timeout: const Duration(seconds: 15));
      }
    });
  }

  Future<void> _startScan() async {
    final statuses = await [Permission.bluetoothScan, Permission.bluetoothConnect].request();
    if (statuses.values.every((s) => s.isGranted)) {
      FlutterBluePlus.startScan(timeout: const Duration(seconds: 15));
    }
  }

  @override
  void dispose() {
    FlutterBluePlus.stopScan();
    super.dispose();
  }

  Future<void> _connectToDevice(BluetoothDevice device) async {
    await FlutterBluePlus.stopScan();
    try {
      await device.connect(timeout: const Duration(seconds: 10));
    } catch (_) {}
    if (mounted) Navigator.pushNamed(context, '/Control', arguments: device);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Bluetooth Scanning')),
      body: StreamBuilder<BluetoothAdapterState>(
        stream: FlutterBluePlus.adapterState,
        builder: (context, adapterSnapshot) {
          final state = adapterSnapshot.data ?? BluetoothAdapterState.unknown;

          if (state == BluetoothAdapterState.unauthorized) {
            return const _StatusMessage(
              icon: Icons.bluetooth_disabled,
              message: 'Bluetooth access was denied.\nPlease enable it in Settings > Privacy & Security > Bluetooth.',
              color: Colors.red,
            );
          }

          if (state == BluetoothAdapterState.off) {
            return const _StatusMessage(
              icon: Icons.bluetooth_disabled,
              message: 'Bluetooth is turned off.\nPlease enable Bluetooth to scan for devices.',
              color: Colors.orange,
            );
          }

          if (state == BluetoothAdapterState.unavailable) {
            return const _StatusMessage(
              icon: Icons.bluetooth_disabled,
              message: 'Bluetooth is not available on this device.',
              color: Colors.grey,
            );
          }

          if (state == BluetoothAdapterState.on) {
            return StreamBuilder<List<ScanResult>>(
              stream: FlutterBluePlus.scanResults,
              initialData: const [],
              builder: (context, snapshot) {
                final results = List<ScanResult>.from(snapshot.data ?? [])
                  ..sort((a, b) {
                    final aHasName = a.device.platformName.isNotEmpty || a.advertisementData.advName.isNotEmpty;
                    final bHasName = b.device.platformName.isNotEmpty || b.advertisementData.advName.isNotEmpty;
                    if (aHasName == bHasName) return 0;
                    return aHasName ? -1 : 1;
                  });
                return Column(
                  children: [
                    StreamBuilder<bool>(
                      stream: FlutterBluePlus.isScanning,
                      initialData: false,
                      builder: (context, scanSnapshot) => LinearProgressIndicator(
                        value: (scanSnapshot.data ?? false) ? null : 0,
                        backgroundColor: Colors.grey[200],
                      ),
                    ),
                    Expanded(
                      child: results.isEmpty
                          ? const Center(child: Text('No devices found yet...'))
                          : ListView.builder(
                              itemCount: results.length,
                              itemBuilder: (context, index) {
                                final r = results[index];
                                final name = r.device.platformName.isNotEmpty
                                    ? r.device.platformName
                                    : r.advertisementData.advName.isNotEmpty
                                        ? r.advertisementData.advName
                                        : 'Unknown Device';
                                return ListTile(
                                  leading: const Icon(Icons.bluetooth),
                                  title: Text(name),
                                  subtitle: Text(r.device.remoteId.str),
                                  trailing: Text('${r.rssi} dBm'),
                                  onTap: () => _connectToDevice(r.device),
                                );
                              },
                            ),
                    ),
                  ],
                );
              },
            );
          }

          return const Center(child: CircularProgressIndicator());
        },
      ),
      floatingActionButton: StreamBuilder<bool>(
        stream: FlutterBluePlus.isScanning,
        initialData: false,
        builder: (context, snapshot) {
          final isScanning = snapshot.data ?? false;
          return FloatingActionButton(
            onPressed: isScanning
                ? () => FlutterBluePlus.stopScan()
                : _startScan,
            child: Icon(isScanning ? Icons.stop : Icons.search),
          );
        },
      ),
    );
  }
}

class _StatusMessage extends StatelessWidget {
  final IconData icon;
  final String message;
  final Color color;

  const _StatusMessage({
    required this.icon,
    required this.message,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 64, color: color),
            const SizedBox(height: 16),
            Text(
              message,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyLarge,
            ),
          ],
        ),
      ),
    );
  }
}
