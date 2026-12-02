import 'package:flutter/material.dart';
import '../core/app_update_service.dart';
import '../core/remote_controller.dart';
import 'tabs/chat_tab.dart';
import 'tabs/files_tab.dart';
import 'tabs/terminal_tab.dart';
import 'tabs/approvals_tab.dart';
import 'tabs/system_tab.dart';
import 'drawer/projects_drawer.dart';

class MainRemoteScreen extends StatefulWidget {
  final RemoteController controller;
  final AppUpdateService? updateService;

  const MainRemoteScreen({
    super.key,
    required this.controller,
    this.updateService,
  });

  @override
  State<MainRemoteScreen> createState() => _MainRemoteScreenState();
}

class _MainRemoteScreenState extends State<MainRemoteScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 5, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0F172A),
      drawer: ProjectsDrawer(controller: widget.controller),
      appBar: AppBar(
        backgroundColor: const Color(0xFF1E293B),
        elevation: 0,
        leading: Builder(
          builder: (ctx) => IconButton(
            key: const Key('btn_open_projects_drawer'),
            icon: const Icon(Icons.folder_special_outlined, color: Color(0xFF38BDF8)),
            tooltip: 'Daftar Projects Antigravity',
            onPressed: () => Scaffold.of(ctx).openDrawer(),
          ),
        ),
        title: ListenableBuilder(
          listenable: widget.controller,
          builder: (context, _) {
            final activeProjName = widget.controller.activeProject?.name ??
                widget.controller.serverStatus.workspaceRoot.split(r'\').last;

            return Row(
              children: [
                Container(
                  width: 9,
                  height: 9,
                  decoration: BoxDecoration(
                    color: widget.controller.isConnected
                        ? const Color(0xFF22C55E) // Green 500
                        : const Color(0xFFF59E0B), // Amber 500
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 8),
                const Text(
                  'Antigravity',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(width: 6),
                Builder(
                  builder: (ctx) => GestureDetector(
                    onTap: () => Scaffold.of(ctx).openDrawer(),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0284C7).withAlpha(120),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: const Color(0xFF38BDF8).withAlpha(150)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.folder_open, size: 12, color: Color(0xFF38BDF8)),
                          const SizedBox(width: 4),
                          Text(
                            activeProjName.isNotEmpty ? activeProjName : 'Workspace',
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh, color: Color(0xFF94A3B8)),
            tooltip: 'Segarkan',
            onPressed: () {
              widget.controller.fetchStatus();
              widget.controller.fetchProjects();
              widget.controller.fetchApprovals();
            },
          ),
          IconButton(
            icon: const Icon(Icons.logout, color: Colors.redAccent),
            tooltip: 'Putuskan Koneksi',
            onPressed: () => widget.controller.disconnect(),
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          indicatorColor: const Color(0xFF38BDF8),
          labelColor: const Color(0xFF38BDF8),
          unselectedLabelColor: const Color(0xFF94A3B8),
          tabs: [
            const Tab(icon: Icon(Icons.chat_bubble_outline), text: 'Prompt'),
            const Tab(icon: Icon(Icons.folder_outlined), text: 'Files'),
            const Tab(icon: Icon(Icons.terminal), text: 'Console'),
            Tab(
              icon: ListenableBuilder(
                listenable: widget.controller,
                builder: (context, _) {
                  final pendingCount =
                      widget.controller.pendingApprovals.length;
                  return Badge(
                    isLabelVisible: pendingCount > 0,
                    label: Text('$pendingCount'),
                    child: const Icon(Icons.verified_user_outlined),
                  );
                },
              ),
              text: 'Approvals',
            ),
            const Tab(icon: Icon(Icons.analytics_outlined), text: 'System'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          ChatTab(controller: widget.controller),
          FilesTab(controller: widget.controller),
          TerminalTab(controller: widget.controller),
          ApprovalsTab(controller: widget.controller),
          SystemTab(
            controller: widget.controller,
            updateService: widget.updateService,
          ),
        ],
      ),
    );
  }
}
