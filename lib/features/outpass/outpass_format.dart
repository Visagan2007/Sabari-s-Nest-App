import 'package:intl/intl.dart';

final _outpassTimeFormat = DateFormat('h:mm a');

String formatOutpassTime(DateTime value) => _outpassTimeFormat.format(value);

/// Keeps the existing short pass identifier without assuming a UUID length.
String shortOutpassId(Object? value) {
  final id = value?.toString().trim() ?? '';
  if (id.isEmpty) return '00000000';
  return id.substring(0, id.length < 8 ? id.length : 8).toUpperCase();
}
