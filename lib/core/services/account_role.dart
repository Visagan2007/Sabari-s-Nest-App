import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

bool isStaffRole(Object? role) => const {
  'admin',
  'warden',
  'staff',
}.contains(role?.toString().trim().toLowerCase());

/// A profile snapshot for routing and the first dashboard render.
class AccountProfile {
  const AccountProfile._({
    required this.userId,
    required this.role,
    this.name,
    this.roomNo,
    this.bedNo,
    this.avatarUrl,
    this.isApproved = false,
  });

  final String userId;
  final String role;
  final String? name;
  final String? roomNo;
  final String? bedNo;
  final String? avatarUrl;
  final bool isApproved;

  bool get canRestoreResidentDashboard => isApproved && !isStaffRole(role);

  Map<String, Object?> toJson() => {
    'id': userId,
    'role': role,
    'name': name,
    'room_no': roomNo,
    'bed_no': bedNo,
    'avatar_url': avatarUrl,
    'is_approved': isApproved,
  };

  factory AccountProfile.fromJson(
    Map<String, dynamic> profile, {
    required String userId,
    bool defaultApproved = false,
  }) {
    if (userId.trim().isEmpty || profile['id'] != userId) {
      throw StateError('Your account profile is not available.');
    }
    final validatedRole = _validatedRole(profile['role']);
    final isStaff = isStaffRole(validatedRole);
    final approved =
        isStaff ||
        (profile.containsKey('is_approved')
            ? profile['is_approved'] == true
            : defaultApproved);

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

/// Reads the server to verify current role and approval.
Future<AccountProfile> loadAccountProfile(
  SupabaseClient client,
  String userId, {
  Duration timeout = const Duration(seconds: 10),
}) async {
  if (userId.trim().isEmpty) {
    throw StateError('Your account profile is not available.');
  }
  final stopwatch = Stopwatch()..start();
  Map<String, dynamic> profile;
  var isLegacySchemaFallback = false;
  try {
    profile = await client
        .from('profiles')
        .select('id, role, name, room_no, bed_no, avatar_url, is_approved')
        .eq('id', userId)
        .single()
        .retry(enabled: false, requestTimeout: timeout)
        .timeout(timeout);
  } on PostgrestException catch (e) {
    if (e.code == '42703') {
      final remaining = timeout - stopwatch.elapsed;
      if (remaining <= Duration.zero) {
        throw TimeoutException(
          'Account profile fallback deadline exceeded',
          timeout,
        );
      }
      isLegacySchemaFallback = true;
      // Graceful fallback if is_approved column has not been added yet
      profile = await client
          .from('profiles')
          .select('id, role, name, room_no, bed_no, avatar_url')
          .eq('id', userId)
          .single()
          .retry(enabled: false, requestTimeout: remaining)
          .timeout(remaining);
    } else {
      rethrow;
    }
  }
  return AccountProfile.fromJson(
    profile,
    userId: userId,
    defaultApproved: isLegacySchemaFallback,
  );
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
