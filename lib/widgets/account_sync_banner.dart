import 'package:flutter/material.dart';
import '../app_controller.dart';

class AccountSyncBanner extends StatelessWidget {
  const AccountSyncBanner({super.key, required this.controller});
  final AppController controller;
  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: controller,
    builder: (context, _) {
      final c = controller;
      if (!c.signedIn ||
          (c.accountSyncMessage == null &&
              c.favoriteSyncError == null &&
              c.pendingFavoritesCount == 0)) {
        return const SizedBox.shrink();
      }
      final error = c.accountSyncError ?? c.favoriteSyncError;
      return Semantics(
        liveRegion: true,
        child: Container(
          margin: const EdgeInsets.fromLTRB(16, 6, 16, 6),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: error == null
                ? const Color(0xFFEAF1E5)
                : const Color(0xFFFFF0E5),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Icon(
                    c.accountSyncing
                        ? Icons.sync
                        : error != null
                        ? Icons.cloud_off_outlined
                        : Icons.cloud_done_outlined,
                    size: 18,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      c.accountSyncMessage ??
                          (c.pendingFavoritesCount > 0
                              ? '${c.pendingFavoritesCount} 项收藏等待同步'
                              : '收藏同步未完成'),
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                  if (!c.accountSyncing &&
                      (error != null || c.pendingFavoritesCount > 0))
                    TextButton(
                      onPressed: () => c.synchronizeAccount(),
                      child: const Text('重试'),
                    ),
                ],
              ),
              if (c.accountSyncing)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(5),
                    child: LinearProgressIndicator(
                      value: c.accountSyncProgress,
                      minHeight: 4,
                    ),
                  ),
                ),
              if (error != null && !c.accountSyncing)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    error,
                    style: const TextStyle(fontSize: 11, height: 1.5),
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}
