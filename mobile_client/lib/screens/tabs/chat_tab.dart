import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/remote_controller.dart';
import '../../models/chat_message.dart';

class _PendingAttachment {
  final String path;
  final String name;
  final int size;
  final bool isImage;
  final bool fileExists;

  const _PendingAttachment({
    required this.path,
    required this.name,
    required this.size,
    required this.isImage,
    required this.fileExists,
  });
}

class ChatTab extends StatefulWidget {
  final RemoteController controller;

  const ChatTab({super.key, required this.controller});

  @override
  State<ChatTab> createState() => _ChatTabState();
}

class _ChatTabState extends State<ChatTab> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  final _scrollController = ScrollController();
  final _textController = TextEditingController();
  int _lastMessageCount = 0;
  List<String> _promptHistory = [];
  final List<_PendingAttachment> _pendingAttachments = [];
  bool _isUploading = false;
  bool _showScrollToBottom = false;
  bool _scrollScheduled = false;
  bool _pendingScrollImmediate = false;
  final ImagePicker _imagePicker = ImagePicker();

  @override
  void initState() {
    super.initState();
    _lastMessageCount = widget.controller.messages.length;
    widget.controller.messagesListenable.addListener(_onControllerUpdated);
    _scrollController.addListener(_onScroll);
    _loadHistory();
    _scrollToBottomOnInitial();
  }

  void _scrollToBottomOnInitial() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _scrollToBottom(immediate: true);
      // Extra pass after complex widgets and Markdown text complete layout
      Future.delayed(const Duration(milliseconds: 100), () {
        if (mounted) _scrollToBottom(immediate: true);
      });
    });
  }

  Future<void> _loadHistory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final list = prefs.getStringList('prompt_history') ?? [];
      if (mounted) {
        setState(() => _promptHistory = list);
      }
    } catch (_) {}
  }

  Future<void> _savePromptToHistory(String prompt) async {
    if (prompt.isEmpty) return;
    try {
      final updated = [prompt, ..._promptHistory.where((p) => p != prompt)].take(30).toList();
      setState(() => _promptHistory = updated);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList('prompt_history', updated);
    } catch (_) {}
  }

  void _showHistorySheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1E293B),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  const Icon(Icons.history_rounded, color: Color(0xFF38BDF8), size: 20),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Histori Perintah dari HP',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 15,
                      ),
                    ),
                  ),
                  if (_promptHistory.isNotEmpty)
                    TextButton(
                      child: const Text('Hapus', style: TextStyle(color: Colors.redAccent, fontSize: 13)),
                      onPressed: () async {
                        setState(() => _promptHistory = []);
                        final prefs = await SharedPreferences.getInstance();
                        await prefs.remove('prompt_history');
                        if (ctx.mounted) Navigator.of(ctx).pop();
                      },
                    ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white70),
                    onPressed: () => Navigator.of(ctx).pop(),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: Color(0xFF334155)),
            if (_promptHistory.isEmpty)
              const Padding(
                padding: EdgeInsets.all(24.0),
                child: Text(
                  'Belum ada histori perintah tersimpan.',
                  style: TextStyle(color: Color(0xFF94A3B8)),
                ),
              )
            else
              Expanded(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: _promptHistory.length,
                  separatorBuilder: (_, __) => const Divider(height: 1, color: Color(0xFF334155)),
                  itemBuilder: (context, index) {
                    final item = _promptHistory[index];
                    return ListTile(
                      leading: const Icon(Icons.subdirectory_arrow_right, color: Color(0xFF38BDF8), size: 18),
                      title: Text(
                        item,
                        style: const TextStyle(color: Colors.white, fontSize: 13),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: () {
                        _textController.text = item;
                        Navigator.of(ctx).pop();
                      },
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    widget.controller.messagesListenable.removeListener(_onControllerUpdated);
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _textController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final maxScroll = _scrollController.position.maxScrollExtent;
    final currentScroll = _scrollController.offset;
    // Tampilkan tombol panah jika pengguna scroll ke atas lebih dari 120px dari bawah
    final show = (maxScroll - currentScroll) > 120;
    if (show != _showScrollToBottom) {
      setState(() => _showScrollToBottom = show);
    }
  }

  void _onControllerUpdated() {
    final currentCount = widget.controller.messages.length;
    if (currentCount != _lastMessageCount) {
      final wasZero = _lastMessageCount == 0;
      _lastMessageCount = currentCount;
      if (wasZero) {
        _scrollToBottom(immediate: true);
        Future.delayed(const Duration(milliseconds: 80), () {
          if (mounted) _scrollToBottom(immediate: true);
        });
      } else {
        // Prevent scroll hijacking: only auto-scroll if user is already at the bottom
        if (!_showScrollToBottom) {
          _scrollToBottom(immediate: false);
        }
      }
    }
  }

  void _scrollToBottom({bool immediate = false}) {
    _pendingScrollImmediate = _pendingScrollImmediate || immediate;
    if (_scrollScheduled) return;
    _scrollScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollScheduled = false;
      final useImmediate = _pendingScrollImmediate;
      _pendingScrollImmediate = false;
      if (!mounted) return;
      if (_scrollController.hasClients &&
          _scrollController.position.haveDimensions) {
        final target = _scrollController.position.maxScrollExtent;
        if (useImmediate) {
          _scrollController.jumpTo(target);
        } else {
          _scrollController.animateTo(
            target,
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOut,
          );
        }
      }
    });
  }

  void _showAttachmentOptions() {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1E293B),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.camera_alt_rounded, color: Color(0xFF38BDF8)),
                title: const Text('Ambil Foto Kamera', style: TextStyle(color: Colors.white)),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _pickImage(ImageSource.camera);
                },
              ),
              ListTile(
                leading: const Icon(Icons.photo_library_rounded, color: Color(0xFF38BDF8)),
                title: const Text('Pilih dari Galeri', style: TextStyle(color: Colors.white)),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _pickImage(ImageSource.gallery);
                },
              ),
              ListTile(
                leading: const Icon(Icons.insert_drive_file_rounded, color: Color(0xFF38BDF8)),
                title: const Text('Pilih File / Dokumen', style: TextStyle(color: Colors.white)),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _pickDocument();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _pickImage(ImageSource source) async {
    try {
      final XFile? picked = await _imagePicker.pickImage(
        source: source,
        imageQuality: 85,
      );
      if (picked != null) {
        final file = File(picked.path);
        int size = 0;
        try {
          size = await file.length();
        } catch (_) {}
        setState(() {
          _pendingAttachments.add(
            _PendingAttachment(
              path: picked.path,
              name: picked.name,
              size: size,
              isImage: true,
              fileExists: true,
            ),
          );
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal memilih gambar: $e')),
        );
      }
    }
  }

  Future<void> _pickDocument() async {
    try {
      final PlatformFile? file = await FilePicker.pickFile();
      if (file != null) {
        final path = file.path ?? file.xFile.path;
        final name = file.name;
        int size = 0;
        try {
          size = file.lengthSync() ?? (await file.length()) ?? 0;
        } catch (_) {}
        final ext = file.extension?.toLowerCase() ?? '';
        final isImg = ['png', 'jpg', 'jpeg', 'webp', 'gif', 'bmp'].contains(ext);
        setState(() {
          _pendingAttachments.add(
            _PendingAttachment(
              path: path,
              name: name,
              size: size,
              isImage: isImg,
              fileExists: true,
            ),
          );
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal memilih file: $e')),
        );
      }
    }
  }

  Future<void> _send() async {
    final text = _textController.text.trim();
    if (text.isEmpty && _pendingAttachments.isEmpty) return;
    if (_isUploading) return;

    String fullPrompt = text;

    if (_pendingAttachments.isNotEmpty) {
      setState(() => _isUploading = true);
      final List<String> uploadRefs = [];

      try {
        for (final att in _pendingAttachments) {
          final uploadRes = await widget.controller.uploadFile(
            filePath: att.path,
            fileName: att.name,
          );
          if (uploadRes != null) {
            final origName = uploadRes['original_name'] ?? att.name;
            final sPath = uploadRes['server_path'] ?? '';
            uploadRefs.add('[Attachment: $origName ($sPath)]');
          }
        }
      } catch (_) {}

      final failedCount = _pendingAttachments.length - uploadRefs.length;
      if (failedCount > 0) {
        setState(() => _isUploading = false);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('$failedCount berkas gagal diunggah ke PC. Pengiriman dibatalkan.'),
              backgroundColor: const Color(0xFFEF4444),
            ),
          );
        }
        return;
      }

      if (fullPrompt.isNotEmpty) {
        fullPrompt = '${uploadRefs.join('\n')}\n\n$fullPrompt';
      } else {
        fullPrompt = uploadRefs.join('\n');
      }

      setState(() {
        _pendingAttachments.clear();
        _isUploading = false;
      });
    }

    _savePromptToHistory(fullPrompt);
    widget.controller.sendPrompt(fullPrompt);
    _textController.clear();
    _scrollToBottom();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Column(
      children: [
        Expanded(
          child: RefreshIndicator(
            onRefresh: () async {
              await widget.controller.syncNow();
            },
            color: const Color(0xFF38BDF8),
            backgroundColor: const Color(0xFF1E293B),
            child: Stack(
              children: [
                ValueListenableBuilder<List<ChatMessage>>(
                  valueListenable: widget.controller.messagesListenable,
                  builder: (context, messages, _) {
                    if (messages.isEmpty) {
                      return ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        children: [
                          SizedBox(
                            height: MediaQuery.of(context).size.height * 0.4,
                            child: Center(
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    Icons.chat_bubble_outline,
                                    size: 56,
                                    color: Colors.white.withAlpha(40),
                                  ),
                                  const SizedBox(height: 12),
                                  const Text(
                                    'Ketik prompt untuk Antigravity di PC',
                                    style: TextStyle(color: Color(0xFF94A3B8), fontSize: 14),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      );
                    }

                    return SelectionArea(
                      child: ListView.builder(
                        physics: const AlwaysScrollableScrollPhysics(),
                        controller: _scrollController,
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                        itemCount: messages.length,
                        itemBuilder: (context, index) {
                          return _ChatMessageBubble(
                            key: ValueKey(messages[index].id),
                            message: messages[index],
                            onAnswer: (ans) => widget.controller.sendPrompt(ans),
                            onAnswerStructured: ({
                              required int stepIndex,
                              required List<Map<String, dynamic>> answers,
                              required String formattedText,
                            }) async {
                              final convId = widget.controller.activeConversationId;
                              if (convId != null) {
                                return widget.controller.answerQuestion(
                                  conversationId: convId,
                                  stepIndex: stepIndex,
                                  answers: answers,
                                  formattedText: formattedText,
                                );
                              } else {
                                await widget.controller.sendPrompt(formattedText);
                                return true;
                              }
                            },
                          );
                        },
                      ),
                    );
                  },
                ),
                Positioned(
                  right: 16,
                  bottom: 12,
                child: AnimatedScale(
                  scale: _showScrollToBottom ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOutBack,
                  child: AnimatedOpacity(
                    opacity: _showScrollToBottom ? 1.0 : 0.0,
                    duration: const Duration(milliseconds: 180),
                    child: _showScrollToBottom
                        ? FloatingActionButton.small(
                            key: const Key('btn_scroll_to_bottom'),
                            heroTag: null,
                            backgroundColor: const Color(0xFF1E293B),
                            foregroundColor: const Color(0xFF38BDF8),
                            elevation: 4,
                            shape: const CircleBorder(
                              side: BorderSide(color: Color(0xFF38BDF8), width: 1.5),
                            ),
                            tooltip: 'Scroll ke pesan terbaru',
                            onPressed: _scrollToBottom,
                            child: const Icon(Icons.keyboard_arrow_down_rounded, size: 22),
                          )
                        : const SizedBox.shrink(),
                  ),
                ),
              ),
            ],
          ),
        ),
        ),
        _buildInputBar(),
      ],
    );
  }

  Widget _buildPendingAttachments() {
    if (_pendingAttachments.isEmpty) return const SizedBox.shrink();
    return Container(
      height: 64,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      decoration: const BoxDecoration(
        color: Color(0xFF0F172A),
        border: Border(top: BorderSide(color: Color(0xFF334155))),
      ),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: _pendingAttachments.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final item = _pendingAttachments[index];
          final fileExists = item.fileExists;
          return Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: const Color(0xFF1E293B),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFF38BDF8).withAlpha(120)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (item.isImage && fileExists)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: Image.file(
                      File(item.path),
                      width: 44,
                      height: 44,
                      fit: BoxFit.cover,
                    ),
                  )
                else
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: const Color(0xFF0F172A),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Icon(
                      item.isImage ? Icons.image_rounded : Icons.insert_drive_file_rounded,
                      color: const Color(0xFF38BDF8),
                      size: 20,
                    ),
                  ),
                const SizedBox(width: 8),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 130),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        item.name,
                        overflow: TextOverflow.ellipsis,
                        maxLines: 1,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        '${(item.size / 1024).toStringAsFixed(1)} KB',
                        style: const TextStyle(
                          color: Color(0xFF94A3B8),
                          fontSize: 10,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded, size: 16, color: Colors.white70),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
                  onPressed: () {
                    setState(() {
                      _pendingAttachments.removeAt(index);
                    });
                  },
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildInputBar() {
    return Container(
      decoration: const BoxDecoration(
        color: Color(0xFF1E293B),
        border: Border(top: BorderSide(color: Color(0xFF334155))),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildPendingAttachments(),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Row(
                children: [
                  IconButton(
                    key: const Key('btn_chat_history'),
                    icon: const Icon(Icons.history_rounded, color: Color(0xFF94A3B8), size: 22),
                    tooltip: 'Histori Perintah',
                    onPressed: _showHistorySheet,
                  ),
                  IconButton(
                    key: const Key('btn_chat_attach'),
                    icon: const Icon(Icons.attach_file_rounded, color: Color(0xFF38BDF8), size: 22),
                    tooltip: 'Lampirkan Foto/File',
                    onPressed: _isUploading ? null : _showAttachmentOptions,
                  ),
                  const SizedBox(width: 2),
                  Expanded(
                    child: TextField(
                      key: const Key('chat_input_field'),
                      controller: _textController,
                      style: const TextStyle(color: Colors.white),
                      minLines: 1,
                      maxLines: 4,
                      decoration: InputDecoration(
                        hintText: _pendingAttachments.isNotEmpty
                            ? 'Beri keterangan file/foto...'
                            : 'Kirim prompt ke Antigravity...',
                        hintStyle: const TextStyle(color: Color(0xFF94A3B8)),
                        filled: true,
                        fillColor: const Color(0xFF0F172A),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 9,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(20),
                          borderSide: BorderSide.none,
                        ),
                      ),
                      onSubmitted: (_) => _send(),
                    ),
                  ),
                  const SizedBox(width: 6),
                  IconButton(
                    key: const Key('chat_send_button'),
                    icon: _isUploading
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              valueColor: AlwaysStoppedAnimation<Color>(Color(0xFF38BDF8)),
                            ),
                          )
                        : const Icon(Icons.send_rounded),
                    color: const Color(0xFF38BDF8),
                    onPressed: _isUploading ? null : _send,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String formatWibTime(DateTime timestamp) {
  final wib = timestamp.toUtc().add(const Duration(hours: 7));
  return '${DateFormat('HH:mm').format(wib)} WIB';
}

class _ChatMessageBubble extends StatelessWidget {
  final ChatMessage message;
  final ValueChanged<String>? onAnswer;
  final Future<bool> Function({
    required int stepIndex,
    required List<Map<String, dynamic>> answers,
    required String formattedText,
  })? onAnswerStructured;

  const _ChatMessageBubble({
    super.key,
    required this.message,
    this.onAnswer,
    this.onAnswerStructured,
  });

  @override
  Widget build(BuildContext context) {
    final isUser = message.sender == 'user';
    final isSystem = message.sender == 'system';
    final timeStr = formatWibTime(message.timestamp);

    Color bgColor;
    if (isUser) {
      bgColor = const Color(0xFF0369A1); // Sky 700
    } else if (isSystem) {
      bgColor = const Color(0xFF7F1D1D); // Red 900
    } else {
      bgColor = const Color(0xFF1E293B); // Slate 800
    }

    return RepaintBoundary(
      child: Align(
        alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          constraints: BoxConstraints(
            maxWidth: MediaQuery.sizeOf(context).width * 0.85,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(14),
            border: isUser
                ? null
                : Border.all(color: const Color(0xFF334155).withAlpha(150)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    isUser
                        ? 'You'
                        : (isSystem ? 'System Error' : 'Antigravity Agent'),
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: isUser
                          ? const Color(0xFFBAE6FD)
                          : (isSystem
                              ? const Color(0xFFFECACA)
                              : const Color(0xFF38BDF8)),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    timeStr,
                    style: TextStyle(
                      fontSize: 10,
                      color: Colors.white.withAlpha(128),
                    ),
                  ),
                  if (!isUser && message.text.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    InkWell(
                      onTap: () {
                        Clipboard.setData(ClipboardData(text: message.text));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Pesan disalin ke clipboard'),
                            duration: Duration(seconds: 1),
                          ),
                        );
                      },
                      borderRadius: BorderRadius.circular(4),
                      child: Padding(
                        padding: const EdgeInsets.all(2),
                        child: Icon(
                          Icons.copy_rounded,
                          size: 14,
                          color: Colors.white.withAlpha(140),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 4),
            if (!isUser && (message.tasks.isNotEmpty || message.activeTask != null)) ...[
              Container(
                margin: const EdgeInsets.only(top: 4, bottom: 6),
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0xFF0F172A).withAlpha(180),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFF334155).withAlpha(120)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ...message.tasks.map((task) {
                      final isActive = task == message.activeTask;
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2.0),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(top: 2.0, right: 6.0),
                              child: isActive
                                  ? const SizedBox(
                                      width: 12,
                                      height: 12,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        valueColor: AlwaysStoppedAnimation<Color>(Color(0xFF38BDF8)),
                                      ),
                                    )
                                  : const Icon(
                                      Icons.check_circle_rounded,
                                      size: 13,
                                      color: Color(0xFF10B981),
                                    ),
                            ),
                            Expanded(
                              child: Text(
                                task,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: isActive ? const Color(0xFF38BDF8) : const Color(0xFF94A3B8),
                                  fontWeight: isActive ? FontWeight.w600 : FontWeight.normal,
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    }),
                    if (message.activeTask != null && !message.tasks.contains(message.activeTask))
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2.0),
                        child: Row(
                          children: [
                            const SizedBox(
                              width: 12,
                              height: 12,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                valueColor: AlwaysStoppedAnimation<Color>(Color(0xFF38BDF8)),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                message.activeTask!,
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Color(0xFF38BDF8),
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
            if (message.text.isNotEmpty)
              _MemoizedMarkdownBody(text: message.text),
            if (message.questions != null && message.questions!.isNotEmpty)
              _InteractiveQuestionCard(
                questions: message.questions!,
                stepIndex: message.stepIndex,
                onAnswer: onAnswer,
                onAnswerStructured: onAnswerStructured,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MemoizedMarkdownBody extends StatefulWidget {
  final String text;

  const _MemoizedMarkdownBody({required this.text});

  @override
  State<_MemoizedMarkdownBody> createState() => _MemoizedMarkdownBodyState();
}

class _MemoizedMarkdownBodyState extends State<_MemoizedMarkdownBody> {
  static final MarkdownStyleSheet _markdownStyle = MarkdownStyleSheet(
    p: const TextStyle(color: Colors.white, fontSize: 14),
    code: const TextStyle(
      backgroundColor: Color(0xFF0F172A),
      color: Color(0xFF38BDF8),
      fontFamily: 'monospace',
      fontSize: 12,
    ),
    codeblockDecoration: BoxDecoration(
      color: const Color(0xFF0F172A),
      borderRadius: BorderRadius.circular(8),
    ),
  );

  late Widget _cachedMarkdown;

  @override
  void initState() {
    super.initState();
    _cachedMarkdown = _buildMarkdown(widget.text);
  }

  @override
  void didUpdateWidget(covariant _MemoizedMarkdownBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) {
      _cachedMarkdown = _buildMarkdown(widget.text);
    }
  }

  Widget _buildMarkdown(String data) {
    return MarkdownBody(
      data: data,
      selectable: false,
      styleSheet: _markdownStyle,
    );
  }

  @override
  Widget build(BuildContext context) => _cachedMarkdown;
}

class _InteractiveQuestionCard extends StatefulWidget {
  final List<Map<String, dynamic>> questions;
  final int? stepIndex;
  final ValueChanged<String>? onAnswer;
  final Future<bool> Function({
    required int stepIndex,
    required List<Map<String, dynamic>> answers,
    required String formattedText,
  })? onAnswerStructured;

  const _InteractiveQuestionCard({
    required this.questions,
    this.stepIndex,
    this.onAnswer,
    this.onAnswerStructured,
  });

  @override
  State<_InteractiveQuestionCard> createState() => _InteractiveQuestionCardState();
}

class _InteractiveQuestionCardState extends State<_InteractiveQuestionCard> {
  final Map<int, Set<String>> _selectedOptions = {};
  bool _submitted = false;
  String _submittedText = '';

  @override
  void initState() {
    super.initState();
    for (int i = 0; i < widget.questions.length; i++) {
      final q = widget.questions[i];
      final opts = (q['options'] as List?)?.map((e) => e.toString()).toList() ?? [];
      final isMulti = q['is_multi_select'] == true;
      if (opts.isNotEmpty && !isMulti) {
        _selectedOptions[i] = {opts.first};
      } else {
        _selectedOptions[i] = {};
      }
    }
  }

  Future<void> _submit() async {
    if (_submitted) return;
    final List<Map<String, dynamic>> structuredAnswers = [];
    final List<String> answerLines = [];
    for (int i = 0; i < widget.questions.length; i++) {
      final q = widget.questions[i];
      final selected = _selectedOptions[i] ?? {};
      final ans = selected.join(', ');
      final qTitle = q['question']?.toString() ?? '';
      final isMulti = q['is_multi_select'] == true;
      final optionsList = (q['options'] as List?)?.map((e) => e.toString()).toList() ?? [];

      structuredAnswers.add({
        'question': qTitle,
        'options': optionsList,
        'is_multi_select': isMulti,
        'selected_option_ids': selected.toList(),
        'write_in_response': '',
        'skipped': false,
      });

      if (ans.isNotEmpty) {
        if (widget.questions.length > 1) {
          answerLines.add('A${i + 1}: $ans');
        } else {
          answerLines.add('A1: $ans');
        }
      }
    }
    if (answerLines.isEmpty) return;
    final fullAnswer = answerLines.join('\n');
    setState(() {
      _submitted = true;
      _submittedText = fullAnswer;
    });

    if (widget.onAnswerStructured != null && widget.stepIndex != null) {
      final ok = await widget.onAnswerStructured!(
        stepIndex: widget.stepIndex!,
        answers: structuredAnswers,
        formattedText: fullAnswer,
      );
      if (!ok && mounted) {
        setState(() {
          _submitted = false;
          _submittedText = '';
        });
      }
    } else {
      widget.onAnswer?.call(fullAnswer);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(top: 8, bottom: 4),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF0F172A).withAlpha(220),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFF0284C7), width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.help_outline_rounded, color: Color(0xFF38BDF8), size: 18),
              const SizedBox(width: 8),
              const Text(
                'Pertanyaan dari Antigravity',
                style: TextStyle(
                  color: Color(0xFF38BDF8),
                  fontWeight: FontWeight.bold,
                  fontSize: 13,
                ),
              ),
              const Spacer(),
              if (_submitted)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xFF10B981).withAlpha(40),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.check_circle_rounded, color: Color(0xFF10B981), size: 12),
                      SizedBox(width: 4),
                      Text(
                        'Terkirim',
                        style: TextStyle(color: Color(0xFF10B981), fontSize: 11, fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          ...List.generate(widget.questions.length, (qIdx) {
            final q = widget.questions[qIdx];
            final qText = q['question']?.toString() ?? 'Pilih salah satu:';
            final opts = (q['options'] as List?)?.map((e) => e.toString()).toList() ?? [];
            final isMulti = q['is_multi_select'] == true;
            final currentSelected = _selectedOptions[qIdx] ?? {};

            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (widget.questions.length > 1)
                  Text(
                    'Pertanyaan ${qIdx + 1}: $qText',
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13),
                  )
                else
                  Text(
                    qText,
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13),
                  ),
                const SizedBox(height: 6),
                ...opts.map((opt) {
                  final isChecked = currentSelected.contains(opt);
                  final isRec = opt.startsWith('(Recommended)');
                  return InkWell(
                    onTap: _submitted
                        ? null
                        : () {
                            setState(() {
                              if (isMulti) {
                                if (isChecked) {
                                  currentSelected.remove(opt);
                                } else {
                                  currentSelected.add(opt);
                                }
                              } else {
                                currentSelected.clear();
                                currentSelected.add(opt);
                              }
                              _selectedOptions[qIdx] = currentSelected;
                            });
                          },
                    borderRadius: BorderRadius.circular(6),
                    child: Container(
                      margin: const EdgeInsets.symmetric(vertical: 3),
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                      decoration: BoxDecoration(
                        color: isChecked
                            ? const Color(0xFF0284C7).withAlpha(40)
                            : const Color(0xFF1E293B).withAlpha(120),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: isChecked
                              ? const Color(0xFF38BDF8)
                              : (isRec ? const Color(0xFF0284C7).withAlpha(100) : const Color(0xFF334155)),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            isMulti
                                ? (isChecked ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded)
                                : (isChecked ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded),
                            color: isChecked ? const Color(0xFF38BDF8) : const Color(0xFF64748B),
                            size: 18,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              opt,
                              style: TextStyle(
                                color: isChecked ? Colors.white : const Color(0xFFCBD5E1),
                                fontSize: 12,
                                fontWeight: isChecked || isRec ? FontWeight.w600 : FontWeight.normal,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }),
                const SizedBox(height: 8),
              ],
            );
          }),
          if (!_submitted)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: _submit,
                  icon: const Icon(Icons.send_rounded, size: 14),
                  label: const Text('Kirim Jawaban ke Antigravity'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF0284C7),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(6),
                    ),
                    textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                  ),
                ),
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'Jawaban dikirim: $_submittedText',
                style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11, fontStyle: FontStyle.italic),
              ),
            ),
        ],
      ),
    );
  }
}
