import 'package:flutter/material.dart';
import '../core/app_update_service.dart';

/// Full-screen translucent host rendered via [MaterialApp.builder] when an
/// update state is active, returning [child] untouched while idle.
class UpdateDialogOverlay extends StatelessWidget {
  final AppUpdateService updateService;
  final Widget child;

  const UpdateDialogOverlay({
    super.key,
    required this.updateService,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: updateService,
      builder: (context, _) {
        final state = updateService.state;
        if (state.status == AppUpdateStatus.idle) {
          return child;
        }
        final dismissible = state.status != AppUpdateStatus.downloading &&
            !(state.status == AppUpdateStatus.updateAvailable &&
                (state.manifest?.mandatory ?? false));

        return Stack(
          children: [
            child,
            Positioned.fill(
              child: GestureDetector(
                onTap: dismissible ? updateService.dismissPrompt : null,
                child: Container(
                  color: Colors.black54,
                  alignment: Alignment.center,
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
                  child: GestureDetector(
                    onTap: () {},
                    child: UpdateDialog(
                      state: state,
                      canInstallPackages: updateService.canInstallPackages,
                      onDownload: updateService.downloadAndVerifyUpdate,
                      onInstall: (_) => updateService.installReadyApk(),
                      onOpenInstallPermission: updateService.openInstallPermissionSettings,
                      onDismiss: updateService.dismissPrompt,
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class UpdateDialog extends StatelessWidget {
  final AppUpdateState state;
  final bool canInstallPackages;
  final ValueChanged<UpdateManifest> onDownload;
  final ValueChanged<String> onInstall;
  final VoidCallback onOpenInstallPermission;
  final VoidCallback onDismiss;

  const UpdateDialog({
    super.key,
    required this.state,
    required this.canInstallPackages,
    required this.onDownload,
    required this.onInstall,
    required this.onOpenInstallPermission,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    switch (state.status) {
      case AppUpdateStatus.idle:
        return const SizedBox.shrink();

      case AppUpdateStatus.checking:
        return AlertDialog(
          backgroundColor: const Color(0xFF1E293B),
          title: const Text('Memeriksa Pembaruan'),
          content: const Row(
            children: [
              SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                  strokeWidth: 2.5,
                  color: Color(0xFF38BDF8),
                ),
              ),
              SizedBox(width: 14),
              Expanded(
                child: Text(
                  'Memeriksa pembaruan aplikasi…',
                  style: TextStyle(fontSize: 13, color: Color(0xFFCBD5E1)),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: onDismiss,
              child: const Text('Tutup'),
            ),
          ],
        );

      case AppUpdateStatus.upToDate:
        return AlertDialog(
          backgroundColor: const Color(0xFF1E293B),
          title: const Text('Aplikasi Sudah Terbaru'),
          content: Text(
            'Antigravity Remote v${state.currentVersionName ?? ''} adalah versi paling baru yang tersedia di server.',
            style: const TextStyle(fontSize: 13, color: Color(0xFFCBD5E1)),
          ),
          actions: [
            ElevatedButton(
              onPressed: onDismiss,
              child: const Text('OK'),
            ),
          ],
        );

      case AppUpdateStatus.error:
        return AlertDialog(
          backgroundColor: const Color(0xFF1E293B),
          title: const Text('Gagal Cek Pembaruan'),
          content: Text(
            state.errorMessage ?? 'Terjadi kesalahan saat memeriksa pembaruan.',
            style: const TextStyle(fontSize: 13, color: Colors.redAccent),
          ),
          actions: [
            ElevatedButton(
              onPressed: onDismiss,
              child: const Text('Tutup'),
            ),
          ],
        );

      case AppUpdateStatus.updateAvailable:
        final m = state.manifest!;
        final sizeStr = m.fileSizeBytes > 0
            ? ' · ${(m.fileSizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB'
            : '';
        final dateStr = m.releasedAt.isNotEmpty ? ' · ${m.releasedAt}' : '';
        return AlertDialog(
          backgroundColor: const Color(0xFF1E293B),
          title: Text('Pembaruan Tersedia · v${m.versionName}'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 340),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Build ${m.versionCode}$sizeStr$dateStr',
                    style: const TextStyle(
                      color: Color(0xFF38BDF8),
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (m.changelog.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0F172A),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFF334155)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Yang baru:',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(height: 6),
                          ...m.changelog.map(
                            (line) => Padding(
                              padding: const EdgeInsets.only(bottom: 4),
                              child: Text(
                                '• $line',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Color(0xFFCBD5E1),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            if (!m.mandatory)
              TextButton(
                onPressed: onDismiss,
                child: const Text('Nanti'),
              ),
            ElevatedButton(
              onPressed: () => onDownload(m),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF0284C7),
                foregroundColor: Colors.white,
              ),
              child: const Text('Unduh & Pasang'),
            ),
          ],
        );

      case AppUpdateStatus.downloading:
        final m = state.manifest!;
        final total = state.totalBytes;
        final progress = total > 0
            ? (state.downloadedBytes / total).clamp(0.0, 1.0)
            : null;
        final dlMb = (state.downloadedBytes / (1024 * 1024)).toStringAsFixed(1);
        final totMb = (total / (1024 * 1024)).toStringAsFixed(1);
        return AlertDialog(
          backgroundColor: const Color(0xFF1E293B),
          title: Text('Mengunduh v${m.versionName}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              LinearProgressIndicator(
                value: progress,
                minHeight: 6,
                color: const Color(0xFF38BDF8),
                backgroundColor: const Color(0xFF0F172A),
              ),
              const SizedBox(height: 10),
              Text(
                progress != null
                    ? '$dlMb / $totMb MB (${(progress * 100).round()}%)'
                    : '$dlMb MB terunduh…',
                style: const TextStyle(fontSize: 12, color: Color(0xFFCBD5E1)),
              ),
            ],
          ),
        );

      case AppUpdateStatus.readyToInstall:
        final m = state.manifest!;
        return AlertDialog(
          backgroundColor: const Color(0xFF1E293B),
          title: Text('Siap Dipasang · v${m.versionName}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'APK pembaruan selesai diunduh dan terverifikasi.',
                style: TextStyle(fontSize: 13, color: Color(0xFFCBD5E1)),
              ),
              if (!canInstallPackages) ...[
                const SizedBox(height: 8),
                const Text(
                  'Perlu mengaktifkan izin "Pasang aplikasi tidak dikenal" satu kali di Setelan Android.',
                  style: TextStyle(fontSize: 12, color: Color(0xFFF59E0B)),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: onDismiss,
              child: const Text('Nanti'),
            ),
            if (!canInstallPackages)
              OutlinedButton(
                onPressed: onOpenInstallPermission,
                child: const Text('Beri Izin'),
              ),
            ElevatedButton(
              onPressed: () => onInstall(state.apkFilePath ?? ''),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF0284C7),
                foregroundColor: Colors.white,
              ),
              child: const Text('Pasang Sekarang'),
            ),
          ],
        );
    }
  }
}
