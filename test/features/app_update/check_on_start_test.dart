import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/core/app_info/app_info_provider.dart';
import 'package:hiddify/core/model/app_info_entity.dart';
import 'package:hiddify/core/model/environment.dart';
import 'package:hiddify/core/preferences/preferences_provider.dart';
import 'package:hiddify/features/app_update/notifier/app_update_notifier.dart';
import 'package:hiddify/features/member/member_page.dart';
import 'package:hiddify/features/app_update/notifier/app_update_state.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

// #2674: the daily check at start can be turned off in About; a check from About still runs.
void main() {
  var configAsked = 0;

  Future<ProviderContainer> containerWith(Map<String, Object> stored) async {
    SharedPreferences.setMockInitialValues(stored);
    configAsked = 0;
    MemberPage.appUpdateConfigLoaderOverrideForTesting = () async {
      configAsked++;
      return {
        '版本号': '9.0.0',
        '强制更新': 'false',
        '更新说明': 'Test update',
        'Windows下载地址1': 'https://updates.example.com/HiYaVPN.exe',
        'Android下载地址1': 'https://updates.example.com/HiYaVPN.apk',
        'iOS下载地址1': 'https://updates.example.com/HiYaVPN',
        'macOS下载地址1': 'https://updates.example.com/HiYaVPN.dmg',
        'Linux下载地址1': 'https://updates.example.com/HiYaVPN.AppImage',
      };
    };
    addTearDown(() => MemberPage.appUpdateConfigLoaderOverrideForTesting = null);
    final container = ProviderContainer(
      overrides: [appInfoProvider.overrideWith(_AppInfo.new)],
    );
    addTearDown(container.dispose);
    await container.read(sharedPreferencesProvider.future);
    await container.read(appInfoProvider.future);
    return container;
  }

  test('offers a newer release once a day by default', () async {
    final container = await containerWith({});
    final release = await container.read(appUpdateNotifierProvider.notifier).checkOnStart();
    expect(release?.version, '9.0.0');
    expect(configAsked, 1);
  });

  test('does not look at all when the user turned it off', () async {
    final container = await containerWith({'flutter.auto_check_updates': false});
    final release = await container.read(appUpdateNotifierProvider.notifier).checkOnStart();
    expect(release, isNull);
    expect(configAsked, 0);
  });

  test('a check from About still runs when it is off', () async {
    final container = await containerWith({'flutter.auto_check_updates': false});
    final state = await container.read(appUpdateNotifierProvider.notifier).check();
    expect(state, isA<AppUpdateStateAvailable>());
    expect(configAsked, 1);
  });
}

class _AppInfo extends AppInfo {
  @override
  Future<AppInfoEntity> build() async => const AppInfoEntity(
    name: 'Hiddify',
    version: '6.0.0',
    buildNumber: '60000',
    release: Release.general,
    operatingSystem: 'windows',
    operatingSystemVersion: '10',
    environment: Environment.prod,
  );
}
