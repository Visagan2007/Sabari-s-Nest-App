import 'csv_export_saver_web.dart'
    if (dart.library.io) 'csv_export_saver_io.dart';

/// Saves an exported CSV string to the platform's documents directory on IO
/// hosts and returns the saved file path, or `null` when file saving is not
/// supported (such as on Web).
Future<String?> saveCsvExportFile({
  required String filename,
  required String csvContent,
}) => savePlatformCsvExportFile(filename: filename, csvContent: csvContent);
