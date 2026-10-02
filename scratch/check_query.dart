import 'package:supabase/supabase.dart';
import 'dart:io';

void main() async {
  final supabase = SupabaseClient(
    'https://pwrptlrltsjqbxbtgfdq.supabase.co',
    'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InB3cnB0bHJsdHNqcWJ4YnRnZmRxIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTA4NjcxNDgsImV4cCI6MjEwNjQ0MzE0OH0.M8KslPCdPqGUxjVH-NoP-mELui4PA6fTAoqNWJbliPs',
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
