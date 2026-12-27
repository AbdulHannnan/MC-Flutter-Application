// lib/src/features/technician/data/completion_media_api.dart — the task-scoped
// signed-upload path for "Complete job" before/after media.
//
// Both images and videos upload the same way (too big / too many to proxy through
// the function): the app asks the `technician` Edge Function for a short-lived
// SIGNED UPLOAD URL for one item
//   POST /technician/schedule/:taskId/media-upload-url  { phase, mediaType, ext }
// then PUTs the bytes STRAIGHT to Storage (with real progress). For a video it also
// PUTs the thumbnail. The resulting object keys are keyed under the CRM `taskId`
// (NOT a throwaway draft id) and sent back on the `/complete` PATCH as the
// `beforePhotos` / `afterPhotos` entries.
//
// Reuses the technician [ApiClient] (base `<SUPABASE_URL>/functions/v1`, the stored
// technician JWT as `Authorization: Bearer`, the anon `apikey` as the gateway
// credential) for the function call, and a plain [Dio] for the raw, absolute
// signed-URL PUTs (no base URL, no bearer, no envelope).

import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../config/app_config.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/api_exception.dart';
import 'completion_media.dart';
import 'supabase_technician_api.dart';

/// The signed upload target the function mints for ONE item: the Storage object key
/// the complete will reference, the short-lived URL the app PUTs the bytes to, and
/// (videos only) the same pair for the thumbnail. The URLs self-authorise (the token
/// is in the query), so the PUT needs no extra auth header. The thumbnail fields are
/// absent / empty for images.
class MediaUploadTarget {
  const MediaUploadTarget({
    required this.key,
    required this.uploadUrl,
    this.thumbnailKey,
    this.thumbnailUploadUrl,
  });

  final String key;
  final String uploadUrl;
  final String? thumbnailKey;
  final String? thumbnailUploadUrl;

  factory MediaUploadTarget.fromJson(Map<String, dynamic> j) {
    String? nonEmpty(Object? v) {
      final s = (v ?? '').toString();
      return s.isEmpty ? null : s;
    }

    return MediaUploadTarget(
      key: (j['key'] ?? '').toString(),
      uploadUrl: (j['uploadUrl'] ?? '').toString(),
      thumbnailKey: nonEmpty(j['thumbnailKey']),
      thumbnailUploadUrl: nonEmpty(j['thumbnailUploadUrl']),
    );
  }
}

/// The JSON body for `POST /technician/schedule/:taskId/media-upload-url`. Pure +
/// exported so a test can assert the exact shape.
Map<String, dynamic> mediaUploadUrlBody({
  required String phase,
  required String mediaType,
  required String ext,
}) =>
    {'phase': phase, 'mediaType': mediaType, 'ext': ext};

/// The completion-media upload contract, as a seam so tests inject a fake instead of
/// hitting the network.
abstract interface class CompletionMediaApi {
  /// Upload ONE [item] (and, for a video, its thumbnail) straight to Storage under
  /// the CRM [taskId] / [phase] (`before` | `after`), reporting byte progress via
  /// [onProgress]. Returns the entry to send on `/complete`. Throws [ApiException]
  /// on failure so the dialog can offer retry.
  Future<CompletionMediaEntry> upload({
    required String taskId,
    required String phase,
    required CompletionMedia item,
    void Function(int sent, int total)? onProgress,
  });
}

class SupabaseCompletionMediaApi implements CompletionMediaApi {
  SupabaseCompletionMediaApi(this._client, {Dio? storageDio})
      : _storageDio = storageDio ??
            (Dio()
              ..options.sendTimeout = const Duration(minutes: 10)
              ..options.receiveTimeout = const Duration(seconds: 60)
              ..options.connectTimeout = const Duration(seconds: 30));

  /// The technician ApiClient for the function call (JWT + apikey + `{data}` unwrap).
  final ApiClient _client;

  /// A plain Dio for the raw, absolute signed-URL PUTs to Storage.
  final Dio _storageDio;

  // The anon key as the gateway credential, like every other technician call.
  Map<String, String> get _gatewayHeaders => {'apikey': config.supabaseAnonKey};

  @override
  Future<CompletionMediaEntry> upload({
    required String taskId,
    required String phase,
    required CompletionMedia item,
    void Function(int sent, int total)? onProgress,
  }) async {
    // 1. Ask the function for a signed upload target (verifies the technician + mints
    //    the object key(s) under <taskId>/<phase>/…).
    final json = await _client.post<Map<String, dynamic>>(
      '/technician/schedule/$taskId/media-upload-url',
      body: mediaUploadUrlBody(
        phase: phase,
        mediaType: item.mediaType.wire,
        ext: item.ext,
      ),
      headers: _gatewayHeaders,
    );
    final target = MediaUploadTarget.fromJson(json);

    // 2. PUT the item bytes straight to Storage (real progress).
    final bytes = await _bytesOf(item);
    await _putToSignedUrl(
      target.uploadUrl,
      bytes,
      item.contentType,
      onSendProgress: onProgress,
    );

    // 3. For a video with a thumbnail, PUT it too (small; no progress).
    String? thumbnailKey;
    if (item is CompletionVideo) {
      final thumb = item.thumbnailBytes;
      if (thumb != null &&
          thumb.isNotEmpty &&
          target.thumbnailUploadUrl != null) {
        await _putToSignedUrl(target.thumbnailUploadUrl!, thumb, 'image/jpeg');
        thumbnailKey = target.thumbnailKey;
      }
    }

    return CompletionMediaEntry(
      key: target.key,
      mediaType: item.mediaType,
      thumbnailKey: thumbnailKey,
      durationSeconds: item.durationSeconds,
      sizeBytes: item.sizeBytes,
    );
  }

  Future<List<int>> _bytesOf(CompletionMedia item) async => switch (item) {
        CompletionImage(:final bytes) => bytes,
        CompletionVideo(:final file) => await file.readAsBytes(),
      };

  /// Raw binary PUT to an absolute Supabase signed upload URL. Streams the bytes in
  /// one chunk with an explicit content-length so `onSendProgress` reports real
  /// progress. Wraps dio failures as [ApiException] so callers handle one error type.
  Future<void> _putToSignedUrl(
    String url,
    List<int> bytes,
    String contentType, {
    void Function(int sent, int total)? onSendProgress,
  }) async {
    try {
      await _storageDio.put<dynamic>(
        url,
        data: Stream.fromIterable([Uint8List.fromList(bytes)]),
        options: Options(
          headers: {
            Headers.contentTypeHeader: contentType,
            Headers.contentLengthHeader: bytes.length,
            // Signed upload URLs are single-use per key, but be tolerant of a retry
            // overwriting a half-finished object.
            'x-upsert': 'true',
          },
        ),
        onSendProgress: onSendProgress,
      );
    } on DioException catch (e) {
      throw ApiException.fromDioException(e);
    }
  }
}

/// The single [CompletionMediaApi] the Complete-job dialog reads, reusing the
/// technician ApiClient (which carries the technician JWT). Overridden in tests.
final completionMediaApiProvider = Provider<CompletionMediaApi>(
  (ref) =>
      SupabaseCompletionMediaApi(ref.read(supabaseTechnicianApiClientProvider)),
);
