import 'dart:io';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sticker_flutter/services/app_preferences_service.dart';
import 'package:sticker_flutter/services/creator_profile_service.dart';
import 'package:sticker_flutter/ui/theme/sticko_theme.dart';
import 'package:sticker_flutter/ui/widgets/app_notification.dart';

/// Edit Profile screen matching `edit_profil_polos_stickers/code.html`.
class EditProfileScreen extends StatefulWidget {
  const EditProfileScreen({super.key});

  static Route<void> route() {
    return MaterialPageRoute<void>(
      builder: (_) => const EditProfileScreen(),
    );
  }

  @override
  State<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends State<EditProfileScreen> {
  final _profileService = CreatorProfileService();
  final _picker = ImagePicker();

  late final TextEditingController _nameController;
  late final TextEditingController _usernameController;
  late final TextEditingController _roleController;
  late final TextEditingController _bioController;

  String? _avatarPath;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: _profileService.name);
    _usernameController = TextEditingController(text: _profileService.username);
    _roleController = TextEditingController(
      text: CreatorProfileService.fixedCreatorLabel,
    );
    _bioController = TextEditingController(text: _profileService.bio);
    _avatarPath = _profileService.avatarPath;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _usernameController.dispose();
    _roleController.dispose();
    _bioController.dispose();
    super.dispose();
  }

  Future<void> _pickImage(ImageSource source) async {
    try {
      final picked = await _picker.pickImage(
        source: source,
        maxWidth: 512,
        maxHeight: 512,
        imageQuality: 88,
      );
      if (picked != null) {
        final appDir = await getApplicationDocumentsDirectory();
        final ext = picked.path.split('.').last;
        final targetFile = File(
          '${appDir.path}/creator_avatar_${DateTime.now().millisecondsSinceEpoch}.$ext',
        );
        await File(picked.path).copy(targetFile.path);
        if (mounted) {
          setState(() => _avatarPath = targetFile.path);
        }
      }
    } catch (e) {
      if (mounted) {
        AppNotification.show(
          context,
          message: 'Gagal memilih gambar: $e',
          isSuccess: false,
        );
      }
    }
  }

  void _showAvatarOptions() {
    final c = StickoColors.of(context);
    showModalBottomSheet(
      context: context,
      backgroundColor: c.surfaceContainerLowest,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: c.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              ListTile(
                leading: Icon(Icons.photo_library_outlined, color: c.onSurface),
                title: const Text('Pilih dari Galeri'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _pickImage(ImageSource.gallery);
                },
              ),
              ListTile(
                leading: Icon(Icons.camera_alt_outlined, color: c.onSurface),
                title: const Text('Ambil Foto Kamera'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _pickImage(ImageSource.camera);
                },
              ),
              if (_avatarPath != null)
                ListTile(
                  leading: Icon(Icons.restore_rounded, color: c.error),
                  title: Text(
                    'Gunakan Ikon Default Sticko',
                    style: TextStyle(color: c.error),
                  ),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    setState(() => _avatarPath = null);
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _saveProfile() async {
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      AppNotification.show(
        context,
        message: 'Nama kreator tidak boleh kosong',
        isSuccess: false,
      );
      return;
    }

    setState(() => _isSaving = true);
    await _profileService.updateProfile(
      name: name,
      username: _usernameController.text.trim(),
      bio: _bioController.text.trim(),
      avatarPath: _avatarPath,
    );

    if (mounted) {
      setState(() => _isSaving = false);
      AppNotification.show(
        context,
        message: 'Profil berhasil disimpan',
        isSuccess: true,
      );
      if (Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = StickoColors.of(context);
    final hasCustomAvatar =
        _avatarPath != null && File(_avatarPath!).existsSync();

    return Scaffold(
      backgroundColor: c.surface,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            const StickoSubPageHeader(
              title: 'Edit Profil',
              subtitle: 'Ubah foto, nama & bio',
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(
                  StickoTheme.pageHorizontalMargin,
                  8,
                  StickoTheme.pageHorizontalMargin,
                  24,
                ),
                children: [
                  // 1. Avatar Picker
                  Center(
                    child: Column(
                      children: [
                        GestureDetector(
                          onTap: _showAvatarOptions,
                          child: Stack(
                            clipBehavior: Clip.none,
                            children: [
                              Container(
                                width: 96,
                                height: 96,
                                padding: const EdgeInsets.all(4),
                                decoration: BoxDecoration(
                                  color: c.surfaceContainerLowest,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: c.outlineVariant.withAlpha(90),
                                  ),
                                ),
                                child: ClipOval(
                                  child: hasCustomAvatar
                                      ? Image.file(
                                          File(_avatarPath!),
                                          fit: BoxFit.cover,
                                        )
                                      : ListenableBuilder(
                                          listenable: AppPreferencesService(),
                                          builder: (context, _) {
                                            final variant =
                                                AppPreferencesService()
                                                    .appLogoVariant;
                                            return Image.asset(
                                              variant.assetPath,
                                              fit: BoxFit.cover,
                                              filterQuality: FilterQuality.high,
                                              errorBuilder: (_, _, _) =>
                                                  Container(
                                                color: c.surfaceContainer,
                                                child: Icon(
                                                  Icons.person_outline_rounded,
                                                  size: 42,
                                                  color: c.onSurface,
                                                ),
                                              ),
                                            );
                                          },
                                        ),
                                ),
                              ),
                              Positioned(
                                bottom: 0,
                                right: 0,
                                child: Container(
                                  width: 28,
                                  height: 28,
                                  decoration: BoxDecoration(
                                    color: c.primary,
                                    shape: BoxShape.circle,
                                    border:
                                        Border.all(color: c.surface, width: 2),
                                  ),
                                  child: Icon(
                                    Icons.photo_camera_outlined,
                                    size: 15,
                                    color: c.onPrimary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Ketuk foto untuk mengganti',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: c.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),

                  // 2. Profile Form Card
                  StickoCard(
                    showShadow: false,
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildInputField(
                          c: c,
                          key: const Key('edit_profile_name_input'),
                          label: 'Nama Kreator',
                          controller: _nameController,
                          hint: 'Guest',
                          maxLength: 30,
                        ),
                        const SizedBox(height: 14),
                        _buildInputField(
                          c: c,
                          key: const Key('edit_profile_username_input'),
                          label: 'Username',
                          controller: _usernameController,
                          hint: '@username',
                          maxLength: 24,
                        ),
                        const SizedBox(height: 14),
                        _buildInputField(
                          c: c,
                          key: const Key('edit_profile_role_input'),
                          label: 'Label Kreator',
                          controller: _roleController,
                          hint: CreatorProfileService.fixedCreatorLabel,
                          enabled: false,
                        ),
                        const SizedBox(height: 14),
                        _buildInputField(
                          c: c,
                          key: const Key('edit_profile_bio_input'),
                          label: 'Bio Singkat',
                          controller: _bioController,
                          hint: 'Ceritakan gaya stiker buatanmu...',
                          maxLines: 3,
                          maxLength: CreatorProfileService.maxBioLength,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // Fixed Bottom Save Bar
            Container(
              padding: const EdgeInsets.fromLTRB(
                StickoTheme.pageHorizontalMargin,
                12,
                StickoTheme.pageHorizontalMargin,
                18,
              ),
              decoration: BoxDecoration(
                color: c.surface.withAlpha(235),
                border: Border(
                  top: BorderSide(color: c.outlineVariant.withAlpha(60)),
                ),
              ),
              child: SafeArea(
                top: false,
                child: SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: FilledButton(
                    key: const Key('edit_profile_save_btn'),
                    onPressed: _isSaving ? null : _saveProfile,
                    child: _isSaving
                        ? SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: c.onPrimary,
                            ),
                          )
                        : const Text('Simpan Perubahan'),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInputField({
    required StickoColors c,
    required Key key,
    required String label,
    required TextEditingController controller,
    required String hint,
    int maxLines = 1,
    int? maxLength,
    bool enabled = true,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: GoogleFonts.plusJakartaSans(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: c.onSurface,
          ),
        ),
        const SizedBox(height: 6),
        TextField(
          key: key,
          controller: controller,
          enabled: enabled,
          readOnly: !enabled,
          maxLines: maxLines,
          maxLength: maxLength,
          style: GoogleFonts.plusJakartaSans(
            fontSize: 13,
            color: enabled ? c.onSurface : c.onSurfaceVariant,
          ),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: GoogleFonts.plusJakartaSans(
              fontSize: 12.5,
              color: c.outline,
            ),
            suffixIcon: !enabled
                ? Icon(
                    Icons.lock_outline_rounded,
                    size: 16,
                    color: c.outline,
                  )
                : null,
            counterText: '',
            filled: true,
            fillColor: enabled
                ? c.surfaceContainerLow
                : c.surfaceContainer.withAlpha(170),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 11,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: c.outlineVariant.withAlpha(110)),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: c.outlineVariant.withAlpha(110)),
            ),
            disabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: c.outlineVariant.withAlpha(110)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: c.primary, width: 1.4),
            ),
          ),
        ),
      ],
    );
  }
}
