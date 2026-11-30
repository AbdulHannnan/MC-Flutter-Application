// Unit tests for the Field Job Portal submit payload (TEMPORARY feature — see
// FIELD_PORTAL_REMOVAL.md). Guards the exact multipart contract the `field-jobs`
// function reads: the draft `id`, text fields month/team/sequence/technicianName,
// the beforePhotos / afterPhotos IMAGE file arrays, and the beforeVideos /
// afterVideos JSON metadata for already-uploaded videos. If these drift, the real
// submit silently breaks.

import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:microcare/src/features/field_portal/data/field_job_api.dart';
import 'package:microcare/src/features/field_portal/field_job_form.dart';
import 'package:microcare/src/features/field_portal/field_media.dart';
import 'package:microcare/src/features/technician/data/technician_api.dart'
    show PhotoUpload;

PhotoUpload _img(String name) =>
    PhotoUpload(bytes: const [1, 2, 3], filename: name, contentType: 'image/jpeg');

VideoMeta _vid(String key) => VideoMeta(
      key: key,
      thumbnailKey: '$key.thumb',
      durationSeconds: 42,
      sizeBytes: 12345,
    );

Map<String, String> _textFields(FormData form) =>
    {for (final e in form.fields) e.key: e.value};

Map<String, int> _fileCounts(FormData form) {
  final byField = <String, int>{};
  for (final e in form.files) {
    byField[e.key] = (byField[e.key] ?? 0) + 1;
  }
  return byField;
}

void main() {
  group('buildFieldJobFormData — image-only (unchanged path)', () {
    final form = buildFieldJobFormData(
      id: 'job-uuid-1',
      month: FieldMonth.november,
      team: FieldTeam.b,
      sequence: 5,
      technicianName: 'Sami Tech',
      before: [_img('b1.jpg'), _img('b2.jpg')],
      after: [_img('a1.jpg')],
    );

    test('sends id, month(1-based), team letter, sequence, name — and nothing else', () {
      final fields = _textFields(form);
      expect(fields['id'], 'job-uuid-1');
      expect(fields['month'], '11');
      expect(fields['team'], 'B');
      expect(fields['sequence'], '5');
      expect(fields['technicianName'], 'Sami Tech');
      // No video fields when there are no videos; no prices/userId leak.
      expect(fields.keys.toSet(),
          {'id', 'month', 'team', 'sequence', 'technicianName'});
    });

    test('images go under beforePhotos / afterPhotos with the right counts', () {
      final counts = _fileCounts(form);
      expect(counts['beforePhotos'], 2);
      expect(counts['afterPhotos'], 1);
      expect(counts.keys.toSet(), {'beforePhotos', 'afterPhotos'});
    });
  });

  group('buildFieldJobFormData — video-only', () {
    final form = buildFieldJobFormData(
      id: 'job-uuid-2',
      month: FieldMonth.january,
      team: FieldTeam.a,
      sequence: 1,
      technicianName: 'T',
      before: const [],
      after: const [],
      beforeVideos: [_vid('job-uuid-2/before/videos/v1.mp4')],
      afterVideos: [_vid('job-uuid-2/after/videos/v2.mov')],
    );

    test('no image file parts', () {
      expect(form.files, isEmpty);
    });

    test('beforeVideos / afterVideos carry the metadata JSON', () {
      final fields = _textFields(form);
      expect(fields.containsKey('beforeVideos'), isTrue);
      expect(fields.containsKey('afterVideos'), isTrue);

      final before = jsonDecode(fields['beforeVideos']!) as List;
      expect(before, hasLength(1));
      final v = before.first as Map<String, dynamic>;
      expect(v['key'], 'job-uuid-2/before/videos/v1.mp4');
      expect(v['mediaType'], 'video');
      expect(v['thumbnailKey'], 'job-uuid-2/before/videos/v1.mp4.thumb');
      expect(v['durationSeconds'], 42);
      expect(v['sizeBytes'], 12345);
    });
  });

  group('buildFieldJobFormData — mixed before + after', () {
    final form = buildFieldJobFormData(
      id: 'job-uuid-3',
      month: FieldMonth.march,
      team: FieldTeam.c,
      sequence: 9,
      technicianName: 'Mixed',
      before: [_img('b1.jpg')],
      after: [_img('a1.jpg'), _img('a2.jpg')],
      beforeVideos: [_vid('job-uuid-3/before/videos/v1.mp4')],
      afterVideos: [
        _vid('job-uuid-3/after/videos/v2.webm'),
        _vid('job-uuid-3/after/videos/v3.mp4'),
      ],
    );

    test('images and videos coexist with the right counts', () {
      final counts = _fileCounts(form);
      expect(counts['beforePhotos'], 1);
      expect(counts['afterPhotos'], 2);

      final fields = _textFields(form);
      expect((jsonDecode(fields['beforeVideos']!) as List), hasLength(1));
      expect((jsonDecode(fields['afterVideos']!) as List), hasLength(2));
    });

    test('a video meta omits thumbnailKey when null', () {
      final f = buildFieldJobFormData(
        id: 'job-uuid-4',
        month: FieldMonth.april,
        team: FieldTeam.d,
        sequence: 2,
        technicianName: 'N',
        before: const [],
        after: const [],
        beforeVideos: const [
          VideoMeta(
              key: 'job-uuid-4/before/videos/v.mp4',
              thumbnailKey: null,
              durationSeconds: 10,
              sizeBytes: 5),
        ],
      );
      final v = (jsonDecode(_textFields(f)['beforeVideos']!) as List).first
          as Map<String, dynamic>;
      expect(v.containsKey('thumbnailKey'), isFalse);
    });
  });

  group('videoUploadUrlBody', () {
    test('sends jobId, phase, contentType (function reads it) + ext', () {
      final body = videoUploadUrlBody(
        jobId: 'job-uuid-1',
        phase: 'before',
        contentType: 'video/mp4',
        ext: 'mp4',
      );
      expect(body, {
        'jobId': 'job-uuid-1',
        'phase': 'before',
        'contentType': 'video/mp4',
        'ext': 'mp4',
      });
    });
  });

  group('SubmittedFieldJob.fromJson', () {
    test('reads id + generatedNumber', () {
      final s = SubmittedFieldJob.fromJson(
          {'id': 'uuid-1', 'generatedNumber': 'MC-11-B-005'});
      expect(s.id, 'uuid-1');
      expect(s.generatedNumber, 'MC-11-B-005');
    });

    test('tolerates missing fields', () {
      final s = SubmittedFieldJob.fromJson(const {});
      expect(s.id, '');
      expect(s.generatedNumber, '');
    });
  });
}
