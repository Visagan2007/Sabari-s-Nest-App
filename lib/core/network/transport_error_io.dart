import 'dart:io';

bool isSocketFailure(Object error) =>
    error is SocketException || error is TlsException || error is HttpException;
