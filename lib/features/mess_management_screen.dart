import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:intl/intl.dart';
import 'main.dart';
import 'bouncing_button.dart';
import 'time_service.dart';

class MessManagementScreen extends StatefulWidget {
  const MessManagementScreen({super.key});

  @override
  State<MessManagementScreen> createState() => _MessManagementScreenState();
}

class _MessManagementScreenState extends State<MessManagementScreen> {
  final _supabase = Supabase.instance.client;
  bool _isLoading = true;
  DateTime _selectedDate = TimeService.now();
  int _totalResidents = 0;
  
  int _breakfastOptIns = 0;
  int _lunchOptIns = 0;
  int _dinnerOptIns = 0;
  
  List<Map<String, dynamic>> _optInUsers = [];
  RealtimeChannel? _realtimeChannel;

  @override
  void initState() {
    super.initState();
    _fetchData();
    
    // Listen to real-time changes instead of polling
    _realtimeChannel = _supabase
        .channel('public:mess_opt_ins')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'mess_opt_ins',
          callback: (payload) {
            if (mounted) {
              _fetchData(false); // Silently refresh when a change happens
            }
          },
        )
        .subscribe();
  }

  @override
  void dispose() {
    _realtimeChannel?.unsubscribe();
    super.dispose();
  }

  Future<void> _fetchData([bool showLoading = true]) async {
    if (showLoading) {
      setState(() => _isLoading = true);
    }
    try {
      final profilesRes = await _supabase.from('profiles').select('id, name, role, avatar_url');
      final residents = profilesRes.where((p) => p['role'] == 'student' || p['role'] == 'professional').toList();
      _totalResidents = residents.length;
      
      final Map<String, dynamic> residentsById = {
        for (var p in residents) p['id'] as String: p
      };

      // Get opt-ins for selected date
      final dateStr = DateFormat('yyyy-MM-dd').format(_selectedDate);
      final optInsRes = await _supabase
          .from('mess_opt_ins')
          .select('meal_type, resident_id')
          .eq('opt_in_date', dateStr);

      int bf = 0;
      int ln = 0;
      int dn = 0;
      
      Map<String, List<String>> userMeals = {};
      Map<String, String> userNames = {};
      Map<String, String?> userAvatars = {};

      for (var opt in optInsRes) {
        if (opt['meal_type'] == 'breakfast') bf++;
        if (opt['meal_type'] == 'lunch') ln++;
        if (opt['meal_type'] == 'dinner') dn++;
        
        final rId = opt['resident_id'] as String;
        final meal = opt['meal_type'] as String;
        
        if (!userMeals.containsKey(rId)) {
          userMeals[rId] = [];
          final userProfile = residentsById[rId] ?? {'name': 'Unknown Resident'};
          userNames[rId] = userProfile['name'];
          userAvatars[rId] = userProfile['avatar_url'] as String?;
        }
        // Add meal and sort logically if needed, but for now just add
        userMeals[rId]!.add(meal.toUpperCase());
      }
      
      List<Map<String, dynamic>> optInList = [];
      for (var rId in userMeals.keys) {
        // Sort meals: Breakfast, Lunch, Dinner
        final meals = userMeals[rId]!;
        meals.sort((a, b) {
          int weight(String m) {
            if (m == 'BREAKFAST') return 1;
            if (m == 'LUNCH') return 2;
            if (m == 'DINNER') return 3;
            return 4;
          }
          return weight(a).compareTo(weight(b));
        });
        
        optInList.add({
          'name': userNames[rId],
          'avatar_url': userAvatars[rId],
          'meals': meals,
        });
      }

      setState(() {
        _breakfastOptIns = bf;
        _lunchOptIns = ln;
        _dinnerOptIns = dn;
        _optInUsers = optInList;
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e')));
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _selectDate(BuildContext context) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: TimeService.now().subtract(const Duration(days: 30)),
      lastDate: TimeService.now().add(const Duration(days: 30)),
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: ColorScheme.light(
              primary: AppColors.brand700,
              onPrimary: Colors.white,
              onSurface: AppColors.ink900,
            ),
          ),
          child: child!,
        );
      },
    );
    if (picked != null && picked != _selectedDate) {
      setState(() {
        _selectedDate = picked;
      });
      _fetchData();
    }
  }

  Widget _buildCountCard(String meal, int optIns, IconData icon) {
    int toPrepare = optIns;
    
    return Container(
      padding: const EdgeInsets.all(20),
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color: AppColors.surface0,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.surfaceContainer),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.03), blurRadius: 10, offset: const Offset(0, 4))],
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.mint100,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: AppColors.brand700, size: 28),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(meal, style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: AppColors.ink900)),
                const SizedBox(height: 4),
                Text('$optIns Opt-ins', style: TextStyle(fontSize: 13, color: AppColors.brand700, fontWeight: FontWeight.w600)),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text('$toPrepare', style: TextStyle(fontSize: 28, fontWeight: FontWeight.bold, color: AppColors.brand700)),
              Text('to prepare', style: TextStyle(fontSize: 11, color: AppColors.ink500, fontWeight: FontWeight.w600)),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.surface50,
      appBar: AppBar(
        title: const Text('Mess Management', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
        backgroundColor: Colors.white,
        foregroundColor: AppColors.ink900,
        elevation: 0,
        centerTitle: true,
      ),
      body: _isLoading 
        ? const Center(child: CircularProgressIndicator(color: AppColors.brand700))
        : RefreshIndicator(
            onRefresh: _fetchData,
            color: AppColors.brand700,
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Date Selector
                  BouncingButton(
                    onTap: () => _selectDate(context),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      decoration: BoxDecoration(
                        color: AppColors.surface0,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppColors.brand700.withValues(alpha: 0.3)),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            children: [
                              Icon(Icons.calendar_month, color: AppColors.brand700, size: 20),
                              const SizedBox(width: 8),
                              Text(
                                DateFormat('EEEE, MMM d, yyyy').format(_selectedDate),
                                style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: AppColors.ink900),
                              ),
                            ],
                          ),
                          Icon(Icons.arrow_drop_down, color: AppColors.ink500),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),
                  
                  // Stats Summary
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Meal Preparation Count', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: AppColors.ink900)),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: AppColors.brand700,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text('Total Residents: $_totalResidents', style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  
                  _buildCountCard('Breakfast', _breakfastOptIns, Icons.free_breakfast),
                  _buildCountCard('Lunch', _lunchOptIns, Icons.lunch_dining),
                  _buildCountCard('Dinner', _dinnerOptIns, Icons.dinner_dining),
                  
                  const SizedBox(height: 32),
                  Text('Opt-in List', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: AppColors.ink900)),
                  const SizedBox(height: 16),
                  
                  if (_optInUsers.isEmpty)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(24),
                      decoration: BoxDecoration(
                        color: AppColors.surface0,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: AppColors.surfaceContainer),
                      ),
                      child: Column(
                        children: [
                          Icon(Icons.check_circle_outline, color: AppColors.brand700, size: 48),
                          const SizedBox(height: 12),
                          Text('No opt-ins for this date', style: TextStyle(color: AppColors.ink900, fontWeight: FontWeight.bold, fontSize: 16)),
                          const SizedBox(height: 4),
                          Text('No one has opted in to eat.', style: TextStyle(color: AppColors.ink500, fontSize: 13)),
                        ],
                      ),
                    )
                  else
                    ListView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: _optInUsers.length,
                      itemBuilder: (context, index) {
                        final user = _optInUsers[index];
                        return Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: AppColors.surfaceContainer),
                          ),
                          child: Row(
                            children: [
                              CircleAvatar(
                                backgroundColor: AppColors.surface50,
                                backgroundImage: user['avatar_url'] != null ? NetworkImage(user['avatar_url']) : null,
                                child: user['avatar_url'] == null 
                                  ? Text(
                                      user['name'].toString().substring(0, 1).toUpperCase(),
                                      style: TextStyle(color: AppColors.ink900, fontWeight: FontWeight.bold),
                                    )
                                  : null,
                              ),
                              const SizedBox(width: 16),
                              Expanded(
                                child: Text(user['name'], style: TextStyle(fontWeight: FontWeight.bold, color: AppColors.ink900)),
                              ),
                              Wrap(
                                spacing: 8,
                                children: (user['meals'] as List<String>).map((meal) {
                                  return Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                    decoration: BoxDecoration(
                                      color: AppColors.brand700.withValues(alpha: 0.1),
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: Text(
                                      meal,
                                      style: TextStyle(color: AppColors.brand700, fontSize: 11, fontWeight: FontWeight.bold),
                                    ),
                                  );
                                }).toList(),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                ],
              ),
            ),
          ),
    );
  }
}
