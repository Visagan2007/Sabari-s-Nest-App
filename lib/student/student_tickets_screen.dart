import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../main.dart';
import '../shared/bouncing_button.dart';
import '../shared/time_service.dart';
import 'student_ticket_detail_screen.dart';

class StudentTicketsScreen extends StatefulWidget {
  const StudentTicketsScreen({super.key});

  @override
  State<StudentTicketsScreen> createState() => _StudentTicketsScreenState();
}

class _StudentTicketsScreenState extends State<StudentTicketsScreen> {
  final _supabase = Supabase.instance.client;
  bool _isLoading = true;
  List<Map<String, dynamic>> _tickets = [];
  String _statusFilter = 'All'; // All, Open, In Progress, Resolved
  
  // Stats
  int _openCount = 0;
  int _inProgressCount = 0;
  int _resolvedCount = 0;

  @override
  void initState() {
    super.initState();
    _fetchTickets();
  }

  Future<void> _fetchTickets() async {
    if (!mounted) return;
    setState(() => _isLoading = true);
    final user = _supabase.auth.currentUser;
    if (user == null) return;

    try {
      final res = await _supabase
          .from('tickets')
          .select('*, categories(name)')
          .eq('student_id', user.id)
          .order('created_at', ascending: false);

      if (mounted) {
        setState(() {
          _tickets = List<Map<String, dynamic>>.from(res);
          _calculateStats();
        });
      }
    } catch (e) {
      debugPrint('Error fetching tickets: $e');
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  void _calculateStats() {
    _openCount = _tickets.where((t) => t['status'] == 'Open').length;
    _inProgressCount = _tickets.where((t) => t['status'] == 'In Progress' || t['status'] == 'Assigned').length;
    _resolvedCount = _tickets.where((t) => t['status'] == 'Resolved' || t['status'] == 'Closed').length;
  }

  Color _getStatusColor(String status) {
    switch (status) {
      case 'Open':
        return ThemeColors.ink500;
      case 'Assigned':
      case 'In Progress':
        return ThemeColors.statusInfo;
      case 'Resolved':
      case 'Closed':
        return ThemeColors.brand700;
      case 'Rejected':
        return ThemeColors.statusDanger;
      case 'On Hold':
        return ThemeColors.statusWarning;
      default:
        return ThemeColors.ink500;
    }
  }

  IconData _getCategoryIcon(String? categoryName) {
    switch (categoryName) {
      case 'Electrical': return Icons.electrical_services;
      case 'Plumbing': return Icons.plumbing;
      case 'Internet/Wi-Fi': return Icons.wifi;
      case 'Housekeeping': return Icons.cleaning_services;
      case 'Furniture': return Icons.chair;
      case 'Mess/Food': return Icons.restaurant;
      case 'Security': return Icons.security;
      case 'Room Change': return Icons.swap_horiz;
      default: return Icons.build;
    }
  }

  Future<void> _showRaiseTicketModal() async {
    // Fetch categories first
    List<dynamic> categories = [];
    try {
      categories = await _supabase.from('categories').select().order('name');
    } catch (e) {
      debugPrint('Error fetching categories: $e');
    }

    if (!mounted) return;

    final titleController = TextEditingController();
    final descController = TextEditingController();
    String? selectedLocation;
    final List<String> availableLocations = [
      'Room F1', 'Room F2', 'Room F3', 'Room F4', 'Room F5',
      'Room S1', 'Room S2', 'Room S3', 'Other / Common Area'
    ];
    
    // Auto fill location
    try {
      final user = _supabase.auth.currentUser;
      if (user != null) {
         final profile = await _supabase.from('profiles').select('room_no').eq('id', user.id).maybeSingle();
         if (profile != null && profile['room_no'] != null) {
           final assignedRoom = 'Room ${profile['room_no']}';
           if (availableLocations.contains(assignedRoom)) {
             selectedLocation = assignedRoom;
           }
         }
      }
    } catch (_) {}

    selectedLocation ??= availableLocations.first;

    String? selectedCategoryId = categories.isNotEmpty ? categories.first['id'] : null;
    String selectedPriority = 'Medium';
    bool isSubmitting = false;

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return Container(
              padding: EdgeInsets.only(
                left: 24, right: 24, top: 24,
                bottom: MediaQuery.of(context).viewInsets.bottom + 24,
              ),
              decoration: BoxDecoration(
                color: ThemeColors.surface,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 40, height: 4,
                        decoration: BoxDecoration(
                          color: ThemeColors.ink300,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 24),
                    Text('Raise a Ticket', style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: ThemeColors.ink900)),
                    const SizedBox(height: 24),
                    
                    // Category
                    Text('Category', style: TextStyle(fontWeight: FontWeight.w600, color: ThemeColors.ink700)),
                    const SizedBox(height: 8),
                    categories.isEmpty 
                      ? Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: ThemeColors.surface0,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: ThemeColors.borderCard),
                          ),
                          child: Text('Loading categories... (or none exist)', style: TextStyle(color: ThemeColors.statusDanger)),
                        )
                      : Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      decoration: BoxDecoration(
                        color: ThemeColors.surface0,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: ThemeColors.borderCard),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          value: selectedCategoryId,
                          isExpanded: true,
                          dropdownColor: ThemeColors.surface0,
                          items: categories.map((cat) {
                            return DropdownMenuItem<String>(
                              value: cat['id'],
                              child: Row(
                                children: [
                                  Icon(_getCategoryIcon(cat['name']), size: 18, color: ThemeColors.brand700),
                                  const SizedBox(width: 12),
                                  Text(cat['name'], style: TextStyle(color: ThemeColors.ink900)),
                                ],
                              ),
                            );
                          }).toList(),
                          onChanged: (val) {
                            if (val != null) {
                              setModalState(() => selectedCategoryId = val);
                            }
                          },
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Title
                    Text('Title', style: TextStyle(fontWeight: FontWeight.w600, color: ThemeColors.ink700)),
                    const SizedBox(height: 8),
                    TextField(
                      controller: titleController,
                      style: TextStyle(color: ThemeColors.ink900),
                      decoration: InputDecoration(
                        hintText: 'E.g., Fan not working',
                        hintStyle: TextStyle(color: ThemeColors.ink300),
                        filled: true,
                        fillColor: ThemeColors.surface0,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: ThemeColors.borderCard)),
                        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: ThemeColors.borderCard)),
                        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: ThemeColors.brand700)),
                      ),
                    ),
                    const SizedBox(height: 16),
                    
                    // Location
                    Text('Location', style: TextStyle(fontWeight: FontWeight.w600, color: ThemeColors.ink700)),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      decoration: BoxDecoration(
                        color: ThemeColors.surface0,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: ThemeColors.borderCard),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          value: selectedLocation,
                          isExpanded: true,
                          dropdownColor: ThemeColors.surface0,
                          items: availableLocations.map((loc) {
                            return DropdownMenuItem<String>(
                              value: loc,
                              child: Text(loc, style: TextStyle(color: ThemeColors.ink900)),
                            );
                          }).toList(),
                          onChanged: (val) {
                            if (val != null) {
                              setModalState(() => selectedLocation = val);
                            }
                          },
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Description
                    Text('Description', style: TextStyle(fontWeight: FontWeight.w600, color: ThemeColors.ink700)),
                    const SizedBox(height: 8),
                    TextField(
                      controller: descController,
                      maxLines: 4,
                      style: TextStyle(color: ThemeColors.ink900),
                      decoration: InputDecoration(
                        hintText: 'Please provide details...',
                        hintStyle: TextStyle(color: ThemeColors.ink300),
                        filled: true,
                        fillColor: ThemeColors.surface0,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: ThemeColors.borderCard)),
                        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: ThemeColors.borderCard)),
                        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: ThemeColors.brand700)),
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Priority
                    Text('Priority', style: TextStyle(fontWeight: FontWeight.w600, color: ThemeColors.ink700)),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      children: ['Low', 'Medium', 'High', 'Urgent'].map((p) {
                        final isSelected = selectedPriority == p;
                        return ChoiceChip(
                          label: Text(p),
                          selected: isSelected,
                          selectedColor: p == 'Urgent' ? ThemeColors.statusDanger.withValues(alpha: 0.2) : ThemeColors.brand700.withValues(alpha: 0.2),
                          labelStyle: TextStyle(
                            color: isSelected 
                                ? (p == 'Urgent' ? ThemeColors.statusDanger : ThemeColors.brand700)
                                : ThemeColors.ink500,
                            fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                          ),
                          backgroundColor: ThemeColors.surface0,
                          onSelected: (selected) {
                            if (selected) setModalState(() => selectedPriority = p);
                          },
                        );
                      }).toList(),
                    ),
                    if (selectedPriority == 'Urgent')
                      Padding(
                        padding: const EdgeInsets.only(top: 8.0),
                        child: Text(
                          'Use only for safety issues or total loss of power/water.',
                          style: TextStyle(color: ThemeColors.statusDanger, fontSize: 12),
                        ),
                      ),
                    const SizedBox(height: 32),

                    // Submit
                    SizedBox(
                      width: double.infinity,
                      height: 50,
                      child: ElevatedButton(
                        onPressed: isSubmitting ? null : () async {
                          if (titleController.text.trim().isEmpty || descController.text.trim().isEmpty || selectedCategoryId == null || selectedLocation == null) {
                            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Please fill all required fields.')));
                            return;
                          }
                          setModalState(() => isSubmitting = true);
                          try {
                            final user = _supabase.auth.currentUser!;
                            await _supabase.from('tickets').insert({
                              'student_id': user.id,
                              'category_id': selectedCategoryId,
                              'title': titleController.text.trim(),
                              'description': descController.text.trim(),
                              'location': selectedLocation,
                              'priority': selectedPriority,
                            });
                            if (mounted) {
                              Navigator.pop(context);
                              _fetchTickets();
                              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Ticket raised successfully!')));
                            }
                          } catch (e) {
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e')));
                            }
                          } finally {
                            if (mounted) setModalState(() => isSubmitting = false);
                          }
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: ThemeColors.brand700,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                        child: isSubmitting 
                            ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                            : const Text('Submit Ticket', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      }
    );

    // C2 Fix: Dispose controllers after modal closes to prevent memory leaks
    titleController.dispose();
    descController.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ThemeColors.surface,
      body: _isLoading 
          ? Center(child: CircularProgressIndicator(color: ThemeColors.brand700))
          : RefreshIndicator(
              onRefresh: _fetchTickets,
              color: ThemeColors.brand700,
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Top Bar Actions
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('My Tickets', style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: ThemeColors.ink900)),
                        BouncingButton(
                          onTap: _showRaiseTicketModal,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                            decoration: BoxDecoration(
                              color: ThemeColors.brand700,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: const Row(
                              children: [
                                Icon(Icons.add, color: Colors.white, size: 18),
                                SizedBox(width: 4),
                                Text('Raise Ticket', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 24),

                    // Summary Chips
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          _buildFilterChip('All', _tickets.length),
                          const SizedBox(width: 8),
                          _buildFilterChip('Open', _openCount),
                          const SizedBox(width: 8),
                          _buildFilterChip('In Progress', _inProgressCount),
                          const SizedBox(width: 8),
                          _buildFilterChip('Resolved', _resolvedCount),
                        ],
                      ),
                    ),
                    const SizedBox(height: 24),

                    // H3 Fix: Use ListView.builder for virtualized rendering
                    // instead of spread operator which eagerly builds all cards.
                    if (_tickets.isEmpty)
                      Center(
                        child: Padding(
                          padding: const EdgeInsets.all(40.0),
                          child: Column(
                            children: [
                              Icon(Icons.check_circle_outline, size: 80, color: ThemeColors.ink300),
                              const SizedBox(height: 16),
                              Text(
                                "No tickets yet.\nSomething not working? Raise one.",
                                textAlign: TextAlign.center,
                                style: TextStyle(color: ThemeColors.ink500, fontSize: 16),
                              ),
                            ],
                          ),
                        ),
                      )
                    else
                      Builder(
                        builder: (context) {
                          final filtered = _tickets.where((t) {
                            if (_statusFilter == 'All') return true;
                            if (_statusFilter == 'In Progress') return t['status'] == 'In Progress' || t['status'] == 'Assigned';
                            if (_statusFilter == 'Resolved') return t['status'] == 'Resolved' || t['status'] == 'Closed';
                            return t['status'] == _statusFilter;
                          }).toList();
                          return ListView.builder(
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            itemCount: filtered.length,
                            itemBuilder: (context, index) => _buildTicketCard(filtered[index]),
                          );
                        },
                      ),
                      
                    const SizedBox(height: 100), // Bottom nav space
                  ],
                ),
              ),
            ),
    );
  }

  Widget _buildFilterChip(String label, int count) {
    final isSelected = _statusFilter == label;
    return ChoiceChip(
      label: Text('$label ($count)'),
      selected: isSelected,
      selectedColor: ThemeColors.brand700.withValues(alpha: 0.15),
      backgroundColor: ThemeColors.surface0,
      labelStyle: TextStyle(
        color: isSelected ? ThemeColors.brand700 : ThemeColors.ink500,
        fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
      ),
      side: BorderSide(color: isSelected ? ThemeColors.brand700 : ThemeColors.borderCard),
      onSelected: (val) {
        if (val) setState(() => _statusFilter = label);
      },
    );
  }

  Widget _buildTicketCard(Map<String, dynamic> ticket) {
    final status = ticket['status'] as String;
    final priority = ticket['priority'] as String;
    final createdAt = DateTime.parse(ticket['created_at']);
    final timeAgo = _getTimeAgo(createdAt);
    final catName = ticket['categories'] != null ? ticket['categories']['name'] : 'Other';

    return Padding(
      padding: const EdgeInsets.only(bottom: 16.0),
      child: BouncingButton(
        onTap: () {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (context) => StudentTicketDetailScreen(ticketId: ticket['id']),
            ),
          ).then((_) => _fetchTickets()); // Refresh on return
        },
        child: Container(
          decoration: BoxDecoration(
            color: ThemeColors.cardColor,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: ThemeColors.borderCard),
          ),
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    ticket['display_id'] ?? 'TKT-0000',
                    style: TextStyle(fontWeight: FontWeight.bold, color: ThemeColors.ink500, fontSize: 12),
                  ),
                  Text(
                    timeAgo,
                    style: TextStyle(color: ThemeColors.ink300, fontSize: 12),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: ThemeColors.surface0,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(_getCategoryIcon(catName), color: ThemeColors.brand700, size: 24),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          ticket['title'],
                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: ThemeColors.ink900),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                              decoration: BoxDecoration(
                                color: _getStatusColor(status).withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                status,
                                style: TextStyle(color: _getStatusColor(status), fontSize: 10, fontWeight: FontWeight.bold),
                              ),
                            ),
                            const SizedBox(width: 8),
                            if (priority == 'Urgent' || priority == 'High')
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: ThemeColors.statusDanger.withValues(alpha: 0.1),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  priority,
                                  style: TextStyle(color: ThemeColors.statusDanger, fontSize: 10, fontWeight: FontWeight.bold),
                                ),
                              )
                            else
                               Text(
                                  'Priority: $priority',
                                  style: TextStyle(color: ThemeColors.ink500, fontSize: 11),
                                ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _getTimeAgo(DateTime date) {
    final diff = TimeService.now().difference(date);
    if (diff.inDays > 1) return '${diff.inDays} days ago';
    if (diff.inDays == 1) return 'Yesterday';
    if (diff.inHours > 0) return '${diff.inHours}h ago';
    if (diff.inMinutes > 0) return '${diff.inMinutes}m ago';
    return 'Just now';
  }
}
