import 'package:supabase_flutter/supabase_flutter.dart';

void main() async {
  await Supabase.initialize(
    url: 'https://kkqeociwezdviwulfybo.supabase.co',
    publishableKey: 'sb_publishable_aV_raM1jwTu_fEOtrA1rbw_6Z2f1u0T',
  );
  
  final client = Supabase.instance.client;
  final res = await client.from('profiles').select().limit(1);
  print(res);
}
