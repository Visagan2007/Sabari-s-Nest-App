import 'dart:async';

import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/native/hostel_rust_bridge.dart';
import '../core/network/app_error_handler.dart';
import '../core/network/app_failure.dart';
import '../core/network/external_uri.dart';
import '../core/services/account_role.dart';
import '../core/services/time_service.dart';
import '../core/state/load_state.dart';
import '../core/state/refresh_coordinator.dart';
import '../core/theme/app_theme.dart';
import '../core/theme/motion.dart';
import '../features/outpass/digital_id_token_service.dart';
import '../shared/glass/frosted_glass_card.dart';
import '../shared/utils/avatar_upload.dart';
import '../shared/utils/bed_number.dart';
import '../shared/utils/phone_utils.dart';
import '../shared/utils/postgres_ilike.dart';
import '../shared/widgets/app_state_widgets.dart';
import '../shared/widgets/edit_profile_dialog.dart';
import '../shared/widgets/theme_mode_slider.dart';
import 'payments/payments_models.dart';
import 'payments/widgets/payments_theme.dart';
import 'profile/avatar_crop_dialog.dart';
import 'profile/profile_cards.dart';
import 'profile/profile_digital_id_card.dart';
import 'profile/profile_fullscreen_photo_dialog.dart';

const _hostelWifiPassword = String.fromEnvironment('HOSTEL_WIFI_PASSWORD');

class StudentProfileScreen extends StatefulWidget {
  const StudentProfileScreen({
    super.key,
    @visibleForTesting this.pickAvatarBytes,
    @visibleForTesting this.client,
    @visibleForTesting this.digitalIdTokenService,
  });

  final Future<Uint8List?> Function()? pickAvatarBytes;
  final SupabaseClient? client;
  final DigitalIdTokenService? digitalIdTokenService;

  @override
  State<StudentProfileScreen> createState() => _StudentProfileScreenState();
}

class _StudentProfileScreenState extends State<StudentProfileScreen> {
  static final _moveInDateFormat = DateFormat('dd MMM yyyy');

  SupabaseClient get _supabase => widget.client ?? Supabase.instance.client;
  bool _showDigitalId = false;
  final _load = LoadStateController();
  late final _refresh = RefreshCoordinator(_loadProfile);
  bool _isUploadingAvatar = false;
  bool _avatarWriteUncertain = false;
  bool _isSavingProfile = false;
  bool _profileWriteUncertain = false;
  bool _confirmingSignOut = false;
  bool _isSigningOut = false;
  Map<String, dynamic>? _profile;
  String? _signedIdToken;
  String? _signedIdTokenUserId;
  int _idTokenFetchVersion = 0;

  num? _monthlyTariff;
  int? _dbFloorNumber;

  @override
  void initState() {
    super.initState();
    unawaited(_fetchProfile());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _refresh.bindTo(context);
  }

  @override
  void didUpdateWidget(StudentProfileScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.client != widget.client ||
        oldWidget.digitalIdTokenService != widget.digitalIdTokenService) {
      _idTokenFetchVersion++;
      _signedIdToken = null;
      _signedIdTokenUserId = null;
      if (oldWidget.client != widget.client) {
        _load.reset();
        unawaited(_fetchProfile());
      } else {
        final user = _supabase.auth.currentUser;
        final role = _profile?['role']?.toString().trim().toLowerCase() ?? '';
        if (user != null &&
            const {'student', 'professional'}.contains(role) &&
            (_profile?['is_approved'] == true)) {
          unawaited(_refreshDigitalIdToken(expectedUserId: user.id));
        }
      }
    }
  }

  @override
  void dispose() {
    _idTokenFetchVersion++;
    _refresh.dispose();
    _load.dispose();
    super.dispose();
  }

  static String? _nonEmptyOrNull(Object? value) {
    final text = value?.toString().trim() ?? '';
    return text.isEmpty ? null : text;
  }

  static num? _parseTariffAmount(Object? rawAmount) {
    final parsed = rawAmount is num
        ? rawAmount
        : (rawAmount is String ? num.tryParse(rawAmount.trim()) : null);
    if (parsed == null || !parsed.isFinite || parsed < 0) return null;
    return Money.fromPaise(Money.toPaise(parsed));
  }

  static String _formatFloorLabel(String roomNo, int? floorNumber) {
    if (floorNumber != null) {
      return switch (floorNumber) {
        0 => 'Ground Floor',
        1 => '1st Floor',
        2 => '2nd Floor',
        3 => '3rd Floor',
        _ => '${floorNumber}th Floor',
      };
    }
    return roomNo.toUpperCase().startsWith('S') ? '2nd Floor' : '1st Floor';
  }

  static const String _profileColumns =
      'name, phone, institution, guardian_name, guardian_phone, avatar_url, room_no, bed_no, created_at, deposit_paid, security_deposit, role, is_approved';

  Future<Map<String, dynamic>?> _fetchProfileRow(String userId) {
    return _supabase
        .from('profiles')
        .select(_profileColumns)
        .eq('id', userId)
        .maybeSingle();
  }

  Future<void> _fetchProfile() => _refresh.refresh();

  Future<void> _loadProfile() async {
    if (!mounted) return;
    _load.begin();
    final user = _supabase.auth.currentUser;
    if (user == null) {
      _idTokenFetchVersion++;
      _signedIdToken = null;
      _signedIdTokenUserId = null;
      _load.fail(const AppSessionExpiredException());
      return;
    }
    try {
      final results = await Future.wait<dynamic>([
        _fetchProfileRow(user.id),
        _supabase
            .from('rent_ledger')
            .select('amount_due')
            .eq('resident_id', user.id)
            .order('created_at', ascending: false)
            .limit(1)
            .maybeSingle(),
      ]).timeout(const Duration(seconds: 15));
      final res = results[0] as Map<String, dynamic>?;
      final rentRes = results[1] as Map<String, dynamic>?;
      final roomNo = _nonEmptyOrNull(res?['room_no']);
      int? floorNumber;
      if (roomNo != null) {
        try {
          final roomRow = await _supabase
              .from('rooms')
              .select('floor_number')
              .ilike('room_number', escapePostgresIlike(roomNo))
              .maybeSingle()
              .retry(enabled: false)
              .timeout(const Duration(seconds: 5));
          final rawFloor = roomRow?['floor_number'];
          if (rawFloor is int) {
            floorNumber = rawFloor;
          } else if (rawFloor is num) {
            floorNumber = rawFloor.toInt();
          }
        } catch (_) {
          // Fallback floor inference handles missing/denied rooms cleanly.
        }
      }

      if (mounted) {
        final current = _supabase.auth.currentUser;
        if (current == null) {
          _idTokenFetchVersion++;
          _signedIdToken = null;
          _signedIdTokenUserId = null;
          _load.fail(const AppSessionExpiredException());
          return;
        }
        if (current.id != user.id) {
          _idTokenFetchVersion++;
          _signedIdToken = null;
          _signedIdTokenUserId = null;
          _load.reset();
          unawaited(_fetchProfile());
          return;
        }
        final tariff = _parseTariffAmount(rentRes?['amount_due']);
        final role = res?['role']?.toString().trim().toLowerCase() ?? '';
        final isApprovedResident =
            const {'student', 'professional'}.contains(role) &&
            (res?['is_approved'] == true);
        setState(() {
          _profile = res == null
              ? null
              : {
                  ...res,
                  'avatar_url': parseHttpsUri(res['avatar_url'])?.toString(),
                };
          _monthlyTariff = tariff;
          _dbFloorNumber = floorNumber;
          _avatarWriteUncertain = false;
          _profileWriteUncertain = false;
          if (!isApprovedResident || _signedIdTokenUserId != user.id) {
            _signedIdToken = null;
            _signedIdTokenUserId = null;
          }
        });
        _load.succeed(empty: res == null);
        if (isApprovedResident) {
          unawaited(_refreshDigitalIdToken(expectedUserId: user.id));
        } else {
          _idTokenFetchVersion++;
        }
      }
    } catch (e, st) {
      reportAppError(e, source: 'student.profile_load', stackTrace: st);
      if (!mounted) return;
      final current = _supabase.auth.currentUser;
      if (current == null) {
        _idTokenFetchVersion++;
        _signedIdToken = null;
        _signedIdTokenUserId = null;
        _load.fail(const AppSessionExpiredException());
      } else if (current.id != user.id) {
        _idTokenFetchVersion++;
        _signedIdToken = null;
        _signedIdTokenUserId = null;
        _load.reset();
        unawaited(_fetchProfile());
      } else {
        _load.fail(e);
      }
    }
  }

  Future<void> _refreshDigitalIdToken({required String expectedUserId}) async {
    final version = ++_idTokenFetchVersion;
    final service =
        widget.digitalIdTokenService ??
        DigitalIdTokenService(client: _supabase);
    final token = await service.getTokenForCurrentResident();
    if (!mounted || version != _idTokenFetchVersion) return;

    final current = _supabase.auth.currentUser;
    final role = _profile?['role']?.toString().trim().toLowerCase() ?? '';
    final stillApprovedResident =
        current != null &&
        current.id == expectedUserId &&
        const {'student', 'professional'}.contains(role) &&
        (_profile?['is_approved'] == true);
    if (!stillApprovedResident) {
      if (_signedIdToken != null || _signedIdTokenUserId != null) {
        setState(() {
          _signedIdToken = null;
          _signedIdTokenUserId = null;
        });
      }
      return;
    }

    if (token != _signedIdToken || _signedIdTokenUserId != expectedUserId) {
      setState(() {
        _signedIdToken = token;
        _signedIdTokenUserId = token == null ? null : expectedUserId;
      });
    }
  }

  Future<void> _editProfileDetails({
    required bool includeResidentFields,
  }) async {
    if (_isSavingProfile || _profileWriteUncertain || _profile == null) return;
    final user = _supabase.auth.currentUser;
    if (user == null) {
      showAppFailure(context, const AppSessionExpiredException());
      return;
    }

    final edited = await showEditProfileDialog(
      context,
      initialName: _nonEmptyOrNull(_profile?['name']) ?? '',
      initialPhone: _nonEmptyOrNull(_profile?['phone']) ?? '',
      initialInstitution: _nonEmptyOrNull(_profile?['institution']),
      initialGuardianName: _nonEmptyOrNull(_profile?['guardian_name']),
      initialGuardianPhone: _nonEmptyOrNull(_profile?['guardian_phone']),
      includeResidentFields: includeResidentFields,
    );
    if (edited == null || !mounted) return;

    final current = _supabase.auth.currentUser;
    if (current == null || current.id != user.id) {
      showAppFailure(context, const AppSessionExpiredException());
      return;
    }

    setState(() => _isSavingProfile = true);
    final payload = <String, dynamic>{
      'name': edited.name,
      'phone': edited.phone,
      if (includeResidentFields) ...{
        'institution': edited.institution,
        'guardian_name': edited.guardianName,
        'guardian_phone': edited.guardianPhone,
      },
    };
    try {
      await _supabase
          .from('profiles')
          .update(payload)
          .eq('id', user.id)
          .select('id')
          .single()
          .timeout(const Duration(seconds: 15));

      if (mounted && _supabase.auth.currentUser?.id == user.id) {
        setState(() {
          if (_profile != null) {
            _profile = {..._profile!, ...payload};
          }
          _profileWriteUncertain = false;
        });
        unawaited(HapticFeedback.lightImpact());
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Profile details updated.')),
        );
      }
    } catch (error) {
      if (mounted) {
        if (AppFailure.from(error).isConnectionFailure) {
          setState(() => _profileWriteUncertain = true);
        }
        showActionFailure(
          context,
          error,
          fallback:
              'Could not update profile details. Refresh before trying again.',
        );
      }
    } finally {
      if (mounted) setState(() => _isSavingProfile = false);
    }
  }

  Future<void> _pickAndUploadAvatar() async {
    if (_isUploadingAvatar || _avatarWriteUncertain) return;
    setState(() => _isUploadingAvatar = true);
    try {
      await _chooseAndUploadAvatar();
    } catch (error) {
      if (mounted) {
        showAppFailure(
          context,
          error,
          fallback: 'Could not open this photo. Please try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _isUploadingAvatar = false);
    }
  }

  Future<Uint8List?> _readPickedAvatarBytes() async {
    if (widget.pickAvatarBytes != null) {
      return widget.pickAvatarBytes!();
    }
    final picker = ImagePicker();
    // Downscale at pick time: an avatar never needs a 12MP image, and decoding
    // the full-resolution photo for the cropper can exhaust memory.
    final image = await picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 1080,
      maxHeight: 1080,
      imageQuality: 90,
    );
    if (image == null) return null;
    return image.readAsBytes();
  }

  Future<void> _chooseAndUploadAvatar() async {
    final user = _supabase.auth.currentUser;
    if (user == null) throw const AppSessionExpiredException();

    final bytes = await _readPickedAvatarBytes();
    if (bytes == null || !mounted) return;

    final cropped = await showAvatarCropDialog(context, bytes);

    if (!mounted ||
        cropped == null ||
        _supabase.auth.currentUser?.id != user.id) {
      return;
    }

    try {
      Uint8List uploadBytes;
      Uint8List? thumbBytes;
      try {
        final rustApi = HostelRustBridge.instance;
        if (await rustApi.ensureComputeAvailable()) {
          final pair = await rustApi.optimizeAvatarRgba(
            rgbaBytes: cropped.rgbaBytes,
            width: cropped.width,
            height: cropped.height,
          );
          uploadBytes = pair.fullPng;
          thumbBytes = pair.thumbPng;
        } else {
          uploadBytes = await encodeCroppedAvatarRgbaToPng(cropped);
          thumbBytes = null;
        }
      } catch (_) {
        uploadBytes = await encodeCroppedAvatarRgbaToPng(cropped);
        thumbBytes = null;
      }
      if (!mounted || _supabase.auth.currentUser?.id != user.id) return;

      final avatarUrl = await uploadAvatarAssets(
        client: _supabase,
        userId: user.id,
        fullBytes: uploadBytes,
        thumbBytes: thumbBytes,
        thumbErrorSource: 'student.avatar_thumb_upload',
      );

      if (_supabase.auth.currentUser?.id != user.id) return;
      await _supabase
          .from('profiles')
          .update({'avatar_url': avatarUrl})
          .eq('id', user.id)
          .select('id')
          .single()
          .timeout(const Duration(seconds: 15));

      if (mounted && _supabase.auth.currentUser?.id == user.id) {
        final sanitized = parseHttpsUri(avatarUrl)?.toString();
        setState(() {
          if (_profile != null) {
            _profile = {..._profile!, 'avatar_url': sanitized};
          }
          _avatarWriteUncertain = false;
        });
      }

      await _fetchProfile();
      if (mounted) {
        unawaited(HapticFeedback.lightImpact());
        showPaymentSnack(context, 'Profile photo saved.');
      }
    } catch (e) {
      if (mounted) {
        if (AppFailure.from(e).isConnectionFailure) {
          setState(() => _avatarWriteUncertain = true);
        }
        showActionFailure(
          context,
          e,
          fallback: 'Could not upload your photo. Refresh before trying again.',
        );
      }
    }
  }

  void _showProfilePicOptions() {
    final avatarUrl = parseHttpsUri(_profile?['avatar_url'])?.toString();
    showMotionBottomSheet<void>(
      context: context,
      backgroundColor: AppPalette.of(context).surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) {
        final palette = AppPalette.of(sheetContext);
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (avatarUrl != null)
                  ListTile(
                    leading: Icon(Icons.fullscreen, color: palette.brand700),
                    title: const Text('View Photo'),
                    onTap: () {
                      Navigator.pop(sheetContext);
                      unawaited(showFullscreenAvatarDialog(context, avatarUrl));
                    },
                  ),
                ListTile(
                  leading: Icon(Icons.photo_camera, color: palette.brand700),
                  title: const Text('Change Photo'),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    unawaited(_pickAndUploadAvatar());
                  },
                ),
                if (avatarUrl != null)
                  ListTile(
                    leading: Icon(Icons.delete, color: palette.statusDanger),
                    title: Text(
                      'Remove Photo',
                      style: TextStyle(color: palette.statusDanger),
                    ),
                    onTap: () {
                      Navigator.pop(sheetContext);
                      unawaited(_removeAvatar());
                    },
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _removeAvatar() async {
    if (_isUploadingAvatar || _avatarWriteUncertain) return;
    final user = _supabase.auth.currentUser;
    if (user == null) {
      showAppFailure(context, const AppSessionExpiredException());
      return;
    }

    setState(() => _isUploadingAvatar = true);
    try {
      await _supabase
          .from('profiles')
          .update({'avatar_url': null})
          .eq('id', user.id)
          .select('id')
          .single()
          .timeout(const Duration(seconds: 15));

      if (_supabase.auth.currentUser?.id != user.id) return;

      if (mounted) {
        setState(() {
          if (_profile != null) {
            _profile = {..._profile!, 'avatar_url': null};
          }
          _avatarWriteUncertain = false;
        });
      }

      try {
        await _supabase.storage
            .from('avatars')
            .remove(['${user.id}_avatar.png', '${user.id}_avatar_thumb.png'])
            .timeout(const Duration(seconds: 15));
      } catch (storageError) {
        reportAppError(storageError, source: 'student.avatar_storage_remove');
      }

      if (!mounted || _supabase.auth.currentUser?.id != user.id) return;
      await _fetchProfile();
      if (mounted && _supabase.auth.currentUser?.id == user.id) {
        unawaited(HapticFeedback.lightImpact());
        showPaymentSnack(context, 'Profile photo removed.');
      }
    } catch (e) {
      if (mounted && _supabase.auth.currentUser?.id == user.id) {
        if (AppFailure.from(e).isConnectionFailure) {
          setState(() => _avatarWriteUncertain = true);
        }
        showActionFailure(
          context,
          e,
          fallback: 'Could not remove your photo. Refresh before trying again.',
        );
      }
    } finally {
      if (mounted) setState(() => _isUploadingAvatar = false);
    }
  }

  Future<void> _confirmAndSignOut() async {
    if (_confirmingSignOut || _isSigningOut || !mounted) return;
    _confirmingSignOut = true;
    Session? signingOutSession;
    try {
      final confirm = await showMotionDialog<bool>(
        context: context,
        builder: (dialogContext) {
          final palette = AppPalette.of(dialogContext);
          return AlertDialog(
            title: const Text('Confirm Logout'),
            content: const Text(
              'Are you sure you want to log out from this device?',
            ),
            actions: [
              MotionPress(
                enabled: true,
                child: TextButton(
                  onPressed: () => Navigator.pop(dialogContext, false),
                  child: const Text('Cancel'),
                ),
              ),
              MotionPress(
                enabled: true,
                child: ElevatedButton(
                  onPressed: () => Navigator.pop(dialogContext, true),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: palette.statusDanger,
                    foregroundColor: palette.isDark
                        ? const Color(0xFF2A0C0B)
                        : Colors.white,
                  ),
                  child: const Text('Log Out'),
                ),
              ),
            ],
          );
        },
      );
      if (confirm == true && mounted) {
        setState(() {
          _isSigningOut = true;
          _idTokenFetchVersion++;
          _signedIdToken = null;
          _signedIdTokenUserId = null;
        });
        signingOutSession = _supabase.auth.currentSession;
        await _supabase.auth
            .signOut(scope: SignOutScope.local)
            .timeout(const Duration(seconds: 10));
      }
    } catch (error) {
      if (mounted &&
          (signingOutSession == null ||
              identical(_supabase.auth.currentSession, signingOutSession))) {
        showActionFailure(
          context,
          error,
          fallback: 'Could not log out. Please try again.',
        );
      }
    } finally {
      _confirmingSignOut = false;
      if (mounted && _isSigningOut) {
        setState(() => _isSigningOut = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _load,
      builder: (context, _) {
        final palette = AppPalette.of(context);
        final isDark = palette.isDark;
        final toolbarHeight =
            (MediaQuery.textScalerOf(context).scale(30) * 1.45 + 12).clamp(
              kToolbarHeight,
              double.infinity,
            );
        if (!_load.hasLoaded || _profile == null) {
          return Scaffold(
            backgroundColor: palette.surface,
            appBar: AppBar(
              toolbarHeight: toolbarHeight,
              title: const Text('Profile'),
            ),
            body: LoadStateView(
              state: _load,
              onRetry: _fetchProfile,
              loadingLabel: 'Loading profile…',
              empty: AppEmptyState(
                title: 'Profile unavailable',
                message: 'Contact the hostel administrator if your resident profile has not been created.',
                onAction: _fetchProfile,
              ),
              child: const SizedBox.shrink(),
            ),
          );
        }

        final user = _supabase.auth.currentUser;
        final name = _nonEmptyOrNull(_profile?['name']) ?? 'Resident';
        final rawPhone = _nonEmptyOrNull(_profile?['phone']);
        final phoneDigits = rawPhone == null
            ? ''
            : extractPhoneDigits(rawPhone);
        final hasValidPhone = phoneDigits.length >= 10;
        final phone = rawPhone ?? 'Not provided';
        final institution =
            _nonEmptyOrNull(_profile?['institution']) ?? 'Not Provided';
        final guardianName =
            _nonEmptyOrNull(_profile?['guardian_name']) ?? 'Not provided';
        final guardianPhone = _nonEmptyOrNull(_profile?['guardian_phone']);
        final email = _nonEmptyOrNull(user?.email) ?? 'Not provided';
        final roomNo = _nonEmptyOrNull(_profile?['room_no']);
        final bedNo = _nonEmptyOrNull(_profile?['bed_no']);
        final role =
            _profile?['role']?.toString().trim().toLowerCase() ?? 'student';
        final isAdmin = isStaffRole(role);
        final isStudent = role == 'student';
        final isApprovedResident =
            !isAdmin &&
            const {'student', 'professional'}.contains(role) &&
            (_profile?['is_approved'] == true);
        final accountLabel = isAdmin
            ? '#SN-${role.toUpperCase()} • ${switch (role) {
                'admin' => 'Administrator',
                'warden' => 'Warden',
                _ => 'Staff',
              }}'
            : '#SN-RESIDENT • $institution';
        final moveInDate = TimeService.parseIst(_profile?['created_at']);
        final parsedDeposit = num.tryParse(
          '${_profile?['security_deposit'] ?? ''}',
        );
        final deposit =
            parsedDeposit != null &&
                parsedDeposit.isFinite &&
                parsedDeposit >= 0
            ? parsedDeposit
            : null;
        final avatarUrl = _profile?['avatar_url']?.toString();
        final roomAssignmentLabel = switch ((roomNo, bedNo)) {
          (final r?, final b?) => 'Room $r • Bed ${normalizedBedNumber(b)}',
          (final r?, null) => 'Room $r',
          _ => 'Room not assigned',
        };

        return AnimatedContainer(
          duration: AppMotion.durationOf(context, AppMotion.standard),
          curve: AppMotion.move,
          color: palette.surface,
          child: Scaffold(
            backgroundColor: Colors.transparent,
            appBar: PreferredSize(
              preferredSize: Size.fromHeight(toolbarHeight),
              child: AnimatedContainer(
                duration: AppMotion.durationOf(context, AppMotion.standard),
                curve: AppMotion.move,
                decoration: BoxDecoration(
                  color: palette.surface0,
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(
                        alpha: isDark ? 0.3 : 0.05,
                      ),
                      blurRadius: 4,
                      offset: const Offset(0, 1),
                    ),
                  ],
                ),
                child: AppBar(
                  toolbarHeight: toolbarHeight,
                  backgroundColor: Colors.transparent,
                  elevation: 0,
                  title: Row(
                    children: [
                      Icon(Icons.person_outline, color: palette.brand700),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              "Sabari's Nest",
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 14,
                                color: palette.brand700,
                              ),
                            ),
                            Text(
                              'Profile & Settings',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                                color: palette.ink900,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            body: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 960),
                child: LoadStateView(
                  state: _load,
                  onRetry: _fetchProfile,
                  loadingLabel: 'Loading profile…',
                  child: RefreshIndicator(
                    notificationPredicate: _isUploadingAvatar
                        ? (_) => false
                        : defaultScrollNotificationPredicate,
                    onRefresh: _isUploadingAvatar
                        ? () => Future<void>.value()
                        : _fetchProfile,
                    child: SingleChildScrollView(
                      physics: const AlwaysScrollableScrollPhysics(
                        parent: BouncingScrollPhysics(),
                      ),
                      padding: const EdgeInsetsDirectional.fromSTEB(
                        20,
                        16,
                        20,
                        20,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (_avatarWriteUncertain) ...[
                            const Text(
                              'Could not confirm the photo change. Refresh your profile before trying again.',
                            ),
                            MotionPress(
                              enabled: !_isUploadingAvatar,
                              child: TextButton(
                                onPressed: _isUploadingAvatar
                                    ? null
                                    : _fetchProfile,
                                child: const Text('Refresh profile'),
                              ),
                            ),
                          ],
                          MotionEntrance(
                            index: 0,
                            child: FrostedGlassCard(
                              useBlur: false,
                              padding: const EdgeInsets.all(16),
                              borderRadius: 16,
                              child: Column(
                                children: [
                                  Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      ProfileAvatarButton(
                                        avatarUrl: avatarUrl,
                                        name: name,
                                        isUploading: _isUploadingAvatar,
                                        onTap:
                                            _isUploadingAvatar ||
                                                _avatarWriteUncertain
                                            ? null
                                            : _showProfilePicOptions,
                                      ),
                                      const SizedBox(width: 16),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            SizedBox(
                                              width: double.infinity,
                                              child: Wrap(
                                                alignment:
                                                    WrapAlignment.spaceBetween,
                                                crossAxisAlignment:
                                                    WrapCrossAlignment.center,
                                                spacing: 8,
                                                runSpacing: 6,
                                                children: [
                                                  Text(
                                                    name,
                                                    style: TextStyle(
                                                      fontSize: 20,
                                                      fontWeight:
                                                          FontWeight.bold,
                                                      color: palette.ink900,
                                                    ),
                                                  ),
                                                  Container(
                                                    padding:
                                                        const EdgeInsets.symmetric(
                                                          horizontal: 8,
                                                          vertical: 2,
                                                        ),
                                                    decoration: BoxDecoration(
                                                      color: palette.mint100,
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                            12,
                                                          ),
                                                    ),
                                                    child: Row(
                                                      mainAxisSize:
                                                          MainAxisSize.min,
                                                      children: [
                                                        Container(
                                                          width: 6,
                                                          height: 6,
                                                          decoration:
                                                              BoxDecoration(
                                                                color: palette
                                                                    .brand700,
                                                                shape: BoxShape
                                                                    .circle,
                                                              ),
                                                        ),
                                                        const SizedBox(
                                                          width: 4,
                                                        ),
                                                        Text(
                                                          'Active',
                                                          style: TextStyle(
                                                            color: palette
                                                                .brand700,
                                                            fontSize: 11,
                                                            fontWeight:
                                                                FontWeight.bold,
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                            const SizedBox(height: 4),
                                            Text(
                                              accountLabel,
                                              style: TextStyle(
                                                fontSize: 13,
                                                color: palette.ink500,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 16),
                                  if (!isAdmin) ...[
                                    Container(
                                      width: double.infinity,
                                      padding: const EdgeInsets.all(12),
                                      decoration: BoxDecoration(
                                        color: palette.mint100.withValues(
                                          alpha: 0.5,
                                        ),
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: Wrap(
                                        alignment: WrapAlignment.spaceBetween,
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        spacing: 8,
                                        runSpacing: 8,
                                        children: [
                                          Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(
                                                Icons.bed,
                                                color: palette.brand700,
                                                size: 20,
                                              ),
                                              const SizedBox(width: 8),
                                              Flexible(
                                                child: Text(
                                                  roomAssignmentLabel,
                                                  style: TextStyle(
                                                    fontWeight: FontWeight.bold,
                                                    color: palette.brand700,
                                                    fontSize: 14,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                          if (roomNo != null)
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 6,
                                                    vertical: 2,
                                                  ),
                                              decoration: BoxDecoration(
                                                color: palette.surface0,
                                                borderRadius:
                                                    BorderRadius.circular(6),
                                              ),
                                              child: Text(
                                                _formatFloorLabel(
                                                  roomNo,
                                                  _dbFloorNumber,
                                                ),
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  color: palette.ink700,
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(height: 16),
                                    SizedBox(
                                      width: double.infinity,
                                      child: MotionPress(
                                        enabled: true,
                                        child: ElevatedButton(
                                          onPressed: () {
                                            final next = !_showDigitalId;
                                            setState(
                                              () => _showDigitalId = next,
                                            );
                                            if (next &&
                                                _signedIdToken == null &&
                                                isApprovedResident &&
                                                user != null) {
                                              unawaited(
                                                _refreshDigitalIdToken(
                                                  expectedUserId: user.id,
                                                ),
                                              );
                                            }
                                          },
                                          style: ElevatedButton.styleFrom(
                                            backgroundColor: palette.brand700,
                                            foregroundColor: palette.onBrand,
                                            minimumSize: const Size(
                                              double.infinity,
                                              48,
                                            ),
                                            padding: const EdgeInsets.symmetric(
                                              vertical: 12,
                                              horizontal: 16,
                                            ),
                                            shape: RoundedRectangleBorder(
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                            ),
                                            elevation: 0,
                                          ),
                                          child: MotionSwitcher(
                                            retainOutgoing: false,
                                            child: Row(
                                              key: ValueKey<bool>(
                                                _showDigitalId,
                                              ),
                                              mainAxisAlignment:
                                                  MainAxisAlignment.center,
                                              children: [
                                                const Icon(
                                                  Icons.badge,
                                                  size: 18,
                                                ),
                                                const SizedBox(width: 8),
                                                Flexible(
                                                  child: Text(
                                                    _showDigitalId
                                                        ? 'Hide Digital ID Pass'
                                                        : 'View Resident Digital ID Pass',
                                                    style: const TextStyle(
                                                      fontWeight:
                                                          FontWeight.bold,
                                                    ),
                                                    textAlign: TextAlign.center,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                    MotionSize(
                                      duration: AppMotion.durationOf(
                                        context,
                                        AppMotion.standard,
                                      ),
                                      reverseDuration: AppMotion.durationOf(
                                        context,
                                        AppMotion.micro,
                                      ),
                                      curve: AppMotion.enter,
                                      alignment: Alignment.topCenter,
                                      child: MotionSwitcher(
                                        retainOutgoing: false,
                                        child: _showDigitalId
                                            ? Column(
                                                key: const ValueKey(
                                                  'digital_id',
                                                ),
                                                children: [
                                                  const SizedBox(height: 16),
                                                  ProfileDigitalIdCard(
                                                    name: name,
                                                    userId: user?.id ?? '',
                                                    roomNo: roomNo,
                                                    bedNo: bedNo,
                                                    signedToken:
                                                        isApprovedResident &&
                                                            _signedIdTokenUserId ==
                                                                user?.id
                                                        ? _signedIdToken
                                                        : null,
                                                  ),
                                                ],
                                              )
                                            : const SizedBox(
                                                key: ValueKey(
                                                  'digital_id_empty',
                                                ),
                                                width: double.infinity,
                                                height: 0,
                                              ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 16),
                          MotionEntrance(
                            index: 1,
                            child: ProfileSectionCard(
                              title: isStudent
                                  ? 'Personal & Academic'
                                  : 'Personal details',
                              icon: Icons.person_outline,
                              badge: isAdmin ? 'Staff account' : 'KYC Verified',
                              child: Column(
                                children: [
                                  ProfileDetailRow(
                                    label: 'Registered Mobile',
                                    value: phone,
                                    icon: hasValidPhone ? Icons.chat : null,
                                    iconText: hasValidPhone ? 'WhatsApp' : null,
                                  ),
                                  const SizedBox(height: 8),
                                  ProfileDetailRow(
                                    label: isAdmin
                                        ? 'Email'
                                        : isStudent
                                        ? 'Email & Campus'
                                        : 'Email & Workplace',
                                    value: email,
                                    subtext: isAdmin ? null : institution,
                                  ),
                                  if (!isAdmin) ...[
                                    const SizedBox(height: 8),
                                    ProfileDetailRow(
                                      label: 'Guardian / Emergency Contact',
                                      value: guardianName,
                                      subtext: guardianPhone,
                                    ),
                                  ],
                                  const SizedBox(height: 12),
                                  Align(
                                    alignment: AlignmentDirectional.centerEnd,
                                    child: TextButton.icon(
                                      key: const ValueKey(
                                        'edit-profile-button',
                                      ),
                                      style: TextButton.styleFrom(
                                        minimumSize: const Size(48, 48),
                                      ),
                                      onPressed:
                                          (_isSavingProfile ||
                                              _profileWriteUncertain)
                                          ? null
                                          : () => _editProfileDetails(
                                              includeResidentFields: !isAdmin,
                                            ),
                                      icon: _isSavingProfile
                                          ? const SizedBox(
                                              width: 16,
                                              height: 16,
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2,
                                              ),
                                            )
                                          : const Icon(
                                              Icons.edit_outlined,
                                              size: 18,
                                            ),
                                      label: const Text('Edit Details'),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          if (!isAdmin) ...[
                            const SizedBox(height: 16),
                            MotionEntrance(
                              index: 2,
                              child: ProfileSectionCard(
                                title: 'Room & Agreement',
                                icon: Icons.apartment,
                                badge: 'Active Lease',
                                child: Column(
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Container(
                                            padding: const EdgeInsets.all(12),
                                            decoration: BoxDecoration(
                                              color: palette.surface50,
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                            ),
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  'Move-in Date',
                                                  style: TextStyle(
                                                    fontSize: 11,
                                                    color: palette.ink500,
                                                  ),
                                                ),
                                                const SizedBox(height: 4),
                                                Text(
                                                  moveInDate == null
                                                      ? 'Not recorded'
                                                      : _moveInDateFormat
                                                            .format(moveInDate),
                                                  style: TextStyle(
                                                    fontSize: 14,
                                                    fontWeight: FontWeight.bold,
                                                    color: palette.ink900,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Container(
                                            padding: const EdgeInsets.all(12),
                                            decoration: BoxDecoration(
                                              color: palette.surface50,
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                            ),
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  'Monthly Tariff',
                                                  style: TextStyle(
                                                    fontSize: 11,
                                                    color: palette.ink500,
                                                  ),
                                                ),
                                                const SizedBox(height: 4),
                                                Text(
                                                  _monthlyTariff == null
                                                      ? 'Not recorded'
                                                      : '${Money.format(_monthlyTariff!)}/mo',
                                                  style: TextStyle(
                                                    fontSize: 14,
                                                    fontWeight: FontWeight.bold,
                                                    color: palette.brand700,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 12),
                                    Container(
                                      width: double.infinity,
                                      padding: const EdgeInsets.all(12),
                                      decoration: BoxDecoration(
                                        color: palette.surface100,
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Wrap(
                                        alignment: WrapAlignment.spaceBetween,
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        spacing: 8,
                                        runSpacing: 6,
                                        children: [
                                          Text(
                                            (_profile?['deposit_paid'] == true)
                                                ? 'Security Deposit Held'
                                                : 'Security Deposit Pending',
                                            style: TextStyle(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w500,
                                              color:
                                                  (_profile?['deposit_paid'] ==
                                                      true)
                                                  ? palette.ink700
                                                  : palette.statusDanger,
                                            ),
                                          ),
                                          Text(
                                            deposit == null
                                                ? 'Not recorded'
                                                : Money.format(deposit),
                                            style: TextStyle(
                                              fontSize: 14,
                                              fontWeight: FontWeight.bold,
                                              color:
                                                  (_profile?['deposit_paid'] ==
                                                      true)
                                                  ? palette.brand700
                                                  : palette.statusDanger,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(height: 16),
                            MotionEntrance(
                              index: 3,
                              child: ProfileSectionCard(
                                title: 'Hostel Resident Wi-Fi',
                                icon: Icons.wifi_tethering,
                                badge: '300 Mbps',
                                child: Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: palette.surface50,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Wrap(
                                    alignment: WrapAlignment.spaceBetween,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    spacing: 12,
                                    runSpacing: 8,
                                    children: [
                                      Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            'Network SSID',
                                            style: TextStyle(
                                              fontSize: 11,
                                              color: palette.ink500,
                                            ),
                                          ),
                                          const SizedBox(height: 4),
                                          Text(
                                            'SabariNest_Girls_5G',
                                            style: TextStyle(
                                              fontSize: 14,
                                              fontWeight: FontWeight.bold,
                                              color: palette.ink900,
                                            ),
                                          ),
                                          if (_hostelWifiPassword.isEmpty) ...[
                                            const SizedBox(height: 4),
                                            Text(
                                              'Password available at warden desk',
                                              style: TextStyle(
                                                fontSize: 11.5,
                                                color: palette.ink500,
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                      if (_hostelWifiPassword.isNotEmpty)
                                        MotionPress(
                                          enabled: true,
                                          child: ElevatedButton.icon(
                                            onPressed: () => unawaited(
                                              copyWithFeedback(
                                                context,
                                                _hostelWifiPassword,
                                                'Wi-Fi password',
                                              ),
                                            ),
                                            icon: const Icon(
                                              Icons.content_copy,
                                              size: 14,
                                            ),
                                            label: const Text(
                                              'Copy',
                                              style: TextStyle(fontSize: 12),
                                            ),
                                            style: ElevatedButton.styleFrom(
                                              backgroundColor: palette.surface0,
                                              foregroundColor: palette.brand700,
                                              minimumSize: const Size(48, 48),
                                              elevation: 1,
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 14,
                                                  ),
                                              shape: RoundedRectangleBorder(
                                                borderRadius:
                                                    BorderRadius.circular(8),
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(height: 16),
                          const NotificationPermissionNotice(),
                          MotionEntrance(
                            index: 4,
                            child: ProfileSectionCard(
                              title: 'App Settings',
                              icon: Icons.settings,
                              badge: 'Customize',
                              child: ValueListenableBuilder<ThemeMode>(
                                valueListenable: appThemeMode,
                                builder: (context, currentMode, _) {
                                  return ThemeModeSlider(
                                    currentMode: currentMode,
                                    onModeChanged: (mode) {
                                      appThemeMode.value = mode;
                                    },
                                  );
                                },
                              ),
                            ),
                          ),
                          const SizedBox(height: 32),
                          MotionEntrance(
                            index: 5,
                            child: SizedBox(
                              width: double.infinity,
                              child: MotionPress(
                                enabled: !_isSigningOut,
                                child: ElevatedButton.icon(
                                  onPressed: _isSigningOut
                                      ? null
                                      : _confirmAndSignOut,
                                  icon: MotionSwitcher(
                                    retainOutgoing: false,
                                    child: _isSigningOut
                                        ? const SizedBox(
                                            key: ValueKey('logout-spinner'),
                                            width: 18,
                                            height: 18,
                                            child: MotionProgress(
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2,
                                              ),
                                            ),
                                          )
                                        : const Icon(
                                            Icons.logout,
                                            key: ValueKey('logout-icon'),
                                          ),
                                  ),
                                  label: Text(
                                    _isSigningOut
                                        ? 'Logging out…'
                                        : 'Log Out from Device',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: palette.pink100,
                                    foregroundColor: palette.statusDanger,
                                    disabledBackgroundColor: palette.pink100
                                        .withValues(alpha: 0.7),
                                    disabledForegroundColor:
                                        palette.statusDanger,
                                    minimumSize: const Size(
                                      double.infinity,
                                      48,
                                    ),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                      vertical: 12,
                                    ),
                                    elevation: 0,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 16),
                          Text(
                            isAdmin
                                ? "Sabari's Nest Hostel management v2.4.1\nBBMP Safety Compliant • 24/7 CCTV Monitored PG"
                                : "Sabari's Nest Resident Companion v2.4.1\nBBMP Safety Compliant • 24/7 CCTV Monitored PG",
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 11,
                              color: palette.ink500,
                              height: 1.5,
                            ),
                          ),
                          const SizedBox(height: 24),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
