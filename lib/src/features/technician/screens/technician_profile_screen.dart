// lib/src/features/technician/screens/technician_profile_screen.dart — the
// technician's own PROFILE: view the read-only identity (name / username / team)
// and edit the mutable fields (avatar photo, skills, location, phone).
//
// Reads GET /technician/me via [technicianProfileProvider]. Editable fields save
// with PATCH /technician/me (the Save button); the avatar is its own immediate
// action (pick → avatar-upload-url → PUT → PATCH avatarKey). After any write the
// profile is re-fetched (`/me`) and the session's cached profile refreshed so the
// rest of the app stays in sync.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/theme.dart';
import '../../../core/widgets/widgets.dart';
import '../data/technician.dart';
import '../data/technician_profile_api.dart';
import '../technician_session.dart';

class TechnicianProfileScreen extends ConsumerWidget {
  const TechnicianProfileScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(technicianProfileProvider);

    return Scaffold(
      appBar: AppBar(
        title: const AppText('Profile', variant: AppTextVariant.subheading),
      ),
      body: SafeArea(
        child: profile.when(
          loading: () => const LoadingState(),
          error: (_, _) => ErrorState(
            onRetry: () => ref.invalidate(technicianProfileProvider),
          ),
          // Seed the editor once from the first load; it re-reads the provider for
          // the read-only + avatar display so later refreshes show through.
          data: (technician) => _ProfileForm(initial: technician),
        ),
      ),
    );
  }
}

class _ProfileForm extends ConsumerStatefulWidget {
  const _ProfileForm({required this.initial});

  final Technician initial;

  @override
  ConsumerState<_ProfileForm> createState() => _ProfileFormState();
}

class _ProfileFormState extends ConsumerState<_ProfileForm> {
  final _picker = ImagePicker();
  late final TextEditingController _phone;
  late final TextEditingController _location;
  final _skillController = TextEditingController();

  late List<String> _skills;

  bool _saving = false;
  bool _uploadingAvatar = false;
  String? _phoneError;

  @override
  void initState() {
    super.initState();
    _phone = TextEditingController(text: widget.initial.phone ?? '');
    _location = TextEditingController(text: widget.initial.location ?? '');
    _skills = [...widget.initial.skills];
  }

  @override
  void dispose() {
    _phone.dispose();
    _location.dispose();
    _skillController.dispose();
    super.dispose();
  }

  // ── Skills editing ───────────────────────────────────────────────────────────

  void _addSkill() {
    final value = _skillController.text.trim();
    if (value.isEmpty) return;
    if (!_skills.contains(value)) {
      setState(() => _skills.add(value));
    }
    _skillController.clear();
  }

  void _removeSkill(String skill) => setState(() => _skills.remove(skill));

  // ── Validation ───────────────────────────────────────────────────────────────

  /// Phone is optional; when present it must look like a real number (digits, with
  /// optional leading + and spaces/dashes). Returns an error message, or null.
  String? _validatePhone(String raw) {
    final phone = raw.trim();
    if (phone.isEmpty) return null;
    if (!RegExp(r'^\+?[0-9][0-9 \-]{6,19}$').hasMatch(phone)) {
      return 'Enter a valid phone number.';
    }
    return null;
  }

  // ── Save (editable text fields) ───────────────────────────────────────────────

  Future<void> _save() async {
    final phoneError = _validatePhone(_phone.text);
    setState(() => _phoneError = phoneError);
    if (phoneError != null) return;

    setState(() => _saving = true);
    try {
      await ref.read(technicianProfileApiProvider).updateProfile(
            phone: _phone.text.trim(),
            location: _location.text.trim(),
            skills: _skills,
          );
      await _refreshAfterWrite();
      if (!mounted) return;
      _toast('Profile saved.');
    } on ApiException catch (e) {
      if (!mounted) return;
      _toast(e.message);
    } catch (_) {
      if (!mounted) return;
      _toast("Couldn't save your profile. Please try again.");
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  // ── Avatar (its own immediate action) ─────────────────────────────────────────

  Future<void> _changeAvatar() async {
    final XFile? picked = await _picker.pickImage(
      source: ImageSource.gallery,
      imageQuality: 80,
      maxWidth: 1024,
      maxHeight: 1024,
    );
    if (picked == null) return;

    final bytes = await picked.readAsBytes();
    final contentType = _imageContentType(picked);
    final ext = _imageExt(picked.name, contentType);

    setState(() => _uploadingAvatar = true);
    try {
      final api = ref.read(technicianProfileApiProvider);
      final key = await api.uploadAvatar(
        bytes: bytes,
        ext: ext,
        contentType: contentType,
      );
      await api.updateProfile(avatarKey: key);
      await _refreshAfterWrite();
      if (!mounted) return;
      _toast('Photo updated.');
    } on ApiException catch (e) {
      if (!mounted) return;
      _toast(e.message);
    } catch (_) {
      if (!mounted) return;
      _toast("Couldn't update your photo. Please try again.");
    } finally {
      if (mounted) setState(() => _uploadingAvatar = false);
    }
  }

  /// Re-fetch `/me` (refreshes this screen's read-only + avatar display) and push
  /// the fresh profile into the session cache.
  Future<void> _refreshAfterWrite() async {
    ref.invalidate(technicianProfileProvider);
    final fresh = await ref.read(technicianProfileProvider.future);
    await ref.read(technicianSessionProvider.notifier).cacheProfile(fresh);
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  static String _imageContentType(XFile x) {
    final mime = x.mimeType;
    if (mime != null && mime.startsWith('image/')) return mime;
    final name = x.name.toLowerCase();
    if (name.endsWith('.png')) return 'image/png';
    if (name.endsWith('.webp')) return 'image/webp';
    if (name.endsWith('.heic')) return 'image/heic';
    if (name.endsWith('.heif')) return 'image/heif';
    return 'image/jpeg';
  }

  static String _imageExt(String name, String contentType) {
    final dot = name.lastIndexOf('.');
    if (dot != -1 && dot < name.length - 1) {
      return name.substring(dot + 1).toLowerCase();
    }
    return switch (contentType) {
      'image/png' => 'png',
      'image/webp' => 'webp',
      'image/heic' => 'heic',
      'image/heif' => 'heif',
      _ => 'jpg',
    };
  }

  @override
  Widget build(BuildContext context) {
    // Read-only identity + avatar come from the live provider so a refresh after a
    // write shows through; editable fields are owned by the controllers above.
    final technician =
        ref.watch(technicianProfileProvider).value ?? widget.initial;

    return ListView(
      padding: const EdgeInsets.all(AppSpacing.lg),
      children: [
        _AvatarHeader(
          technician: technician,
          uploading: _uploadingAvatar,
          onChange: _uploadingAvatar ? null : _changeAvatar,
        ),
        const SizedBox(height: AppSpacing.xl),

        // ── Read-only identity ──
        const _SectionLabel('Account'),
        const SizedBox(height: AppSpacing.sm),
        _ReadOnlyField(label: 'Name', value: technician.name),
        const SizedBox(height: AppSpacing.md),
        _ReadOnlyField(label: 'Username', value: technician.username),
        const SizedBox(height: AppSpacing.md),
        _ReadOnlyField(
          label: technician.teamNames.length > 1 ? 'Teams' : 'Team',
          value: technician.teamNames.isEmpty
              ? '—'
              : technician.teamNames.join(', '),
        ),
        const SizedBox(height: AppSpacing.xl),

        // ── Editable ──
        const _SectionLabel('Details'),
        const SizedBox(height: AppSpacing.sm),
        AppTextField(
          label: 'Phone',
          controller: _phone,
          hintText: 'e.g. +971 50 123 4567',
          keyboardType: TextInputType.phone,
          textInputAction: TextInputAction.next,
          errorText: _phoneError,
          onChanged: (_) {
            if (_phoneError != null) setState(() => _phoneError = null);
          },
        ),
        const SizedBox(height: AppSpacing.md),
        AppTextField(
          label: 'Location',
          controller: _location,
          hintText: 'e.g. Dubai Marina',
          textCapitalization: TextCapitalization.words,
        ),
        const SizedBox(height: AppSpacing.lg),

        _SkillsEditor(
          skills: _skills,
          controller: _skillController,
          onAdd: _addSkill,
          onRemove: _removeSkill,
        ),
        const SizedBox(height: AppSpacing.xl),

        AppButton(
          label: 'Save',
          onPressed: _saving ? null : _save,
          loading: _saving,
          fullWidth: true,
        ),
      ],
    );
  }
}

/// The avatar + a "Change photo" action. Shows the network image when set, a
/// person placeholder otherwise, and a progress ring while an upload is in flight.
class _AvatarHeader extends StatelessWidget {
  const _AvatarHeader({
    required this.technician,
    required this.uploading,
    required this.onChange,
  });

  final Technician technician;
  final bool uploading;
  final VoidCallback? onChange;

  @override
  Widget build(BuildContext context) {
    final url = technician.avatarUrl;
    return Column(
      children: [
        Stack(
          alignment: Alignment.center,
          children: [
            Container(
              width: 112,
              height: 112,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                color: AppColors.primarySoft,
              ),
              clipBehavior: Clip.antiAlias,
              child: (url != null)
                  ? Image.network(
                      url,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => const _AvatarPlaceholder(),
                    )
                  : const _AvatarPlaceholder(),
            ),
            if (uploading)
              Container(
                width: 112,
                height: 112,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppColors.black50,
                ),
                alignment: Alignment.center,
                child: const SizedBox(
                  width: 28,
                  height: 28,
                  child: CircularProgressIndicator(
                    strokeWidth: 3,
                    color: AppColors.white,
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        TextButton(
          onPressed: onChange,
          child: const AppText('Change photo',
              variant: AppTextVariant.caption, color: AppTextColor.primary),
        ),
      ],
    );
  }
}

class _AvatarPlaceholder extends StatelessWidget {
  const _AvatarPlaceholder();

  @override
  Widget build(BuildContext context) {
    return const Icon(Icons.person, size: 56, color: AppColors.primary);
  }
}

/// A read-only labelled value, styled like a disabled field.
class _ReadOnlyField extends StatelessWidget {
  const _ReadOnlyField({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AppText(label, variant: AppTextVariant.caption),
        const SizedBox(height: AppSpacing.xs),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.sm + 2,
          ),
          decoration: BoxDecoration(
            color: AppColors.surfaceAlt,
            borderRadius: AppRadii.mdAll,
            border: Border.all(color: AppColors.border),
          ),
          child: AppText(value.isEmpty ? '—' : value,
              color: AppTextColor.muted, maxLines: 2),
        ),
      ],
    );
  }
}

/// The skills editor: the current skills as removable chips, plus an input + Add.
class _SkillsEditor extends StatelessWidget {
  const _SkillsEditor({
    required this.skills,
    required this.controller,
    required this.onAdd,
    required this.onRemove,
  });

  final List<String> skills;
  final TextEditingController controller;
  final VoidCallback onAdd;
  final void Function(String skill) onRemove;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const AppText('Skills', variant: AppTextVariant.caption),
        const SizedBox(height: AppSpacing.xs),
        if (skills.isEmpty)
          const Padding(
            padding: EdgeInsets.only(bottom: AppSpacing.sm),
            child: AppText('No skills added yet.',
                variant: AppTextVariant.caption, color: AppTextColor.muted),
          )
        else
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              for (final skill in skills)
                _SkillChip(label: skill, onRemove: () => onRemove(skill)),
            ],
          ),
        const SizedBox(height: AppSpacing.sm),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: AppTextField(
                controller: controller,
                hintText: 'Add a skill',
                textCapitalization: TextCapitalization.words,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => onAdd(),
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            AppButton(
              label: 'Add',
              variant: AppButtonVariant.secondary,
              onPressed: onAdd,
            ),
          ],
        ),
      ],
    );
  }
}

class _SkillChip extends StatelessWidget {
  const _SkillChip({required this.label, required this.onRemove});

  final String label;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.only(
        left: AppSpacing.md,
        right: AppSpacing.sm,
        top: AppSpacing.xs,
        bottom: AppSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: AppColors.primarySoft,
        borderRadius: BorderRadius.circular(AppRadii.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: AppTextStyles.caption.copyWith(
              color: AppColors.primary,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(width: AppSpacing.xs),
          GestureDetector(
            onTap: onRemove,
            child: const Icon(Icons.close, size: 16, color: AppColors.primary),
          ),
        ],
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return AppText(text, variant: AppTextVariant.subheading);
  }
}
