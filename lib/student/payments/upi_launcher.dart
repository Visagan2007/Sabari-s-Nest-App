import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'payment_config.dart';
import 'payments_models.dart';

enum UpiApp {
  gpay('Google Pay', 'GPay'),
  phonePe('PhonePe', 'PhonePe'),
  paytm('Paytm', 'Paytm'),
  any('Any UPI app', 'Any UPI');

  const UpiApp(this.label, this.shortLabel);
  final String label;
  final String shortLabel;
}

enum UpiLaunchResult { launched, appNotFound, unsupportedPlatform }

/// An NPCI-format UPI payment request (`upi://pay?pa=…&pn=…&am=…`).
@immutable
class UpiPaymentRequest {
  const UpiPaymentRequest({
    required this.amount,
    required this.note,
    this.reference,
  });

  final num amount;
  final String note;

  /// Optional transaction reference (`tr`). Only sent for merchant VPAs.
  final String? reference;

  static final RegExp _controlChars = RegExp(r'[\x00-\x1F\x7F]');

  String get query {
    if (!amount.isFinite || amount <= 0) {
      throw ArgumentError.value(
        amount,
        'amount',
        'Must be finite and positive.',
      );
    }
    final paise = Money.toPaise(amount);
    if (paise <= 0) {
      throw ArgumentError.value(
        amount,
        'amount',
        'Must be at least one paise.',
      );
    }
    final amountText = (paise / 100).toStringAsFixed(2);
    // Encode with %20 (not '+', which some UPI apps render literally) and keep
    // '@' readable in the VPA — a few apps fail to decode '%40' in `pa`.
    String enc(String v) => Uri.encodeComponent(v).replaceAll('%40', '@');
    final cleanNote = this.note.replaceAll(_controlChars, ' ').trim();
    final note = String.fromCharCodes(cleanNote.runes.take(50));
    final mc = HostelPaymentConfig.merchantCode;
    final cleanReference = reference?.replaceAll(_controlChars, '').trim();
    final params = <String, String>{
      'pa': HostelPaymentConfig.upiId,
      'pn': HostelPaymentConfig.payeeName,
      'am': amountText,
      'cu': 'INR',
      if (note.isNotEmpty) 'tn': note,
      'mc': ?mc,
      if (mc != null && cleanReference != null && cleanReference.isNotEmpty)
        'tr': cleanReference,
    };
    return params.entries.map((e) => '${e.key}=${enc(e.value)}').join('&');
  }

  /// Canonical NPCI link — opens the OS chooser and is what the QR encodes.
  String get upiLink => 'upi://pay?$query';

  Uri uriFor(UpiApp app, TargetPlatform platform) {
    switch (app) {
      case UpiApp.gpay:
        return Uri.parse(
          platform == TargetPlatform.iOS
              ? 'gpay://upi/pay?$query'
              : 'tez://upi/pay?$query',
        );
      case UpiApp.phonePe:
        return Uri.parse('phonepe://pay?$query');
      case UpiApp.paytm:
        return Uri.parse('paytmmp://pay?$query');
      case UpiApp.any:
        return Uri.parse(upiLink);
    }
  }
}

/// Launches UPI apps via deep-link intents.
///
/// Intents only *initiate* a payment — there is no reliable result callback —
/// so the app must never mark an invoice paid client-side. Confirmation comes
/// from the admin / bank reconciliation, which reaches this screen through
/// realtime.
abstract final class UpiLauncher {
  /// UPI intents exist only on Android / iOS (including mobile browsers).
  static bool get isSupported =>
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;

  static Future<UpiLaunchResult> launch(
    UpiApp app,
    UpiPaymentRequest request,
  ) async {
    if (!isSupported) return UpiLaunchResult.unsupportedPlatform;

    if (await _tryLaunch(request.uriFor(app, defaultTargetPlatform))) {
      return UpiLaunchResult.launched;
    }
    // Preferred app missing (or its scheme changed): fall back to the generic
    // `upi://` chooser so any installed UPI app can still take the payment.
    if (app != UpiApp.any && await _tryLaunch(Uri.parse(request.upiLink))) {
      return UpiLaunchResult.launched;
    }
    return UpiLaunchResult.appNotFound;
  }

  static Future<bool> _tryLaunch(Uri uri) async {
    try {
      // Not `externalNonBrowserApplication`: on iOS that means
      // "universal links only", which rejects custom schemes like `upi://`.
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}
