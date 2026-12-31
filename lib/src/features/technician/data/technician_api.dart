// lib/src/features/technician/data/technician_api.dart — the technician data
// contract ([TechnicianApi]) + its value types + shared response parsers.
//
// The technician auth is a PARALLEL custom JWT (not a Supabase customer session).
// [SupabaseTechnicianApi] implements the contract against the `technician` Edge
// Function (`/functions/v1/technician/*`, deployed verify_jwt=false so the custom
// JWT reaches it, with the anon `apikey` as the gateway credential). Exposed as the
// interface so tests override [technicianApiProvider] with a fake. Response shapes
// (from the deployed function): login → { token, technician{id,code,name,username,
// phone} }, me → { technician }.

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http_parser/http_parser.dart';

import 'completion_media.dart';
import 'supabase_technician_api.dart';
import 'team_schedule_job.dart';
import 'technician.dart';
import 'technician_job.dart';

/// The result of a successful technician login: the JWT + the profile.
class TechnicianLoginResult {
  final String token;
  final Technician technician;
  const TechnicianLoginResult({required this.token, required this.technician});
}

/// A job's building/security access pass, fetched on demand from
/// GET /technician/schedule/:taskId/security-pass. [securityPass] echoes the
/// CRM flag ("Yes"/free text); [imageUrl] / [pdfUrl] are short-lived viewable
/// URLs for the uploaded document, either of which may be absent.
class SecurityPass {
  final String? securityPass;
  final String? imageUrl;
  final String? pdfUrl;

  const SecurityPass({this.securityPass, this.imageUrl, this.pdfUrl});

  bool get hasImage => imageUrl != null && imageUrl!.isNotEmpty;
  bool get hasPdf => pdfUrl != null && pdfUrl!.isNotEmpty;

  /// True when there is nothing viewable to show (neither an image nor a PDF).
  bool get isEmpty => !hasImage && !hasPdf;
}

/// How the technician collected payment on the visit, chosen when marking a job
/// done. The [code] is the stable wire value sent to the CRM; [label] is the
/// human text shown in the picker.
enum PaymentCollection {
  cash('cash', 'Cash'),
  pos('pos', 'POS Machine'),
  bankTransfer('bank_transfer', 'Bank transfer');

  const PaymentCollection(this.code, this.label);

  /// The wire value stored on the CRM (e.g. `pos`).
  final String code;

  /// The human label shown in the completion picker (e.g. `POS Machine`).
  final String label;
}

/// The data the technician fills in when completing a scheduled CRM job: free-text
/// [remarks] and [clientNature], the required [paymentCollection] method, and the
/// already-uploaded before/after media ([beforePhotos] / [afterPhotos]). Serialised
/// as the PATCH body of the "complete" call; the CRM stores it and shows it under
/// the job on the salesperson's view.
class JobCompletion {
  final String? remarks;
  final String? clientNature;
  final PaymentCollection paymentCollection;

  /// Before/after media entries ({ key, mediaType, thumbnailKey?, durationSeconds,
  /// sizeBytes }) for items already uploaded to Storage under this job's taskId.
  final List<CompletionMediaEntry> beforePhotos;
  final List<CompletionMediaEntry> afterPhotos;

  const JobCompletion({
    this.remarks,
    this.clientNature,
    required this.paymentCollection,
    this.beforePhotos = const [],
    this.afterPhotos = const [],
  });

  /// Only the filled fields are sent; the payment method is always present, and the
  /// media arrays only when non-empty.
  Map<String, dynamic> toJson() => {
        if (remarks != null && remarks!.isNotEmpty) 'remarks': remarks,
        if (clientNature != null && clientNature!.isNotEmpty)
          'clientNature': clientNature,
        'paymentCollection': paymentCollection.code,
        if (beforePhotos.isNotEmpty)
          'beforePhotos': [for (final m in beforePhotos) m.toJson()],
        if (afterPhotos.isNotEmpty)
          'afterPhotos': [for (final m in afterPhotos) m.toJson()],
      };
}

/// One image to upload, decoupled from the picker: its bytes, a filename, and a
/// MIME type the backend accepts (image/jpeg|png|webp|heic|heif).
class PhotoUpload {
  final List<int> bytes;
  final String filename;
  final String contentType;
  const PhotoUpload({
    required this.bytes,
    required this.filename,
    required this.contentType,
  });
}

/// Build the multipart body the photo-upload endpoint expects: a `kind` field
/// plus one or more `files`. Shared by both backends.
FormData buildPhotoFormData(PhotoKind kind, List<PhotoUpload> files) {
  return FormData()
    ..fields.add(MapEntry('kind', kind.name)) // 'before' | 'after'
    ..files.addAll(files.map((f) => MapEntry(
          'files',
          MultipartFile.fromBytes(
            f.bytes,
            filename: f.filename,
            contentType: MediaType.parse(f.contentType),
          ),
        )));
}

/// Parse a photos-GET body (`{ bookingId, …, photos:[…] }`) into display photos.
List<JobPhoto> parseJobPhotos(Map<String, dynamic> data) =>
    (data['photos'] as List<dynamic>? ?? const [])
        .map((e) => JobPhoto.fromJson(e as Map<String, dynamic>))
        .toList();

/// The technician auth contract the session layer depends on. Implemented by
/// [ExpressTechnicianApi] and [SupabaseTechnicianApi].
abstract interface class TechnicianApi {
  /// Authenticate with username + password → the JWT + profile. Throws
  /// [ApiException] (401 generic message) on bad credentials.
  Future<TechnicianLoginResult> login({
    required String username,
    required String password,
  });

  /// Validate the stored token and return the authenticated technician.
  Future<Technician> me();

  /// The technician's job queue, soonest first. [status] optionally filters by a
  /// [JobStatus] wire code (e.g. `ASSIGNED`). Scoped server-side to this token.
  Future<List<TechnicianJob>> jobs({String? status});

  /// The technician's TEAM schedule from the CRM for the `[from, to]` window
  /// (GET /technician/schedule). Each row is the full CRM job (see
  /// [TeamScheduleJob]); the schedule is the app's single main job list.
  Future<List<TeamScheduleJob>> getTeamSchedule({
    required DateTime from,
    required DateTime to,
  });

  /// The security/access pass for a scheduled CRM job
  /// (GET /technician/schedule/:taskId/security-pass) — the flag plus short-lived
  /// viewable image/PDF URLs. Either URL may be absent. Throws [ApiException].
  Future<SecurityPass> securityPass(String taskId);

  /// Mark a scheduled CRM job done (PATCH /technician/schedule/:taskId/complete):
  /// CRM status → done, calendar → completed. The only write the schedule exposes.
  /// [completion] carries the remarks / client nature / payment-collection method
  /// the technician filled in; it's sent as the JSON body and persisted on the CRM
  /// for the salesperson to see. Idempotent on the server; throws [ApiException].
  Future<void> completeScheduledJob(String taskId, JobCompletion completion);

  /// One owned job's full detail. Throws [ApiException] 404 if it isn't theirs.
  Future<TechnicianJob> job(String id);

  /// Acknowledge an ASSIGNED job (ASSIGNED → ACKNOWLEDGED). Idempotent if already
  /// acknowledged; throws [ApiException] 409 from any other state. Returns the
  /// updated job detail.
  Future<TechnicianJob> acknowledgeJob(String id);

  /// Move a job to [status] (IN_PROGRESS or DONE). The server enforces the
  /// lifecycle (ACKNOWLEDGED→IN_PROGRESS→DONE) and that DONE needs ≥1 before + ≥1
  /// after photo — an invalid move throws [ApiException] 409. Returns the updated
  /// job detail.
  Future<TechnicianJob> updateJobStatus(String id, JobStatus status);

  /// Upload one or more [files] as this job's `before`/`after` photos (additive).
  /// Returns the created photo records. Throws [ApiException] 422 (bad kind / no
  /// files / too many / unsupported type) or 404 (not owned).
  Future<List<JobPhoto>> uploadPhotos(
    String id,
    PhotoKind kind,
    List<PhotoUpload> files,
  );

  /// This job's photos with short-lived viewable URLs (the private objects are
  /// signed on read). Used to display before/after thumbnails.
  Future<List<JobPhoto>> jobPhotos(String id);
}

/// Parse a jobs-list response body (a JSON array) — shared by both backends.
List<TechnicianJob> parseJobs(List<dynamic> data) =>
    data.map((e) => TechnicianJob.fromJson(e as Map<String, dynamic>)).toList();

/// Parse a team-schedule response body (a JSON array under `data`).
List<TeamScheduleJob> parseTeamSchedule(List<dynamic> data) => data
    .map((e) => TeamScheduleJob.fromJson(e as Map<String, dynamic>))
    .toList();

/// Build the `?from=&to=` ISO window query for the schedule endpoint.
Map<String, dynamic> scheduleQuery(DateTime from, DateTime to) => {
      'from': from.toUtc().toIso8601String(),
      'to': to.toUtc().toIso8601String(),
    };

/// Parse a security-pass response body (`{ securityPass, pdfUrl, imageUrl }`) —
/// shared by both backends. Empty strings normalise to null.
SecurityPass parseSecurityPass(Map<String, dynamic> data) {
  String? s(dynamic v) {
    final str = v?.toString().trim() ?? '';
    return str.isEmpty ? null : str;
  }

  return SecurityPass(
    securityPass: s(data['securityPass']),
    imageUrl: s(data['imageUrl']),
    pdfUrl: s(data['pdfUrl']),
  );
}

/// Parse a login response body (`{ token, technician }`) — shared by both backends.
TechnicianLoginResult parseLoginResult(Map<String, dynamic> data) =>
    TechnicianLoginResult(
      token: data['token'] as String,
      technician: Technician.fromJson(data['technician'] as Map<String, dynamic>),
    );

/// Parse a me response body (`{ technician }`) — shared by both backends.
Technician parseMeResult(Map<String, dynamic> data) =>
    Technician.fromJson(data['technician'] as Map<String, dynamic>);

/// Build the optional `?status=` query for the jobs list.
Map<String, dynamic>? jobsQuery(String? status) =>
    (status != null && status.isNotEmpty) ? {'status': status} : null;

/// The single [TechnicianApi] the technician feature reads (Supabase `technician`
/// Edge Function), as the seam so tests can override it with a fake.
final technicianApiProvider = Provider<TechnicianApi>(
  (ref) => SupabaseTechnicianApi(ref.read(supabaseTechnicianApiClientProvider)),
);
