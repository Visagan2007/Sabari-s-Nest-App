import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:image_picker/image_picker.dart';
import 'dart:ui' as ui;
import 'package:crop_image/crop_image.dart';
import 'package:intl/intl.dart';
import '../main.dart'; // To access AppColors
import '../shared/bouncing_button.dart';
import '../shared/frosted_glass_card.dart';
import '../shared/theme_mode_slider.dart';

class StudentProfileScreen extends StatefulWidget {
  const StudentProfileScreen({super.key});

  @override
  State<StudentProfileScreen> createState() => _StudentProfileScreenState();
}

class _StudentProfileScreenState extends State<StudentProfileScreen> {
  final _supabase = Supabase.instance.client;
  bool _showDigitalId = false;
  bool _isLoading = true;
  bool _isUploadingAvatar = false;
  Map<String, dynamic>? _profile;

  num? _monthlyTariff;

  @override
  void initState() {
    super.initState();
    _fetchProfile();
  }

  Future<void> _fetchProfile() async {
    final user = _supabase.auth.currentUser;
    if (user != null) {
      try {
        final results = await Future.wait<dynamic>([
          _supabase.from('profiles').select('name, phone, institution, avatar_url, room_no, bed_no, created_at, deposit_paid, security_deposit, role').eq('id', user.id).maybeSingle(),
          _supabase.from('rent_ledger').select('amount_due').eq('resident_id', user.id).order('created_at', ascending: false).limit(1).maybeSingle(),
        ]);
        final res = results[0] as Map<String, dynamic>?;
        final rentRes = results[1] as Map<String, dynamic>?;
        if (mounted) {
          setState(() {
            if (res != null) _profile = res;
            if (rentRes != null) _monthlyTariff = (rentRes['amount_due'] as num?);
          });
        }
      } catch (e) {
        debugPrint('Error fetching profile: $e');
      }
    }
    if (mounted) {
      setState(() => _isLoading = false);
    }
  }

  String _formatBedNo(dynamic bedNo) {
    if (bedNo == null) return '—';
    final str = bedNo.toString().trim();
    final upper = str.toUpperCase();
    if (upper.length == 1 && upper.codeUnitAt(0) >= 65 && upper.codeUnitAt(0) <= 90) {
      return (upper.codeUnitAt(0) - 64).toString();
    }
    final clean = str.replaceAll(RegExp(r'[^0-9]'), '');
    return clean.isNotEmpty ? clean : str;
  }

  Future<void> _pickAndUploadAvatar() async {
    if (_isUploadingAvatar) return;
    setState(() => _isUploadingAvatar = true);
    try {
      await _chooseAndUploadAvatar();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open this photo. Please try again.')),
        );
      }
    } finally {
      if (mounted) setState(() => _isUploadingAvatar = false);
    }
  }

  Future<void> _chooseAndUploadAvatar() async {
    final user = _supabase.auth.currentUser;
    if (user == null) return;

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
    final Uint8List? croppedBytes = await showDialog<Uint8List>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        backgroundColor: ThemeColors.surface,
        title: Text('Crop Profile Picture'),
        content: SizedBox(
          width: 400,
          height: 400,
          child: CropImage(
            controller: controller,
            image: Image.memory(bytes),
            paddingSize: 25.0,
            alwaysMove: true,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, null),
            child: Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: ThemeColors.brand700, foregroundColor: Colors.white),
            onPressed: () async {
              try {
                final bitmap = await controller.croppedBitmap();
                try {
                  final data = await bitmap.toByteData(format: ui.ImageByteFormat.png);
                  if (!ctx.mounted || data == null) return;
                  Navigator.pop(ctx, data.buffer.asUint8List());
                } finally {
                  bitmap.dispose();
                }
              } catch (error) {
                if (ctx.mounted) {
                  ScaffoldMessenger.of(ctx).showSnackBar(
                    const SnackBar(content: Text('Could not crop this image. Please choose another photo.')),
                  );
                }
              }
            },
            child: Text('Crop & Upload'),
          ),
        ],
      ),
    );

    // C4 Fix: Dispose CropController to release internal AnimationController/Ticker
    controller.dispose();

    if (!mounted || croppedBytes == null) return;

    setState(() => _isUploadingAvatar = true);
    try {
      final fileName = '${user.id}_avatar.png';
      final filePath = fileName;

      // Upload to storage
      await _supabase.storage.from('avatars').uploadBinary(
        filePath,
        croppedBytes,
        fileOptions: const FileOptions(upsert: true, contentType: 'image/png'),
      );

      // Get public URL (add timestamp to bust cache)
      final avatarUrl = '${_supabase.storage.from('avatars').getPublicUrl(filePath)}?t=${DateTime.now().millisecondsSinceEpoch}';

      // Update profile
      await _supabase.from('profiles').update({'avatar_url': avatarUrl}).eq('id', user.id).select('id').single();

      // Reload profile
      await _fetchProfile();
      if (mounted) {
        HapticFeedback.lightImpact();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error uploading image: $e')));
      }
    } finally {
      if (mounted) {
        setState(() => _isUploadingAvatar = false);
      }
    }
  }

  void _showProfilePicOptions() {
    showModalBottomSheet(
      context: context,
      backgroundColor: ThemeColors.surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_profile?['avatar_url'] != null)
              ListTile(
                leading: Icon(Icons.fullscreen, color: ThemeColors.brand700),
                title: Text('View Photo'),
                onTap: () {
                  Navigator.pop(context);
                  _viewPhotoFullscreen();
                },
              ),
            ListTile(
              leading: Icon(Icons.photo_camera, color: ThemeColors.brand700),
              title: Text('Change Photo'),
              onTap: () {
                Navigator.pop(context);
                _pickAndUploadAvatar();
              },
            ),
            if (_profile?['avatar_url'] != null)
              ListTile(
                leading: Icon(Icons.delete, color: ThemeColors.statusDanger),
                title: Text('Remove Photo', style: TextStyle(color: ThemeColors.statusDanger)),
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
    showDialog(
      context: context,
      builder: (_) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: EdgeInsets.zero,
        child: Stack(
          alignment: Alignment.center,
          children: [
            InteractiveViewer(
              child: Image.network(
                _profile!['avatar_url'], 
                fit: BoxFit.contain, 
                width: double.infinity, 
                height: double.infinity
              ),
            ),
            Positioned(
              top: 40,
              right: 20,
              child: IconButton(
                icon: const Icon(Icons.close, color: Colors.white, size: 30),
                onPressed: () => Navigator.pop(context),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _removeAvatar() async {
    if (_isUploadingAvatar) return;
    final user = _supabase.auth.currentUser;
    if (user == null) return;
    
    setState(() => _isUploadingAvatar = true);
    try {
      await _supabase.from('profiles').update({'avatar_url': null}).eq('id', user.id).select('id').single();
      await _fetchProfile();
      if (mounted) HapticFeedback.lightImpact();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e')));
    } finally {
      if (mounted) setState(() => _isUploadingAvatar = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: isBlackAndWhiteTheme,
      builder: (context, isDark, _) {
        if (_isLoading) {
      return Scaffold(
        backgroundColor: ThemeColors.surface,
        body: Center(child: CircularProgressIndicator(color: ThemeColors.brand700)),
      );
    }

    final user = _supabase.auth.currentUser;
    final name = _profile?['name']?.toString() ?? 'Student Name';
    final phone = _profile?['phone']?.toString() ?? '+91 XXXXXXXXXX';
    final institution = _profile?['institution']?.toString() ?? 'Not Provided';
    final email = user?.email ?? '';
    final role = _profile?['role']?.toString().toLowerCase() ?? 'student';
    final isAdmin = role == 'admin' || role == 'warden' || role == 'staff';

    return AnimatedContainer(
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeInOut,
      color: ThemeColors.surface,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: PreferredSize(
          preferredSize: const Size.fromHeight(kToolbarHeight),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 350),
            curve: Curves.easeInOut,
            decoration: BoxDecoration(
              color: ThemeColors.surface0,
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.3 : 0.05),
                  blurRadius: 4,
                  offset: const Offset(0, 1),
                ),
              ],
            ),
            child: AppBar(
              backgroundColor: Colors.transparent,
              elevation: 0,
              title: Row(
                children: [
                  Icon(Icons.person_outline, color: ThemeColors.brand700),
                  const SizedBox(width: 8),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text("Sabari's Nest", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: ThemeColors.brand700)),
                      Text("Profile & Settings", style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: ThemeColors.ink900)),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      body: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.all(20.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Top Resident Hero Card
            FrostedGlassCard(
              padding: const EdgeInsets.all(16),
              borderRadius: 16,
              child: Column(
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      BouncingButton(
                        onTap: _isUploadingAvatar ? null : _showProfilePicOptions,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            CircleAvatar(
                              radius: 32,
                              backgroundColor: ThemeColors.mint100,
                              backgroundImage: _profile?['avatar_url'] != null ? NetworkImage(_profile!['avatar_url']) : null,
                              child: _profile?['avatar_url'] == null
                                ? Text(
                                    name.isNotEmpty ? name[0].toUpperCase() : 'S',
                                    style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: ThemeColors.brand700),
                                  )
                                : null,
                            ),
                            if (_isUploadingAvatar)
                              CircularProgressIndicator(color: ThemeColors.brand700, strokeWidth: 3)
                            else
                              Positioned(
                                bottom: 0,
                                right: 0,
                                child: Container(
                                  padding: const EdgeInsets.all(4),
                                  decoration: BoxDecoration(
                                    color: _profile?['avatar_url'] == null ? ThemeColors.brand700 : ThemeColors.surface0, 
                                    shape: BoxShape.circle,
                                    border: _profile?['avatar_url'] == null ? null : Border.all(color: ThemeColors.surfaceContainer, width: 1.5),
                                  ),
                                  child: Icon(
                                    _profile?['avatar_url'] == null ? Icons.camera_alt : Icons.edit, 
                                    size: 14, 
                                    color: _profile?['avatar_url'] == null ? Colors.white : ThemeColors.ink500
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    name,
                                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: ThemeColors.ink900),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: ThemeColors.mint100,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Row(
                                    children: [
                                      Container(
                                        width: 6,
                                        height: 6,
                                        decoration: BoxDecoration(color: ThemeColors.brand700, shape: BoxShape.circle),
                                      ),
                                      const SizedBox(width: 4),
                                      Text('Active', style: TextStyle(color: ThemeColors.brand700, fontSize: 11, fontWeight: FontWeight.bold)),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text('#SN-RESIDENT • $institution', style: TextStyle(fontSize: 13, color: ThemeColors.ink500)),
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
                        color: ThemeColors.mint100.withValues(alpha: 0.5),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            children: [
                              Icon(Icons.bed, color: ThemeColors.brand700, size: 20),
                              const SizedBox(width: 8),
                              Text(
                                _profile?['room_no'] != null && _profile?['bed_no'] != null
                                    ? 'Room ${_profile!['room_no']} • Bed ${_formatBedNo(_profile!['bed_no'])}'
                                    : 'Room not assigned',
                                style: TextStyle(fontWeight: FontWeight.bold, color: ThemeColors.brand700, fontSize: 14),
                              ),
                            ],
                          ),
                          if (_profile?['room_no'] != null)
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: ThemeColors.surface0,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                _profile!['room_no'].toString().startsWith('S') ? '2nd Floor' : '1st Floor',
                                style: TextStyle(fontSize: 11, color: ThemeColors.ink700),
                              ),
                            ),
                        ],
                      ),
                    ),
                  
                  const SizedBox(height: 16),
                  
                  // Digital ID Trigger
                  BouncingButton(
                    onTap: () {
                      setState(() => _showDigitalId = !_showDigitalId);
                    },
                    child: SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        onPressed: null,
                        style: ElevatedButton.styleFrom(
                          disabledBackgroundColor: ThemeColors.brand700,
                          disabledForegroundColor: ThemeColors.isDark ? const Color(0xFF121A18) : Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          elevation: 0,
                        ),
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 250),
                          switchInCurve: Curves.easeOutCubic,
                          switchOutCurve: Curves.easeInCubic,
                          child: Row(
                            key: ValueKey<bool>(_showDigitalId),
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const Icon(Icons.badge, size: 18),
                              const SizedBox(width: 8),
                              Text(
                                _showDigitalId ? 'Hide Digital ID Pass' : 'View Resident Digital ID Pass',
                                style: const TextStyle(fontWeight: FontWeight.bold),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  
                  AnimatedSize(
                    duration: const Duration(milliseconds: 300),
                    reverseDuration: const Duration(milliseconds: 150),
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.topCenter,
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 250),
                      reverseDuration: const Duration(milliseconds: 100),
                      switchInCurve: Curves.easeOut,
                      switchOutCurve: Curves.easeIn,
                      child: _showDigitalId
                          ? Column(
                              key: const ValueKey('digital_id'),
                              children: [
                                const SizedBox(height: 16),
                                _buildDigitalIdCard(name),
                              ],
                            )
                          : const SizedBox(key: ValueKey('empty'), width: double.infinity, height: 0),
                    ),
                  ),
                  ],
                ],
              ),
            ),
            
            const SizedBox(height: 16),
            
            // Personal & Academic Credentials Card
            _buildSectionCard(
              title: 'Personal & Academic',
              icon: Icons.person_outline,
              badge: 'KYC Verified',
              child: Column(
                children: [
                  _buildDetailRow('Registered Mobile', phone, icon: Icons.chat, iconText: 'WhatsApp'),
                  const SizedBox(height: 8),
                  _buildDetailRow('Email & Campus', email, subtext: institution),
                ],
              ),
            ),
            
            if (!isAdmin) ...[
              const SizedBox(height: 16),
              
              // Room & Stay Contract Details
              _buildSectionCard(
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
                          decoration: BoxDecoration(color: ThemeColors.surface50, borderRadius: BorderRadius.circular(8)),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Move-in Date', style: TextStyle(fontSize: 11, color: ThemeColors.ink500)),
                              const SizedBox(height: 4),
                              Text(_profile?['created_at'] != null ? DateFormat('dd MMM yyyy').format(DateTime.parse(_profile!['created_at'])) : '01 Aug 2024', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: ThemeColors.ink900)),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(color: ThemeColors.surface50, borderRadius: BorderRadius.circular(8)),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Monthly Tariff', style: TextStyle(fontSize: 11, color: ThemeColors.ink500)),
                              const SizedBox(height: 4),
                              Text('₹${_monthlyTariff ?? '8,500'}/mo', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: ThemeColors.brand700)),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: ThemeColors.surface100, borderRadius: BorderRadius.circular(8)),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text((_profile?['deposit_paid'] == true) ? 'Security Deposit Held' : 'Security Deposit Pending', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: (_profile?['deposit_paid'] == true) ? ThemeColors.ink700 : ThemeColors.statusDanger)),
                        Text('₹${_profile?['security_deposit'] ?? 10000}', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: (_profile?['deposit_paid'] == true) ? ThemeColors.brand700 : ThemeColors.statusDanger)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            ],
            
            if (!isAdmin) ...[
              const SizedBox(height: 16),
              
              // Wi-Fi Access Card
              _buildSectionCard(
              title: 'Hostel Resident Wi-Fi',
              icon: Icons.wifi_tethering,
              badge: '300 Mbps',
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: ThemeColors.surface50, borderRadius: BorderRadius.circular(8)),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Network SSID', style: TextStyle(fontSize: 11, color: ThemeColors.ink500)),
                        const SizedBox(height: 4),
                        Text('SabariNest_Girls_5G', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: ThemeColors.ink900)),
                      ],
                    ),
                    BouncingButton(
                      onTap: () {
                        Clipboard.setData(const ClipboardData(text: 'SabariNest@2024'));
                        HapticFeedback.selectionClick();
                        ScaffoldMessenger.of(context).clearSnackBars();
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Wi-Fi Password copied to clipboard'),
                            duration: Duration(seconds: 2),
                            behavior: SnackBarBehavior.floating,
                          ),
                        );
                      },
                      child: ElevatedButton.icon(
                        onPressed: null,
                        icon: Icon(Icons.content_copy, size: 14),
                        label: Text('Copy', style: TextStyle(fontSize: 12)),
                        style: ElevatedButton.styleFrom(
                          disabledBackgroundColor: ThemeColors.surface0,
                          disabledForegroundColor: ThemeColors.brand700,
                          elevation: 1,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                      ),
                    )
                  ],
                ),
              ),
            ),
            ],
            
            const SizedBox(height: 16),
            
            // App Settings
            _buildSectionCard(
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
            
            const SizedBox(height: 32),
            
            // Logout
            BouncingButton(
              onTap: () async {
                final confirm = await showDialog<bool>(
                  context: context,
                  builder: (context) => AlertDialog(
                    title: Text('Confirm Logout'),
                    content: Text('Are you sure you want to log out from this device?'),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(context, false),
                        child: Text('Cancel'),
                      ),
                      ElevatedButton(
                        onPressed: () => Navigator.pop(context, true),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: ThemeColors.statusDanger,
                          foregroundColor: Colors.white,
                        ),
                        child: Text('Log Out'),
                      ),
                    ],
                  ),
                );
                if (confirm == true) {
                  await _supabase.auth.signOut();
                  if (context.mounted) {
                    Navigator.of(context).popUntil((route) => route.isFirst);
                  }
                }
              },
              child: SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton.icon(
                  onPressed: null,
                  icon: Icon(Icons.logout),
                  label: Text('Log Out from Device', style: TextStyle(fontWeight: FontWeight.bold)),
                  style: ElevatedButton.styleFrom(
                    disabledBackgroundColor: ThemeColors.pink100,
                    disabledForegroundColor: ThemeColors.statusDanger,
                    elevation: 0,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ),
            ),
            
            const SizedBox(height: 16),
            Text(
              "Sabari's Nest Resident Companion v2.4.1\nBBMP Safety Compliant • 24/7 CCTV Monitored PG",
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11, color: ThemeColors.ink300, height: 1.5),
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    ),
  );
    }
  );
}
  
  Widget _buildDigitalIdCard(String name) {
    return FrostedGlassCard(
      padding: const EdgeInsets.all(16),
      borderRadius: 16,
      gradient: LinearGradient(
        colors: ThemeColors.isDark 
            ? [const Color(0xFF19221E), const Color(0xFF19221E)] 
            : [const Color(0xFF3A655B).withValues(alpha: 0.88), const Color(0xFF4C786D).withValues(alpha: 0.88)],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      ),
      border: Border.all(
        color: ThemeColors.isDark ? const Color(0xFF283630) : Colors.white.withValues(alpha: 0.25),
        width: 1.0,
      ),
      boxShadow: [
        BoxShadow(
          color: ThemeColors.isDark ? Colors.black.withValues(alpha: 0.5) : const Color(0xFF3A655B).withValues(alpha: 0.3), 
          blurRadius: 16, 
          offset: const Offset(0, 6)
        )
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  const Icon(Icons.verified_user, color: Colors.white, size: 16),
                  const SizedBox(width: 6),
                  const Text("SABARI'S NEST RESIDENCE", style: TextStyle(color: Colors.white70, fontSize: 10, letterSpacing: 1, fontWeight: FontWeight.bold)),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(12)),
                child: const Text('Valid 2024-25', style: TextStyle(color: Colors.white, fontSize: 10)),
              )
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
                    Text(name, style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold)),
                    const Text('UID: SN-2024-0881', style: TextStyle(color: Colors.white70, fontSize: 13)),
                    const SizedBox(height: 4),
                    const Text('Hostel Block A • Bed 204-A', style: TextStyle(color: Colors.white, fontSize: 12)),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(8)),
                child: const Icon(Icons.qr_code_2, size: 56, color: Colors.black87),
              )
            ],
          ),
          const SizedBox(height: 12),
          Divider(color: Colors.white.withValues(alpha: 0.2), height: 1),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text('Curfew Window: 09:30 PM', style: TextStyle(color: Colors.white70, fontSize: 11)),
              Row(
                children: [
                  Icon(Icons.fingerprint, color: ThemeColors.mint500, size: 12),
                  const SizedBox(width: 4),
                  Text('Bio-Verified', style: TextStyle(color: ThemeColors.mint500, fontSize: 11)),
                ],
              ),
            ],
          )
        ],
      ),
    );
  }
  
  Widget _buildSectionCard({required String title, required IconData icon, required String badge, required Widget child}) {
    return FrostedGlassCard(
      padding: const EdgeInsets.all(16),
      borderRadius: 16,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Icon(icon, color: ThemeColors.brand700, size: 20),
                  const SizedBox(width: 8),
                  Text(title, style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: ThemeColors.ink900)),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(color: ThemeColors.mint100, borderRadius: BorderRadius.circular(12)),
                child: Text(badge, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: ThemeColors.brand700)),
              )
            ],
          ),
          const SizedBox(height: 16),
          child,
        ],
      ),
    );
  }
  
  Widget _buildDetailRow(String label, String value, {IconData? icon, String? iconText, String? subtext}) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: ThemeColors.surface50, borderRadius: BorderRadius.circular(8)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: TextStyle(fontSize: 11, color: ThemeColors.ink500)),
                const SizedBox(height: 4),
                Text(value, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: ThemeColors.ink900)),
                if (subtext != null) ...[
                  const SizedBox(height: 2),
                  Text(subtext, style: TextStyle(fontSize: 12, color: ThemeColors.ink700)),
                ]
              ],
            ),
          ),
          if (icon != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(color: ThemeColors.mint100, borderRadius: BorderRadius.circular(6)),
              child: Row(
                children: [
                  Icon(icon, size: 14, color: ThemeColors.brand700),
                  const SizedBox(width: 4),
                  Text(iconText ?? '', style: TextStyle(fontSize: 11, color: ThemeColors.brand700, fontWeight: FontWeight.w500)),
                ],
              ),
            ),
          ],
        ),
      );
  }
}
