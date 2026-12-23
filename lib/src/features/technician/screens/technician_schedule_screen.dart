// lib/src/features/technician/screens/technician_schedule_screen.dart — the
// technician's SINGLE main job list: their team's CRM-scheduled jobs.
//
// Reads GET /technician/schedule (via [technicianScheduleProvider]) and lays the
// visits out grouped by day. Tapping a job opens its full CRM detail (where the
// "mark done" action lives). Pull-to-refresh re-fetches; loading / error / empty
// are handled inline. The Field Job Portal (a temporary feature) is reachable
// from the app-bar action here.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/app_routes.dart';
import '../../../core/format/date_time.dart';
import '../../../core/theme/theme.dart';
import '../../../core/widgets/widgets.dart';
import '../data/team_schedule_job.dart';
import '../jobs_providers.dart';
import '../technician_session.dart';

class TechnicianScheduleScreen extends ConsumerWidget {
  const TechnicianScheduleScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final schedule = ref.watch(technicianScheduleProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            BrandMark(height: 28),
            SizedBox(width: AppSpacing.sm),
            AppText('Schedule', variant: AppTextVariant.caption),
          ],
        ),
        actions: [
          // TEMPORARY — Field Job Portal entry (see FIELD_PORTAL_REMOVAL.md).
          // Remove this IconButton at teardown.
          IconButton(
            tooltip: 'Field Job Portal',
            icon: const Icon(Icons.assignment_outlined),
            onPressed: () => context.push(AppRoutes.fieldPortal),
          ),
          TextButton(
            onPressed: () =>
                ref.read(technicianSessionProvider.notifier).logout(),
            child: const AppText('Log out',
                variant: AppTextVariant.caption, color: AppTextColor.primary),
          ),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: () async => ref.invalidate(technicianScheduleProvider),
          child: schedule.when(
            loading: () => const LoadingState(),
            error: (_, _) => ErrorState(
              onRetry: () => ref.invalidate(technicianScheduleProvider),
            ),
            data: (jobs) => _ScheduleList(jobs: jobs),
          ),
        ),
      ),
    );
  }
}

/// A day of the schedule: the day's visits under a single header.
class _DayGroup {
  _DayGroup(this.day, this.jobs);

  /// The local "YYYY-MM-DD" day, or null for undated visits.
  final String? day;
  final List<TeamScheduleJob> jobs;

  String get header => day == null ? 'Unscheduled' : formatFullDate(day!);
}

class _ScheduleList extends StatelessWidget {
  const _ScheduleList({required this.jobs});

  final List<TeamScheduleJob> jobs;

  /// Group the flat list by local day, dated days first (ascending), the undated
  /// bucket (if any) last.
  List<_DayGroup> _grouped() {
    final byDay = <String?, List<TeamScheduleJob>>{};
    for (final job in jobs) {
      byDay.putIfAbsent(job.localDay, () => []).add(job);
    }
    final dated = byDay.keys.whereType<String>().toList()..sort();
    return [
      for (final day in dated) _DayGroup(day, byDay[day]!),
      if (byDay.containsKey(null)) _DayGroup(null, byDay[null]!),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final groups = _grouped();

    // Always scrollable so pull-to-refresh works even when empty.
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(AppSpacing.lg),
      children: [
        const AppText('Team schedule', variant: AppTextVariant.h2, maxLines: 1),
        const SizedBox(height: AppSpacing.xs),
        AppText(
          jobs.isEmpty
              ? 'Nothing coming up.'
              : '${jobs.length} job${jobs.length == 1 ? '' : 's'} scheduled for your team.',
          color: AppTextColor.muted,
        ),
        const SizedBox(height: AppSpacing.lg),
        if (jobs.isEmpty)
          const _EmptySchedule()
        else
          for (final group in groups) ...[
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: AppText(group.header,
                  variant: AppTextVariant.subheading, maxLines: 1),
            ),
            for (final job in group.jobs)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.md),
                child: _ScheduleCard(job: job),
              ),
            const SizedBox(height: AppSpacing.sm),
          ],
      ],
    );
  }
}

class _ScheduleCard extends StatelessWidget {
  const _ScheduleCard({required this.job});

  final TeamScheduleJob job;

  @override
  Widget build(BuildContext context) {
    final time = (job.scheduledAt != null && job.scheduledAt!.isNotEmpty)
        ? formatTime(job.scheduledAt!)
        : 'Time TBC';
    final members = job.assignedMembers.isNotEmpty
        ? job.assignedMembers.join(', ')
        : null;
    final team = [?job.teamName, ?members].join(' · ');

    final card = AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: AppText(job.serviceLabel,
                    variant: AppTextVariant.subheading, maxLines: 1),
              ),
              if (job.status != null) ...[
                const SizedBox(width: AppSpacing.sm),
                _StatusChip(status: job.status!),
              ],
            ],
          ),
          if (job.addons.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.xs),
            AppText('+ ${job.addons.join(', ')}',
                variant: AppTextVariant.caption, color: AppTextColor.muted),
          ],
          const SizedBox(height: AppSpacing.sm),
          _IconLine(icon: Icons.schedule_outlined, text: time),
          if (job.customerName != null) ...[
            const SizedBox(height: AppSpacing.xs),
            _IconLine(icon: Icons.person_outline, text: job.customerName!),
          ],
          if (job.location != null && job.location!.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.xs),
            _IconLine(icon: Icons.place_outlined, text: job.location!),
          ],
          if (team.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.xs),
            _IconLine(icon: Icons.groups_outlined, text: team),
          ],
        ],
      ),
    );

    // A job without a task id can't be opened (nothing to address the detail /
    // complete action to) — show it, but not as a tappable row.
    if (job.taskId == null) return card;
    return InkWell(
      onTap: () =>
          context.push(AppRoutes.technicianScheduleJobOf(job.taskId!)),
      borderRadius: AppRadii.lgAll,
      child: card,
    );
  }
}

/// A neutral status badge for the CRM's raw status string (no local lifecycle
/// vocabulary here). Mirrors the visual style of the queue's JobStatusPill.
class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.status});

  final String status;

  /// Humanise a wire token like `in_progress` → `In progress`.
  String get _label {
    final words = status.replaceAll('_', ' ').replaceAll('-', ' ').trim();
    if (words.isEmpty) return status;
    return words[0].toUpperCase() + words.substring(1).toLowerCase();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm, vertical: AppSpacing.xs),
      decoration: BoxDecoration(
        color: AppColors.primarySoft,
        borderRadius: BorderRadius.circular(AppRadii.pill),
      ),
      child: Text(
        _label,
        style: AppTextStyles.caption.copyWith(
          color: AppColors.primary,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// A muted icon + text row used on the schedule card (mirrors the queue card).
class _IconLine extends StatelessWidget {
  const _IconLine({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 16, color: AppColors.muted),
        const SizedBox(width: AppSpacing.xs),
        Expanded(
          child: AppText(text,
              variant: AppTextVariant.caption, color: AppTextColor.muted),
        ),
      ],
    );
  }
}

class _EmptySchedule extends StatelessWidget {
  const _EmptySchedule();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.xxl),
      child: Column(
        children: [
          Container(
            width: 88,
            height: 88,
            alignment: Alignment.center,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              color: AppColors.primarySoft,
            ),
            child: const Icon(Icons.event_available_outlined,
                size: 40, color: AppColors.primary),
          ),
          const SizedBox(height: AppSpacing.lg),
          const AppText('No jobs scheduled', variant: AppTextVariant.h3),
          const SizedBox(height: AppSpacing.sm),
          const AppText(
            'When your team has visits scheduled they will show up here. '
            'Pull down to refresh.',
            variant: AppTextVariant.body,
            color: AppTextColor.muted,
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}
