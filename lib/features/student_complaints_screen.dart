import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:intl/intl.dart';
import '../main.dart'; // AppColors
import '../shared/frosted_glass_card.dart';
import '../shared/bouncing_button.dart';

class StudentComplaintsScreen extends StatefulWidget {
  const StudentComplaintsScreen({super.key});

  @override
  State<StudentComplaintsScreen> createState() => _StudentComplaintsScreenState();
}

class _StudentComplaintsScreenState extends State<StudentComplaintsScreen> {
  final _supabase = Supabase.instance.client;
  bool _isLoading = true;
  bool _isAdmin = false;
  List<Map<String, dynamic>> _complaints = [];

  @override
  void initState() {
    super.initState();
    _fetchComplaints();
  }

  Future<void> _fetchComplaints() async {
    if (!mounted) return;
    setState(() => _isLoading = true);
    final user = _supabase.auth.currentUser;
    if (user == null) return;

    try {
      final role = user.userMetadata?['role']?.toString().toLowerCase() ?? 'student';
      _isAdmin = role == 'admin' || role == 'warden' || role == 'staff';

      var query = _supabase.from('complaints').select('id, student_id, category, title, description, priority, status, created_at');
      
      if (!_isAdmin) {
        query = query.eq('student_id', user.id);
      }

      final res = await query.order('created_at', ascending: false);

      if (mounted) {
        setState(() {
          _complaints = List<Map<String, dynamic>>.from(res);
        });
      }
    } catch (e) {
      debugPrint('Error fetching complaints: $e');
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _showNewComplaintDialog() async {
    final titleController = TextEditingController();
    final descController = TextEditingController();
    String selectedCategory = 'Plumbing';
    String selectedPriority = 'medium';

    final categories = ['Plumbing', 'Electrical', 'Wi-Fi', 'Cleaning', 'Food', 'Other'];
    final priorities = ['low', 'medium', 'high'];

    final bool? submitted = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return Padding(
              padding: EdgeInsets.only(
                left: 24,
                right: 24,
                top: 24,
                bottom: MediaQuery.of(context).viewInsets.bottom + 24,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Handle bar
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: ThemeColors.ink300,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: ThemeColors.pink100,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Icon(Icons.report_problem, color: ThemeColors.statusDanger, size: 24),
                        ),
                        const SizedBox(width: 12),
                        Text(
                          'New Complaint',
                          style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: ThemeColors.ink900),
                        ),
                      ],
                    ),
                    const SizedBox(height: 24),

                    // Category picker
                    Text('Category', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: ThemeColors.ink900)),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: categories.map((cat) {
                        final isSelected = selectedCategory == cat;
                        return BouncingButton(
                          onTap: () => setDialogState(() => selectedCategory = cat),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                            decoration: BoxDecoration(
                              color: isSelected ? ThemeColors.brand700 : ThemeColors.surface50,
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: isSelected ? ThemeColors.brand700 : ThemeColors.borderCard,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  _getCategoryIcon(cat),
                                  size: 16,
                                  color: isSelected ? Colors.white : ThemeColors.ink500,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  cat,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: isSelected ? Colors.white : ThemeColors.ink700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 20),

                    // Title
                    Text('Title', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: ThemeColors.ink900)),
                    const SizedBox(height: 8),
                    TextField(
                      controller: titleController,
                      decoration: InputDecoration(
                        hintText: 'Brief description of the issue',
                        hintStyle: TextStyle(color: ThemeColors.ink300),
                        filled: true,
                        fillColor: ThemeColors.surface50,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(color: ThemeColors.borderCard),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(color: ThemeColors.borderCard),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(color: ThemeColors.brand700, width: 2),
                        ),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                      ),
                    ),
                    const SizedBox(height: 20),

                    // Description
                    Text('Description', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: ThemeColors.ink900)),
                    const SizedBox(height: 8),
                    TextField(
                      controller: descController,
                      maxLines: 3,
                      decoration: InputDecoration(
                        hintText: 'Provide details about the issue...',
                        hintStyle: TextStyle(color: ThemeColors.ink300),
                        filled: true,
                        fillColor: ThemeColors.surface50,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(color: ThemeColors.borderCard),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(color: ThemeColors.borderCard),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(color: ThemeColors.brand700, width: 2),
                        ),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                      ),
                    ),
                    const SizedBox(height: 20),

                    // Priority
                    Text('Priority', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: ThemeColors.ink900)),
                    const SizedBox(height: 8),
                    Row(
                      children: priorities.map((p) {
                        final isSelected = selectedPriority == p;
                        final color = _getPriorityColor(p);
                        return Expanded(
                          child: Padding(
                            padding: EdgeInsets.only(right: p != 'high' ? 8 : 0),
                            child: BouncingButton(
                              onTap: () => setDialogState(() => selectedPriority = p),
                              child: Container(
                                padding: const EdgeInsets.symmetric(vertical: 10),
                                decoration: BoxDecoration(
                                  color: isSelected ? color.withValues(alpha: 0.15) : ThemeColors.surface50,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: isSelected ? color : ThemeColors.borderCard,
                                    width: isSelected ? 2 : 1,
                                  ),
                                ),
                                child: Center(
                                  child: Text(
                                    p[0].toUpperCase() + p.substring(1),
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 13,
                                      color: isSelected ? color : ThemeColors.ink500,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 28),

                    // Submit
                    SizedBox(
                      width: double.infinity,
                      height: 52,
                      child: ElevatedButton.icon(
                        onPressed: () {
                          if (titleController.text.trim().isEmpty) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Please enter a title')),
                            );
                            return;
                          }
                          Navigator.pop(context, true);
                        },
                        icon: const Icon(Icons.send),
                        label: const Text('Submit Complaint', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: ThemeColors.brand700,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );

    if (submitted == true) {
      final user = _supabase.auth.currentUser;
      if (user == null) {
        titleController.dispose();
        descController.dispose();
        return;
      }

      try {
        await _supabase.from('complaints').insert({
          'student_id': user.id,
          'category': selectedCategory,
          'title': titleController.text.trim(),
          'description': descController.text.trim(),
          'priority': selectedPriority,
          'status': 'open',
        });

        // Dispose controllers before any navigation/state changes
        titleController.dispose();
        descController.dispose();

        await _fetchComplaints();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: const Text('Complaint submitted successfully!'),
              backgroundColor: ThemeColors.brand700,
            ),
          );
        }
      } catch (e) {
        titleController.dispose();
        descController.dispose();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Error submitting complaint: $e')),
          );
        }
      }
    } else {
      // Dialog was dismissed without submitting — still need to dispose
      titleController.dispose();
      descController.dispose();
    }
  }

  IconData _getCategoryIcon(String category) {
    switch (category) {
      case 'Plumbing': return Icons.plumbing;
      case 'Electrical': return Icons.electrical_services;
      case 'Wi-Fi': return Icons.wifi;
      case 'Cleaning': return Icons.cleaning_services;
      case 'Food': return Icons.restaurant;
      default: return Icons.help_outline;
    }
  }

  Color _getStatusColor(String status) {
    switch (status.toLowerCase()) {
      case 'open': return ThemeColors.statusDanger;
      case 'in_progress': return ThemeColors.statusWarning;
      case 'resolved': return ThemeColors.brand700;
      default: return ThemeColors.ink500;
    }
  }

  Color _getStatusBgColor(String status) {
    switch (status.toLowerCase()) {
      case 'open': return ThemeColors.pink100;
      case 'in_progress': return ThemeColors.warningBg;
      case 'resolved': return ThemeColors.mint100;
      default: return ThemeColors.surface50;
    }
  }

  String _formatStatus(String status) {
    switch (status.toLowerCase()) {
      case 'open': return 'Open';
      case 'in_progress': return 'In Progress';
      case 'resolved': return 'Resolved';
      default: return status;
    }
  }

  Color _getPriorityColor(String priority) {
    switch (priority.toLowerCase()) {
      case 'high': return ThemeColors.statusDanger;
      case 'medium': return ThemeColors.statusWarning;
      case 'low': return ThemeColors.brand700;
      default: return ThemeColors.ink500;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ThemeColors.surface,
      body: _isLoading
          ? Center(child: CircularProgressIndicator(color: ThemeColors.brand700))
          : _complaints.isEmpty
              ? _buildEmptyState()
              : RefreshIndicator(
                  onRefresh: _fetchComplaints,
                  color: ThemeColors.brand700,
                  child: ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 160),
                    physics: const AlwaysScrollableScrollPhysics(),
                    itemCount: _complaints.length,
                    itemBuilder: (context, index) {
                      return _buildComplaintCard(_complaints[index]);
                    },
                  ),
                ),
      floatingActionButton: _isAdmin
          ? null
          : Padding(
              padding: const EdgeInsets.only(bottom: 90.0),
              child: BouncingButton(
                onTap: _showNewComplaintDialog,
                child: FloatingActionButton.extended(
                  onPressed: null,
                  backgroundColor: ThemeColors.brand700,
                  foregroundColor: Colors.white,
                  icon: const Icon(Icons.add),
                  label: const Text('New Ticket'),
                ),
              ),
            ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: FrostedGlassCard(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 36),
          borderRadius: 20,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: ThemeColors.mint100,
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.check_circle_outline, size: 64, color: ThemeColors.brand700),
              ),
              const SizedBox(height: 24),
              Text('No Complaints Yet', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: ThemeColors.ink900)),
              const SizedBox(height: 8),
              Text(
                _isAdmin
                    ? 'All clear! No student tickets have been raised.'
                    : 'Have an issue? Raise a ticket and we will fix it!',
                textAlign: TextAlign.center,
                style: TextStyle(color: ThemeColors.ink500),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildComplaintCard(Map<String, dynamic> complaint) {
    final status = complaint['status'] as String? ?? 'open';
    final category = complaint['category'] as String? ?? 'Other';
    final title = complaint['title'] as String? ?? 'Untitled';
    final description = complaint['description'] as String? ?? '';
    final priority = complaint['priority'] as String? ?? 'medium';
    final createdAt = complaint['created_at'] != null
        ? DateFormat('dd MMM yyyy, hh:mm a').format(DateTime.parse(complaint['created_at']).toLocal())
        : 'Unknown';

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: FrostedGlassCard(
        padding: const EdgeInsets.all(16),
        borderRadius: 16,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header row
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: ThemeColors.surface50,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(_getCategoryIcon(category), size: 18, color: ThemeColors.brand700),
                    ),
                    const SizedBox(width: 10),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(category, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: ThemeColors.ink500, letterSpacing: 0.5)),
                        const SizedBox(height: 2),
                        SizedBox(
                          width: MediaQuery.of(context).size.width * 0.4,
                          child: Text(
                            title,
                            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: ThemeColors.ink900),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: _getStatusBgColor(status),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    _formatStatus(status),
                    style: TextStyle(
                      color: _getStatusColor(status),
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
            if (description.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                description,
                style: TextStyle(fontSize: 13, color: ThemeColors.ink700, height: 1.4),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(createdAt, style: TextStyle(fontSize: 11, color: ThemeColors.ink500)),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: _getPriorityColor(priority).withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    priority.toUpperCase(),
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      color: _getPriorityColor(priority),
                      letterSpacing: 0.5,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
