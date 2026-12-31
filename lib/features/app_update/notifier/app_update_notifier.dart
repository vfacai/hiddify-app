import 'package:hiddify/core/app_info/app_info_provider.dart';
import 'package:hiddify/core/localization/locale_preferences.dart';
import 'package:hiddify/core/model/environment.dart';
import 'package:hiddify/core/preferences/general_preferences.dart';
import 'package:hiddify/core/preferences/preferences_provider.dart';
import 'package:hiddify/core/utils/preferences_utils.dart';
import 'package:hiddify/features/app_update/data/app_update_data_providers.dart';
import 'package:hiddify/features/app_update/model/app_update_failure.dart';
import 'package:hiddify/features/app_update/model/remote_version_entity.dart';
import 'package:hiddify/features/app_update/notifier/app_update_state.dart';
import 'package:hiddify/features/member/member_page.dart';
import 'package:hiddify/utils/utils.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:upgrader/upgrader.dart';
import 'package:version/version.dart';

part 'app_update_notifier.g.dart';

/// The store's own update prompt, where a store lookup works: Google Play, and the App Store on
/// iOS. Null elsewhere: outside a store the app checks its releases itself (AppUpdateNotifier),
/// the Mac App Store and the Microsoft Store update their apps on their own, and a Mac App Store
/// lookup by bundle id would find the iOS app, which has the same one.
@riverpod
Upgrader? upgrader(Ref ref) {
  final release = ref.watch(appInfoProvider).requireValue.release;
  final store = switch (release) {
    Release.googlePlay when PlatformUtils.isAndroid => UpgraderPlayStore(),
    Release.appStore when PlatformUtils.isIOS => UpgraderAppStore(),
    _ => null,
  };
  if (store == null) return null;
  return Upgrader(
    storeController: UpgraderStoreController(onAndroid: () => store, oniOS: () => store),
    messages: UpgraderMessages(code: ref.watch(localePreferencesProvider).languageCode),
  );
}

@Riverpod(keepAlive: true)
class AppUpdateNotifier extends _$AppUpdateNotifier with AppLogger {
  @override
  AppUpdateState build() => const AppUpdateState.initial();

  PreferencesEntry<String?, dynamic> get _ignoreReleasePref => PreferencesEntry(
    preferences: ref.read(sharedPreferencesProvider).requireValue,
    key: 'ignored_release_version',
    defaultValue: null,
  );

  Version _parseRemoteVersion(String value) {
    final normalized = value.trim().replaceFirst(RegExp(r'^[vV]'), '');
    final match = RegExp(
      r'^(\d+(?:\.\d+)*)(-[0-9A-Za-z.-]+)?(\+[0-9A-Za-z.-]+)?$',
    ).firstMatch(normalized);
    if (match == null) {
      throw FormatException('Invalid version: ' + value);
    }

    final parts = match.group(1)!.split('.');
    while (parts.length < 3) {
      parts.add('0');
    }

    return Version.parse(
      parts.join('.') + (match.group(2) ?? '') + (match.group(3) ?? ''),
    );
  }

  Future<AppUpdateState> check() async {
    loggy.debug("checking for update");
    state = const AppUpdateState.checking();

    final appInfo = ref.read(appInfoProvider).requireValue;
    if (!appInfo.release.allowCustomUpdateChecker) {
      loggy.debug("custom update checkers are not allowed for [" + appInfo.release.name + "] release");
      return state = const AppUpdateState.disabled();
    }

    try {
      // 更新信息统一从 config.txt 的 <app> 区块获取，不再请求 GitHub Releases。
      final config = await MemberPage.getRemoteAppUpdateConfig();
      if (config == null) {
        throw StateError('无法获取 config.txt 中的 <app> 更新配置');
      }

      final remoteVersion = (config['版本号'] ?? '').trim();
      if (remoteVersion.isEmpty) {
        throw StateError('远程更新配置缺少版本号');
      }

      final latestVersion = _parseRemoteVersion(remoteVersion);
      final currentVersion = _parseRemoteVersion(appInfo.version);

      if (latestVersion <= currentVersion) {
        loggy.info("already using latest version[" + currentVersion.toString() + "], remote: [" + latestVersion.toString() + "]");
        return state = const AppUpdateState.notAvailable();
      }

      final forceUpdate = (config['强制更新'] ?? '').trim().toLowerCase() == 'true';
      final downloadUrl = MemberPage.getRemoteAppUpdateDownloadUrl(config);
      if (downloadUrl.isEmpty) {
        throw StateError('远程更新配置没有当前平台可用的下载地址');
      }

      final remote = RemoteVersionEntity(
        version: remoteVersion,
        buildNumber: appInfo.buildNumber,
        releaseTag: remoteVersion,
        preRelease: false,
        url: downloadUrl,
        publishedAt: DateTime.now(),
        flavor: appInfo.environment,
        changelog: (config['更新说明'] ?? '').trim().isEmpty
            ? null
            : (config['更新说明'] ?? '').trim(),
      );

      if (!forceUpdate && remoteVersion == _ignoreReleasePref.read()) {
        loggy.debug("ignored release [" + remoteVersion + "]");
        return state = AppUpdateStateIgnored(remote);
      }

      loggy.debug("new version available from config.txt: " + remoteVersion);
      return state = AppUpdateState.available(remote);
    } catch (error, stackTrace) {
      loggy.warning("failed to check remote app update config", error, stackTrace);
      return state = AppUpdateState.error(
        AppUpdateFailure.unexpected(error, stackTrace),
      );
    }
  }

  PreferencesEntry<int, dynamic> get _lastCheckPref => PreferencesEntry(
    preferences: ref.read(sharedPreferencesProvider).requireValue,
    key: 'last_update_check',
    defaultValue: 0,
  );

  /// Outside a store, at most once a day and unless the user turned it off: the release this copy
  /// can update to, when there is one the user did not ignore.
  Future<RemoteVersionEntity?> checkOnStart() async {
    if (!ref.read(appInfoProvider).requireValue.release.allowCustomUpdateChecker) return null;
    if (!ref.read(Preferences.autoCheckUpdates)) return null;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastCheckPref.read() < const Duration(days: 1).inMilliseconds) return null;
    await _lastCheckPref.write(now);
    return switch (await check()) {
      AppUpdateStateAvailable(:final versionInfo) => versionInfo,
      _ => null,
    };
  }

  Future<void> ignoreRelease(RemoteVersionEntity version) async {
    loggy.debug("ignoring release [${version.version}]");
    await _ignoreReleasePref.write(version.version);
    state = AppUpdateStateIgnored(version);
  }
}
