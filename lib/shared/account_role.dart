import 'package:supabase_flutter/supabase_flutter.dart';

bool isStaffRole(Object? role) => const {
  'admin',
  'warden',
  'staff',
}.contains(role?.toString().trim().toLowerCase());

/// A fresh profile snapshot for routing and the first dashboard render.
class AccountProfile {
  const AccountProfile._({
    required this.userId,
    required this.role,
    this.name,
    this.roomNo,
    this.bedNo,
    this.avatarUrl,
  });

  final String userId;
  final String role;
  final String? name;
  final String? roomNo;
  final String? bedNo;
  final String? avatarUrl;

  factory AccountProfile.fromJson(
    Map<String, dynamic> profile, {
    required String userId,
  }) {
    if (profile['id'] != userId) {
      throw StateError('Your account profile is not available.');
    }
    return AccountProfile._(
      userId: userId,
      role: _validatedRole(profile['role']),
      name: profile['name']?.toString(),
      roomNo: profile['room_no']?.toString(),
      bedNo: profile['bed_no']?.toString(),
      avatarUrl: profile['avatar_url']?.toString(),
    );
  }
}

/// Always reads the server; no locally cached role determines dashboard access.
Future<AccountProfile> loadAccountProfile(
  SupabaseClient client,
  String userId, {
  Duration timeout = const Duration(seconds: 10),
}) async {
  final profile = await client
      .from('profiles')
      .select('id, role, name, room_no, bed_no, avatar_url')
      .eq('id', userId)
      .single()
      .timeout(timeout);
  return AccountProfile.fromJson(profile, userId: userId);
}

/// UI routing only. Database policies must also protect the role column.
Future<String> loadAccountRole(SupabaseClient client, String userId) async {
  final profile = await client
      .from('profiles')
      .select('role')
      .eq('id', userId)
      .single();
  return _validatedRole(profile['role']);
}

String _validatedRole(Object? value) {
  final role = value?.toString().trim().toLowerCase();
  if (!const {
    'student',
    'professional',
    'admin',
    'warden',
    'staff',
  }.contains(role)) {
    throw StateError('Your account profile is not available.');
  }
  return role!;
}
