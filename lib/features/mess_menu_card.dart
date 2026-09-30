import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:intl/intl.dart';
import 'main.dart'; // For AppColors
import 'bouncing_button.dart';
import 'time_service.dart';

class MessMealPlanScreen extends StatefulWidget {
  const MessMealPlanScreen({super.key});

  @override
  State<MessMealPlanScreen> createState() => _MessMealPlanScreenState();
}

class _MessMealPlanScreenState extends State<MessMealPlanScreen> {
  final _supabase = Supabase.instance.client;
  bool _isLoading = true;
  
  int _selectedTabIndex = 0; // 0 for Today, 1 for Tomorrow
  late DateTime _today;
  late DateTime _tomorrow;
  late DateTime _viewDate;

  // By default false means "Not Attending" (Opted-out by default)
  bool _attendingBreakfast = false;
  bool _attendingLunch = false;
  bool _attendingDinner = false;

  @override
  void initState() {
    super.initState();
    final now = TimeService.now();
    _today = DateTime(now.year, now.month, now.day);
    _tomorrow = _today.add(const Duration(days: 1));
    _viewDate = _today;
    _fetchOptIns();
  }

  Future<void> _fetchOptIns() async {
    setState(() => _isLoading = true);
    try {
      final dateStr = DateFormat('yyyy-MM-dd').format(_viewDate);
      final userId = _supabase.auth.currentUser?.id;
      if (userId == null) return;

      final res = await _supabase
          .from('mess_opt_ins')
          .select('meal_type')
          .eq('opt_in_date', dateStr)
          .eq('resident_id', userId);

      bool bOpt = false;
      bool lOpt = false;
      bool dOpt = false;

      for (var row in res) {
        if (row['meal_type'] == 'breakfast') bOpt = true;
        if (row['meal_type'] == 'lunch') lOpt = true;
        if (row['meal_type'] == 'dinner') dOpt = true;
      }

      setState(() {
        _attendingBreakfast = bOpt;
        _attendingLunch = lOpt;
        _attendingDinner = dOpt;
        _isLoading = false;
      });
    } catch (e) {
      setState(() => _isLoading = false);
    }
  }

  void _onTabChanged(int index) {
    setState(() {
      _selectedTabIndex = index;
      _viewDate = index == 0 ? _today : _tomorrow;
    });
    _fetchOptIns();
  }

  bool _isLocked(String mealType) {
    final now = TimeService.now();
    
    if (_selectedTabIndex == 0) { // Today
      if (mealType == 'breakfast') return true; // Cutoff was yesterday end of day
      if (mealType == 'lunch') return true; // Cutoff was yesterday end of day
      if (mealType == 'dinner') return now.hour >= 16; // Cutoff is 4 PM today
    }
    
    // Tomorrow
    return false; // All cutoffs for tomorrow are in the future
  }

  Future<void> _toggleMeal(String mealType, bool isAttending) async {
    if (_isLocked(mealType)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Cutoff time has passed for this meal.')),
      );
      return;
    }

    final userId = _supabase.auth.currentUser?.id;
    if (userId == null) return;
    
    final dateStr = DateFormat('yyyy-MM-dd').format(_viewDate);

    setState(() {
      if (mealType == 'breakfast') _attendingBreakfast = isAttending;
      if (mealType == 'lunch') _attendingLunch = isAttending;
      if (mealType == 'dinner') _attendingDinner = isAttending;
    });

    try {
      if (!isAttending) {
        // Remove opt-in
        await _supabase
            .from('mess_opt_ins')
            .delete()
            .match({
          'resident_id': userId,
          'opt_in_date': dateStr,
          'meal_type': mealType,
        });
      } else {
        // Add opt-in
        await _supabase
            .from('mess_opt_ins')
            .upsert({
          'resident_id': userId,
          'opt_in_date': dateStr,
          'meal_type': mealType,
        });
      }
    } catch (e) {
      // Revert UI on failure
      setState(() {
        if (mealType == 'breakfast') _attendingBreakfast = !isAttending;
        if (mealType == 'lunch') _attendingLunch = !isAttending;
        if (mealType == 'dinner') _attendingDinner = !isAttending;
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error updating plan: $e')),
        );
      }
    }
  }

  Widget _buildToggleRow(String title, String subtitle, bool value, String mealType) {
    final locked = _isLocked(mealType);
    
    return Container(
      padding: const EdgeInsets.all(16),
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: locked ? AppColors.surface50 : AppColors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: locked ? AppColors.surfaceContainer : AppColors.brand700.withValues(alpha: value ? 0.3 : 0.05)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(title, style: TextStyle(fontWeight: FontWeight.bold, color: locked ? AppColors.ink500 : AppColors.ink900)),
                    if (locked) ...[
                      const SizedBox(width: 8),
                      Icon(Icons.lock, size: 14, color: AppColors.ink500),
                    ]
                  ],
                ),
                const SizedBox(height: 4),
                Text(locked ? 'Changes locked' : subtitle, style: TextStyle(fontSize: 11, color: AppColors.ink500)),
              ],
            ),
          ),
          Switch(
            value: value,
            activeThumbColor: locked ? AppColors.ink500 : AppColors.brand700,
            activeTrackColor: locked ? AppColors.surfaceContainer : AppColors.brand700.withValues(alpha: 0.2),
            onChanged: locked ? null : (val) => _toggleMeal(mealType, val),
          )
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.surface50,
      appBar: AppBar(
        title: const Text('Mess Meal Plan', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
        backgroundColor: Colors.white,
        foregroundColor: AppColors.ink900,
        elevation: 0,
        centerTitle: true,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: AppColors.surface0,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AppColors.surfaceContainer),
            boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 8,
            offset: const Offset(0, 2),
          )
        ]
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(color: AppColors.mint100, borderRadius: BorderRadius.circular(12)),
                child: const Icon(Icons.restaurant_menu, color: AppColors.brand700, size: 20),
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text("Mess Meal Plan", style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: AppColors.ink900)),
                  Text(DateFormat('EEEE, MMM d').format(_viewDate), style: const TextStyle(fontSize: 12, color: AppColors.ink500)),
                ],
              )
            ],
          ),
          const SizedBox(height: 20),
          
          // Custom TabBar
          Container(
            decoration: BoxDecoration(
              color: AppColors.surface50,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Expanded(
                  child: BouncingButton(
                    onTap: () => _onTabChanged(0),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      decoration: BoxDecoration(
                        color: _selectedTabIndex == 0 ? Colors.white : Colors.transparent,
                        borderRadius: BorderRadius.circular(12),
                        boxShadow: _selectedTabIndex == 0 ? [
                          BoxShadow(color: Colors.black.withValues(alpha: 0.05), blurRadius: 4, offset: const Offset(0, 2))
                        ] : [],
                      ),
                      child: Center(
                        child: Text(
                          'Today',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: _selectedTabIndex == 0 ? AppColors.brand700 : AppColors.ink500,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: BouncingButton(
                    onTap: () => _onTabChanged(1),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      decoration: BoxDecoration(
                        color: _selectedTabIndex == 1 ? Colors.white : Colors.transparent,
                        borderRadius: BorderRadius.circular(12),
                        boxShadow: _selectedTabIndex == 1 ? [
                          BoxShadow(color: Colors.black.withValues(alpha: 0.05), blurRadius: 4, offset: const Offset(0, 2))
                        ] : [],
                      ),
                      child: Center(
                        child: Text(
                          'Tomorrow',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: _selectedTabIndex == 1 ? AppColors.brand700 : AppColors.ink500,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          
          Container(
            padding: const EdgeInsets.all(12),
            margin: const EdgeInsets.only(bottom: 16),
            decoration: BoxDecoration(
              color: AppColors.mint100,
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Row(
              children: [
                Icon(Icons.info_outline, color: AppColors.brand700, size: 20),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Breakfast & Lunch cutoff is end of the previous day. Dinner cutoff is 4 PM same day.',
                    style: TextStyle(fontSize: 11, color: AppColors.brand700, fontWeight: FontWeight.bold),
                  ),
                )
              ],
            ),
          ),
          
          if (_isLoading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(child: CircularProgressIndicator(color: AppColors.brand700)),
            )
          else
            Column(
              children: [
                _buildToggleRow('Attending Breakfast?', 'Idli, Sambar, Chutney', _attendingBreakfast, 'breakfast'),
                _buildToggleRow('Attending Lunch?', 'Rice, Dal, Veg Curry', _attendingLunch, 'lunch'),
                _buildToggleRow('Attending Dinner?', 'Chapati, Paneer Curry', _attendingDinner, 'dinner'),
              ],
            ),
        ],
      ),
    )));
  }
}
