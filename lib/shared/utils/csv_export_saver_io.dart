import 'dart:io';

import 'package:path_provider/path_provider.dart';

final RegExp _unsafeCsvFilenameCharsPattern = RegExp(r'[^a-zA-Z0-9._-]');
final RegExp _dotsOnlyPattern = RegExp(r'^\.+$');

/// Sanitizes [filename] into a safe single file name inside the target directory.
String sanitizeCsvExportFilename(String filename) {
  final safeName = filename.trim().replaceAll(
    _unsafeCsvFilenameCharsPattern,
    '_',
  );
  return (safeName.isEmpty || _dotsOnlyPattern.hasMatch(safeName))
      ? 'export.csv'
      : safeName;
}

/// Writes [csvContent] into [getApplicationDocumentsDirectory] under [filename]
/// and returns the resulting file path.
Future<String?> savePlatformCsvExportFile({
  required String filename,
  required String csvContent,
  Future<Directory> Function()? directoryProvider,
}) async {
  final resolvedName = sanitizeCsvExportFilename(filename);
  final directory =
      await (directoryProvider ?? getApplicationDocumentsDirectory)();
  final separator = Platform.pathSeparator;
  final basePath = directory.path.endsWith(separator)
      ? directory.path.substring(0, directory.path.length - 1)
      : directory.path;
  final file = File('$basePath$separator$resolvedName');
  await file.writeAsString(csvContent, flush: true);
  return file.path;
}
