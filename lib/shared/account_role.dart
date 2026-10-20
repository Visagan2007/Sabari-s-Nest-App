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
    this.isApproved = true,
  });

  final String userId;
  final String role;
  final String? name;
  final String? roomNo;
  final String? bedNo;
  final String? avatarUrl;
  final bool isApproved;

  factory AccountProfile.fromJson(
    Map<String, dynamic> profile, {
    required String userId,
  }) {
    if (profile['id'] != userId) {
      throw StateError('Your account profile is not available.');
    }
    final validatedRole = _validatedRole(profile['role']);
    final isStaff = isStaffRole(validatedRole);
    final approved =
        isStaff ||
        (profile.containsKey('is_approved')
            ? profile['is_approved'] == true
            : true);

    return AccountProfile._(
      userId: userId,
      role: validatedRole,
      name: profile['name']?.toString(),
      roomNo: profile['room_no']?.toString(),
      bedNo: profile['bed_no']?.toString(),
      avatarUrl: profile['avatar_url']?.toString(),
      isApproved: approved,
    );
  }
}

/// Always reads the server; no locally cached role determines dashboard access.
Future<AccountProfile> loadAccountProfile(
  SupabaseClient client,
  String userId, {
  Duration timeout = const Duration(seconds: 10),
}) async {
  Map<String, dynamic> profile;
  try {
    profile = await client
        .from('profiles')
        .select('id, role, name, room_no, bed_no, avatar_url, is_approved')
        .eq('id', userId)
        .single()
        .timeout(timeout);
  } on PostgrestException catch (e) {
    if (e.code == '42703') {
      // Graceful fallback if is_approved column has not been added yet
      profile = await client
          .from('profiles')
          .select('id, role, name, room_no, bed_no, avatar_url')
          .eq('id', userId)
          .single()
          .timeout(timeout);
    } else {
      rethrow;
    }
  }
  return AccountProfile.fromJson(profile, userId: userId);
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
