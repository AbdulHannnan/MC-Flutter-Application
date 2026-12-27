// lib/src/features/technician/data/video_support_stub.dart — the WEB fallback for
// the native-only video shim.
//
// On web the "Add Video" action is hidden (video capture targets native only), so
// these are never reached — they exist solely so the web build compiles without
// pulling in `dart:io`, video_player, chewie or video_thumbnail.

import 'dart:typed_data';

import 'package:flutter/widgets.dart';

/// No-op on web: no on-device thumbnailing.
Future<Uint8List?> generateVideoThumbnail(String path) async => null;

/// No-op on web: duration can't be probed here.
Future<Duration?> probeVideoDuration(String path) async => null;

/// No-op on web: in-app playback is native only.
Future<void> playVideoDialog(BuildContext context, String path) async {}
