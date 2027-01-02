import 'package:gap/gap.dart';
import 'package:go_router/go_router.dart';
import 'package:hiddify/core/localization/translations.dart';
import 'package:hiddify/core/model/failures.dart';
import 'package:hiddify/core/notification/in_app_notification_controller.dart';
import 'package:hiddify/core/router/bottom_sheets/bottom_sheets_notifier.dart';
import 'package:hiddify/core/router/dialog/dialog_notifier.dart';
import 'package:hiddify/features/profile/notifier/active_profile_notifier.dart';
import 'package:hiddify/features/profile/overview/profiles_notifier.dart';
import 'package:hiddify/features/profile/overview/profiles_update_dialog.dart';
import 'package:hiddify/features/profile/widget/profile_tile.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

class ProfilesPage extends HookConsumerWidget {
  const ProfilesPage({super.key});

  Future<void> _removeInactive(WidgetRef ref) async {
    final notifier = ref.read(profilesNotifierProvider.notifier);
    final inactive = await notifier.findInactive();
    if (inactive.isEmpty) {
      final t = ref.read(translationsProvider).requireValue;
      ref.read(inAppNotificationControllerProvider).showInfoToast(t.pages.profiles.removeInactive.none);
      return;
    }
    final ids = await ref.read(dialogNotifierProvider.notifier).showRemoveInactiveProfiles(inactive);
    if (ids == null || ids.isEmpty) return;
    await notifier.deleteProfiles([
      for (final item in inactive)
        if (ids.contains(item.profile.id)) item.profile,
    ]);
  }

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

    ref.listen(hasAnyProfileProvider, (_, next) {
      if (next.value == false) {
        context.goNamed('home');
      }
    });

    return Scaffold(
      appBar: AppBar(
        title: Text(t.pages.profiles.title),
        actions: [
          IconButton(
            onPressed: () => startProfilesUpdate(ref),
            icon: const Icon(Icons.sync_rounded),
            tooltip: t.pages.profiles.updateSubscriptions,
          ),
          IconButton(
            onPressed: () => _removeInactive(ref),
            icon: const Icon(Icons.delete_sweep_rounded),
            tooltip: t.pages.profiles.removeInactive.action,
          ),
          IconButton(
            onPressed: () => ref.read(dialogNotifierProvider.notifier).showSortProfiles(),
            icon: const Icon(Icons.sort_rounded),
            tooltip: t.common.sort,
          ),
          IconButton(
            onPressed: () => _deleteAllProfiles(ref),
            icon: const Icon(Icons.delete_forever_rounded),
            tooltip: t.pages.profiles.title == '配置文件' ? '删除全部配置' : 'Delete all profiles',
          ),
          const Gap(8),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () async => await ref.read(bottomSheetsNotifierProvider.notifier).showAddProfile(),
        label: Text(t.pages.profiles.add),
        icon: const Icon(Icons.add_rounded),
      ),
      body: asyncProfiles.when(
        data: (data) => ReorderableListView.builder(
          padding: const EdgeInsets.all(12).copyWith(bottom: 84),
          buildDefaultDragHandles: false,
          // onReorderItem reports newIndex already adjusted for the dragged item's removal
          onReorderItem: (oldIndex, newIndex) =>
              ref.read(profilesNotifierProvider.notifier).reorder(oldIndex, newIndex),
          itemBuilder: (context, index) => Padding(
            // the gap a separated list would put between items, kept on the item itself
            key: ValueKey(data[index].id),
            padding: EdgeInsets.only(bottom: index < data.length - 1 ? 12 : 0),
            child: ProfileTile(profile: data[index], dragIndex: index),
          ),
          itemCount: data.length,
        ),
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, stackTrace) => Text(t.presentShortError(error)),
      ),
    );
  }
}
