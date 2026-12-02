import 'package:flutter/material.dart';
import '../core/remote_controller.dart';

class PairingScreen extends StatefulWidget {
  final RemoteController controller;

  const PairingScreen({super.key, required this.controller});

  @override
  State<PairingScreen> createState() => _PairingScreenState();
}

class _PairingScreenState extends State<PairingScreen> {
  static const String _defaultRelayUrl = 'https://remote.agoy507.my.id/ag';

  late final TextEditingController _hostController;
  late final TextEditingController _portController;
  late final TextEditingController _relayKeyController;
  final _pinController = TextEditingController();
  bool _isLoading = false;
  bool _lastIsUrlMode = false;

  bool _checkUrlMode(String rawHost) {
    final trimmed = rawHost.trim().toLowerCase();
    return trimmed.startsWith('https://') ||
        trimmed.startsWith('http://') ||
        trimmed.contains('/');
  }

  @override
  void initState() {
    super.initState();
    _hostController = TextEditingController(text: widget.controller.host);
    _portController = TextEditingController(text: widget.controller.port.toString());
    _relayKeyController = TextEditingController(text: widget.controller.relayKey);
    _lastIsUrlMode = _checkUrlMode(_hostController.text);
    _hostController.addListener(_onHostChanged);
  }

  void _onHostChanged() {
    final nextMode = _checkUrlMode(_hostController.text);
    if (nextMode != _lastIsUrlMode) {
      setState(() {
        _lastIsUrlMode = nextMode;
      });
    }
  }

  @override
  void dispose() {
    _hostController.removeListener(_onHostChanged);
    _hostController.dispose();
    _portController.dispose();
    _relayKeyController.dispose();
    _pinController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final host = _hostController.text.trim();
    final port = int.tryParse(_portController.text.trim()) ?? 8765;
    final pin = _pinController.text.trim();
    final relayKey = _relayKeyController.text.trim();

    if (!RegExp(r'^\d{6}$').hasMatch(pin)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('PIN harus 6 digit angka')),
      );
      return;
    }

    setState(() => _isLoading = true);
    final success = await widget.controller.pairAndConnect(
      host: host,
      port: port,
      pin: pin,
      relayKey: relayKey,
    );

    if (!mounted) return;
    setState(() => _isLoading = false);

    if (!success) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            widget.controller.errorMessage ?? 'Gagal menghubungkan ke PC',
          ),
          backgroundColor: Colors.redAccent,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      backgroundColor: const Color(0xFF0F172A), // Slate 900
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Icon(
                Icons.terminal_rounded,
                size: 72,
                color: Color(0xFF38BDF8), // Cyan 400
              ),
              const SizedBox(height: 16),
              const Text(
                'Antigravity Remote',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                  letterSpacing: 0.5,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Hubungkan smartphone Anda ke Antigravity di PC',
                textAlign: TextAlign.center,
                style: TextStyle(color: Color(0xFF94A3B8), fontSize: 14),
              ),
              const SizedBox(height: 28),

              // Quick Connection Mode Presets
              Row(
                children: [
                  ActionChip(
                    key: const Key('chip_preset_relay'),
                    avatar: Icon(
                      Icons.cloud_outlined,
                      size: 16,
                      color: _lastIsUrlMode ? const Color(0xFF38BDF8) : const Color(0xFF94A3B8),
                    ),
                    label: const Text('Relay VPS'),
                    backgroundColor: _lastIsUrlMode
                        ? const Color(0xFF0284C7).withAlpha(45)
                        : const Color(0xFF1E293B),
                    side: BorderSide(
                      color: _lastIsUrlMode
                          ? const Color(0xFF38BDF8)
                          : const Color(0xFF334155),
                    ),
                    labelStyle: TextStyle(
                      color: _lastIsUrlMode ? const Color(0xFF38BDF8) : const Color(0xFFCBD5E1),
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                    onPressed: () {
                      _hostController.text = _defaultRelayUrl;
                    },
                  ),
                  const SizedBox(width: 8),
                  ActionChip(
                    key: const Key('chip_preset_lan'),
                    avatar: Icon(
                      Icons.lan_outlined,
                      size: 16,
                      color: !_lastIsUrlMode ? const Color(0xFF38BDF8) : const Color(0xFF94A3B8),
                    ),
                    label: const Text('LAN Lokal'),
                    backgroundColor: !_lastIsUrlMode
                        ? const Color(0xFF0284C7).withAlpha(45)
                        : const Color(0xFF1E293B),
                    side: BorderSide(
                      color: !_lastIsUrlMode
                          ? const Color(0xFF38BDF8)
                          : const Color(0xFF334155),
                    ),
                    labelStyle: TextStyle(
                      color: !_lastIsUrlMode ? const Color(0xFF38BDF8) : const Color(0xFFCBD5E1),
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                    onPressed: () {
                      if (_lastIsUrlMode) {
                        _hostController.text = '192.168.1.';
                      }
                      _portController.text = '8765';
                    },
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // Host & Port Row
              Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: TextField(
                      key: const Key('input_host'),
                      controller: _hostController,
                      style: const TextStyle(color: Colors.white),
                      decoration: InputDecoration(
                        labelText: 'PC Host / IP',
                        labelStyle: const TextStyle(color: Color(0xFF94A3B8)),
                        hintText: 'https://remote.agoy507.my.id/ag atau IP LAN',
                        hintStyle: TextStyle(
                          color: const Color(0xFF94A3B8).withAlpha(128),
                        ),
                        filled: true,
                        fillColor: const Color(0xFF1E293B),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: TextField(
                      key: const Key('input_port'),
                      controller: _portController,
                      enabled: !_lastIsUrlMode,
                      keyboardType: TextInputType.number,
                      style: TextStyle(
                        color: _lastIsUrlMode ? const Color(0xFF64748B) : Colors.white,
                      ),
                      decoration: InputDecoration(
                        labelText: 'Port',
                        labelStyle: const TextStyle(color: Color(0xFF94A3B8)),
                        helperText: _lastIsUrlMode ? 'Otomatis HTTPS' : null,
                        helperStyle: const TextStyle(color: Color(0xFF38BDF8), fontSize: 10),
                        filled: true,
                        fillColor: _lastIsUrlMode
                            ? const Color(0xFF1E293B).withAlpha(110)
                            : const Color(0xFF1E293B),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // Optional Relay Key
              TextField(
                key: const Key('input_relay_key'),
                controller: _relayKeyController,
                obscureText: true,
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  labelText: 'Relay Key (Opsional)',
                  labelStyle: const TextStyle(color: Color(0xFF94A3B8)),
                  hintText: 'Kosongkan jika VPS tidak pakai AG_RELAY_KEY',
                  hintStyle: TextStyle(
                    color: const Color(0xFF94A3B8).withAlpha(128),
                    fontSize: 12,
                  ),
                  filled: true,
                  fillColor: const Color(0xFF1E293B),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // Pairing PIN
              TextField(
                key: const Key('input_pin'),
                controller: _pinController,
                keyboardType: TextInputType.number,
                maxLength: 6,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 24,
                  letterSpacing: 8,
                  fontWeight: FontWeight.bold,
                ),
                decoration: InputDecoration(
                  counterText: '',
                  labelText: '6-Digit Pairing PIN',
                  labelStyle: const TextStyle(color: Color(0xFF94A3B8)),
                  hintText: '••••••',
                  hintStyle: TextStyle(
                    color: const Color(0xFF94A3B8).withAlpha(128),
                    letterSpacing: 8,
                  ),
                  filled: true,
                  fillColor: const Color(0xFF1E293B),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
              const SizedBox(height: 24),

              // Connect Button
              SizedBox(
                height: 52,
                child: ElevatedButton(
                  key: const Key('btn_connect'),
                  onPressed: _isLoading ? null : _submit,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF0284C7), // Sky 600
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: _isLoading
                      ? const SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(
                            color: Colors.white,
                            strokeWidth: 2,
                          ),
                        )
                      : const Text(
                          'Hubungkan ke Antigravity',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                ),
              ),
              const SizedBox(height: 24),

              // Pairing Instructions Card
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: const Color(0xFF1E293B).withAlpha(160),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: const Color(0xFF334155).withAlpha(180),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.info_outline,
                          size: 16,
                          color: theme.colorScheme.primary,
                        ),
                        const SizedBox(width: 6),
                        const Text(
                          'Cara Mendapatkan PIN:',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      '• Mode Relay VPS (4G/Internet tanpa Tailscale): ketuk "Relay VPS" (https://remote.agoy507.my.id/ag) lalu masukkan PIN dari PC.\n'
                      '• Mode LAN Lokal: ketuk "LAN Lokal", masukkan IP PC dan Port 8765.\n'
                      '• Lihat 6-digit PIN di aplikasi tray PC atau http://127.0.0.1:8765.',
                      style: TextStyle(
                        color: Color(0xFF94A3B8),
                        fontSize: 12,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
