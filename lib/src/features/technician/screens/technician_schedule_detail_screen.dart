// lib/src/features/technician/screens/technician_schedule_detail_screen.dart —
// one scheduled CRM job in full, with the single write the schedule exposes:
// "mark done" (PATCH /technician/schedule/:taskId/complete).
//
// The job is read from the loaded schedule by its taskId (the list is the single
// source of truth), so completing a job — which invalidates the schedule — makes
// this screen re-render as done without a second fetch. Everything but the mark-
// done action is display-only. In-flight / success / error are surfaced here
// (button spinner + SnackBar); a server rejection propagates as [ApiException].

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/format/date_time.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/theme/theme.dart';
import '../../../core/widgets/widgets.dart';
import '../../../models/money.dart';
import '../data/completion_media.dart';
import '../data/completion_media_api.dart';
import '../data/team_schedule_job.dart';
import '../data/technician_api.dart';
import '../data/video_support.dart';
import '../jobs_providers.dart';
import '../widgets/completion_media_pickers.dart';
import '../widgets/schedule_status_chip.dart';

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
    // Collect the completion details (remarks, client nature, payment method)
    // before marking done — these are sent to the CRM for the salesperson.
    final jobs = ref.read(technicianScheduleProvider).asData?.value;
    final job = jobs == null ? null : _find(jobs, widget.taskId);
    final completion = await showDialog<JobCompletion>(
      context: context,
      builder: (_) => _CompleteJobDialog(
        taskId: widget.taskId,
        initialClientNature: job?.clientNature,
      ),
    );
    // Dialog dismissed / cancelled → nothing to do.
    if (completion == null || !mounted) return;

    setState(() => _submitting = true);
    try {
      await ref
          .read(jobActionsProvider)
          .completeScheduled(widget.taskId, completion);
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

/// The "complete job" form shown when the technician taps Mark done. Collects
/// free-text remarks + client nature, the (required) payment-collection method, and
/// optional before/after media (images + videos). Each media item uploads straight
/// to Storage (under this job's [taskId]) as soon as it is picked; completion is
/// blocked until every pick has finished. Pops a [JobCompletion] — carrying the
/// uploaded media entries — on submit (null when cancelled).
class _CompleteJobDialog extends ConsumerStatefulWidget {
  const _CompleteJobDialog({required this.taskId, this.initialClientNature});

  /// The CRM task id the media uploads + the complete call are addressed to.
  final String taskId;

  /// Pre-fills the client-nature field from the job's existing value, if any.
  final String? initialClientNature;

  @override
  ConsumerState<_CompleteJobDialog> createState() => _CompleteJobDialogState();
}

class _CompleteJobDialogState extends ConsumerState<_CompleteJobDialog> {
  final ImagePicker _picker = ImagePicker();
  late final TextEditingController _remarks;
  late final TextEditingController _clientNature;
  PaymentCollection? _payment;
  bool _showPaymentError = false;
  String? _mediaError;

  final List<CompletionMedia> _before = [];
  final List<CompletionMedia> _after = [];

  // At most 10 items (photos + videos combined) per kind.
  static const int _maxPerKind = 10;

  @override
  void initState() {
    super.initState();
    _remarks = TextEditingController();
    _clientNature =
        TextEditingController(text: widget.initialClientNature ?? '');
  }

  @override
  void dispose() {
    _remarks.dispose();
    _clientNature.dispose();
    super.dispose();
  }

  List<CompletionMedia> _listFor(MediaSlot slot) =>
      slot == MediaSlot.before ? _before : _after;

  // ── Picking ────────────────────────────────────────────────────────────────

  Future<void> _pickPhotos(MediaSlot slot) async {
    final list = _listFor(slot);
    final remaining = _maxPerKind - list.length;
    if (remaining <= 0) {
      _toast('You can attach up to $_maxPerKind ${slot.label} items.');
      return;
    }
    final picked = await _picker.pickMultiImage(imageQuality: 70, maxWidth: 1600);
    if (picked.isEmpty) return;

    for (final x in picked.take(remaining)) {
      final bytes = await x.readAsBytes();
      final contentType = _imageContentType(x);
      final item = CompletionImage(
        bytes: bytes,
        filename: x.name,
        contentType: contentType,
        ext: _imageExt(x.name, contentType),
      );
      list.add(item);
      _upload(slot, item); // fire-and-forget; updates state as it goes
    }
    if (picked.length > remaining) {
      _toast('Only $_maxPerKind ${slot.label} items allowed; extras were skipped.');
    }
    if (mounted) setState(() {});
  }

  Future<void> _pickVideo(MediaSlot slot) async {
    if (kIsWeb) return; // The Add Video action is hidden on web; guard anyway.
    final list = _listFor(slot);
    if (list.length >= _maxPerKind) {
      _toast('You can attach up to $_maxPerKind ${slot.label} items.');
      return;
    }

    final XFile? picked = await _picker.pickVideo(
      source: ImageSource.gallery,
      maxDuration: const Duration(seconds: kMaxVideoDurationSeconds),
    );
    if (picked == null) return;

    // Validate type / size / duration — skip (don't crash) on any violation.
    final ext = fileExtension(picked.name);
    final contentType = kAllowedVideoTypes[ext];
    if (contentType == null) {
      _toast('Only MP4, MOV or WebM videos are allowed.');
      return;
    }
    final size = await picked.length();
    if (size > kMaxVideoBytes) {
      _toast('That video is over 100 MB and was skipped.');
      return;
    }
    final duration = await probeVideoDuration(picked.path);
    if (duration == null) {
      _toast("Couldn't read that video. Please try another.");
      return;
    }
    if (duration.inSeconds > kMaxVideoDurationSeconds) {
      _toast('Videos must be ${kMaxVideoDurationSeconds}s or shorter; that one was skipped.');
      return;
    }

    final thumb = await generateVideoThumbnail(picked.path);
    final video = CompletionVideo(
      file: picked,
      thumbnailBytes: thumb,
      durationSeconds: duration.inSeconds,
      sizeBytes: size,
      contentType: contentType,
      ext: ext,
    );
    if (!mounted) return;
    setState(() => list.add(video));
    _upload(slot, video);
  }

  /// Upload one item straight to Storage, tracking progress + state on it so the
  /// grid can show a ring and offer retry. Never throws (failures land as a `failed`
  /// state, not a stuck spinner).
  Future<void> _upload(MediaSlot slot, CompletionMedia item) async {
    setState(() {
      item.state = MediaUploadState.uploading;
      item.progress = 0;
      _mediaError = null;
    });
    try {
      final entry = await ref.read(completionMediaApiProvider).upload(
            taskId: widget.taskId,
            phase: slot.label,
            item: item,
            onProgress: (sent, total) {
              if (total > 0 && mounted) {
                setState(() => item.progress = sent / total);
              }
            },
          );
      if (!mounted) return;
      setState(() {
        item.key = entry.key;
        item.thumbnailKey = entry.thumbnailKey;
        item.progress = 1;
        item.state = MediaUploadState.done;
      });
    } catch (_) {
      if (mounted) setState(() => item.state = MediaUploadState.failed);
    }
  }

  Future<void> _play(CompletionVideo v) async {
    if (kIsWeb) return;
    await playVideoDialog(context, v.file.path);
  }

  void _remove(MediaSlot slot, int index) {
    setState(() => _listFor(slot).removeAt(index));
  }

  void _submit() {
    final payment = _payment;
    final all = [..._before, ..._after];

    if (payment == null) {
      setState(() => _showPaymentError = true);
      return;
    }
    // Media must have finished uploading before we can reference the keys.
    if (all.any((m) => m.state == MediaUploadState.uploading)) {
      setState(() => _mediaError = 'Please wait for media to finish uploading.');
      return;
    }
    if (all.any((m) => m.state == MediaUploadState.failed)) {
      setState(() => _mediaError =
          'Some media didn’t upload. Retry or remove it before completing.');
      return;
    }

    Navigator.of(context).pop(
      JobCompletion(
        remarks: _remarks.text.trim(),
        clientNature: _clientNature.text.trim(),
        paymentCollection: payment,
        beforePhotos: [for (final m in _before) m.toEntry()],
        afterPhotos: [for (final m in _after) m.toEntry()],
      ),
    );
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  static String _imageContentType(XFile x) {
    final mime = x.mimeType;
    if (mime != null && mime.startsWith('image/')) return mime;
    final name = x.name.toLowerCase();
    if (name.endsWith('.png')) return 'image/png';
    if (name.endsWith('.webp')) return 'image/webp';
    if (name.endsWith('.heic')) return 'image/heic';
    if (name.endsWith('.heif')) return 'image/heif';
    return 'image/jpeg';
  }

  static String _imageExt(String name, String contentType) {
    final ext = fileExtension(name);
    if (ext.isNotEmpty) return ext;
    return switch (contentType) {
      'image/png' => 'png',
      'image/webp' => 'webp',
      'image/heic' => 'heic',
      'image/heif' => 'heif',
      _ => 'jpg',
    };
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppColors.surface,
      title: const AppText('Complete job', variant: AppTextVariant.h3),
      content: SizedBox(
        width: 400,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AppTextField(
                label: 'Remarks',
                controller: _remarks,
                hintText: 'Anything to note for the office',
                textCapitalization: TextCapitalization.sentences,
              ),
              const SizedBox(height: AppSpacing.lg),
              AppTextField(
                label: 'Client nature',
                controller: _clientNature,
                hintText: 'e.g. Residential',
                textCapitalization: TextCapitalization.sentences,
              ),
              const SizedBox(height: AppSpacing.lg),
              const AppText('Payment collection',
                  variant: AppTextVariant.caption),
              const SizedBox(height: AppSpacing.xs),
              _PaymentPicker(
                value: _payment,
                hasError: _showPaymentError,
                onChanged: (v) => setState(() {
                  _payment = v;
                  _showPaymentError = false;
                }),
              ),
              if (_showPaymentError) ...[
                const SizedBox(height: AppSpacing.xs),
                const AppText('Choose how payment was collected.',
                    variant: AppTextVariant.caption,
                    color: AppTextColor.danger),
              ],
              const SizedBox(height: AppSpacing.lg),
              CompletionMediaPicker(
                slot: MediaSlot.before,
                media: _before,
                onAddPhoto: () => _pickPhotos(MediaSlot.before),
                onAddVideo: () => _pickVideo(MediaSlot.before),
                onRemove: (i) => _remove(MediaSlot.before, i),
                onRetry: (m) => _upload(MediaSlot.before, m),
                onPlay: _play,
              ),
              const SizedBox(height: AppSpacing.md),
              CompletionMediaPicker(
                slot: MediaSlot.after,
                media: _after,
                onAddPhoto: () => _pickPhotos(MediaSlot.after),
                onAddVideo: () => _pickVideo(MediaSlot.after),
                onRemove: (i) => _remove(MediaSlot.after, i),
                onRetry: (m) => _upload(MediaSlot.after, m),
                onPlay: _play,
              ),
              if (_mediaError != null) ...[
                const SizedBox(height: AppSpacing.xs),
                AppText(_mediaError!,
                    variant: AppTextVariant.caption,
                    color: AppTextColor.danger),
              ],
            ],
          ),
        ),
      ),
      actions: [
        AppButton(
          label: 'Cancel',
          variant: AppButtonVariant.ghost,
          onPressed: () => Navigator.of(context).pop(),
        ),
        AppButton(label: 'Complete', onPressed: _submit),
      ],
    );
  }
}

/// A bordered dropdown for the payment-collection method, styled to match
/// [AppTextField].
class _PaymentPicker extends StatelessWidget {
  const _PaymentPicker({
    required this.value,
    required this.hasError,
    required this.onChanged,
  });

  final PaymentCollection? value;
  final bool hasError;
  final ValueChanged<PaymentCollection?> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(
          color: hasError ? AppColors.danger : AppColors.border,
        ),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<PaymentCollection>(
          isExpanded: true,
          value: value,
          hint: Text('Select method',
              style:
                  AppTextStyles.body.copyWith(color: AppColors.textSubtle)),
          style: AppTextStyles.body,
          items: [
            for (final method in PaymentCollection.values)
              DropdownMenuItem(value: method, child: Text(method.label)),
          ],
          onChanged: onChanged,
        ),
      ),
    );
  }
}

/// The job's full CRM detail, laid out block-by-block in grouped cards —
/// mirroring the salesperson's CRM view: Job # & status · Customer · Service &
/// add-ons · Schedule & team · Security pass · Payment · Remarks. The
/// "Complete" action lives in the pinned bar below this list.
class _JobDetail extends StatelessWidget {
  const _JobDetail({required this.job});

  final TeamScheduleJob job;

  @override
  Widget build(BuildContext context) {
    final hasStart = job.scheduledAt != null && job.scheduledAt!.isNotEmpty;
    final dateLine =
        hasStart ? formatFullDate(toLocalIsoDate(job.scheduledAt!)) : null;
    final startTime = hasStart ? formatTime(job.scheduledAt!) : null;
    final close = job.closeTime;
    final closeText =
        close == null ? null : '${_hhmm(close)} (incl. 30 min travel)';
    final members = job.assignedMembers.isNotEmpty
        ? job.assignedMembers.join(', ')
        : null;

    return ListView(
      padding: const EdgeInsets.all(AppSpacing.lg),
      children: [
        // ── Job # & status ──
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
                child: AppText(job.serviceLabel, variant: AppTextVariant.h2)),
            if (job.status != null || job.scheduleStatus != null) ...[
              const SizedBox(width: AppSpacing.sm),
              ScheduleStatusChip(
                status: job.status,
                scheduleStatus: job.scheduleStatus,
              ),
            ],
          ],
        ),
        if (job.jobNo != null) ...[
          const SizedBox(height: AppSpacing.xs),
          AppText('Job ${job.jobNo}',
              variant: AppTextVariant.caption, color: AppTextColor.muted),
        ],
        const SizedBox(height: AppSpacing.lg),

        // ── Customer ──
        _Card(
          title: 'Customer',
          children: [
            AppText(job.customerName ?? '—', variant: AppTextVariant.bodyStrong),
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

        // ── Service & add-ons ──
        _Card(
          title: 'Service & add-ons',
          children: [
            AppText(job.serviceLabel, variant: AppTextVariant.bodyStrong),
            if (job.hasAcDetails) ...[
              const SizedBox(height: AppSpacing.sm),
              if (job.acService != null)
                _LineRow(label: 'AC service', trailing: job.acService),
              if (job.acPropertyType != null)
                _LineRow(label: 'Property type', trailing: job.acPropertyType),
              if (job.acUnits != null)
                _LineRow(label: 'Units', trailing: '${job.acUnits}'),
            ],
            if (job.addons.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.md),
              const AppText('Add-ons',
                  variant: AppTextVariant.caption, color: AppTextColor.muted),
              const SizedBox(height: AppSpacing.xs),
              for (final a in job.addons) _LineRow(label: a),
            ],
            if (job.propertyType != null)
              _LineRow(label: 'Property type', trailing: job.propertyType),
            if (job.clientNature != null)
              _LineRow(label: 'Client nature', trailing: job.clientNature),
            if (job.additionalServices != null) ...[
              const SizedBox(height: AppSpacing.md),
              const AppText('Additional services',
                  variant: AppTextVariant.caption, color: AppTextColor.muted),
              const SizedBox(height: AppSpacing.xs),
              AppText(job.additionalServices!),
            ],
          ],
        ),

        // ── Schedule & team ──
        _Card(
          title: 'Schedule & team',
          children: [
            AppText(dateLine ?? 'Not scheduled',
                variant: AppTextVariant.bodyStrong),
            const SizedBox(height: AppSpacing.xs),
            if (startTime != null)
              _LineRow(label: 'Start time', trailing: startTime),
            _LineRow(label: 'Job duration', trailing: job.duration ?? '—'),
            if (closeText != null)
              _LineRow(label: 'Close time', trailing: closeText),
            const SizedBox(height: AppSpacing.md),
            const AppText('Location',
                variant: AppTextVariant.caption, color: AppTextColor.muted),
            const SizedBox(height: AppSpacing.xs),
            AppText(
              (job.location?.isNotEmpty ?? false)
                  ? job.location!
                  : 'No location',
            ),
            const SizedBox(height: AppSpacing.md),
            const AppText('Team',
                variant: AppTextVariant.caption, color: AppTextColor.muted),
            const SizedBox(height: AppSpacing.xs),
            AppText(job.teamName ?? 'Unassigned team'),
            if (members != null) ...[
              const SizedBox(height: AppSpacing.xs),
              AppText(members, color: AppTextColor.muted),
            ],
          ],
        ),

        // ── Security pass ──
        if (job.hasSecurityPass) _SecurityPassSection(job: job),

        // ── Payment ──
        if (_hasPayment)
          _Card(
            title: 'Payment',
            children: [
              if (_total != null)
                _LineRow(
                    label: 'Total', trailing: _total!.format(), strong: true),
              if (job.advanceReceived != null)
                _LineRow(
                    label: 'Advance received',
                    trailing: job.advanceReceived!.format()),
              if (job.paymentStatus != null)
                _LineRow(label: 'Status', trailing: job.paymentStatus),
              if (job.paymentMethod != null)
                _LineRow(label: 'Method', trailing: job.paymentMethod),
              if (job.invoiceItems.isNotEmpty) ...[
                const Divider(height: AppSpacing.lg),
                for (final item in job.invoiceItems)
                  _LineRow(
                    label: item.quantity != null && item.quantity! > 1
                        ? '${item.label} ×${item.quantity}'
                        : item.label,
                    trailing: item.amount?.format(),
                  ),
              ],
            ],
          )
        else if (job.invoiceItems.isNotEmpty)
          _Card(
            title: 'Invoice items',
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

        // ── Remarks ──
        if (job.notes != null)
          _Card(title: 'Remarks', children: [AppText(job.notes!)]),
      ],
    );
  }

  /// The headline payment figure — the explicit `totalPayment` when the CRM sends
  /// it, otherwise the legacy single payment amount.
  Money? get _total => job.totalPayment ?? job.paymentAmount;

  bool get _hasPayment =>
      _total != null ||
      job.advanceReceived != null ||
      job.paymentStatus != null ||
      job.paymentMethod != null;
}

/// A local 24-hour "HH:MM" clock label for the derived close time.
String _hhmm(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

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

/// The job's security/access pass. Always shows the CRM flag text (e.g. "Yes");
/// when the job has a pass it also fetches [securityPassProvider] for this task
/// and shows the uploaded image (tap → full view) and a "View PDF" button.
/// Loading, failure and an absent document are all handled gracefully.
class _SecurityPassSection extends ConsumerWidget {
  const _SecurityPassSection({required this.job});

  final TeamScheduleJob job;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final taskId = job.taskId;
    return _Card(
      title: 'Security pass',
      children: [
        if (job.securityPass != null) AppText(job.securityPass!),
        // Without a taskId we can't fetch the document; the flag above stands.
        if (taskId != null) ...[
          const SizedBox(height: AppSpacing.sm),
          ref.watch(securityPassProvider(taskId)).when(
                skipLoadingOnReload: true,
                loading: () => const _PassLoading(),
                error: (_, _) => const AppText(
                  "Couldn't load the security pass.",
                  color: AppTextColor.muted,
                ),
                data: (pass) => _PassMedia(pass: pass),
              ),
        ],
      ],
    );
  }
}

/// A compact spinner while the pass document is being fetched.
class _PassLoading extends StatelessWidget {
  const _PassLoading();

  @override
  Widget build(BuildContext context) {
    return const Row(
      children: [
        SizedBox(
          width: 16,
          height: 16,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
        SizedBox(width: AppSpacing.sm),
        AppText('Loading pass…', color: AppTextColor.muted),
      ],
    );
  }
}

/// The fetched pass document: a tappable image thumbnail and/or a "View PDF"
/// button. Either may be absent; when both are, a neutral note is shown.
class _PassMedia extends StatelessWidget {
  const _PassMedia({required this.pass});

  final SecurityPass pass;

  @override
  Widget build(BuildContext context) {
    if (pass.isEmpty) {
      return const AppText('No pass document attached.',
          color: AppTextColor.muted);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (pass.hasImage) ...[
          _PassImageThumb(url: pass.imageUrl!),
          if (pass.hasPdf) const SizedBox(height: AppSpacing.sm),
        ],
        if (pass.hasPdf)
          AppButton(
            label: 'View PDF',
            variant: AppButtonVariant.outline,
            size: AppButtonSize.sm,
            onPressed: () => _openPdf(context, pass.pdfUrl!),
          ),
      ],
    );
  }

  /// Open the PDF in the device's browser / PDF viewer. A failure (no handler,
  /// bad URL) surfaces as a SnackBar rather than throwing.
  Future<void> _openPdf(BuildContext context, String url) async {
    var ok = false;
    final uri = Uri.tryParse(url);
    if (uri != null) {
      try {
        ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
      } catch (_) {
        ok = false;
      }
    }
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('Could not open the PDF.')));
    }
  }
}

/// A bordered image thumbnail of the pass; tap to open the full-screen viewer.
class _PassImageThumb extends StatelessWidget {
  const _PassImageThumb({required this.url});

  final String url;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => showDialog<void>(
        context: context,
        barrierColor: Colors.black87,
        builder: (_) => _PassImageFullView(url: url),
      ),
      borderRadius: BorderRadius.circular(AppRadii.md),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppRadii.md),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 260, maxHeight: 180),
          child: Image.network(
            url,
            fit: BoxFit.cover,
            loadingBuilder: (context, child, progress) => progress == null
                ? child
                : const SizedBox(
                    width: 120,
                    height: 120,
                    child: Center(
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
            errorBuilder: (_, _, _) => Container(
              width: 120,
              height: 120,
              color: AppColors.surfaceAlt,
              alignment: Alignment.center,
              child: const Icon(Icons.broken_image_outlined,
                  color: AppColors.textSubtle),
            ),
          ),
        ),
      ),
    );
  }
}

/// A pinch-to-zoom full-screen view of the pass image, over a dark barrier.
class _PassImageFullView extends StatelessWidget {
  const _PassImageFullView({required this.url});

  final String url;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(AppSpacing.lg),
      child: Stack(
        children: [
          InteractiveViewer(
            minScale: 0.5,
            maxScale: 4,
            child: Center(
              child: Image.network(
                url,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => const Text(
                  "Couldn't load the image.",
                  style: TextStyle(color: Colors.white),
                ),
              ),
            ),
          ),
          Positioned(
            top: 0,
            right: 0,
            child: IconButton(
              icon: const Icon(Icons.close, color: Colors.white),
              onPressed: () => Navigator.of(context).pop(),
            ),
          ),
        ],
      ),
    );
  }
}

/// One grouped block of the job detail, rendered as a titled card — mirroring
/// the CRM's grouped sections.
class _Card extends StatelessWidget {
  const _Card({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AppText(title, variant: AppTextVariant.subheading),
            const SizedBox(height: AppSpacing.sm),
            ...children,
          ],
        ),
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
