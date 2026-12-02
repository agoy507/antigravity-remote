import 'package:flutter/material.dart';
import 'core/app_update_service.dart';
import 'core/remote_controller.dart';
import 'screens/pairing_screen.dart';
import 'screens/main_remote_screen.dart';
import 'widgets/update_dialog.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const AntigravityRemoteApp());
}

class AntigravityRemoteApp extends StatefulWidget {
  const AntigravityRemoteApp({super.key});

  @override
  State<AntigravityRemoteApp> createState() => _AntigravityRemoteAppState();
}

class _AntigravityRemoteAppState extends State<AntigravityRemoteApp>
    with WidgetsBindingObserver {
  late final RemoteController _controller;
  late final AppUpdateService _updateService;
  bool _isCheckingSavedSession = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _controller = RemoteController();
    _updateService = AppUpdateService();
    _bootstrap();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _controller.onAppResumed();
      _updateService.refreshInstallPermission();
    }
  }

  Future<void> _bootstrap() async {
    await _updateService.loadSettings();
    await _controller.loadSavedConfig();
    await _controller.tryAutoConnect();
    if (mounted) {
      setState(() => _isCheckingSavedSession = false);
      _updateService.autoCheckUpdatesOnLaunch();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.dispose();
    _updateService.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Antigravity Remote',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF0F172A),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF38BDF8),
          surface: Color(0xFF1E293B),
        ),
        useMaterial3: true,
      ),
      builder: (context, child) {
        if (child == null) return const SizedBox.shrink();
        return UpdateDialogOverlay(
          updateService: _updateService,
          child: child,
        );
      },
      home: _isCheckingSavedSession
          ? const Scaffold(
              backgroundColor: Color(0xFF0F172A),
              body: Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.terminal_rounded,
                      size: 64,
                      color: Color(0xFF38BDF8),
                    ),
                    SizedBox(height: 16),
                    Text(
                      'Antigravity Remote',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                    ),
                    SizedBox(height: 8),
                    Text(
                      'Memeriksa sesi tersimpan...',
                      style: TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
                    ),
                    SizedBox(height: 24),
                    SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(
                        color: Color(0xFF38BDF8),
                        strokeWidth: 2,
                      ),
                    ),
                  ],
                ),
              ),
            )
          : ValueListenableBuilder<bool>(
              valueListenable: _controller.hasSessionListenable,
              builder: (context, hasSession, _) {
                if (hasSession) {
                  return MainRemoteScreen(
                    controller: _controller,
                    updateService: _updateService,
                  );
                } else {
                  return PairingScreen(controller: _controller);
                }
              },
            ),
    );
  }
}
