import 'dart:typed_data';

import 'api/csv_export.dart' as csv_export_api;
import 'api/scanner.dart' as scanner_api;
import 'hostel_rust_bridge.dart';

/// Validates encoded avatar bytes against [maxAvatarInputBytes].
void _validateAvatarPngBytes(Uint8List bytes) {
  if (bytes.length > maxAvatarInputBytes) {
    throw ArgumentError.value(
      bytes.length,
      'bytes.length',
      'Avatar input exceeds $maxAvatarInputBytes bytes.',
    );
  }
}

void _validateAvatarPairDimensions(int maxDimension, int thumbDimension) {
  if (maxDimension < 64 || maxDimension > 1024) {
    throw ArgumentError.value(
      maxDimension,
      'maxDimension',
      'Avatar maxDimension must be in 64..1024.',
    );
  }
  if (thumbDimension < 32 || thumbDimension > maxDimension) {
    throw ArgumentError.value(
      thumbDimension,
      'thumbDimension',
      'Avatar thumbDimension must be in 32..$maxDimension.',
    );
  }
}

/// Validates raw RGBA8888 avatar dimensions, target output dimensions, and buffer length.
void validateAvatarRgbaArgs({
  required Uint8List rgbaBytes,
  required int width,
  required int height,
  required int maxDimension,
  required int thumbDimension,
}) {
  if (width <= 0 || width > maxAvatarDimension) {
    throw ArgumentError.value(
      width,
      'width',
      'Avatar width must be in 1..$maxAvatarDimension.',
    );
  }
  if (height <= 0 || height > maxAvatarDimension) {
    throw ArgumentError.value(
      height,
      'height',
      'Avatar height must be in 1..$maxAvatarDimension.',
    );
  }
  _validateAvatarPairDimensions(maxDimension, thumbDimension);
  if (rgbaBytes.isEmpty || rgbaBytes.length > maxAvatarRgbaBytes) {
    throw ArgumentError.value(
      rgbaBytes.length,
      'rgbaBytes.length',
      'Avatar RGBA buffer must be in 1..$maxAvatarRgbaBytes bytes.',
    );
  }
  final expectedLen = width * height * 4;
  if (rgbaBytes.length != expectedLen) {
    throw ArgumentError.value(
      rgbaBytes.length,
      'rgbaBytes.length',
      'Avatar RGBA buffer length must equal $expectedLen bytes for ${width}x$height.',
    );
  }
}

/// Validates encoded avatar bytes and target full/thumbnail dimensions.
void validateAvatarPngPairArgs(
  Uint8List bytes, {
  required int maxDimension,
  required int thumbDimension,
}) {
  _validateAvatarPngBytes(bytes);
  _validateAvatarPairDimensions(maxDimension, thumbDimension);
}

void _validateBarcodeFrameDimensions(int width, int height) {
  if (width <= 0 || width > maxBarcodeFrameDimension) {
    throw ArgumentError.value(
      width,
      'width',
      'Frame width must be in 1..$maxBarcodeFrameDimension.',
    );
  }
  if (height <= 0 || height > maxBarcodeFrameDimension) {
    throw ArgumentError.value(
      height,
      'height',
      'Frame height must be in 1..$maxBarcodeFrameDimension.',
    );
  }
}

/// Validates an 8-bit grayscale camera frame buffer, dimensions, and row stride.
void validateDecodeLumaArgs(
  Uint8List lumaBytes, {
  required int width,
  required int height,
  required int rowStride,
}) {
  _validateBarcodeFrameDimensions(width, height);
  if (rowStride < width || rowStride > maxBarcodeFrameBytes) {
    throw ArgumentError.value(
      rowStride,
      'rowStride',
      'Row stride must be >= width and <= $maxBarcodeFrameBytes.',
    );
  }
  if (lumaBytes.length > maxBarcodeFrameBytes) {
    throw ArgumentError.value(
      lumaBytes.length,
      'lumaBytes.length',
      'Frame buffer exceeds $maxBarcodeFrameBytes bytes.',
    );
  }
  final minRequired = (height - 1) * rowStride + width;
  if (lumaBytes.length < minRequired) {
    throw ArgumentError.value(
      lumaBytes.length,
      'lumaBytes.length',
      'Frame buffer is shorter than required $minRequired bytes.',
    );
  }
}

/// Validates a BGRA8888 camera frame buffer, row stride, and optional crop bounds.
scanner_api.ScanCropRect? validateDecodeBgraArgs(
  Uint8List bgraBytes, {
  required int width,
  required int height,
  required int rowStride,
  int? cropLeft,
  int? cropTop,
  int? cropWidth,
  int? cropHeight,
}) {
  _validateBarcodeFrameDimensions(width, height);
  final rowBytes = width * 4;
  if (rowStride < rowBytes || rowStride > maxBgraFrameBytes) {
    throw ArgumentError.value(
      rowStride,
      'rowStride',
      'Row stride must be >= width * 4 ($rowBytes) and <= $maxBgraFrameBytes.',
    );
  }
  if (bgraBytes.length > maxBgraFrameBytes) {
    throw ArgumentError.value(
      bgraBytes.length,
      'bgraBytes.length',
      'BGRA frame buffer exceeds $maxBgraFrameBytes bytes.',
    );
  }
  final minRequired = (height - 1) * rowStride + rowBytes;
  if (bgraBytes.length < minRequired) {
    throw ArgumentError.value(
      bgraBytes.length,
      'bgraBytes.length',
      'BGRA frame buffer is shorter than required $minRequired bytes.',
    );
  }
  final hasAnyCrop =
      cropLeft != null ||
      cropTop != null ||
      cropWidth != null ||
      cropHeight != null;
  final hasAllCrop =
      cropLeft != null &&
      cropTop != null &&
      cropWidth != null &&
      cropHeight != null;
  if (hasAnyCrop && !hasAllCrop) {
    throw ArgumentError(
      'All crop rectangle parameters (cropLeft, cropTop, cropWidth, cropHeight) must be provided together.',
    );
  }
  if (!hasAllCrop) {
    return null;
  }
  if (cropLeft < 0 || cropTop < 0 || cropWidth <= 0 || cropHeight <= 0) {
    throw ArgumentError(
      'Crop origin must be >= 0 and crop dimensions must be > 0.',
    );
  }
  if (cropLeft + cropWidth > width || cropTop + cropHeight > height) {
    throw ArgumentError('Crop rectangle exceeds camera frame bounds.');
  }
  return scanner_api.ScanCropRect(
    left: cropLeft,
    top: cropTop,
    width: cropWidth,
    height: cropHeight,
  );
}

void _validatePdfArgs({
  required String jsonPayload,
  required String jsonArgName,
  required String pdfLabel,
  required int maxJsonBytes,
  required Uint8List fontRegularBytes,
  required Uint8List fontBoldBytes,
}) {
  if (jsonPayload.trim().isEmpty) {
    throw ArgumentError.value(
      jsonPayload.length,
      jsonArgName,
      '$pdfLabel JSON cannot be empty.',
    );
  }
  if (jsonPayload.length > maxJsonBytes ||
      (jsonPayload.length > maxJsonBytes ~/ 3 &&
          _exactUtf8ByteLength(jsonPayload) > maxJsonBytes)) {
    throw ArgumentError.value(
      jsonPayload.length,
      '$jsonArgName.length',
      '$pdfLabel JSON exceeds $maxJsonBytes bytes.',
    );
  }
  if (fontRegularBytes.isEmpty ||
      fontRegularBytes.length > maxBulkPdfFontBytes) {
    throw ArgumentError.value(
      fontRegularBytes.length,
      'fontRegularBytes.length',
      'Regular font buffer must be in 1..$maxBulkPdfFontBytes bytes.',
    );
  }
  if (fontBoldBytes.isEmpty || fontBoldBytes.length > maxBulkPdfFontBytes) {
    throw ArgumentError.value(
      fontBoldBytes.length,
      'fontBoldBytes.length',
      'Bold font buffer must be in 1..$maxBulkPdfFontBytes bytes.',
    );
  }
}

/// Validates bulk rent ledger report JSON and embedded font buffers.
void validateBulkRentLedgerPdfArgs({
  required String reportJson,
  required Uint8List fontRegularBytes,
  required Uint8List fontBoldBytes,
}) {
  _validatePdfArgs(
    jsonPayload: reportJson,
    jsonArgName: 'reportJson',
    pdfLabel: 'Bulk PDF report',
    maxJsonBytes: maxBulkPdfJsonBytes,
    fontRegularBytes: fontRegularBytes,
    fontBoldBytes: fontBoldBytes,
  );
}

/// Validates receipt PDF JSON and embedded font buffers.
void validateReceiptPdfArgs({
  required String receiptJson,
  required Uint8List fontRegularBytes,
  required Uint8List fontBoldBytes,
}) {
  _validatePdfArgs(
    jsonPayload: receiptJson,
    jsonArgName: 'receiptJson',
    pdfLabel: 'Receipt PDF',
    maxJsonBytes: maxReceiptPdfJsonBytes,
    fontRegularBytes: fontRegularBytes,
    fontBoldBytes: fontBoldBytes,
  );
}

int _exactUtf8ByteLength(String value) {
  var bytes = 0;
  final len = value.length;
  for (var i = 0; i < len; i++) {
    final unit = value.codeUnitAt(i);
    if (unit <= 0x7F) {
      bytes += 1;
    } else if (unit <= 0x7FF) {
      bytes += 2;
    } else if (unit >= 0xD800 && unit <= 0xDBFF && i + 1 < len) {
      final next = value.codeUnitAt(i + 1);
      if (next >= 0xDC00 && next <= 0xDFFF) {
        bytes += 4;
        i++;
        continue;
      }
      bytes += 3;
    } else {
      bytes += 3;
    }
  }
  return bytes;
}

int _utf8ByteLength(String value, int limit) {
  if (value.length * 3 <= limit) {
    return value.length;
  }
  return _exactUtf8ByteLength(value);
}

void _validateNonBlankField(String value, int maxBytes, String name) {
  if (value.trim().isEmpty) {
    throw ArgumentError.value(value, name, '$name must be non-empty.');
  }
  if (value.contains('\u0000')) {
    throw ArgumentError.value(value, name, '$name contains invalid NUL byte.');
  }
  if (_utf8ByteLength(value, maxBytes) > maxBytes) {
    throw ArgumentError.value(
      value.length,
      '$name.length',
      '$name exceeds $maxBytes bytes.',
    );
  }
}

/// Validates offline store scope and collection bounds before crossing FFI.
void validateOfflineScopeAndCollection({
  required String scope,
  required String collection,
}) {
  _validateNonBlankField(scope, 4096, 'scope');
  _validateNonBlankField(collection, 256, 'collection');
}

/// Validates offline store scope, collection, and record ID bounds before crossing FFI.
void validateOfflineRecordKey({
  required String scope,
  required String collection,
  required String recordId,
}) {
  validateOfflineScopeAndCollection(scope: scope, collection: collection);
  _validateNonBlankField(recordId, 512, 'recordId');
}

/// Validates typed offline store upsert batch bounds before crossing FFI.
void validateOfflineRecordBatch({
  required String scope,
  required String collection,
  required List<OfflineRecordInput> rows,
}) {
  validateOfflineScopeAndCollection(scope: scope, collection: collection);
  if (rows.length > maxOfflineBatchRows) {
    throw ArgumentError.value(
      rows.length,
      'rows.length',
      'Batch row count exceeds $maxOfflineBatchRows rows.',
    );
  }
  var worstCaseBytes = 0;
  for (final row in rows) {
    _validateNonBlankField(row.id, 512, 'row.id');
    if (row.searchText.contains('\u0000') ||
        row.payloadJson.contains('\u0000')) {
      throw ArgumentError('Offline record fields cannot contain NUL bytes.');
    }
    worstCaseBytes +=
        (row.id.length + row.searchText.length + row.payloadJson.length) * 3;
  }
  if (worstCaseBytes > maxOfflineBatchBytes) {
    var exactBytes = 0;
    for (final row in rows) {
      exactBytes +=
          _exactUtf8ByteLength(row.id) +
          _exactUtf8ByteLength(row.searchText) +
          _exactUtf8ByteLength(row.payloadJson);
      if (exactBytes > maxOfflineBatchBytes) {
        throw ArgumentError.value(
          exactBytes,
          'rows',
          'Batch payload exceeds $maxOfflineBatchBytes bytes.',
        );
      }
    }
  }
}

/// Validates rent ledger CSV row count and aggregate UTF-8 byte budget before crossing FFI/WASM.
void validateRentLedgerCsvRows(List<LedgerCsvRowInput> rows) {
  if (rows.length > maxCsvExportRows) {
    throw ArgumentError.value(
      rows.length,
      'rows.length',
      'CSV export row count exceeds $maxCsvExportRows rows.',
    );
  }
  var worstCaseBytes = 0;
  for (final row in rows) {
    final utf16Units =
        row.roomNo.length +
        row.bedNo.length +
        row.residentId.length +
        row.residentName.length +
        row.monthYear.length +
        row.status.length +
        row.amountDue.length +
        row.amountPaid.length +
        row.dueDate.length +
        row.paymentMethod.length +
        row.upiReference.length;
    worstCaseBytes += utf16Units * 3;
  }
  if (worstCaseBytes > maxCsvExportBytes) {
    var exactBytes = 0;
    for (final row in rows) {
      exactBytes +=
          _exactUtf8ByteLength(row.roomNo) +
          _exactUtf8ByteLength(row.bedNo) +
          _exactUtf8ByteLength(row.residentId) +
          _exactUtf8ByteLength(row.residentName) +
          _exactUtf8ByteLength(row.monthYear) +
          _exactUtf8ByteLength(row.status) +
          _exactUtf8ByteLength(row.amountDue) +
          _exactUtf8ByteLength(row.amountPaid) +
          _exactUtf8ByteLength(row.dueDate) +
          _exactUtf8ByteLength(row.paymentMethod) +
          _exactUtf8ByteLength(row.upiReference);
      if (exactBytes > maxCsvExportBytes) {
        throw ArgumentError.value(
          exactBytes,
          'rows',
          'CSV export payload exceeds $maxCsvExportBytes bytes.',
        );
      }
    }
  }
}

/// Validates and maps [LedgerCsvRowInput] rows into generated FRB CSV row structs.
List<csv_export_api.LedgerCsvRowInput> validateAndMapRentLedgerCsvRows(
  List<LedgerCsvRowInput> rows,
) {
  validateRentLedgerCsvRows(rows);
  return [
    for (final row in rows)
      csv_export_api.LedgerCsvRowInput(
        roomNo: row.roomNo,
        bedNo: row.bedNo,
        residentId: row.residentId,
        residentName: row.residentName,
        monthYear: row.monthYear,
        status: row.status,
        amountDue: row.amountDue,
        amountPaid: row.amountPaid,
        dueDate: row.dueDate,
        paymentMethod: row.paymentMethod,
        upiReference: row.upiReference,
      ),
  ];
}
