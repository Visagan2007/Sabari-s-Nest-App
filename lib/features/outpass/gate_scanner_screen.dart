import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/native/hostel_rust_bridge.dart';
import '../../core/network/app_connectivity.dart';
import '../../core/network/app_error_handler.dart';
import '../../core/network/app_failure.dart';
import '../../core/services/hostel_outbox_processor.dart';
import '../../core/services/offline_sync_service.dart';
import '../../core/services/student_read_cache.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/motion.dart';
import '../../shared/glass/frosted_glass_card.dart';
import '../../shared/widgets/app_state_widgets.dart';
import '../../shared/widgets/page_content.dart';
import 'outpass_verifier_service.dart';

final RegExp _uuidPattern = RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
);

/// Pixel layout of raw camera bytes carried by [GateScannerFrame].
enum GateFramePixelFormat { luma8, bgra8888 }

/// Camera frame passed to the offline Rust barcode decoder.
final class GateScannerFrame {
  const GateScannerFrame({
    required this.lumaBytes,
    required this.width,
    required this.height,
    required this.rowStride,
    this.pixelFormat = GateFramePixelFormat.luma8,
  });

  /// Wraps a BGRA8888 camera plane without copying or converting pixels in Dart.
  const GateScannerFrame.bgra({
    required Uint8List bgraBytes,
    required this.width,
    required this.height,
    required this.rowStride,
  }) : lumaBytes = bgraBytes,
       pixelFormat = GateFramePixelFormat.bgra8888;

  final Uint8List lumaBytes;
  final int width;
  final int height;
  final int rowStride;
  final GateFramePixelFormat pixelFormat;

  /// Raw BGRA8888 bytes when [pixelFormat] is [GateFramePixelFormat.bgra8888].
  Uint8List get bgraBytes => lumaBytes;
}

/// Camera lifecycle adapter for [GateScannerScreen].
///
/// Injectable in widget tests to drive synthetic frames, torch state,
/// unsupported streams, and permission denials without hardware cameras.
abstract interface class GateScannerController {
  bool get isInitialized;
  bool get hasTorch;
  bool get isTorchOn;
  bool get supportsFrameStream;

  Future<void> initialize();
  Future<void> startFrameStream(void Function(GateScannerFrame frame) onFrame);
  Future<void> stopFrameStream();
  Future<void> setTorch(bool enabled);
  Widget buildPreview();
  Future<void> dispose();
}

/// Maps camera permission errors into [PlatformException] codes recognized by
/// [AppFailure.from] as [FailureKind.devicePermission].
Object mapCameraError(Object error) {
  if (error is CameraException &&
      const {
        'CameraAccessDenied',
        'CameraAccessDeniedWithoutPrompt',
        'CameraAccessRestricted',
      }.contains(error.code)) {
    return PlatformException(
      code: 'camera_access_denied',
      message: error.description,
    );
  }
  return error;
}

/// Extracts a barcode scanner frame directly from a plugin [CameraImage].
///
/// Multi-plane YUV420/NV21 frames expose their Y plane without copying.
/// Single-plane BGRA8888 frames (iOS) pass raw bytes zero-copy to Rust for
/// stride-safe Rec.601 luma conversion.
GateScannerFrame? extractScannerFrameFromCameraImage(CameraImage image) {
  if (image.planes.isEmpty) return null;
  final width = image.width;
  final height = image.height;
  if (width <= 0 ||
      height <= 0 ||
      width > maxBarcodeFrameDimension ||
      height > maxBarcodeFrameDimension) {
    return null;
  }

  final plane = image.planes.first;
  final group = image.format.group;
  final isYuv =
      (group == ImageFormatGroup.yuv420 || group == ImageFormatGroup.nv21) &&
      (plane.bytesPerPixel == null || plane.bytesPerPixel == 1);

  if (isYuv) {
    final rowStride = plane.bytesPerRow;
    if (rowStride < width || rowStride > maxBarcodeFrameBytes) return null;
    final minRequired = (height - 1) * rowStride + width;
    if (plane.bytes.length < minRequired ||
        plane.bytes.length > maxBarcodeFrameBytes) {
      return null;
    }
    return GateScannerFrame(
      lumaBytes: plane.bytes,
      width: width,
      height: height,
      rowStride: rowStride,
    );
  }

  final rowBytes = width * 4;
  final isBgra =
      group == ImageFormatGroup.bgra8888 &&
      (plane.bytesPerPixel == null || plane.bytesPerPixel == 4);
  if (!isBgra) return null;

  final stride = plane.bytesPerRow;
  if (stride < rowBytes || stride > maxBgraFrameBytes) return null;
  final minRequired = (height - 1) * stride + rowBytes;
  if (plane.bytes.length < minRequired ||
      plane.bytes.length > maxBgraFrameBytes) {
    return null;
  }

  return GateScannerFrame.bgra(
    bgraBytes: plane.bytes,
    width: width,
    height: height,
    rowStride: stride,
  );
}

final class _PluginGateScannerController implements GateScannerController {
  CameraController? _camera;
  bool _torchOn = false;
  bool _streaming = false;
  bool _startingStream = false;
  bool _disposed = false;
  Future<void>? _startStreamFuture;

  @override
  bool get isInitialized =>
      !_disposed && (_camera?.value.isInitialized ?? false);

  @override
  bool get hasTorch => isInitialized;

  @override
  bool get isTorchOn => _torchOn;

  @override
  bool get supportsFrameStream {
    if (kIsWeb) return false;
    return defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
  }

  Future<void> _safeDisposeController(CameraController controller) async {
    try {
      await controller.dispose();
    } catch (error) {
      reportAppError(error, source: 'Gate scanner camera dispose');
    }
  }

  @override
  Future<void> initialize() async {
    if (_disposed) return;
    final cameras = await availableCameras();
    if (_disposed) return;
    if (cameras.isEmpty) {
      throw CameraException('no_camera_found', 'No camera is available.');
    }
    final selected = cameras.firstWhere(
      (c) => c.lensDirection == CameraLensDirection.back,
      orElse: () => cameras.first,
    );
    final controller = CameraController(
      selected,
      ResolutionPreset.medium,
      enableAudio: false,
      imageFormatGroup: defaultTargetPlatform == TargetPlatform.iOS
          ? ImageFormatGroup.bgra8888
          : ImageFormatGroup.yuv420,
    );
    if (_disposed) {
      await _safeDisposeController(controller);
      return;
    }
    _camera = controller;
    try {
      await controller.initialize();
    } catch (_) {
      if (identical(_camera, controller)) {
        _camera = null;
      }
      await _safeDisposeController(controller);
      rethrow;
    }
    if (_disposed) {
      if (identical(_camera, controller)) {
        _camera = null;
      }
      await _safeDisposeController(controller);
    }
  }

  @override
  Future<void> startFrameStream(
    void Function(GateScannerFrame frame) onFrame,
  ) async {
    final controller = _camera;
    if (_disposed || controller == null || !controller.value.isInitialized) {
      return;
    }
    if (!supportsFrameStream) {
      throw UnimplementedError('Live image streaming is unsupported here.');
    }
    if (_streaming || _startingStream) return;
    _startingStream = true;
    final future = controller.startImageStream((image) {
      if (_disposed) return;
      final frame = extractScannerFrameFromCameraImage(image);
      if (frame != null) {
        onFrame(frame);
      }
    });
    _startStreamFuture = future;
    try {
      await future;
      if (_disposed || !identical(_camera, controller)) {
        try {
          await controller.stopImageStream();
        } catch (error) {
          reportAppError(error, source: 'Gate scanner stream teardown');
        }
        return;
      }
      _streaming = true;
    } finally {
      _startingStream = false;
      if (identical(_startStreamFuture, future)) {
        _startStreamFuture = null;
      }
    }
  }

  @override
  Future<void> stopFrameStream() async {
    final pendingStart = _startStreamFuture;
    if (_startingStream && pendingStart != null) {
      try {
        await pendingStart;
      } catch (_) {
        // Startup failed or was cancelled; nothing left to stop.
      }
    }
    final controller = _camera;
    if (controller == null || !_streaming) return;
    _streaming = false;
    try {
      await controller.stopImageStream();
    } catch (error) {
      reportAppError(error, source: 'Gate scanner stream stop');
    }
  }

  @override
  Future<void> setTorch(bool enabled) async {
    final controller = _camera;
    if (_disposed || controller == null || !controller.value.isInitialized) {
      return;
    }
    await controller.setFlashMode(enabled ? FlashMode.torch : FlashMode.off);
    if (_disposed || !identical(_camera, controller)) return;
    _torchOn = enabled;
  }

  @override
  Widget buildPreview() {
    final controller = _camera;
    if (_disposed || controller == null || !controller.value.isInitialized) {
      return const SizedBox.shrink();
    }
    return CameraPreview(controller);
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await stopFrameStream();
    final controller = _camera;
    _camera = null;
    if (controller != null) {
      await _safeDisposeController(controller);
    }
  }
}

/// Staff/warden gate scanner screen backed by offline Rust QR & Code-128
/// decoding plus [OutpassVerifierService] signature verification.
class GateScannerScreen extends StatefulWidget {
  const GateScannerScreen({
    super.key,
    this.verifier,
    this.api,
    this.client,
    this.controller,
    this.offlineSyncService,
    this.trustedKeys = const [],
  });

  final OutpassVerifierService? verifier;
  final HostelRustApi? api;
  final SupabaseClient? client;
  final GateScannerController? controller;
  final OfflineSyncService? offlineSyncService;
  final List<QrPublicKeyEntry> trustedKeys;

  @override
  State<GateScannerScreen> createState() => _GateScannerScreenState();
}

class _GateScannerScreenState extends State<GateScannerScreen> {
  static final DateFormat _expiryFormat = DateFormat('d MMM y, h:mm a');

  late final HostelRustApi _api = widget.api ?? HostelRustBridge.instance;
  late final OutpassVerifierService _verifier =
      widget.verifier ??
      OutpassVerifierService(trustedKeys: widget.trustedKeys, api: _api);
  late final GateScannerController _controller =
      widget.controller ?? _PluginGateScannerController();
  OfflineSyncService get _offlineSync =>
      widget.offlineSyncService ?? OfflineSyncService.instance;

  final TextEditingController _manualController = TextEditingController();

  bool _initializing = true;
  bool _streamUnsupported = false;
  bool _inFlight = false;
  bool _verifyingManual = false;
  bool _lookingUpOnline = false;
  bool _checkingIn = false;
  bool _completedThisScan = false;
  bool _queuedOfflineThisScan = false;
  bool _lookupConnectionFailed = false;
  bool _torchBusy = false;
  bool _disposed = false;
  int _verifyRequestId = 0;
  int _scanGeneration = 0;
  Object? _cameraError;

  String? _lastFormat;
  String? _lastRawText;
  QrVerificationOutcome? _lastOutcome;
  Map<String, dynamic>? _onlinePass;
  String? _onlineNotice;

  @override
  void initState() {
    super.initState();
    unawaited(_initCamera());
    if (widget.verifier == null) {
      unawaited(_syncTrustedKeys());
    }
  }

  Future<void> _syncTrustedKeys() async {
    final client = _resolveClient();
    if (_disposed || client == null) return;
    await _verifier.syncTrustedKeys(
      client: client,
      offlineSync: widget.offlineSyncService,
      pinnedKeys: widget.trustedKeys,
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _verifyRequestId++;
    _scanGeneration++;
    _manualController.dispose();
    unawaited(
      _controller.dispose().catchError((Object error) {
        reportAppError(error, source: 'Gate scanner controller dispose');
      }),
    );
    super.dispose();
  }

  SupabaseClient? _resolveClient() {
    if (widget.client != null) return widget.client;
    try {
      return Supabase.instance.client;
    } catch (_) {
      return null;
    }
  }

  Future<void> _initCamera() async {
    if (!_controller.supportsFrameStream) {
      setState(() {
        _initializing = false;
        _streamUnsupported = true;
      });
      return;
    }
    try {
      await _controller.initialize();
      if (_disposed || !mounted) return;
      try {
        await _controller.startFrameStream(_handleFrame);
      } on UnimplementedError {
        if (_disposed || !mounted) return;
        setState(() {
          _initializing = false;
          _streamUnsupported = true;
        });
        return;
      }
      if (_disposed || !mounted) return;
      setState(() => _initializing = false);
    } catch (error) {
      if (_disposed || !mounted) return;
      setState(() {
        _initializing = false;
        _cameraError = mapCameraError(error);
      });
    }
  }

  static ({int left, int top, int width, int height})? _bgraScanCropRect({
    required int width,
    required int height,
  }) {
    // Tiny test/fallback frames skip cropping so Rust decodes the full region.
    if (width < 64 || height < 64) return null;
    final cropWidth = (width * 0.92).round().clamp(1, width);
    final cropHeight = (height * 0.92).round().clamp(1, height);
    return (
      left: (width - cropWidth) ~/ 2,
      top: (height - cropHeight) ~/ 2,
      width: cropWidth,
      height: cropHeight,
    );
  }

  Future<void> _handleFrame(GateScannerFrame frame) async {
    if (_disposed || !mounted || _inFlight) return;
    _inFlight = true;
    try {
      if (!await _api.ensureComputeAvailable()) return;
      final DecodedBarcodeFrame? decoded;
      if (frame.pixelFormat == GateFramePixelFormat.bgra8888) {
        final crop = _bgraScanCropRect(
          width: frame.width,
          height: frame.height,
        );
        decoded = await _api.decodeBgraFrame(
          frame.bgraBytes,
          width: frame.width,
          height: frame.height,
          rowStride: frame.rowStride,
          cropLeft: crop?.left,
          cropTop: crop?.top,
          cropWidth: crop?.width,
          cropHeight: crop?.height,
        );
      } else {
        decoded = await _api.decodeLumaFrame(
          frame.lumaBytes,
          width: frame.width,
          height: frame.height,
          rowStride: frame.rowStride,
        );
      }
      if (_disposed || !mounted || decoded == null) return;
      if (decoded.rawText == _lastRawText && _lastOutcome != null) return;
      await _verifyPayload(decoded.rawText, format: decoded.format);
    } catch (error) {
      reportAppError(error, source: 'Gate scanner frame decode');
    } finally {
      _inFlight = false;
    }
  }

  Future<void> _verifyPayload(String rawText, {String? format}) async {
    final trimmed = rawText.trim();
    if (trimmed.isEmpty) return;
    final verifyId = ++_verifyRequestId;
    try {
      final outcome = await _verifier.verifyToken(trimmed);
      if (_disposed || !mounted || verifyId != _verifyRequestId) return;
      unawaited(HapticFeedback.selectionClick());
      setState(() {
        _scanGeneration++;
        _lastFormat = format;
        _lastRawText = trimmed;
        _lastOutcome = outcome;
        _onlinePass = null;
        _onlineNotice = null;
        _lookingUpOnline = false;
        _checkingIn = false;
        _completedThisScan = false;
        _queuedOfflineThisScan = false;
        _lookupConnectionFailed = false;
      });
    } catch (error) {
      if (_disposed || !mounted || verifyId != _verifyRequestId) return;
      showActionFailure(
        context,
        error,
        fallback: 'Could not verify this pass code.',
      );
    }
  }

  Future<void> _submitManualCode() async {
    if (_verifyingManual) return;
    final raw = _manualController.text.trim();
    if (raw.isEmpty) return;
    setState(() => _verifyingManual = true);
    try {
      await _verifyPayload(raw, format: 'manual');
    } finally {
      if (mounted) setState(() => _verifyingManual = false);
    }
  }

  Future<void> _toggleTorch() async {
    if (_torchBusy || !_controller.hasTorch || !_controller.isInitialized) {
      return;
    }
    setState(() => _torchBusy = true);
    try {
      await _controller.setTorch(!_controller.isTorchOn);
      if (mounted) setState(() {});
    } catch (error) {
      if (mounted) {
        showActionFailure(
          context,
          mapCameraError(error),
          fallback: 'Could not toggle torch.',
        );
      }
    } finally {
      if (mounted) setState(() => _torchBusy = false);
    }
  }

  String? _resolveLookupPassId() {
    final passId = _lastOutcome?.passId?.trim();
    if (passId != null && _uuidPattern.hasMatch(passId)) return passId;
    final raw = _lastRawText?.trim();
    if (raw != null && _uuidPattern.hasMatch(raw)) return raw;
    return null;
  }

  Future<void> _lookUpOnline() async {
    final client = _resolveClient();
    if (client == null || _lookingUpOnline) return;
    final lookupId = _resolveLookupPassId();
    if (lookupId == null) {
      setState(() {
        _onlinePass = null;
        _onlineNotice = 'Online lookup requires a full outpass UUID or signed SN2. pass token.';
      });
      return;
    }

    final generation = _scanGeneration;
    setState(() {
      _lookingUpOnline = true;
      _lookupConnectionFailed = false;
      _onlineNotice = null;
    });
    try {
      final row = await client
          .from('outpasses')
          .select(
            'id, status, destination, profiles!outpasses_student_id_fkey(name, room_no)',
          )
          .eq('id', lookupId)
          .maybeSingle()
          .timeout(const Duration(seconds: 15));
      if (_disposed || !mounted || generation != _scanGeneration) return;
      setState(() {
        _onlinePass = row;
        _lookupConnectionFailed = false;
        _onlineNotice = row == null
            ? 'No matching outpass record found online.'
            : null;
      });
    } catch (error) {
      if (_disposed || !mounted || generation != _scanGeneration) return;
      final offlineNow =
          AppConnectivityScope.maybeOf(context)?.isOffline ?? false;
      final isConnectionError = AppFailure.from(
        error,
        offline: offlineNow,
      ).isConnectionFailure;
      if (isConnectionError) {
        setState(() {
          _lookupConnectionFailed = true;
          if (_isValidOfflineOutpass(_lastOutcome)) {
            _onlineNotice =
                'Could not reach server. You can mark check-in offline.';
          }
        });
      }
      if (mounted) {
        showActionFailure(
          context,
          error,
          fallback: 'Could not look up this pass online.',
        );
      }
    } finally {
      if (!_disposed && mounted && generation == _scanGeneration) {
        setState(() => _lookingUpOnline = false);
      }
    }
  }

  bool _isValidOfflineOutpass(QrVerificationOutcome? outcome) {
    if (outcome == null) return false;
    final passId = outcome.passId?.trim();
    return outcome.valid &&
        outcome.reason == 'ok' &&
        outcome.kind == 'outpass' &&
        passId != null &&
        passId.isNotEmpty;
  }

  String? _resolveOutboxScope(SupabaseClient? client) {
    final session = client?.auth.currentSession;
    if (session == null) return null;
    return StudentReadCache.scopeFor(session) ?? _offlineSync.activeScope;
  }

  Future<bool> _enqueueOfflineCompletion(
    SupabaseClient? client,
    String passId,
  ) async {
    final scope = _resolveOutboxScope(client);
    if (scope == null) return false;
    return _offlineSync.enqueueMutation(
      scope: scope,
      opId: 'gate_complete:$passId',
      opType: HostelOutboxProcessor.opGatePassComplete,
      payload: {'pass_id': passId},
    );
  }

  void _applyOfflineCompletionSuccess() {
    unawaited(HapticFeedback.lightImpact());
    setState(() {
      _onlineNotice = 'Saved offline — will sync when online';
      _completedThisScan = true;
      _queuedOfflineThisScan = true;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Saved offline — will sync when online')),
    );
  }

  Future<void> _markCompleted() async {
    final client = _resolveClient();
    final onlinePassId = _onlinePass?['id']?.toString().trim();
    final offlinePassId = _isValidOfflineOutpass(_lastOutcome)
        ? _lastOutcome!.passId!.trim()
        : null;
    final passId = (onlinePassId != null && onlinePassId.isNotEmpty)
        ? onlinePassId
        : offlinePassId;
    if (client == null ||
        passId == null ||
        passId.isEmpty ||
        _checkingIn ||
        _completedThisScan) {
      return;
    }
    final canFallbackOffline =
        _isValidOfflineOutpass(_lastOutcome) ||
        _onlinePass?['status']?.toString().trim().toLowerCase() == 'approved';
    final isKnownOffline =
        AppConnectivityScope.maybeOf(context)?.isOffline ?? false;
    final scope = _resolveOutboxScope(client);
    final generation = _scanGeneration;
    setState(() => _checkingIn = true);
    try {
      if (isKnownOffline &&
          canFallbackOffline &&
          scope != null &&
          _offlineSync.isSupportedForScope(scope)) {
        final queued = await _enqueueOfflineCompletion(client, passId);
        if (_disposed || !mounted || generation != _scanGeneration) return;
        if (queued) {
          _applyOfflineCompletionSuccess();
          return;
        }
      }
      await client
          .from('outpasses')
          .update({'status': 'completed'})
          .eq('id', passId)
          .inFilter('status', ['approved', 'Approved'])
          .select('id')
          .single()
          .timeout(const Duration(seconds: 15));
      if (_disposed || !mounted || generation != _scanGeneration) return;
      unawaited(HapticFeedback.lightImpact());
      setState(() {
        _onlinePass = {...?_onlinePass, 'status': 'completed'};
        _onlineNotice = 'Pass marked completed.';
        _completedThisScan = true;
        _queuedOfflineThisScan = false;
      });
    } catch (error) {
      if (_disposed || !mounted || generation != _scanGeneration) return;
      final offlineNow =
          AppConnectivityScope.maybeOf(context)?.isOffline ?? false;
      final isConnectionError = AppFailure.from(
        error,
        offline: offlineNow,
      ).isConnectionFailure;
      if (isConnectionError &&
          canFallbackOffline &&
          await _enqueueOfflineCompletion(client, passId)) {
        if (_disposed || !mounted || generation != _scanGeneration) return;
        _applyOfflineCompletionSuccess();
        return;
      }
      if (mounted) {
        showActionFailure(
          context,
          error,
          fallback: 'Could not update pass check-in status.',
        );
      }
    } finally {
      if (!_disposed && mounted && generation == _scanGeneration) {
        setState(() => _checkingIn = false);
      }
    }
  }

  _VerificationPresentation _presentOutcome(
    AppPalette palette,
    QrVerificationOutcome outcome,
  ) {
    if (outcome.valid && outcome.reason == 'ok') {
      if (_queuedOfflineThisScan) {
        return _VerificationPresentation(
          title: 'Checked In Offline',
          subtitle: 'Saved offline — will sync when online',
          icon: Icons.cloud_done_rounded,
          accent: palette.brand700,
        );
      }
      final onlineStatus = _onlinePass?['status']
          ?.toString()
          .trim()
          .toLowerCase();
      if (onlineStatus != null &&
          onlineStatus.isNotEmpty &&
          onlineStatus != 'approved') {
        if (onlineStatus == 'completed' && _completedThisScan) {
          return _VerificationPresentation(
            title: 'Checked In / Completed',
            subtitle: 'Resident admitted and outpass completed.',
            icon: Icons.check_circle_rounded,
            accent: palette.brand700,
          );
        }
        return _VerificationPresentation(
          title: 'Status Changed Online',
          subtitle:
              'Server reports this pass as ${onlineStatus.toUpperCase()}. Do not admit.',
          icon: Icons.warning_amber_rounded,
          accent: palette.statusDanger,
        );
      }
      return _VerificationPresentation(
        title: 'Verified Offline',
        subtitle: outcome.kind == 'id'
            ? 'Signed resident digital ID verified.'
            : 'Signed gate outpass verified.',
        icon: Icons.verified_rounded,
        accent: palette.brand700,
      );
    }

    return switch (outcome.reason) {
      'revoked' => _VerificationPresentation(
        title: 'Revoked',
        subtitle: 'This pass has been revoked. Do not admit.',
        icon: Icons.block_rounded,
        accent: palette.statusDanger,
      ),
      'expired' => _VerificationPresentation(
        title: 'Expired',
        subtitle: 'This pass is past its valid window.',
        icon: Icons.timer_off_rounded,
        accent: palette.statusDanger,
      ),
      'not_yet_valid' => _VerificationPresentation(
        title: 'Not Yet Valid',
        subtitle: 'This pass is not active yet.',
        icon: Icons.schedule_rounded,
        accent: palette.statusWarning,
      ),
      'invalid_signature' => _VerificationPresentation(
        title: 'Invalid Signature',
        subtitle: 'Signature verification failed. Possible tampering.',
        icon: Icons.gpp_bad_rounded,
        accent: palette.statusDanger,
      ),
      'unknown_key' || 'invalid_key' => _VerificationPresentation(
        title: 'Unrecognized Key',
        subtitle: 'Could not verify with trusted gate keys.',
        icon: Icons.vpn_key_off_rounded,
        accent: palette.statusWarning,
      ),
      'legacy_unsigned' => _VerificationPresentation(
        title: 'Legacy / Unverified',
        subtitle: 'Unsigned pass code. Verify manually or look up online before exit.',
        icon: Icons.warning_amber_rounded,
        accent: palette.statusWarning,
      ),
      'native_unavailable' => _VerificationPresentation(
        title: 'Offline Check Unavailable',
        subtitle: 'Offline signature verification is unavailable on this platform. Use online lookup.',
        icon: Icons.cloud_queue_rounded,
        accent: palette.statusWarning,
      ),
      _ => _VerificationPresentation(
        title: 'Invalid Code',
        subtitle: 'This barcode is malformed or unsupported.',
        icon: Icons.error_outline_rounded,
        accent: palette.statusDanger,
      ),
    };
  }

  Widget _buildCameraSection(AppPalette palette) {
    if (_cameraError != null) {
      return FrostedGlassCard(
        useBlur: false,
        borderRadius: 16,
        padding: const EdgeInsets.all(12),
        child: AppFailureView(
          error: _cameraError!,
          fallback: 'Camera preview is unavailable.',
        ),
      );
    }

    if (_initializing) {
      return FrostedGlassCard(
        useBlur: false,
        borderRadius: 16,
        padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 20),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(color: palette.brand700),
              const SizedBox(height: 12),
              Text(
                'Starting camera…',
                style: TextStyle(color: palette.ink700, fontSize: 13),
              ),
            ],
          ),
        ),
      );
    }

    if (_streamUnsupported) {
      return FrostedGlassCard(
        useBlur: false,
        borderRadius: 16,
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.videocam_off_rounded, color: palette.ink700, size: 22),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'Live camera scanning is not available on this device. Enter the pass code manually below.',
                style: TextStyle(color: palette.ink700, fontSize: 13),
              ),
            ),
          ],
        ),
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: SizedBox(
        height: 240,
        width: double.infinity,
        child: Stack(
          fit: StackFit.expand,
          children: [
            _controller.buildPreview(),
            IgnorePointer(
              child: Center(
                child: Container(
                  width: 196,
                  height: 196,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.9),
                      width: 2.5,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildResultCard(AppPalette palette) {
    final outcome = _lastOutcome;
    if (outcome == null) return const SizedBox.shrink();
    final pres = _presentOutcome(palette, outcome);
    final clientAvailable = _resolveClient() != null;
    final onlinePass = _onlinePass;
    final onlineStatusRaw = onlinePass?['status']?.toString().trim();
    final onlineProfile = onlinePass?['profiles'] is Map
        ? Map<String, dynamic>.from(onlinePass!['profiles'] as Map)
        : null;
    final isOffline = AppConnectivityScope.maybeOf(context)?.isOffline ?? false;
    final canMarkOffline =
        onlinePass == null &&
        _isValidOfflineOutpass(outcome) &&
        (isOffline || _lookupConnectionFailed);
    final canMarkCompleted =
        !_completedThisScan &&
        ((onlineStatusRaw != null &&
                onlineStatusRaw.toLowerCase() == 'approved') ||
            canMarkOffline);

    return MotionEntrance(
      key: ValueKey('scan-result-${_lastRawText ?? outcome.reason}'),
      child: FrostedGlassCard(
        useBlur: false,
        borderRadius: 16,
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: pres.accent.withValues(alpha: 0.14),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(pres.icon, color: pres.accent, size: 22),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        pres.title,
                        style: TextStyle(
                          color: pres.accent,
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        pres.subtitle,
                        style: TextStyle(color: palette.ink700, fontSize: 13),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (outcome.passId != null && outcome.passId!.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                'Pass ID: ${outcome.passId}',
                style: TextStyle(
                  color: palette.ink900,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
            if (outcome.subjectId != null && outcome.subjectId!.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                'Resident ID: ${outcome.subjectId}',
                style: TextStyle(color: palette.ink700, fontSize: 12),
              ),
            ],
            if (outcome.expiresAtUnix != null) ...[
              const SizedBox(height: 4),
              Text(
                'Expires: ${_expiryFormat.format(DateTime.fromMillisecondsSinceEpoch(outcome.expiresAtUnix! * 1000, isUtc: true).toLocal())}',
                style: TextStyle(color: palette.ink700, fontSize: 12),
              ),
            ],
            if (_lastFormat != null && _lastFormat!.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                'Source: ${_lastFormat!.toUpperCase()}',
                style: TextStyle(color: palette.ink500, fontSize: 11),
              ),
            ],
            if (onlinePass != null) ...[
              const Divider(height: 20),
              Text(
                'Online Status: ${_capitalize(onlineStatusRaw ?? 'unknown')}',
                style: TextStyle(
                  color: palette.ink900,
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                ),
              ),
              if (onlineProfile?['name'] != null) ...[
                const SizedBox(height: 4),
                Text(
                  '${onlineProfile!['name']}${onlineProfile['room_no'] != null ? ' • Room ${onlineProfile['room_no']}' : ''}',
                  style: TextStyle(color: palette.ink700, fontSize: 13),
                ),
              ],
              if (onlinePass['destination'] != null) ...[
                const SizedBox(height: 2),
                Text(
                  'Destination: ${onlinePass['destination']}',
                  style: TextStyle(color: palette.ink700, fontSize: 12),
                ),
              ],
            ],
            if (_onlineNotice != null) ...[
              const SizedBox(height: 8),
              Text(
                _onlineNotice!,
                style: TextStyle(color: palette.ink700, fontSize: 12),
              ),
            ],
            if (clientAvailable) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: _lookingUpOnline ? null : _lookUpOnline,
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(48, 48),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    icon: const Icon(Icons.cloud_sync_rounded, size: 18),
                    label: Text(
                      _lookingUpOnline ? 'Looking up…' : 'Look Up Online',
                    ),
                  ),
                  if (canMarkCompleted)
                    FilledButton.icon(
                      onPressed: _checkingIn ? null : _markCompleted,
                      style: FilledButton.styleFrom(
                        backgroundColor: palette.brand700,
                        foregroundColor: palette.onBrand,
                        minimumSize: const Size(48, 48),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      icon: const Icon(Icons.check_circle_outline, size: 18),
                      label: Text(_checkingIn ? 'Updating…' : 'Mark Completed'),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  static String _capitalize(String value) {
    if (value.isEmpty) return value;
    return value[0].toUpperCase() + value.substring(1).toLowerCase();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);

    return Scaffold(
      backgroundColor: palette.surface,
      appBar: AppBar(
        backgroundColor: palette.surface0,
        foregroundColor: palette.ink900,
        elevation: 0,
        leading: IconButton(
          tooltip: 'Close scanner',
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          onPressed: () => Navigator.of(context).maybePop(),
          icon: const Icon(Icons.close_rounded),
        ),
        title: Text(
          'Gate Pass Scanner',
          style: TextStyle(
            color: palette.ink900,
            fontSize: 16,
            fontWeight: FontWeight.bold,
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'Toggle torch',
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed:
                (_controller.hasTorch &&
                    _controller.isInitialized &&
                    !_torchBusy)
                ? _toggleTorch
                : null,
            icon: Icon(
              _controller.isTorchOn
                  ? Icons.flash_on_rounded
                  : Icons.flash_off_rounded,
            ),
          ),
        ],
      ),
      body: PageContent(
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildCameraSection(palette),
                if (_lastOutcome != null) ...[
                  const SizedBox(height: 16),
                  _buildResultCard(palette),
                ],
                const SizedBox(height: 16),
                FrostedGlassCard(
                  useBlur: false,
                  borderRadius: 16,
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Manual Pass Code Entry',
                        style: TextStyle(
                          color: palette.ink900,
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Paste an SN2. signed token or enter a legacy #OUT-... code.',
                        style: TextStyle(color: palette.ink700, fontSize: 12),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        key: const ValueKey('manual-token-input'),
                        controller: _manualController,
                        textInputAction: TextInputAction.done,
                        onSubmitted: (_) => unawaited(_submitManualCode()),
                        decoration: InputDecoration(
                          labelText: 'Pass code',
                          hintText: 'SN2.... or #OUT-12345678',
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      MotionPress(
                        enabled: !_verifyingManual,
                        child: FilledButton(
                          onPressed: _verifyingManual
                              ? null
                              : () => unawaited(_submitManualCode()),
                          style: FilledButton.styleFrom(
                            backgroundColor: palette.brand700,
                            foregroundColor: palette.onBrand,
                            minimumSize: const Size(48, 48),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          child: const Text(
                            'Verify Code',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

final class _VerificationPresentation {
  const _VerificationPresentation({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.accent,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final Color accent;
}
