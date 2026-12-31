import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../controllers/chat_controller.dart';
import '../controllers/theme_controller.dart';
import '../routes/app_routes.dart';
import '../theme/app_colors.dart';
import 'ownmind_logo.dart';

class ChatSidebar extends StatelessWidget {
  final VoidCallback onNewChat;
  final ValueChanged<String> onSelectChat;
  final ValueChanged<String> onDeleteChat;
  final bool showNewChatButton;
  final VoidCallback? onCloseDrawer;

  const ChatSidebar({
    super.key,
    required this.onNewChat,
    required this.onSelectChat,
    required this.onDeleteChat,
    this.showNewChatButton = true,
    this.onCloseDrawer,
  });

  void _navigate(BuildContext context, String route) {
    onCloseDrawer?.call();
    Get.toNamed(route);
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = Get.find<ChatController>();
    final themeCtrl = Get.isRegistered<ThemeController>()
        ? Get.find<ThemeController>()
        : null;
    final muted = ThemeController.mutedText(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Minimal editorial brand header
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 12, 12),
          child: Row(
            children: [
              const OwnMindLogo(size: 28, showShadow: false),
              const SizedBox(width: 10),
              Text(
                'OwnMind',
                style: AppColors.serifStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                  color: context.text,
                  letterSpacing: -0.3,
                ),
              ),
              const Spacer(),
              if (showNewChatButton)
                IconButton(
                  tooltip: 'New chat',
                  onPressed: onNewChat,
                  icon: Icon(
                    Icons.edit_square,
                    size: 19,
                    color: context.textM,
                  ),
                  constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                ),
            ],
          ),
        ),

        // Clean rounded "New chat" action
        if (showNewChatButton)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
            child: Material(
              color: context.bgCard,
              borderRadius: BorderRadius.circular(12),
              child: InkWell(
                onTap: onNewChat,
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  height: 44,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: context.border),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.add_rounded, size: 18, color: context.text),
                      const SizedBox(width: 8),
                      Text(
                        'New chat',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: context.text,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),

        // Section label
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
          child: Text(
            'CHATS',
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              color: context.textD,
              letterSpacing: 0.9,
            ),
          ),
        ),

        // Chat list (isolated from streamingText so zero per-token rebuilds!)
        Expanded(
          child: Obx(() {
            final chats = ctrl.chats;
            final activeId = ctrl.activeChatId.value;
            if (chats.isEmpty) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.chat_bubble_outline_rounded,
                        size: 32,
                        color: context.textD,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'No conversations yet',
                        style: TextStyle(fontSize: 13, color: context.textD),
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                ),
              );
            }

            return ListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              itemCount: chats.length,
              itemBuilder: (context, index) {
                final chat = chats[index];
                final isActive = chat.id == activeId;

                return Padding(
                  key: ValueKey(chat.id),
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Material(
                    color: isActive ? context.bgHover : Colors.transparent,
                    borderRadius: BorderRadius.circular(10),
                    child: InkWell(
                      onTap: () => onSelectChat(chat.id),
                      borderRadius: BorderRadius.circular(10),
                      hoverColor: context.bgHover.withValues(alpha: 0.7),
                      child: Padding(
                        padding: const EdgeInsets.only(
                          left: 12,
                          right: 2,
                          top: 2,
                          bottom: 2,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                chat.title,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: isActive
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                                  color: isActive ? context.text : context.textM,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            // Delete button with >=48dp accessible touch target
                            IconButton(
                              tooltip: 'Delete chat',
                              onPressed: () =>
                                  _confirmDelete(context, chat.id, chat.title),
                              icon: Icon(
                                Icons.close_rounded,
                                size: 15,
                                color: context.textD,
                              ),
                              constraints: const BoxConstraints(
                                minWidth: 48,
                                minHeight: 48,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            );
          }),
        ),

        // Quick navigation section
        Container(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: context.borderFaint)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _navTile(
                context,
                icon: Icons.layers_outlined,
                label: 'Models',
                onTap: () => _navigate(context, AppRoutes.modelLibrary),
              ),
              _navTile(
                context,
                icon: Icons.api_rounded,
                label: 'API Endpoints',
                onTap: () => _navigate(context, AppRoutes.apiEndpoints),
              ),
              _navTile(
                context,
                icon: Icons.article_outlined,
                label: 'Logs',
                onTap: () => _navigate(context, AppRoutes.logs),
              ),
              _navTile(
                context,
                icon: Icons.tune_rounded,
                label: 'Settings',
                onTap: () => _navigate(context, AppRoutes.settings),
              ),
            ],
          ),
        ),

        // Footer: local badge + theme toggle pill
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 6, 12, 12),
          child: Row(
            children: [
              Icon(Icons.lock_outline_rounded, size: 13.5, color: muted),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Stored locally',
                  style: TextStyle(fontSize: 11.5, color: muted),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (themeCtrl != null)
                Obx(() {
                  final dark = themeCtrl.isDarkMode;
                  return Material(
                    color: context.bgCard,
                    borderRadius: BorderRadius.circular(20),
                    child: InkWell(
                      onTap: themeCtrl.toggleTheme,
                      borderRadius: BorderRadius.circular(20),
                      child: Container(
                        height: 32,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: context.border),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              dark
                                  ? Icons.dark_mode_rounded
                                  : Icons.light_mode_rounded,
                              size: 13.5,
                              color: context.text,
                            ),
                            const SizedBox(width: 5),
                            Text(
                              dark ? 'Dark' : 'Light',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w500,
                                color: context.text,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }),
            ],
          ),
        ),
      ],
    );
  }

  Widget _navTile(
    BuildContext context, {
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 40),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              children: [
                Icon(icon, size: 17, color: context.textM),
                const SizedBox(width: 10),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: context.textM,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _confirmDelete(BuildContext context, String chatId, String chatTitle) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: context.bgCard,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          'Delete Chat',
          style: TextStyle(
            color: context.text,
            fontSize: 16,
            fontWeight: FontWeight.w600,
          ),
        ),
        content: Text(
          'Delete "$chatTitle"?\nThis action cannot be undone.',
          style: TextStyle(color: context.textM, fontSize: 14),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(
              'Cancel',
              style: TextStyle(color: ThemeController.mutedText(context)),
            ),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(ctx);
              onDeleteChat(chatId);
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: ThemeController.redButtonFill,
              foregroundColor: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
  }
}
