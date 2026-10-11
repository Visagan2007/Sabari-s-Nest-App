import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:intl/intl.dart';
import '../main.dart';
import '../shared/bouncing_button.dart';
import '../shared/time_service.dart';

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
  Timer? _refreshDebounce;
  int _fetchVersion = 0;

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
            // Coalesce bursts of opt-in changes into a single silent refresh.
            _refreshDebounce?.cancel();
            _refreshDebounce = Timer(const Duration(milliseconds: 500), () {
              if (mounted) _fetchData(false);
            });
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'profiles',
          callback: (payload) {
            _refreshDebounce?.cancel();
            _refreshDebounce = Timer(const Duration(milliseconds: 500), () {
              if (mounted) _fetchData(false);
            });
          },
        )
        .subscribe();
  }

  @override
  void dispose() {
    _refreshDebounce?.cancel();
    // Bug 2 Fix: Use removeChannel instead of unsubscribe to fully
    // deregister from the Supabase client's channel registry
    if (_realtimeChannel != null) {
      _supabase.removeChannel(_realtimeChannel!);
    }
    super.dispose();
  }

  Future<void> _fetchData([bool showLoading = true]) async {
    if (!mounted) return;
    final version = ++_fetchVersion;
    if (showLoading && mounted) {
      setState(() => _isLoading = true);
    }
    try {
      final dateStr = DateFormat('yyyy-MM-dd').format(_selectedDate);
      
      // M3 Fix: Run independent queries concurrently
      final results = await Future.wait([
        _supabase
            .from('profiles')
            .select('id, name, role, avatar_url')
            .inFilter('role', ['student', 'professional']),
        _supabase
            .from('mess_opt_ins')
            .select('meal_type, resident_id')
            .eq('opt_in_date', dateStr),
      ]);
      
      final residents = results[0] as List;
      final optInsRes = results[1] as List;

      if (!mounted || version != _fetchVersion) return;
      final totalResidents = residents.length;
      
      final Map<String, dynamic> residentsById = {
        for (var p in residents) p['id'].toString(): p
      };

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
        
        final rId = opt['resident_id']?.toString() ?? '';
        final meal = opt['meal_type']?.toString() ?? '';
        
        if (!userMeals.containsKey(rId)) {
          userMeals[rId] = [];
          final userProfile = residentsById[rId] ?? {'name': 'Unknown Resident'};
          userNames[rId] = userProfile['name']?.toString() ?? 'Unknown Resident';
          userAvatars[rId] = userProfile['avatar_url']?.toString();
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

      if (!mounted) return;
      setState(() {
        _totalResidents = totalResidents;
        _breakfastOptIns = bf;
        _lunchOptIns = ln;
        _dinnerOptIns = dn;
        _optInUsers = optInList;
      });
    } catch (e) {
      if (mounted && version == _fetchVersion) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e')));
      }
    } finally {
      if (mounted && version == _fetchVersion) {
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
            colorScheme: ThemeColors.isDark
                ? ColorScheme.dark(
                    primary: ThemeColors.brand700,
                    onPrimary: Colors.white,
                    onSurface: Colors.white,
                    surface: ThemeColors.surface0,
                  )
                : ColorScheme.light(
                    primary: ThemeColors.brand700,
                    onPrimary: Colors.white,
                    onSurface: ThemeColors.ink900,
                  ),
          ),
          child: child!,
        );
      },
    );
    if (picked != null && picked != _selectedDate) {
      if (!mounted) return;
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
        color: ThemeColors.surface0,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: ThemeColors.surfaceContainer),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.03), blurRadius: 10, offset: const Offset(0, 4))],
      ),
      child: Row(
        children: [
          Container(
            padding: EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: ThemeColors.mint100,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: ThemeColors.brand700, size: 28),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(meal, style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: ThemeColors.ink900)),
                SizedBox(height: 4),
                Text('$optIns Opt-ins', style: TextStyle(fontSize: 13, color: ThemeColors.brand700, fontWeight: FontWeight.w600)),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text('$toPrepare', style: TextStyle(fontSize: 28, fontWeight: FontWeight.bold, color: ThemeColors.brand700)),
              Text('to prepare', style: TextStyle(fontSize: 11, color: ThemeColors.ink500, fontWeight: FontWeight.w600)),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ThemeColors.surface,
      appBar: AppBar(
        title: Text('Mess Management', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
        backgroundColor: ThemeColors.surface0,
        foregroundColor: ThemeColors.ink900,
        elevation: 0,
        centerTitle: true,
      ),
      body: _isLoading 
        ? Center(child: CircularProgressIndicator(color: ThemeColors.brand700))
        : RefreshIndicator(
            onRefresh: _fetchData,
            color: ThemeColors.brand700,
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
                        color: ThemeColors.surface0,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: ThemeColors.brand700.withValues(alpha: 0.3)),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            children: [
                              Icon(Icons.calendar_month, color: ThemeColors.brand700, size: 20),
                              const SizedBox(width: 8),
                              Text(
                                DateFormat('EEEE, MMM d, yyyy').format(_selectedDate),
                                style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: ThemeColors.ink900),
                              ),
                            ],
                          ),
                          Icon(Icons.arrow_drop_down, color: ThemeColors.ink500),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),
                  
                  // Stats Summary
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Meal Preparation Count', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: ThemeColors.ink900)),
                      Container(
                        padding: EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: ThemeColors.brand700,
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
                  Text('Opt-in List', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: ThemeColors.ink900)),
                  const SizedBox(height: 16),
                  
                  if (_optInUsers.isEmpty)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(24),
                      decoration: BoxDecoration(
                        color: ThemeColors.surface0,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: ThemeColors.surfaceContainer),
                      ),
                      child: Column(
                        children: [
                          Icon(Icons.check_circle_outline, color: ThemeColors.brand700, size: 48),
                          const SizedBox(height: 12),
                          Text('No opt-ins for this date', style: TextStyle(color: ThemeColors.ink900, fontWeight: FontWeight.bold, fontSize: 16)),
                          const SizedBox(height: 4),
                          Text('No one has opted in to eat.', style: TextStyle(color: ThemeColors.ink500, fontSize: 13)),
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
                            color: ThemeColors.cardColor,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: ThemeColors.isDark ? const Color(0xFF26322D) : ThemeColors.surfaceContainer),
                          ),
                          child: Row(
                            children: [
                              CircleAvatar(
                                backgroundColor: ThemeColors.surface50,
                                backgroundImage: user['avatar_url'] != null ? NetworkImage(user['avatar_url']) : null,
                                child: user['avatar_url'] == null 
                                  ? Text(
                                      user['name'].toString().substring(0, 1).toUpperCase(),
                                      style: TextStyle(color: ThemeColors.ink900, fontWeight: FontWeight.bold),
                                    )
                                  : null,
                              ),
                              const SizedBox(width: 16),
                              Expanded(
                                child: Text(user['name'], style: TextStyle(fontWeight: FontWeight.bold, color: ThemeColors.ink900)),
                              ),
                              Wrap(
                                spacing: 8,
                                children: (user['meals'] as List<String>).map((meal) {
                                  return Container(
                                    padding: EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                    decoration: BoxDecoration(
                                      color: ThemeColors.brand700.withValues(alpha: 0.1),
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: Text(
                                      meal,
                                      style: TextStyle(color: ThemeColors.brand700, fontSize: 11, fontWeight: FontWeight.bold),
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
