import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:image_picker/image_picker.dart';

import 'dart:ui' as ui;

import 'package:crop_image/crop_image.dart';
import 'package:intl/intl.dart';

import '../core/theme/motion.dart';
import '../core/theme/app_theme.dart';
import '../shared/utils/bed_number.dart';
import '../core/services/account_role.dart';
import '../shared/widgets/bouncing_button.dart';
import '../shared/glass/frosted_glass_card.dart';
import '../shared/widgets/theme_mode_slider.dart';
import '../core/network/external_uri.dart';
import '../core/services/time_service.dart';
import '../core/network/app_failure.dart';
import '../shared/widgets/app_state_widgets.dart';
import '../core/state/load_state.dart';
import '../core/state/refresh_coordinator.dart';
import 'payments/payments_models.dart';
import 'payments/widgets/payments_theme.dart';

const _hostelWifiPassword = String.fromEnvironment('HOSTEL_WIFI_PASSWORD');

class StudentProfileScreen extends StatefulWidget {
  const StudentProfileScreen({super.key});

  @override
  State<StudentProfileScreen> createState() => _StudentProfileScreenState();
}

class _StudentProfileScreenState extends State<StudentProfileScreen> {
  final _supabase = Supabase.instance.client;
  bool _showDigitalId = false;
  final _load = LoadStateController();
  late final _refresh = RefreshCoordinator(_loadProfile);
  bool _isUploadingAvatar = false;
  bool _avatarWriteUncertain = false;
  bool _isSigningOut = false;
  Map<String, dynamic>? _profile;

  num? _monthlyTariff;

  @override
  void initState() {
    super.initState();
    _fetchProfile();
  }

  @override
  void dispose() {
    _refresh.dispose();
    _load.dispose();
    super.dispose();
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
      final results = await Future.wait<dynamic>([
        _supabase
            .from('profiles')
            .select(
              'name, phone, institution, avatar_url, room_no, bed_no, created_at, deposit_paid, security_deposit, role',
            )
            .eq('id', user.id)
            .maybeSingle(),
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
      if (mounted) {
        if (_supabase.auth.currentUser?.id != user.id) {
          _load.fail(const AppSessionExpiredException());
          return;
        }
        final tariff = rentRes == null
            ? null
            : RentInvoice.fromJson(rentRes).amountDue;
        setState(() {
          _profile = res == null
              ? null
              : {
                  ...res,
                  'avatar_url': parseHttpsUri(res['avatar_url'])?.toString(),
                };
          _monthlyTariff = tariff;
          _avatarWriteUncertain = false;
        });
        _load.succeed(empty: res == null);
      }
    } catch (e) {
      if (mounted) _load.fail(e);
    }
  }

  String _formatBedNo(Object? bedNo) =>
      bedNo == null ? '—' : normalizedBedNumber(bedNo.toString().trim());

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

  Future<void> _chooseAndUploadAvatar() async {
    final user = _supabase.auth.currentUser;
    if (user == null) throw const AppSessionExpiredException();

    final picker = ImagePicker();
    // Downscale at pick time: an avatar never needs a 12MP image, and decoding
    // the full-resolution photo for the cropper can exhaust memory.
    final image = await picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 1080,
      maxHeight: 1080,
      imageQuality: 90,
    );
    if (image == null) return;

    final bytes = await image.readAsBytes();

    // Show cropper dialog
    if (!mounted) return;
    final controller = CropController(aspectRatio: 1.0);
    Uint8List? croppedBytes;
    var cropping = false;
    try {
      croppedBytes = await showMotionDialog<Uint8List>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => PopScope(
            canPop: !cropping,
            child: AlertDialog(
              backgroundColor: ThemeColors.surface,
              title: const Text('Crop Profile Picture'),
              content: SizedBox(
                width: 400,
                height: 400,
                child: CropImage(
                  controller: controller,
                  image: Image.memory(
                    bytes,
                    frameBuilder: MotionImage.frameBuilder,
                  ),
                  paddingSize: 25.0,
                  alwaysMove: true,
                ),
              ),
              actions: [
                MotionPress(
                  enabled: !cropping,
                  child: TextButton(
                    onPressed: cropping ? null : () => Navigator.pop(ctx, null),
                    child: const Text('Cancel'),
                  ),
                ),
                MotionPress(
                  enabled: !cropping,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: ThemeColors.brand700,
                      foregroundColor: Theme.of(context).colorScheme.onPrimary,
                    ),
                    onPressed: cropping
                        ? null
                        : () async {
                            setDialogState(() => cropping = true);
                            try {
                              final bitmap = await controller.croppedBitmap();
                              try {
                                final data = await bitmap.toByteData(
                                  format: ui.ImageByteFormat.png,
                                );
                                if (!ctx.mounted || data == null) return;
                                Navigator.pop(ctx, data.buffer.asUint8List());
                              } finally {
                                bitmap.dispose();
                              }
                            } catch (error) {
                              if (ctx.mounted) {
                                ScaffoldMessenger.of(ctx).showSnackBar(
                                  const SnackBar(
                                    content: Text(
                                      'Could not crop this image. Please choose another photo.',
                                    ),
                                  ),
                                );
                              }
                            } finally {
                              if (ctx.mounted) {
                                setDialogState(() => cropping = false);
                              }
                            }
                          },
                    child: const Text('Crop & Upload'),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    } finally {
      controller.dispose();
    }

    if (!mounted ||
        croppedBytes == null ||
        _supabase.auth.currentUser?.id != user.id) {
      return;
    }

    setState(() => _isUploadingAvatar = true);
    try {
      final fileName = '${user.id}_avatar.png';
      final filePath = fileName;

      // Upload to storage
      await _supabase.storage
          .from('avatars')
          .uploadBinary(
            filePath,
            croppedBytes,
            fileOptions: const FileOptions(
              upsert: true,
              contentType: 'image/png',
            ),
          )
          .timeout(const Duration(seconds: 15));

      // Get public URL (add timestamp to bust cache)
      final avatarUrl =
          '${_supabase.storage.from('avatars').getPublicUrl(filePath)}?t=${DateTime.now().millisecondsSinceEpoch}';

      // Update profile
      if (_supabase.auth.currentUser?.id != user.id) return;
      await _supabase
          .from('profiles')
          .update({'avatar_url': avatarUrl})
          .eq('id', user.id)
          .select('id')
          .single()
          .timeout(const Duration(seconds: 15));

      // Reload profile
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
    } finally {
      if (mounted) {
        setState(() => _isUploadingAvatar = false);
      }
    }
  }

  void _showProfilePicOptions() {
    showMotionBottomSheet(
      context: context,
      backgroundColor: ThemeColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_profile?['avatar_url'] != null)
              ListTile(
                leading: Icon(Icons.fullscreen, color: ThemeColors.brand700),
                title: const Text('View Photo'),
                onTap: () {
                  Navigator.pop(context);
                  _viewPhotoFullscreen();
                },
              ),
            ListTile(
              leading: Icon(Icons.photo_camera, color: ThemeColors.brand700),
              title: const Text('Change Photo'),
              onTap: () {
                Navigator.pop(context);
                _pickAndUploadAvatar();
              },
            ),
            if (_profile?['avatar_url'] != null)
              ListTile(
                leading: Icon(Icons.delete, color: ThemeColors.statusDanger),
                title: Text(
                  'Remove Photo',
                  style: TextStyle(color: ThemeColors.statusDanger),
                ),
                onTap: () {
                  Navigator.pop(context);
                  _removeAvatar();
                },
              ),
          ],
        ),
      ),
    );
  }

  void _viewPhotoFullscreen() {
    if (_profile?['avatar_url'] == null) return;
    showMotionDialog(
      context: context,
      builder: (_) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: EdgeInsets.zero,
        child: Stack(
          alignment: Alignment.center,
          children: [
            InteractiveViewer(
              child: Image.network(
                frameBuilder: MotionImage.frameBuilder,
                _profile!['avatar_url'],
                semanticLabel: 'Profile photo',
                errorBuilder: (_, _, _) =>
                    const Icon(Icons.person, size: 80, color: Colors.white),
                fit: BoxFit.contain,
                width: double.infinity,
                height: double.infinity,
              ),
            ),
            Positioned(
              top: 40,
              right: 20,
              child: MotionPress(
                enabled: true,
                child: IconButton(
                  tooltip: 'Close photo',
                  icon: const Icon(Icons.close, color: Colors.white, size: 30),
                  onPressed: () => Navigator.pop(context),
                ),
              ),
            ),
          ],
        ),
      ),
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
      await _fetchProfile();
      if (mounted) {
        unawaited(HapticFeedback.lightImpact());
        showPaymentSnack(context, 'Profile photo removed.');
      }
    } catch (e) {
      if (mounted) {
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

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([isBlackAndWhiteTheme, _load]),
      builder: (context, _) {
        final isDark = isBlackAndWhiteTheme.value;
        final toolbarHeight = (MediaQuery.textScalerOf(context).scale(30) * 1.2)
            .clamp(kToolbarHeight, double.infinity);
        if (!_load.hasLoaded || _profile == null) {
          return Scaffold(
            backgroundColor: ThemeColors.surface,
            appBar: AppBar(title: const Text('Profile')),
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
        final name = _profile?['name']?.toString() ?? 'Student Name';
        final phone = _profile?['phone']?.toString() ?? '+91 XXXXXXXXXX';
        final institution =
            _profile?['institution']?.toString() ?? 'Not Provided';
        final email = user?.email ?? '';
        final role =
            _profile?['role']?.toString().trim().toLowerCase() ?? 'student';
        final isAdmin = isStaffRole(role);
        final isStudent = role == 'student';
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

        return AnimatedContainer(
          duration: AppMotion.durationOf(context, AppMotion.standard),
          curve: AppMotion.move,
          color: ThemeColors.surface,
          child: Scaffold(
            backgroundColor: Colors.transparent,
            appBar: PreferredSize(
              preferredSize: Size.fromHeight(toolbarHeight),
              child: AnimatedContainer(
                duration: AppMotion.durationOf(context, AppMotion.standard),
                curve: AppMotion.move,
                decoration: BoxDecoration(
                  color: ThemeColors.surface0,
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
                      Icon(Icons.person_outline, color: ThemeColors.brand700),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              "Sabari's Nest",
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 14,
                                color: ThemeColors.brand700,
                              ),
                            ),
                            Text(
                              "Profile & Settings",
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                                color: ThemeColors.ink900,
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
                    onRefresh: _fetchProfile,
                    child: SingleChildScrollView(
                      physics: const AlwaysScrollableScrollPhysics(
                        parent: BouncingScrollPhysics(),
                      ),
                      padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (_avatarWriteUncertain) ...[
                            const Text(
                              'Could not confirm the photo change. Refresh your profile before trying again.',
                            ),
                            MotionPress(
                              enabled: true,
                              child: TextButton(
                                onPressed: _fetchProfile,
                                child: const Text('Refresh profile'),
                              ),
                            ),
                          ],
                          // Top Resident Hero Card
                          MotionEntrance(
                            index: 0,
                            child: FrostedGlassCard(
                              padding: const EdgeInsets.all(16),
                              borderRadius: 16,
                              child: Column(
                                children: [
                                  Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      BouncingButton(
                                        onTap:
                                            _isUploadingAvatar ||
                                                _avatarWriteUncertain
                                            ? null
                                            : _showProfilePicOptions,
                                        child: Stack(
                                          alignment: Alignment.center,
                                          children: [
                                            CircleAvatar(
                                              radius: 32,
                                              backgroundColor:
                                                  ThemeColors.mint100,
                                              backgroundImage:
                                                  _profile?['avatar_url'] !=
                                                      null
                                                  ? ResizeImage(
                                                      NetworkImage(
                                                        _profile!['avatar_url'],
                                                      ),
                                                      width: 256,
                                                    )
                                                  : null,
                                              onBackgroundImageError:
                                                  _profile?['avatar_url'] ==
                                                      null
                                                  ? null
                                                  : (_, _) {},
                                              child:
                                                  _profile?['avatar_url'] ==
                                                      null
                                                  ? Text(
                                                      name.isNotEmpty
                                                          ? name[0]
                                                                .toUpperCase()
                                                          : 'S',
                                                      style: TextStyle(
                                                        fontSize: 24,
                                                        fontWeight:
                                                            FontWeight.bold,
                                                        color: ThemeColors
                                                            .brand700,
                                                      ),
                                                    )
                                                  : null,
                                            ),
                                            if (_isUploadingAvatar)
                                              MotionProgress(
                                                child:
                                                    CircularProgressIndicator(
                                                      color:
                                                          ThemeColors.brand700,
                                                      strokeWidth: 3,
                                                    ),
                                              )
                                            else
                                              Positioned(
                                                bottom: 0,
                                                right: 0,
                                                child: Container(
                                                  padding: const EdgeInsets.all(
                                                    4,
                                                  ),
                                                  decoration: BoxDecoration(
                                                    color:
                                                        _profile?['avatar_url'] ==
                                                            null
                                                        ? ThemeColors.brand700
                                                        : ThemeColors.surface0,
                                                    shape: BoxShape.circle,
                                                    border:
                                                        _profile?['avatar_url'] ==
                                                            null
                                                        ? null
                                                        : Border.all(
                                                            color: ThemeColors
                                                                .surfaceContainer,
                                                            width: 1.5,
                                                          ),
                                                  ),
                                                  child: Icon(
                                                    _profile?['avatar_url'] ==
                                                            null
                                                        ? Icons.camera_alt
                                                        : Icons.edit,
                                                    size: 14,
                                                    color:
                                                        _profile?['avatar_url'] ==
                                                            null
                                                        ? Theme.of(context)
                                                              .colorScheme
                                                              .onPrimary
                                                        : ThemeColors.ink500,
                                                  ),
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: 16),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                Expanded(
                                                  child: Text(
                                                    name,
                                                    style: TextStyle(
                                                      fontSize: 20,
                                                      fontWeight:
                                                          FontWeight.bold,
                                                      color: ThemeColors.ink900,
                                                    ),
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                  ),
                                                ),
                                                Container(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 8,
                                                        vertical: 2,
                                                      ),
                                                  decoration: BoxDecoration(
                                                    color: ThemeColors.mint100,
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          12,
                                                        ),
                                                  ),
                                                  child: Row(
                                                    children: [
                                                      Container(
                                                        width: 6,
                                                        height: 6,
                                                        decoration:
                                                            BoxDecoration(
                                                              color: ThemeColors
                                                                  .brand700,
                                                              shape: BoxShape
                                                                  .circle,
                                                            ),
                                                      ),
                                                      const SizedBox(width: 4),
                                                      Text(
                                                        'Active',
                                                        style: TextStyle(
                                                          color: ThemeColors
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
                                            const SizedBox(height: 4),
                                            Text(
                                              accountLabel,
                                              style: TextStyle(
                                                fontSize: 13,
                                                color: ThemeColors.ink500,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 16),

                                  if (!isAdmin) ...[
                                    // Room Pill Banner
                                    Container(
                                      padding: const EdgeInsets.all(12),
                                      decoration: BoxDecoration(
                                        color: ThemeColors.mint100.withValues(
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
                                                color: ThemeColors.brand700,
                                                size: 20,
                                              ),
                                              const SizedBox(width: 8),
                                              Flexible(
                                                child: Text(
                                                  _profile?['room_no'] !=
                                                              null &&
                                                          _profile?['bed_no'] !=
                                                              null
                                                      ? 'Room ${_profile!['room_no']} • Bed ${_formatBedNo(_profile!['bed_no'])}'
                                                      : 'Room not assigned',
                                                  style: TextStyle(
                                                    fontWeight: FontWeight.bold,
                                                    color: ThemeColors.brand700,
                                                    fontSize: 14,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                          if (_profile?['room_no'] != null)
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 6,
                                                    vertical: 2,
                                                  ),
                                              decoration: BoxDecoration(
                                                color: ThemeColors.surface0,
                                                borderRadius:
                                                    BorderRadius.circular(6),
                                              ),
                                              child: Text(
                                                _profile!['room_no']
                                                        .toString()
                                                        .startsWith('S')
                                                    ? '2nd Floor'
                                                    : '1st Floor',
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  color: ThemeColors.ink700,
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),

                                    const SizedBox(height: 16),

                                    // Digital ID Trigger
                                    BouncingButton(
                                      onTap: () {
                                        setState(
                                          () =>
                                              _showDigitalId = !_showDigitalId,
                                        );
                                      },
                                      child: SizedBox(
                                        width: double.infinity,
                                        child: ElevatedButton(
                                          onPressed: null,
                                          style: ElevatedButton.styleFrom(
                                            disabledBackgroundColor:
                                                ThemeColors.brand700,
                                            disabledForegroundColor:
                                                ThemeColors.isDark
                                                ? const Color(0xFF121A18)
                                                : Colors.white,
                                            padding: const EdgeInsets.symmetric(
                                              vertical: 12,
                                            ),
                                            shape: RoundedRectangleBorder(
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                            ),
                                            elevation: 0,
                                          ),
                                          child: AnimatedSwitcher(
                                            duration: AppMotion.durationOf(
                                              context,
                                              AppMotion.standard,
                                            ),
                                            switchInCurve: AppMotion.enter,
                                            switchOutCurve: AppMotion.exit,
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
                                      child: AnimatedSwitcher(
                                        duration: AppMotion.durationOf(
                                          context,
                                          AppMotion.standard,
                                        ),
                                        reverseDuration: AppMotion.durationOf(
                                          context,
                                          AppMotion.micro,
                                        ),
                                        switchInCurve: AppMotion.enter,
                                        switchOutCurve: AppMotion.exit,
                                        child: _showDigitalId
                                            ? Column(
                                                key: const ValueKey(
                                                  'digital_id',
                                                ),
                                                children: [
                                                  const SizedBox(height: 16),
                                                  _buildDigitalIdCard(name),
                                                ],
                                              )
                                            : const SizedBox(
                                                key: ValueKey('empty'),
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

                          // Personal & Academic Credentials Card
                          MotionEntrance(
                            index: 1,
                            child: _buildSectionCard(
                              title: isStudent
                                  ? 'Personal & Academic'
                                  : 'Personal details',
                              icon: Icons.person_outline,
                              badge: isAdmin ? 'Staff account' : 'KYC Verified',
                              child: Column(
                                children: [
                                  _buildDetailRow(
                                    'Registered Mobile',
                                    phone,
                                    icon: Icons.chat,
                                    iconText: 'WhatsApp',
                                  ),
                                  const SizedBox(height: 8),
                                  _buildDetailRow(
                                    isAdmin
                                        ? 'Email'
                                        : isStudent
                                        ? 'Email & Campus'
                                        : 'Email & Workplace',
                                    email,
                                    subtext: isAdmin ? null : institution,
                                  ),
                                ],
                              ),
                            ),
                          ),

                          if (!isAdmin) ...[
                            const SizedBox(height: 16),

                            // Room & Stay Contract Details
                            MotionEntrance(
                              index: 2,
                              child: _buildSectionCard(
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
                                              color: ThemeColors.surface50,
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
                                                    color: ThemeColors.ink500,
                                                  ),
                                                ),
                                                const SizedBox(height: 4),
                                                Text(
                                                  moveInDate == null
                                                      ? 'Not recorded'
                                                      : DateFormat(
                                                          'dd MMM yyyy',
                                                        ).format(moveInDate),
                                                  style: TextStyle(
                                                    fontSize: 14,
                                                    fontWeight: FontWeight.bold,
                                                    color: ThemeColors.ink900,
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
                                              color: ThemeColors.surface50,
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
                                                    color: ThemeColors.ink500,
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
                                                    color: ThemeColors.brand700,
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
                                      padding: const EdgeInsets.all(12),
                                      decoration: BoxDecoration(
                                        color: ThemeColors.surface100,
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
                                                  ? ThemeColors.ink700
                                                  : ThemeColors.statusDanger,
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
                                                  ? ThemeColors.brand700
                                                  : ThemeColors.statusDanger,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],

                          if (!isAdmin) ...[
                            const SizedBox(height: 16),

                            // Wi-Fi Access Card
                            MotionEntrance(
                              index: 3,
                              child: _buildSectionCard(
                                title: 'Hostel Resident Wi-Fi',
                                icon: Icons.wifi_tethering,
                                badge: '300 Mbps',
                                child: Container(
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: ThemeColors.surface50,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              'Network SSID',
                                              style: TextStyle(
                                                fontSize: 11,
                                                color: ThemeColors.ink500,
                                              ),
                                            ),
                                            const SizedBox(height: 4),
                                            Text(
                                              'SabariNest_Girls_5G',
                                              style: TextStyle(
                                                fontSize: 14,
                                                fontWeight: FontWeight.bold,
                                                color: ThemeColors.ink900,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      BouncingButton(
                                        onTap: _hostelWifiPassword.isEmpty
                                            ? null
                                            : () {
                                                copyWithFeedback(
                                                  context,
                                                  _hostelWifiPassword,
                                                  'Wi-Fi password',
                                                );
                                              },
                                        child: ElevatedButton.icon(
                                          onPressed: null,
                                          icon: const Icon(
                                            Icons.content_copy,
                                            size: 14,
                                          ),
                                          label: const Text(
                                            'Copy',
                                            style: TextStyle(fontSize: 12),
                                          ),
                                          style: ElevatedButton.styleFrom(
                                            disabledBackgroundColor:
                                                ThemeColors.surface0,
                                            disabledForegroundColor:
                                                ThemeColors.brand700,
                                            elevation: 1,
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 12,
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

                          // App Settings
                          const NotificationPermissionNotice(),
                          MotionEntrance(
                            index: 4,
                            child: _buildSectionCard(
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

                          // Logout
                          MotionEntrance(
                            index: 5,
                            child: BouncingButton(
                              onTap: _isSigningOut
                                  ? null
                                  : () async {
                                      if (_isSigningOut || !mounted) return;
                                      setState(() => _isSigningOut = true);
                                      Session? signingOutSession;
                                      try {
                                        final confirm = await showMotionDialog<bool>(
                                          context: context,
                                          builder: (context) => AlertDialog(
                                            title: const Text('Confirm Logout'),
                                            content: const Text(
                                              'Are you sure you want to log out from this device?',
                                            ),
                                            actions: [
                                              MotionPress(
                                                enabled: true,
                                                child: TextButton(
                                                  onPressed: () =>
                                                      Navigator.pop(
                                                        context,
                                                        false,
                                                      ),
                                                  child: const Text('Cancel'),
                                                ),
                                              ),
                                              MotionPress(
                                                enabled: true,
                                                child: ElevatedButton(
                                                  onPressed: () =>
                                                      Navigator.pop(
                                                        context,
                                                        true,
                                                      ),
                                                  style:
                                                      ElevatedButton.styleFrom(
                                                        backgroundColor:
                                                            ThemeColors
                                                                .statusDanger,
                                                        foregroundColor:
                                                            Colors.white,
                                                      ),
                                                  child: const Text('Log Out'),
                                                ),
                                              ),
                                            ],
                                          ),
                                        );
                                        if (confirm == true && mounted) {
                                          signingOutSession =
                                              _supabase.auth.currentSession;
                                          await _supabase.auth
                                              .signOut(
                                                scope: SignOutScope.local,
                                              )
                                              .timeout(
                                                const Duration(seconds: 10),
                                              );
                                        }
                                      } catch (error) {
                                        if (context.mounted &&
                                            (signingOutSession == null ||
                                                identical(
                                                  _supabase.auth.currentSession,
                                                  signingOutSession,
                                                ))) {
                                          showActionFailure(
                                            context,
                                            error,
                                            fallback: 'Could not log out. Please try again.',
                                          );
                                        }
                                      } finally {
                                        if (mounted) {
                                          setState(() => _isSigningOut = false);
                                        }
                                      }
                                    },
                              child: SizedBox(
                                width: double.infinity,
                                height: 48,
                                child: ElevatedButton.icon(
                                  onPressed: null,
                                  icon: MotionSwitcher(
                                    child: _isSigningOut
                                        ? const SizedBox(
                                            width: 18,
                                            height: 18,
                                            child: MotionProgress(
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2,
                                              ),
                                            ),
                                          )
                                        : const Icon(Icons.logout),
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
                                    disabledBackgroundColor:
                                        ThemeColors.pink100,
                                    disabledForegroundColor:
                                        ThemeColors.statusDanger,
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
                              color: ThemeColors.ink300,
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

  Widget _buildDigitalIdCard(String name) {
    final userId = _supabase.auth.currentUser?.id ?? '';
    final residentId = userId.isEmpty
        ? '—'
        : userId
              .substring(0, userId.length < 8 ? userId.length : 8)
              .toUpperCase();
    return FrostedGlassCard(
      padding: const EdgeInsets.all(16),
      borderRadius: 16,
      gradient: LinearGradient(
        colors: ThemeColors.isDark
            ? [const Color(0xFF19221E), const Color(0xFF19221E)]
            : [
                const Color(0xFF3A655B).withValues(alpha: 0.88),
                const Color(0xFF4C786D).withValues(alpha: 0.88),
              ],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      ),
      border: Border.all(
        color: ThemeColors.isDark
            ? const Color(0xFF283630)
            : Colors.white.withValues(alpha: 0.25),
        width: 1.0,
      ),
      boxShadow: [
        BoxShadow(
          color: ThemeColors.isDark
              ? Colors.black.withValues(alpha: 0.5)
              : const Color(0xFF3A655B).withValues(alpha: 0.3),
          blurRadius: 16,
          offset: const Offset(0, 6),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.verified_user, color: Colors.white, size: 16),
                  SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      "SABARI'S NEST RESIDENCE",
                      style: TextStyle(
                        color: Colors.white70,
                        fontSize: 10,
                        letterSpacing: 1,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Text(
                  'Resident ID',
                  style: TextStyle(color: Colors.white, fontSize: 10),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      'UID: $residentId',
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _profile?['room_no'] == null
                          ? 'Room not assigned'
                          : 'Room ${_profile!['room_no']} • Bed ${_formatBedNo(_profile?['bed_no'])}',
                      style: const TextStyle(color: Colors.white, fontSize: 12),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(
                  Icons.qr_code_2,
                  size: 56,
                  color: Colors.black87,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Divider(color: Colors.white.withValues(alpha: 0.2), height: 1),
          const SizedBox(height: 8),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              const Text(
                'Curfew Window: 09:30 PM',
                style: TextStyle(color: Colors.white70, fontSize: 11),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.fingerprint, color: ThemeColors.mint500, size: 12),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      'Bio-Verified',
                      style: TextStyle(
                        color: ThemeColors.mint500,
                        fontSize: 11,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSectionCard({
    required String title,
    required IconData icon,
    required String badge,
    required Widget child,
  }) {
    return FrostedGlassCard(
      padding: const EdgeInsets.all(16),
      borderRadius: 16,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, color: ThemeColors.brand700, size: 20),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      title,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: ThemeColors.ink900,
                      ),
                    ),
                  ),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: ThemeColors.mint100,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  badge,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: ThemeColors.brand700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          child,
        ],
      ),
    );
  }

  Widget _buildDetailRow(
    String label,
    String value, {
    IconData? icon,
    String? iconText,
    String? subtext,
  }) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: ThemeColors.surface50,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(fontSize: 11, color: ThemeColors.ink500),
                ),
                const SizedBox(height: 4),
                Text(
                  value,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: ThemeColors.ink900,
                  ),
                ),
                if (subtext != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtext,
                    style: TextStyle(fontSize: 12, color: ThemeColors.ink700),
                  ),
                ],
              ],
            ),
          ),
          if (icon != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: ThemeColors.mint100,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Row(
                children: [
                  Icon(icon, size: 14, color: ThemeColors.brand700),
                  const SizedBox(width: 4),
                  Text(
                    iconText ?? '',
                    style: TextStyle(
                      fontSize: 11,
                      color: ThemeColors.brand700,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
