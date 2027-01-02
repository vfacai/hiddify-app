import 'package:gap/gap.dart';
import 'package:go_router/go_router.dart';
import 'package:hiddify/core/localization/translations.dart';
import 'package:hiddify/core/model/failures.dart';
import 'package:hiddify/core/notification/in_app_notification_controller.dart';
import 'package:hiddify/core/router/dialog/dialog_notifier.dart';
import 'package:hiddify/features/profile/overview/profiles_notifier.dart';
import 'package:hiddify/features/profile/overview/profiles_update_dialog.dart';
import 'package:hiddify/features/profile/widget/profile_tile.dart';
import 'package:hiddify/utils/utils.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

class ProfilesModal extends HookConsumerWidget {
  const ProfilesModal({super.key});

  // 删除全部本地配置（订阅和单节点），不影响服务器端数据。
  Future<void> _deleteAllProfiles(WidgetRef ref) async {
    final profiles = ref.read(profilesNotifierProvider).asData?.value ?? [];
    if (profiles.isEmpty) {
      final t = ref.read(translationsProvider).requireValue;
      ref.read(inAppNotificationControllerProvider).showInfoToast(t.common.empty);
      return;
    }

    final t = ref.read(translationsProvider).requireValue;
    final isChinese = t.pages.profiles.title == '配置文件';
    final confirmed = await ref.read(dialogNotifierProvider.notifier).showConfirmation(
      title: isChinese ? '删除全部配置' : 'Delete all profiles',
      message: isChinese
          ? '确定删除全部订阅和单节点配置吗？此操作无法撤销。只会删除本设备上的配置，不会影响会员账号、VIP 或服务器端订阅数据。'
          : 'Delete all subscriptions and individual profiles? This cannot be undone. Only profiles stored on this device will be deleted; your account, VIP status and server-side subscriptions will not be affected.',
      icon: Icons.delete_forever_rounded,
      positiveBtnTxt: isChinese ? '全部删除' : 'Delete all',
    );
    if (!confirmed) return;

    await ref.read(profilesNotifierProvider.notifier).deleteProfiles(profiles);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(translationsProvider).requireValue;
    final asyncProfiles = ref.watch(profilesNotifierProvider);

    ref.listen(profilesNotifierProvider, (_, next) {
      if (next.hasValue && next.value!.isEmpty) {
        if (context.canPop()) context.pop();
      }
    });

    final initialSize = PlatformUtils.isDesktop ? .60 : .35;
    return SafeArea(
      child: asyncProfiles.when(
        data: (data) => DraggableScrollableSheet(
          initialChildSize: initialSize,
          maxChildSize: 0.85,
          expand: false,
          builder: (context, scrollController) => ScrollConfiguration(
            behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
            child: Stack(
              children: [
                ListView.separated(
                  // 底部预留两行操作按钮的空间，避免遮挡最后一个订阅或节点。
                  padding: const EdgeInsets.all(12).copyWith(bottom: 12 + 8 + 112),
                  separatorBuilder: (context, index) => const Gap(12),
                  controller: scrollController,
                  itemBuilder: (context, index) => ProfileTile(key: ValueKey(data[index].id), profile: data[index]),
                  itemCount: data.length,
                ),
                Positioned(
                  bottom: 0,
                  left: 16,
                  right: 16,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: FilledButton.icon(
                                label: Text(t.common.sort, maxLines: 1, overflow: TextOverflow.ellipsis),
                                icon: const Icon(Icons.sort_rounded),
                                onPressed: () => ref.read(dialogNotifierProvider.notifier).showSortProfiles(),
                              ),
                            ),
                            const Gap(8),
                            Expanded(
                              child: FilledButton.icon(
                                label: Text(
                                  t.pages.profiles.updateSubscriptions,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                icon: const Icon(Icons.sync_rounded),
                                onPressed: () => startProfilesUpdate(ref),
                              ),
                            ),
                          ],
                        ),
                        const Gap(8),
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton.icon(
                            label: const Text('删除全部'),
                            icon: const Icon(Icons.delete_forever_rounded),
                            style: FilledButton.styleFrom(
                              backgroundColor: Theme.of(context).colorScheme.errorContainer,
                              foregroundColor: Theme.of(context).colorScheme.onErrorContainer,
                            ),
                            onPressed: () => _deleteAllProfiles(ref),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, stackTrace) => Text(t.presentShortError(error)),
      ),
    );
  }
}
