import 'package:supabase/supabase.dart';
import 'dart:io';

void main() async {
  final supabase = SupabaseClient(
    'https://kkqeociwezdviwulfybo.supabase.co',
    'sb_publishable_aV_raM1jwTu_fEOtrA1rbw_6Z2f1u0T',
  );

  try {
    print('Testing fixed query...');
    
    final res = await supabase.from('outpasses').select('id, student_id, status, destination, purpose, leave_type, departure_time, return_time, qr_code_data, created_at, profiles!outpasses_student_id_fkey(name, room_no)').limit(1);
    
    print('Result: $res');

  } catch (e) {
    print('Error: $e');
  }
  exit(0);
}
