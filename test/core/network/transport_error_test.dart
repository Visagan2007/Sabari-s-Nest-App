import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/network/transport_error.dart';
import 'package:hostel_admin/core/network/transport_error_stub.dart' as stub;
import 'package:http/http.dart' as http;

void main() {
  test(
    'isSocketFailure recognizes dart:io socket and transport exceptions',
    () {
      expect(
        isSocketFailure(const SocketException('Connection refused')),
        isTrue,
      );
      expect(isSocketFailure(const TlsException('Handshake failed')), isTrue);
      expect(isSocketFailure(const HttpException('Connection closed')), isTrue);

      expect(isSocketFailure(StateError('unexpected')), isFalse);
      expect(isSocketFailure(const FormatException('bad payload')), isFalse);
      expect(isSocketFailure(TimeoutException('timed out')), isFalse);
      expect(isSocketFailure(http.ClientException('client failed')), isFalse);
      expect(isSocketFailure(Object()), isFalse);
    },
  );

  test(
    'stub isSocketFailure returns false for all errors on non-io targets',
    () {
      expect(
        stub.isSocketFailure(const SocketException('Connection refused')),
        isFalse,
      );
      expect(
        stub.isSocketFailure(const TlsException('Handshake failed')),
        isFalse,
      );
      expect(
        stub.isSocketFailure(const HttpException('Connection closed')),
        isFalse,
      );
      expect(stub.isSocketFailure(StateError('unexpected')), isFalse);
    },
  );
}
