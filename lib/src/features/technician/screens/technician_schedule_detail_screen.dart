// lib/src/features/technician/screens/technician_schedule_detail_screen.dart —
// one scheduled CRM job in full, with the single write the schedule exposes:
// "mark done" (PATCH /technician/schedule/:taskId/complete).
//
// The job is read from the loaded schedule by its taskId (the list is the single
// source of truth), so completing a job — which invalidates the schedule — makes
// this screen re-render as done without a second fetch. Everything but the mark-
// done action is display-only. In-flight / success / error are surfaced here
// (button spinner + SnackBar); a server rejection propagates as [ApiException].

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/format/date_time.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/theme/theme.dart';
import '../../../core/widgets/widgets.dart';
import '../data/team_schedule_job.dart';
import '../jobs_providers.dart';

class TechnicianScheduleDetailScreen extends ConsumerStatefulWidget {
  const TechnicianScheduleDetailScreen({super.key, required this.taskId});

  final String taskId;

  @override
  ConsumerState<TechnicianScheduleDetailScreen> createState() =>
      _TechnicianScheduleDetailScreenState();
}

class _TechnicianScheduleDetailScreenState
    extends ConsumerState<TechnicianScheduleDetailScreen> {
  bool _submitting = false;

  Future<void> _markDone() async {
    setState(() => _submitting = true);
    try {
      await ref.read(jobActionsProvider).completeScheduled(widget.taskId);
      _toast('Job marked done.');
    } on ApiException catch (e) {
      _toast(e.message);
    } catch (_) {
      _toast('Could not mark the job done. Please try again.');
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final schedule = ref.watch(technicianScheduleProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            BrandMark(height: 28),
            SizedBox(width: AppSpacing.sm),
            AppText('Job detail', variant: AppTextVariant.caption),
          ],
        ),
      ),
      body: SafeArea(
        child: schedule.when(
          skipLoadingOnReload: true,
          loading: () => const LoadingState(),
          error: (_, _) => ErrorState(
            onRetry: () => ref.invalidate(technicianScheduleProvider),
          ),
          data: (jobs) {
            final job = _find(jobs, widget.taskId);
            if (job == null) return const _NotFound();
            return Column(
              children: [
                Expanded(child: _JobDetail(job: job)),
                _MarkDoneBar(
                  done: job.isDone,
                  submitting: _submitting,
                  onMarkDone: _markDone,
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  static TeamScheduleJob? _find(List<TeamScheduleJob> jobs, String taskId) {
    for (final job in jobs) {
      if (job.taskId == taskId) return job;
    }
    return null;
  }
}

/// The pinned "mark done" action. Disabled + relabelled once the job is done.
class _MarkDoneBar extends StatelessWidget {
  const _MarkDoneBar({
    required this.done,
    required this.submitting,
    required this.onMarkDone,
  });

  final bool done;
  final bool submitting;
  final VoidCallback onMarkDone;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: const BoxDecoration(
        color: AppColors.surface,
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      child: AppButton(
        label: done ? 'Completed' : 'Mark done',
        size: AppButtonSize.lg,
        fullWidth: true,
        loading: submitting,
        onPressed: done ? null : onMarkDone,
      ),
    );
  }
}

class _JobDetail extends StatelessWidget {
  const _JobDetail({required this.job});

  final TeamScheduleJob job;

  @override
  Widget build(BuildContext context) {
    final when = (job.scheduledAt != null && job.scheduledAt!.isNotEmpty)
        ? '${formatFullDate(toLocalIsoDate(job.scheduledAt!))}\n'
            '${formatTime(job.scheduledAt!)}'
        : 'Not scheduled';
    final members = job.assignedMembers.isNotEmpty
        ? job.assignedMembers.join(', ')
        : null;

    return ListView(
      padding: const EdgeInsets.all(AppSpacing.lg),
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
                child: AppText(job.serviceLabel, variant: AppTextVariant.h2)),
            if (job.status != null) ...[
              const SizedBox(width: AppSpacing.sm),
              _StatusChip(status: job.status!),
            ],
          ],
        ),
        const SizedBox(height: AppSpacing.lg),

        _Section(title: 'When', child: AppText(when)),
        _Section(
          title: 'Where',
          child: AppText(
            (job.location?.isNotEmpty ?? false) ? job.location! : 'No location',
          ),
        ),
        _Section(
          title: 'Customer',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AppText(job.customerName ?? '—'),
              if (job.customerPhone != null) ...[
                const SizedBox(height: AppSpacing.xs),
                AppText(job.customerPhone!, color: AppTextColor.muted),
              ],
              if (job.customerEmail != null) ...[
                const SizedBox(height: AppSpacing.xs),
                AppText(job.customerEmail!, color: AppTextColor.muted),
              ],
            ],
          ),
        ),
        _Section(
          title: 'Service',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AppText(job.serviceLabel),
              if (job.addons.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.xs),
                for (final a in job.addons)
                  _LineRow(label: a, trailing: null),
              ],
            ],
          ),
        ),
        _Section(
          title: 'Team',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AppText(job.teamName ?? 'Unassigned team'),
              if (members != null) ...[
                const SizedBox(height: AppSpacing.xs),
                AppText(members, color: AppTextColor.muted),
              ],
            ],
          ),
        ),
        if (_hasPayment)
          _Section(
            title: 'Payment',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (job.paymentAmount != null)
                  _LineRow(
                      label: 'Amount',
                      trailing: job.paymentAmount!.format(),
                      strong: true),
                if (job.paymentStatus != null)
                  _LineRow(label: 'Status', trailing: job.paymentStatus),
                if (job.paymentMethod != null)
                  _LineRow(label: 'Method', trailing: job.paymentMethod),
              ],
            ),
          ),
        if (job.invoiceItems.isNotEmpty)
          _Section(
            title: 'Invoice items',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final item in job.invoiceItems)
                  _LineRow(
                    label: item.quantity != null && item.quantity! > 1
                        ? '${item.label} ×${item.quantity}'
                        : item.label,
                    trailing: item.amount?.format(),
                  ),
              ],
            ),
          ),
        if (job.notes != null)
          _Section(title: 'Notes', child: AppText(job.notes!)),
        _Section(
          title: 'Status',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _LineRow(label: 'Job', trailing: job.status ?? '—'),
              if (job.scheduleStatus != null)
                _LineRow(label: 'Schedule', trailing: job.scheduleStatus),
            ],
          ),
        ),
      ],
    );
  }

  bool get _hasPayment =>
      job.paymentAmount != null ||
      job.paymentStatus != null ||
      job.paymentMethod != null;
}

/// Shown when the task is no longer in the loaded schedule window.
class _NotFound extends StatelessWidget {
  const _NotFound();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Padding(
        padding: EdgeInsets.all(AppSpacing.xl),
        child: AppText(
          'This job is no longer on the schedule.',
          color: AppTextColor.muted,
          textAlign: TextAlign.center,
        ),
      ),
    );
  }
}

/// A neutral status badge for the CRM's raw status string.
class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.status});

  final String status;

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

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppText(title.toUpperCase(),
              variant: AppTextVariant.caption, color: AppTextColor.muted),
          const SizedBox(height: AppSpacing.xs),
          child,
        ],
      ),
    );
  }
}

class _LineRow extends StatelessWidget {
  const _LineRow({required this.label, this.trailing, this.strong = false});

  final String label;
  final String? trailing;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final variant = strong ? AppTextVariant.bodyStrong : AppTextVariant.body;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs / 2),
      child: Row(
        children: [
          Expanded(child: AppText(label, variant: variant)),
          if (trailing != null) AppText(trailing!, variant: variant),
        ],
      ),
    );
  }
}
