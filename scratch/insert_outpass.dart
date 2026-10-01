import 'package:supabase/supabase.dart';
import 'dart:io';

void main() async {
  final supabase = SupabaseClient(
    'https://kkqeociwezdviwulfybo.supabase.co',
    'sb_publishable_aV_raM1jwTu_fEOtrA1rbw_6Z2f1u0T',
  );

  try {
    print('Fetching a student profile...');
    final students = await supabase
        .from('profiles')
        .select('id')
        .eq('role', 'student')
        .limit(1);

    if (students.isEmpty) {
      print('No student found to create an outpass for.');
      exit(1);
    }

    final studentId = students[0]['id'];
    print('Found student ID: $studentId');

    final departure = DateTime.now().add(Duration(hours: 1));
    final returnTime = DateTime.now().add(Duration(hours: 5));

    final res = await supabase.from('outpasses').insert({
      'student_id': studentId,
      'leave_type': 'Day Out',
      'destination': 'Local Market',
      'purpose': 'Testing outpass',
      'departure_time': departure.toIso8601String(),
      'return_time': returnTime.toIso8601String(),
      'status': 'pending',
    }).select();

    print('Successfully inserted mock outpass: $res');
  } catch (e) {
    print('Error: $e');
  }
  exit(0);
}
