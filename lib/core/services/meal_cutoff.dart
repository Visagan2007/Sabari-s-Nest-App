/// Returns the IST-tagged cutoff instant for [mealType] on [mealDate].
DateTime mealCutoffAt(String mealType, DateTime mealDate) => DateTime.utc(
  mealDate.year,
  mealDate.month,
  mealDate.day,
  mealType == 'dinner' ? 16 : 0,
);

/// Breakfast/lunch close at midnight; dinner closes at 4 PM on the meal date.
/// Both arguments must represent the hostel's local (IST) calendar time.
bool hasMealCutoffPassed(String mealType, DateTime mealDate, DateTime now) {
  final cutoff = mealCutoffAt(mealType, mealDate);
  // TimeService uses UTC-tagged values to carry IST calendar fields. Compare
  // fields uniformly so the device timezone cannot move the cutoff.
  final wallNow = DateTime.utc(
    now.year,
    now.month,
    now.day,
    now.hour,
    now.minute,
    now.second,
    now.millisecond,
    now.microsecond,
  );
  return !wallNow.isBefore(cutoff);
}
