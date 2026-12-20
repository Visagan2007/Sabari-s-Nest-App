import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/native/hostel_rust_bridge.dart';

class _FakeHostelRustApi implements HostelRustApi {
  _FakeHostelRustApi(this._response);

  final String _response;

  @override
  bool get isNativeAvailable => false;

  @override
  Future<String> ping() async => _response;

  @override
  Future<Uint8List> optimizeAvatarPng(
    Uint8List bytes, {
    int maxDimension = 512,
  }) async => bytes;

  @override
  Future<QrVerificationOutcome> verifySignedQr({
    required String token,
    required List<QrPublicKeyEntry> keys,
    List<String> revokedIds = const [],
    required int nowUnixS,
    int maxSkewS = 60,
  }) async =>
      const QrVerificationOutcome(valid: false, reason: 'native_unavailable');

  @override
  Future<DecodedBarcodeFrame?> decodeLumaFrame(
    Uint8List lumaBytes, {
    required int width,
    required int height,
    required int rowStride,
  }) async => null;

  @override
  Future<void> initOfflineStore({
    required String dbPath,
    required String hexKey,
    required String accountScope,
  }) async {}

  @override
  Future<int> upsertOfflineRecords({
    required String scope,
    required String collection,
    required String rowsJson,
  }) async => 0;

  @override
  Future<String> searchOfflineRecords({
    required String scope,
    required String collection,
    required String query,
    int limit = 20,
  }) async => '[]';

  @override
  Future<void> enqueueOfflineMutation({
    required String scope,
    required String opId,
    required String opType,
    required String payloadJson,
    required int createdAtMs,
  }) async {}

  @override
  Future<String> peekOfflineMutations({
    required String scope,
    int limit = 50,
  }) async => '[]';

  @override
  Future<void> ackOfflineMutation({
    required String scope,
    required String opId,
  }) async {}

  @override
  Future<void> wipeOfflineScope({required String scope}) async {}

  @override
  Future<Uint8List> buildBulkRentLedgerPdf({
    required String reportJson,
    required Uint8List fontRegularBytes,
    required Uint8List fontBoldBytes,
  }) async => Uint8List(0);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    HostelRustBridge.overrideForTesting(null);
  });

  test(
    'instance.ping returns versioned hostel_core health status on native host',
    () async {
      final result = await HostelRustBridge.instance.ping();
      expect(HostelRustBridge.instance.isNativeAvailable, isTrue);
      expect(result, startsWith('hostel_core:ok:'));
    },
  );

  test(
    'overrideForTesting swaps in fake HostelRustApi and restores cleanly',
    () async {
      final fake = _FakeHostelRustApi('hostel_core:fake:0.0.1');
      HostelRustBridge.overrideForTesting(fake);

      expect(identical(HostelRustBridge.instance, fake), isTrue);
      expect(HostelRustBridge.instance.isNativeAvailable, isFalse);
      expect(await HostelRustBridge.instance.ping(), 'hostel_core:fake:0.0.1');

      HostelRustBridge.overrideForTesting(null);
      expect(identical(HostelRustBridge.instance, fake), isFalse);
    },
  );

  test(
    'optimizeAvatarPng rejects payloads over maxAvatarInputBytes before FFI',
    () async {
      final oversized = Uint8List(maxAvatarInputBytes + 1);
      await expectLater(
        () => HostelRustBridge.instance.optimizeAvatarPng(oversized),
        throwsA(isA<ArgumentError>()),
      );
    },
  );

  test('verifySignedQr rejects oversized tokens over maxSignedQrTokenBytes before FFI', () async {
    final oversized = 'SN2.${'A' * maxSignedQrTokenBytes}.sig';
    final outcome = await HostelRustBridge.instance.verifySignedQr(
      token: oversized,
      keys: const [],
      nowUnixS: 1760000000,
    );
    expect(outcome.valid, isFalse);
    expect(outcome.reason, 'malformed');
  });

  test('decodeLumaFrame validates bounds before FFI and decodes blank frame as null', () async {
    await expectLater(
      () => HostelRustBridge.instance.decodeLumaFrame(
        Uint8List(0),
        width: 0,
        height: 4,
        rowStride: 4,
      ),
      throwsA(isA<ArgumentError>()),
    );
    await expectLater(
      () => HostelRustBridge.instance.decodeLumaFrame(
        Uint8List(10),
        width: 16,
        height: 4,
        rowStride: 15,
      ),
      throwsA(isA<ArgumentError>()),
    );
    await expectLater(
      () => HostelRustBridge.instance.decodeLumaFrame(
        Uint8List(3 * 32 + 15),
        width: 16,
        height: 4,
        rowStride: 32,
      ),
      throwsA(isA<ArgumentError>()),
    );
    final blank = await HostelRustBridge.instance.decodeLumaFrame(
      Uint8List.fromList(List<int>.filled(64 * 64, 255)),
      width: 64,
      height: 64,
      rowStride: 64,
    );
    expect(blank, isNull);
  });

  test('initOfflineStore validates key format before crossing FFI', () async {
    await expectLater(
      () => HostelRustBridge.instance.initOfflineStore(
        dbPath: '/tmp/test.db',
        hexKey: 'not-a-valid-key',
        accountScope: 'scope-a',
      ),
      throwsA(isA<ArgumentError>()),
    );
  });

  test('buildBulkRentLedgerPdf validates bounds before FFI and generates valid PDF natively', () async {
    await expectLater(
      () => HostelRustBridge.instance.buildBulkRentLedgerPdf(
        reportJson: '   ',
        fontRegularBytes: Uint8List.fromList([1]),
        fontBoldBytes: Uint8List.fromList([1]),
      ),
      throwsA(isA<ArgumentError>()),
    );
    await expectLater(
      () => HostelRustBridge.instance.buildBulkRentLedgerPdf(
        reportJson: '{}',
        fontRegularBytes: Uint8List(0),
        fontBoldBytes: Uint8List.fromList([1]),
      ),
      throwsA(isA<ArgumentError>()),
    );
    await expectLater(
      () => HostelRustBridge.instance.buildBulkRentLedgerPdf(
        reportJson: '{}',
        fontRegularBytes: Uint8List(maxBulkPdfFontBytes + 1),
        fontBoldBytes: Uint8List.fromList([1]),
      ),
      throwsA(isA<ArgumentError>()),
    );

    final regularData = await rootBundle.load(
      'assets/fonts/NotoSans-Regular.ttf',
    );
    final boldData = await rootBundle.load('assets/fonts/NotoSans-Bold.ttf');
    final regularBytes = regularData.buffer.asUint8List(
      regularData.offsetInBytes,
      regularData.lengthInBytes,
    );
    final boldBytes = boldData.buffer.asUint8List(
      boldData.offsetInBytes,
      boldData.lengthInBytes,
    );

    final reportJson = jsonEncode({
      'title': "Sabari's Nest Hostel",
      'month_label': 'December 2026',
      'generated_at': '20 Dec 2026, 09:00 AM',
      'summary': {
        'collected_display': '\u20B98,500',
        'paid_count': 1,
        'pending_display': '\u20B90',
        'pending_count': 0,
        'expected_display': '\u20B98,500',
        'recovery_pct': '100.0',
        'residents_count': 1,
        'unbilled_count': 0,
      },
      'rows': [
        {
          'room_bed': '101 / 1',
          'resident': 'Asha Devi',
          'status': 'Paid',
          'billed': '\u20B98,500',
          'paid': '\u20B98,500',
          'balance': '\u20B90',
          'method_ref': 'UPI · UTR123456',
        },
      ],
    });

    final pdf = await HostelRustBridge.instance.buildBulkRentLedgerPdf(
      reportJson: reportJson,
      fontRegularBytes: regularBytes,
      fontBoldBytes: boldBytes,
    );
    expect(ascii.decode(pdf.take(5).toList()), '%PDF-');
    expect(latin1.decode(pdf.sublist(pdf.length - 32)), contains('%%EOF'));
  });
}
