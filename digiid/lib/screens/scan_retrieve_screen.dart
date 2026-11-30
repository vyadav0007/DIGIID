import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:file_picker/file_picker.dart';
import 'package:digiid/constants/theme.dart';
import 'package:digiid/services/api_service.dart';
import 'package:digiid/services/local_storage_service.dart';
import 'package:digiid/screens/document_viewer_screen.dart';
import 'package:digiid/services/esp32_service.dart';
import 'package:digiid/services/esp32_rfid_reader.dart';
import 'package:digiid/models/vault_models.dart';
import 'package:digiid/services/mock_rfid_reader.dart';
import 'package:digiid/services/rfid_reader.dart';
import 'package:digiid/services/rfid_reader_factory.dart';

class ScanRetrieveScreen extends StatefulWidget {
  const ScanRetrieveScreen({super.key});

  @override
  State<ScanRetrieveScreen> createState() => _ScanRetrieveScreenState();
}

class _ScanRetrieveScreenState extends State<ScanRetrieveScreen> {
  final ApiService _api = ApiService();
  final LocalStorageService _localStorage = LocalStorageService();
  static const FlutterSecureStorage _secureStorage = FlutterSecureStorage();
  RfidReader? _reader;
  final TextEditingController _cardRefController = TextEditingController();

  bool _isScanning = false;
  bool _readerConnected = false;
  bool? _readerWifiConnected;
  bool? _readerHardwareReady;
  bool _waitingForCard = false;
  String? _readerMessage;
  ScanResultModel? _scanResult;
  String? _errorMessage;
  String? _simulationReference;
  String? _readerConfigurationError;
  String? _scanSessionId;

  List<LocalFileItem> _localSavedFiles = [];
  PlatformFile? _selectedLocalPhoneFile;

  @override
  void initState() {
    super.initState();
    _initializeReader();
    _loadLocalFiles();
  }

  Future<void> _initializeReader() async {
    try {
      final savedUrl = await _secureStorage.read(key: 'rfidReaderUrl');
      final savedToken = await _secureStorage.read(key: 'rfidReaderToken');
      final savedPin = await _secureStorage.read(key: 'rfidReaderCertificatePin');
      final reader = savedUrl != null &&
              savedToken != null &&
              savedPin != null &&
              savedUrl.isNotEmpty &&
              savedToken.isNotEmpty
          ? RfidReaderFactory.create(
              readerMode: 'esp32',
              readerBaseUrl: savedUrl,
              token: savedToken,
              certificatePin: savedPin,
              production: kReleaseMode,
            )
          : kReleaseMode
          ? null
          : RfidReaderFactory.create();
      if (reader == null) {
        if (mounted) {
          setState(() {
            _readerConfigurationError = 'Connect and pair an ESP32 reader to begin.';
            _readerMessage = 'Reader not paired.';
          });
        }
        return;
      }
      await reader.initialize();
      if (!mounted) return;
      setState(() {
        _reader = reader;
        _readerConfigurationError = null;
        _readerMessage = reader is Esp32RfidReader
            ? 'ESP32 hardware reader configured.'
            : 'Simulation mode: synthetic RFID references only.';
      });
      if (reader is Esp32RfidReader) await _updateReaderHealth(reader);
    } catch (error) {
      if (mounted) {
        setState(() {
          _readerConfigurationError = error.toString();
          _errorMessage = 'RFID reader configuration error: $error';
          _readerMessage = 'RFID reader configuration error.';
        });
      }
    }
  }

  Future<void> _pairReader(
    String address,
    String pairingCode,
    String certificatePin,
  ) async {
    final service = Esp32Service(certificatePin: certificatePin);
    try {
      final token = await service.pairReader(
        baseUrl: address,
        pairingCode: pairingCode.trim(),
      );
      final reader = RfidReaderFactory.create(
        readerMode: 'esp32',
        readerBaseUrl: address,
        token: token,
        certificatePin: certificatePin,
        production: kReleaseMode,
        esp32Service: service,
      );
      await reader.initialize();
      final health = await service.getHealth(address, token);
      if (!health.available) throw ReaderException('ESP32 Wi-Fi, reader, or pairing is not ready.');
      await _secureStorage.write(key: 'rfidReaderUrl', value: address.trim());
      await _secureStorage.write(key: 'rfidReaderToken', value: token);
      await _secureStorage.write(
        key: 'rfidReaderCertificatePin',
        value: certificatePin.trim(),
      );
      if (!mounted) return;
      final previousReader = _reader;
      if (previousReader is Esp32RfidReader) previousReader.service.dispose();
      setState(() {
        _reader = reader;
        _readerConnected = true;
        _readerWifiConnected = health.wifiConnected;
        _readerHardwareReady = health.readerReady;
        _readerConfigurationError = null;
        _readerMessage = 'ESP32 paired and connected on the local network.';
      });
    } catch (error) {
      service.dispose();
      rethrow;
    }
  }

  Future<void> _disconnectReader() async {
    final reader = _reader;
    if (reader is Esp32RfidReader) reader.service.dispose();
    await _secureStorage.delete(key: 'rfidReaderToken');
    await _secureStorage.delete(key: 'rfidReaderUrl');
    await _secureStorage.delete(key: 'rfidReaderCertificatePin');
    if (!mounted) return;
    setState(() {
      _reader = kReleaseMode ? null : MockRfidReader();
      _readerConnected = false;
      _readerWifiConnected = false;
      _readerHardwareReady = false;
      _readerConfigurationError = 'Connect and pair an ESP32 reader to begin.';
      _readerMessage = 'Reader disconnected.';
    });
  }

  Future<void> _retryReaderConnection() async {
    final reader = _reader;
    if (reader == null) {
      _showReaderSettings();
      return;
    }
    if (reader is Esp32RfidReader) {
      await _updateReaderHealth(reader);
    } else {
      final result = await reader.checkConnection();
      if (!mounted) return;
      setState(() {
        _readerConnected = result.connected;
        _readerMessage = result.connected
            ? 'ESP32 reader is connected and ready.'
            : result.message ?? 'ESP32 reader is unavailable.';
      });
    }
  }

  Future<void> _updateReaderHealth(Esp32RfidReader reader) async {
    try {
      final health = await reader.service.getHealth(
        reader.baseUrl,
        reader.readerToken,
      );
      if (!mounted) return;
      setState(() {
        _readerWifiConnected = health.wifiConnected;
        _readerHardwareReady = health.readerReady;
        _readerConnected = health.available;
        _readerMessage = health.available
            ? 'ESP32 is paired and ready.'
            : 'Wi-Fi: ${health.wifiConnected ? 'connected' : 'offline'}; reader: ${health.readerReady ? 'ready' : 'unavailable'}; pairing: ${health.paired ? 'paired' : 'required'}.';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _readerConnected = false;
        _readerWifiConnected = false;
        _readerHardwareReady = false;
        _readerMessage = 'ESP32 health check failed: $error';
      });
    }
  }

  Future<void> _loadLocalFiles() async {
    try {
      final files = await _localStorage.getLocalVaultFiles();
      if (mounted) setState(() => _localSavedFiles = files);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not load local documents: $e')),
        );
      }
    }
  }

  Future<void> _executeCardScan(String reference) async {
    final normalizedReference = reference.trim();
    if (RfidSafety.isSyntheticReference(normalizedReference)) {
      setState(() {
        _simulationReference = normalizedReference;
        _scanResult = null;
        _isScanning = false;
        _errorMessage = null;
        _readerMessage =
            'Simulation only. No authenticated identity retrieval was performed.';
      });
      return;
    }
    if (!RfidSafety.isValidReference(normalizedReference)) {
      setState(() {
        _scanResult = null;
        _isScanning = false;
        _errorMessage = 'Invalid RFID card reference.';
      });
      return;
    }
    setState(() {
      _isScanning = true;
      _errorMessage = null;
      _simulationReference = null;
      _scanResult = null;
    });

    try {
      final result = await _api.scanCardReference(
        cardReference: normalizedReference,
      );
      if (!mounted) return;
      setState(() {
        if (result.status == 'ACTIVE' || result.status == 'APPROVAL_REQUIRED') {
          _scanResult = result;
        } else {
          _errorMessage = result.message ?? 'Card status: ${result.status}';
        }
        _isScanning = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = e.toString().replaceAll('Exception:', '').trim();
        _isScanning = false;
      });
    }
  }

  Future<void> _executePhysicalCardScan(RfidScanResult result) async {
    final uid = result.cardUid;
    final eventId = result.eventId;
    final sessionId = _scanSessionId;
    if (uid == null ||
        eventId == null ||
        result.deviceTimestamp == null ||
        sessionId == null) {
      setState(() {
        _errorMessage = 'Reader event is missing its UID, event ID, timestamp, or AWS scan session.';
      });
      return;
    }
    setState(() {
      _isScanning = true;
      _errorMessage = null;
      _scanResult = null;
      _cardRefController.text = RfidSafety.referenceFromRawUid(uid) ?? '';
      _readerMessage = 'Checking card status and permissions with AWS...';
    });

    var awsProcessed = false;
    try {
      final response = await _api.scanCardUid(
        uid: uid,
        eventId: eventId,
        sessionId: sessionId,
      );
      awsProcessed = true;
      if (!mounted) return;
      setState(() {
        if (response.status == 'ACTIVE' || response.status == 'APPROVAL_REQUIRED') {
          _scanResult = response;
          _readerMessage = 'UID $uid • Event $eventId • Scanned ${result.deviceTimestamp ?? 'time unavailable'} • Verified by AWS.';
        } else if (response.status == 'VERIFIED') {
          _readerMessage = 'Physical card verified. Activate it in card management.';
        } else if (response.status == 'DUPLICATE_EVENT') {
          _errorMessage = 'This scan event was already processed.';
        } else {
          _errorMessage = response.message ?? 'Card status: ${response.status}';
        }
        _isScanning = false;
      });
      if (_reader is Esp32RfidReader) {
        try {
          await (_reader as Esp32RfidReader).service.acknowledgeEvent(
            baseUrl: (_reader as Esp32RfidReader).baseUrl,
            readerToken: (_reader as Esp32RfidReader).readerToken,
            eventId: eventId,
          );
        } catch (error) {
          if (mounted) {
            setState(() {
              _errorMessage = 'AWS processed the scan, but the ESP32 event acknowledgement failed: $error';
            });
          }
        }
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _errorMessage = awsProcessed
            ? 'The ESP32 event was not acknowledged: $error'
            : 'AWS scan verification failed; the reader event was not acknowledged: $error';
        _isScanning = false;
      });
    } finally {
      _scanSessionId = null;
    }
  }

  Future<void> _startReaderScan() async {
    final reader = _reader;
    if (reader == null) {
      setState(() {
        _errorMessage =
            _readerConfigurationError ?? 'RFID reader is not configured.';
      });
      return;
    }
    setState(() {
      _readerMessage = null;
      _scanResult = null;
      _simulationReference = null;
      _errorMessage = null;
      _waitingForCard = true;
    });
    try {
      _scanSessionId = await _api.createScanSession();
      final connection = await reader.checkConnection();
      if (!mounted) return;
      setState(() {
        _readerConnected = connection.connected;
        if (!connection.connected) {
          _waitingForCard = false;
          _errorMessage = connection.message ?? 'RFID reader is unavailable.';
        }
      });
      if (!connection.connected) {
        return;
      }
      await reader.startScan();
      if (!mounted) return;
      setState(() => _readerMessage = 'Present a card to the reader.');
      await _waitForReaderResult();
    } on ReaderException catch (e) {
      if (mounted) {
        setState(() {
          _waitingForCard = false;
          _errorMessage = e.message;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _waitingForCard = false;
          _errorMessage = e.toString();
        });
      }
    }
  }

  Future<void> _waitForReaderResult() async {
    final reader = _reader;
    if (reader == null) return;
    for (var attempt = 0; attempt < 36 && _waitingForCard; attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 850));
      final result = await reader.getScanResult();
      if (!mounted) return;
      if (result.state == RfidScanState.waiting) continue;
      await _handleReaderResult(result);
      return;
    }
    if (mounted && _waitingForCard) {
      await _handleReaderResult(
        const RfidScanResult(
          state: RfidScanState.timedOut,
          message: 'RFID scan timed out.',
        ),
      );
    }
  }

  Future<void> _handleReaderResult(RfidScanResult result) async {
    if (!mounted) return;
    setState(() {
      _waitingForCard = false;
      _readerMessage = result.message;
    });
    if (result.isSimulated ||
        (result.cardReference != null &&
            RfidSafety.isSyntheticReference(result.cardReference!))) {
      final reference = result.cardReference;
      if (reference != null) _cardRefController.text = reference;
      setState(() {
        _simulationReference = reference ?? 'SYNTHETIC-RFID-UNAVAILABLE';
        _scanResult = null;
        _errorMessage = null;
        _readerMessage =
            'Simulation only. No authenticated identity retrieval was performed.';
      });
      return;
    }
    if (result.canRetrieveIdentity) {
      if (result.cardUid != null &&
          result.eventId != null &&
          result.deviceTimestamp != null) {
        await _executePhysicalCardScan(result);
      } else {
        setState(() {
          _errorMessage = 'The reader did not provide a UID, event ID, or timestamp. Update and pair the ESP32 firmware before scanning.';
        });
      }
      return;
    }

    final message =
        result.message ??
        switch (result.state) {
          RfidScanState.timedOut =>
            'No card was detected before the scan timed out.',
          RfidScanState.cancelled => 'RFID scan cancelled.',
          RfidScanState.unavailable => 'RFID reader is unavailable.',
          RfidScanState.networkError => 'RFID reader network error.',
          RfidScanState.invalidUid => 'Reader returned an invalid card UID.',
          RfidScanState.error => 'RFID reader reported an error.',
          _ => 'RFID scan did not return a valid card reference.',
        };
    setState(() {
      _errorMessage = result.state == RfidScanState.cancelled ? null : message;
      if (result.state == RfidScanState.cancelled) {
        _readerMessage = 'RFID scan cancelled.';
      }
    });
  }

  Future<void> _cancelReaderScan() async {
    final reader = _reader;
    if (reader == null) return;
    try {
      final result = await reader.cancelScan();
      if (mounted) await _handleReaderResult(result);
    } catch (e) {
      if (mounted) {
        setState(
          () => _errorMessage = 'Could not cancel the reader session: $e',
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _waitingForCard = false;
          _readerMessage ??= 'RFID scan cancelled.';
        });
      }
    }
  }

  void _showReaderSettings() {
    final addressController = TextEditingController(
      text: _reader is Esp32RfidReader
          ? (_reader as Esp32RfidReader).baseUrl
          : '',
    );
    final pairingCodeController = TextEditingController();
    final certificatePinController = TextEditingController();
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Connect to ESP32 reader'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: addressController,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: 'Reader address',
                hintText: 'https://192.168.43.25',
              ),
            ),
            TextField(
              controller: certificatePinController,
              decoration: const InputDecoration(
                labelText: 'SHA-256 certificate fingerprint',
                hintText: '64 hexadecimal characters',
              ),
            ),
            TextField(
              controller: pairingCodeController,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'Reader pairing code'),
            ),
            const SizedBox(height: 8),
            Text(
              'Wi-Fi: ${_readerWifiConnected == true ? 'connected' : 'offline/unknown'}\nReader: ${_readerHardwareReady == true ? 'ready' : 'unavailable/unknown'}\n${_readerConnected ? 'Paired and connected.' : 'Verify the SHA-256 fingerprint in the ESP32 serial monitor before pairing.'}',
              style: Theme.of(ctx).textTheme.bodySmall,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: _reader is Esp32RfidReader ? _disconnectReader : null,
            child: const Text('Disconnect'),
          ),
          TextButton(
            onPressed: _retryReaderConnection,
            child: const Text('Retry'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
          FilledButton(
            onPressed: () async {
              try {
                await _pairReader(
                  addressController.text.trim(),
                  pairingCodeController.text,
                  certificatePinController.text,
                );
                if (ctx.mounted) Navigator.pop(ctx);
              } catch (error) {
                if (!ctx.mounted) return;
                ScaffoldMessenger.of(ctx).showSnackBar(
                  SnackBar(content: Text('Pairing failed: $error')),
                );
              }
            },
            child: const Text('Pair and connect'),
          ),
        ],
      ),
    ).whenComplete(() {
      addressController.dispose();
      pairingCodeController.dispose();
      certificatePinController.dispose();
    });
  }

  Future<void> _downloadAndSaveAwsFile(DocumentItem document) async {
    try {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Downloading ${document.fileName} from AWS S3...'),
        ),
      );
      final downloadUrl =
          document.downloadUrl ??
          await _api.refreshDocumentDownloadUrl(document.id);
      await _localStorage.saveAuthorizedAwsFile(
        fileName: document.fileName,
        downloadUrl: downloadUrl,
        documentId: document.id,
      );
      await _loadLocalFiles();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${document.fileName} securely saved to phone storage',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Save failed: $e')));
      }
    }
  }

  Future<void> _browseLocalPhoneFile() async {
    final res = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['pdf', 'png', 'jpg', 'jpeg'],
      withData: true,
    );
    if (res != null && res.files.isNotEmpty) {
      setState(() {
        _selectedLocalPhoneFile = res.files.first;
      });
    }
  }

  @override
  void dispose() {
    _waitingForCard = false;
    _cardRefController.dispose();
    if (_reader is Esp32RfidReader) {
      (_reader as Esp32RfidReader).service.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: DigiColors.primaryDark,
      body: SafeArea(
        child: CustomScrollView(
          slivers: [
            // Top Dark App Bar matching reference
            SliverToBoxAdapter(
              child: Container(
                padding: EdgeInsets.symmetric(horizontal: 24.w, vertical: 16.h),
                color: DigiColors.primaryDark,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.nfc_rounded,
                              color: DigiColors.accentCyan,
                              size: 28.sp,
                            ),
                            SizedBox(width: 8.w),
                            Text(
                              'DIGIID SCANNER',
                              style: GoogleFonts.roboto(
                                color: Colors.white,
                                fontSize: 18.sp,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 2.0,
                              ),
                            ),
                          ],
                        ),
                        Container(
                          padding: EdgeInsets.symmetric(
                            horizontal: 10.w,
                            vertical: 4.h,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white.withOpacity(0.1),
                            borderRadius: BorderRadius.circular(12.r),
                          ),
                          child: Text(
                            _reader is MockRfidReader
                                ? 'SIMULATION MODE'
                                : _reader is Esp32RfidReader
                                ? 'HARDWARE MODE'
                                : 'READER UNCONFIGURED',
                            style: GoogleFonts.roboto(
                              color: DigiColors.accentCyan,
                              fontSize: 10.sp,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                    SizedBox(height: 18.h),
                    Text(
                      'Scan RFID Card & Retrieve Data',
                      style: GoogleFonts.roboto(
                        color: Colors.white,
                        fontSize: 22.sp,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    SizedBox(height: 4.h),
                    Text(
                      'Evaluates public, private and consent rules on AWS',
                      style: GoogleFonts.roboto(
                        color: Colors.white.withOpacity(0.65),
                        fontSize: 12.sp,
                      ),
                    ),
                    SizedBox(height: 16.h),

                    Row(
                      children: [
                        Expanded(
                          child: ElevatedButton.icon(
                            onPressed: _waitingForCard
                                ? _cancelReaderScan
                                : _startReaderScan,
                            icon: Icon(
                              _waitingForCard
                                  ? Icons.cancel_outlined
                                  : Icons.contactless,
                            ),
                            label: Text(
                              _waitingForCard
                                  ? 'Cancel RFID Scan'
                                  : 'Scan RFID Card',
                            ),
                          ),
                        ),
                        IconButton(
                          onPressed: _showReaderSettings,
                          icon: const Icon(Icons.settings, color: Colors.white),
                        ),
                      ],
                    ),
                    Padding(
                      padding: EdgeInsets.only(top: 6.h),
                      child: Text(
                        _reader is MockRfidReader
                            ? 'SIMULATION ONLY — no physical reader connected'
                            : _reader == null
                            ? 'RFID reader is not configured'
                            : _readerConnected
                            ? 'Reader connected on local Wi-Fi'
                            : 'Reader not connected',
                        style: GoogleFonts.roboto(
                          color: _readerConnected
                              ? DigiColors.success
                              : Colors.white60,
                          fontSize: 11.sp,
                        ),
                      ),
                    ),
                    if (_readerMessage != null)
                      Padding(
                        padding: EdgeInsets.only(top: 8.h),
                        child: Text(
                          _readerMessage!,
                          style: GoogleFonts.roboto(
                            color: DigiColors.accentCyan,
                            fontSize: 12.sp,
                          ),
                        ),
                      ),
                    SizedBox(height: 12.h),

                    // Tap / Scan Card Box
                    GestureDetector(
                      onTap: () =>
                          _executeCardScan(_cardRefController.text.trim()),
                      child: Container(
                        width: double.infinity,
                        padding: EdgeInsets.symmetric(
                          vertical: 18.h,
                          horizontal: 16.w,
                        ),
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            colors: [Color(0xFF1E2A2D), Color(0xFF152023)],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                          borderRadius: BorderRadius.circular(20.r),
                          border: Border.all(
                            color: DigiColors.accentCyan.withOpacity(0.4),
                            width: 1.2,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: DigiColors.accentCyan.withOpacity(0.12),
                              blurRadius: 16,
                            ),
                          ],
                        ),
                        child: Row(
                          children: [
                            Container(
                              padding: EdgeInsets.all(12.w),
                              decoration: BoxDecoration(
                                color: DigiColors.accentCyan.withOpacity(0.15),
                                shape: BoxShape.circle,
                              ),
                              child: _isScanning
                                  ? const SizedBox(
                                      width: 24,
                                      height: 24,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: DigiColors.accentCyan,
                                      ),
                                    )
                                  : const Icon(
                                      Icons.contactless,
                                      color: DigiColors.accentCyan,
                                      size: 28,
                                    ),
                            ),
                            SizedBox(width: 14.w),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _isScanning
                                        ? 'Querying AWS Backend...'
                                        : 'Tap Card / Click to Read Reference',
                                    style: GoogleFonts.roboto(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w700,
                                      fontSize: 14.sp,
                                    ),
                                  ),
                                  Text(
                                    'Active Ref: ${_cardRefController.text}',
                                    style: GoogleFonts.robotoMono(
                                      color: Colors.white.withOpacity(0.7),
                                      fontSize: 12.sp,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              icon: const Icon(
                                Icons.edit,
                                color: Colors.white54,
                                size: 18,
                              ),
                              onPressed: () {
                                _showEditRefDialog();
                              },
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // White Results & Access Interface
            SliverFillRemaining(
              hasScrollBody: false,
              child: Container(
                decoration: const BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.vertical(
                    top: Radius.circular(32.0),
                  ),
                  boxShadow: [DigiColors.softShadow],
                ),
                padding: EdgeInsets.symmetric(horizontal: 24.w, vertical: 24.h),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_errorMessage != null) ...[
                      Container(
                        padding: EdgeInsets.all(12.w),
                        margin: EdgeInsets.only(bottom: 16.h),
                        decoration: BoxDecoration(
                          color: DigiColors.danger.withOpacity(0.1),
                          borderRadius: BorderRadius.circular(14.r),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.error_outline,
                              color: DigiColors.danger,
                            ),
                            SizedBox(width: 10.w),
                            Expanded(
                              child: Text(
                                _errorMessage!,
                                style: GoogleFonts.roboto(
                                  color: DigiColors.danger,
                                  fontSize: 12.sp,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],

                    if (_simulationReference != null) ...[
                      Container(
                        width: double.infinity,
                        padding: EdgeInsets.all(14.w),
                        margin: EdgeInsets.only(bottom: 16.h),
                        decoration: BoxDecoration(
                          color: DigiColors.warning.withOpacity(0.12),
                          borderRadius: BorderRadius.circular(14.r),
                          border: Border.all(
                            color: DigiColors.warning.withOpacity(0.5),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'SIMULATION ONLY — NO PRIVATE DATA REQUESTED',
                              style: GoogleFonts.roboto(
                                color: DigiColors.warning,
                                fontWeight: FontWeight.w800,
                                fontSize: 11.sp,
                              ),
                            ),
                            SizedBox(height: 6.h),
                            Text(
                              'Synthetic reference: $_simulationReference',
                              style: GoogleFonts.robotoMono(
                                color: DigiColors.primaryDark,
                                fontSize: 12.sp,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],

                    if (_scanResult != null) ...[
                      // Retrieved Identity Header
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Authorized Identity Data',
                            style: GoogleFonts.roboto(
                              fontSize: 16.sp,
                              fontWeight: FontWeight.w700,
                              color: DigiColors.primaryDark,
                            ),
                          ),
                          Container(
                            padding: EdgeInsets.symmetric(
                              horizontal: 8.w,
                              vertical: 3.h,
                            ),
                            decoration: BoxDecoration(
                              color: DigiColors.success.withOpacity(0.15),
                              borderRadius: BorderRadius.circular(8.r),
                            ),
                            child: Text(
                              'EVALUATED BY AWS',
                              style: GoogleFonts.roboto(
                                color: DigiColors.success,
                                fontSize: 9.sp,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ],
                      ),
                      SizedBox(height: 12.h),

                      // Retrieved Attributes Grid
                      Container(
                        padding: EdgeInsets.all(16.w),
                        decoration: BoxDecoration(
                          color: DigiColors.lightGrey,
                          borderRadius: BorderRadius.circular(18.r),
                          border: Border.all(color: DigiColors.borderSubtle),
                        ),
                        child: Column(
                          children: [
                            _buildInfoRow(
                              'DIGIID',
                              _scanResult!.authorizedIdentity['digiId'] ?? '',
                            ),
                            _buildInfoRow(
                              'Card Status',
                              _scanResult!.authorizedIdentity['status'] ??
                                  'ACTIVE',
                            ),
                            _buildInfoRow(
                              'Hardware Version',
                              'v${_scanResult!.authorizedIdentity['cardVersion'] ?? 'UNKNOWN'} (${_scanResult!.authorizedIdentity['syncStatus'] ?? 'UNKNOWN'})',
                            ),
                            _buildInfoRow(
                              'AWS Scan Time',
                              _scanResult!.scanTimestamp,
                            ),
                            if (_scanResult!.authorizedIdentity.containsKey(
                              'name',
                            ))
                              _buildInfoRow(
                                'Name (Public)',
                                _scanResult!.authorizedIdentity['name'],
                              ),
                            if (_scanResult!.authorizedIdentity.containsKey(
                              'bloodGroup',
                            ))
                              _buildInfoRow(
                                'Blood Group (Approved)',
                                _scanResult!.authorizedIdentity['bloodGroup'],
                              ),
                          ],
                        ),
                      ),
                      SizedBox(height: 16.h),

                      // Permission Status Badges
                      if (_scanResult!.approvalRequiredFields.isNotEmpty) ...[
                        Text(
                          'Requires Citizen Approval:',
                          style: GoogleFonts.roboto(
                            fontWeight: FontWeight.w600,
                            fontSize: 12.sp,
                          ),
                        ),
                        SizedBox(height: 6.h),
                        Wrap(
                          spacing: 6.w,
                          children: _scanResult!.approvalRequiredFields.map((
                            f,
                          ) {
                            return Chip(
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                              label: Text(
                                f,
                                style: TextStyle(
                                  fontSize: 10.sp,
                                  color: DigiColors.warning,
                                ),
                              ),
                              backgroundColor: DigiColors.warning.withOpacity(
                                0.1,
                              ),
                              side: BorderSide(
                                color: DigiColors.warning.withOpacity(0.3),
                              ),
                            );
                          }).toList(),
                        ),
                        SizedBox(height: 14.h),
                      ],

                      // Authorized Documents List
                      Text(
                        'Authorized Vault Documents (${_scanResult!.authorizedDocuments.length})',
                        style: GoogleFonts.roboto(
                          fontSize: 14.sp,
                          fontWeight: FontWeight.w700,
                          color: DigiColors.primaryDark,
                        ),
                      ),
                      SizedBox(height: 8.h),
                      if (_scanResult!.authorizedDocuments.isEmpty)
                        Text(
                          'No documents authorized under current public/approval permissions.',
                          style: GoogleFonts.roboto(
                            color: DigiColors.textMuted,
                            fontSize: 12.sp,
                          ),
                        )
                      else
                        ..._scanResult!.authorizedDocuments.map((doc) {
                          return Container(
                            margin: EdgeInsets.only(bottom: 8.h),
                            padding: EdgeInsets.all(12.w),
                            decoration: BoxDecoration(
                              color: DigiColors.lightGrey,
                              borderRadius: BorderRadius.circular(14.r),
                            ),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.picture_as_pdf,
                                  color: DigiColors.danger,
                                ),
                                SizedBox(width: 10.w),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        doc.title,
                                        style: GoogleFonts.roboto(
                                          fontWeight: FontWeight.w600,
                                          fontSize: 13.sp,
                                        ),
                                      ),
                                      Text(
                                        'AWS S3 • Authorized Pre-signed URL',
                                        style: GoogleFonts.roboto(
                                          fontSize: 10.sp,
                                          color: DigiColors.success,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  icon: const Icon(
                                    Icons.visibility_outlined,
                                    size: 20,
                                  ),
                                  onPressed: () {
                                    Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                        builder: (_) => DocumentViewerScreen(
                                          title: doc.title,
                                          fileName: doc.fileName,
                                          documentId: doc.id,
                                          remoteUrl: doc.downloadUrl,
                                          isFromAws: true,
                                        ),
                                      ),
                                    );
                                  },
                                ),
                                IconButton(
                                  icon: const Icon(
                                    Icons.download_rounded,
                                    color: DigiColors.accentCyan,
                                    size: 20,
                                  ),
                                  onPressed: () {
                                    if (doc.downloadUrl != null) {
                                      _downloadAndSaveAwsFile(doc);
                                    }
                                  },
                                ),
                              ],
                            ),
                          );
                        }),
                    ],

                    const Divider(height: 32),

                    // Section 2: Local Phone Storage & File Browsing
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Local Phone Storage & Gallery',
                          style: GoogleFonts.roboto(
                            fontSize: 15.sp,
                            fontWeight: FontWeight.w700,
                            color: DigiColors.primaryDark,
                          ),
                        ),
                        TextButton.icon(
                          onPressed: _browseLocalPhoneFile,
                          icon: const Icon(Icons.folder_open, size: 16),
                          label: const Text('Browse Phone'),
                        ),
                      ],
                    ),
                    if (_selectedLocalPhoneFile != null) ...[
                      Container(
                        padding: EdgeInsets.all(12.w),
                        margin: EdgeInsets.only(bottom: 12.h),
                        decoration: BoxDecoration(
                          color: Colors.blue.withOpacity(0.08),
                          borderRadius: BorderRadius.circular(14.r),
                          border: Border.all(
                            color: Colors.blue.withOpacity(0.3),
                          ),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.phone_android, color: Colors.blue),
                            SizedBox(width: 10.w),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Selected: ${_selectedLocalPhoneFile!.name}',
                                    style: GoogleFonts.roboto(
                                      fontWeight: FontWeight.w600,
                                      fontSize: 12.sp,
                                    ),
                                  ),
                                  Text(
                                    'Local file inspected on device. Not uploaded to AWS without user consent.',
                                    style: GoogleFonts.roboto(
                                      fontSize: 10.sp,
                                      color: Colors.black54,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              icon: const Icon(
                                Icons.remove_red_eye,
                                color: Colors.blue,
                                size: 18,
                              ),
                              onPressed: () {
                                Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => DocumentViewerScreen(
                                      title: _selectedLocalPhoneFile!.name,
                                      fileName: _selectedLocalPhoneFile!.name,
                                      localFilePath:
                                          _selectedLocalPhoneFile!.path,
                                      localFileBytes:
                                          _selectedLocalPhoneFile!.bytes,
                                      isFromAws: false,
                                    ),
                                  ),
                                );
                              },
                            ),
                          ],
                        ),
                      ),
                    ],

                    Text(
                      'Saved AWS Documents on Phone (${_localSavedFiles.length})',
                      style: GoogleFonts.roboto(
                        fontWeight: FontWeight.w600,
                        fontSize: 13.sp,
                        color: DigiColors.textSubtle,
                      ),
                    ),
                    SizedBox(height: 8.h),
                    if (_localSavedFiles.isEmpty)
                      Text(
                        'No documents saved locally yet. Download an authorized document above to store an offline copy on your phone.',
                        style: GoogleFonts.roboto(
                          fontSize: 11.sp,
                          color: DigiColors.textMuted,
                        ),
                      )
                    else
                      ..._localSavedFiles.map((file) {
                        return Container(
                          margin: EdgeInsets.only(bottom: 8.h),
                          padding: EdgeInsets.symmetric(
                            horizontal: 14.w,
                            vertical: 10.h,
                          ),
                          decoration: BoxDecoration(
                            color: DigiColors.lightGrey,
                            borderRadius: BorderRadius.circular(12.r),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Row(
                                children: [
                                  const Icon(
                                    Icons.save_alt,
                                    color: DigiColors.success,
                                    size: 18,
                                  ),
                                  SizedBox(width: 8.w),
                                  Text(
                                    file.fileName,
                                    style: GoogleFonts.roboto(
                                      fontWeight: FontWeight.w600,
                                      fontSize: 12.sp,
                                    ),
                                  ),
                                ],
                              ),
                              IconButton(
                                icon: const Icon(
                                  Icons.delete_outline,
                                  size: 18,
                                  color: DigiColors.danger,
                                ),
                                onPressed: () async {
                                  await _localStorage.deleteLocalFile(
                                    file.filePath,
                                  );
                                  await _loadLocalFiles();
                                },
                              ),
                            ],
                          ),
                        );
                      }),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showEditRefDialog() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Change RFID Card Reference'),
        content: TextField(
          controller: _cardRefController,
          decoration: const InputDecoration(
            labelText: 'Card Reference Token from the local reader',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(ctx);
              _executeCardScan(_cardRefController.text.trim());
            },
            child: const Text('Scan Reference'),
          ),
        ],
      ),
    );
  }

  Widget _buildInfoRow(String label, String value) {
    return Padding(
      padding: EdgeInsets.symmetric(vertical: 4.h),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: GoogleFonts.roboto(
              fontSize: 12.sp,
              color: DigiColors.textSubtle,
            ),
          ),
          Text(
            value,
            style: GoogleFonts.roboto(
              fontSize: 12.sp,
              fontWeight: FontWeight.w600,
              color: DigiColors.primaryDark,
            ),
          ),
        ],
      ),
    );
  }
}
