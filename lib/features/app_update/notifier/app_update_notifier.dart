import 'package:hiddify/core/app_info/app_info_provider.dart';
import 'package:hiddify/core/localization/locale_preferences.dart';
import 'package:hiddify/core/model/environment.dart';
import 'package:hiddify/core/preferences/general_preferences.dart';
import 'package:hiddify/core/preferences/preferences_provider.dart';
import 'package:hiddify/core/utils/preferences_utils.dart';
import 'dart:io';

import 'package:hiddify/features/member/member_page.dart';
import 'package:hiddify/features/app_update/model/app_update_failure.dart';
import 'package:hiddify/features/app_update/model/remote_version_entity.dart';
import 'package:hiddify/features/app_update/notifier/app_update_state.dart';
import 'package:hiddify/utils/utils.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:upgrader/upgrader.dart';
import 'package:version/version.dart';

part 'app_update_notifier.g.dart';

/// The store's own update prompt, where a store lookup works: Google Play, and the App Store on
/// iOS. Null elsewhere: outside a store the app checks its releases itself (AppUpdateNotifier),
/// the Mac App Store and the Microsoft Store update their apps on their own, and a Mac App Store
/// lookup by bundle id would find the iOS app, which has the same one.
// 不再使用 Google Play / App Store 的独立更新检测，所有平台统一读取远程 <app> 配置。
@riverpod
Upgrader? upgrader(Ref ref) => null;

@Riverpod(keepAlive: true)
class AppUpdateNotifier extends _$AppUpdateNotifier with AppLogger {
  @override
  AppUpdateState build() => const AppUpdateState.initial();

  PreferencesEntry<String?, dynamic> get _ignoreReleasePref => PreferencesEntry(
    preferences: ref.read(sharedPreferencesProvider).requireValue,
    key: 'ignored_release_version',
    defaultValue: null,
  );

  // 手动检测和启动自动检测共用这里。
  // 更新信息不再从 GitHub Releases 获取，而是读取 MemberPage 中的远程 <app> 配置。
  Future<AppUpdateState> check() async {
    loggy.debug("checking for update");
    state = const AppUpdateState.checking();

    try {
      final appInfo = ref.read(appInfoProvider).requireValue;
      final config = await MemberPage.getRemoteAppUpdateConfig();

      if (config == null) {
        return state = AppUpdateState.error(const AppUpdateFailure.unexpected());
      }

      final rawVersion = (config['版本号'] ?? '').trim();
      final version = rawVersion.replaceFirst(RegExp(r'^[vV]'), '');
      final updateInfo = (config['更新说明'] ?? '').trim();
      final forceUpdate = (config['强制更新'] ?? 'false').trim().toLowerCase() == 'true';

      // 根据当前系统选择对应的两条下载地址。
      final platformName = Platform.isWindows
          ? 'Windows'
          : Platform.isAndroid
              ? 'Android'
              : Platform.isIOS
                  ? 'iOS'
                  : Platform.isMacOS
                      ? 'macOS'
                      : Platform.isLinux
                          ? 'Linux'
                          : '';

      if (platformName.isEmpty) {
        loggy.warning('unsupported platform for app update');
        return state = const AppUpdateState.disabled();
      }

      var downloadUrl1 = (config['${platformName}下载地址1'] ?? '').trim();
      var downloadUrl2 = (config['${platformName}下载地址2'] ?? '').trim();

      // 只有一个地址时，两个用途都使用这个地址。
      if (downloadUrl1.isEmpty) downloadUrl1 = downloadUrl2;
      if (downloadUrl2.isEmpty) downloadUrl2 = downloadUrl1;

      if (downloadUrl1.isEmpty) {
        loggy.warning('remote app update config has no download URL for $platformName');
        return state = AppUpdateState.error(const AppUpdateFailure.unexpected());
      }

      MemberPage.forceAppUpdate = forceUpdate;

      final assets = <ReleaseAsset>[];
      void addAsset(String name) {
        assets.add(
          ReleaseAsset(
            name: name,
            url: downloadUrl1,
            fallbackUrl: downloadUrl2 == downloadUrl1 ? null : downloadUrl2,
            size: 0,
          ),
        );
      }

      // 文件名只用于匹配现有安装器逻辑；实际下载地址来自远程配置。
      if (Platform.isAndroid) {
        addAsset('Hiddify-Android-arm64.apk');
        addAsset('Hiddify-Android-arm7.apk');
        addAsset('Hiddify-Android-x86_64.apk');
        addAsset('Hiddify-Android-universal.apk');
      } else if (Platform.isWindows) {
        addAsset('Hiddify-Windows-Setup-x64.exe');
      } else if (Platform.isMacOS) {
        addAsset('Hiddify-MacOS.dmg');
      } else if (Platform.isLinux) {
        addAsset('Hiddify-Linux-x64.AppImage');
        addAsset('Hiddify-Linux-arm64.AppImage');
        addAsset('Hiddify-Debian-x64.deb');
        addAsset('Hiddify-Debian-arm64.deb');
      }

      final remote = RemoteVersionEntity(
        version: version,
        buildNumber: '',
        releaseTag: version,
        preRelease: false,
        // “打开下载地址”使用第二地址；没有第二地址时使用第一地址。
        url: downloadUrl2,
        publishedAt: DateTime.now(),
        flavor: Environment.prod,
        assets: assets,
        changelog: updateInfo.isEmpty ? null : updateInfo,
      );

      try {
        // 示例配置写 1.0 也可以，比较时自动补成 1.0.0。
        final compareVersion = version.split('-').first;
        final versionParts = compareVersion.split('.');
        final normalizedVersion = versionParts.length == 2
            ? '${compareVersion}.0'
            : compareVersion;

        final latestVersion = Version.parse(normalizedVersion);
        final currentVersion = Version.parse(appInfo.version);

        if (latestVersion > currentVersion) {
          if (!forceUpdate && remote.version == _ignoreReleasePref.read()) {
            loggy.debug("ignored release [${remote.version}]");
            return state = AppUpdateStateIgnored(remote);
          }

          loggy.debug("new version available: $remote");
          return state = AppUpdateState.available(remote);
        }

        loggy.info("already using latest version[$currentVersion], remote: [${remote.version}]");
        return state = const AppUpdateState.notAvailable();
      } catch (error, stackTrace) {
        loggy.warning("error parsing versions", error, stackTrace);
        return state = AppUpdateState.error(
          AppUpdateFailure.unexpected(error, stackTrace),
        );
      }
    } catch (error, stackTrace) {
      loggy.warning("failed to read remote app update config", error, stackTrace);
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
    // 强制更新版本不允许加入忽略列表。
    if (MemberPage.forceAppUpdate) return;
    loggy.debug("ignoring release [${version.version}]");
    await _ignoreReleasePref.write(version.version);
    state = AppUpdateStateIgnored(version);
  }
}
