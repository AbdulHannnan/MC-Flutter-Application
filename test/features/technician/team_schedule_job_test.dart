// TeamScheduleJob: the new CRM fields parse, and the derived close time
// (start + duration + 30 min travel) is computed from the free-text duration.

import 'package:flutter_test/flutter_test.dart';
import 'package:microcare/src/features/technician/data/team_schedule_job.dart';

void main() {
  group('parseDurationMinutes', () {
    test('clock-style H:MM', () {
      expect(parseDurationMinutes('1:30'), 90);
      expect(parseDurationMinutes('0:45'), 45);
      expect(parseDurationMinutes('2:00'), 120);
    });

    test('hours in words', () {
      expect(parseDurationMinutes('1.5 hrs'), 90);
      expect(parseDurationMinutes('2 hours'), 120);
      expect(parseDurationMinutes('1 hr'), 60);
    });

    test('minutes in words', () {
      expect(parseDurationMinutes('90 min'), 90);
      expect(parseDurationMinutes('90 mins'), 90);
      expect(parseDurationMinutes('45 minutes'), 45);
    });

    test('combined hours + minutes', () {
      expect(parseDurationMinutes('1 hr 30 min'), 90);
      expect(parseDurationMinutes('2 hours 15 mins'), 135);
    });

    test('a bare number is minutes', () {
      expect(parseDurationMinutes('90'), 90);
    });

    test('empty / null / unparseable fall back to 60', () {
      expect(parseDurationMinutes(null), 60);
      expect(parseDurationMinutes(''), 60);
      expect(parseDurationMinutes('   '), 60);
      expect(parseDurationMinutes('a while'), 60);
      expect(parseDurationMinutes('0'), 60); // zero isn't a usable duration
    });
  });

  group('closeTime', () {
    test('start + parsed duration + 30 min travel (local wall-clock)', () {
      // 09:00 local start, 90 min job → 09:00 + 90 + 30 = 11:00.
      final start = DateTime(2026, 12, 24, 9).toUtc().toIso8601String();
      final job = TeamScheduleJob(scheduledAt: start, duration: '1:30');
      final close = job.closeTime!;
      expect(close.hour, 11);
      expect(close.minute, 0);
    });

    test('defaults to 60 min job when duration is blank', () {
      // 09:00 + 60 + 30 = 10:30.
      final start = DateTime(2026, 12, 24, 9).toUtc().toIso8601String();
      final job = TeamScheduleJob(scheduledAt: start);
      final close = job.closeTime!;
      expect(close.hour, 10);
      expect(close.minute, 30);
    });

    test('is null when the job has no start time', () {
      expect(const TeamScheduleJob(duration: '1 hr').closeTime, isNull);
    });
  });

  group('fromJson', () {
    test('parses the new CRM fields and contact/remarks spellings', () {
      final job = TeamScheduleJob.fromJson(const {
        'taskId': 'task_1',
        'jobNo': 'JOB-2026-001',
        'mobile': '0501234567',
        'propertyType': 'Villa',
        'clientNature': 'Residential',
        'securityPass': 'Gate code 4455',
        'additionalServices': 'Extra condenser clean',
        'remarks': 'Call on arrival',
        'duration': '2 hours',
        'totalPayment': '350.00',
        'advanceReceived': '100.00',
      });

      expect(job.jobNo, 'JOB-2026-001');
      expect(job.customerPhone, '0501234567'); // `mobile` spelling
      expect(job.propertyType, 'Villa');
      expect(job.clientNature, 'Residential');
      expect(job.securityPass, 'Gate code 4455');
      expect(job.additionalServices, 'Extra condenser clean');
      expect(job.notes, 'Call on arrival'); // `remarks` spelling
      expect(job.duration, '2 hours');
      expect(job.durationMinutes, 120);
      expect(job.totalPayment!.amountMinor, 35000);
      expect(job.advanceReceived!.amountMinor, 10000);
    });

    test('new fields default to null when absent', () {
      final job = TeamScheduleJob.fromJson(const {'taskId': 'task_1'});
      expect(job.jobNo, isNull);
      expect(job.propertyType, isNull);
      expect(job.clientNature, isNull);
      expect(job.securityPass, isNull);
      expect(job.securityPassPdfKey, isNull);
      expect(job.securityPassImageKey, isNull);
      expect(job.additionalServices, isNull);
      expect(job.totalPayment, isNull);
      expect(job.advanceReceived, isNull);
      expect(job.durationMinutes, 60); // default
      expect(job.acService, isNull);
      expect(job.acPropertyType, isNull);
      expect(job.acUnits, isNull);
      expect(job.hasAcDetails, isFalse);
    });

    test('parses AC-specific fields', () {
      final job = TeamScheduleJob.fromJson(const {
        'taskId': 'task_1',
        'serviceType': 'AC Maintenance',
        'acService': 'Duct cleaning',
        'acPropertyType': 'Apartment',
        'acUnits': 3,
      });
      expect(job.acService, 'Duct cleaning');
      expect(job.acPropertyType, 'Apartment');
      expect(job.acUnits, 3);
      expect(job.hasAcDetails, isTrue);
    });

    test('acUnits accepts a numeric string', () {
      final job = TeamScheduleJob.fromJson(const {
        'taskId': 'task_1',
        'acUnits': '2',
      });
      expect(job.acUnits, 2);
      expect(job.hasAcDetails, isTrue);
    });
  });

  group('hasSecurityPass', () {
    TeamScheduleJob job(Map<String, dynamic> extra) =>
        TeamScheduleJob.fromJson({'taskId': 't', ...extra});

    test('affirmative flag or any non-negative free text ⇒ true', () {
      expect(job({'securityPass': 'Yes'}).hasSecurityPass, isTrue);
      expect(job({'securityPass': 'Gate code 4455'}).hasSecurityPass, isTrue);
    });

    test('a document key signals a pass even without the flag', () {
      expect(job({'securityPassPdfKey': 'passes/t.pdf'}).hasSecurityPass, isTrue);
      expect(
          job({'securityPassImageKey': 'passes/t.jpg'}).hasSecurityPass, isTrue);
    });

    test('absent / negative flag with no keys ⇒ false', () {
      expect(job(const {}).hasSecurityPass, isFalse);
      expect(job({'securityPass': 'No'}).hasSecurityPass, isFalse);
      expect(job({'securityPass': 'none'}).hasSecurityPass, isFalse);
    });
  });
}
