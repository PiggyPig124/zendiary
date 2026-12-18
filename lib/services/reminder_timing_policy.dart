import '../models/reminder_rule.dart';

/// The default lead time for a reminder when an older record did not persist
/// any explicit advance points.
///
/// Reminder rules are stored data, so an empty list means "use the product
/// default" rather than "never remind".  Keeping this decision in one small
/// policy prevents the Android scheduler and the portable Windows fallback
/// from drifting apart.
class ReminderTimingPolicy {
  const ReminderTimingPolicy._();

  static const int eventAdvanceMinutes = 10;
  static const int todoExecutionAdvanceMinutes = 60;
  static const int todoDeadlineAdvanceMinutes = 60;
  static const int todoOpeningAdvanceMinutes = 0;
  static const int standaloneAdvanceMinutes = 10;

  static int defaultAdvanceMinutes(ReminderRule rule) {
    if (rule.isCustomReminder) return 0;
    if (rule.targetType == 'event') return eventAdvanceMinutes;
    if (rule.targetType == 'todo') {
      return switch (rule.note) {
        '事项提醒' => todoExecutionAdvanceMinutes,
        '开放提醒' => todoOpeningAdvanceMinutes,
        _ => todoDeadlineAdvanceMinutes,
      };
    }
    return standaloneAdvanceMinutes;
  }

  static List<int> advancesFor(ReminderRule rule) {
    // Keep the order the student chose, but collapse malformed duplicate
    // points.  A duplicate point otherwise becomes two hits with the same
    // meaning and can produce two tray toasts before the fired registry is
    // updated.
    final explicit = <int>{};
    for (final minutes in rule.advanceMinutes) {
      if (minutes >= 0) explicit.add(minutes);
    }
    if (explicit.isEmpty) {
      return List<int>.unmodifiable([defaultAdvanceMinutes(rule)]);
    }
    return List<int>.unmodifiable(explicit);
  }
}
