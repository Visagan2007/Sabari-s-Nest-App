import 'package:supabase/supabase.dart';
import 'dart:io';

void main() async {
  final supabase = SupabaseClient(
    'https://kkqeociwezdviwulfybo.supabase.co',
    'sb_publishable_aV_raM1jwTu_fEOtrA1rbw_6Z2f1u0T',
  );

  try {
    final res = await supabase.from('outpasses').select('*');
    print('Outpasses count: ${res.length}');
    for (var op in res) {
      print(op);
    }
  } catch (e) {
    print('Error: $e');
  }
  exit(0);
}
