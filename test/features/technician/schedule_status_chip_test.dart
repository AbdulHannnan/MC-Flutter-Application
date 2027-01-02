// scheduleStatusTone: the CRM's two raw status strings map to the right colour
// family, taking the most significant signal and humanising the label.

import 'package:flutter_test/flutter_test.dart';
import 'package:microcare/src/features/technician/widgets/schedule_status_chip.dart';

void main() {
  group('scheduleStatusTone', () {
    test('pending / assigned / scheduled → pending (blue/neutral)', () {
      expect(scheduleStatusTone('pending'), ScheduleStatusTone.pending);
      expect(scheduleStatusTone('ASSIGNED'), ScheduleStatusTone.pending);
      expect(scheduleStatusTone('scheduled'), ScheduleStatusTone.pending);
    });

    test('in progress variants → inProgress (amber)', () {
      expect(scheduleStatusTone('in_progress'), ScheduleStatusTone.inProgress);
      expect(scheduleStatusTone('In Progress'), ScheduleStatusTone.inProgress);
      expect(scheduleStatusTone('started'), ScheduleStatusTone.inProgress);
    });

    test('done / completed → done (green)', () {
      expect(scheduleStatusTone('done'), ScheduleStatusTone.done);
      expect(scheduleStatusTone('completed'), ScheduleStatusTone.done);
    });

    test('cancelled → cancelled (red)', () {
      expect(scheduleStatusTone('cancelled'), ScheduleStatusTone.cancelled);
      expect(scheduleStatusTone('Canceled'), ScheduleStatusTone.cancelled);
    });

    test('unknown / empty → neutral', () {
      expect(scheduleStatusTone('whatever'), ScheduleStatusTone.neutral);
      expect(scheduleStatusTone(null), ScheduleStatusTone.neutral);
      expect(scheduleStatusTone(''), ScheduleStatusTone.neutral);
    });

    test('takes the most significant of the two signals', () {
      // scheduleStatus done outranks a still-scheduled job status.
      expect(scheduleStatusTone('scheduled', 'completed'),
          ScheduleStatusTone.done);
      // cancelled outranks everything.
      expect(scheduleStatusTone('in_progress', 'cancelled'),
          ScheduleStatusTone.cancelled);
      // a neutral/unknown value defers to the recognised one.
      expect(scheduleStatusTone('mystery', 'scheduled'),
          ScheduleStatusTone.pending);
    });
  });

  group('humaniseStatus', () {
    test('turns a wire token into a readable label', () {
      expect(humaniseStatus('in_progress'), 'In progress');
      expect(humaniseStatus('scheduled'), 'Scheduled');
      expect(humaniseStatus('DONE'), 'Done');
    });
  });
}
