// The Supabase technician auth path. A fake Dio adapter (no network) asserts the
// request hits the `technician` Edge Function sub-paths with the gateway `apikey`
// header and, when authed, the stored technician JWT as `Authorization: Bearer`;
// and that the {token, technician} / {technician} envelopes parse into our types.

import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:microcare/src/core/network/api_client.dart';
import 'package:microcare/src/core/network/api_exception.dart';
import 'package:microcare/src/features/technician/data/supabase_technician_api.dart';
import 'package:microcare/src/features/technician/data/technician_api.dart';
import 'package:microcare/src/features/technician/data/technician_job.dart';

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.handler);
  final ResponseBody Function(RequestOptions options) handler;
  RequestOptions? lastRequest;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? _,
      Future<void>? _) async {
    lastRequest = options;
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(Object? body, {int status = 200}) => ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );

SupabaseTechnicianApi _api(_FakeAdapter adapter, {String? token}) {
  final dio = Dio()..httpClientAdapter = adapter;
  final client =
      ApiClient(dio: dio, baseUrl: 'https://proj.supabase.co/functions/v1')
        ..setAuthTokenProvider(() async => token);
  return SupabaseTechnicianApi(client);
}

const _tech = {
  'id': 'tech_1',
  'code': 'MC0001TEC',
  'name': 'Sami Tech',
  'username': 'sami',
  'phone': null,
};

void main() {
  test('login POSTs to /functions/v1/technician/login with the apikey header', () async {
    final adapter = _FakeAdapter((o) =>
        _json({'data': {'token': 'jwt.sami', 'technician': _tech}}));
    final result = await _api(adapter).login(
      username: 'sami',
      password: 'correct-horse',
    );

    final req = adapter.lastRequest!;
    expect(req.method, 'POST');
    expect(req.uri.toString(),
        'https://proj.supabase.co/functions/v1/technician/login');
    expect(req.headers.containsKey('apikey'), isTrue); // gateway credential
    expect(jsonDecode(jsonEncode(req.data))['username'], 'sami');

    expect(result.token, 'jwt.sami');
    expect(result.technician.id, 'tech_1');
    expect(result.technician.code, 'MC0001TEC');
  });

  test('me GETs /technician/me with apikey + the stored technician JWT bearer', () async {
    final adapter = _FakeAdapter((o) => _json({'data': {'technician': _tech}}));
    final tech = await _api(adapter, token: 'jwt.sami').me();

    final req = adapter.lastRequest!;
    expect(req.method, 'GET');
    expect(req.uri.toString(),
        'https://proj.supabase.co/functions/v1/technician/me');
    expect(req.headers.containsKey('apikey'), isTrue);
    expect(req.headers['Authorization'], 'Bearer jwt.sami'); // custom technician JWT
    expect(tech.username, 'sami');
  });

  test('bad credentials surface as an ApiException (401)', () async {
    final adapter = _FakeAdapter(
        (o) => _json({'error': 'Invalid username or password.'}, status: 401));
    await expectLater(
      _api(adapter).login(username: 'sami', password: 'wrong'),
      throwsA(isA<ApiException>()),
    );
  });

  test('jobs GETs /technician/jobs with apikey + bearer, parses the list', () async {
    final adapter = _FakeAdapter((o) => _json({
          'data': [
            {
              'id': 'bk_1',
              'reference': 'MC-0001AH',
              'jobStatus': 'ASSIGNED',
              'service': {'id': 'svc_1', 'name': 'Split AC'},
            },
          ],
        }));
    final jobs = await _api(adapter, token: 'jwt.sami').jobs();

    final req = adapter.lastRequest!;
    expect(req.method, 'GET');
    expect(req.uri.path, '/functions/v1/technician/jobs');
    expect(req.headers.containsKey('apikey'), isTrue);
    expect(req.headers['Authorization'], 'Bearer jwt.sami');
    expect(jobs, hasLength(1));
    expect(jobs.first.reference, 'MC-0001AH');
  });

  test('jobs passes an optional ?status= filter', () async {
    final adapter = _FakeAdapter((o) => _json({'data': []}));
    await _api(adapter, token: 'jwt.sami').jobs(status: 'ASSIGNED');
    expect(adapter.lastRequest!.uri.queryParameters['status'], 'ASSIGNED');
  });

  test('getTeamSchedule GETs /technician/schedule with the from/to window + bearer',
      () async {
    final adapter = _FakeAdapter((o) => _json({
          'data': [
            {
              'taskId': 'task_1',
              'teamName': 'Team A',
              'customerName': 'Jane Doe',
              'serviceType': 'Deep clean',
              'addons': ['Fridge', 'Oven'],
              'location': 'Marina, Dubai',
              'status': 'scheduled',
              'scheduledAt': '2026-12-24T09:00:00.000Z',
              'assignedMembers': ['Sami', 'Omar'],
            },
          ],
        }));

    final from = DateTime.utc(2026, 12, 23);
    final to = DateTime.utc(2027, 1, 22);
    final rows =
        await _api(adapter, token: 'jwt.sami').getTeamSchedule(from: from, to: to);

    final req = adapter.lastRequest!;
    expect(req.method, 'GET');
    expect(req.uri.path, '/functions/v1/technician/schedule');
    expect(req.headers.containsKey('apikey'), isTrue);
    expect(req.headers['Authorization'], 'Bearer jwt.sami');
    expect(req.uri.queryParameters['from'], from.toUtc().toIso8601String());
    expect(req.uri.queryParameters['to'], to.toUtc().toIso8601String());

    expect(rows, hasLength(1));
    final row = rows.single;
    expect(row.taskId, 'task_1');
    expect(row.teamName, 'Team A');
    expect(row.customerName, 'Jane Doe');
    expect(row.serviceLabel, 'Deep clean');
    expect(row.addons, ['Fridge', 'Oven']);
    expect(row.assignedMembers, ['Sami', 'Omar']);
    expect(row.status, 'scheduled');
  });

  test('getTeamSchedule parses the full job detail (payment, invoice, contact)',
      () async {
    final adapter = _FakeAdapter((o) => _json({
          'data': [
            {
              'taskId': 'task_1',
              'jobNo': 'JOB-2026-001',
              'customerName': 'Jane Doe',
              'mobile': '0501234567',
              'customerEmail': 'jane@example.com',
              'serviceType': 'Deep clean',
              'location': 'Marina, Dubai',
              'propertyType': 'Villa',
              'clientNature': 'Residential',
              'securityPass': 'Gate code 4455',
              'additionalServices': 'Extra condenser clean',
              'remarks': 'Ring twice',
              'bookingDateTime': '2026-12-24T09:00:00.000Z',
              'duration': '1:30',
              'totalPayment': '350.00',
              'advanceReceived': '100.00',
              'payment': {'amount': '350.00', 'status': 'paid', 'method': 'card'},
              'invoiceItems': [
                {'name': 'Deep clean', 'quantity': 1, 'lineTotal': '300.00'},
                {'description': 'Fridge', 'quantity': 2, 'amount': '50.00'},
              ],
              'notes': 'Ring twice',
              'status': 'in_progress',
              'scheduleStatus': 'scheduled',
            },
          ],
        }));

    final from = DateTime.utc(2026, 12, 23);
    final to = DateTime.utc(2027, 1, 22);
    final row = (await _api(adapter, token: 'jwt.sami')
            .getTeamSchedule(from: from, to: to))
        .single;

    expect(row.jobNo, 'JOB-2026-001');
    expect(row.customerPhone, '0501234567'); // `mobile` spelling
    expect(row.customerEmail, 'jane@example.com');
    expect(row.propertyType, 'Villa');
    expect(row.clientNature, 'Residential');
    expect(row.securityPass, 'Gate code 4455');
    expect(row.additionalServices, 'Extra condenser clean');
    expect(row.scheduledAt, '2026-12-24T09:00:00.000Z'); // bookingDateTime fallback
    expect(row.duration, '1:30');
    expect(row.durationMinutes, 90);
    expect(row.totalPayment!.amountMinor, 35000);
    expect(row.advanceReceived!.amountMinor, 10000);
    expect(row.paymentAmount!.amountMinor, 35000);
    expect(row.paymentStatus, 'paid');
    expect(row.paymentMethod, 'card');
    expect(row.invoiceItems, hasLength(2));
    expect(row.invoiceItems.first.label, 'Deep clean');
    expect(row.invoiceItems[1].quantity, 2);
    expect(row.invoiceItems[1].amount!.amountMinor, 5000);
    expect(row.notes, 'Ring twice'); // `remarks` spelling
    expect(row.isDone, isFalse);
  });

  test('completeScheduledJob PATCHes /complete with the completion body',
      () async {
    final adapter = _FakeAdapter((o) => _json({'data': {'ok': true}}));
    await _api(adapter, token: 'jwt.sami').completeScheduledJob(
      'task_1',
      const JobCompletion(
        clientNature: 'Residential',
        paymentCollection: PaymentCollection.pos,
      ),
    );

    final req = adapter.lastRequest!;
    expect(req.method, 'PATCH');
    expect(req.uri.path, '/functions/v1/technician/schedule/task_1/complete');
    expect(req.headers.containsKey('apikey'), isTrue);
    expect(req.headers['Authorization'], 'Bearer jwt.sami');
    // Remarks now come from Sales, so they are no longer part of the body.
    expect(req.data, {
      'clientNature': 'Residential',
      'paymentCollection': 'pos', // the stable wire code
    });
  });

  test('securityPass GETs /security-pass and parses the flag + urls', () async {
    final adapter = _FakeAdapter((o) => _json({
          'data': {
            'securityPass': 'Yes',
            'pdfUrl': 'https://signed/pass.pdf',
            'imageUrl': 'https://signed/pass.jpg',
          },
        }));
    final pass = await _api(adapter, token: 'jwt.sami').securityPass('task_1');

    final req = adapter.lastRequest!;
    expect(req.method, 'GET');
    expect(req.uri.path,
        '/functions/v1/technician/schedule/task_1/security-pass');
    expect(req.headers.containsKey('apikey'), isTrue);
    expect(req.headers['Authorization'], 'Bearer jwt.sami');
    expect(pass.securityPass, 'Yes');
    expect(pass.imageUrl, 'https://signed/pass.jpg');
    expect(pass.pdfUrl, 'https://signed/pass.pdf');
    expect(pass.hasImage, isTrue);
    expect(pass.hasPdf, isTrue);
    expect(pass.isEmpty, isFalse);
  });

  test('securityPass treats empty urls as absent (nothing to view)', () async {
    final adapter = _FakeAdapter((o) => _json({
          'data': {'securityPass': 'Yes', 'pdfUrl': '', 'imageUrl': ''},
        }));
    final pass = await _api(adapter, token: 'jwt.sami').securityPass('task_1');

    expect(pass.securityPass, 'Yes');
    expect(pass.imageUrl, isNull);
    expect(pass.pdfUrl, isNull);
    expect(pass.isEmpty, isTrue);
  });

  test('job GETs /technician/jobs/:id and parses the detail', () async {
    final adapter = _FakeAdapter((o) => _json({
          'data': {
            'id': 'bk_1',
            'jobStatus': 'ACKNOWLEDGED',
            'total': '135.00',
            'service': {'id': 'svc_1', 'name': 'Split AC'},
          },
        }));
    final job = await _api(adapter, token: 'jwt.sami').job('bk_1');

    expect(adapter.lastRequest!.uri.path, '/functions/v1/technician/jobs/bk_1');
    expect(job.id, 'bk_1');
    expect(job.total!.amountMinor, 13500);
  });

  test('acknowledge PATCHes /technician/jobs/:id/acknowledge (no body)', () async {
    final adapter = _FakeAdapter((o) => _json({
          'data': {'id': 'bk_1', 'jobStatus': 'ACKNOWLEDGED'},
        }));
    final job = await _api(adapter, token: 'jwt.sami').acknowledgeJob('bk_1');

    final req = adapter.lastRequest!;
    expect(req.method, 'PATCH');
    expect(req.uri.path, '/functions/v1/technician/jobs/bk_1/acknowledge');
    expect(req.headers['Authorization'], 'Bearer jwt.sami');
    expect(req.data, isNull); // no body
    expect(job.jobStatus, JobStatus.acknowledged);
  });

  test('updateJobStatus PATCHes /status with the jobStatus code', () async {
    final adapter = _FakeAdapter((o) => _json({
          'data': {'id': 'bk_1', 'jobStatus': 'IN_PROGRESS'},
        }));
    final job = await _api(adapter, token: 'jwt.sami')
        .updateJobStatus('bk_1', JobStatus.inProgress);

    final req = adapter.lastRequest!;
    expect(req.method, 'PATCH');
    expect(req.uri.path, '/functions/v1/technician/jobs/bk_1/status');
    expect((req.data as Map)['jobStatus'], 'IN_PROGRESS');
    expect(job.jobStatus, JobStatus.inProgress);
  });

  test('a 409 wrong-transition surfaces as an ApiException', () async {
    final adapter = _FakeAdapter((o) =>
        _json({'error': 'Cannot acknowledge a job that is DONE.'}, status: 409));
    await expectLater(
      _api(adapter, token: 'jwt.sami').acknowledgeJob('bk_1'),
      throwsA(isA<ApiException>()),
    );
  });

  test('uploadPhotos POSTs multipart (kind + files) to /booking-photos/:id/photos',
      () async {
    final adapter = _FakeAdapter((o) => _json({
          'data': [
            {'id': 'ph_1', 'kind': 'before', 'url': 'bk_1/x.jpg'},
          ],
        }, status: 201));

    final created = await _api(adapter, token: 'jwt.sami').uploadPhotos(
      'bk_1',
      PhotoKind.before,
      const [
        PhotoUpload(bytes: [1, 2, 3], filename: 'photo.jpg', contentType: 'image/jpeg'),
      ],
    );

    final req = adapter.lastRequest!;
    expect(req.method, 'POST');
    expect(req.uri.path, '/functions/v1/booking-photos/bk_1/photos');
    expect(req.headers.containsKey('apikey'), isTrue);
    final form = req.data as FormData;
    expect(form.fields.any((e) => e.key == 'kind' && e.value == 'before'), isTrue);
    expect(form.files.map((e) => e.key), ['files']);
    expect(form.files.single.value.contentType.toString(), 'image/jpeg');
    expect(created.single.kind, PhotoKind.before);
  });

  test('jobPhotos GETs /booking-photos/:id/photos and parses signed URLs', () async {
    final adapter = _FakeAdapter((o) => _json({
          'data': {
            'bookingId': 'bk_1',
            'bucket': 'job-photos',
            'photos': [
              {
                'id': 'ph_1',
                'kind': 'after',
                'url': 'bk_1/x.jpg',
                'signedUrl': 'https://signed/x.jpg?token=abc',
              },
            ],
          },
        }));

    final photos = await _api(adapter, token: 'jwt.sami').jobPhotos('bk_1');

    expect(adapter.lastRequest!.uri.path,
        '/functions/v1/booking-photos/bk_1/photos');
    expect(photos.single.kind, PhotoKind.after);
    expect(photos.single.signedUrl, 'https://signed/x.jpg?token=abc');
  });
}
