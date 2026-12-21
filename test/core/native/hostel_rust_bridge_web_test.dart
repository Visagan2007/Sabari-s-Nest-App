import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/native/api/csv_export.dart' as csv_export_api;
import 'package:hostel_admin/core/native/frb_generated.dart';
import 'package:hostel_admin/core/native/hostel_rust_bridge.dart';
import 'package:hostel_admin/core/native/hostel_rust_bridge_web.dart'
    as web_bridge;

class _FakeCoreApi implements HostelRustCoreApi {
  _FakeCoreApi({this.csvResult = 'csv-ok\r\n'});

  final String csvResult;
  List<csv_export_api.LedgerCsvRowInput>? lastExportedCsvRows;

  @override
  Future<void> crateApiInitApp() async {}

  @override
  Future<String> crateApiCsvExportExportRentLedgerCsv({
    required List<csv_export_api.LedgerCsvRowInput> rows,
  }) async {
    lastExportedCsvRows = rows;
    return csvResult;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  tearDown(() {
    if (HostelRustCore.instance.initialized) {
      HostelRustCore.dispose();
    }
  });

  test('ensureComputeAvailable stays false on repeated calls after init failure even if initialized became true', () async {
    var initCalls = 0;
    final api = web_bridge.createWebHostelRustApiForTesting(
      initCore: () async {
        initCalls++;
        // Simulate BaseEntrypoint.initImpl setting initialized=true before
        // executeRustInitializers() fails.
        HostelRustCore.initMock(api: _FakeCoreApi());
        throw StateError('Simulated init_app failure');
      },
    );

    expect(api.isNativeAvailable, isFalse);
    expect(api.isOfflineStoreAvailable, isFalse);
    expect(api.isComputeAvailable, isFalse);

    expect(await api.ensureComputeAvailable(), isFalse);
    expect(api.isComputeAvailable, isFalse);
    expect(HostelRustCore.instance.initialized, isFalse);
    expect(initCalls, 1);

    expect(await api.ensureComputeAvailable(), isFalse);
    expect(api.isComputeAvailable, isFalse);
    expect(initCalls, 1);

    // Even if something initializes FRB externally afterwards, a failed
    // web instance must not flip back to ready.
    HostelRustCore.initMock(api: _FakeCoreApi());
    expect(await api.ensureComputeAvailable(), isFalse);
    expect(api.isComputeAvailable, isFalse);
    expect(await api.ping(), 'hostel_core:web-unavailable');
    final qr = await api.verifySignedQr(
      token: 'SN2.payload.sig',
      keys: const [],
      nowUnixS: 1760000000,
    );
    expect(qr.valid, isFalse);
    expect(qr.reason, 'native_unavailable');
    expect(
      await api.upsertOfflineRecordsTyped(
        scope: 'scope-web',
        collection: 'student_read_cache',
        rows: const [
          OfflineRecordInput(
            id: 'room',
            searchText: 'room',
            payloadJson: '{}',
            updatedAtMs: 1,
          ),
        ],
      ),
      0,
    );
    expect(
      await api.searchOfflineRecordsTyped(
        scope: 'scope-web',
        collection: 'student_read_cache',
        query: 'room',
      ),
      isEmpty,
    );
    expect(
      await api.getOfflineRecordExact(
        scope: 'scope-web',
        collection: 'student_read_cache',
        recordId: 'room',
      ),
      isNull,
    );
    await api.deleteOfflineRecord(
      scope: 'scope-web',
      collection: 'student_read_cache',
      recordId: 'room',
    );
    await expectLater(
      () => api.exportRentLedgerCsv(const []),
      throwsUnsupportedError,
    );
  });

  test('ensureComputeAvailable stays false after init timeout even when delayed init resolves later', () async {
    var initCalls = 0;
    final blocker = Completer<void>();
    final api = web_bridge.createWebHostelRustApiForTesting(
      initTimeout: const Duration(milliseconds: 20),
      initCore: () async {
        initCalls++;
        await blocker.future;
        HostelRustCore.initMock(api: _FakeCoreApi());
      },
    );

    expect(await api.ensureComputeAvailable(), isFalse);
    expect(api.isComputeAvailable, isFalse);

    blocker.complete();
    await Future<void>.delayed(const Duration(milliseconds: 10));

    expect(HostelRustCore.instance.initialized, isFalse);
    expect(await api.ensureComputeAvailable(), isFalse);
    expect(api.isComputeAvailable, isFalse);
    expect(initCalls, 1);
  });

  test('ensureComputeAvailable honors pre-initialized mock and deduplicates concurrent inits', () async {
    HostelRustCore.initMock(api: _FakeCoreApi());
    final preInitApi = web_bridge.createWebHostelRustApiForTesting(
      initCore: () async => throw StateError('should not run'),
    );
    expect(await preInitApi.ensureComputeAvailable(), isTrue);
    expect(preInitApi.isComputeAvailable, isTrue);

    HostelRustCore.dispose();

    var initCalls = 0;
    final gate = Completer<void>();
    final liveApi = web_bridge.createWebHostelRustApiForTesting(
      initCore: () async {
        initCalls++;
        await gate.future;
      },
    );

    final f1 = liveApi.ensureComputeAvailable();
    final f2 = liveApi.ensureComputeAvailable();
    gate.complete();
    expect(await Future.wait([f1, f2]), [true, true]);
    expect(liveApi.isComputeAvailable, isTrue);
    expect(initCalls, 1);
  });

  test('exportRentLedgerCsv validates bounds, throws UnsupportedError when WASM unavailable, and delegates when initialized', () async {
    final failedApi = web_bridge.createWebHostelRustApiForTesting(
      initCore: () async => throw StateError('wasm failed'),
    );
    const sampleRow = LedgerCsvRowInput(
      roomNo: '101',
      bedNo: '1',
      residentId: 'res-1',
      residentName: '=SUM(1,2)',
      monthYear: 'December 2026',
      status: 'pending',
      amountDue: '8500.00',
      amountPaid: '0.00',
      dueDate: '2026-12-08',
      paymentMethod: 'upi',
      upiReference: 'UTR123',
    );
    await expectLater(
      () => failedApi.exportRentLedgerCsv(
        List<LedgerCsvRowInput>.filled(maxCsvExportRows + 1, sampleRow),
      ),
      throwsArgumentError,
    );
    await expectLater(
      () => failedApi.exportRentLedgerCsv(const [sampleRow]),
      throwsUnsupportedError,
    );

    final coreApi = _FakeCoreApi(csvResult: 'header\r\nrow1\r\n');
    final readyApi = web_bridge.createWebHostelRustApiForTesting(
      initCore: () async {
        HostelRustCore.initMock(api: coreApi);
      },
    );
    final result = await readyApi.exportRentLedgerCsv(const [sampleRow]);
    expect(result, 'header\r\nrow1\r\n');
    expect(readyApi.isComputeAvailable, isTrue);
    expect(coreApi.lastExportedCsvRows, hasLength(1));
    expect(coreApi.lastExportedCsvRows!.single.residentName, '=SUM(1,2)');
    expect(coreApi.lastExportedCsvRows!.single.upiReference, 'UTR123');
  });
}
