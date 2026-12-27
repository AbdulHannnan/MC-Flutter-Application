// lib/src/features/technician/widgets/completion_media_pickers.dart — the before/
// after MEDIA grid used by the "Complete job" dialog.
//
// One horizontal grid per phase holding images AND videos in pick order, plus an
// "Add photo" and (native only) "Add video" tile. Each thumbnail shows the item's
// live upload state: a progress ring while its bytes stream to Storage, a Retry
// affordance on failure, and a ✕ to remove. Videos additionally show a ▶ glyph and
// play in-app on tap. Purely presentational — picking, uploading, removing and
// playing are the dialog's callbacks.

import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../../../core/theme/theme.dart';
import '../../../core/widgets/widgets.dart';
import '../data/completion_media.dart';

/// Which before/after group a pick targets.
enum MediaSlot {
  before,
  after;

  /// Wire value / phase label: 'before' | 'after'.
  String get label => name;

  /// Display title.
  String get title => this == MediaSlot.before ? 'Before' : 'After';
}

/// A before/after media group: local thumbnails (images + videos, in pick order) +
/// "Add photo" and (native only) "Add video" tiles.
class CompletionMediaPicker extends StatelessWidget {
  const CompletionMediaPicker({
    super.key,
    required this.slot,
    required this.media,
    required this.onAddPhoto,
    required this.onAddVideo,
    required this.onRemove,
    required this.onRetry,
    required this.onPlay,
  });

  final MediaSlot slot;
  final List<CompletionMedia> media;
  final VoidCallback onAddPhoto;
  final VoidCallback onAddVideo;
  final void Function(int index) onRemove;
  final void Function(CompletionMedia item) onRetry;
  final void Function(CompletionVideo video) onPlay;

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
                _MediaThumb(
                  item: media[i],
                  onRemove: () => onRemove(i),
                  onRetry: () => onRetry(media[i]),
                  onPlay: () {
                    final item = media[i];
                    if (item is CompletionVideo) onPlay(item);
                  },
                ),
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
}

/// One media thumbnail — a preview (image bytes or video thumbnail) with the shared
/// upload overlay (progress ring / Retry), a ▶ glyph for playable videos, and a
/// remove badge.
class _MediaThumb extends StatelessWidget {
  const _MediaThumb({
    required this.item,
    required this.onRemove,
    required this.onRetry,
    required this.onPlay,
  });

  final CompletionMedia item;
  final VoidCallback onRemove;
  final VoidCallback onRetry;
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context) {
    final preview = item.previewBytes;
    final isVideo = item is CompletionVideo;
    final uploading = item.state == MediaUploadState.uploading;
    final failed = item.state == MediaUploadState.failed;
    // Only a done video is tappable-to-play.
    final canPlay = isVideo && !uploading && !failed;

    return Stack(
      children: [
        ClipRRect(
          borderRadius: AppRadii.mdAll,
          child: GestureDetector(
            onTap: canPlay ? onPlay : null,
            child: SizedBox(
              width: 88,
              height: 88,
              child: preview != null && preview.isNotEmpty
                  ? Image.memory(Uint8List.fromList(preview), fit: BoxFit.cover)
                  : Container(
                      color: AppColors.surfaceAlt,
                      alignment: Alignment.center,
                      child: Icon(
                        isVideo ? Icons.movie_outlined : Icons.image_outlined,
                        color: AppColors.muted,
                      ),
                    ),
            ),
          ),
        ),

        // ▶ play glyph for a playable video (hidden while uploading / failed).
        if (canPlay)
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
                    child:
                        Icon(Icons.play_arrow, color: AppColors.white, size: 22),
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
                    value: item.progress == 0 ? null : item.progress,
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
                          style:
                              TextStyle(color: AppColors.white, fontSize: 11)),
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

/// The small ✕ badge shared by every thumbnail.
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
