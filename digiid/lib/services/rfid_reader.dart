enum RfidConnectionState { connected, unavailable, networkError, error }

enum RfidScanState {
  idle,
  waiting,
  detected,
  timedOut,
  cancelled,
  unavailable,
  networkError,
  error,
  invalidUid,
}

class RfidConnectionStatus {
  const RfidConnectionStatus(this.state, {this.message});

  final RfidConnectionState state;
  final String? message;

  bool get connected => state == RfidConnectionState.connected;
}

class RfidScanResult {
  const RfidScanResult({
    required this.state,
    this.cardReference,
    this.cardUid,
    this.eventId,
    this.deviceTimestamp,
    this.isSimulated = false,
    this.message,
  });

  final RfidScanState state;
  final String? cardReference;
  final String? cardUid;
  final String? eventId;
  final String? deviceTimestamp;
  final bool isSimulated;
  final String? message;

  bool get canRetrieveIdentity =>
      state == RfidScanState.detected &&
      !isSimulated &&
      cardReference != null &&
      RfidSafety.isValidReference(cardReference!) &&
      !RfidSafety.isSyntheticReference(cardReference!);
}

abstract interface class RfidReader {
  Future<void> initialize();

  Future<RfidConnectionStatus> checkConnection();

  Future<void> startScan({
    Duration timeout = const Duration(seconds: 30),
  });

  Future<RfidScanResult> cancelScan();

  Future<RfidScanResult> getScanResult();
}

class RfidSafety {
  static final RegExp _referencePattern = RegExp(
    r'^RF-(?:[A-F0-9]{8}|[A-F0-9]{14}|[A-F0-9]{20})$',
  );
  static final RegExp _syntheticPattern = RegExp(r'^SYNTHETIC-', caseSensitive: false);

  static bool isValidReference(String reference) =>
      _referencePattern.hasMatch(reference.trim().toUpperCase());

  static bool isSyntheticReference(String reference) =>
      _syntheticPattern.hasMatch(reference.trim());

  static String? normalizeUid(String? rawUid) {
    final value = rawUid?.trim();
    if (value == null || value.isEmpty) return null;

    List<String> bytes;
    if (value.contains(':') || value.contains(' ')) {
      if (value.contains(':') && value.contains(' ')) return null;
      final separator = value.contains(':') ? ':' : ' ';
      bytes = value.split(separator);
      if (bytes.any((part) => !RegExp(r'^[A-Fa-f0-9]{2}$').hasMatch(part))) {
        return null;
      }
    } else {
      if (!RegExp(r'^(?:[A-Fa-f0-9]{8}|[A-Fa-f0-9]{14}|[A-Fa-f0-9]{20})$')
          .hasMatch(value)) {
        return null;
      }
      bytes = [
        for (var index = 0; index < value.length; index += 2)
          value.substring(index, index + 2),
      ];
    }

    if (bytes.length != 4 && bytes.length != 7 && bytes.length != 10) {
      return null;
    }
    return bytes.map((part) => part.toUpperCase()).join(':');
  }

  static String? referenceFromRawUid(String? rawUid) {
    final uid = normalizeUid(rawUid);
    return uid == null ? null : 'RF-${uid.replaceAll(':', '')}';
  }
}
