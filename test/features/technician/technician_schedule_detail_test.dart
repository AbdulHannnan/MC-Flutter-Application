// The CRM scheduled-job detail through the real app: a signed-in technician opens
// a job from the schedule, sees its full content, and marks it done. The schedule
// API + token store are faked (no network / keystore), the welcome gate is open.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:microcare/main.dart';
import 'package:microcare/src/app/app_router.dart';
import 'package:microcare/src/app/app_routes.dart';
import 'package:microcare/src/core/widgets/widgets.dart';
import 'package:microcare/src/features/technician/data/team_schedule_job.dart';
import 'package:microcare/src/features/technician/data/technician_api.dart';
import 'package:microcare/src/features/technician/data/technician_job.dart';
import 'package:microcare/src/features/technician/technician.dart';
import 'package:microcare/src/models/money.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/welcome_gate.dart';

/// 09:00 on the test machine's local wall-clock, serialised as an ISO instant,
/// so the derived close time lands at 11:00 local regardless of the host TZ.
final String _localStartIso =
    DateTime(2026, 12, 24, 9).toUtc().toIso8601String();

const _sami = Technician(
  id: 'tech_1',
  code: 'MC0001TEC',
  name: 'Sami Tech',
  username: 'sami',
  phone: null,
);

/// A fake whose one scheduled job flips to done when `complete` is called.
class _ScheduleTechApi implements TechnicianApi {
  bool completed = false;
  int completeCalls = 0;

  TeamScheduleJob get _job => TeamScheduleJob(
        taskId: 'task_1',
        jobNo: 'JOB-2026-001',
        teamName: 'Team A',
        customerName: 'Jane Doe',
        customerPhone: '0501234567',
        serviceType: 'Deep clean',
        addons: const ['Fridge'],
        location: 'Marina, Dubai',
        propertyType: 'Villa',
        clientNature: 'Residential',
        securityPass: 'Gate code 4455',
        additionalServices: 'Extra condenser clean',
        notes: 'Call on arrival',
        // 09:00 local start (TZ-independent via UTC round-trip) → close =
        // 09:00 + 90 (duration) + 30 (travel) = 11:00 local.
        scheduledAt: _localStartIso,
        duration: '1:30',
        totalPayment: Money.fromAed('350.00'),
        advanceReceived: Money.fromAed('100.00'),
        assignedMembers: const ['Sami', 'Omar'],
        status: completed ? 'done' : 'scheduled',
        scheduleStatus: completed ? 'completed' : 'scheduled',
      );

  @override
  Future<List<TeamScheduleJob>> getTeamSchedule({
    required DateTime from,
    required DateTime to,
  }) async => [_job];

  JobCompletion? lastCompletion;

  @override
  Future<void> completeScheduledJob(
      String taskId, JobCompletion completion) async {
    completeCalls++;
    lastCompletion = completion;
    completed = true;
  }

  // ── Unused by this screen ──
  @override
  Future<SecurityPass> securityPass(String taskId) async =>
      const SecurityPass();
  @override
  Future<TechnicianLoginResult> login({
    required String username,
    required String password,
  }) async =>
      const TechnicianLoginResult(token: 'jwt', technician: _sami);
  @override
  Future<Technician> me() async => _sami;
  @override
  Future<List<TechnicianJob>> jobs({String? status}) async => const [];
  @override
  Future<TechnicianJob> job(String id) async => throw UnimplementedError();
  @override
  Future<TechnicianJob> acknowledgeJob(String id) async =>
      throw UnimplementedError();
  @override
  Future<TechnicianJob> updateJobStatus(String id, JobStatus s) async =>
      throw UnimplementedError();
  @override
  Future<List<JobPhoto>> jobPhotos(String id) async => const [];
  @override
  Future<List<JobPhoto>> uploadPhotos(
          String id, PhotoKind kind, List<PhotoUpload> files) async =>
      const [];
}

Widget _app(TechnicianApi api) => ProviderScope(
      overrides: [
        skipWelcomeSplash,
        technicianTokenStoreProvider.overrideWithValue(
          InMemoryTechnicianTokenStore(token: 'jwt', technician: _sami),
        ),
        technicianApiProvider.overrideWithValue(api),
      ],
      child: const MicrocareApp(),
    );

GoRouter _routerOf(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(MicrocareApp)))
        .read(routerProvider);

void main() {
  testWidgets('schedule detail shows full CRM content and marks the job done',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    // Tall surface so every detail section is laid out (the list is lazy).
    tester.view.physicalSize = const Size(1200, 3200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final api = _ScheduleTechApi();

    await tester.pumpWidget(_app(api));
    await tester.pumpAndSettle();

    // Land on the schedule, tap the job → its detail.
    expect(find.text('Team schedule'), findsOneWidget);
    await tester.tap(find.text('Deep clean').first);
    await tester.pumpAndSettle();

    // Full CRM content is shown.
    expect(find.text('Job detail'), findsOneWidget); // app bar
    expect(find.text('Jane Doe'), findsOneWidget);
    expect(find.text('0501234567'), findsOneWidget);
    expect(find.text('Marina, Dubai'), findsOneWidget);
    expect(find.text('Sami, Omar'), findsOneWidget);
    expect(find.text('Mark done'), findsOneWidget);

    // The newly-added CRM fields render.
    expect(find.text('Job JOB-2026-001'), findsOneWidget);
    expect(find.text('Villa'), findsOneWidget);
    expect(find.text('Residential'), findsOneWidget);
    expect(find.text('Gate code 4455'), findsOneWidget);
    expect(find.text('Extra condenser clean'), findsOneWidget);
    expect(find.text('Call on arrival'), findsOneWidget);
    expect(find.text('350.00 AED'), findsOneWidget); // total
    expect(find.text('100.00 AED'), findsOneWidget); // advance received
    // Derived close time = start (09:00) + 90 + 30 = 11:00 local.
    expect(find.text('11:00 (incl. 30 min travel)'), findsOneWidget);

    // Mark done opens the completion dialog (not an immediate server call).
    await tester.tap(find.text('Mark done'));
    await tester.pumpAndSettle();
    expect(find.text('Complete job'), findsOneWidget);
    expect(api.completeCalls, 0);

    // Payment collection is required — completing without it shows an error.
    await tester.tap(find.widgetWithText(AppButton, 'Complete'));
    await tester.pumpAndSettle();
    expect(find.text('Choose how payment was collected.'), findsOneWidget);
    expect(api.completeCalls, 0);

    // Fill remarks, pick a payment method, then complete.
    await tester.enterText(
        find.widgetWithText(AppTextField, 'Anything to note for the office'),
        'Done and dusted');
    await tester.tap(find.byType(DropdownButton<PaymentCollection>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('POS Machine').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(AppButton, 'Complete'));
    await tester.pumpAndSettle();

    // Server called with the collected completion; list refreshed; button
    // relabelled + disabled.
    expect(api.completeCalls, 1);
    expect(api.lastCompletion!.remarks, 'Done and dusted');
    expect(api.lastCompletion!.clientNature, 'Residential'); // prefilled
    expect(api.lastCompletion!.paymentCollection, PaymentCollection.pos);
    expect(find.text('Job marked done.'), findsOneWidget); // snackbar
    expect(find.text('Completed'), findsOneWidget);
    expect(find.text('Mark done'), findsNothing);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a done job opens with the action already disabled', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final api = _ScheduleTechApi()..completed = true;

    await tester.pumpWidget(_app(api));
    await tester.pumpAndSettle();
    _routerOf(tester).go(AppRoutes.technicianScheduleJobOf('task_1'));
    await tester.pumpAndSettle();

    expect(find.text('Completed'), findsOneWidget);
    expect(find.text('Mark done'), findsNothing);

    await tester.pumpWidget(const SizedBox());
  });
}
