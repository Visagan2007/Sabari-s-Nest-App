/// Web relies on clipboard copy/export rather than writing local `dart:io` files.
Future<String?> savePlatformCsvExportFile({
  required String filename,
  required String csvContent,
}) async => null;
