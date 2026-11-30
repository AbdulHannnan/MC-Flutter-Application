// lib/src/features/field_portal/data/field_job_api.dart — the Field Job Portal
// SUBMIT path + the VIDEO upload path on the `field-jobs` Supabase Edge Function.
//
// TEMPORARY FEATURE (see FIELD_PORTAL_REMOVAL.md). Self-contained, but deliberately
// REUSES the proven technician plumbing rather than duplicating it:
//   • the technician ApiClient (base `<SUPABASE_URL>/functions/v1`, with the stored
//     technician JWT attached as `Authorization: Bearer` per request), and
//   • the shared [PhotoUpload] value + the multipart approach from booking-photos.
// It points them at the `field-jobs` function + `field-job-photos` bucket.
//
// TWO media paths, by design:
//   • IMAGES — unchanged: their bytes ride the submit multipart POST as `beforePhotos`
//     / `afterPhotos` file parts; the function stores them server-side.
//   • VIDEOS — too big to proxy through a function: the app asks the function for a
//     short-lived SIGNED UPLOAD URL (`POST /field-jobs/video-upload-url`), PUTs the
//     video + its thumbnail bytes STRAIGHT to Storage (with real progress), then on
//     submit sends only the resulting object keys as `beforeVideos` / `afterVideos`
//     metadata. The submit also carries the draft `id` the videos were pathed under.

import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http_parser/http_parser.dart';

import '../../../config/app_config.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/api_exception.dart';
import '../../technician/data/supabase_technician_api.dart';
import '../../technician/data/technician_api.dart' show PhotoUpload;
import '../field_job_form.dart';
import '../field_media.dart';

/// The server's confirmation of a created field job: its id + the generated number
/// (recomputed server-side; it matches the client preview when all fields are set).
class SubmittedFieldJob {
  final String id;
  final String generatedNumber;
  const SubmittedFieldJob({required this.id, required this.generatedNumber});

  factory SubmittedFieldJob.fromJson(Map<String, dynamic> j) => SubmittedFieldJob(
        id: (j['id'] ?? '').toString(),
        generatedNumber: (j['generatedNumber'] ?? '').toString(),
      );
}

/// The signed upload targets the function mints for ONE video: the Storage object
/// keys the submit will reference, plus the short-lived URLs the app PUTs the video
/// and thumbnail bytes to. The URLs self-authorise (the token is in the query), so
/// the PUT needs no extra auth header.
class VideoUploadTarget {
  const VideoUploadTarget({
    required this.key,
    required this.uploadUrl,
    required this.thumbnailKey,
    required this.thumbnailUploadUrl,
  });

  final String key;
  final String uploadUrl;
  final String thumbnailKey;
  final String thumbnailUploadUrl;

  factory VideoUploadTarget.fromJson(Map<String, dynamic> j) => VideoUploadTarget(
        key: (j['key'] ?? '').toString(),
        uploadUrl: (j['uploadUrl'] ?? '').toString(),
        thumbnailKey: (j['thumbnailKey'] ?? '').toString(),
        thumbnailUploadUrl: (j['thumbnailUploadUrl'] ?? '').toString(),
      );
}

/// The JSON body for `POST /field-jobs/video-upload-url`. The function reads
/// `contentType` (it derives the extension itself); `ext` is sent too as a courtesy.
/// Pure + exported so a test can assert the exact shape.
Map<String, dynamic> videoUploadUrlBody({
  required String jobId,
  required String phase,
  required String contentType,
  required String ext,
}) =>
    {'jobId': jobId, 'phase': phase, 'contentType': contentType, 'ext': ext};

/// Build the multipart body the `field-jobs` POST expects: the draft `id`, the text
/// fields, the `beforePhotos` / `afterPhotos` image file arrays (unchanged), and the
/// `beforeVideos` / `afterVideos` JSON metadata for already-uploaded videos (only
/// when non-empty).
FormData buildFieldJobFormData({
  required String id,
  required FieldMonth month,
  required FieldTeam team,
  required int sequence,
  required String technicianName,
  required List<PhotoUpload> before,
  required List<PhotoUpload> after,
  List<VideoMeta> beforeVideos = const [],
  List<VideoMeta> afterVideos = const [],
}) {
  final form = FormData();
  form.fields.addAll([
    MapEntry('id', id),
    MapEntry('month', month.number.toString()),
    MapEntry('team', team.letter),
    MapEntry('sequence', sequence.toString()),
    MapEntry('technicianName', technicianName),
  ]);
  if (beforeVideos.isNotEmpty) {
    form.fields.add(
      MapEntry('beforeVideos', jsonEncode([for (final v in beforeVideos) v.toJson()])),
    );
  }
  if (afterVideos.isNotEmpty) {
    form.fields.add(
      MapEntry('afterVideos', jsonEncode([for (final v in afterVideos) v.toJson()])),
    );
  }

  void addFiles(String field, List<PhotoUpload> files) {
    form.files.addAll(files.map((f) => MapEntry(
          field,
          MultipartFile.fromBytes(
            f.bytes,
            filename: f.filename,
            contentType: MediaType.parse(f.contentType),
          ),
        )));
  }

  addFiles('beforePhotos', before);
  addFiles('afterPhotos', after);
  return form;
}

/// The field-job submit + video-upload contract, as a seam so tests inject a fake
/// instead of hitting the network.
abstract interface class FieldJobApi {
  /// Create a field job in one request: image files as multipart + the draft [id]
  /// and already-uploaded video metadata. Throws [ApiException] (e.g. 401 no/expired
  /// token, 409 already submitted, 422 bad field/video) for the screen to surface.
  Future<SubmittedFieldJob> submit({
    required String id,
    required FieldMonth month,
    required FieldTeam team,
    required int sequence,
    required String technicianName,
    required List<PhotoUpload> before,
    required List<PhotoUpload> after,
    List<VideoMeta> beforeVideos,
    List<VideoMeta> afterVideos,
  });

  /// Upload ONE video (and its thumbnail) straight to Storage under the draft
  /// [jobId] / [phase], reporting video-byte progress via [onProgress]. Returns the
  /// metadata (keys + duration/size) to submit later. Throws [ApiException] on
  /// failure so the screen can offer retry. [jobId] must be the submit draft id.
  Future<VideoMeta> uploadVideo({
    required String jobId,
    required String phase,
    required FieldVideo video,
    void Function(int sent, int total)? onProgress,
  });
}

class SupabaseFieldJobApi implements FieldJobApi {
  SupabaseFieldJobApi(this._client, {Dio? storageDio})
      : _storageDio = storageDio ??
            (Dio()
              ..options.sendTimeout = const Duration(minutes: 10)
              ..options.receiveTimeout = const Duration(seconds: 60)
              ..options.connectTimeout = const Duration(seconds: 30));

  /// The technician ApiClient for the function calls (JWT + apikey + `{data}`
  /// unwrap).
  final ApiClient _client;

  /// A plain Dio for the raw, absolute signed-URL PUTs to Storage — NOT the
  /// technician client (no base URL, no bearer, no envelope).
  final Dio _storageDio;

  // The anon key as the gateway credential, like every other technician call.
  Map<String, String> get _gatewayHeaders => {'apikey': config.supabaseAnonKey};

  @override
  Future<SubmittedFieldJob> submit({
    required String id,
    required FieldMonth month,
    required FieldTeam team,
    required int sequence,
    required String technicianName,
    required List<PhotoUpload> before,
    required List<PhotoUpload> after,
    List<VideoMeta> beforeVideos = const [],
    List<VideoMeta> afterVideos = const [],
  }) async {
    final data = await _client.post<Map<String, dynamic>>(
      '/field-jobs',
      body: buildFieldJobFormData(
        id: id,
        month: month,
        team: team,
        sequence: sequence,
        technicianName: technicianName,
        before: before,
        after: after,
        beforeVideos: beforeVideos,
        afterVideos: afterVideos,
      ),
      headers: _gatewayHeaders,
    );
    return SubmittedFieldJob.fromJson(data);
  }

  @override
  Future<VideoMeta> uploadVideo({
    required String jobId,
    required String phase,
    required FieldVideo video,
    void Function(int sent, int total)? onProgress,
  }) async {
    // 1. Ask the function for signed upload URLs (verifies the technician + mints
    //    one video key + one thumbnail key under <jobId>/<phase>/videos/…).
    final json = await _client.post<Map<String, dynamic>>(
      '/field-jobs/video-upload-url',
      body: videoUploadUrlBody(
        jobId: jobId,
        phase: phase,
        contentType: video.contentType,
        ext: video.ext,
      ),
      headers: _gatewayHeaders,
    );
    final target = VideoUploadTarget.fromJson(json);

    // 2. PUT the video bytes straight to Storage (real progress).
    final bytes = await video.file.readAsBytes();
    await _putToSignedUrl(
      target.uploadUrl,
      bytes,
      video.contentType,
      onSendProgress: onProgress,
    );

    // 3. PUT the thumbnail (small; no progress) when we have one.
    final thumb = video.thumbnailBytes;
    if (thumb != null && thumb.isNotEmpty) {
      await _putToSignedUrl(target.thumbnailUploadUrl, thumb, 'image/jpeg');
    }

    return VideoMeta(
      key: target.key,
      thumbnailKey: (thumb != null && thumb.isNotEmpty) ? target.thumbnailKey : null,
      durationSeconds: video.durationSeconds,
      sizeBytes: video.sizeBytes,
    );
  }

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

/// The single [FieldJobApi] the feature reads, reusing the technician ApiClient
/// (which carries the technician JWT). Overridden in tests with a fake.
final fieldJobApiProvider = Provider<FieldJobApi>(
  (ref) => SupabaseFieldJobApi(ref.read(supabaseTechnicianApiClientProvider)),
);
