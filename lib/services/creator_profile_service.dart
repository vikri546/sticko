import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Central service managing creator profile details (name, username, roleLabel, bio, avatar, website).
class CreatorProfileService extends ChangeNotifier {
  static final CreatorProfileService _instance = CreatorProfileService._internal();
  factory CreatorProfileService() => _instance;
  CreatorProfileService._internal();

  static const int maxBioLength = 160;
  static const String fixedCreatorLabel = 'pkri • Sticko';

  String _name = 'Guest';
  String _username = '@kreator';
  String _bio = 'Suka bikin stiker ekspresif untuk chat harian.';
  String? _avatarPath;
  String? _website;
  bool _isLoaded = false;
  String? _customStorageDir;

  String get name => _name;
  String get username => _username;
  String get roleLabel => fixedCreatorLabel;
  String get bio => _bio;
  String? get avatarPath => _avatarPath;
  String? get website => _website;
  bool get isLoaded => _isLoaded;

  String get formattedSubtitle => '$_username • $roleLabel';

  /// Reset state for test execution.
  @visibleForTesting
  void resetForTesting({
    String? name,
    String? username,
    String? roleLabel,
    String? bio,
    String? avatarPath,
    String? website,
    String? customDir,
  }) {
    _name = name ?? 'Guest';
    _username = username ?? '@kreator';
    _bio = bio ?? 'Suka bikin stiker ekspresif untuk chat harian.';
    _avatarPath = avatarPath;
    _website = website;
    _isLoaded = true;
    _customStorageDir = customDir;
    notifyListeners();
  }

  Future<File> _getProfileFile() async {
    if (_customStorageDir != null) {
      return File('$_customStorageDir/creator_profile.json');
    }
    final docDir = await getApplicationDocumentsDirectory();
    return File('${docDir.path}/creator_profile.json');
  }

  /// Load persisted creator profile from disk.
  Future<void> loadProfile({String? customDir}) async {
    if (customDir != null) _customStorageDir = customDir;
    try {
      final file = await _getProfileFile();
      if (await file.exists()) {
        final content = await file.readAsString();
        final data = jsonDecode(content) as Map<String, dynamic>;
        _name = (data['name'] as String?)?.trim().isNotEmpty == true
            ? (data['name'] as String).trim()
            : 'Guest';
        final rawUser = (data['username'] as String?)?.trim() ?? '';
        _username = rawUser.isEmpty
            ? '@kreator'
            : (rawUser.startsWith('@') ? rawUser : '@$rawUser');
        _bio = (data['bio'] as String?)?.trim().isNotEmpty == true
            ? (data['bio'] as String).trim()
            : 'Suka bikin stiker ekspresif untuk chat harian.';
        _avatarPath = data['avatarPath'] as String?;
        _website = data['website'] as String?;
      }
    } catch (e) {
      debugPrint('Error loading creator profile: $e');
    } finally {
      _isLoaded = true;
      notifyListeners();
    }
  }

  /// Update creator profile information and save to disk.
  Future<void> updateProfile({
    required String name,
    required String bio,
    String? username,
    String? roleLabel,
    String? avatarPath,
    String? website,
  }) async {
    _name = name.trim().isEmpty ? 'Guest' : name.trim();
    if (username != null) {
      final cleanUser = username.trim().replaceAll(RegExp(r'\s+'), '');
      _username = cleanUser.isEmpty
          ? '@kreator'
          : (cleanUser.startsWith('@') ? cleanUser : '@$cleanUser');
    }
    final trimmedBio = bio.trim();
    _bio = trimmedBio.length > maxBioLength
        ? trimmedBio.substring(0, maxBioLength)
        : (trimmedBio.isEmpty
            ? 'Suka bikin stiker ekspresif untuk chat harian.'
            : trimmedBio);
    _avatarPath = avatarPath;
    _website = (website != null && website.trim().isNotEmpty) ? website.trim() : null;

    try {
      final file = await _getProfileFile();
      if (!await file.parent.exists()) {
        await file.parent.create(recursive: true);
      }
      final data = {
        'name': _name,
        'username': _username,
        'roleLabel': fixedCreatorLabel,
        'bio': _bio,
        'avatarPath': _avatarPath,
        'website': _website,
      };
      await file.writeAsString(jsonEncode(data));
    } catch (e) {
      debugPrint('Error saving creator profile: $e');
    }
    notifyListeners();
  }
}
