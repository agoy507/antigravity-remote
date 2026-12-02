import 'package:flutter/material.dart';
import '../../core/remote_controller.dart';

Future<bool> showOpenProjectDialog(
  BuildContext context,
  RemoteController controller,
) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (_) => _OpenProjectDialog(controller: controller),
  );
  if (result == true && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Folder project berhasil dibuka & diaktifkan'),
        duration: Duration(seconds: 2),
        backgroundColor: Color(0xFF0F172A),
      ),
    );
  }
  return result == true;
}

Future<bool> showCreateProjectDialog(
  BuildContext context,
  RemoteController controller,
) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (_) => _CreateProjectDialog(controller: controller),
  );
  if (result == true && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Project baru berhasil dibuat & siap digunakan'),
        duration: Duration(seconds: 2),
        backgroundColor: Color(0xFF0F172A),
      ),
    );
  }
  return result == true;
}

String _suggestParentPath(RemoteController controller) {
  final activePath = controller.activeProject?.path ?? controller.serverStatus.workspaceRoot;
  if (activePath.isEmpty) return '';
  final norm = activePath.replaceAll(RegExp(r'[/\\]+$'), '');
  final slashIdx = norm.lastIndexOf('/');
  final backIdx = norm.lastIndexOf(r'\');
  final splitIdx = slashIdx > backIdx ? slashIdx : backIdx;
  if (splitIdx <= 0) return activePath;
  return norm.substring(0, splitIdx);
}

class _HostDirectoryBrowser extends StatelessWidget {
  final bool loading;
  final bool browseSupported;
  final String parentPath;
  final List<String> roots;
  final List<Map<String, String>> directories;
  final ValueChanged<String> onSelectPath;

  const _HostDirectoryBrowser({
    required this.loading,
    required this.browseSupported,
    required this.parentPath,
    required this.roots,
    required this.directories,
    required this.onSelectPath,
  });

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 20),
        child: Center(
          child: SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF38BDF8)),
          ),
        ),
      );
    }

    if (!browseSupported) {
      return Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: const Color(0xFF0F172A),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: const Color(0xFF334155)),
        ),
        child: const Text(
          'Browser folder tidak tersedia (atau bridge server belum diperbarui). Anda tetap bisa mengetik path folder PC secara manual di atas.',
          style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (roots.isNotEmpty || parentPath.isNotEmpty)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                if (parentPath.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ActionChip(
                      key: const Key('btn_browse_up'),
                      backgroundColor: const Color(0xFF0F172A),
                      side: const BorderSide(color: Color(0xFF334155)),
                      avatar: const Icon(Icons.arrow_upward_rounded, size: 14, color: Color(0xFF38BDF8)),
                      label: const Text('Naik', style: TextStyle(color: Colors.white, fontSize: 11)),
                      onPressed: () => onSelectPath(parentPath),
                    ),
                  ),
                for (final root in roots)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ActionChip(
                      backgroundColor: const Color(0xFF0F172A),
                      side: const BorderSide(color: Color(0xFF334155)),
                      label: Text(root, style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 11)),
                      onPressed: () => onSelectPath(root),
                    ),
                  ),
              ],
            ),
          ),
        const SizedBox(height: 6),
        Container(
          constraints: const BoxConstraints(maxHeight: 190),
          decoration: BoxDecoration(
            color: const Color(0xFF0F172A),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: const Color(0xFF334155)),
          ),
          child: Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            clipBehavior: Clip.antiAlias,
            child: directories.isEmpty
                ? const Padding(
                    padding: EdgeInsets.all(14),
                    child: Text(
                      'Tidak ada subfolder di direktori ini.',
                      style: TextStyle(color: Color(0xFF64748B), fontSize: 12),
                      textAlign: TextAlign.center,
                    ),
                  )
                : ListView.separated(
                    shrinkWrap: true,
                    itemCount: directories.length,
                    separatorBuilder: (_, __) => const Divider(color: Color(0xFF1E293B), height: 1),
                    itemBuilder: (context, index) {
                      final dir = directories[index];
                      final name = dir['name'] ?? '';
                      final dirPath = dir['path'] ?? '';
                      return ListTile(
                        dense: true,
                        visualDensity: VisualDensity.compact,
                        leading: const Icon(Icons.folder_rounded, color: Color(0xFF38BDF8), size: 18),
                        title: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white, fontSize: 12),
                        ),
                        trailing: const Icon(Icons.chevron_right_rounded, color: Color(0xFF64748B), size: 18),
                        onTap: () => onSelectPath(dirPath),
                      );
                    },
                  ),
          ),
        ),
      ],
    );
  }
}

class _OpenProjectDialog extends StatefulWidget {
  final RemoteController controller;

  const _OpenProjectDialog({required this.controller});

  @override
  State<_OpenProjectDialog> createState() => _OpenProjectDialogState();
}

class _OpenProjectDialogState extends State<_OpenProjectDialog> {
  late final TextEditingController _pathCtrl;
  bool _loadingBrowse = true;
  bool _browseSupported = true;
  bool _submitting = false;
  bool _openInIde = true;
  String _parentPath = '';
  List<String> _roots = const [];
  List<Map<String, String>> _directories = const [];
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _pathCtrl = TextEditingController(text: _suggestParentPath(widget.controller));
    _loadDirectory(null);
  }

  @override
  void dispose() {
    _pathCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadDirectory(String? targetPath) async {
    setState(() {
      _loadingBrowse = true;
      _errorText = null;
    });
    final data = await widget.controller.browseHostDirectories(targetPath);
    if (!mounted) return;
    if (data == null) {
      setState(() {
        _loadingBrowse = false;
        _browseSupported = false;
      });
      return;
    }

    final currentPath = data['current_path']?.toString() ?? '';
    final parentPath = data['parent_path']?.toString() ?? '';
    final roots = (data['roots'] as List<dynamic>? ?? const [])
        .map((e) => e.toString())
        .toList();
    final dirs = (data['directories'] as List<dynamic>? ?? const [])
        .whereType<Map>()
        .map((m) => {
              'name': (m['name'] ?? '').toString(),
              'path': (m['path'] ?? '').toString(),
            })
        .toList();

    setState(() {
      _loadingBrowse = false;
      _browseSupported = true;
      if (currentPath.isNotEmpty) {
        _pathCtrl.text = currentPath;
      }
      _parentPath = parentPath;
      _roots = roots;
      _directories = dirs;
    });
  }

  Future<void> _submit() async {
    setState(() {
      _submitting = true;
      _errorText = null;
    });
    final res = await widget.controller.openProjectPath(
      _pathCtrl.text,
      openInIde: _openInIde,
    );
    if (!mounted) return;
    if (res.success) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _submitting = false;
        _errorText = res.error ?? 'Gagal membuka folder project';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: const Color(0xFF1E293B),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: Color(0xFF334155)),
      ),
      title: const Row(
        children: [
          Icon(Icons.folder_open_rounded, color: Color(0xFF38BDF8), size: 22),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              'Buka Folder Project PC',
              style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('input_open_project_path'),
                      controller: _pathCtrl,
                      style: const TextStyle(color: Colors.white, fontSize: 12),
                      decoration: const InputDecoration(
                        labelText: 'Path Folder di PC',
                        labelStyle: TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                        filled: true,
                        fillColor: Color(0xFF0F172A),
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  IconButton(
                    key: const Key('btn_browse_go'),
                    tooltip: 'Buka path ini di browser',
                    icon: const Icon(Icons.subdirectory_arrow_left_rounded, color: Color(0xFF38BDF8)),
                    onPressed: _loadingBrowse ? null : () => _loadDirectory(_pathCtrl.text),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              _HostDirectoryBrowser(
                loading: _loadingBrowse,
                browseSupported: _browseSupported,
                parentPath: _parentPath,
                roots: _roots,
                directories: _directories,
                onSelectPath: (p) => _loadDirectory(p),
              ),
              const SizedBox(height: 8),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                controlAffinity: ListTileControlAffinity.leading,
                activeColor: const Color(0xFF38BDF8),
                value: _openInIde,
                onChanged: (v) => setState(() => _openInIde = v ?? true),
                title: const Text(
                  'Buka juga di Antigravity IDE PC',
                  style: TextStyle(color: Color(0xFFCBD5E1), fontSize: 12),
                ),
              ),
              if (_errorText != null) ...[
                const SizedBox(height: 6),
                Text(
                  _errorText!,
                  style: const TextStyle(color: Color(0xFFF87171), fontSize: 12),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _submitting ? null : () => Navigator.of(context).pop(false),
          child: const Text('Batal', style: TextStyle(color: Color(0xFF94A3B8))),
        ),
        ElevatedButton.icon(
          key: const Key('btn_confirm_open_project'),
          icon: const Icon(Icons.check_rounded, size: 16),
          label: Text(_submitting ? 'Membuka...' : 'Buka Folder Ini'),
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFF0284C7),
            foregroundColor: Colors.white,
          ),
          onPressed: _submitting ? null : _submit,
        ),
      ],
    );
  }
}

class _CreateProjectDialog extends StatefulWidget {
  final RemoteController controller;

  const _CreateProjectDialog({required this.controller});

  @override
  State<_CreateProjectDialog> createState() => _CreateProjectDialogState();
}

class _CreateProjectDialogState extends State<_CreateProjectDialog> {
  static final RegExp _invalidNameRegex = RegExp(r'[<>:"/\\|?*\x00-\x1f]');

  late final TextEditingController _parentCtrl;
  late final TextEditingController _nameCtrl;
  bool _showBrowser = false;
  bool _loadingBrowse = false;
  bool _browseSupported = true;
  bool _submitting = false;
  bool _openInIde = true;
  String _parentPath = '';
  List<String> _roots = const [];
  List<Map<String, String>> _directories = const [];
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _parentCtrl = TextEditingController(text: _suggestParentPath(widget.controller));
    _nameCtrl = TextEditingController();
    _loadDirectory(null, overwriteParent: _parentCtrl.text.isEmpty);
  }

  @override
  void dispose() {
    _parentCtrl.dispose();
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadDirectory(String? targetPath, {bool overwriteParent = true}) async {
    setState(() {
      _loadingBrowse = true;
      _errorText = null;
    });
    final data = await widget.controller.browseHostDirectories(targetPath);
    if (!mounted) return;
    if (data == null) {
      setState(() {
        _loadingBrowse = false;
        _browseSupported = false;
      });
      return;
    }

    final currentPath = data['current_path']?.toString() ?? '';
    final parentPath = data['parent_path']?.toString() ?? '';
    final roots = (data['roots'] as List<dynamic>? ?? const [])
        .map((e) => e.toString())
        .toList();
    final dirs = (data['directories'] as List<dynamic>? ?? const [])
        .whereType<Map>()
        .map((m) => {
              'name': (m['name'] ?? '').toString(),
              'path': (m['path'] ?? '').toString(),
            })
        .toList();

    setState(() {
      _loadingBrowse = false;
      _browseSupported = true;
      if (overwriteParent && currentPath.isNotEmpty) {
        _parentCtrl.text = currentPath;
      }
      _parentPath = parentPath;
      _roots = roots;
      _directories = dirs;
    });
  }

  String? _validateName(String raw) {
    final clean = raw.trim();
    if (clean.isEmpty) return 'Nama folder project tidak boleh kosong';
    if (clean.length > 100) return 'Nama folder maksimal 100 karakter';
    if (clean == '.' || clean == '..' || clean.endsWith('.')) {
      return 'Nama folder tidak valid';
    }
    if (_invalidNameRegex.hasMatch(clean)) {
      return r'Nama folder tidak boleh berisi / \ : * ? " < > |';
    }
    return null;
  }

  String _previewFullPath() {
    final parent = _parentCtrl.text.trim().replaceAll(RegExp(r'[/\\]+$'), '');
    final name = _nameCtrl.text.trim();
    if (parent.isEmpty || name.isEmpty) return '';
    final sep = parent.contains('/') && !parent.contains(r'\') ? '/' : r'\';
    return '$parent$sep$name';
  }

  Future<void> _submit() async {
    final nameErr = _validateName(_nameCtrl.text);
    if (nameErr != null) {
      setState(() => _errorText = nameErr);
      return;
    }
    if (_parentCtrl.text.trim().isEmpty) {
      setState(() => _errorText = 'Folder induk tidak boleh kosong');
      return;
    }

    setState(() {
      _submitting = true;
      _errorText = null;
    });
    final res = await widget.controller.createProject(
      parentPath: _parentCtrl.text,
      name: _nameCtrl.text,
      openInIde: _openInIde,
    );
    if (!mounted) return;
    if (res.success) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _submitting = false;
        _errorText = res.error ?? 'Gagal membuat project baru';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final preview = _previewFullPath();
    return AlertDialog(
      backgroundColor: const Color(0xFF1E293B),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: Color(0xFF334155)),
      ),
      title: const Row(
        children: [
          Icon(Icons.create_new_folder_rounded, color: Color(0xFF38BDF8), size: 22),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              'Buat Project Baru di PC',
              style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('input_create_project_parent'),
                      controller: _parentCtrl,
                      onChanged: (_) => setState(() {}),
                      style: const TextStyle(color: Colors.white, fontSize: 12),
                      decoration: const InputDecoration(
                        labelText: 'Lokasi Folder Induk di PC',
                        labelStyle: TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                        filled: true,
                        fillColor: Color(0xFF0F172A),
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  OutlinedButton(
                    key: const Key('btn_toggle_parent_browser'),
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: Color(0xFF334155)),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                    ),
                    onPressed: () {
                      final next = !_showBrowser;
                      setState(() => _showBrowser = next);
                      if (next) {
                        _loadDirectory(_parentCtrl.text);
                      }
                    },
                    child: Text(
                      _showBrowser ? 'Tutup' : 'Pilih',
                      style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 12),
                    ),
                  ),
                ],
              ),
              if (_showBrowser) ...[
                const SizedBox(height: 8),
                _HostDirectoryBrowser(
                  loading: _loadingBrowse,
                  browseSupported: _browseSupported,
                  parentPath: _parentPath,
                  roots: _roots,
                  directories: _directories,
                  onSelectPath: (p) => _loadDirectory(p),
                ),
              ],
              const SizedBox(height: 12),
              TextField(
                key: const Key('input_create_project_name'),
                controller: _nameCtrl,
                autofocus: true,
                onChanged: (_) => setState(() {}),
                style: const TextStyle(color: Colors.white, fontSize: 13),
                decoration: const InputDecoration(
                  labelText: 'Nama Folder Project Baru',
                  hintText: 'contoh: my-new-app',
                  hintStyle: TextStyle(color: Color(0xFF64748B), fontSize: 12),
                  labelStyle: TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                  filled: true,
                  fillColor: Color(0xFF0F172A),
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              if (preview.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  'Lokasi akhir: $preview',
                  style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
              const SizedBox(height: 6),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                controlAffinity: ListTileControlAffinity.leading,
                activeColor: const Color(0xFF38BDF8),
                value: _openInIde,
                onChanged: (v) => setState(() => _openInIde = v ?? true),
                title: const Text(
                  'Buka juga di Antigravity IDE PC',
                  style: TextStyle(color: Color(0xFFCBD5E1), fontSize: 12),
                ),
              ),
              if (_errorText != null) ...[
                const SizedBox(height: 6),
                Text(
                  _errorText!,
                  style: const TextStyle(color: Color(0xFFF87171), fontSize: 12),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _submitting ? null : () => Navigator.of(context).pop(false),
          child: const Text('Batal', style: TextStyle(color: Color(0xFF94A3B8))),
        ),
        ElevatedButton.icon(
          key: const Key('btn_confirm_create_project'),
          icon: const Icon(Icons.create_new_folder_rounded, size: 16),
          label: Text(_submitting ? 'Membuat...' : 'Buat & Buka'),
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFF0284C7),
            foregroundColor: Colors.white,
          ),
          onPressed: _submitting ? null : _submit,
        ),
      ],
    );
  }
}
