// lib/src/features/field_portal/video_support_io.dart — the NATIVE (Android/iOS)
// implementation of the video shim (TEMPORARY — see FIELD_PORTAL_REMOVAL.md).
//
// Selected by the conditional export in `video_support.dart` wherever `dart:io` is
// available. Owns every native-only dependency — video_thumbnail (on-device JPEG
// thumbnail), video_player (duration probe + playback surface) and chewie (the
// player controls) — so the web build never imports them.

import 'dart:io';
import 'dart:typed_data';

import 'package:chewie/chewie.dart';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import 'package:video_thumbnail/video_thumbnail.dart';

import '../../core/theme/colors.dart';

/// Generate a JPEG thumbnail for the video at [path], or null if it can't be made
/// (the caller then shows a generic video placeholder and still uploads the video).
Future<Uint8List?> generateVideoThumbnail(String path) async {
  try {
    return await VideoThumbnail.thumbnailData(
      video: path,
      imageFormat: ImageFormat.JPEG,
      maxWidth: 320,
      quality: 75,
    );
  } catch (_) {
    return null;
  }
}

/// Probe the video's duration by briefly initialising a player, or null on failure
/// (the caller treats an unknown duration as "can't validate" and skips the file).
Future<Duration?> probeVideoDuration(String path) async {
  final controller = VideoPlayerController.file(File(path));
  try {
    await controller.initialize();
    return controller.value.duration;
  } catch (_) {
    return null;
  } finally {
    await controller.dispose();
  }
}

/// Play the local video at [path] in a full-screen dialog with chewie controls.
/// Initialises before showing so the dialog opens on a ready player; disposes both
/// controllers on dismiss.
Future<void> playVideoDialog(BuildContext context, String path) async {
  final videoController = VideoPlayerController.file(File(path));
  try {
    await videoController.initialize();
  } catch (_) {
    await videoController.dispose();
    if (context.mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text("Couldn't play this video.")));
    }
    return;
  }
  if (!context.mounted) {
    await videoController.dispose();
    return;
  }

  final aspect = videoController.value.aspectRatio;
  final chewieController = ChewieController(
    videoPlayerController: videoController,
    autoPlay: true,
    looping: false,
    aspectRatio: aspect == 0 ? 16 / 9 : aspect,
  );

  await showDialog<void>(
    context: context,
    builder: (_) => Dialog(
      backgroundColor: AppColors.black,
      insetPadding: const EdgeInsets.all(12),
      child: AspectRatio(
        aspectRatio: aspect == 0 ? 16 / 9 : aspect,
        child: Chewie(controller: chewieController),
      ),
    ),
  );

  await videoController.pause();
  chewieController.dispose();
  await videoController.dispose();
}
