// lib/src/features/technician/data/completion_media.dart — the before/after MEDIA
// model used by the "Complete job" flow (client nature + payment + before/after
// media → PATCH /technician/schedule/:taskId/complete).
//
// A before/after group holds BOTH images and videos, side by side in one grid, so
// this is the single union type for a picked item plus the submit-time entry for an
// already-uploaded item. It is deliberately WEB-SAFE: it holds a cross-platform
// [XFile] (from image_picker) and raw bytes only — never `dart:io` — so the web
// build still compiles. The native-only work (video thumbnailing, duration probing,
// playback) lives behind the kIsWeb-guarded `video_support.dart` shim.
//
// UNLIKE the old field portal (where images rode the submit multipart and only
// videos went direct-to-Storage), BOTH images and videos now upload the same way:
// the app mints a signed upload URL per item (POST .../media-upload-url) and PUTs
// the bytes straight to Storage, then references the resulting object key on
// complete. So both kinds carry a live upload state + the resulting key.

import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';

/// Image vs video — the distinction the grid and the CRM use to tell media apart.
/// [wire] is the stable value sent to the backend (`mediaType`).
enum CompletionMediaType {
  image('image'),
  video('video');

  const CompletionMediaType(this.wire);

  final String wire;
}

/// Where an item is in its direct-to-Storage upload (each item uploads as soon as
/// it is picked, so the grid can show progress and offer retry).
enum MediaUploadState { idle, uploading, done, failed }

/// A before/after media item — an image or a video. Kept as a union so the two sit
/// in one ordered grid. The upload state is mutable and set by the dialog as the
/// item's bytes stream to Storage.
sealed class CompletionMedia {
  // ── Mutable upload state (set by the dialog) ──
  MediaUploadState state = MediaUploadState.idle;

  /// 0.0–1.0 of the bytes sent (the video thumbnail is tiny and not tracked).
  double progress = 0;

  /// The Storage object keys, filled once the direct upload succeeds. Complete uses
  /// them to build the [CompletionMediaEntry] the backend stores.
  String? key;
  String? thumbnailKey;

  CompletionMediaType get mediaType;

  /// MIME type for the signed PUT (image/jpeg|png|… or video/mp4|quicktime|webm).
  String get contentType;

  /// Lower-case file extension without the dot (jpg|png|webp|heic|heif|mp4|mov|webm).
  String get ext;

  int get sizeBytes;

  /// Seconds — 0 for images (they carry no duration).
  int get durationSeconds => 0;

  /// Bytes to render in the grid: the image itself, or a video's thumbnail (null for
  /// a video whose thumbnail couldn't be generated — a placeholder is shown).
  Uint8List? get previewBytes;

  bool get isUploaded => state == MediaUploadState.done && key != null;

  /// The submit-time entry for this uploaded item. Call only when [isUploaded].
  CompletionMediaEntry toEntry() => CompletionMediaEntry(
        key: key!,
        mediaType: mediaType,
        thumbnailKey: thumbnailKey,
        durationSeconds: durationSeconds,
        sizeBytes: sizeBytes,
      );
}

/// An image item — its in-memory bytes + the MIME type / extension the signed PUT
/// needs.
class CompletionImage extends CompletionMedia {
  CompletionImage({
    required this.bytes,
    required this.filename,
    required this.contentType,
    required this.ext,
  });

  final Uint8List bytes;
  final String filename;

  @override
  final String contentType;

  @override
  final String ext;

  @override
  CompletionMediaType get mediaType => CompletionMediaType.image;

  @override
  int get sizeBytes => bytes.length;

  @override
  Uint8List? get previewBytes => bytes;
}

/// A video item: the picked file + its on-device thumbnail + metadata.
class CompletionVideo extends CompletionMedia {
  CompletionVideo({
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

  @override
  final int durationSeconds;

  @override
  final int sizeBytes;

  @override
  final String contentType;

  @override
  final String ext;

  @override
  CompletionMediaType get mediaType => CompletionMediaType.video;

  @override
  Uint8List? get previewBytes => thumbnailBytes;
}

/// The metadata for one already-uploaded item, as the `/complete` PATCH expects
/// inside the `beforePhotos` / `afterPhotos` JSON arrays:
/// `{ key, mediaType, thumbnailKey?, durationSeconds, sizeBytes }`.
class CompletionMediaEntry {
  const CompletionMediaEntry({
    required this.key,
    required this.mediaType,
    this.thumbnailKey,
    required this.durationSeconds,
    required this.sizeBytes,
  });

  final String key;
  final CompletionMediaType mediaType;
  final String? thumbnailKey;
  final int durationSeconds;
  final int sizeBytes;

  Map<String, dynamic> toJson() => {
        'key': key,
        'mediaType': mediaType.wire,
        if (thumbnailKey != null) 'thumbnailKey': thumbnailKey,
        'durationSeconds': durationSeconds,
        'sizeBytes': sizeBytes,
      };
}

/// The allowed video container types, keyed by lower-case file extension → MIME.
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
