import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:hiddify/core/http_client/http_client_provider.dart';
import 'package:hiddify/core/notification/in_app_notification_controller.dart';
import 'package:hiddify/core/router/bottom_sheets/bottom_sheets_notifier.dart';
import 'package:hiddify/features/profile/add/model/free_profiles_model.dart';
import 'package:hiddify/features/profile/notifier/profile_notifier.dart';
import 'package:hiddify/features/settings/data/config_option_repository.dart';
import 'package:hiddify/hiddifycore/generated/v2/hcore/hcore.pb.dart';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:gap/gap.dart';
import 'package:go_router/go_router.dart';
import 'package:hiddify/core/router/go_router/helper/active_breakpoint_notifier.dart';
import 'package:material_ui/material_ui.dart';
import 'package:hiddify/features/connection/model/connection_status.dart';
import 'package:hiddify/features/connection/notifier/connection_notifier.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:hiddify/core/localization/locale_preferences.dart';
import 'package:hiddify/gen/translations.g.dart';
import 'package:hiddify/features/profile/data/profile_data_providers.dart';
import 'package:hiddify/features/profile/model/profile_entity.dart';

// ============================================================
// 会员启动及远程配置模块
// ============================================================

class MemberPage {
  // 启动时调用：远程配置成功才显示原版 Hiddify 页面。
  static Widget startupGate({required Widget child}) {
    return MemberStartupGate(child: child);
  }

// ============================================================
// 远程配置模块
// ============================================================

static String autoProfilesUrl = '';
static String manualProfileUrl = '';

  // 远程配置控制个人中心入口；没有配置项时默认隐藏。
  static bool showMemberCenter = false;
  static final StreamController<bool> _memberCenterVisibilityController =
      StreamController<bool>.broadcast();

  static Stream<bool> get memberCenterVisibilityStream async* {
    yield showMemberCenter;
    yield* _memberCenterVisibilityController.stream;
  }

  // config.txt 本地缓存有效期（小时），可按需要修改。
  static const int configCacheHours = 0;

  // 本地缓存文件名。
  static const String configCacheFileName = 'config.txt';

  // 获取本地缓存文件。
  static Future<File> _getConfigCacheFile() async {
    final directory = await getApplicationSupportDirectory();
    return File(p.join(directory.path, configCacheFileName));
  }

  // 读取本地缓存，并检查是否仍在有效期内。
  static Future<({String content, bool isFresh})?> readConfigCache() async {
    try {
      final file = await _getConfigCacheFile();
      if (!await file.exists()) return null;

      final content = await file.readAsString();
      if (content.trim().isEmpty) return null;

      final modified = await file.lastModified();
      final age = DateTime.now().difference(modified);
      final isFresh = age < const Duration(hours: configCacheHours);

      return (content: content, isFresh: isFresh);
    } catch (error) {
      debugPrint('读取本地 config.txt 失败：$error');
      return null;
    }
  }

  // 保存成功获取的 config.txt 到本地。
  static Future<void> saveConfigCache(String content) async {
    try {
      final file = await _getConfigCacheFile();
      await file.parent.create(recursive: true);
      await file.writeAsString(content, flush: true);
      debugPrint('config.txt 已保存到本地：${file.path}');
    } catch (error) {
      debugPrint('保存本地 config.txt 失败：$error');
    }
  }

static List<String> autoDeleteTitleKeywords = [ '关键词1', '关键词2', '关键词3', ]; 
static List<String> autoDeleteUrlKeywords = [ '关键词1', '关键词2', '关键词3', ];


// 域名替换规则
static List<String> domainReplacementRules = [];


// ============================================================
// 获取远程配置
// ============================================================

// 缓存本次应用启动的初始化任务，避免启动组件重建时重复请求远程配置。
static Future<bool>? _remoteConfigFuture;

static Future<bool> fetchRemoteConfig() {
  return _remoteConfigFuture ??= _fetchRemoteConfig();
}

// 真正执行一次远程配置获取。
static Future<bool> _fetchRemoteConfig() async {

  // 获取当前年份并进行 Base64 编码
  final currentYear = DateTime.now().year.toString();

  final encodedYear = base64Encode(
    utf8.encode(currentYear),
  ).replaceAll('=', '').toLowerCase();


  // 生成候选域名
  const domainSuffixes = [
    '.com',
    '.xyz',
    '.top',
    '.cc',
    '.website',
  ];

  final candidateDomains = domainSuffixes
      .map((suffix) => '$encodedYear$suffix')
      .toList();

  debugPrint('配置候选域名：$candidateDomains');


  // 并发探测所有候选域名
  final probeResults = await Future.wait(
    candidateDomains.map(probeRemoteDomain),
  );


  // 筛选有效域名，并按照响应速度排序
  final validDomains = probeResults
      .whereType<Map<String, dynamic>>()
      .toList()
    ..sort(
      (left, right) => (left['响应时间'] as int)
          .compareTo(right['响应时间'] as int),
    );


  // 保留原代码中的本地测试地址
  validDomains.insert(0, {
    '配置地址': 'http://127.0.0.1',
    '响应时间': 0,
  });


  if (validDomains.isEmpty) {
    debugPrint('没有找到有效配置域名');
    return false;
  }


  // 按照响应速度依次获取 config.txt
  for (final domainInfo in validDomains) {

    final configUrl = domainInfo['配置地址'] as String;

    final configFileUrl = '$configUrl/config.txt';

    debugPrint('正在获取配置：$configFileUrl');


    final requestResult = await requestRemoteText(configFileUrl);

    if (requestResult == null) continue;


    final statusCode = requestResult['状态码'] as int;

    final configContent = requestResult['内容'] as String;

    if (statusCode != 200) continue;


    // 解析配置文件，并保存完整内容供下次启动使用。
    parseRemoteConfig(configContent);
    await saveConfigCache(configContent);

    debugPrint('远程配置获取成功：$configFileUrl');

    debugPrint('自动链接：$autoProfilesUrl');
    debugPrint('手动链接：$manualProfileUrl');
    debugPrint('域名替换规则：$domainReplacementRules');

    return true;
  }


  debugPrint('所有有效域名均未能获取配置');
  return false;
}


// ============================================================
// 请求远程文本
// ============================================================

static Future<Map<String, dynamic>?> requestRemoteText(
  String requestUrl,
) async {

  final httpClient = HttpClient()
    ..connectionTimeout = const Duration(seconds: 8);

  try {

    final request = await httpClient
        .getUrl(Uri.parse(requestUrl))
        .timeout(const Duration(seconds: 8));


    final response = await request
        .close()
        .timeout(const Duration(seconds: 8));


    final responseBody = await response
        .transform(
          const Utf8Decoder(allowMalformed: true),
        )
        .join()
        .timeout(const Duration(seconds: 8));


    return {
      '状态码': response.statusCode,
      '内容': responseBody,
    };

  } catch (error) {

    debugPrint('请求失败：$requestUrl，$error');

    return null;

  } finally {

    httpClient.close(force: true);

  }
}


// ============================================================
// 探测远程域名
// HTTPS 优先，失败后尝试 HTTP
// ============================================================

static Future<Map<String, dynamic>?> probeRemoteDomain(
  String domain,
) async {

  final stopwatch = Stopwatch()..start();


  for (final scheme in ['https', 'http']) {

    final configUrl = '$scheme://$domain';

    final requestResult = await requestRemoteText('$configUrl/');

    if (requestResult == null) continue;


    final statusCode = requestResult['状态码'] as int;

    final responseBody = requestResult['内容'] as String;


    // 检查是否包含 <ok>...</ok>
    final hasValidMarker = RegExp(
      r'<ok>[\s\S]*?</ok>',
    ).hasMatch(responseBody);


    if (statusCode == 200 && hasValidMarker) {

      stopwatch.stop();

      debugPrint(
        '有效域名：$configUrl，响应时间：${stopwatch.elapsedMilliseconds}ms',
      );


      return {
        '配置地址': configUrl,
        '响应时间': stopwatch.elapsedMilliseconds,
      };
    }
  }


  stopwatch.stop();

  debugPrint('域名无效：$domain');

  return null;
}


// ============================================================
// 获取指定配置区块
// ============================================================

static String getConfigSection(
  String configContent,
  String sectionName,
) {

  final match = RegExp(
    '<$sectionName>([\\s\\S]*?)</$sectionName>',
  ).firstMatch(configContent);


  return match?.group(1)?.trim() ?? '';
}


// ============================================================
// 解析远程配置
// 目前只读取订阅链接和域名替换规则
// ============================================================

static void parseRemoteConfig(
  String configContent,
) {
  // 去掉行尾注释。要求 // 前面有空白，避免破坏 http:// 和 https://。
  String removeInlineComment(String line) {
    // 支持行尾注释：value // comment 或 value;// comment。
    // 只处理配置值之后的注释，不影响 http:// 和 https://。
    var cleaned = line.replaceFirst(RegExp(r'(?:;\s*//|\s+//).*$'), '').trim();
    // 支持每条配置末尾使用分号作为结束符。
    if (cleaned.endsWith(';')) {
      cleaned = cleaned.substring(0, cleaned.length - 1).trimRight();
    }
    return cleaned;
  }

  // 读取配置项，兼容 key===value 和 key=value 两种格式。
  String readConfigValue(String line, String key) {
    final cleanLine = removeInlineComment(line);
    final tripleSeparator = cleanLine.indexOf('===');
    final separatorIndex = tripleSeparator >= 0
        ? tripleSeparator
        : cleanLine.indexOf('=');

    if (separatorIndex < 0) return '';

    final configName = cleanLine.substring(0, separatorIndex).trim();
    if (configName.toLowerCase() != key.toLowerCase()) return '';

    final valueStart = tripleSeparator >= 0 ? separatorIndex + 3 : separatorIndex + 1;
    return cleanLine.substring(valueStart).trim();
  }

  // 个人中心开关可以放在 config.txt 任意位置（包括 <peizi> 区块内）。
  // 没有配置项或值不是 true 时，默认隐藏。
  final memberCenterValue = configContent
      .split(RegExp(r'\r?\n'))
      .map((line) => readConfigValue(line, 'show_member_center'))
      .firstWhere((value) => value.isNotEmpty, orElse: () => '')
      .toLowerCase();

  showMemberCenter = memberCenterValue == 'true';
  if (!_memberCenterVisibilityController.isClosed) {
    _memberCenterVisibilityController.add(showMemberCenter);
  }

  // 解析 peizi：订阅链接及其他配置。
  final profileConfig = getConfigSection(
    configContent,
    'peizi',
  );

  for (final configLine in profileConfig.split(RegExp(r'\r?\n'))) {
    final cleanLine = removeInlineComment(configLine);
    final separatorIndex = cleanLine.indexOf('===');
    if (separatorIndex < 0) continue;

    final configName = cleanLine.substring(0, separatorIndex).trim();
    final configValue = cleanLine.substring(separatorIndex + 3).trim();

    if (configName == '_autoFreeProfilesUrl') {
      autoProfilesUrl = configValue;
    } else if (configName == '_url') {
      manualProfileUrl = configValue;
    } else if (configName == '_自动删除订阅标题关键词') {
      autoDeleteTitleKeywords = configValue.split('|');
    } else if (configName == '_自动删除订阅链接关键词') {
      autoDeleteUrlKeywords = configValue.split('|');
    }
  }

  // 解析 yumin：域名替换规则。
  final domainConfig = getConfigSection(
    configContent,
    'yumin',
  );

  domainReplacementRules = domainConfig
      .split(RegExp(r'\r?\n'))
      .map((rule) => removeInlineComment(rule))
      .where((rule) => rule.contains('@==@'))
      .toList();

  debugPrint('远程配置解析完成');
  debugPrint('自动链接：$autoProfilesUrl');
  debugPrint('手动链接：$manualProfileUrl');
  debugPrint('域名替换规则：$domainReplacementRules');
}


// ============================================================
// 替换订阅链接中的域名
// 只在实际请求网络时调用
// 不修改原始保存的订阅地址
// ============================================================

static String replaceSubscriptionDomain(
  String originalUrl,
) {

  if (originalUrl.isEmpty || domainReplacementRules.isEmpty) {
    return originalUrl;
  }


  String replacedUrl = originalUrl;


  for (final rule in domainReplacementRules) {

    final ruleParts = rule.split('@==@');

    if (ruleParts.length != 2) continue;


    final oldDomain = ruleParts[0].trim();

    final newDomain = ruleParts[1].trim();


    if (oldDomain.isEmpty || newDomain.isEmpty) continue;


    replacedUrl = replacedUrl.replaceAll(
      oldDomain,
      newDomain,
    );
  }


  return replacedUrl;
}









// ============================================================
// 手动免费配置列表
// 测试地址以后只需要修改这里。
// ============================================================

static const String manualFreeProfilesUrl = 'http://127.0.0.1/222.txt';

// 点击主页右上角 + 号时，打开免费配置底部弹窗。
static Future<void> showManualFreeProfiles(
  BuildContext context,
  WidgetRef ref,
) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) => const ManualFreeProfilesSheet(),
  );
}








// ============================================================
// 自动选择并添加免费配置
// 不显示免费配置选择页面，也不显示“没有配置”的前置提示。
// 订阅的实际添加仍交给 Hiddify 原版 AddProfileNotifier.addManual()。
// ============================================================

static Future<bool> addAutoFreeProfile(WidgetRef ref) async {
  final sourceUrl = autoProfilesUrl.trim();
  debugPrint('自动添加配置链接'+sourceUrl);
  if (sourceUrl.isEmpty) {
    throw StateError('远程自动免费配置地址尚未设置');
  }

  final httpClient = ref.read(httpClientProvider);
  final isChinese = ref.read(localePreferencesProvider).name.startsWith('zh');
  final region = ref.read(ConfigOptions.region);

  try {
    // 获取远程免费配置列表；只替换实际请求地址，不改动保存的原始链接。
    final response = await httpClient.get(
      replaceSubscriptionDomain(sourceUrl),
    );

    if (response.statusCode != 200) {
      //throw Exception('免费配置列表请求失败：HTTP ${response.statusCode}');
      throw Exception('免费配置列表请求失败');
    }

    // Dio 可能直接返回 JSON Map，也可能返回 JSON 字符串，两种情况都兼容。
    final responseData = response.data;
    final Map<String, dynamic> json = responseData is Map
        ? Map<String, dynamic>.from(responseData)
        : jsonDecode(responseData.toString()) as Map<String, dynamic>;

    final rawProfiles = json['profiles'];
    if (rawProfiles is! List) {
      throw const FormatException('免费配置列表缺少 profiles 数据');
    }

    // 中文语言时，将远程数据中的 zh 字段复制到模型使用的 en 字段。
    // 这样无需修改 Hiddify 原有 FreeProfile 数据模型。
    if (isChinese) {
      for (final item in rawProfiles) {
        if (item is! Map) continue;

        for (final key in ['title', 'consent']) {
          final value = item[key];
          if (value is Map &&
              value['zh'] != null &&
              value['zh'].toString().isNotEmpty) {
            value['en'] = value['zh'];
          }
        }

        final tags = item['tags'];
        if (tags is Map && tags['zh'] is List && (tags['zh'] as List).isNotEmpty) {
          tags['en'] = tags['zh'];
        }
      }
    }

    // 使用 Hiddify 原有模型解析配置列表。
    final allProfiles = FreeProfilesModel.fromJson(json).profiles;

    // 按照原有免费配置列表的规则，筛选当前地区及通用配置。
    final profiles = allProfiles
        .where((profile) => profile.region.contains(region.name) || profile.region.isEmpty)
        .toList();

    if (profiles.isEmpty) {
      throw StateError('当前地区没有可用的免费配置');
    }

    // 中文语言优先选择标题或标签中包含中文的配置。
    var candidates = profiles;
    if (isChinese) {
      final chineseProfiles = profiles.where((profile) {
        final text = '${profile.title.en} ${profile.tags.en.join(' ')}';
        return RegExp(r'[\u4e00-\u9fff]').hasMatch(text);
      }).toList();

      if (chineseProfiles.isNotEmpty) {
        candidates = chineseProfiles;
      }
    }

    // 优先选择标题或标签包含“免费/免費”的配置。
    final freeProfiles = candidates.where((profile) {
      final text = '${profile.title.en} ${profile.tags.en.join(' ')}';
      return text.contains('免費') || text.contains('免费');
    }).toList();

    if (freeProfiles.isNotEmpty) {
      candidates = freeProfiles;
    }

    // 多个免费配置的标题都有数字时，选择数字最小的；否则从候选项中随机选择。
    FreeProfile selected;
    if (freeProfiles.length > 1) {
      final numberPattern = RegExp(r'\d+');
      final numberedProfiles = freeProfiles
          .where((profile) => numberPattern.hasMatch(profile.title.en))
          .toList();

      if (numberedProfiles.length == freeProfiles.length) {
        numberedProfiles.sort((a, b) {
          final aNumber = int.parse(numberPattern.firstMatch(a.title.en)!.group(0)!);
          final bNumber = int.parse(numberPattern.firstMatch(b.title.en)!.group(0)!);
          return aNumber.compareTo(bNumber);
        });
        selected = numberedProfiles.first;
      } else {
        selected = candidates[math.Random().nextInt(candidates.length)];
      }
    } else {
      selected = candidates[math.Random().nextInt(candidates.length)];
    }

    // 根据配置要求设置原版 UserOverride 参数。
    final neededFeatures = selected.neededFeatures;
    final userOverride = UserOverride(
      name: selected.title.en,
      updateInterval: 12,
      extraSecurity: neededFeatures?.contains('psiphon_over_proxies') == true
          ? 'psiphon'
          : neededFeatures?.contains('warp_over_proxies') == true
              ? 'warp'
              : null,
      enableFragment: neededFeatures?.contains('fragment'),
    );

    // 使用 Hiddify 原版添加流程，保留订阅下载、校验、保存和激活逻辑。
    final addNotifier = ref.read(addProfileNotifierProvider.notifier);
    await addNotifier.addManual(
      url: selected.sublink,
      userOverride: userOverride,
    );

    return !ref.read(addProfileNotifierProvider).hasError;
  } catch (error, stackTrace) {
    debugPrint('自动添加免费配置失败：$error\n$stackTrace');
    rethrow;
  }
}

// ============================================================
// 一键初始化并自动添加免费配置
// 主页只需要调用：
// await MemberPage.initializeAndAddAutoFreeProfile(context, ref);
// 本函数统一负责加载弹窗、动态提示、30 秒超时、错误提示和失败后的手动添加入口。
// ============================================================

static Future<bool> initializeAndAddAutoFreeProfile(
  BuildContext context,
  WidgetRef ref,
) async {
  final isChinese = ref.read(localePreferencesProvider).name.startsWith('zh');
  Object? failure;

  // 打开不可手动关闭的初始化弹窗；具体动画和动态文字由下方组件负责。
  final dialogFuture = showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => AutoFreeProfileLoadingDialog(isChinese: isChinese),
  );
  // 弹窗由本函数在任务结束时主动关闭，不在这里等待用户关闭。
  unawaited(dialogFuture);

  try {
    // 整个自动获取及添加流程最多等待 30 秒。
    final added = await addAutoFreeProfile(ref).timeout(
      const Duration(seconds: 30),
      onTimeout: () => throw TimeoutException(
        isChinese ? '自动获取免费配置超过 30 秒，已超时。' : 'Automatic profile setup timed out after 30 seconds.',
      ),
    );
    if (!added) {
      throw StateError(isChinese ? '免费配置添加没有成功，请手动添加。' : 'The free profile was not added. Please add one manually.');
    }
  } catch (error, stackTrace) {
    failure = error;
    debugPrint('自动初始化免费配置失败：$error\\n$stackTrace');
  } finally {
    // 结束时关闭初始化弹窗。
    if (context.mounted) {
      final navigator = Navigator.of(context, rootNavigator: true);
      if (navigator.canPop()) navigator.pop();
    }
  }

  if (failure == null) {
    return true;
  }

  // 自动添加失败或超时：显示错误提示，再打开 Hiddify 原版手动添加窗口。
  if (!context.mounted) return false;

  final errorMessage = failure is TimeoutException
      ? (isChinese ? '自动获取免费配置超时。' : 'Automatic profile setup timed out.')
      : (isChinese
          ? '自动添加免费配置失败'
          : 'Failed to add a free profile automatically');

  ref.read(inAppNotificationControllerProvider).showErrorToast(errorMessage);

  // 稍作延迟，避免错误提示和手动添加窗口同时出现造成视觉冲突。
  await Future.delayed(const Duration(milliseconds: 4000));
  if (context.mounted) {
    await ref.read(bottomSheetsNotifierProvider.notifier).showAddProfile();
  }

  return false;
}

// ============================================================
// 自动删除指定关键词的订阅
// ============================================================

// 执行自动删除
static Future<void> autoDeleteMatchingSubscriptions(WidgetRef ref) async {
  final profilesResult = await ref.read(profileRepositoryProvider).requireValue
      .watchAll()
      .first;

  for (final profile in profilesResult.getOrElse((_) => [])) {
    if (profile is! RemoteProfileEntity) continue;

    final titleMatches = autoDeleteTitleKeywords.any(
      (keyword) => keyword.isNotEmpty && profile.name.toLowerCase().contains(keyword.toLowerCase()),
    );

    final urlMatches = autoDeleteUrlKeywords.any(
      (keyword) => keyword.isNotEmpty && profile.url.toLowerCase().contains(keyword.toLowerCase()),
    );

    if (titleMatches || urlMatches) {
      await ref.read(profileRepositoryProvider).requireValue
          .deleteById(profile.id, profile.active)
          .run();
    }
  }
}

}

// ============================================================
// 自动添加免费配置的加载弹窗
// 动态切换提示文字，并显示持续转动的进度动画。
// ============================================================

class AutoFreeProfileLoadingDialog extends StatefulWidget {
  const AutoFreeProfileLoadingDialog({
    required this.isChinese,
    super.key,
  });

  final bool isChinese;

  @override
  State<AutoFreeProfileLoadingDialog> createState() =>
      _AutoFreeProfileLoadingDialogState();
}

class _AutoFreeProfileLoadingDialogState
    extends State<AutoFreeProfileLoadingDialog> {
  Timer? _messageTimer;
  int _messageIndex = 0;

  // 每隔几秒切换一次提示，避免初始化期间文字一直不变。
  List<String> get _messages => widget.isChinese
      ? const [
          '正在获取免费配置列表……',
          '正在筛选适合当前地区的节点……',
          '正在添加配置并验证订阅……',
          '马上就好，请稍候……',
        ]
      : const [
          'Fetching the free profile list...',
          'Finding profiles for your region...',
          'Adding the profile and checking the subscription...',
          'Almost done, please wait...',
        ];

  @override
  void initState() {
    super.initState();
    _messageTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (!mounted) return;
      setState(() {
        _messageIndex = (_messageIndex + 1) % _messages.length;
      });
    });
  }

  @override
  void dispose() {
    _messageTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Dialog(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 30),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 42,
              height: 42,
              child: CircularProgressIndicator(
                strokeWidth: 3,
                color: theme.colorScheme.primary,
              ),
            ),
            const SizedBox(height: 22),
            Text(
              widget.isChinese ? '正在初始化配置' : 'Setting up your profile',
              style: theme.textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 300),
              child: Text(
                _messages[_messageIndex],
                key: ValueKey<int>(_messageIndex),
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium,
              ),
            ),
            const SizedBox(height: 18),
            SizedBox(
              width: 150,
              child: LinearProgressIndicator(
                minHeight: 3,
                borderRadius: BorderRadius.circular(8),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ============================================================
// 个人中心入口及页面
// ============================================================

// 电脑端主页配置文件卡片下方显示；手机版由底部导航栏提供入口。
class MemberCenterHomeEntry extends ConsumerWidget {
  const MemberCenterHomeEntry({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final enabled = ref.watch(memberCenterVisibilityProvider).value ?? MemberPage.showMemberCenter;
    if (!enabled || Breakpoint(context).isMobile()) {
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }

    final isChinese = ref.watch(localePreferencesProvider).name.startsWith('zh');
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        child: Card(
          child: ListTile(
            leading: const Icon(Icons.person_outline_rounded),
            title: Text(isChinese ? '个人中心' : 'Member Center'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => context.goNamed('memberCenter'),
          ),
        ),
      ),
    );
  }
}

// 个人中心独立页面；后续会员登录、注册、VIP、邀请等功能继续集中放在本文件。
class MemberCenterPage extends ConsumerWidget {
  const MemberCenterPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isChinese = ref.watch(localePreferencesProvider).name.startsWith('zh');
    return Scaffold(
      appBar: AppBar(title: Text(isChinese ? '个人中心' : 'Member Center')),
      body: Center(child: Text(isChinese ? '个人中心' : 'Member Center')),
    );
  }
}

// 路由和导航栏监听这个 Provider，远程配置更新后自动刷新入口。
final memberCenterVisibilityProvider = StreamProvider<bool>(
  (ref) => MemberPage.memberCenterVisibilityStream,
);

// ============================================================
// 启动拦截界面
// ============================================================

class MemberStartupGate extends ConsumerStatefulWidget {
  const MemberStartupGate({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<MemberStartupGate> createState() => _MemberStartupGateState();
}

class _MemberStartupGateState extends ConsumerState<MemberStartupGate> {
  // 首先静默检查本地缓存，避免有效缓存用户看到初始化遮罩闪烁。
  bool _checkingCache = true;
  bool _initialized = false;
  bool _initializationFailed = false;
  bool _isChinese = true;

  @override
  void initState() {
    super.initState();

    // 在第一次 build 之前读取语言，避免英文用户先看到中文。
    _isChinese = ref.read(localePreferencesProvider).name.startsWith('zh');

    // 等首帧绘制后再请求远程配置，确保用户能看到初始化动画。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _initialize();
    });
  }

  Future<void> _initialize() async {
    // 先检查本地 config.txt。
    final cachedConfig = await MemberPage.readConfigCache();

    if (!mounted) return;

    if (cachedConfig != null) {
      // 本地存在缓存时先解析；无论是否过期，都不显示初始化遮罩。
      MemberPage.parseRemoteConfig(cachedConfig.content);

      if (cachedConfig.isFresh) {
        debugPrint('本地 config.txt 未过期，直接使用缓存。');
        setState(() {
          _checkingCache = false;
          _initialized = true;
        });
        return;
      }

      // 缓存已过期：先正常进入首页，再在后台更新配置。
      debugPrint('本地 config.txt 已超过有效期，后台更新配置。');
      setState(() {
        _checkingCache = false;
        _initialized = true;
      });

      try {
        await MemberPage.fetchRemoteConfig();
      } catch (error, stackTrace) {
        debugPrint('后台更新远程配置失败：$error\n$stackTrace');
      }
      return;
    }

    // 只有确认本地没有 config.txt，才结束静默检查并显示初始化遮罩。
    setState(() {
      _checkingCache = false;
    });

    // 本地没有 config.txt，才显示初始化遮罩并请求远程配置。
    var success = false;

    try {
      success = await MemberPage.fetchRemoteConfig();
    } catch (error, stackTrace) {
      debugPrint('会员初始化失败：$error\n$stackTrace');
    }

    if (!mounted) return;

    // 首次获取失败：显示失败提示两秒后进入首页。
    if (!success) {
      setState(() {
        _initializationFailed = true;
      });

      await Future.delayed(const Duration(seconds: 2));
    }

    if (!mounted) return;

    setState(() {
      _initialized = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    // 静默检查本地缓存期间，以及初始化完成后，都只显示原版首页。
    if (_checkingCache || _initialized) {
      return widget.child;
    }

    final message = _initializationFailed
        ? (_isChinese ? '初始化失败' : 'Initialization failed')
        : (_isChinese ? '正在初始化……' : 'Initializing...');

    // Directionality 为 Stack 提供布局方向。
    // 启动包装层位于原版 App 外部，因此这里需要显式提供方向。
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // 原版 Hiddify 页面始终显示在底下
          widget.child,

          // 半透明初始化遮罩层
          Positioned.fill(
            child: AbsorbPointer(
              // 初始化期间阻止用户操作底下的首页
              child: Material(
                color: Colors.black54,
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 32,
                      vertical: 28,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // 初始化中显示转圈；失败时隐藏转圈
                        if (!_initializationFailed) ...[
                          const SizedBox(
                            width: 34,
                            height: 34,
                            child: CircularProgressIndicator(
                              strokeWidth: 3,
                              valueColor: AlwaysStoppedAnimation<Color>(
                                Colors.blue,
                              ),
                            ),
                          ),
                          const SizedBox(height: 20),
                        ],

                        // 初始化状态文字
                        Text(
                          message,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Colors.black87,
                            fontSize: 16,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}


// ============================================================
// VPN 连接计时器
// 放在会员模块中集中维护，首页只负责调用这个组件。
// VPN 连接成功后开始计时；断开后停止并清零。
// ============================================================

class ConnectionDuration extends HookConsumerWidget {
  const ConnectionDuration({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // 只在连接状态为 Connected 时开始计时。
    final connected = ref.watch(
      connectionNotifierProvider.select((state) => state.value is Connected),
    );

    // 保存连接开始时间和当前时间。
    final startedAt = useState<DateTime?>(null);
    final currentTime = useState(DateTime.now());

    // 连接状态改变时，启动或清理每秒更新的计时器。
    useEffect(() {
      if (!connected) {
        startedAt.value = null;
        currentTime.value = DateTime.now();
        return null;
      }

      // VPN 已连接，记录开始时间。
      final start = DateTime.now();
      startedAt.value = start;
      currentTime.value = start;

      // 每秒刷新一次当前时间，让页面显示实时连接时长。
      final timer = Timer.periodic(const Duration(seconds: 1), (_) {
        currentTime.value = DateTime.now();
      });

      // 断开连接或组件销毁时，取消定时器。
      return timer.cancel;
    }, [connected]);

    // 未连接时隐藏计时器。
    if (!connected || startedAt.value == null) {
      return const SizedBox.shrink();
    }

    // 计算连接持续时间，并格式化为 HH:MM:SS。
    final elapsed = currentTime.value.difference(startedAt.value!);
    final hours = elapsed.inHours.toString().padLeft(2, '0');
    final minutes = (elapsed.inMinutes % 60).toString().padLeft(2, '0');
    final seconds = (elapsed.inSeconds % 60).toString().padLeft(2, '0');

    final theme = Theme.of(context);

    return SizedBox(
      height: 28,
      child: Center(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.schedule_rounded,
              size: 15,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const Gap(6),
            Text(
              '$hours:$minutes:$seconds',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}















// ============================================================
// 独立免费配置列表
// 下载、解析、地区筛选、显示和添加全部在这里完成。
// 不修改 Hiddify 原版 FreeProfilesNotifier。
// ============================================================

// 免费配置列表项目：同一个列表同时保存订阅和单节点。
class _ManualProfileItem {
  final FreeProfile? subscription;
  final Map<String, dynamic>? singleNode;

  const _ManualProfileItem.subscription(this.subscription)
      : singleNode = null;

  const _ManualProfileItem.singleNode(this.singleNode)
      : subscription = null;

  bool get isSingleNode => singleNode != null;
}

class ManualFreeProfilesSheet extends ConsumerStatefulWidget {
  const ManualFreeProfilesSheet({super.key});

  @override
  ConsumerState<ManualFreeProfilesSheet> createState() =>
      _ManualFreeProfilesSheetState();
}

class _ManualFreeProfilesSheetState
    extends ConsumerState<ManualFreeProfilesSheet> {
  // 同一个列表可保存订阅项目和单节点项目。
  List<_ManualProfileItem> _profiles = [];

  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadProfiles();
  }

  // 下载并解析远程 JSON，兼容订阅和 sing-box 单节点。
  Future<void> _loadProfiles() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }

    try {
      final url = MemberPage.manualFreeProfilesUrl;
      final response = await ref
          .read(httpClientProvider)
          .get(url)
          .timeout(const Duration(seconds: 45));

      if (response.statusCode != 200) {
        throw Exception('HTTP \${response.statusCode}');
      }

      // 兼容 Dio 返回 Map 或 JSON 字符串。
      final responseData = response.data;
      final Map<String, dynamic> json = responseData is Map
          ? Map<String, dynamic>.from(responseData)
          : jsonDecode(responseData.toString()) as Map<String, dynamic>;

      final rawProfiles = json['profiles'];
      if (rawProfiles is! List) {
        throw const FormatException('配置文件缺少 profiles 数据');
      }

      final isChinese =
          ref.read(localePreferencesProvider).name.startsWith('zh');
      final region = ref.read(ConfigOptions.region);
      final List<_ManualProfileItem> loadedProfiles = [];

      // 按 JSON 原有顺序解析，避免订阅和单节点被分组打乱。
      for (final rawItem in rawProfiles) {
        if (rawItem is! Map) continue;
        final item = Map<String, dynamic>.from(rawItem);

        // 订阅项目：保留原版 FreeProfile 模型和地区筛选。
        final sublink = item['sublink'];
        if (sublink is String && sublink.trim().isNotEmpty) {
          // 中文语言时，将 zh 字段映射到原版模型使用的 en 字段。
          if (isChinese) {
            for (final key in ['title', 'consent']) {
              final rawValue = item[key];
              if (rawValue is Map) {
                final value = Map<String, dynamic>.from(rawValue);
                final zhValue = value['zh'];
                if (zhValue != null && zhValue.toString().isNotEmpty) {
                  value['en'] = zhValue;
                }
                item[key] = value;
              }
            }

            final rawTags = item['tags'];
            if (rawTags is Map) {
              final tags = Map<String, dynamic>.from(rawTags);
              final zhTags = tags['zh'];
              if (zhTags is List && zhTags.isNotEmpty) {
                tags['en'] = zhTags;
              }
              item['tags'] = tags;
            }
          }

          final profile = FreeProfile.fromJson(item);
          if (profile.region.contains(region.name) ||
              profile.region.isEmpty) {
            loadedProfiles.add(
              _ManualProfileItem.subscription(profile),
            );
          }
          continue;
        }

        // 单节点项目：直接保留完整 sing-box JSON 对象。
        final rawOutbounds = item['outbounds'];
        if (rawOutbounds is List && rawOutbounds.isNotEmpty) {
          final hasTag = rawOutbounds.any(
            (outbound) =>
                outbound is Map &&
                outbound['tag'] != null &&
                outbound['tag'].toString().trim().isNotEmpty,
          );

          if (hasTag) {
            loadedProfiles.add(
              _ManualProfileItem.singleNode(item),
            );
          }
        }
      }

      if (!mounted) return;
      setState(() {
        _profiles = loadedProfiles;
        _loading = false;
        if (loadedProfiles.isEmpty) {
          _error = isChinese
              ? '当前地区没有可用的付费配置'
              : 'No paid profiles available in your region.';
        }
      });
    } catch (error, stackTrace) {
      debugPrint('获取付费配置列表失败：$error\n$stackTrace');
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '获取配置失败【Failed to get configuration】';
      });
    }
  }

  // 从标题/tag 中提取远程图片地址，并移除链接后留下可显示的名称。
  // 支持 SVG、PNG、JPG、JPEG、WebP；ICO 暂不处理。
  ({String name, String? iconUrl}) _parseIconTitle(String rawTitle) {
    final markdownLink = RegExp(
      r'\[([^\]]*)\]\((https?:\/\/[^)]+)\)',
      caseSensitive: false,
    );
    final urlPattern = RegExp(
      r'https?:\/\/[^\s\])]+?\.(?:svg|png|jpe?g|webp)(?:\?[^\s\])}]*)?(?:#[^\s\])}]*)?',
      caseSensitive: false,
    );

    String? iconUrl;
    final markdownMatch = markdownLink.firstMatch(rawTitle);
    if (markdownMatch != null) {
      final candidate = markdownMatch.group(2)!;
      if (urlPattern.hasMatch(candidate)) {
        iconUrl = urlPattern.firstMatch(candidate)!.group(0);
      }
    }
    iconUrl ??= urlPattern.firstMatch(rawTitle)?.group(0);

    var name = rawTitle.replaceAll(markdownLink, ' ');
    if (iconUrl != null) {
      name = name.replaceAll(iconUrl, ' ');
    }
    name = name.replaceAll(RegExp(r'\s+'), ' ').trim();
    name = name.replaceAll(RegExp(r'^[|·,，、\-]+|[|·,，、\-]+$'), '').trim();

    return (name: name.isEmpty ? 'Profile' : name, iconUrl: iconUrl);
  }

  // 加载远程图片，失败时回退到对应默认图标。
  Widget _buildRemoteIcon(String? iconUrl, IconData fallback) {
    const size = 34.0;
    if (iconUrl == null) return Icon(fallback, size: size);

    final extension = Uri.tryParse(iconUrl)?.path.toLowerCase().split('.').last ?? '';
    if (extension == 'svg') {
      return SizedBox(
        width: size,
        height: size,
        child: SvgPicture.network(
          iconUrl,
          width: size,
          height: size,
          fit: BoxFit.contain,
          placeholderBuilder: (_) => Icon(fallback, size: size),
          errorBuilder: (_, __, ___) => Icon(fallback, size: size),
        ),
      );
    }

    return Image.network(
      iconUrl,
      width: size,
      height: size,
      fit: BoxFit.contain,
      errorBuilder: (_, __, ___) => Icon(fallback, size: size),
    );
  }

  // 订阅卡片沿用原 FreeBtn 的样式和点击逻辑，并增加远程图标。
  Widget _buildSubscriptionCard(FreeProfile profile) {
    final locale = ref.watch(localePreferencesProvider);
    final isFa = locale.name == AppLocale.fa.name;
    final title = isFa ? profile.title.fa : profile.title.en;
    final tags = isFa ? profile.tags.fa : profile.tags.en;
    final parsedTitle = _parseIconTitle(title);
    final theme = Theme.of(context);

    return Material(
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: () => _addSubscriptionProfile(profile),
        borderRadius: BorderRadius.circular(18),
        child: Container(
          height: 72,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: theme.colorScheme.outlineVariant),
          ),
          child: Row(
            children: [
              _buildRemoteIcon(parsedTitle.iconUrl, Icons.cloud_outlined),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      parsedTitle.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: theme.colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      tags.join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              if (profile.neededFeatures != null)
                Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (profile.neededFeatures!.contains('warp_over_proxies'))
                      Icon(Icons.add_moderator, size: 13, color: theme.colorScheme.primary),
                    if (profile.neededFeatures!.contains('psiphon_over_proxies'))
                      Icon(Icons.add_moderator, size: 13, color: theme.colorScheme.primary),
                    if (profile.neededFeatures!.contains('fragment'))
                      Icon(Icons.content_cut, size: 13, color: theme.colorScheme.primary),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }

  // 获取单节点显示名称：提取图标链接后，只返回可见名称。
  String _singleNodeName(Map<String, dynamic> node) {
    final outbounds = node['outbounds'];
    if (outbounds is List) {
      for (final outbound in outbounds) {
        if (outbound is Map) {
          final tag = outbound['tag']?.toString().trim() ?? '';
          if (tag.isNotEmpty) return _parseIconTitle(tag).name;
        }
      }
    }
    return 'Single Node';
  }

  // 获取单节点 tag 中的图标链接。
  String? _singleNodeIconUrl(Map<String, dynamic> node) {
    final outbounds = node['outbounds'];
    if (outbounds is List) {
      for (final outbound in outbounds) {
        if (outbound is Map) {
          final tag = outbound['tag']?.toString().trim() ?? '';
          if (tag.isNotEmpty) return _parseIconTitle(tag).iconUrl;
        }
      }
    }
    return null;
  }

  // 添加订阅：继续使用 Hiddify 原版 addManual 流程。
  Future<void> _addSubscriptionProfile(FreeProfile profile) async {
    final locale = ref.read(localePreferencesProvider);
    final isFa = locale.name == AppLocale.fa.name;
    final isZh = locale.name.toLowerCase().contains('zh');
    final title = _parseIconTitle(profile.title.en).name;
    final consent = isFa ? profile.consent.fa : profile.consent.en;

    // 保留原有确认弹窗。
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: Text(title),
          content: SingleChildScrollView(child: Text(consent)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(isFa ? 'لغو' : (isZh ? '取消' : 'Cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(isFa ? 'تأیید' : (isZh ? '确认' : 'Confirm')),
            ),
          ],
        );
      },
    );

    if (confirmed != true || !mounted) return;
    ref.read(bottomSheetsNotifierProvider.notifier).showAddProfile();

    try {
      final neededFeatures = profile.neededFeatures;
      // 保留原有更新间隔及 Psiphon/WARP/Fragment 设置。
      final userOverride = UserOverride(
        name: title,
        updateInterval: 12,
        extraSecurity:
            neededFeatures?.contains('psiphon_over_proxies') == true
                ? 'psiphon'
                : neededFeatures?.contains('warp_over_proxies') == true
                    ? 'warp'
                    : null,
        enableFragment: neededFeatures?.contains('fragment'),
      );

      await ref.read(addProfileNotifierProvider.notifier).addManual(
            url: profile.sublink,
            userOverride: userOverride,
          );
    } catch (error, stackTrace) {
      debugPrint('添加免费订阅失败：$error\n$stackTrace');
    }
  }

  // 添加单节点：通过原版 addConfig 保存为本地配置，并使用 tag 作为名称。
  Future<void> _addSingleNode(Map<String, dynamic> node) async {
    final isChinese =
        ref.read(localePreferencesProvider).name.startsWith('zh');
    final name = _singleNodeName(node);

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: Text(name),
          content: Text(
            isChinese
                ? '确定添加这个单节点配置吗？'
                : 'Do you want to add this single-node profile?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(isChinese ? '取消' : 'Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(isChinese ? '确认' : 'Confirm'),
            ),
          ],
        );
      },
    );

    if (confirmed != true || !mounted) return;
    ref.read(bottomSheetsNotifierProvider.notifier).showAddProfile();

    try {
      await ref.read(addProfileNotifierProvider.notifier).addConfig(
            jsonEncode(node),
            name: name,
          );
    } catch (error, stackTrace) {
      debugPrint('添加单节点失败：$error\n$stackTrace');
    }
  }

  // 列表界面。
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isChinese =
        ref.watch(localePreferencesProvider).name.startsWith('zh');

    return FractionallySizedBox(
      heightFactor: 0.82,
      child: Container(
        decoration: BoxDecoration(
          color: theme.colorScheme.surface,
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(22),
          ),
        ),
        child: Column(
          children: [
            // 顶部标题栏。
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      isChinese ? '付费配置' : 'Paid Profiles',
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: isChinese ? '刷新' : 'Refresh',
                    onPressed: _loading ? null : _loadProfiles,
                    icon: const Icon(Icons.refresh),
                  ),
                  IconButton(
                    tooltip: isChinese ? '关闭' : 'Close',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            Divider(
              height: 1,
              color: theme.colorScheme.outlineVariant,
            ),

            // 加载状态。
            if (_loading)
              const Expanded(
                child: Center(child: CircularProgressIndicator()),
              )

            // 错误状态。
            else if (_error != null)
              Expanded(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.cloud_off_outlined, size: 42),
                        const SizedBox(height: 12),
                        Text(_error!, textAlign: TextAlign.center),
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          onPressed: _loadProfiles,
                          icon: const Icon(Icons.refresh),
                          label: Text(isChinese ? '重新加载' : 'Retry'),
                        ),
                      ],
                    ),
                  ),
                ),
              )

            // 订阅和单节点混合列表。
            else
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final crossAxisCount =
                        constraints.maxWidth < 560 ? 1 : 2;

                    return GridView.builder(
                      padding: const EdgeInsets.all(16),
                      itemCount: _profiles.length,
                      gridDelegate:
                          SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: crossAxisCount,
                        mainAxisSpacing: 8,
                        crossAxisSpacing: 8,
                        mainAxisExtent: 72,
                      ),
                      itemBuilder: (context, index) {
                        final item = _profiles[index];

                        // 订阅项目使用自定义卡片，支持标题中的远程图标。
                        if (item.subscription != null) {
                          return _buildSubscriptionCard(item.subscription!);
                        }

                        // 单节点显示 tag 名称，点击后走 addConfig。
                        final node = item.singleNode!;
                        return Card(
                          margin: EdgeInsets.zero,
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: () => _addSingleNode(node),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              child: Row(
                                children: [
                                  _buildRemoteIcon(
                                    _singleNodeIconUrl(node),
                                    Icons.hub_outlined,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          _singleNodeName(node),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.bodyMedium,
                                        ),
                                        Text(
                                          isChinese ? '单节点' : 'Single node',
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                            color: theme.colorScheme
                                                .onSurfaceVariant,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}
), '').trim();
    return (name: name.isEmpty ? 'Profile' : name, iconUrl: iconUrl);
  }

  // 加载远程图片，失败时回退到对应默认图标。
  Widget _buildRemoteIcon(String? iconUrl, IconData fallback) {
    const size = 34.0;
    if (iconUrl == null) return Icon(fallback, size: size);
    final extension = Uri.tryParse(iconUrl)?.path.toLowerCase().split('.').last ?? '';
    if (extension == 'svg') {
      return SizedBox(
        width: size,
        height: size,
        child: SvgPicture.network(
          iconUrl,
          width: size,
          height: size,
          fit: BoxFit.contain,
          placeholderBuilder: (_) => Icon(fallback, size: size),
          errorBuilder: (_, __, ___) => Icon(fallback, size: size),
        ),
      );
    }
    return Image.network(
      iconUrl,
      width: size,
      height: size,
      fit: BoxFit.contain,
      errorBuilder: (_, __, ___) => Icon(fallback, size: size),
    );
  }

  // 订阅卡片沿用原 FreeBtn 的样式和点击逻辑，并增加远程图标。
  Widget _buildSubscriptionCard(FreeProfile profile) {
    final locale = ref.watch(localePreferencesProvider);
    final isFa = locale.name == AppLocale.fa.name;
    final title = isFa ? profile.title.fa : profile.title.en;
    final tags = isFa ? profile.tags.fa : profile.tags.en;
    final parsedTitle = _parseIconTitle(title);
    final theme = Theme.of(context);
    return Material(
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: () => _addSubscriptionProfile(profile),
        borderRadius: BorderRadius.circular(18),
        child: Container(
          height: 72,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: theme.colorScheme.outlineVariant),
          ),
          child: Row(
            children: [
              _buildRemoteIcon(parsedTitle.iconUrl, Icons.cloud_outlined),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(parsedTitle.name, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.onSurface)),
                    const SizedBox(height: 4),
                    Text(tags.join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                  ],
                ),
              ),
              if (profile.neededFeatures != null)
                Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (profile.neededFeatures!.contains('warp_over_proxies'))
                      Icon(Icons.add_moderator, size: 13, color: theme.colorScheme.primary),
                    if (profile.neededFeatures!.contains('psiphon_over_proxies'))
                      Icon(Icons.add_moderator, size: 13, color: theme.colorScheme.primary),
                    if (profile.neededFeatures!.contains('fragment'))
                      Icon(Icons.content_cut, size: 13, color: theme.colorScheme.primary),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }

  // 获取单节点显示名称：提取图标链接后，只返回可见名称。
  String _singleNodeName(Map<String, dynamic> node) {
    final outbounds = node['outbounds'];
    if (outbounds is List) {
      for (final outbound in outbounds) {
        if (outbound is Map) {
          final tag = outbound['tag']?.toString().trim() ?? '';
          if (tag.isNotEmpty) return _parseIconTitle(tag).name;
        }
      }
    }
    return 'Single Node';
  }

  // 获取单节点 tag 中的图标链接。
  String? _singleNodeIconUrl(Map<String, dynamic> node) {
    final outbounds = node['outbounds'];
    if (outbounds is List) {
      for (final outbound in outbounds) {
        if (outbound is Map) {
          final tag = outbound['tag']?.toString().trim() ?? '';
          if (tag.isNotEmpty) return _parseIconTitle(tag).iconUrl;
        }
      }
    }
    return null;
  }

  // 添加订阅：继续使用 Hiddify 原版 addManual 流程。
  Future<void> _addSubscriptionProfile(FreeProfile profile) async {
    final locale = ref.read(localePreferencesProvider);
    final isFa = locale.name == AppLocale.fa.name;
    final isZh = locale.name.toLowerCase().contains('zh');
    final title = profile.title.en;
    final consent = isFa ? profile.consent.fa : profile.consent.en;

    // 保留原有确认弹窗。
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: Text(title),
          content: SingleChildScrollView(child: Text(consent)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(isFa ? 'لغو' : (isZh ? '取消' : 'Cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(isFa ? 'تأیید' : (isZh ? '确认' : 'Confirm')),
            ),
          ],
        );
      },
    );

    if (confirmed != true || !mounted) return;
    ref.read(bottomSheetsNotifierProvider.notifier).showAddProfile();

    try {
      final neededFeatures = profile.neededFeatures;
      // 保留原有更新间隔及 Psiphon/WARP/Fragment 设置。
      final userOverride = UserOverride(
        name: title,
        updateInterval: 12,
        extraSecurity:
            neededFeatures?.contains('psiphon_over_proxies') == true
                ? 'psiphon'
                : neededFeatures?.contains('warp_over_proxies') == true
                    ? 'warp'
                    : null,
        enableFragment: neededFeatures?.contains('fragment'),
      );

      await ref.read(addProfileNotifierProvider.notifier).addManual(
            url: profile.sublink,
            userOverride: userOverride,
          );
    } catch (error, stackTrace) {
      debugPrint('添加免费订阅失败：$error\n$stackTrace');
    }
  }

  // 添加单节点：通过原版 addConfig 保存为本地配置，并使用 tag 作为名称。
  Future<void> _addSingleNode(Map<String, dynamic> node) async {
    final isChinese =
        ref.read(localePreferencesProvider).name.startsWith('zh');
    final name = _singleNodeName(node);

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: Text(name),
          content: Text(
            isChinese
                ? '确定添加这个单节点配置吗？'
                : 'Do you want to add this single-node profile?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(isChinese ? '取消' : 'Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(isChinese ? '确认' : 'Confirm'),
            ),
          ],
        );
      },
    );

    if (confirmed != true || !mounted) return;
    ref.read(bottomSheetsNotifierProvider.notifier).showAddProfile();

    try {
      await ref.read(addProfileNotifierProvider.notifier).addConfig(
            jsonEncode(node),
            name: name,
          );
    } catch (error, stackTrace) {
      debugPrint('添加单节点失败：$error\n$stackTrace');
    }
  }

  // 列表界面。
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isChinese =
        ref.watch(localePreferencesProvider).name.startsWith('zh');

    return FractionallySizedBox(
      heightFactor: 0.82,
      child: Container(
        decoration: BoxDecoration(
          color: theme.colorScheme.surface,
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(22),
          ),
        ),
        child: Column(
          children: [
            // 顶部标题栏。
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      isChinese ? '免费配置' : 'Free Profiles',
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: isChinese ? '刷新' : 'Refresh',
                    onPressed: _loading ? null : _loadProfiles,
                    icon: const Icon(Icons.refresh),
                  ),
                  IconButton(
                    tooltip: isChinese ? '关闭' : 'Close',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            Divider(
              height: 1,
              color: theme.colorScheme.outlineVariant,
            ),

            // 加载状态。
            if (_loading)
              const Expanded(
                child: Center(child: CircularProgressIndicator()),
              )

            // 错误状态。
            else if (_error != null)
              Expanded(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.cloud_off_outlined, size: 42),
                        const SizedBox(height: 12),
                        Text(_error!, textAlign: TextAlign.center),
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          onPressed: _loadProfiles,
                          icon: const Icon(Icons.refresh),
                          label: Text(isChinese ? '重新加载' : 'Retry'),
                        ),
                      ],
                    ),
                  ),
                ),
              )

            // 订阅和单节点混合列表。
            else
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final crossAxisCount =
                        constraints.maxWidth < 560 ? 1 : 2;

                    return GridView.builder(
                      padding: const EdgeInsets.all(16),
                      itemCount: _profiles.length,
                      gridDelegate:
                          SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: crossAxisCount,
                        mainAxisSpacing: 8,
                        crossAxisSpacing: 8,
                        mainAxisExtent: 72,
                      ),
                      itemBuilder: (context, index) {
                        final item = _profiles[index];

                        // 订阅项目继续使用原来的 FreeBtn 样式。
                        if (item.subscription != null) {
                          final profile = item.subscription!;
                          return FreeBtn(
                            freeProfile: profile,
                            onTap: () {
                              _addSubscriptionProfile(profile);
                            },
                          );
                        }

                        // 单节点显示 tag 名称，点击后走 addConfig。
                        final node = item.singleNode!;
                        return Card(
                          margin: EdgeInsets.zero,
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: () => _addSingleNode(node),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              child: Row(
                                children: [
                                  const Icon(Icons.hub_outlined),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          _singleNodeName(node),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.bodyMedium,
                                        ),
                                        Text(
                                          isChinese ? '单节点' : 'Single node',
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                            color: theme.colorScheme
                                                .onSurfaceVariant,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}
