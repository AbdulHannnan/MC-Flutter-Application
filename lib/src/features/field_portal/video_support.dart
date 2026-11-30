// lib/src/features/field_portal/video_support.dart — the native-only video shim
// for the Field Job Portal (TEMPORARY — see FIELD_PORTAL_REMOVAL.md).
//
// Thumbnailing (video_thumbnail), duration probing + playback (video_player +
// chewie) all need `dart:io` and native plugins, which do NOT compile/run on the
// web. Target is native Android/iOS only, so we isolate that code in
// `video_support_io.dart` and provide a `video_support_stub.dart` for the web build.
// The conditional export picks the right one at compile time; callers always import
// THIS file and additionally guard calls behind `kIsWeb` at runtime.
export 'video_support_stub.dart' if (dart.library.io) 'video_support_io.dart';
