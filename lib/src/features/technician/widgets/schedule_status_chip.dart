// lib/src/features/technician/widgets/schedule_status_chip.dart — a coloured
// badge for a CRM scheduled job's status, used on both the schedule card and the
// job detail so the two stay visually in step.
//
// The CRM sends two raw status strings — `status` (the job status) and
// `scheduleStatus` (the calendar status) — either of which may be absent and
// neither of which is a fixed enum. We map them to one of a few colour families
// (the colour is driven by BOTH, taking the most significant signal) while the
// label shown is the job status, humanised (e.g. `in_progress` → `In progress`).

import 'package:flutter/widgets.dart';

import '../../../core/theme/colors.dart';
import '../../../core/theme/radii.dart';
import '../../../core/theme/spacing.dart';
import '../../../core/theme/typography.dart';

/// The colour family a raw status maps to.
enum ScheduleStatusTone { neutral, pending, inProgress, done, cancelled }

/// Resolve the colour family for a job from its two raw status strings, taking
/// the most significant signal either one carries (cancelled ≻ done ≻ in
/// progress ≻ pending). Pure + tolerant so it's safe on the UI path.
ScheduleStatusTone scheduleStatusTone(String? status, [String? scheduleStatus]) {
  ScheduleStatusTone toneOf(String? raw) {
    final s = raw?.toLowerCase().replaceAll(RegExp(r'[_\-\s]+'), ' ').trim();
    if (s == null || s.isEmpty) return ScheduleStatusTone.neutral;
    if (s.contains('cancel')) return ScheduleStatusTone.cancelled;
    if (s.contains('done') ||
        s.contains('complete') ||
        s.contains('finished')) {
      return ScheduleStatusTone.done;
    }
    if (s.contains('progress') ||
        s.contains('started') ||
        s.contains('ongoing') ||
        s.contains('active')) {
      return ScheduleStatusTone.inProgress;
    }
    if (s.contains('pending') ||
        s.contains('assigned') ||
        s.contains('scheduled') ||
        s.contains('confirmed') ||
        s.contains('new') ||
        s.contains('open') ||
        s.contains('booked')) {
      return ScheduleStatusTone.pending;
    }
    return ScheduleStatusTone.neutral;
  }

  final a = toneOf(status);
  final b = toneOf(scheduleStatus);
  // Higher enum index = more significant, except neutral (0) which loses to any
  // recognised signal.
  if (a == ScheduleStatusTone.neutral) return b;
  if (b == ScheduleStatusTone.neutral) return a;
  return a.index >= b.index ? a : b;
}

/// Humanise a wire token like `in_progress` → `In progress`.
String humaniseStatus(String raw) {
  final words = raw.replaceAll('_', ' ').replaceAll('-', ' ').trim();
  if (words.isEmpty) return raw;
  return words[0].toUpperCase() + words.substring(1).toLowerCase();
}

/// A coloured status badge. The label is [status] (falling back to
/// [scheduleStatus]) humanised; the colour is driven by both.
class ScheduleStatusChip extends StatelessWidget {
  const ScheduleStatusChip({
    super.key,
    required this.status,
    this.scheduleStatus,
  });

  final String? status;
  final String? scheduleStatus;

  ({Color bg, Color fg}) _colours(ScheduleStatusTone tone) => switch (tone) {
        ScheduleStatusTone.pending => (
            bg: AppColors.infoSoft,
            fg: AppColors.info
          ),
        ScheduleStatusTone.inProgress => (
            bg: AppColors.warningSoft,
            fg: AppColors.warning
          ),
        ScheduleStatusTone.done => (
            bg: AppColors.successSoft,
            fg: AppColors.success
          ),
        ScheduleStatusTone.cancelled => (
            bg: AppColors.dangerSoft,
            fg: AppColors.danger
          ),
        ScheduleStatusTone.neutral => (
            bg: AppColors.surfaceAlt,
            fg: AppColors.muted
          ),
      };

  @override
  Widget build(BuildContext context) {
    final raw = (status != null && status!.isNotEmpty)
        ? status!
        : (scheduleStatus ?? '');
    if (raw.isEmpty) return const SizedBox.shrink();

    final tone = _colours(scheduleStatusTone(status, scheduleStatus));
    return Container(
      padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm, vertical: AppSpacing.xs),
      decoration: BoxDecoration(
        color: tone.bg,
        borderRadius: BorderRadius.circular(AppRadii.pill),
      ),
      child: Text(
        humaniseStatus(raw),
        style: AppTextStyles.caption.copyWith(
          color: tone.fg,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
