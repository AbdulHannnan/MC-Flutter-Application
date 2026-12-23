// lib/src/features/technician/data/team_schedule_job.dart — one row of the
// technician's TEAM schedule, as surfaced from the CRM.
//
// Distinct from [TechnicianJob] (the technician's own assigned booking queue):
// these come from GET /technician/schedule and describe a CRM-scheduled visit for
// the technician's team — who is going, for whom, what service, and when. The
// shape mirrors the backend row: teamName, customerName, serviceType, addons,
// location, status, scheduledAt / bookingDateTime, assignedMembers, taskId.
//
// READ-ONLY: this feature only displays the schedule; `status` is kept as the raw
// CRM wire string (no local lifecycle enum) since the vocabulary is the CRM's.

import '../../../core/format/date_time.dart';

class TeamScheduleJob {
  /// The CRM task id this row came from (stable key; not a booking id).
  final String? taskId;

  /// The team assigned to the visit, e.g. "Team A".
  final String? teamName;
  final String? customerName;
  final String? serviceType;

  /// Add-on labels on the visit (empty when none).
  final List<String> addons;

  /// A human-readable location/address for the visit.
  final String? location;

  /// The raw CRM status string (e.g. "scheduled", "in_progress"). Displayed as-is.
  final String? status;

  /// ISO datetime of the scheduled visit — the backend sends it as `scheduledAt`
  /// or `bookingDateTime`; we accept either.
  final String? scheduledAt;

  /// The individual team members assigned (names), empty when unspecified.
  final List<String> assignedMembers;

  const TeamScheduleJob({
    this.taskId,
    this.teamName,
    this.customerName,
    this.serviceType,
    this.addons = const [],
    this.location,
    this.status,
    this.scheduledAt,
    this.assignedMembers = const [],
  });

  /// The LOCAL calendar day ("YYYY-MM-DD") this visit falls on, or null when the
  /// row carries no datetime (grouped under "Unscheduled").
  String? get localDay =>
      scheduledAt == null || scheduledAt!.isEmpty ? null : toLocalIsoDate(scheduledAt!);

  /// A service label with a neutral fallback.
  String get serviceLabel =>
      (serviceType != null && serviceType!.isNotEmpty) ? serviceType! : 'Visit';

  factory TeamScheduleJob.fromJson(Map<String, dynamic> j) => TeamScheduleJob(
        taskId: _str(j['taskId']),
        teamName: _str(j['teamName']),
        customerName: _str(j['customerName']),
        serviceType: _str(j['serviceType']),
        addons: _stringList(j['addons']),
        location: _str(j['location']),
        status: _str(j['status']),
        scheduledAt: _str(j['scheduledAt']) ?? _str(j['bookingDateTime']),
        assignedMembers: _stringList(j['assignedMembers']),
      );
}

/// A nullable string that treats empty/whitespace as absent.
String? _str(dynamic v) {
  if (v == null) return null;
  final s = v.toString().trim();
  return s.isEmpty ? null : s;
}

/// Coerce an unknown JSON value into a list of display strings. Accepts a plain
/// list of strings, a list of `{name|label}` objects, or a single string.
List<String> _stringList(dynamic v) {
  if (v == null) return const [];
  if (v is String) {
    final s = v.trim();
    return s.isEmpty ? const [] : [s];
  }
  if (v is List) {
    return v
        .map((e) {
          if (e is Map) {
            return _str(e['name'] ?? e['label'] ?? e['title']);
          }
          return _str(e);
        })
        .whereType<String>()
        .toList();
  }
  return const [];
}
