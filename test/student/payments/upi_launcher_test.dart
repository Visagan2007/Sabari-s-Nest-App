import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/student/payments/payment_config.dart';
import 'package:hostel_admin/student/payments/upi_launcher.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const urlLauncherChannel = MethodChannel('plugins.flutter.io/url_launcher');

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(urlLauncherChannel, null);
  });

  test('UpiLauncher.isSupported matches mobile platforms only', () {
    for (final entry in {
      TargetPlatform.android: true,
      TargetPlatform.iOS: true,
      TargetPlatform.windows: false,
      TargetPlatform.macOS: false,
      TargetPlatform.linux: false,
    }.entries) {
      debugDefaultTargetPlatformOverride = entry.key;
      expect(UpiLauncher.isSupported, entry.value, reason: '${entry.key}');
    }
  });

  test('unsupported desktop platform returns unsupportedPlatform without calling channel', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    var channelCalls = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(urlLauncherChannel, (_) async {
          channelCalls++;
          return true;
        });

    const request = UpiPaymentRequest(amount: 1200, note: 'October Rent');
    final result = await UpiLauncher.launch(UpiApp.gpay, request);
    expect(result, UpiLaunchResult.unsupportedPlatform);
    expect(channelCalls, 0);
  });

  test('launch succeeds directly, falls back to generic upi:// once, and handles plugin exceptions', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final launchedUrls = <String>[];
    late Future<bool> Function(String url) handler;

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(urlLauncherChannel, (call) async {
          if (call.method == 'launch' || call.method == 'launchUrl') {
            final args = call.arguments as Map<dynamic, dynamic>;
            final url = args['url'] as String;
            launchedUrls.add(url);
            return handler(url);
          }
          return true;
        });

    const request = UpiPaymentRequest(
      amount: 1500,
      note: 'Rent',
      reference: 'INV-1234',
    );

    // 1) Primary app scheme succeeds -> single call, no generic fallback.
    handler = (url) async => true;
    expect(
      await UpiLauncher.launch(UpiApp.gpay, request),
      UpiLaunchResult.launched,
    );
    expect(launchedUrls, [startsWith('tez://upi/pay?')]);

    // 2) Primary throws PlatformException, generic upi:// succeeds -> 2 calls.
    launchedUrls.clear();
    handler = (url) async {
      if (url.startsWith('tez://')) {
        throw PlatformException(code: 'ACTIVITY_NOT_FOUND');
      }
      return true;
    };
    expect(
      await UpiLauncher.launch(UpiApp.gpay, request),
      UpiLaunchResult.launched,
    );
    expect(launchedUrls, [
      startsWith('tez://upi/pay?'),
      startsWith('upi://pay?'),
    ]);

    // 3) Both primary and fallback throw MissingPluginException -> appNotFound.
    launchedUrls.clear();
    handler = (_) async => throw MissingPluginException('unregistered');
    expect(
      await UpiLauncher.launch(UpiApp.phonePe, request),
      UpiLaunchResult.appNotFound,
    );
    expect(launchedUrls, [
      startsWith('phonepe://pay?'),
      startsWith('upi://pay?'),
    ]);

    // 4) UpiApp.any failure attempts generic upi:// only once.
    launchedUrls.clear();
    handler = (_) async => false;
    expect(
      await UpiLauncher.launch(UpiApp.any, request),
      UpiLaunchResult.appNotFound,
    );
    expect(launchedUrls, hasLength(1));
    expect(launchedUrls.single, startsWith('upi://pay?'));
  });

  test(
    'HostelPaymentConfig and UpiPaymentRequest merchant/label invariants',
    () {
      expect(HostelPaymentConfig.payeeName, isNotEmpty);
      expect(HostelPaymentConfig.ifsc, isNotEmpty);
      expect(HostelPaymentConfig.bankBranch, isNotEmpty);
      expect(HostelPaymentConfig.merchantCode, isNull);

      // With merchantCode == null, transaction reference `tr` and `mc` are omitted.
      const request = UpiPaymentRequest(
        amount: 500,
        note: 'Hostel Rent',
        reference: 'INV-ABCDEF12',
      );
      final uri = Uri.parse(request.upiLink);
      expect(uri.queryParameters.containsKey('mc'), isFalse);
      expect(uri.queryParameters.containsKey('tr'), isFalse);
      expect(uri.queryParameters['pa'], HostelPaymentConfig.upiId);
      expect(uri.queryParameters['pn'], HostelPaymentConfig.payeeName);

      expect(UpiApp.gpay.label, 'Google Pay');
      expect(UpiApp.gpay.shortLabel, 'GPay');
      expect(UpiApp.any.shortLabel, 'Any UPI');
    },
  );
}
