import 'dart:async';
import 'package:flutter/material.dart';
import '../../core/app_update_service.dart';
import '../../core/remote_controller.dart';

class SystemTab extends StatefulWidget {
  final RemoteController controller;
  final AppUpdateService? updateService;
  final Duration pollInterval;

  const SystemTab({
    super.key,
    required this.controller,
    this.updateService,
    this.pollInterval = const Duration(seconds: 2),
  });

  @override
  State<SystemTab> createState() => _SystemTabState();
}

class _SystemTabState extends State<SystemTab> with WidgetsBindingObserver {
  Timer? _pollTimer;
  bool _isForeground = true;
  late Listenable _mergedListenable;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _mergedListenable = Listenable.merge([
      widget.controller,
      widget.controller.serverStatusListenable,
    ]);
    _pollStatus();
    _startPolling();
  }

  @override
  void didUpdateWidget(covariant SystemTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      _mergedListenable = Listenable.merge([
        widget.controller,
        widget.controller.serverStatusListenable,
      ]);
    }
    if (oldWidget.pollInterval != widget.pollInterval ||
        oldWidget.controller != widget.controller) {
      _startPolling();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _isForeground = true;
      _pollStatus();
      _startPolling();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _isForeground = false;
      _stopPolling();
    }
  }

  void _startPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(widget.pollInterval, (_) => _pollStatus());
  }

  void _stopPolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  void _pollStatus() {
    if (!mounted ||
        !_isForeground ||
        !widget.controller.hasSession ||
        !widget.controller.isConnected) {
      return;
    }
    widget.controller.fetchStatus();
  }

  @override
  void dispose() {
    _stopPolling();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _mergedListenable,
      builder: (context, _) {
        final status = widget.controller.serverStatusListenable.value;
        final isConnected = widget.controller.isConnected;

        return RefreshIndicator(
          color: const Color(0xFF38BDF8),
          backgroundColor: const Color(0xFF1E293B),
          onRefresh: () async {
            await widget.controller.fetchStatus();
          },
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildMetricCard(
                  title: 'Antigravity Host Status',
                  icon: Icons.computer_rounded,
                  child: Column(
                    children: [
                      _buildInfoRow('Operating System', status.osName),
                      const Divider(color: Color(0xFF334155)),
                      _buildInfoRow(
                        'Bridge IP / Port',
                        '${widget.controller.host}:${widget.controller.port}',
                      ),
                      const Divider(color: Color(0xFF334155)),
                      _buildInfoRow(
                        'Antigravity Daemon',
                        isConnected
                            ? (status.isOnline ? 'ONLINE' : 'ACTIVE')
                            : 'RECONNECTING',
                        valueColor: isConnected
                            ? const Color(0xFF22C55E)
                            : const Color(0xFFF59E0B),
                      ),
                      const Divider(color: Color(0xFF334155)),
                      _buildInfoRow(
                        'Workspace Root',
                        status.workspaceRoot.isEmpty ? 'Aktif' : status.workspaceRoot,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                _buildMetricCard(
                  title: 'Penggunaan Sumber Daya PC',
                  icon: Icons.speed_rounded,
                  trailing: _buildLiveBadge(isConnected),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildProgressBar(
                        label: 'CPU Usage',
                        value: status.cpuPercent / 100.0,
                        displayValue: '${status.cpuPercent.toStringAsFixed(1)}%',
                        color: status.cpuPercent > 80
                            ? Colors.redAccent
                            : const Color(0xFF38BDF8),
                      ),
                      const SizedBox(height: 16),
                      _buildProgressBar(
                        label: 'RAM Usage',
                        value: status.ramTotalMb > 0
                            ? status.ramUsedMb / status.ramTotalMb
                            : 0.0,
                        displayValue: status.ramTotalMb > 0
                            ? '${status.ramUsedMb} MB / ${status.ramTotalMb} MB'
                            : 'N/A',
                        color: const Color(0xFFA855F7), // Purple 500
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                _buildMetricCard(
                  title: 'Kontrol Daya PC (Power Management)',
                  icon: Icons.power_settings_new_rounded,
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: _buildPowerButton(
                              context: context,
                              label: 'Kunci Layar',
                              icon: Icons.lock_outline,
                              color: const Color(0xFF38BDF8),
                              action: 'lock',
                              confirmTitle: 'Kunci Layar PC?',
                              confirmMsg: 'PC akan dikunci langsung (Lock WorkStation).',
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _buildPowerButton(
                              context: context,
                              label: 'Mode Tidur',
                              icon: Icons.bedtime_outlined,
                              color: const Color(0xFFA855F7),
                              action: 'sleep',
                              confirmTitle: 'Tidurkan PC?',
                              confirmMsg: 'PC akan masuk mode suspend/sleep.',
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: _buildPowerButton(
                              context: context,
                              label: 'Restart PC',
                              icon: Icons.restart_alt_rounded,
                              color: const Color(0xFFF59E0B),
                              action: 'restart',
                              confirmTitle: 'Mulai Ulang PC?',
                              confirmMsg: 'PC akan di-restart dalam 30 detik.',
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _buildPowerButton(
                              context: context,
                              label: 'Matikan PC',
                              icon: Icons.power_off_rounded,
                              color: Colors.redAccent,
                              action: 'shutdown',
                              confirmTitle: 'Matikan Komputer?',
                              confirmMsg: 'PC akan dimatikan (shutdown) dalam 30 detik.',
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.cancel_outlined, color: Colors.white70, size: 16),
                          label: const Text(
                            'Batalkan Jadwal Shutdown / Restart',
                            style: TextStyle(color: Colors.white70, fontSize: 12),
                          ),
                          style: OutlinedButton.styleFrom(
                            side: const BorderSide(color: Color(0xFF334155)),
                            padding: const EdgeInsets.symmetric(vertical: 8),
                          ),
                          onPressed: () async {
                            final ok = await widget.controller.controlPower('cancel');
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(ok
                                      ? 'Jadwal matikan PC berhasil dibatalkan'
                                      : 'Gagal membatalkan jadwal shutdown'),
                                ),
                              );
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                if (widget.updateService != null) ...[
                  _buildUpdateSection(context, widget.updateService!),
                  const SizedBox(height: 16),
                ],
                Center(
                  child: TextButton.icon(
                    key: const Key('btn_refresh_system'),
                    icon: const Icon(Icons.refresh, color: Color(0xFF38BDF8)),
                    label: const Text(
                      'Segarkan Data Telemetri',
                      style: TextStyle(color: Color(0xFF38BDF8)),
                    ),
                    onPressed: () => widget.controller.fetchStatus(),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildLiveBadge(bool isConnected) {
    final badgeColor =
        isConnected ? const Color(0xFF22C55E) : const Color(0xFFF59E0B);
    return Container(
      key: const Key('system_live_badge'),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: badgeColor.withAlpha(30),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: badgeColor.withAlpha(110)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              color: badgeColor,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 5),
          Text(
            isConnected ? 'LIVE' : 'OFFLINE',
            style: TextStyle(
              color: badgeColor,
              fontSize: 10,
              fontWeight: FontWeight.bold,
              letterSpacing: 0.6,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMetricCard({
    required String title,
    required IconData icon,
    required Widget child,
    Widget? trailing,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFF334155)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 20, color: const Color(0xFF38BDF8)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                  ),
                ),
              ),
              if (trailing != null) trailing,
            ],
          ),
          const SizedBox(height: 14),
          child,
        ],
      ),
    );
  }

  Widget _buildInfoRow(String label, String value, {Color? valueColor}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 13)),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: valueColor ?? Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildProgressBar({
    required String label,
    required double value,
    required String displayValue,
    required Color color,
  }) {
    final clamped = value.clamp(0.0, 1.0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 13)),
            Text(
              displayValue,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: LinearProgressIndicator(
            value: clamped,
            minHeight: 8,
            backgroundColor: const Color(0xFF0F172A),
            valueColor: AlwaysStoppedAnimation<Color>(color),
          ),
        ),
      ],
    );
  }

  Widget _buildPowerButton({
    required BuildContext context,
    required String label,
    required IconData icon,
    required Color color,
    required String action,
    required String confirmTitle,
    required String confirmMsg,
  }) {
    return ElevatedButton.icon(
      icon: Icon(icon, size: 16, color: color),
      label: Text(
        label,
        style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.bold),
      ),
      style: ElevatedButton.styleFrom(
        backgroundColor: const Color(0xFF0F172A),
        side: BorderSide(color: color.withAlpha(100)),
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
      ),
      onPressed: () {
        showDialog(
          context: context,
          builder: (ctx) => AlertDialog(
            backgroundColor: const Color(0xFF1E293B),
            title: Row(
              children: [
                Icon(icon, color: color, size: 22),
                const SizedBox(width: 8),
                Text(confirmTitle, style: const TextStyle(color: Colors.white, fontSize: 16)),
              ],
            ),
            content: Text(confirmMsg, style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 13)),
            actions: [
              TextButton(
                child: const Text('Batal', style: TextStyle(color: Color(0xFF94A3B8))),
                onPressed: () => Navigator.of(ctx).pop(),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: color),
                child: const Text('Eksekusi', style: TextStyle(color: Colors.white)),
                onPressed: () async {
                  Navigator.of(ctx).pop();
                  final ok = await widget.controller.controlPower(action);
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(ok
                            ? 'Perintah $label berhasil dikirim ke PC'
                            : 'Gagal mengirim perintah ke PC'),
                      ),
                    );
                  }
                },
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildUpdateSection(BuildContext context, AppUpdateService service) {
    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        final checking = service.state.status == AppUpdateStatus.checking;
        return _buildMetricCard(
          title: 'Pembaruan Aplikasi (Auto-Update)',
          icon: Icons.system_update_rounded,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildInfoRow(
                'Versi Terpasang',
                'v${service.currentVersionName} (Build ${service.currentVersionCode})',
              ),
              const Divider(color: Color(0xFF334155)),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                activeThumbColor: const Color(0xFF38BDF8),
                title: const Text(
                  'Cek Otomatis Saat Dibuka',
                  style: TextStyle(color: Colors.white, fontSize: 13),
                ),
                subtitle: const Text(
                  'Periksa manifest JSON di server secara berkala saat startup',
                  style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                ),
                value: service.autoCheckUpdates,
                onChanged: (val) => service.setAutoCheckUpdates(val),
              ),
              const Divider(color: Color(0xFF334155)),
              Row(
                children: [
                  const Text(
                    'Manifest JSON',
                    style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      service.manifestUrl,
                      textAlign: TextAlign.end,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 11),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.edit_outlined, size: 16, color: Color(0xFF38BDF8)),
                    tooltip: 'Ubah URL Manifest',
                    onPressed: () => _showEditManifestDialog(context, service),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  key: const Key('btn_check_app_update'),
                  icon: const Icon(Icons.cloud_download_outlined, size: 18),
                  label: Text(checking ? 'Memeriksa...' : 'Cek Pembaruan Sekarang'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF0284C7),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 10),
                  ),
                  onPressed: checking
                      ? null
                      : () => service.checkForUpdates(silentIfUpToDate: false),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _showEditManifestDialog(
    BuildContext context,
    AppUpdateService service,
  ) async {
    final textCtrl = TextEditingController(text: service.manifestUrl);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1E293B),
        title: const Text('URL Manifest Update (JSON)'),
        content: TextField(
          controller: textCtrl,
          style: const TextStyle(color: Colors.white, fontSize: 12),
          decoration: const InputDecoration(
            hintText: defaultUpdateManifestUrl,
            hintStyle: TextStyle(color: Color(0xFF64748B), fontSize: 11),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await service.resetManifestUrl();
              if (ctx.mounted) Navigator.of(ctx).pop();
            },
            child: const Text('Reset Default'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Batal'),
          ),
          ElevatedButton(
            onPressed: () async {
              await service.setManifestUrl(textCtrl.text);
              if (ctx.mounted) Navigator.of(ctx).pop();
            },
            child: const Text('Simpan'),
          ),
        ],
      ),
    );
    textCtrl.dispose();
  }
}
