import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/network/external_uri.dart';

void main() {
  test('accepts HTTPS image and signed URLs without rewriting query data', () {
    const url = 'https://example.com/avatar.png?token=fixture%2Bvalue';
    expect(parseHttpsUri(url)?.toString(), url);
    expect(
      parseHttpsUri('  https://example.com/image.png  ')?.host,
      'example.com',
    );
    expect(parseHttpsUri('HTTPS://example.com/path')?.scheme, 'https');
    expect(parseHttpsUri('https://[::1]/path')?.host, '::1');
    final withPort = parseHttpsUri('https://example.com:8443/path');
    expect(withPort?.host, 'example.com');
    expect(withPort?.port, 8443);
  });

  test('rejects insecure, relative, credentialed and malformed URLs', () {
    for (final value in <Object?>[
      null,
      123,
      '',
      '   ',
      '/avatar.png',
      'http://example.com/avatar.png',
      'javascript:alert(1)',
      'https:///avatar.png',
      'https://user:password@example.com/avatar.png',
      'https://example.com/a\nb.png',
      'https://example.com/a\rb.png',
      'https://example.com/a\tb.png',
      'https://example.com/a\x00b.png',
      'https://example.com/a\x7fb.png',
      'https://example.com/a b.png',
      'https://[broken',
    ]) {
      expect(parseHttpsUri(value), isNull, reason: '$value');
    }
  });
}
