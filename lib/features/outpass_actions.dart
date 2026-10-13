import 'package:supabase_flutter/supabase_flutter.dart';

/// Withdraws only the current resident's still-pending request.
/// The affected-row check rejects stale approvals and denied writes.
Future<void> withdrawPendingOutpass(
  SupabaseClient client, {
  required String passId,
  required String residentId,
}) async {
  await client
      .from('outpasses')
      .update({'status': 'rejected'})
      .eq('id', passId)
      .eq('student_id', residentId)
      .inFilter('status', ['pending', 'Pending'])
      .select('id')
      .single()
      .timeout(const Duration(seconds: 15));
}
