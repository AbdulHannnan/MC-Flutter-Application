// lib/src/features/field_portal/field_media.dart — the Field Job Portal's mixed
// before/after MEDIA model (TEMPORARY feature — see FIELD_PORTAL_REMOVAL.md).
//
// The portal's before/after groups hold BOTH images and videos, side by side in one
// grid. This file is the single union type for a picked item, plus the submit-time
// value for an already-uploaded video. It is deliberately WEB-SAFE: it holds a
// cross-platform [XFile] (from image_picker) and raw bytes only — never `dart:io`,
// so the web build still compiles. The native-only work (thumbnailing, duration
// probing, playback) lives behind the kIsWeb-guarded `video_support.dart` shim.
//
// IMAGES keep their existing in-memory [PhotoUpload] path untouched — [FieldImage]
// just wraps one so the grid can render images and videos together. VIDEOS carry the
// picked file, an on-device thumbnail, duration/size, and a live upload state.

import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';

import '../technician/data/technician_api.dart' show PhotoUpload;

/// Image vs video — the distinction the grid and the CRM use to tell media apart.
enum FieldMediaType { image, video }

/// Where a video is in its direct-to-Storage upload (the app uploads each video as
/// soon as it is picked, so the grid can show progress and offer retry).
enum VideoUploadState { idle, uploading, done, failed }

/// A before/after media item — an image or a video. Kept as a union so the two sit
/// in one ordered grid.
sealed class FieldMedia {
  FieldMediaType get mediaType;
}

/// An image item — a thin wrapper over the existing [PhotoUpload] (bytes/filename/
/// contentType). The image submit path is unchanged: these are collected back into
/// the `before`/`after` [PhotoUpload] lists for the multipart POST.
class FieldImage extends FieldMedia {
  FieldImage(this.photo);
  final PhotoUpload photo;

  @override
  FieldMediaType get mediaType => FieldMediaType.image;
}

/// A video item: the picked file + its on-device thumbnail + metadata + a mutable
/// upload state. Mutated in place by the screen as the upload progresses.
class FieldVideo extends FieldMedia {
  FieldVideo({
    required this.file,
    required this.thumbnailBytes,
    required this.durationSeconds,
    required this.sizeBytes,
    required this.contentType,
    required this.ext,
  });

  /// The picked video (cross-platform; `file.readAsBytes()` works on all targets).
  final XFile file;

  /// A JPEG thumbnail generated on device, or null if generation failed (the grid
  /// then shows a generic video placeholder — the upload still proceeds).
  final Uint8List? thumbnailBytes;

  final int durationSeconds;
  final int sizeBytes;

  /// `video/mp4` | `video/quicktime` | `video/webm`.
  final String contentType;

  /// `mp4` | `mov` | `webm`.
  final String ext;

  // ── Mutable upload state (set by the screen) ──
  VideoUploadState state = VideoUploadState.idle;

  /// 0.0–1.0 of the video bytes sent (the thumbnail is tiny and not tracked).
  double progress = 0;

  /// The Storage object keys, filled once the direct upload succeeds. Submit uses
  /// them to build the [VideoMeta] the `field-jobs` function stores.
  String? key;
  String? thumbnailKey;

  bool get isUploaded => state == VideoUploadState.done && key != null;

  @override
  FieldMediaType get mediaType => FieldMediaType.video;

  /// The submit-time metadata for this uploaded video. Call only when [isUploaded].
  VideoMeta toMeta() => VideoMeta(
        key: key!,
        thumbnailKey: thumbnailKey,
        durationSeconds: durationSeconds,
        sizeBytes: sizeBytes,
      );
}

/// The metadata for one already-uploaded video, as the `field-jobs` submit expects
/// inside the `beforeVideos` / `afterVideos` JSON arrays. `mediaType` is always
/// `'video'` (images never travel this way — they ride the multipart file parts).
class VideoMeta {
  const VideoMeta({
    required this.key,
    required this.thumbnailKey,
    required this.durationSeconds,
    required this.sizeBytes,
  });

  final String key;
  final String? thumbnailKey;
  final int durationSeconds;
  final int sizeBytes;

  Map<String, dynamic> toJson() => {
        'key': key,
        'mediaType': 'video',
        if (thumbnailKey != null) 'thumbnailKey': thumbnailKey,
        'durationSeconds': durationSeconds,
        'sizeBytes': sizeBytes,
      };
}

/// The allowed video container types, keyed by lower-case file extension → MIME.
/// Matches the `field-jobs` function's ALLOWED_VIDEO set.
const Map<String, String> kAllowedVideoTypes = {
  'mp4': 'video/mp4',
  'mov': 'video/quicktime',
  'webm': 'video/webm',
};

/// Max bytes (100 MB) and max duration (120 s) a single video may have — enforced on
/// the client before upload (the bucket also hard-caps size server-side).
const int kMaxVideoBytes = 104857600;
const int kMaxVideoDurationSeconds = 120;

/// The lower-case extension of [name] without the dot, or '' if none.
String fileExtension(String name) {
  final dot = name.lastIndexOf('.');
  if (dot < 0 || dot == name.length - 1) return '';
  return name.substring(dot + 1).toLowerCase();
}
