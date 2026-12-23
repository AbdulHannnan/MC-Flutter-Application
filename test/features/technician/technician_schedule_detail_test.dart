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
import 'package:microcare/src/features/technician/data/team_schedule_job.dart';
import 'package:microcare/src/features/technician/data/technician_api.dart';
import 'package:microcare/src/features/technician/data/technician_job.dart';
import 'package:microcare/src/features/technician/technician.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/welcome_gate.dart';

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
        teamName: 'Team A',
        customerName: 'Jane Doe',
        customerPhone: '0501234567',
        serviceType: 'Deep clean',
        addons: const ['Fridge'],
        location: 'Marina, Dubai',
        scheduledAt: '2026-12-24T09:00:00.000Z',
        assignedMembers: const ['Sami', 'Omar'],
        status: completed ? 'done' : 'scheduled',
        scheduleStatus: completed ? 'completed' : 'scheduled',
      );

  @override
  Future<List<TeamScheduleJob>> getTeamSchedule({
    required DateTime from,
    required DateTime to,
  }) async => [_job];

  @override
  Future<void> completeScheduledJob(String taskId) async {
    completeCalls++;
    completed = true;
  }

  // ── Unused by this screen ──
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

    // Mark done → server called, list refreshed, button relabelled + disabled.
    await tester.tap(find.text('Mark done'));
    await tester.pumpAndSettle();
    expect(api.completeCalls, 1);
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
