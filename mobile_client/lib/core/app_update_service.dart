import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

const String defaultUpdateManifestUrl =
    'https://files.agoy507.my.id/download.php?f=APK%2Fantigravity_update.json';

class UpdateManifest {
  final int versionCode;
  final String versionName;
  final String apkUrl;
  final int fileSizeBytes;
  final String sha256;
  final bool mandatory;
  final String releasedAt;
  final List<String> changelog;

  const UpdateManifest({
    required this.versionCode,
    required this.versionName,
    required this.apkUrl,
    this.fileSizeBytes = 0,
    this.sha256 = '',
    this.mandatory = false,
    this.releasedAt = '',
    this.changelog = const [],
  });
}

class AppUpdateParser {
  /// Parses and validates a JSON update manifest matching the server schema.
  static UpdateManifest parseManifest(String rawJson) {
    final trimmed = rawJson.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('Respons JSON pembaruan kosong.');
    }

    final decoded = jsonDecode(trimmed);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Format JSON pembaruan tidak valid.');
    }

    final rawCode = decoded['versionCode'];
    final int versionCode = rawCode is int
        ? rawCode
        : int.tryParse(rawCode?.toString() ?? '') ?? 0;
    if (versionCode <= 0) {
      throw const FormatException('versionCode pada JSON harus > 0.');
    }

    final versionName = (decoded['versionName']?.toString() ?? '').trim();
    if (versionName.isEmpty) {
      throw const FormatException('versionName pada JSON kosong.');
    }

    final apkUrl = (decoded['apkUrl']?.toString() ?? '').trim();
    final lowerUrl = apkUrl.toLowerCase();
    if (!lowerUrl.startsWith('http://') && !lowerUrl.startsWith('https://')) {
      throw const FormatException('URL APK harus menggunakan http:// atau https://');
    }

    final rawSize = decoded['fileSizeBytes'];
    final int fileSizeBytes = rawSize is int
        ? rawSize
        : int.tryParse(rawSize?.toString() ?? '') ?? 0;

    final sha256 = (decoded['sha256']?.toString() ?? '').trim().toLowerCase();
    final mandatory = decoded['mandatory'] == true;
    final releasedAt = (decoded['releasedAt']?.toString() ?? '').trim();

    final rawChangelog = decoded['changelog'];
    final List<String> changelog = rawChangelog is List
        ? rawChangelog
            .map((e) => e?.toString().trim() ?? '')
            .where((line) => line.isNotEmpty)
            .toList()
        : const [];

    return UpdateManifest(
      versionCode: versionCode,
      versionName: versionName,
      apkUrl: apkUrl,
      fileSizeBytes: fileSizeBytes < 0 ? 0 : fileSizeBytes,
      sha256: sha256,
      mandatory: mandatory,
      releasedAt: releasedAt,
      changelog: List.unmodifiable(changelog),
    );
  }

  static bool isNewerVersion(UpdateManifest manifest, int currentVersionCode) {
    return manifest.versionCode > currentVersionCode;
  }

  static bool matchesSha256(String actualHex, String expectedHex) {
    final expected = expectedHex.trim().toLowerCase();
    if (expected.isEmpty) return true;
    return actualHex.trim().toLowerCase() == expected;
  }
}

enum AppUpdateStatus {
  idle,
  checking,
  upToDate,
  updateAvailable,
  downloading,
  readyToInstall,
  error,
}

class AppUpdateState {
  final AppUpdateStatus status;
  final UpdateManifest? manifest;
  final int downloadedBytes;
  final int totalBytes;
  final String? apkFilePath;
  final String? currentVersionName;
  final String? errorMessage;

  const AppUpdateState({
    required this.status,
    this.manifest,
    this.downloadedBytes = 0,
    this.totalBytes = 0,
    this.apkFilePath,
    this.currentVersionName,
    this.errorMessage,
  });

  const AppUpdateState.idle() : this(status: AppUpdateStatus.idle);
}

class AppVersionInfo {
  final int versionCode;
  final String versionName;

  const AppVersionInfo({
    required this.versionCode,
    required this.versionName,
  });
}

abstract class AppUpdatePlatformBridge {
  Future<AppVersionInfo> getAppVersion();
  Future<String> getUpdatesDir();
  Future<String> sha256File(String filePath);
  Future<bool> canInstallPackages();
  Future<void> openInstallPermissionSettings();
  Future<void> installApk(String filePath);
}

class MethodChannelUpdateBridge implements AppUpdatePlatformBridge {
  static const MethodChannel _channel =
      MethodChannel('com.example.ag_remote_client/updater');

  @override
  Future<AppVersionInfo> getAppVersion() async {
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>('getAppVersion');
      if (res != null) {
        final code = res['versionCode'] is int
            ? res['versionCode'] as int
            : int.tryParse('${res['versionCode']}') ?? 2;
        final name = (res['versionName']?.toString() ?? '').trim();
        return AppVersionInfo(
          versionCode: code > 0 ? code : 2,
          versionName: name.isNotEmpty ? name : '1.1.0',
        );
      }
    } catch (_) {}
    return const AppVersionInfo(versionCode: 2, versionName: '1.1.0');
  }

  @override
  Future<String> getUpdatesDir() async {
    try {
      final path = await _channel.invokeMethod<String>('getUpdatesDir');
      if (path != null && path.trim().isNotEmpty) {
        return path;
      }
    } catch (_) {}
    final fallback = Directory('${Directory.systemTemp.path}${Platform.pathSeparator}updates');
    if (!fallback.existsSync()) {
      fallback.createSync(recursive: true);
    }
    return fallback.path;
  }

  @override
  Future<String> sha256File(String filePath) async {
    final hex = await _channel.invokeMethod<String>('sha256File', {'path': filePath});
    return (hex ?? '').trim().toLowerCase();
  }

  @override
  Future<bool> canInstallPackages() async {
    try {
      return await _channel.invokeMethod<bool>('canInstallPackages') ?? true;
    } catch (_) {
      return true;
    }
  }

  @override
  Future<void> openInstallPermissionSettings() async {
    try {
      await _channel.invokeMethod<bool>('openInstallPermissionSettings');
    } catch (_) {}
  }

  @override
  Future<void> installApk(String filePath) async {
    await _channel.invokeMethod<bool>('installApk', {'path': filePath});
  }
}

class AppUpdateService extends ChangeNotifier {
  static const String _prefAutoCheckKey = 'auto_check_updates';
  static const String _prefManifestUrlKey = 'update_manifest_url';

  final http.Client _httpClient;
  final AppUpdatePlatformBridge _platformBridge;
  final Duration _autoCheckDelay;

  AppUpdateState _state = const AppUpdateState.idle();
  bool _autoCheckUpdates = true;
  String _manifestUrl = defaultUpdateManifestUrl;
  int _currentVersionCode = 2;
  String _currentVersionName = '1.1.0';
  bool _canInstallPackages = true;
  bool _autoCheckedThisSession = false;

  AppUpdateService({
    http.Client? httpClient,
    AppUpdatePlatformBridge? platformBridge,
    Duration autoCheckDelay = const Duration(seconds: 3),
  })  : _httpClient = httpClient ?? http.Client(),
        _platformBridge = platformBridge ?? MethodChannelUpdateBridge(),
        _autoCheckDelay = autoCheckDelay;

  AppUpdateState get state => _state;
  bool get autoCheckUpdates => _autoCheckUpdates;
  String get manifestUrl => _manifestUrl;
  int get currentVersionCode => _currentVersionCode;
  String get currentVersionName => _currentVersionName;
  bool get canInstallPackages => _canInstallPackages;

  Future<void> loadSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _autoCheckUpdates = prefs.getBool(_prefAutoCheckKey) ?? true;
      final savedUrl = (prefs.getString(_prefManifestUrlKey) ?? '').trim();
      if (savedUrl.isNotEmpty) {
        _manifestUrl = savedUrl;
      }
    } catch (_) {}

    final ver = await _platformBridge.getAppVersion();
    _currentVersionCode = ver.versionCode;
    _currentVersionName = ver.versionName;
    _canInstallPackages = await _platformBridge.canInstallPackages();
    notifyListeners();
  }

  Future<void> setAutoCheckUpdates(bool enabled) async {
    _autoCheckUpdates = enabled;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefAutoCheckKey, enabled);
    } catch (_) {}
  }

  Future<void> setManifestUrl(String url) async {
    final trimmed = url.trim();
    _manifestUrl = trimmed.isEmpty ? defaultUpdateManifestUrl : trimmed;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefManifestUrlKey, _manifestUrl);
    } catch (_) {}
  }

  Future<void> resetManifestUrl() => setManifestUrl(defaultUpdateManifestUrl);

  Future<void> refreshInstallPermission() async {
    final allowed = await _platformBridge.canInstallPackages();
    if (allowed != _canInstallPackages) {
      _canInstallPackages = allowed;
      notifyListeners();
    }
  }

  Future<void> openInstallPermissionSettings() async {
    await _platformBridge.openInstallPermissionSettings();
  }

  Future<void> autoCheckUpdatesOnLaunch() async {
    if (_autoCheckedThisSession || !_autoCheckUpdates) return;
    _autoCheckedThisSession = true;
    if (_autoCheckDelay > Duration.zero) {
      await Future<void>.delayed(_autoCheckDelay);
    }
    if (!_autoCheckUpdates) return;
    await checkForUpdates(silentIfUpToDate: true);
  }

  Future<void> checkForUpdates({bool silentIfUpToDate = false}) async {
    final url = _manifestUrl.trim();
    final lower = url.toLowerCase();
    if (!lower.startsWith('http://') && !lower.startsWith('https://')) {
      if (!silentIfUpToDate) {
        _setState(const AppUpdateState(
          status: AppUpdateStatus.error,
          errorMessage: 'URL manifest update tidak valid (gunakan http:// atau https://).',
        ));
      }
      return;
    }

    if (_state.status == AppUpdateStatus.checking ||
        _state.status == AppUpdateStatus.downloading) {
      return;
    }

    if (!silentIfUpToDate) {
      _setState(const AppUpdateState(status: AppUpdateStatus.checking));
    }

    try {
      final uri = Uri.parse(url);
      final resp = await _httpClient.get(
        uri,
        headers: {
          'Cache-Control': 'no-cache',
          'User-Agent': 'AntigravityRemote/$_currentVersionName',
        },
      ).timeout(const Duration(seconds: 15));

      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw HttpException('Server mengembalikan HTTP ${resp.statusCode}');
      }

      final manifest = AppUpdateParser.parseManifest(resp.body);
      if (AppUpdateParser.isNewerVersion(manifest, _currentVersionCode)) {
        _canInstallPackages = await _platformBridge.canInstallPackages();
        _setState(AppUpdateState(
          status: AppUpdateStatus.updateAvailable,
          manifest: manifest,
        ));
      } else if (silentIfUpToDate) {
        if (_state.status != AppUpdateStatus.idle) {
          _setState(const AppUpdateState.idle());
        }
      } else {
        _setState(AppUpdateState(
          status: AppUpdateStatus.upToDate,
          currentVersionName: _currentVersionName,
        ));
      }
    } catch (err) {
      if (!silentIfUpToDate) {
        _setState(AppUpdateState(
          status: AppUpdateStatus.error,
          errorMessage: _formatSafeError(err, 'Gagal mengecek pembaruan.'),
        ));
      }
    }
  }

  Future<void> downloadAndVerifyUpdate(UpdateManifest manifest) async {
    if (_state.status == AppUpdateStatus.downloading) return;

    final knownTotal = manifest.fileSizeBytes > 0 ? manifest.fileSizeBytes : 0;
    _setState(AppUpdateState(
      status: AppUpdateStatus.downloading,
      manifest: manifest,
      downloadedBytes: 0,
      totalBytes: knownTotal,
    ));

    File? partFile;
    try {
      final dirPath = await _platformBridge.getUpdatesDir();
      final updatesDir = Directory(dirPath);
      if (!updatesDir.existsSync()) {
        updatesDir.createSync(recursive: true);
      }
      for (final entity in updatesDir.listSync()) {
        if (entity is File) {
          try {
            entity.deleteSync();
          } catch (_) {}
        }
      }

      final safeVer = manifest.versionName.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
      partFile = File('$dirPath${Platform.pathSeparator}antigravity-remote-$safeVer.apk.part');
      final targetFile = File('$dirPath${Platform.pathSeparator}antigravity-remote-$safeVer.apk');

      final req = http.Request('GET', Uri.parse(manifest.apkUrl));
      req.headers['User-Agent'] = 'AntigravityRemote/Updater';

      final streamedResp = await _httpClient.send(req).timeout(const Duration(seconds: 30));
      if (streamedResp.statusCode < 200 || streamedResp.statusCode >= 300) {
        throw FormatException('Gagal mengunduh APK (HTTP ${streamedResp.statusCode})');
      }

      final totalBytes = (streamedResp.contentLength ?? 0) > 0
          ? streamedResp.contentLength!
          : knownTotal;

      int downloaded = 0;
      int lastReportMs = 0;
      final sink = partFile.openWrite();
      try {
        await for (final chunk in streamedResp.stream) {
          sink.add(chunk);
          downloaded += chunk.length;
          final now = DateTime.now().millisecondsSinceEpoch;
          if (now - lastReportMs >= 150) {
            lastReportMs = now;
            _setState(AppUpdateState(
              status: AppUpdateStatus.downloading,
              manifest: manifest,
              downloadedBytes: downloaded,
              totalBytes: totalBytes,
            ));
          }
        }
        await sink.flush();
      } finally {
        await sink.close();
      }

      if (downloaded <= 0) {
        _safeDelete(partFile);
        throw const FormatException('File APK hasil unduhan kosong (0 byte).');
      }
      if (manifest.fileSizeBytes > 0 && downloaded != manifest.fileSizeBytes) {
        _safeDelete(partFile);
        throw FormatException(
          'Ukuran APK tidak cocok ($downloaded vs ${manifest.fileSizeBytes} byte).',
        );
      }

      if (manifest.sha256.isNotEmpty) {
        final actualSha = await _platformBridge.sha256File(partFile.path);
        if (!AppUpdateParser.matchesSha256(actualSha, manifest.sha256)) {
          _safeDelete(partFile);
          throw const FormatException('Checksum SHA-256 APK tidak cocok — unduhan dibatalkan.');
        }
      }

      if (targetFile.existsSync()) {
        targetFile.deleteSync();
      }
      try {
        partFile.renameSync(targetFile.path);
      } catch (_) {
        partFile.copySync(targetFile.path);
        _safeDelete(partFile);
      }

      _canInstallPackages = await _platformBridge.canInstallPackages();
      _setState(AppUpdateState(
        status: AppUpdateStatus.readyToInstall,
        manifest: manifest,
        apkFilePath: targetFile.path,
      ));
    } catch (err) {
      if (partFile != null) _safeDelete(partFile);
      _setState(AppUpdateState(
        status: AppUpdateStatus.error,
        errorMessage: _formatSafeError(err, 'Gagal mengunduh pembaruan.'),
      ));
    }
  }

  Future<bool> installReadyApk() async {
    final path = _state.apkFilePath;
    if (path == null || path.isEmpty) {
      _setState(const AppUpdateState(
        status: AppUpdateStatus.error,
        errorMessage: 'Berkas APK belum tersedia.',
      ));
      return false;
    }

    final allowed = await _platformBridge.canInstallPackages();
    _canInstallPackages = allowed;
    if (!allowed) {
      notifyListeners();
      await _platformBridge.openInstallPermissionSettings();
      return false;
    }

    try {
      await _platformBridge.installApk(path);
      return true;
    } catch (err) {
      _setState(AppUpdateState(
        status: AppUpdateStatus.error,
        errorMessage: _formatSafeError(err, 'Gagal membuka installer APK.'),
      ));
      return false;
    }
  }

  void dismissPrompt() {
    _setState(const AppUpdateState.idle());
  }

  void _setState(AppUpdateState next) {
    _state = next;
    notifyListeners();
  }

  void _safeDelete(File file) {
    try {
      if (file.existsSync()) file.deleteSync();
    } catch (_) {}
  }

  String _formatSafeError(Object err, String fallback) {
    if (err is SocketException || err is TimeoutException) {
      return 'Tidak dapat terhubung ke server pembaruan. Periksa koneksi internet.';
    }
    if (err is HttpException) {
      return err.message;
    }
    if (err is FormatException) {
      return err.message;
    }
    final raw = err.toString();
    final lower = raw.toLowerCase();
    if (raw.trim().isEmpty || lower.contains('http://') || lower.contains('https://')) {
      return fallback;
    }
    return raw;
  }

  @override
  void dispose() {
    _httpClient.close();
    super.dispose();
  }
}
