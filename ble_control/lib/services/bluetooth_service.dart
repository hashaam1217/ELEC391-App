import 'package:flutter_blue_plus/flutter_blue_plus.dart';

class BluetoothService {

  // Scanning
  void startScan() {
    FlutterBluePlus.startScan(timeout: const Duration(seconds: 5)); // TIMEOUT
  }

  void stopScan() {
    FlutterBluePlus.stopScan();
  }

  // Streams your screen can listen to
  Stream<List<ScanResult>> get scanResults => FlutterBluePlus.scanResults;
  Stream<bool> get isScanning => FlutterBluePlus.isScanning;

  // Adapter state — check if bluetooth is on
  void listenToAdapterState() {
    FlutterBluePlus.adapterState.listen((state) {
      if (state == BluetoothAdapterState.on) {
        startScan();
      }
    });
  }

  // Connection
  Future<void> connect(BluetoothDevice device) async {
    await device.connect(timeout: const Duration(seconds: 10));
  }

  Future<void> disconnect(BluetoothDevice device) async {
    await device.disconnect();
  }

  // Reading/writing data
  Future<List<int>> readCharacteristic(BluetoothCharacteristic c) async {
    return await c.read();
  }

  Future<void> writeCharacteristic(BluetoothCharacteristic c, List<int> data) async {
    await c.write(data);
  }
}