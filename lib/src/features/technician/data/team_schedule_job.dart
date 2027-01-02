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

  /// The CRM job number — a human-facing reference for the job, when present.
  final String? jobNo;

  // ── Who ──
  final String? teamName;
  final String? customerName;

  /// Customer contact details. The CRM sends the contact number as `mobile`
  /// (older spellings `customerPhone`/`contactPhone`/`phone` are still accepted).
  final String? customerPhone;
  final String? customerEmail;

  /// The individual team members assigned (names), empty when unspecified.
  final List<String> assignedMembers;

  // ── What ──
  final String? serviceType;

  /// AC-specific detail the CRM attaches when the job is an AC service — the
  /// chosen AC service, the property type it applies to, and the unit count.
  /// Any may be absent; their presence is what marks a job as "AC" in the UI.
  final String? acService;
  final String? acPropertyType;
  final int? acUnits;

  /// Add-on labels on the visit (empty when none).
  final List<String> addons;

  /// A human-readable location/address for the visit.
  final String? location;

  /// Property type (e.g. "Apartment", "Villa"), when present.
  final String? propertyType;

  /// The nature of the client (e.g. "Residential", "Commercial"), raw CRM value.
  final String? clientNature;

  /// Building/security access pass info the technician needs, when present. On
  /// the current CRM this reads "Yes"/"No"; older rows carry free text.
  final String? securityPass;

  /// Storage keys for the uploaded security-pass document, when a pass exists.
  /// Their presence alone signals a pass (the [securityPass] flag may just read
  /// "Yes"); the viewable URLs are fetched on demand from the security-pass
  /// endpoint, not carried on the schedule row.
  final String? securityPassPdfKey;
  final String? securityPassImageKey;

  /// Free-text "additional services" requested on the job, when present.
  final String? additionalServices;

  // ── When ──
  /// ISO datetime of the scheduled visit — the backend sends it as `scheduledAt`
  /// or `bookingDateTime`; we accept either.
  final String? scheduledAt;

  /// The job duration as the CRM stores it — FREE TEXT (e.g. "1:30", "2 hours",
  /// "90 min"). Parsed to minutes by [durationMinutes]; drives [closeTime].
  final String? duration;

  // ── Money ──
  final Money? paymentAmount;
  final String? paymentStatus;
  final String? paymentMethod;

  /// The total job payment and the advance already received, when present.
  final Money? totalPayment;
  final Money? advanceReceived;

  /// Invoice / quote line items (empty when none).
  final List<InvoiceLine> invoiceItems;

  /// Free-text remarks / notes on the job (CRM `remarks`, or invoice notes).
  final String? notes;

  // ── Status ──
  /// The CRM job status (e.g. "scheduled", "in_progress", "done"). Raw wire value.
  final String? status;

  /// The calendar/schedule status (e.g. "scheduled", "completed"). Raw wire value.
  final String? scheduleStatus;

  const TeamScheduleJob({
    this.taskId,
    this.jobNo,
    this.teamName,
    this.customerName,
    this.customerPhone,
    this.customerEmail,
    this.assignedMembers = const [],
    this.serviceType,
    this.acService,
    this.acPropertyType,
    this.acUnits,
    this.addons = const [],
    this.location,
    this.propertyType,
    this.clientNature,
    this.securityPass,
    this.securityPassPdfKey,
    this.securityPassImageKey,
    this.additionalServices,
    this.scheduledAt,
    this.duration,
    this.paymentAmount,
    this.paymentStatus,
    this.paymentMethod,
    this.totalPayment,
    this.advanceReceived,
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

  /// Whether this job has a security pass worth surfacing — either an uploaded
  /// document (the keys are present) or an affirmative [securityPass] flag
  /// ("Yes", or any non-negative free text). "No"/blank ⇒ no pass.
  bool get hasSecurityPass {
    if (securityPassPdfKey != null || securityPassImageKey != null) return true;
    final s = securityPass?.toLowerCase().trim();
    if (s == null || s.isEmpty) return false;
    return s != 'no' && s != 'none' && s != 'false' && s != 'n' && s != '0';
  }

  /// A service label with a neutral fallback.
  String get serviceLabel =>
      (serviceType != null && serviceType!.isNotEmpty) ? serviceType! : 'Visit';

  /// Whether the job carries AC-specific detail worth its own sub-block (any of
  /// the AC service / property type / unit count is present).
  bool get hasAcDetails =>
      acService != null || acPropertyType != null || acUnits != null;

  /// The job's [duration] parsed to whole minutes (default 60 when blank or
  /// unparseable). See [parseDurationMinutes].
  int get durationMinutes => parseDurationMinutes(duration);

  /// The derived CLOSE time (not a wire field): start + job duration + 30 min of
  /// travel, in the device's LOCAL wall-clock. Null when the job has no start
  /// time. Start is [scheduledAt] (which already falls back to `bookingDateTime`).
  DateTime? get closeTime {
    final iso = scheduledAt;
    if (iso == null || iso.isEmpty) return null;
    final start = DateTime.tryParse(iso)?.toLocal();
    if (start == null) return null;
    return start.add(Duration(minutes: durationMinutes + 30));
  }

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
      jobNo: _str(j['jobNo'] ?? j['jobNumber']),
      teamName: _str(j['teamName']),
      customerName: _str(j['customerName']),
      customerPhone: _str(
          j['mobile'] ?? j['customerPhone'] ?? j['contactPhone'] ?? j['phone']),
      customerEmail:
          _str(j['customerEmail'] ?? j['contactEmail'] ?? j['email']),
      assignedMembers: _stringList(j['assignedMembers']),
      serviceType: _str(j['serviceType']),
      acService: _str(j['acService']),
      acPropertyType: _str(j['acPropertyType']),
      acUnits: _int(j['acUnits']),
      addons: _stringList(j['addons']),
      location: _str(j['location'] ?? j['address']),
      propertyType: _str(j['propertyType']),
      clientNature: _str(j['clientNature']),
      securityPass: _str(j['securityPass']),
      securityPassPdfKey: _str(j['securityPassPdfKey']),
      securityPassImageKey: _str(j['securityPassImageKey']),
      additionalServices: _str(j['additionalServices']),
      scheduledAt: _str(j['scheduledAt']) ?? _str(j['bookingDateTime']),
      duration: _str(j['duration']),
      paymentAmount: _money(payment['amount'] ??
          payment['total'] ??
          payment['paid'] ??
          j['paymentAmount'] ??
          j['total']),
      paymentStatus: _str(payment['status'] ?? j['paymentStatus']),
      paymentMethod: _str(payment['method'] ?? j['paymentMethod']),
      totalPayment: _money(j['totalPayment']),
      advanceReceived: _money(j['advanceReceived']),
      invoiceItems: _invoiceItems(j['invoiceItems']),
      notes: _str(j['remarks'] ?? j['notes'] ?? j['invoiceNotes'] ??
          payment['notes']),
      status: _str(j['status']),
      scheduleStatus: _str(j['scheduleStatus']),
    );
  }
}

/// Parse the CRM's FREE-TEXT job duration into whole minutes, defaulting to 60
/// when the text is empty or can't be understood. Handles the shapes the CRM is
/// known to emit:
///   • "1:30"                → 90   (clock-style H:MM → hours×60 + minutes)
///   • "1.5 hrs" / "2 hours" / "1 hr" → hours × 60
///   • "90 min" / "90 mins"  → minutes
///   • "1 hr 30 min"         → hours×60 + minutes
///   • "90"                  → 90   (a bare number is minutes)
/// Pure + total (never throws) so it's safe on the UI path and unit-testable.
int parseDurationMinutes(String? raw) {
  const fallback = 60;
  final s = raw?.trim().toLowerCase();
  if (s == null || s.isEmpty) return fallback;

  // Clock-style "H:MM" → hours×60 + minutes.
  final colon = RegExp(r'^(\d+):(\d{1,2})$').firstMatch(s);
  if (colon != null) {
    return int.parse(colon.group(1)!) * 60 + int.parse(colon.group(2)!);
  }

  // An hours component ("1.5 hrs", "2 hours", "1 hr") and/or a minutes component
  // ("30 min", "90 mins") anywhere in the text — summed, so "1 hr 30 min" works.
  final hours = RegExp(r'(\d+(?:\.\d+)?)\s*(?:hrs?|hours?)\b').firstMatch(s);
  final mins = RegExp(r'(\d+)\s*(?:mins?|minutes?)\b').firstMatch(s);
  if (hours != null || mins != null) {
    var total = 0.0;
    if (hours != null) total += double.parse(hours.group(1)!) * 60;
    if (mins != null) total += double.parse(mins.group(1)!);
    final rounded = total.round();
    return rounded > 0 ? rounded : fallback;
  }

  // A bare number → minutes.
  final bare = RegExp(r'^(\d+(?:\.\d+)?)$').firstMatch(s);
  if (bare != null) {
    final rounded = double.parse(bare.group(1)!).round();
    return rounded > 0 ? rounded : fallback;
  }

  return fallback;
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
