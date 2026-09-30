import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:image_picker/image_picker.dart';
import 'dart:ui' as ui;
import 'dart:typed_data';
import 'package:crop_image/crop_image.dart';
import 'main.dart'; // To access AppColors
import 'bouncing_button.dart';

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

  @override
  void initState() {
    super.initState();
    _fetchProfile();
  }

  Future<void> _fetchProfile() async {
    final user = _supabase.auth.currentUser;
    if (user != null) {
      try {
        final res = await _supabase.from('profiles').select().eq('id', user.id).maybeSingle();
        if (mounted && res != null) {
          setState(() {
            _profile = res;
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

  Future<void> _pickAndUploadAvatar() async {
    final user = _supabase.auth.currentUser;
    if (user == null) return;

    final picker = ImagePicker();
    final image = await picker.pickImage(source: ImageSource.gallery);
    if (image == null) return;

    final bytes = await image.readAsBytes();

    // Show cropper dialog
    if (!mounted) return;
    final controller = CropController(aspectRatio: 1.0);
    final Uint8List? croppedBytes = await showDialog<Uint8List>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('Crop Profile Picture'),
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
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.brand700, foregroundColor: Colors.white),
            onPressed: () async {
              final bitmap = await controller.croppedBitmap();
              final data = await bitmap.toByteData(format: ui.ImageByteFormat.png);
              if (!ctx.mounted) return;
              Navigator.pop(ctx, data!.buffer.asUint8List());
            },
            child: const Text('Crop & Upload'),
          ),
        ],
      ),
    );

    if (croppedBytes == null) return;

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
      await _supabase.from('profiles').update({'avatar_url': avatarUrl}).eq('id', user.id);

      // Reload profile
      await _fetchProfile();
      
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Profile picture updated successfully!')));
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
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_profile?['avatar_url'] != null)
              ListTile(
                leading: const Icon(Icons.fullscreen, color: AppColors.brand700),
                title: const Text('View Photo'),
                onTap: () {
                  Navigator.pop(context);
                  _viewPhotoFullscreen();
                },
              ),
            ListTile(
              leading: const Icon(Icons.photo_camera, color: AppColors.brand700),
              title: const Text('Change Photo'),
              onTap: () {
                Navigator.pop(context);
                _pickAndUploadAvatar();
              },
            ),
            if (_profile?['avatar_url'] != null)
              ListTile(
                leading: const Icon(Icons.delete, color: AppColors.statusDanger),
                title: const Text('Remove Photo', style: TextStyle(color: AppColors.statusDanger)),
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
    final user = _supabase.auth.currentUser;
    if (user == null) return;
    
    setState(() => _isUploadingAvatar = true);
    try {
      await _supabase.from('profiles').update({'avatar_url': null}).eq('id', user.id);
      await _fetchProfile();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Profile photo removed')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e')));
    } finally {
      if (mounted) setState(() => _isUploadingAvatar = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Scaffold(
        backgroundColor: AppColors.surface,
        body: Center(child: CircularProgressIndicator(color: AppColors.brand700)),
      );
    }

    final user = _supabase.auth.currentUser;
    final name = _profile?['name'] ?? 'Student Name';
    final phone = _profile?['phone'] ?? '+91 XXXXXXXXXX';
    final institution = _profile?['institution'] ?? 'Not Provided';
    final email = user?.email ?? '';

    return Scaffold(
      backgroundColor: AppColors.surface,
      appBar: AppBar(
        backgroundColor: AppColors.surface0,
        elevation: 1,
        shadowColor: Colors.black.withValues(alpha: 0.05),
        title: Row(
          children: [
            const Icon(Icons.person_outline, color: AppColors.brand700),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text("Sabari's Nest", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: AppColors.brand700)),
                const Text("Profile & Settings", style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: AppColors.ink900)),
              ],
            ),
          ],
        ),
      ),
      body: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.all(20.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Top Resident Hero Card
            Container(
              decoration: BoxDecoration(
                color: AppColors.surface0,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppColors.surfaceContainer),
                boxShadow: [
                  BoxShadow(color: Colors.black.withValues(alpha: 0.02), blurRadius: 8, offset: const Offset(0, 2))
                ],
              ),
              padding: const EdgeInsets.all(16),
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
                              backgroundColor: AppColors.mint100,
                              backgroundImage: _profile?['avatar_url'] != null ? NetworkImage(_profile!['avatar_url']) : null,
                              child: _profile?['avatar_url'] == null
                                ? Text(
                                    name.isNotEmpty ? name[0].toUpperCase() : 'S',
                                    style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: AppColors.brand700),
                                  )
                                : null,
                            ),
                            if (_isUploadingAvatar)
                              const CircularProgressIndicator(color: AppColors.brand700, strokeWidth: 3)
                            else
                              Positioned(
                                bottom: 0,
                                right: 0,
                                child: Container(
                                  padding: const EdgeInsets.all(4),
                                  decoration: BoxDecoration(
                                    color: _profile?['avatar_url'] == null ? AppColors.brand700 : AppColors.surface0, 
                                    shape: BoxShape.circle,
                                    border: _profile?['avatar_url'] == null ? null : Border.all(color: AppColors.surfaceContainer, width: 1.5),
                                  ),
                                  child: Icon(
                                    _profile?['avatar_url'] == null ? Icons.camera_alt : Icons.edit, 
                                    size: 14, 
                                    color: _profile?['avatar_url'] == null ? Colors.white : AppColors.ink500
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
                                    style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: AppColors.ink900),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: AppColors.mint100,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Row(
                                    children: [
                                      Container(
                                        width: 6,
                                        height: 6,
                                        decoration: const BoxDecoration(color: AppColors.brand700, shape: BoxShape.circle),
                                      ),
                                      const SizedBox(width: 4),
                                      const Text('Active', style: TextStyle(color: AppColors.brand700, fontSize: 11, fontWeight: FontWeight.bold)),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text('#SN-RESIDENT • $institution', style: const TextStyle(fontSize: 13, color: AppColors.ink500)),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  
                  // Room Pill Banner
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppColors.mint100.withValues(alpha: 0.5),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            children: [
                              const Icon(Icons.bed, color: AppColors.brand700, size: 20),
                              const SizedBox(width: 8),
                              Text(
                                _profile?['room_no'] != null && _profile?['bed_no'] != null
                                    ? 'Room ${_profile!['room_no']} • Bed ${_profile!['bed_no']}'
                                    : 'Room not assigned',
                                style: const TextStyle(fontWeight: FontWeight.bold, color: AppColors.brand700, fontSize: 14),
                              ),
                            ],
                          ),
                          if (_profile?['room_no'] != null)
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: AppColors.surface0,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                _profile!['room_no'].toString().startsWith('S') ? '2nd Floor' : '1st Floor',
                                style: const TextStyle(fontSize: 11, color: AppColors.ink700),
                              ),
                            ),
                        ],
                      ),
                    ),
                  
                  const SizedBox(height: 16),
                  
                  // Digital ID Trigger
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: () {
                        setState(() => _showDigitalId = !_showDigitalId);
                      },
                      icon: const Icon(Icons.badge, size: 18),
                      label: Text(_showDigitalId ? 'Hide Digital ID Pass' : 'View Resident Digital ID Pass', style: const TextStyle(fontWeight: FontWeight.bold)),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.brand700,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        elevation: 0,
                      ),
                    ),
                  ),
                  
                  if (_showDigitalId) ...[
                    const SizedBox(height: 16),
                    _buildDigitalIdCard(name),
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
                          decoration: BoxDecoration(color: AppColors.surface50, borderRadius: BorderRadius.circular(8)),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('Move-in Date', style: TextStyle(fontSize: 11, color: AppColors.ink500)),
                              const SizedBox(height: 4),
                              const Text('01 Aug 2024', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: AppColors.ink900)),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(color: AppColors.surface50, borderRadius: BorderRadius.circular(8)),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('Monthly Tariff', style: TextStyle(fontSize: 11, color: AppColors.ink500)),
                              const SizedBox(height: 4),
                              const Text('₹8,500/mo', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: AppColors.brand700)),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: AppColors.surface100, borderRadius: BorderRadius.circular(8)),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text((_profile?['deposit_paid'] == true) ? 'Security Deposit Held' : 'Security Deposit Pending', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: (_profile?['deposit_paid'] == true) ? AppColors.ink700 : AppColors.statusDanger)),
                        Text('₹${_profile?['security_deposit'] ?? 10000}', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: (_profile?['deposit_paid'] == true) ? AppColors.brand700 : AppColors.statusDanger)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            
            const SizedBox(height: 16),
            
            // Wi-Fi Access Card
            _buildSectionCard(
              title: 'Hostel Resident Wi-Fi',
              icon: Icons.wifi_tethering,
              badge: '300 Mbps',
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: AppColors.surface50, borderRadius: BorderRadius.circular(8)),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Network SSID', style: TextStyle(fontSize: 11, color: AppColors.ink500)),
                        const SizedBox(height: 4),
                        const Text('SabariNest_Girls_5G', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: AppColors.ink900)),
                      ],
                    ),
                    ElevatedButton.icon(
                      onPressed: () {
                        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Wi-Fi Password copied!')));
                      },
                      icon: const Icon(Icons.content_copy, size: 14),
                      label: const Text('Copy', style: TextStyle(fontSize: 12)),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.surface0,
                        foregroundColor: AppColors.brand700,
                        elevation: 1,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                    )
                  ],
                ),
              ),
            ),
            
            const SizedBox(height: 32),
            
            // Logout
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton.icon(
                onPressed: () async {
                  final confirm = await showDialog<bool>(
                    context: context,
                    builder: (context) => AlertDialog(
                      title: const Text('Confirm Logout'),
                      content: const Text('Are you sure you want to log out from this device?'),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(context, false),
                          child: const Text('Cancel'),
                        ),
                        ElevatedButton(
                          onPressed: () => Navigator.pop(context, true),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.statusDanger,
                            foregroundColor: Colors.white,
                          ),
                          child: const Text('Log Out'),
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
                icon: const Icon(Icons.logout),
                label: const Text('Log Out from Device', style: TextStyle(fontWeight: FontWeight.bold)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.pink100,
                  foregroundColor: AppColors.statusDanger,
                  elevation: 0,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ),
            
            const SizedBox(height: 16),
            const Text(
              "Sabari's Nest Resident Companion v2.4.1\nBBMP Safety Compliant • 24/7 CCTV Monitored PG",
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11, color: AppColors.ink300, height: 1.5),
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }
  
  Widget _buildDigitalIdCard(String name) {
    return Container(
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [AppColors.brand700, AppColors.brand600],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(color: AppColors.brand700.withValues(alpha: 0.3), blurRadius: 8, offset: const Offset(0, 4))
        ],
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Row(
                children: [
                  Icon(Icons.verified_user, color: Colors.white, size: 16),
                  SizedBox(width: 6),
                  Text("SABARI'S NEST RESIDENCE", style: TextStyle(color: Colors.white70, fontSize: 10, letterSpacing: 1, fontWeight: FontWeight.bold)),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(12)),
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
                child: const Icon(Icons.qr_code_2, size: 56, color: AppColors.ink900),
              )
            ],
          ),
          const SizedBox(height: 12),
          const Divider(color: Colors.white24, height: 1),
          const SizedBox(height: 8),
          const Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Curfew Window: 09:30 PM', style: TextStyle(color: Colors.white70, fontSize: 11)),
              Row(
                children: [
                  Icon(Icons.fingerprint, color: AppColors.mint500, size: 12),
                  SizedBox(width: 4),
                  Text('Bio-Verified', style: TextStyle(color: AppColors.mint500, fontSize: 11)),
                ],
              ),
            ],
          )
        ],
      ),
    );
  }
  
  Widget _buildSectionCard({required String title, required IconData icon, required String badge, required Widget child}) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface0,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.surfaceContainer),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.02), blurRadius: 8, offset: const Offset(0, 2))
        ],
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Icon(icon, color: AppColors.brand700, size: 20),
                  const SizedBox(width: 8),
                  Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: AppColors.ink900)),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(color: AppColors.mint100, borderRadius: BorderRadius.circular(12)),
                child: Text(badge, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: AppColors.brand700)),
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
      decoration: BoxDecoration(color: AppColors.surface50, borderRadius: BorderRadius.circular(8)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: const TextStyle(fontSize: 11, color: AppColors.ink500)),
                const SizedBox(height: 4),
                Text(value, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.ink900)),
                if (subtext != null) ...[
                  const SizedBox(height: 2),
                  Text(subtext, style: const TextStyle(fontSize: 12, color: AppColors.ink700)),
                ]
              ],
            ),
          ),
          if (icon != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(color: AppColors.mint100, borderRadius: BorderRadius.circular(6)),
              child: Row(
                children: [
                  Icon(icon, size: 14, color: AppColors.brand700),
                  const SizedBox(width: 4),
                  Text(iconText ?? '', style: const TextStyle(fontSize: 11, color: AppColors.brand700, fontWeight: FontWeight.w500)),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
