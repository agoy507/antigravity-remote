import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/remote_controller.dart';

class FilesTab extends StatefulWidget {
  final RemoteController controller;

  const FilesTab({super.key, required this.controller});

  @override
  State<FilesTab> createState() => _FilesTabState();
}

class _FilesTabState extends State<FilesTab> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  int _selectedSegment = 0; // 0: Files, 1: Git Diff
  bool _isLoading = false;

  // File tree state
  String _currentPath = '';
  List<dynamic> _items = [];

  // Git diff state
  String _gitDiff = '';
  String _gitStatus = '';
  bool _hasGitChanges = false;

  @override
  void initState() {
    super.initState();
    _loadFileTree();
    _loadGitDiff();
  }

  Future<void> _loadFileTree([String path = '']) async {
    setState(() => _isLoading = true);
    final data = await widget.controller.fetchFileTree(path);
    if (mounted) {
      setState(() {
        _isLoading = false;
        if (data != null) {
          _currentPath = data['current_path'] ?? '';
          _items = (data['items'] as List<dynamic>?) ?? [];
        }
      });
    }
  }

  Future<void> _loadGitDiff() async {
    final data = await widget.controller.fetchGitDiff();
    if (mounted && data != null) {
      setState(() {
        _gitDiff = data['diff'] ?? '';
        _gitStatus = data['status'] ?? '';
        _hasGitChanges = data['has_changes'] ?? false;
      });
    }
  }

  void _navigateUp() {
    if (_currentPath.isEmpty) return;
    final parts = _currentPath.split('/');
    if (parts.length <= 1) {
      _loadFileTree('');
    } else {
      parts.removeLast();
      _loadFileTree(parts.join('/'));
    }
  }

  Future<void> _openFile(String path, String name) async {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(
        child: CircularProgressIndicator(color: Color(0xFF38BDF8)),
      ),
    );

    final content = await widget.controller.fetchFileContent(path);
    if (!mounted) return;
    Navigator.of(context, rootNavigator: true).pop(); // dismiss loading

    if (content == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Gagal membaca file atau file biner')),
      );
      return;
    }

    _showContentDialog(name, path, content);
  }

  void _showContentDialog(String title, String path, String content) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF0F172A),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => DraggableScrollableSheet(
        initialChildSize: 0.85,
        minChildSize: 0.5,
        maxChildSize: 0.95,
        expand: false,
        builder: (_, scrollController) => Column(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: const BoxDecoration(
                color: Color(0xFF1E293B),
                borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.code, color: Color(0xFF38BDF8), size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      title,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 15,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.copy, color: Color(0xFF94A3B8), size: 20),
                    tooltip: 'Salin Kode',
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: content));
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Konten file disalin ke clipboard')),
                      );
                    },
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white70),
                    onPressed: () => Navigator.of(ctx).pop(),
                  ),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                controller: scrollController,
                padding: const EdgeInsets.all(12),
                child: SelectableText(
                  content,
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 12,
                    color: Color(0xFFCBD5E1),
                    height: 1.4,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Column(
      children: [
        // Top Segmented Bar
        Container(
          color: const Color(0xFF1E293B),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            children: [
              Expanded(
                child: SegmentedButton<int>(
                  segments: const [
                    ButtonSegment(
                      value: 0,
                      label: Text('File Explorer'),
                      icon: Icon(Icons.folder_open, size: 16),
                    ),
                    ButtonSegment(
                      value: 1,
                      label: Text('Git Diff'),
                      icon: Icon(Icons.difference_outlined, size: 16),
                    ),
                  ],
                  selected: {_selectedSegment},
                  onSelectionChanged: (set) {
                    setState(() => _selectedSegment = set.first);
                    if (_selectedSegment == 1) {
                      _loadGitDiff();
                    }
                  },
                  style: ButtonStyle(
                    backgroundColor: WidgetStateProperty.resolveWith((states) {
                      if (states.contains(WidgetState.selected)) {
                        return const Color(0xFF0284C7);
                      }
                      return const Color(0xFF0F172A);
                    }),
                    foregroundColor: WidgetStateProperty.all(Colors.white),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                icon: const Icon(Icons.refresh, color: Color(0xFF38BDF8), size: 20),
                tooltip: 'Segarkan',
                onPressed: _selectedSegment == 0
                    ? () => _loadFileTree(_currentPath)
                    : _loadGitDiff,
              ),
            ],
          ),
        ),

        // Body
        Expanded(
          child: _selectedSegment == 0 ? _buildFileTree() : _buildGitDiffView(),
        ),
      ],
    );
  }

  Widget _buildFileTree() {
    if (_isLoading) {
      return const Center(
        child: CircularProgressIndicator(color: Color(0xFF38BDF8)),
      );
    }

    return Column(
      children: [
        // Path navigation bar
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          color: const Color(0xFF0F172A),
          child: Row(
            children: [
              if (_currentPath.isNotEmpty)
                IconButton(
                  icon: const Icon(Icons.arrow_upward, color: Color(0xFF38BDF8), size: 20),
                  tooltip: 'Folder Sebelumnya',
                  onPressed: _navigateUp,
                ),
              const Icon(Icons.home_work_outlined, color: Color(0xFF94A3B8), size: 18),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  _currentPath.isEmpty ? '/' : '/$_currentPath',
                  style: const TextStyle(
                    color: Color(0xFF94A3B8),
                    fontSize: 13,
                    fontFamily: 'monospace',
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 1, color: Color(0xFF334155)),

        // Files and directories list
        Expanded(
          child: _items.isEmpty
              ? const Center(
                  child: Text(
                    'Folder kosong',
                    style: TextStyle(color: Color(0xFF64748B)),
                  ),
                )
              : ListView.separated(
                  itemCount: _items.length,
                  separatorBuilder: (_, __) =>
                      const Divider(height: 1, color: Color(0xFF1E293B)),
                  itemBuilder: (context, index) {
                    final item = _items[index];
                    final isDir = item['is_directory'] == true;
                    final name = item['name'] ?? '';
                    final path = item['path'] ?? '';
                    final size = item['size'] as int? ?? 0;

                    return ListTile(
                      dense: true,
                      leading: Icon(
                        isDir ? Icons.folder : Icons.insert_drive_file_outlined,
                        color: isDir ? const Color(0xFFFBBF24) : const Color(0xFF38BDF8),
                        size: 22,
                      ),
                      title: Text(
                        name,
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: isDir ? FontWeight.w600 : FontWeight.normal,
                          fontSize: 13,
                        ),
                      ),
                      trailing: isDir
                          ? const Icon(Icons.chevron_right, color: Color(0xFF64748B), size: 18)
                          : Text(
                              _formatFileSize(size),
                              style: const TextStyle(color: Color(0xFF64748B), fontSize: 11),
                            ),
                      onTap: () {
                        if (isDir) {
                          _loadFileTree(path);
                        } else {
                          _openFile(path, name);
                        }
                      },
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildGitDiffView() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Status summary card
          if (_gitStatus.isNotEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              margin: const EdgeInsets.only(bottom: 12),
              decoration: BoxDecoration(
                color: const Color(0xFF1E293B),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFF334155)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        _hasGitChanges ? Icons.sync_problem : Icons.check_circle_outline,
                        color: _hasGitChanges ? const Color(0xFFF59E0B) : const Color(0xFF22C55E),
                        size: 18,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        _hasGitChanges ? 'Status Perubahan Git' : 'Git Workspace Bersih',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _gitStatus.trim(),
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 11,
                      color: Color(0xFF94A3B8),
                    ),
                  ),
                ],
              ),
            ),

          // Diff viewer
          if (_gitDiff.trim().isEmpty)
            const Center(
              child: Padding(
                padding: EdgeInsets.all(32.0),
                child: Column(
                  children: [
                    Icon(Icons.done_all, color: Color(0xFF22C55E), size: 40),
                    SizedBox(height: 12),
                    Text(
                      'Tidak ada perubahan diff di branch aktif.',
                      style: TextStyle(color: Color(0xFF94A3B8)),
                    ),
                  ],
                ),
              ),
            )
          else
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFF0F172A),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFF334155)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: _gitDiff.split('\n').map((line) {
                  Color textColor = const Color(0xFFCBD5E1);
                  Color? bgColor;

                  if (line.startsWith('+') && !line.startsWith('+++')) {
                    textColor = const Color(0xFF4ADE80); // green
                    bgColor = const Color(0xFF14532D).withAlpha(80);
                  } else if (line.startsWith('-') && !line.startsWith('---')) {
                    textColor = const Color(0xFFF87171); // red
                    bgColor = const Color(0xFF7F1D1D).withAlpha(80);
                  } else if (line.startsWith('@@')) {
                    textColor = const Color(0xFF38BDF8); // cyan
                  } else if (line.startsWith('diff --git')) {
                    textColor = const Color(0xFFFBBF24); // amber
                  }

                  return Container(
                    width: double.infinity,
                    color: bgColor,
                    padding: const EdgeInsets.symmetric(vertical: 1),
                    child: Text(
                      line,
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11,
                        color: textColor,
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
        ],
      ),
    );
  }

  String _formatFileSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}
