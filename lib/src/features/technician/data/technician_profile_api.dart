// lib/src/features/technician/data/technician_profile_api.dart — the WRITE path
// for the technician's own profile (edit fields + change avatar).
//
// Kept as its own seam (mirrors [CompletionMediaApi]) rather than widening the
// core [TechnicianApi] interface, so the many test fakes of that interface stay
// untouched. Reads still go through `TechnicianApi.me()`.
//
// Routes (sub-paths of the `technician` Edge Function, same auth as every other
// technician call — the stored JWT as `Authorization: Bearer`, the anon `apikey`
// as the gateway credential):
//   PATCH <SUPABASE_URL>/functions/v1/technician/me                 { phone?, skills?, location?, avatarKey? }
//   POST  <SUPABASE_URL>/functions/v1/technician/me/avatar-upload-url  { ext } → { key, uploadUrl, token }
// The avatar bytes are PUT STRAIGHT to the returned signed `uploadUrl` (it
// self-authorises via the token in its query), then the object `key` is sent back
// as `avatarKey` on the PATCH — the same pattern as the completion-media upload.

import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../config/app_config.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/api_exception.dart';
import 'supabase_technician_api.dart';
import 'technician.dart';
import 'technician_api.dart';

/// The signed upload target the function mints for an avatar image: the Storage
/// object [key] the PATCH will reference, and the short-lived [uploadUrl] the app
/// PUTs the bytes to.
class AvatarUploadTarget {
  const AvatarUploadTarget({required this.key, required this.uploadUrl});

  final String key;
  final String uploadUrl;

  factory AvatarUploadTarget.fromJson(Map<String, dynamic> j) =>
      AvatarUploadTarget(
        key: (j['key'] ?? '').toString(),
        uploadUrl: (j['uploadUrl'] ?? '').toString(),
      );
}

/// The technician profile write contract, as a seam so tests inject a fake.
abstract interface class TechnicianProfileApi {
  /// Patch the signed-in technician's editable fields. Only non-null fields are
  /// sent. Returns the updated profile. Throws [ApiException] on failure.
  Future<Technician> updateProfile({
    String? phone,
    List<String>? skills,
    String? location,
    String? avatarKey,
  });

  /// Upload a new avatar image straight to Storage and return its object [key]
  /// (to pass as `avatarKey` on [updateProfile]). [ext] is the lower-case file
  /// extension without the dot (jpg|png|webp|heic|heif); [contentType] its MIME.
  /// Throws [ApiException] on failure.
  Future<String> uploadAvatar({
    required List<int> bytes,
    required String ext,
    required String contentType,
  });
}

class SupabaseTechnicianProfileApi implements TechnicianProfileApi {
  SupabaseTechnicianProfileApi(this._client, {Dio? storageDio})
      : _storageDio = storageDio ??
            (Dio()
              ..options.sendTimeout = const Duration(minutes: 2)
              ..options.receiveTimeout = const Duration(seconds: 60)
              ..options.connectTimeout = const Duration(seconds: 30));

  /// The technician ApiClient for the function calls (JWT + apikey + `{data}` unwrap).
  final ApiClient _client;

  /// A plain Dio for the raw, absolute signed-URL PUT to Storage.
  final Dio _storageDio;

  // The anon key as the gateway credential, like every other technician call.
  Map<String, String> get _gatewayHeaders => {'apikey': config.supabaseAnonKey};

  @override
  Future<Technician> updateProfile({
    String? phone,
    List<String>? skills,
    String? location,
    String? avatarKey,
  }) async {
    final data = await _client.patch<Map<String, dynamic>>(
      '/technician/me',
      body: {
        'phone': ?phone,
        'skills': ?skills,
        'location': ?location,
        'avatarKey': ?avatarKey,
      },
      headers: _gatewayHeaders,
    );
    // Tolerate either `{ technician }` (like /me) or the bare technician object.
    final body = (data['technician'] ?? data) as Map<String, dynamic>;
    return Technician.fromJson(body);
  }

  @override
  Future<String> uploadAvatar({
    required List<int> bytes,
    required String ext,
    required String contentType,
  }) async {
    final json = await _client.post<Map<String, dynamic>>(
      '/technician/me/avatar-upload-url',
      body: {'ext': ext},
      headers: _gatewayHeaders,
    );
    final target = AvatarUploadTarget.fromJson(json);

    try {
      await _storageDio.put<dynamic>(
        target.uploadUrl,
        data: Stream.fromIterable([Uint8List.fromList(bytes)]),
        options: Options(
          headers: {
            Headers.contentTypeHeader: contentType,
            Headers.contentLengthHeader: bytes.length,
            // Signed upload URLs are single-use per key; tolerate a retry
            // overwriting a half-finished object.
            'x-upsert': 'true',
          },
        ),
      );
    } on DioException catch (e) {
      throw ApiException.fromDioException(e);
    }

    return target.key;
  }
}

/// The single [TechnicianProfileApi] the profile screen reads, reusing the
/// technician ApiClient (which carries the technician JWT). Overridden in tests.
final technicianProfileApiProvider = Provider<TechnicianProfileApi>(
  (ref) => SupabaseTechnicianProfileApi(
      ref.read(supabaseTechnicianApiClientProvider)),
);

/// The signed-in technician's own profile (`GET /technician/me`), re-fetched on
/// invalidation so the profile screen reflects the latest after a save.
final technicianProfileProvider = FutureProvider.autoDispose<Technician>(
  (ref) => ref.watch(technicianApiProvider).me(),
);
