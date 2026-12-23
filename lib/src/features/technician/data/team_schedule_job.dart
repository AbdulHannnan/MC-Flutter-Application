// lib/src/features/technician/data/team_schedule_job.dart — one row of the
// technician's TEAM schedule, as surfaced from the CRM.
//
// This is the single job model the app's main list + detail use: GET
// /technician/schedule returns the full CRM job per row (customer, contact,
// service, add-ons, location, scheduledAt/bookingDateTime, team, assigned
// members, payment, invoice items / notes, status, scheduleStatus, taskId), and
// the detail screen shows all of it. Everything is display-only except the
// "mark done" action (PATCH /technician/schedule/:taskId/complete).
//
// The backend JSON isn't checked into this repo, so parsing is deliberately
// tolerant: each field accepts the common key spellings and empty-as-absent, and
// nested `payment` can arrive either as an object or as flat sibling fields.

import '../../../core/format/date_time.dart';
import '../../../models/money.dart';

/// One line on the job's invoice / quote (`invoiceItems[]`).
class InvoiceLine {
  /// What the line is for (service or add-on name / description).
  final String label;

  /// Quantity, when the row carries one (null ⇒ not shown).
  final int? quantity;

  /// Line amount, when present.
  final Money? amount;

  const InvoiceLine({required this.label, this.quantity, this.amount});

  factory InvoiceLine.fromJson(Map<String, dynamic> j) => InvoiceLine(
        label: _str(j['name'] ?? j['description'] ?? j['label'] ?? j['title']) ??
            'Item',
        quantity: _int(j['quantity'] ?? j['qty']),
        amount: _money(j['lineTotal'] ?? j['amount'] ?? j['total'] ?? j['price']),
      );
}

class TeamScheduleJob {
  /// The CRM task id this row came from — the stable key and the id the
  /// "complete" action is addressed to. (Not a booking id.)
  final String? taskId;

  // ── Who ──
  final String? teamName;
  final String? customerName;

  /// Customer contact details.
  final String? customerPhone;
  final String? customerEmail;

  /// The individual team members assigned (names), empty when unspecified.
  final List<String> assignedMembers;

  // ── What ──
  final String? serviceType;

  /// Add-on labels on the visit (empty when none).
  final List<String> addons;

  /// A human-readable location/address for the visit.
  final String? location;

  // ── When ──
  /// ISO datetime of the scheduled visit — the backend sends it as `scheduledAt`
  /// or `bookingDateTime`; we accept either.
  final String? scheduledAt;

  // ── Money ──
  final Money? paymentAmount;
  final String? paymentStatus;
  final String? paymentMethod;

  /// Invoice / quote line items (empty when none).
  final List<InvoiceLine> invoiceItems;

  /// Free-text notes on the job / invoice.
  final String? notes;

  // ── Status ──
  /// The CRM job status (e.g. "scheduled", "in_progress", "done"). Raw wire value.
  final String? status;

  /// The calendar/schedule status (e.g. "scheduled", "completed"). Raw wire value.
  final String? scheduleStatus;

  const TeamScheduleJob({
    this.taskId,
    this.teamName,
    this.customerName,
    this.customerPhone,
    this.customerEmail,
    this.assignedMembers = const [],
    this.serviceType,
    this.addons = const [],
    this.location,
    this.scheduledAt,
    this.paymentAmount,
    this.paymentStatus,
    this.paymentMethod,
    this.invoiceItems = const [],
    this.notes,
    this.status,
    this.scheduleStatus,
  });

  /// The LOCAL calendar day ("YYYY-MM-DD") this visit falls on, or null when the
  /// row carries no datetime (grouped under "Unscheduled").
  String? get localDay => scheduledAt == null || scheduledAt!.isEmpty
      ? null
      : toLocalIsoDate(scheduledAt!);

  /// A service label with a neutral fallback.
  String get serviceLabel =>
      (serviceType != null && serviceType!.isNotEmpty) ? serviceType! : 'Visit';

  /// Whether the job is already completed — the "mark done" action is then a
  /// no-op (disabled). True when either the CRM status or the calendar status
  /// reads done/completed.
  bool get isDone {
    bool done(String? s) {
      final v = s?.toLowerCase().trim();
      return v == 'done' || v == 'completed' || v == 'complete';
    }

    return done(status) || done(scheduleStatus);
  }

  factory TeamScheduleJob.fromJson(Map<String, dynamic> j) {
    final payment = j['payment'] is Map<String, dynamic>
        ? j['payment'] as Map<String, dynamic>
        : const <String, dynamic>{};

    return TeamScheduleJob(
      taskId: _str(j['taskId']),
      teamName: _str(j['teamName']),
      customerName: _str(j['customerName']),
      customerPhone:
          _str(j['customerPhone'] ?? j['contactPhone'] ?? j['phone']),
      customerEmail:
          _str(j['customerEmail'] ?? j['contactEmail'] ?? j['email']),
      assignedMembers: _stringList(j['assignedMembers']),
      serviceType: _str(j['serviceType']),
      addons: _stringList(j['addons']),
      location: _str(j['location'] ?? j['address']),
      scheduledAt: _str(j['scheduledAt']) ?? _str(j['bookingDateTime']),
      paymentAmount: _money(payment['amount'] ??
          payment['total'] ??
          payment['paid'] ??
          j['paymentAmount'] ??
          j['total']),
      paymentStatus: _str(payment['status'] ?? j['paymentStatus']),
      paymentMethod: _str(payment['method'] ?? j['paymentMethod']),
      invoiceItems: _invoiceItems(j['invoiceItems']),
      notes: _str(j['notes'] ?? j['invoiceNotes'] ?? payment['notes']),
      status: _str(j['status']),
      scheduleStatus: _str(j['scheduleStatus']),
    );
  }
}

/// A nullable string that treats empty/whitespace as absent.
String? _str(dynamic v) {
  if (v == null) return null;
  final s = v.toString().trim();
  return s.isEmpty ? null : s;
}

int? _int(dynamic v) {
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v.trim());
  return null;
}

/// A [Money] from a major-unit AED value, or null when absent/blank.
Money? _money(dynamic v) {
  if (v == null) return null;
  if (v is String && v.trim().isEmpty) return null;
  return Money.fromAed(v);
}

List<InvoiceLine> _invoiceItems(dynamic v) {
  if (v is! List) return const [];
  final out = <InvoiceLine>[];
  for (final e in v) {
    if (e is Map) out.add(InvoiceLine.fromJson(Map<String, dynamic>.from(e)));
  }
  return out;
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
