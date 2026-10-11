import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:intl/intl.dart';
import '../main.dart'; // For AppColors
import '../shared/bouncing_button.dart';
import '../shared/time_service.dart';
import '../shared/frosted_glass_card.dart';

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
  bool _isUpdatingMeal = false;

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

  int _fetchToken = 0;

  Future<void> _fetchOptIns() async {
    if (!mounted) return;
    final token = ++_fetchToken;
    setState(() => _isLoading = true);
    try {
      final dateStr = DateFormat('yyyy-MM-dd').format(_viewDate);
      final userId = _supabase.auth.currentUser?.id;
      if (userId == null) {
        if (mounted) setState(() => _isLoading = false);
        return;
      }

      final res = await _supabase
          .from('mess_opt_ins')
          .select('meal_type')
          .eq('opt_in_date', dateStr)
          .eq('resident_id', userId);
      if (token != _fetchToken) return; // superseded by a newer tab fetch

      bool bOpt = false;
      bool lOpt = false;
      bool dOpt = false;

      for (var row in res) {
        if (row['meal_type'] == 'breakfast') bOpt = true;
        if (row['meal_type'] == 'lunch') lOpt = true;
        if (row['meal_type'] == 'dinner') dOpt = true;
      }

      if (mounted) {
        setState(() {
          _attendingBreakfast = bOpt;
          _attendingLunch = lOpt;
          _attendingDinner = dOpt;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted && token == _fetchToken) {
        setState(() => _isLoading = false);
      }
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
    if (_isUpdatingMeal) return;
    if (_isLocked(mealType)) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Cutoff time has passed for this meal.')),
        );
      }
      return;
    }

    final userId = _supabase.auth.currentUser?.id;
    if (userId == null) return;
    
    _isUpdatingMeal = true;
    
    final dateStr = DateFormat('yyyy-MM-dd').format(_viewDate);

    // Optimistic update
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
        }, onConflict: 'resident_id,opt_in_date,meal_type', ignoreDuplicates: true);
      }
    } catch (e) {
      // Revert UI on failure
      if (!mounted) return;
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
    } finally {
      _isUpdatingMeal = false;
    }
  }

  Widget _buildToggleRow(String title, String subtitle, bool value, String mealType) {
    final locked = _isLocked(mealType);
    
    return FrostedGlassCard(
      useBlur: false,
      padding: const EdgeInsets.all(16),
      margin: const EdgeInsets.only(bottom: 12),
      borderRadius: 16,
      color: locked 
          ? (ThemeColors.isDark ? Colors.black.withValues(alpha: 0.3) : Colors.white.withValues(alpha: 0.35))
          : null,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(title, style: TextStyle(fontWeight: FontWeight.bold, color: locked ? ThemeColors.ink500 : ThemeColors.ink900)),
                    if (locked) ...[
                      const SizedBox(width: 8),
                      Icon(Icons.lock, size: 14, color: ThemeColors.ink500),
                    ]
                  ],
                ),
                const SizedBox(height: 4),
                Text(locked ? 'Changes locked' : subtitle, style: TextStyle(fontSize: 11, color: ThemeColors.ink500)),
              ],
            ),
          ),
          Switch(
            value: value,
            activeThumbColor: locked ? ThemeColors.ink500 : ThemeColors.brand700,
            activeTrackColor: locked ? ThemeColors.surfaceContainer : ThemeColors.brand700.withValues(alpha: 0.2),
            onChanged: locked ? null : (val) => _toggleMeal(mealType, val),
          )
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ThemeColors.surface,
      appBar: AppBar(
        title: Text('Mess Meal Plan', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
        backgroundColor: ThemeColors.surface0,
        foregroundColor: ThemeColors.ink900,
        elevation: 1,
        shadowColor: Colors.black.withValues(alpha: 0.05),
        centerTitle: true,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: FrostedGlassCard(
          padding: const EdgeInsets.all(20),
          borderRadius: 20,
          child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: EdgeInsets.all(8),
                decoration: BoxDecoration(color: ThemeColors.mint100, borderRadius: BorderRadius.circular(12)),
                child: Icon(Icons.restaurant_menu, color: ThemeColors.brand700, size: 20),
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text("Mess Meal Plan", style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: ThemeColors.ink900)),
                  Text(DateFormat('EEEE, MMM d').format(_viewDate), style: TextStyle(fontSize: 12, color: ThemeColors.ink500)),
                ],
              )
            ],
          ),
          const SizedBox(height: 20),
          
          // Custom TabBar
          Container(
            height: 48,
            decoration: BoxDecoration(
              color: ThemeColors.surface50,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Stack(
              children: [
                // Sliding indicator
                AnimatedAlign(
                  duration: const Duration(milliseconds: 300),
                  curve: Curves.easeOutCubic,
                  alignment: _selectedTabIndex == 0 ? Alignment.centerLeft : Alignment.centerRight,
                  child: FractionallySizedBox(
                    widthFactor: 0.5,
                    heightFactor: 1.0,
                    child: Padding(
                      padding: const EdgeInsets.all(4.0),
                      child: Container(
                        decoration: BoxDecoration(
                          color: ThemeColors.isDark ? Colors.white.withValues(alpha: 0.1) : Colors.white,
                          borderRadius: BorderRadius.circular(8),
                          boxShadow: ThemeColors.isDark ? [] : [
                            BoxShadow(color: Colors.black.withValues(alpha: 0.05), blurRadius: 4, offset: const Offset(0, 2))
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                // Buttons
                Positioned.fill(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: BouncingButton(
                          onTap: () => _onTabChanged(0),
                          child: Center(
                            child: AnimatedDefaultTextStyle(
                              duration: const Duration(milliseconds: 300),
                              style: TextStyle(
                                fontFamily: 'Inter',
                                fontWeight: FontWeight.bold,
                                fontSize: 14,
                                color: _selectedTabIndex == 0 ? ThemeColors.brand700 : ThemeColors.ink500,
                              ),
                              child: const Text('Today'),
                            ),
                          ),
                        ),
                      ),
                      Expanded(
                        child: BouncingButton(
                          onTap: () => _onTabChanged(1),
                          child: Center(
                            child: AnimatedDefaultTextStyle(
                              duration: const Duration(milliseconds: 300),
                              style: TextStyle(
                                fontFamily: 'Inter',
                                fontWeight: FontWeight.bold,
                                fontSize: 14,
                                color: _selectedTabIndex == 1 ? ThemeColors.brand700 : ThemeColors.ink500,
                              ),
                              child: const Text('Tomorrow'),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          
          Container(
            padding: EdgeInsets.all(12),
            margin: EdgeInsets.only(bottom: 16),
            decoration: BoxDecoration(
              color: ThemeColors.mint100,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Icon(Icons.info_outline, color: ThemeColors.brand700, size: 20),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Breakfast & Lunch cutoff is end of the previous day. Dinner cutoff is 4 PM same day.',
                    style: TextStyle(fontSize: 11, color: ThemeColors.brand700, fontWeight: FontWeight.bold),
                  ),
                )
              ],
            ),
          ),
          
          if (_isLoading)
            Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(child: CircularProgressIndicator(color: ThemeColors.brand700)),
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
