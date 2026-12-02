// lib/src/features/field_portal/screens/field_job_portal_screen.dart — the Field
// Job Portal FORM + submit + success confirmation.
//
// TEMPORARY FEATURE (see FIELD_PORTAL_REMOVAL.md). Self-contained under
// lib/src/features/field_portal/. It READS the technician session (pre-fill the
// name) and reuses the shared design-system widgets + the proven image_picker /
// PhotoUpload approach — pointed at the `field-jobs` function + field-job-photos
// bucket. It modifies nothing in the technician-jobs code.
//
// Fields: Month · Team · Job Number · Generated Job Number (read-only, live) ·
// Technician Name (pre-filled) · Before/After MEDIA — photos AND videos (multi-pick,
// optional). Photos ride the submit multipart as before; videos upload straight to
// Storage as soon as they are picked (direct-to-Storage, with progress + retry) and
// are referenced by key on submit. Submit creates the field job + attaches the media
// in one request; on success the screen swaps to a confirmation showing the number.
//
// NATIVE-ONLY video: the "Add Video" action, thumbnailing, duration probing and
// in-app playback are guarded behind kIsWeb so the web build still compiles.

import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/theme.dart';
import '../../../core/util/ids.dart';
import '../../../core/widgets/widgets.dart';
import '../../auth/widgets/form_error_banner.dart';
import '../../technician/data/technician_api.dart' show PhotoUpload;
import '../../technician/technician_session.dart';
import '../data/field_job_api.dart';
import '../field_job_form.dart';
import '../field_media.dart';
import '../video_support.dart';

class FieldJobPortalScreen extends ConsumerStatefulWidget {
  const FieldJobPortalScreen({super.key});

  @override
  ConsumerState<FieldJobPortalScreen> createState() =>
      _FieldJobPortalScreenState();
}

class _FieldJobPortalScreenState extends ConsumerState<FieldJobPortalScreen> {
  final ImagePicker _picker = ImagePicker();
  final _technicianName = TextEditingController();
  final _sequence = TextEditingController();

  /// The draft id for this submission — a real UUID the server keys video object
  /// paths on and inserts as the row id. Regenerated for each new submission.
  String _draftId = uuidV4();

  FieldMonth? _month;
  FieldTeam? _team;
  final List<FieldMedia> _before = [];
  final List<FieldMedia> _after = [];

  bool _submitting = false;
  String? _formError;
  String? _monthError;
  String? _teamError;
  String? _sequenceError;
  String? _nameError;

  /// Non-null once a submit has succeeded — the screen then shows the confirmation.
  SubmittedFieldJob? _result;

  // At most 10 items (photos + videos combined) per kind (the function also
  // enforces this).
  static const int _maxPerKind = 10;

  @override
  void initState() {
    super.initState();
    final tech = ref.read(technicianSessionProvider).technician;
    _technicianName.text = tech?.name ?? '';
  }

  @override
  void dispose() {
    _technicianName.dispose();
    _sequence.dispose();
    super.dispose();
  }

  int? get _sequenceValue {
    final n = int.tryParse(_sequence.text.trim());
    return (n != null && n > 0) ? n : null;
  }

  String get _generatedNumber => buildGeneratedJobNumber(
        month: _month,
        team: _team,
        sequence: _sequenceValue,
      );

  List<FieldMedia> _listFor(PhotoKindSlot slot) =>
      slot == PhotoKindSlot.before ? _before : _after;

  // ── Picking: images (unchanged path) ──────────────────────────────────────

  Future<void> _pickPhotos(PhotoKindSlot slot) async {
    final list = _listFor(slot);
    final remaining = _maxPerKind - list.length;
    if (remaining <= 0) {
      _toast('You can attach up to $_maxPerKind ${slot.label} items.');
      return;
    }
    final picked = await _picker.pickMultiImage(imageQuality: 70, maxWidth: 1600);
    if (picked.isEmpty) return;

    final toAdd = picked.take(remaining);
    for (final x in toAdd) {
      final bytes = await x.readAsBytes();
      list.add(FieldImage(PhotoUpload(
        bytes: bytes,
        filename: x.name,
        contentType: _contentTypeFor(x),
      )));
    }
    if (picked.length > remaining) {
      _toast('Only $_maxPerKind ${slot.label} items allowed; extras were skipped.');
    }
    if (mounted) setState(() {});
  }

  // ── Picking: videos (native only) ─────────────────────────────────────────

  Future<void> _pickVideo(PhotoKindSlot slot) async {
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
    final video = FieldVideo(
      file: picked,
      thumbnailBytes: thumb,
      durationSeconds: duration.inSeconds,
      sizeBytes: size,
      contentType: contentType,
      ext: ext,
    );
    if (!mounted) return;
    setState(() => list.add(video));
    _uploadVideo(slot, video); // fire-and-forget; updates state as it goes
  }

  /// Upload one video straight to Storage, tracking progress + state on the item so
  /// the grid can show a ring and offer retry. Never throws (failures land as a
  /// `failed` state, not a stuck spinner).
  Future<void> _uploadVideo(PhotoKindSlot slot, FieldVideo v) async {
    setState(() {
      v.state = VideoUploadState.uploading;
      v.progress = 0;
    });
    try {
      final meta = await ref.read(fieldJobApiProvider).uploadVideo(
            jobId: _draftId,
            phase: slot.label,
            video: v,
            onProgress: (sent, total) {
              if (total > 0 && mounted) {
                setState(() => v.progress = sent / total);
              }
            },
          );
      if (!mounted) return;
      setState(() {
        v.key = meta.key;
        v.thumbnailKey = meta.thumbnailKey;
        v.progress = 1;
        v.state = VideoUploadState.done;
      });
    } catch (_) {
      if (mounted) setState(() => v.state = VideoUploadState.failed);
    }
  }

  Future<void> _playVideo(FieldVideo v) async {
    if (kIsWeb) return;
    await playVideoDialog(context, v.file.path);
  }

  void _removeMedia(PhotoKindSlot slot, int index) {
    setState(() => _listFor(slot).removeAt(index));
  }

  Future<void> _submit() async {
    final month = _month;
    final team = _team;
    final sequence = _sequenceValue;
    final name = _technicianName.text.trim();

    setState(() {
      _monthError = month == null ? 'Select a month.' : null;
      _teamError = team == null ? 'Select a team.' : null;
      _sequenceError = sequence == null ? 'Enter a job number (1 or more).' : null;
      _nameError = name.isEmpty ? 'Technician name is required.' : null;
      _formError = null;
    });
    if (month == null || team == null || sequence == null || name.isEmpty) return;

    // Videos must have finished uploading before we can reference their keys.
    final videos = [..._before, ..._after].whereType<FieldVideo>();
    if (videos.any((v) => v.state == VideoUploadState.uploading)) {
      setState(() => _formError = 'Please wait for videos to finish uploading.');
      return;
    }
    if (videos.any((v) => !v.isUploaded)) {
      setState(() => _formError =
          'Some videos didn’t upload. Retry or remove them before submitting.');
      return;
    }

    setState(() => _submitting = true);
    try {
      final result = await ref.read(fieldJobApiProvider).submit(
            id: _draftId,
            month: month,
            team: team,
            sequence: sequence,
            technicianName: name,
            before: _imagesOf(_before),
            after: _imagesOf(_after),
            beforeVideos: _videoMetasOf(_before),
            afterVideos: _videoMetasOf(_after),
          );
      if (mounted) setState(() => _result = result);
    } on ApiException catch (e) {
      if (mounted) setState(() => _formError = e.message);
    } catch (_) {
      if (mounted) {
        setState(() => _formError = 'Something went wrong. Please try again.');
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  List<PhotoUpload> _imagesOf(List<FieldMedia> list) =>
      [for (final m in list) if (m is FieldImage) m.photo];

  List<VideoMeta> _videoMetasOf(List<FieldMedia> list) =>
      [for (final m in list) if (m is FieldVideo && m.isUploaded) m.toMeta()];

  /// Reset for another submission (keeps the pre-filled technician name).
  void _reset() {
    setState(() {
      _draftId = uuidV4();
      _month = null;
      _team = null;
      _sequence.clear();
      _before.clear();
      _after.clear();
      _formError = null;
      _monthError = _teamError = _sequenceError = _nameError = null;
      _result = null;
    });
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  static String _contentTypeFor(XFile x) {
    final mime = x.mimeType;
    if (mime != null && mime.startsWith('image/')) return mime;
    final name = x.name.toLowerCase();
    if (name.endsWith('.png')) return 'image/png';
    if (name.endsWith('.webp')) return 'image/webp';
    if (name.endsWith('.heic')) return 'image/heic';
    if (name.endsWith('.heif')) return 'image/heif';
    return 'image/jpeg';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const AppText('Field Job Portal',
            variant: AppTextVariant.subheading),
      ),
      body: SafeArea(
        child: _result != null
            ? _SuccessView(result: _result!, onAnother: _reset)
            : _buildForm(),
      ),
    );
  }

  Widget _buildForm() {
    return ListView(
      padding: const EdgeInsets.all(AppSpacing.lg),
      children: [
        const AppText('New field job', variant: AppTextVariant.h2),
        const SizedBox(height: AppSpacing.xs),
        const AppText(
          'Fill in the job details. The job number is generated for you.',
          color: AppTextColor.muted,
        ),
        const SizedBox(height: AppSpacing.xl),

        if (_formError != null) ...[
          FormErrorBanner(message: _formError!),
          const SizedBox(height: AppSpacing.md),
        ],

        _Dropdown<FieldMonth>(
          label: 'Month',
          hint: 'Select month',
          value: _month,
          items: FieldMonth.values,
          labelOf: (m) => m.label,
          errorText: _monthError,
          onChanged: (m) => setState(() {
            _month = m;
            _monthError = null;
          }),
        ),
        const SizedBox(height: AppSpacing.md),

        _Dropdown<FieldTeam>(
          label: 'Team',
          hint: 'Select team',
          value: _team,
          items: FieldTeam.values,
          labelOf: (t) => t.label,
          errorText: _teamError,
          onChanged: (t) => setState(() {
            _team = t;
            _teamError = null;
          }),
        ),
        const SizedBox(height: AppSpacing.md),

        AppTextField(
          key: const Key('field_job_sequence'),
          label: 'Job Number',
          hintText: 'e.g. 5',
          controller: _sequence,
          keyboardType: TextInputType.number,
          textInputAction: TextInputAction.next,
          errorText: _sequenceError,
          onChanged: (_) => setState(() => _sequenceError = null),
        ),
        const SizedBox(height: AppSpacing.md),

        _GeneratedNumberField(value: _generatedNumber),
        const SizedBox(height: AppSpacing.md),

        AppTextField(
          key: const Key('field_job_name'),
          label: 'Technician Name',
          hintText: 'Your name',
          controller: _technicianName,
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.done,
          errorText: _nameError,
          onChanged: (_) {
            if (_nameError != null) setState(() => _nameError = null);
          },
        ),
        const SizedBox(height: AppSpacing.xl),

        _MediaPicker(
          slot: PhotoKindSlot.before,
          media: _before,
          onAddPhoto: () => _pickPhotos(PhotoKindSlot.before),
          onAddVideo: () => _pickVideo(PhotoKindSlot.before),
          onRemove: (i) => _removeMedia(PhotoKindSlot.before, i),
          onRetry: (v) => _uploadVideo(PhotoKindSlot.before, v),
          onPlay: _playVideo,
        ),
        const SizedBox(height: AppSpacing.lg),
        _MediaPicker(
          slot: PhotoKindSlot.after,
          media: _after,
          onAddPhoto: () => _pickPhotos(PhotoKindSlot.after),
          onAddVideo: () => _pickVideo(PhotoKindSlot.after),
          onRemove: (i) => _removeMedia(PhotoKindSlot.after, i),
          onRetry: (v) => _uploadVideo(PhotoKindSlot.after, v),
          onPlay: _playVideo,
        ),
        const SizedBox(height: AppSpacing.xl),

        AppButton(
          label: 'Submit field job',
          size: AppButtonSize.lg,
          fullWidth: true,
          loading: _submitting,
          onPressed: _submit,
        ),
      ],
    );
  }
}

/// Which media group a pick targets.
enum PhotoKindSlot {
  before,
  after;

  String get label => name; // 'before' | 'after'
  String get title => this == PhotoKindSlot.before ? 'Before' : 'After';
}

/// The success confirmation shown in place of the form after a submit.
class _SuccessView extends StatelessWidget {
  const _SuccessView({required this.result, required this.onAnother});

  final SubmittedFieldJob result;
  final VoidCallback onAnother;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(AppSpacing.lg),
      children: [
        const SizedBox(height: AppSpacing.xxl),
        Center(
          child: Container(
            width: 88,
            height: 88,
            alignment: Alignment.center,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              color: AppColors.primarySoft,
            ),
            child: const Icon(Icons.check_circle_outline,
                size: 44, color: AppColors.primary),
          ),
        ),
        const SizedBox(height: AppSpacing.lg),
        const Center(
          child: AppText('Field job submitted', variant: AppTextVariant.h2),
        ),
        const SizedBox(height: AppSpacing.sm),
        const Center(
          child: AppText(
            'Saved for the CRM team. Your job number is:',
            color: AppTextColor.muted,
            textAlign: TextAlign.center,
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        Center(
          child: AppText(
            result.generatedNumber,
            variant: AppTextVariant.h2,
            color: AppTextColor.primary,
            style: const TextStyle(letterSpacing: 1.5),
          ),
        ),
        const SizedBox(height: AppSpacing.xxl),
        AppButton(
          label: 'Submit another',
          size: AppButtonSize.lg,
          fullWidth: true,
          onPressed: onAnother,
        ),
      ],
    );
  }
}

/// A before/after media group: local thumbnails (images + videos, in pick order) +
/// "Add photo" and (native only) "Add video" tiles.
class _MediaPicker extends StatelessWidget {
  const _MediaPicker({
    required this.slot,
    required this.media,
    required this.onAddPhoto,
    required this.onAddVideo,
    required this.onRemove,
    required this.onRetry,
    required this.onPlay,
  });

  final PhotoKindSlot slot;
  final List<FieldMedia> media;
  final VoidCallback onAddPhoto;
  final VoidCallback onAddVideo;
  final void Function(int index) onRemove;
  final void Function(FieldVideo video) onRetry;
  final void Function(FieldVideo video) onPlay;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AppText('${slot.title} media (${media.length})',
            variant: AppTextVariant.caption),
        const SizedBox(height: AppSpacing.xs),
        SizedBox(
          height: 88,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (var i = 0; i < media.length; i++) ...[
                _mediaTile(media[i], i),
                const SizedBox(width: AppSpacing.sm),
              ],
              _AddTile(
                key: Key('add_photo_${slot.label}'),
                icon: Icons.add_a_photo_outlined,
                label: 'Photo',
                onTap: onAddPhoto,
              ),
              // Video capture is native only; keep it off the web build.
              if (!kIsWeb) ...[
                const SizedBox(width: AppSpacing.sm),
                _AddTile(
                  key: Key('add_video_${slot.label}'),
                  icon: Icons.video_call_outlined,
                  label: 'Video',
                  onTap: onAddVideo,
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _mediaTile(FieldMedia item, int index) {
    switch (item) {
      case FieldImage(:final photo):
        return _LocalThumb(
          bytes: photo.bytes,
          onRemove: () => onRemove(index),
        );
      case final FieldVideo video:
        return _VideoThumb(
          video: video,
          onRemove: () => onRemove(index),
          onRetry: () => onRetry(video),
          onPlay: () => onPlay(video),
        );
    }
  }
}

/// A local (not-yet-uploaded) image thumbnail with a remove badge.
class _LocalThumb extends StatelessWidget {
  const _LocalThumb({required this.bytes, required this.onRemove});
  final List<int> bytes;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        ClipRRect(
          borderRadius: AppRadii.mdAll,
          child: Image.memory(
            Uint8List.fromList(bytes),
            width: 88,
            height: 88,
            fit: BoxFit.cover,
          ),
        ),
        _RemoveBadge(onRemove: onRemove),
      ],
    );
  }
}

/// A video thumbnail with a ▶ overlay; shows upload progress (ring) or a retry
/// affordance, plus a remove badge. Tapping plays the video in-app.
class _VideoThumb extends StatelessWidget {
  const _VideoThumb({
    required this.video,
    required this.onRemove,
    required this.onRetry,
    required this.onPlay,
  });

  final FieldVideo video;
  final VoidCallback onRemove;
  final VoidCallback onRetry;
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context) {
    final thumb = video.thumbnailBytes;
    final uploading = video.state == VideoUploadState.uploading;
    final failed = video.state == VideoUploadState.failed;

    return Stack(
      children: [
        ClipRRect(
          borderRadius: AppRadii.mdAll,
          child: GestureDetector(
            onTap: uploading ? null : onPlay,
            child: SizedBox(
              width: 88,
              height: 88,
              child: thumb != null && thumb.isNotEmpty
                  ? Image.memory(thumb, fit: BoxFit.cover)
                  : Container(
                      color: AppColors.surfaceAlt,
                      alignment: Alignment.center,
                      child: const Icon(Icons.movie_outlined,
                          color: AppColors.muted),
                    ),
            ),
          ),
        ),

        // ▶ play glyph (hidden while uploading / failed, which show their own UI).
        if (!uploading && !failed)
          const Positioned.fill(
            child: IgnorePointer(
              child: Center(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: AppColors.black50,
                    shape: BoxShape.circle,
                  ),
                  child: Padding(
                    padding: EdgeInsets.all(4),
                    child: Icon(Icons.play_arrow, color: AppColors.white, size: 22),
                  ),
                ),
              ),
            ),
          ),

        // Uploading: dim + progress ring.
        if (uploading)
          Positioned.fill(
            child: DecoratedBox(
              decoration: const BoxDecoration(
                color: AppColors.black60,
                borderRadius: AppRadii.mdAll,
              ),
              child: Center(
                child: SizedBox(
                  width: 28,
                  height: 28,
                  child: CircularProgressIndicator(
                    value: video.progress == 0 ? null : video.progress,
                    strokeWidth: 3,
                    color: AppColors.white,
                  ),
                ),
              ),
            ),
          ),

        // Failed: dim + a Retry affordance.
        if (failed)
          Positioned.fill(
            child: GestureDetector(
              onTap: onRetry,
              child: const DecoratedBox(
                decoration: BoxDecoration(
                  color: AppColors.black70,
                  borderRadius: AppRadii.mdAll,
                ),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.refresh, color: AppColors.white, size: 20),
                      SizedBox(height: 2),
                      Text('Retry',
                          style: TextStyle(color: AppColors.white, fontSize: 11)),
                    ],
                  ),
                ),
              ),
            ),
          ),

        _RemoveBadge(onRemove: onRemove),
      ],
    );
  }
}

/// The small ✕ badge shared by image + video thumbnails.
class _RemoveBadge extends StatelessWidget {
  const _RemoveBadge({required this.onRemove});
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      top: 2,
      right: 2,
      child: GestureDetector(
        onTap: onRemove,
        child: Container(
          decoration: const BoxDecoration(
            color: AppColors.black80,
            shape: BoxShape.circle,
          ),
          padding: const EdgeInsets.all(2),
          child: const Icon(Icons.close, size: 16, color: AppColors.white),
        ),
      ),
    );
  }
}

class _AddTile extends StatelessWidget {
  const _AddTile({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: AppRadii.mdAll,
      child: Container(
        width: 88,
        height: 88,
        decoration: BoxDecoration(
          color: AppColors.surfaceAlt,
          borderRadius: AppRadii.mdAll,
          border: Border.all(color: AppColors.border),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: AppColors.primary),
            const SizedBox(height: 2),
            AppText(label, variant: AppTextVariant.caption),
          ],
        ),
      ),
    );
  }
}

/// The read-only, live Generated Job Number — styled like a disabled field.
class _GeneratedNumberField extends StatelessWidget {
  const _GeneratedNumberField({required this.value});
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const AppText('Generated Job Number', variant: AppTextVariant.caption),
        const SizedBox(height: AppSpacing.xs),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.sm + 2,
          ),
          decoration: BoxDecoration(
            color: AppColors.surfaceAlt,
            borderRadius: AppRadii.mdAll,
            border: Border.all(color: AppColors.border),
          ),
          child: AppText(
            value,
            variant: AppTextVariant.subheading,
            style: const TextStyle(letterSpacing: 1.5),
          ),
        ),
      ],
    );
  }
}

/// A labelled dropdown styled to match [AppTextField], with an optional error line.
class _Dropdown<T> extends StatelessWidget {
  const _Dropdown({
    required this.label,
    required this.hint,
    required this.value,
    required this.items,
    required this.labelOf,
    required this.onChanged,
    this.errorText,
  });

  final String label;
  final String hint;
  final T? value;
  final List<T> items;
  final String Function(T) labelOf;
  final ValueChanged<T?> onChanged;
  final String? errorText;

  @override
  Widget build(BuildContext context) {
    final hasError = errorText != null;
    OutlineInputBorder border(Color color, {double width = 1}) =>
        OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadii.md),
          borderSide: BorderSide(color: color, width: width),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AppText(label, variant: AppTextVariant.caption),
        const SizedBox(height: AppSpacing.xs),
        DropdownButtonFormField<T>(
          initialValue: value,
          isExpanded: true,
          style: AppTextStyles.body,
          icon: const Icon(Icons.keyboard_arrow_down, color: AppColors.muted),
          hint: AppText(hint,
              color: AppTextColor.subtle, variant: AppTextVariant.body),
          decoration: InputDecoration(
            isDense: true,
            filled: true,
            fillColor: AppColors.surface,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.sm + 2,
            ),
            enabledBorder: border(hasError ? AppColors.danger : AppColors.border),
            focusedBorder: border(
                hasError ? AppColors.danger : AppColors.primary,
                width: 1.5),
            border: border(hasError ? AppColors.danger : AppColors.border),
          ),
          items: [
            for (final item in items)
              DropdownMenuItem<T>(
                value: item,
                child: AppText(labelOf(item)),
              ),
          ],
          onChanged: onChanged,
        ),
        if (hasError) ...[
          const SizedBox(height: AppSpacing.xs),
          AppText(errorText!,
              variant: AppTextVariant.caption, color: AppTextColor.danger),
        ],
      ],
    );
  }
}
