import 'package:flutter/material.dart';
import '../../core/remote_controller.dart';
import 'project_action_dialogs.dart';

class ProjectsDrawer extends StatefulWidget {
  final RemoteController controller;

  const ProjectsDrawer({super.key, required this.controller});

  @override
  State<ProjectsDrawer> createState() => _ProjectsDrawerState();
}

class _ProjectsDrawerState extends State<ProjectsDrawer> {
  bool _isProjectsExpanded = false;

  void _confirmDeleteConversation(BuildContext context, String convId, String title) {
    showDialog(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: const Color(0xFF1E293B),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: Color(0xFF334155)),
        ),
        title: const Row(
          children: [
            Icon(Icons.delete_outline_rounded, color: Color(0xFFEF4444), size: 22),
            SizedBox(width: 8),
            Text(
              'Hapus Percakapan?',
              style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
            ),
          ],
        ),
        content: Text(
          'Percakapan "$title" akan dihapus secara permanen dari database Antigravity PC.',
          style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 13, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx),
            child: const Text('Batal', style: TextStyle(color: Color(0xFF94A3B8))),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFEF4444),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            onPressed: () async {
              Navigator.pop(dialogCtx);
              final ok = await widget.controller.deleteConversation(convId);
              if (context.mounted && ok) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Percakapan berhasil dihapus'),
                    duration: Duration(seconds: 2),
                    backgroundColor: Color(0xFF0F172A),
                  ),
                );
              }
            },
            child: const Text('Hapus'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Drawer(
      backgroundColor: const Color(0xFF0F172A), // Slate 900
      child: SafeArea(
        child: ListenableBuilder(
          listenable: widget.controller,
          builder: (context, _) {
            final projects = widget.controller.projects;
            final activeProj = widget.controller.activeProject;
            final conversations = widget.controller.conversations;

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Drawer Header
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: const BoxDecoration(
                    color: Color(0xFF1E293B),
                    border: Border(bottom: BorderSide(color: Color(0xFF334155))),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(
                            Icons.folder_special_rounded,
                            color: Color(0xFF38BDF8),
                            size: 24,
                          ),
                          const SizedBox(width: 10),
                          const Expanded(
                            child: Text(
                              'Projects Antigravity',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.refresh, size: 20, color: Color(0xFF94A3B8)),
                            tooltip: 'Segarkan',
                            onPressed: () => widget.controller.fetchProjects(),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        activeProj != null
                            ? 'Aktif: ${activeProj.name}'
                            : 'Pilih Project di bawah',
                        style: const TextStyle(
                          color: Color(0xFF38BDF8),
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (activeProj != null)
                        Text(
                          activeProj.path,
                          style: const TextStyle(
                            color: Color(0xFF94A3B8),
                            fontSize: 11,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                    ],
                  ),
                ),

                // New Chat & Project Actions
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ElevatedButton.icon(
                        key: const Key('btn_new_chat'),
                        icon: const Icon(Icons.add_comment_rounded, size: 18),
                        label: const Text('Mulai Chat Baru'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF0284C7),
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        onPressed: () {
                          widget.controller.startNewChat();
                          Navigator.pop(context);
                        },
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              key: const Key('btn_open_project_folder'),
                              icon: const Icon(Icons.folder_open_rounded, size: 16, color: Color(0xFF38BDF8)),
                              label: const Text(
                                'Buka Folder',
                                style: TextStyle(color: Colors.white, fontSize: 12),
                              ),
                              style: OutlinedButton.styleFrom(
                                side: const BorderSide(color: Color(0xFF334155)),
                                padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                              onPressed: () async {
                                final opened = await showOpenProjectDialog(context, widget.controller);
                                if (opened && context.mounted) {
                                  Navigator.pop(context);
                                }
                              },
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: OutlinedButton.icon(
                              key: const Key('btn_create_project'),
                              icon: const Icon(Icons.create_new_folder_rounded, size: 16, color: Color(0xFF38BDF8)),
                              label: const Text(
                                'Project Baru',
                                style: TextStyle(color: Colors.white, fontSize: 12),
                              ),
                              style: OutlinedButton.styleFrom(
                                side: const BorderSide(color: Color(0xFF334155)),
                                padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                              onPressed: () async {
                                final created = await showCreateProjectDialog(context, widget.controller);
                                if (created && context.mounted) {
                                  Navigator.pop(context);
                                }
                              },
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),

                // Collapsible Projects Section Header
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          'PROJECT (${projects.length})',
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Color(0xFF94A3B8),
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 0.5,
                          ),
                        ),
                      ),
                      InkWell(
                        borderRadius: BorderRadius.circular(4),
                        onTap: () {
                          setState(() {
                            _isProjectsExpanded = !_isProjectsExpanded;
                          });
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          child: Row(
                            children: [
                              Text(
                                _isProjectsExpanded ? 'Sembunyikan' : 'Ganti Project',
                                style: const TextStyle(
                                  color: Color(0xFF38BDF8),
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(width: 4),
                              Icon(
                                _isProjectsExpanded
                                    ? Icons.keyboard_arrow_up_rounded
                                    : Icons.keyboard_arrow_down_rounded,
                                color: const Color(0xFF38BDF8),
                                size: 16,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                // Projects List (Collapsible)
                if (_isProjectsExpanded)
                  Container(
                    constraints: const BoxConstraints(maxHeight: 140),
                    margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E293B).withAlpha(120),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFF334155)),
                    ),
                    child: projects.isEmpty
                        ? const Center(
                            child: Text(
                              'Belum ada project ditemukan di PC',
                              style: TextStyle(color: Color(0xFF64748B), fontSize: 12),
                            ),
                          )
                        : ListView.builder(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            shrinkWrap: true,
                            itemCount: projects.length,
                            itemBuilder: (context, index) {
                              final p = projects[index];
                              final isActive = p.path == activeProj?.path || p.isActive;

                              return Material(
                                color: isActive ? const Color(0xFF1E293B) : Colors.transparent,
                                child: ListTile(
                                  dense: true,
                                  visualDensity: VisualDensity.compact,
                                  leading: Icon(
                                    isActive ? Icons.folder_open_rounded : Icons.folder_rounded,
                                    color: isActive ? const Color(0xFF38BDF8) : const Color(0xFF94A3B8),
                                    size: 18,
                                  ),
                                  title: Text(
                                    p.name,
                                    style: TextStyle(
                                      color: isActive ? Colors.white : const Color(0xFFCBD5E1),
                                      fontSize: 12,
                                      fontWeight: isActive ? FontWeight.bold : FontWeight.normal,
                                    ),
                                  ),
                                  subtitle: Text(
                                    p.path,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(color: Color(0xFF64748B), fontSize: 10),
                                  ),
                                  trailing: Text(
                                    '${p.conversationCount}',
                                    style: TextStyle(
                                      color: isActive ? const Color(0xFF38BDF8) : const Color(0xFF94A3B8),
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  onTap: () {
                                    widget.controller.selectProject(p);
                                    setState(() {
                                      _isProjectsExpanded = false;
                                    });
                                  },
                                ),
                              );
                            },
                          ),
                  ),

                const Divider(color: Color(0xFF334155), height: 16),

                // Conversations List (Dominates drawer space)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'RIWAYAT CHAT (${conversations.length})',
                        style: const TextStyle(
                          color: Color(0xFF94A3B8),
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 0.5,
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: conversations.isEmpty
                      ? const Center(
                          child: Text(
                            'Belum ada riwayat percakapan untuk project ini.',
                            style: TextStyle(color: Color(0xFF64748B), fontSize: 12),
                            textAlign: TextAlign.center,
                          ),
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          itemCount: conversations.length,
                          itemBuilder: (context, index) {
                            final c = conversations[index];
                            final isCurrent = c.id == widget.controller.activeConversationId;

                            return Padding(
                              padding: const EdgeInsets.symmetric(vertical: 2),
                              child: Material(
                                color: isCurrent ? const Color(0xFF1E293B) : Colors.transparent,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                  side: isCurrent
                                      ? const BorderSide(color: Color(0xFF38BDF8), width: 1)
                                      : BorderSide.none,
                                ),
                                child: ListTile(
                                  dense: true,
                                  leading: Icon(
                                    Icons.chat_bubble_outline_rounded,
                                    size: 18,
                                    color: isCurrent ? const Color(0xFF38BDF8) : const Color(0xFF64748B),
                                  ),
                                  title: Text(
                                    c.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: isCurrent ? const Color(0xFF38BDF8) : Colors.white,
                                      fontSize: 13,
                                      fontWeight: isCurrent ? FontWeight.bold : FontWeight.normal,
                                    ),
                                  ),
                                  subtitle: c.preview.isNotEmpty
                                      ? Text(
                                          c.preview,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(color: Color(0xFF64748B), fontSize: 11),
                                        )
                                      : null,
                                  trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        '${c.stepCount} steps',
                                        style: const TextStyle(color: Color(0xFF475569), fontSize: 10),
                                      ),
                                      const SizedBox(width: 4),
                                      IconButton(
                                        icon: const Icon(Icons.delete_outline_rounded, size: 16),
                                        color: const Color(0xFF64748B),
                                        hoverColor: const Color(0xFFEF4444).withAlpha(40),
                                        tooltip: 'Hapus Chat',
                                        onPressed: () {
                                          _confirmDeleteConversation(context, c.id, c.title);
                                        },
                                      ),
                                    ],
                                  ),
                                  onTap: () async {
                                    await widget.controller.loadConversationMessages(c.id);
                                    if (context.mounted) {
                                      Navigator.pop(context);
                                    }
                                  },
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
