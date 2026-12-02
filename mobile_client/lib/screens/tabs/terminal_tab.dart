import 'package:flutter/material.dart';
import '../../core/remote_controller.dart';

class TerminalTab extends StatefulWidget {
  final RemoteController controller;

  const TerminalTab({super.key, required this.controller});

  @override
  State<TerminalTab> createState() => _TerminalTabState();
}

class _TerminalTabState extends State<TerminalTab> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  final _scrollController = ScrollController();
  final _cmdController = TextEditingController();
  int _lastLogCount = 0;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onControllerUpdated);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerUpdated);
    _scrollController.dispose();
    _cmdController.dispose();
    super.dispose();
  }

  void _onControllerUpdated() {
    final currentCount = widget.controller.terminalLogs.length;
    if (currentCount != _lastLogCount) {
      _lastLogCount = currentCount;
      _scrollToBottom();
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_scrollController.hasClients &&
          _scrollController.position.haveDimensions) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _execute([String? predefined]) {
    final cmd = predefined ?? _cmdController.text.trim();
    if (cmd.isEmpty) return;
    widget.controller.executeCommand(cmd);
    if (predefined == null) {
      _cmdController.clear();
    }
    _scrollToBottom();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Column(
      children: [
        // Quick Action Bar
        Container(
          color: const Color(0xFF1E293B),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _buildQuickCmd('git status'),
                const SizedBox(width: 6),
                _buildQuickCmd('git diff --stat'),
                const SizedBox(width: 6),
                _buildQuickCmd('dir'),
                const SizedBox(width: 6),
                _buildQuickCmd('pytest'),
                const SizedBox(width: 12),
                ActionChip(
                  key: const Key('terminal_clear_btn'),
                  label: const Text(
                    'Clear',
                    style: TextStyle(color: Colors.redAccent, fontSize: 11),
                  ),
                  backgroundColor: const Color(0xFF0F172A),
                  side: BorderSide.none,
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  onPressed: () => widget.controller.clearTerminal(),
                ),
              ],
            ),
          ),
        ),

        // Terminal Log Area
        Expanded(
          child: Container(
            color: const Color(0xFF020617), // Slate 950
            padding: const EdgeInsets.all(12),
            child: ListenableBuilder(
              listenable: widget.controller,
              builder: (context, _) {
                final logs = widget.controller.terminalLogs;
                if (logs.isEmpty) {
                  return const Center(
                    child: Text(
                      'Belum ada output terminal.\nJalankan perintah di bawah atau panggil tools di Antigravity.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Color(0xFF475569), fontSize: 13),
                    ),
                  );
                }

                return ListView.builder(
                  controller: _scrollController,
                  itemCount: logs.length,
                  itemBuilder: (context, index) {
                    final log = logs[index];
                    final isCmd = log.startsWith('\$');
                    final isErr = log.contains('[ERROR]') ||
                        log.contains('[WS ERROR]') ||
                        log.contains('stderr:');

                    return Text(
                      log,
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 12,
                        color: isCmd
                            ? const Color(0xFF38BDF8)
                            : (isErr
                                ? const Color(0xFFF87171)
                                : const Color(0xFFE2E8F0)),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ),

        // Terminal Input Bar
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: const BoxDecoration(
            color: Color(0xFF1E293B),
            border: Border(top: BorderSide(color: Color(0xFF334155))),
          ),
          child: SafeArea(
            top: false,
            child: Row(
              children: [
                const Text(
                  '\$ ',
                  style: TextStyle(
                    color: Color(0xFF38BDF8),
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    fontFamily: 'monospace',
                  ),
                ),
                Expanded(
                  child: TextField(
                    key: const Key('terminal_input_field'),
                    controller: _cmdController,
                    style: const TextStyle(
                      color: Colors.white,
                      fontFamily: 'monospace',
                    ),
                    decoration: const InputDecoration(
                      hintText: 'Perintah shell di workspace PC...',
                      hintStyle: TextStyle(color: Color(0xFF64748B)),
                      isDense: true,
                      border: InputBorder.none,
                    ),
                    onSubmitted: (_) => _execute(),
                  ),
                ),
                IconButton(
                  key: const Key('terminal_send_button'),
                  icon: const Icon(Icons.arrow_forward_rounded),
                  color: const Color(0xFF38BDF8),
                  onPressed: () => _execute(),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildQuickCmd(String cmd) {
    return ActionChip(
      label: Text(
        cmd,
        style: const TextStyle(
          color: Color(0xFF94A3B8),
          fontSize: 11,
          fontFamily: 'monospace',
        ),
      ),
      backgroundColor: const Color(0xFF0F172A),
      side: const BorderSide(color: Color(0xFF334155)),
      padding: const EdgeInsets.symmetric(horizontal: 4),
      onPressed: () => _execute(cmd),
    );
  }
}
