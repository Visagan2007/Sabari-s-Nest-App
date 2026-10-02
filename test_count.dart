import 'package:supabase_flutter/supabase_flutter.dart';

Future<void> main() async {
  final count = await Supabase.instance.client.from('profiles').count(CountOption.exact);
  print(count);
}
