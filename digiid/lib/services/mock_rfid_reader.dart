import 'rfid_reader.dart';

class MockRfidReader implements RfidReader {
  MockRfidReader({
    this.syntheticReference = 'SYNTHETIC-RFID-0001',
  });

  final String syntheticReference;
  bool _initialized = false;
  bool _cancelled = false;
  bool _scanStarted = false;

  @override
  Future<void> initialize() async {
    _initialized = true;
  }

  @override
  Future<RfidConnectionStatus> checkConnection() async {
    if (!_initialized) {
      return const RfidConnectionStatus(
        RfidConnectionState.error,
        message: 'Initialize the simulated reader first.',
      );
    }
    return const RfidConnectionStatus(RfidConnectionState.connected);
  }

  @override
  Future<void> startScan({Duration timeout = const Duration(seconds: 30)}) async {
    if (!_initialized) await initialize();
    _cancelled = false;
    _scanStarted = true;
  }

  @override
  Future<RfidScanResult> cancelScan() async {
    _cancelled = true;
    return const RfidScanResult(
      state: RfidScanState.cancelled,
      isSimulated: true,
      message: 'Simulated scan cancelled.',
    );
  }

  @override
  Future<RfidScanResult> getScanResult() async {
    if (!_scanStarted) {
      return const RfidScanResult(
        state: RfidScanState.idle,
        isSimulated: true,
        message: 'No simulated scan has been started.',
      );
    }
    if (_cancelled) {
      return const RfidScanResult(
        state: RfidScanState.cancelled,
        isSimulated: true,
        message: 'Simulated scan cancelled.',
      );
    }
    return RfidScanResult(
      state: RfidScanState.detected,
      cardReference: syntheticReference,
      isSimulated: true,
      message: 'Simulation only. This synthetic reference never accesses identity data.',
    );
  }
}
