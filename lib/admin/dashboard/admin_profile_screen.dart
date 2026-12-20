import 'dart:async';

import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/native/hostel_rust_bridge.dart';
import '../../core/network/app_error_handler.dart';
import '../../core/network/app_failure.dart';
import '../../core/network/external_uri.dart';
import '../../core/state/load_state.dart';
import '../../core/state/refresh_coordinator.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/motion.dart';
import '../../shared/glass/frosted_glass_card.dart';
import '../../shared/widgets/app_avatar.dart';
import '../../shared/widgets/app_state_widgets.dart';
import '../../shared/widgets/edit_profile_dialog.dart';
import '../../shared/widgets/theme_mode_slider.dart';

class AdminProfileScreen extends StatefulWidget {
  const AdminProfileScreen({
    super.key,
    @visibleForTesting this.client,
    @visibleForTesting this.pickAvatarBytes,
  });

  final SupabaseClient? client;
  final Future<Uint8List?> Function()? pickAvatarBytes;

  @override
  State<AdminProfileScreen> createState() => _AdminProfileScreenState();
}

class _AdminProfileScreenState extends State<AdminProfileScreen> {
  SupabaseClient get _supabase => widget.client ?? Supabase.instance.client;
  final _load = LoadStateController();
  late final _refresh = RefreshCoordinator(_loadProfile);

  Map<String, dynamic>? _profile;
  bool _isUploadingAvatar = false;
  bool _avatarWriteUncertain = false;
  bool _isSavingProfile = false;
  bool _profileWriteUncertain = false;
  bool _confirmingSignOut = false;
  bool _isSigningOut = false;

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
  void didUpdateWidget(AdminProfileScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.client != widget.client) {
      _load.reset();
      unawaited(_fetchProfile());
    }
  }

  @override
  void dispose() {
    _refresh.dispose();
    _load.dispose();
    super.dispose();
  }

  static String? _nonEmpty(Object? value) {
    final text = value?.toString().trim() ?? '';
    return text.isEmpty ? null : text;
  }

  Future<void> _fetchProfile() => _refresh.refresh();

  Future<void> _loadProfile() async {
    if (!mounted) return;
    _load.begin();
    final user = _supabase.auth.currentUser;
    if (user == null) {
      _load.fail(const AppSessionExpiredException());
      return;
    }
    try {
      final res = await _supabase
          .from('profiles')
          .select('name, phone, avatar_url, role')
          .eq('id', user.id)
          .maybeSingle()
          .timeout(const Duration(seconds: 15));
      if (!mounted) return;
      if (_supabase.auth.currentUser?.id != user.id) {
        _load.fail(const AppSessionExpiredException());
        return;
      }
      setState(() {
        _profile = res == null
            ? null
            : {
                ...res,
                'avatar_url': parseHttpsUri(res['avatar_url'])?.toString(),
              };
        _avatarWriteUncertain = false;
        _profileWriteUncertain = false;
      });
      _load.succeed(empty: res == null);
    } catch (error) {
      if (mounted) _load.fail(error);
    }
  }

  Future<void> _editProfileDetails() async {
    if (_isSavingProfile || _profileWriteUncertain || _profile == null) return;
    final user = _supabase.auth.currentUser;
    if (user == null) {
      showAppFailure(context, const AppSessionExpiredException());
      return;
    }

    final edited = await showEditProfileDialog(
      context,
      initialName: _nonEmpty(_profile?['name']) ?? '',
      initialPhone: _nonEmpty(_profile?['phone']) ?? '',
      includeResidentFields: false,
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
      }
      await _fetchProfile();
      if (mounted) {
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
    final user = _supabase.auth.currentUser;
    if (user == null) {
      showAppFailure(context, const AppSessionExpiredException());
      return;
    }

    setState(() => _isUploadingAvatar = true);
    try {
      Uint8List? bytes;
      if (widget.pickAvatarBytes != null) {
        bytes = await widget.pickAvatarBytes!();
      } else {
        final picked = await ImagePicker().pickImage(
          source: ImageSource.gallery,
          maxWidth: 1080,
          maxHeight: 1080,
          imageQuality: 90,
        );
        bytes = await picked?.readAsBytes();
      }
      if (bytes == null ||
          !mounted ||
          _supabase.auth.currentUser?.id != user.id) {
        return;
      }

      Uint8List uploadBytes = bytes;
      try {
        uploadBytes = await HostelRustBridge.instance.optimizeAvatarPng(bytes);
      } catch (_) {
        uploadBytes = bytes;
      }
      if (!mounted || _supabase.auth.currentUser?.id != user.id) return;

      final filePath = '${user.id}_avatar.png';
      await _supabase.storage
          .from('avatars')
          .uploadBinary(
            filePath,
            uploadBytes,
            fileOptions: const FileOptions(
              upsert: true,
              contentType: 'image/png',
            ),
          )
          .timeout(const Duration(seconds: 15));

      final baseUri = Uri.parse(
        _supabase.storage.from('avatars').getPublicUrl(filePath),
      );
      final avatarUrl = baseUri
          .replace(
            queryParameters: <String, String>{
              ...baseUri.queryParameters,
              't': '${DateTime.now().millisecondsSinceEpoch}',
            },
          )
          .toString();

      if (_supabase.auth.currentUser?.id != user.id) return;
      await _supabase
          .from('profiles')
          .update({'avatar_url': avatarUrl})
          .eq('id', user.id)
          .select('id')
          .single()
          .timeout(const Duration(seconds: 15));

      if (!mounted || _supabase.auth.currentUser?.id != user.id) return;
      setState(() {
        if (_profile != null) {
          _profile = {
            ..._profile!,
            'avatar_url': parseHttpsUri(avatarUrl)?.toString(),
          };
        }
        _avatarWriteUncertain = false;
        _profileWriteUncertain = false;
      });
      await _fetchProfile();
      if (mounted) {
        unawaited(HapticFeedback.lightImpact());
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Profile photo saved.')));
      }
    } catch (error) {
      if (mounted) {
        if (AppFailure.from(error).isConnectionFailure) {
          setState(() => _avatarWriteUncertain = true);
        }
        showActionFailure(
          context,
          error,
          fallback: 'Could not upload your photo. Refresh before trying again.',
        );
      }
    } finally {
      if (mounted) setState(() => _isUploadingAvatar = false);
    }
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

      if (mounted && _supabase.auth.currentUser?.id == user.id) {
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
            .remove(['${user.id}_avatar.png'])
            .timeout(const Duration(seconds: 15));
      } catch (storageError) {
        reportAppError(storageError, source: 'admin.avatar_storage_remove');
      }

      await _fetchProfile();
      if (mounted) {
        unawaited(HapticFeedback.lightImpact());
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Profile photo removed.')));
      }
    } catch (error) {
      if (mounted) {
        if (AppFailure.from(error).isConnectionFailure) {
          setState(() => _avatarWriteUncertain = true);
        }
        showActionFailure(
          context,
          error,
          fallback: 'Could not remove your photo. Refresh before trying again.',
        );
      }
    } finally {
      if (mounted) setState(() => _isUploadingAvatar = false);
    }
  }

  void _showPhotoOptions() {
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
                      unawaited(_showFullscreenAvatar(avatarUrl));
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

  Future<void> _showFullscreenAvatar(String avatarUrl) {
    final safeUri = parseHttpsUri(avatarUrl);
    if (safeUri == null) return Future<void>.value();
    return showMotionDialog<void>(
      context: context,
      builder: (dialogContext) => Dialog(
        backgroundColor: Colors.black,
        insetPadding: const EdgeInsets.all(16),
        child: SafeArea(
          child: Stack(
            children: [
              InteractiveViewer(
                child: Center(
                  child: Image.network(
                    safeUri.toString(),
                    fit: BoxFit.contain,
                    errorBuilder: (_, _, _) => const Icon(
                      Icons.broken_image_outlined,
                      color: Colors.white70,
                      size: 48,
                    ),
                  ),
                ),
              ),
              PositionedDirectional(
                top: 8,
                end: 8,
                child: IconButton(
                  tooltip: 'Close photo',
                  onPressed: () => Navigator.pop(dialogContext),
                  icon: const Icon(Icons.close, color: Colors.white),
                ),
              ),
            ],
          ),
        ),
      ),
    );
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
            content: const SingleChildScrollView(
              child: Text('Are you sure you want to log out from this device?'),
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
        setState(() => _isSigningOut = true);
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
              title: const Text('Profile & Settings'),
            ),
            body: LoadStateView(
              state: _load,
              onRetry: _fetchProfile,
              loadingLabel: 'Loading profile…',
              empty: AppEmptyState(
                title: 'Profile unavailable',
                message: 'Your staff profile could not be found.',
                onAction: _fetchProfile,
              ),
              child: const SizedBox.shrink(),
            ),
          );
        }

        final user = _supabase.auth.currentUser;
        final name = _nonEmpty(_profile?['name']) ?? 'Staff Member';
        final phone = _nonEmpty(_profile?['phone']) ?? 'Not provided';
        final email = _nonEmpty(user?.email) ?? 'Not provided';
        final role =
            _profile?['role']?.toString().trim().toLowerCase() ?? 'staff';
        final roleTitle = switch (role) {
          'admin' => 'Administrator',
          'warden' => 'Warden',
          _ => 'Staff',
        };
        final avatarUrl = _profile?['avatar_url']?.toString();

        return Scaffold(
          backgroundColor: palette.surface,
          appBar: AppBar(
            toolbarHeight: toolbarHeight,
            backgroundColor: palette.surface0,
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
                      24,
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
                            padding: const EdgeInsets.all(16),
                            borderRadius: 16,
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Semantics(
                                  button: true,
                                  label: 'Change profile photo',
                                  child: InkWell(
                                    onTap:
                                        _isUploadingAvatar ||
                                            _avatarWriteUncertain
                                        ? null
                                        : _showPhotoOptions,
                                    customBorder: const CircleBorder(),
                                    child: ConstrainedBox(
                                      constraints: const BoxConstraints(
                                        minWidth: 48,
                                        minHeight: 48,
                                      ),
                                      child: Stack(
                                        alignment: Alignment.center,
                                        children: [
                                          AppAvatar(
                                            radius: 30,
                                            imageUrl: avatarUrl,
                                            name: name,
                                            backgroundColor: palette.mint100,
                                            foregroundColor: palette.brand700,
                                            fontSize: 22,
                                          ),
                                          if (_isUploadingAvatar)
                                            const MotionProgress(
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2,
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 16),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        name,
                                        style: TextStyle(
                                          fontSize: 20,
                                          fontWeight: FontWeight.bold,
                                          color: palette.ink900,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        '#SN-${role.toUpperCase()} • $roleTitle',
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
                          ),
                        ),
                        const SizedBox(height: 16),
                        MotionEntrance(
                          index: 1,
                          child: FrostedGlassCard(
                            padding: const EdgeInsets.all(16),
                            borderRadius: 16,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Personal details',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.bold,
                                    color: palette.ink900,
                                  ),
                                ),
                                const SizedBox(height: 12),
                                _ProfileDetailRow(
                                  label: 'Registered Mobile',
                                  value: phone,
                                  palette: palette,
                                ),
                                const SizedBox(height: 8),
                                _ProfileDetailRow(
                                  label: 'Email',
                                  value: email,
                                  palette: palette,
                                ),
                                const SizedBox(height: 12),
                                Align(
                                  alignment: AlignmentDirectional.centerEnd,
                                  child: TextButton.icon(
                                    key: const ValueKey('edit-profile-button'),
                                    style: TextButton.styleFrom(
                                      minimumSize: const Size(48, 48),
                                    ),
                                    onPressed:
                                        (_isSavingProfile ||
                                            _profileWriteUncertain)
                                        ? null
                                        : _editProfileDetails,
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
                        const SizedBox(height: 16),
                        const NotificationPermissionNotice(),
                        MotionEntrance(
                          index: 2,
                          child: FrostedGlassCard(
                            padding: const EdgeInsets.all(16),
                            borderRadius: 16,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'App Settings',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.bold,
                                    color: palette.ink900,
                                  ),
                                ),
                                const SizedBox(height: 12),
                                ValueListenableBuilder<ThemeMode>(
                                  valueListenable: appThemeMode,
                                  builder: (context, currentMode, _) =>
                                      ThemeModeSlider(
                                        currentMode: currentMode,
                                        onModeChanged: (mode) {
                                          appThemeMode.value = mode;
                                        },
                                      ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 24),
                        MotionEntrance(
                          index: 3,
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
                                minimumSize: const Size(double.infinity, 48),
                                elevation: 0,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          "Sabari's Nest Hostel management v2.4.1\nBBMP Safety Compliant • 24/7 CCTV Monitored PG",
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 11,
                            color: palette.ink500,
                            height: 1.5,
                          ),
                        ),
                      ],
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

class _ProfileDetailRow extends StatelessWidget {
  const _ProfileDetailRow({
    required this.label,
    required this.value,
    required this.palette,
  });

  final String label;
  final String value;
  final AppPalette palette;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.surface50,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(fontSize: 11, color: palette.ink500)),
          const SizedBox(height: 2),
          Text(
            value,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: palette.ink900,
            ),
          ),
        ],
      ),
    );
  }
}
