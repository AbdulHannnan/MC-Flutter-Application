// The task-scoped completion-media upload path. A fake Dio adapter for the
// `technician` Edge Function (mints the signed target) and a second for the raw
// Storage PUTs (no network) assert that: the upload-url POST hits
// /technician/schedule/:taskId/media-upload-url with { phase, mediaType, ext } and
// the gateway apikey + bearer; the bytes PUT straight to the returned signed URL;
// a video also PUTs its thumbnail; and the returned entry carries the object keys.

import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:microcare/src/core/network/api_client.dart';
import 'package:microcare/src/features/technician/data/completion_media.dart';
import 'package:microcare/src/features/technician/data/completion_media_api.dart';

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.handler);
  final ResponseBody Function(RequestOptions options) handler;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
      RequestOptions options, Stream<Uint8List>? _, Future<void>? _) async {
    requests.add(options);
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

ResponseBody _ok() => ResponseBody.fromString('', 200);

/// Build the API with a fake function transport and a fake Storage transport.
({
  SupabaseCompletionMediaApi api,
  _FakeAdapter fn,
  _FakeAdapter storage,
}) _build(Object fnBody) {
  final fn = _FakeAdapter((o) => _json(fnBody));
  final storage = _FakeAdapter((o) => _ok());

  final fnDio = Dio()..httpClientAdapter = fn;
  final client =
      ApiClient(dio: fnDio, baseUrl: 'https://proj.supabase.co/functions/v1')
        ..setAuthTokenProvider(() async => 'jwt.sami');
  final storageDio = Dio()..httpClientAdapter = storage;

  return (
    api: SupabaseCompletionMediaApi(client, storageDio: storageDio),
    fn: fn,
    storage: storage,
  );
}

void main() {
  test('mediaUploadUrlBody carries phase/mediaType/ext', () {
    expect(
      mediaUploadUrlBody(phase: 'before', mediaType: 'image', ext: 'jpg'),
      {'phase': 'before', 'mediaType': 'image', 'ext': 'jpg'},
    );
  });

  test('image: POSTs the upload-url, PUTs bytes, returns the key', () async {
    final built = _build({
      'data': {
        'key': 'task_1/before/img.jpg',
        'uploadUrl': 'https://storage/obj?token=a',
      },
    });

    final entry = await built.api.upload(
      taskId: 'task_1',
      phase: 'before',
      item: CompletionImage(
        bytes: Uint8List.fromList([1, 2, 3, 4]),
        filename: 'photo.jpg',
        contentType: 'image/jpeg',
        ext: 'jpg',
      ),
    );

    // The function call: path, method, gateway apikey + bearer, body shape.
    final fnReq = built.fn.requests.single;
    expect(fnReq.method, 'POST');
    expect(fnReq.uri.path,
        '/functions/v1/technician/schedule/task_1/media-upload-url');
    expect(fnReq.headers.containsKey('apikey'), isTrue);
    expect(fnReq.headers['Authorization'], 'Bearer jwt.sami');
    expect(jsonDecode(jsonEncode(fnReq.data)), {
      'phase': 'before',
      'mediaType': 'image',
      'ext': 'jpg',
    });

    // The Storage PUT: straight to the signed URL, with the content type.
    final putReq = built.storage.requests.single;
    expect(putReq.method, 'PUT');
    expect(putReq.uri.toString(), 'https://storage/obj?token=a');
    expect(putReq.headers[Headers.contentTypeHeader], 'image/jpeg');

    // The returned entry references the object key; images carry no thumbnail.
    expect(entry.key, 'task_1/before/img.jpg');
    expect(entry.mediaType, CompletionMediaType.image);
    expect(entry.thumbnailKey, isNull);
    expect(entry.durationSeconds, 0);
    expect(entry.sizeBytes, 4);
    expect(entry.toJson()['thumbnailKey'], isNull);
  });

  test('video: PUTs the video AND its thumbnail, returns both keys', () async {
    final built = _build({
      'data': {
        'key': 'task_1/after/vid.mp4',
        'uploadUrl': 'https://storage/vid?token=a',
        'thumbnailKey': 'task_1/after/thumb.jpg',
        'thumbnailUploadUrl': 'https://storage/thumb?token=b',
      },
    });

    final entry = await built.api.upload(
      taskId: 'task_1',
      phase: 'after',
      item: CompletionVideo(
        file: XFile.fromData(Uint8List.fromList([5, 6, 7]), name: 'clip.mp4'),
        thumbnailBytes: Uint8List.fromList([9, 9]),
        durationSeconds: 12,
        sizeBytes: 3,
        contentType: 'video/mp4',
        ext: 'mp4',
      ),
    );

    expect(jsonDecode(jsonEncode(built.fn.requests.single.data))['mediaType'],
        'video');

    // Two Storage PUTs: the video, then the thumbnail.
    final puts = built.storage.requests;
    expect(puts, hasLength(2));
    expect(puts[0].uri.toString(), 'https://storage/vid?token=a');
    expect(puts[0].headers[Headers.contentTypeHeader], 'video/mp4');
    expect(puts[1].uri.toString(), 'https://storage/thumb?token=b');
    expect(puts[1].headers[Headers.contentTypeHeader], 'image/jpeg');

    expect(entry.key, 'task_1/after/vid.mp4');
    expect(entry.mediaType, CompletionMediaType.video);
    expect(entry.thumbnailKey, 'task_1/after/thumb.jpg');
    expect(entry.durationSeconds, 12);
    expect(entry.sizeBytes, 3);
  });
}
