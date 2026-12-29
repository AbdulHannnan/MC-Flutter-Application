// lib/src/features/technician/data/technician.dart — the authenticated TECHNICIAN
// (staff) profile returned by the backend.
//
// Separate from the customer `AuthUser` (Clerk/mock): technicians are a distinct
// user type with their own backend JWT auth. This is the public, password-free
// shape the backend sends as `technician` on login and `/me`:
//   { id, code, name, username, phone, skills, location, avatarUrl, team }
// Login returns only the core identity fields; `/me` additionally carries the
// editable profile (skills / location / avatarUrl) and the read-only team(s). The
// new fields are all optional with safe defaults so a login-shaped payload — and
// the persisted cache from before they existed — still parses.

class Technician {
  /// Backend id (cuid) — what jobs are scoped to on the server.
  final String id;

  /// Human-readable code, e.g. "MC0001TEC".
  final String code;
  final String name;

  /// Login identifier.
  final String username;

  /// Optional contact number (editable on the profile screen).
  final String? phone;

  /// The technician's skills, as free-text tags (editable).
  final List<String> skills;

  /// Free-text base/location (editable).
  final String? location;

  /// A viewable URL for the avatar, or null when none is set.
  final String? avatarUrl;

  /// The team name(s) the technician belongs to (read-only). Parsed tolerantly
  /// from whatever shape the backend sends for `team` (a string, a list of
  /// strings, or objects carrying a `name`).
  final List<String> teamNames;

  const Technician({
    required this.id,
    required this.code,
    required this.name,
    required this.username,
    required this.phone,
    this.skills = const [],
    this.location,
    this.avatarUrl,
    this.teamNames = const [],
  });

  factory Technician.fromJson(Map<String, dynamic> json) => Technician(
        id: json['id'] as String,
        code: (json['code'] ?? '') as String,
        name: (json['name'] ?? '') as String,
        username: (json['username'] ?? '') as String,
        phone: json['phone'] as String?,
        skills: _parseStringList(json['skills']),
        location: (json['location'] as String?)?.trim().isEmpty ?? true
            ? null
            : json['location'] as String?,
        avatarUrl: (json['avatarUrl'] as String?)?.trim().isEmpty ?? true
            ? null
            : json['avatarUrl'] as String?,
        teamNames: _parseTeam(json['team'] ?? json['teamNames']),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'code': code,
        'name': name,
        'username': username,
        'phone': phone,
        'skills': skills,
        'location': location,
        'avatarUrl': avatarUrl,
        // Persist the already-flattened names; fromJson reads them back via the
        // list branch of _parseTeam.
        'team': teamNames,
      };

  /// A short label for greetings — the first word of the name, else the username.
  String get firstName {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return username;
    return trimmed.split(RegExp(r'\s+')).first;
  }

  /// Any non-empty skill tags, trimmed and de-duplicated, in order.
  static List<String> _parseStringList(dynamic value) {
    if (value is! List) return const [];
    final out = <String>[];
    for (final e in value) {
      final s = e?.toString().trim() ?? '';
      if (s.isNotEmpty && !out.contains(s)) out.add(s);
    }
    return out;
  }

  /// Flatten `team` into a list of display names, accepting a string, a list of
  /// strings, a `{name}` object, or a list of such objects.
  static List<String> _parseTeam(dynamic team) {
    String nameOf(dynamic e) {
      if (e is String) return e.trim();
      if (e is Map) return (e['name'] ?? e['teamName'] ?? '').toString().trim();
      return e?.toString().trim() ?? '';
    }

    final raw = team is List ? team.map(nameOf) : [nameOf(team)];
    final out = <String>[];
    for (final s in raw) {
      if (s.isNotEmpty && !out.contains(s)) out.add(s);
    }
    return out;
  }

  @override
  bool operator ==(Object other) =>
      other is Technician &&
      other.id == id &&
      other.code == code &&
      other.name == name &&
      other.username == username &&
      other.phone == phone &&
      other.location == location &&
      other.avatarUrl == avatarUrl &&
      _listEq(other.skills, skills) &&
      _listEq(other.teamNames, teamNames);

  @override
  int get hashCode => Object.hash(id, code, name, username, phone, location,
      avatarUrl, Object.hashAll(skills), Object.hashAll(teamNames));

  static bool _listEq(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
