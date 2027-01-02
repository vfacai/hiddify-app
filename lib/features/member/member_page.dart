import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kDebugMode, visibleForTesting;
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:version/version.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:hiddify/core/http_client/http_client_provider.dart';
import 'package:hiddify/core/notification/in_app_notification_controller.dart';
import 'package:hiddify/core/router/bottom_sheets/bottom_sheets_notifier.dart';
import 'package:hiddify/features/profile/add/model/free_profiles_model.dart';
import 'package:hiddify/features/profile/notifier/profile_notifier.dart';
import 'package:hiddify/features/settings/data/config_option_repository.dart';
import 'package:hiddify/hiddifycore/generated/v2/hcore/hcore.pb.dart';
import 'package:hiddify/hiddifycore/hiddify_core_service_provider.dart';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';


import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:dio/dio.dart' show ResponseType;
import 'package:flutter_svg/flutter_svg.dart';
import 'package:gap/gap.dart';
import 'package:go_router/go_router.dart';
import 'package:hiddify/core/router/go_router/go_router_notifier.dart';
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
  // 官网分享链接：将下面的域名改成正式官网即可。
  static const String invitationBaseUrl = 'https://你的官网/';

  // VIP 状态开关：false 表示未开通 VIP，true 表示已开通 VIP。
  // 后续接入真实会员系统时，只需要将这里替换为实际 VIP 状态。
  static bool isVip = false;

  // 当前设备是否存在有效的本地登录会话状态。
  static bool isLoggedIn = false;

  // 打开付费配置时恢复本地登录状态，避免重启 App 后尚未进入个人中心就被误判为未登录。
  static Future<void> restoreCachedMemberStatus() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final cookie = prefs.getString('member_session_cookie') ?? '';
      isLoggedIn = cookie.isNotEmpty;
      isVip = false;

      if (!isLoggedIn) return;

      final cachedProfile = prefs.getString('member_profile_cache');
      if (cachedProfile == null || cachedProfile.isEmpty) return;

      final decoded = jsonDecode(cachedProfile);
      if (decoded is! Map) return;
      final user = decoded['user'];
      if (user is! Map) return;
      // 从本地会员资料恢复 userId，确保重启后会员专属节点仍可正确识别。
      userId = (user['account_id'] ?? '').toString();
      final vip = user['vip'];
      if (vip is Map) {
        isVip = vip['vip_active'] == true;
      }
    } catch (error) {
      debugPrint('恢复付费配置权限状态失败：$error');
    }
  }

  // 注册模式：false = A 普通邮箱注册；true = B 购买并注册。
  // 切换此变量即可改变 App 注册流程，不需要修改后端接口。
  static bool purchaseRegistrationMode = false;

  // 本地注册限制：前两个账号不限制，从第三个账号开始按间隔天数限制。
  static const int registrationLimitStart = 3;
  // 1 = 每天最多注册一个，3 = 每三天最多注册一个；可按需要修改。
  static const int registrationLimitDays = 3;

  //日志显示或者隐藏
  static bool showLogs = false;

  // 远程网站导航数据。
  static List<Map<String, String>> websiteNavigation = [];

  // 启动时调用：远程配置成功才显示原版 Hiddify 页面。
  static Widget startupGate({required Widget child}) {
    return MemberStartupGate(child: child);
  }
  //防重复弹窗的开关
  static bool _vipPromptShowing = false;

// ============================================================
// 远程配置模块
// ============================================================

  static String autoProfilesUrl = '';
  static String manualProfileUrl = '';
  static String manualPaidProfilesUrl = '';
  static String user_api = '';
  //用户参数
  static String userId = '';
  static String userEmail = '';
  static String inviteCode = '';

  // 首页公告配置，由远程 config.txt 控制。
  static bool announcementEnabled = false;
  static String announcementTitle = '';
  static String announcementContent = '';
  // 多个版本条件使用 | 分隔；同一条件组内的条件必须同时满足。
  static List<String> announcementVersionConditions = [];
  static Future<String>? _appVersionFuture;

  // 自动识别公告内容是否为 Base64；普通 HTML / 文本保持原样。
  static String decodeAnnouncementContentIfBase64(String content) {
    final original = content.trim();
    if (original.isEmpty || RegExp(r'<[a-zA-Z][^>]*>').hasMatch(original)) {
      return original;
    }

    var encoded = original.replaceAll(RegExp(r'\\s+'), '');
    if (encoded.isEmpty ||
        !RegExp(r'^[A-Za-z0-9+/_-]*={0,2}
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

  // 首选域名。
  static const List<String> defaultConfigDomains = [
    'https://www.hiyavpn.com',
    'https://备用域名1.com',
    'https://备用域名2.com',
  ];

  // 获取本地缓存文件。
  static Future<File> _getConfigCacheFile() async {
    final directory = await getApplicationSupportDirectory();
    return File(p.join(directory.path, configCacheFileName));
  }

  // config.txt 中记录上次成功的域名，不额外创建缓存文件。
  static const String configDomainPrefix = '# last_domain=';

  // 读取本地缓存，并提取上次成功的域名。
  static Future<({String content, String? domain, bool isFresh})?> readConfigCache() async {
    try {
      final file = await _getConfigCacheFile();
      if (!await file.exists()) return null;

      final rawContent = await file.readAsString();
      if (rawContent.trim().isEmpty) return null;

      String? savedDomain;
      final lines = rawContent.split(RegExp(r'\r?\n'));
      final domainLineIndex = lines.indexWhere(
        (line) => line.trim().startsWith(configDomainPrefix),
      );

      if (domainLineIndex >= 0) {
        savedDomain = lines[domainLineIndex]
            .trim()
            .substring(configDomainPrefix.length)
            .trim();
        lines.removeAt(domainLineIndex);
      }

      final content = lines.join('\n').trim();
      if (content.isEmpty) return null;

      final modified = await file.lastModified();
      final age = DateTime.now().difference(modified);
      final isFresh = age < const Duration(hours: configCacheHours);

      return (
        content: content,
        domain: savedDomain?.isEmpty == true ? null : savedDomain,
        isFresh: isFresh,
      );
    } catch (error) {
      debugPrint('读取本地 config.txt 失败：$error');
      return null;
    }
  }

  // 保存配置内容，并把上次成功的域名写入同一个 config.txt。
  static Future<void> saveConfigCache(
    String content, {
    String? domain,
  }) async {
    try {
      final file = await _getConfigCacheFile();
      await file.parent.create(recursive: true);

      final savedContent = domain == null || domain.trim().isEmpty
          ? content
          : '$configDomainPrefix${normalizeConfigDomain(domain)}\n$content';

      await file.writeAsString(savedContent, flush: true);
      debugPrint('config.txt 已保存到本地：${file.path}');
    } catch (error) {
      debugPrint('保存本地 config.txt 失败：$error');
    }
  }

  // 统一域名格式，避免末尾斜杠造成重复请求。
  static String normalizeConfigDomain(String domain) {
    var value = domain.trim().replaceAll(RegExp(r'/+$'), '');
    if (!value.startsWith('http://') && !value.startsWith('https://')) {
      value = 'https://$value';
    }
    return value;
  }

  // 判断解码后的内容是否像有效的远程配置。
  static bool isValidConfigContent(String content) {
    return RegExp(
      r'<(peizi|yumin|website|app)>|show_member_center\s*={1,3}',
      caseSensitive: false,
    ).hasMatch(content);
  }

  // 自动识别 Base64 / Base64URL；不是 Base64 或解码后不像配置时保留原文。
  static String decodeConfigIfBase64(String content) {
    final original = content.trim();

    if (isValidConfigContent(original)) return original;

    var encoded = original.replaceAll(RegExp(r'\s+'), '');
    if (encoded.isEmpty ||
        !RegExp(r'^[A-Za-z0-9+/_-]*={0,2}$').hasMatch(encoded)) {
      return original;
    }

    try {
      encoded = encoded.replaceAll('-', '+').replaceAll('_', '/');
      while (encoded.length % 4 != 0) {
        encoded += '=';
      }

      final decoded = utf8.decode(
        base64Decode(encoded),
        allowMalformed: false,
      ).trim();

      return isValidConfigContent(decoded) ? decoded : original;
    } catch (error) {
      debugPrint('Base64 配置解码失败，按普通文本处理：$error');
      return original;
    }
  }

static List<String> autoDeleteTitleKeywords = [ '关键词1', '关键词2', '关键词3',]; 
static List<String> autoDeleteUrlKeywords = [ '关键词1', '关键词2', '关键词3', ];


// 域名替换规则
static List<String> domainReplacementRules = [];


// ============================================================
// 获取远程配置
// ============================================================

// 缓存本次应用启动的初始化任务，避免启动组件重建时重复请求远程配置。
static Future<bool>? _remoteConfigFuture;

static Future<bool> fetchRemoteConfig({bool forceRefresh = false}) {
  // 手动刷新时清除任务缓存，重新执行远程配置获取。
  if (forceRefresh) {
    _remoteConfigFuture = null;
  }

  return _remoteConfigFuture ??= _fetchRemoteConfig();
}

// 真正执行一次远程配置获取。
static Future<bool> _fetchRemoteConfig() async {
  // 1. 优先尝试上次成功的域名。
  final cache = await readConfigCache();
  final lastDomain = cache?.domain;

  if (lastDomain != null && lastDomain.isNotEmpty) {
    debugPrint('优先尝试上次成功的配置域名：$lastDomain');
    if (await fetchConfigFromDomain(lastDomain)) {
      return true;
    }
  }

  // 2. 上次成功域名不可用时，依次尝试默认备用域名。
  for (final domain in defaultConfigDomains) {
    final normalizedDomain = normalizeConfigDomain(domain);

    // 上一步已经尝试过的域名不重复请求。
    if (lastDomain != null &&
        normalizeConfigDomain(lastDomain) == normalizedDomain) {
      continue;
    }

    debugPrint('尝试默认备用域名：$normalizedDomain');
    if (await fetchConfigFromDomain(normalizedDomain)) {
      return true;
    }
  }

  // 3. 默认域名都失败后，再生成当前年份对应的动态域名。
  final currentYear = DateTime.now().year.toString();
  final encodedYear = base64Encode(utf8.encode(currentYear))
      .replaceAll('=', '')
      .toLowerCase();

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

  debugPrint('开始并发探测动态配置域名：$candidateDomains');

  final probeResults = await Future.wait(
    candidateDomains.map(probeRemoteDomain),
  );

  final validDomains = probeResults
      .whereType<Map<String, dynamic>>()
      .toList()
    ..sort(
      (left, right) => (left['响应时间'] as int)
          .compareTo(right['响应时间'] as int),
    );

  // 动态域名已通过 HTTPS / HTTP 的 <ok> 检测，按测速结果依次获取配置。
  for (final domainInfo in validDomains) {
    final domain = domainInfo['配置地址'] as String;
    debugPrint('尝试动态配置域名：$domain');

    if (await fetchConfigFromDomain(
      domain,
      alreadyValidated: true,
    )) {
      return true;
    }
  }


  debugPrint('所有远程配置域名均未能获取配置');
  return false;
}

// 从指定域名获取并解析 config.txt。
static Future<bool> fetchConfigFromDomain(
  String domain, {
  bool alreadyValidated = false,
}) async {
  final baseUrl = normalizeConfigDomain(domain);

  try {
    // 默认备用域名必须先通过根目录的 HTTP 200 + <ok> 检测。
    if (!alreadyValidated) {
      final rootResult = await requestRemoteText('$baseUrl/');
      if (rootResult == null ||
          rootResult['状态码'] != 200 ||
          !RegExp(r'<ok>[\s\S]*?</ok>', caseSensitive: false)
              .hasMatch(rootResult['内容'] as String)) {
        debugPrint('备用域名检测未通过：$baseUrl');
        return false;
      }
    }

    final configFileUrl = '$baseUrl/config.txt';
    debugPrint('正在获取配置：$configFileUrl');

    final requestResult = await requestRemoteText(configFileUrl);
    if (requestResult == null || requestResult['状态码'] != 200) {
      return false;
    }

    final rawContent = requestResult['内容'] as String;
    final configContent = decodeConfigIfBase64(rawContent);

    if (!isValidConfigContent(configContent)) {
      debugPrint('配置内容无效：$configFileUrl');
      return false;
    }

    // 保持原有解析逻辑不变。
    parseRemoteConfig(configContent);
    await saveConfigCache(configContent, domain: baseUrl);

    debugPrint('远程配置获取成功：$configFileUrl');
    debugPrint('自动链接：$autoProfilesUrl');
    debugPrint('手动链接：$manualProfileUrl');
    debugPrint('域名替换规则：$domainReplacementRules');

    return true;
  } catch (error, stackTrace) {
    debugPrint('获取远程配置失败：$baseUrl，$error\n$stackTrace');
    return false;
  }
}


// ============================================================
// 请求远程文本
// ============================================================

static Future<Map<String, dynamic>?> requestRemoteText(
  String requestUrl,
) async {

  final httpClient = HttpClient()
    ..connectionTimeout = const Duration(seconds: 18);

  try {

    final request = await httpClient
        .getUrl(Uri.parse(requestUrl))
        .timeout(const Duration(seconds: 18));


    final response = await request
        .close()
        .timeout(const Duration(seconds: 18));


    final responseBody = await response
        .transform(
          const Utf8Decoder(allowMalformed: true),
        )
        .join()
        .timeout(const Duration(seconds: 18));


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

// ============================================================
// 获取远程 APP 更新配置
// 从现有 config.txt 的 <app> 区块读取版本号、更新说明和各平台下载地址。
// ============================================================
@visibleForTesting
static Future<Map<String, String>?> Function()? appUpdateConfigLoaderOverrideForTesting;

static Future<Map<String, String>?> getRemoteAppUpdateConfig() async {
  final testLoader = appUpdateConfigLoaderOverrideForTesting;
  if (testLoader != null) return testLoader();
  try {
    // 更新检测时重新获取远程配置，确保使用最新的版本信息。
    await fetchRemoteConfig(forceRefresh: true);

    final cache = await readConfigCache();
    if (cache == null) {
      debugPrint('没有可用的远程配置缓存，无法检测 APP 更新');
      return null;
    }

    final appSection = getConfigSection(cache.content, 'app');
    if (appSection.isEmpty) {
      debugPrint('远程 config.txt 中没有找到 <app> 区块');
      return null;
    }

    final result = <String, String>{};

    for (final line in appSection.split(RegExp(r'\r?\n'))) {
      final text = line.trim();
      if (text.isEmpty) continue;

      final separator = text.indexOf(':');
      if (separator <= 0) continue;

      final key = text.substring(0, separator).trim();
      var value = text.substring(separator + 1).trim();

      // 去掉每条配置末尾的分号。
      if (value.endsWith(';')) {
        value = value.substring(0, value.length - 1).trim();
      }

      result[key] = value;
    }

    if ((result['版本号'] ?? '').isEmpty) {
      debugPrint('远程 APP 更新配置缺少版本号');
      return null;
    }

    debugPrint('远程 APP 更新配置读取成功：版本 ${result['版本号']}');
    return result;
  } catch (error, stackTrace) {
    debugPrint('读取远程 APP 更新配置失败：$error\n$stackTrace');
    return null;
  }
}


  // 根据当前系统读取 <app> 区块对应的平台下载地址，优先使用地址 1。
  static String getRemoteAppUpdateDownloadUrl(Map<String, String> config) {
    final platformKey = Platform.isAndroid
        ? 'Android'
        : Platform.isWindows
            ? 'Windows'
            : Platform.isIOS
                ? 'iOS'
                : Platform.isMacOS
                    ? 'macOS'
                    : Platform.isLinux
                        ? 'Linux'
                        : '';

    if (platformKey.isEmpty) return '';

    final first = (config['${platformKey}下载地址1'] ?? '').trim();
    final second = (config['${platformKey}下载地址2'] ?? '').trim();
    final selected = first.isNotEmpty ? first : second;

    final uri = Uri.tryParse(selected);
    if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http')) {
      return '';
    }
    return selected;
  }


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

  // 解析日志显示开关，未配置时默认隐藏。
  final logsValue = configContent
      .split(RegExp(r'\r?\n'))
      .map((line) => readConfigValue(line, 'showLogs'))
      .firstWhere((value) => value.isNotEmpty, orElse: () => '')
      .toLowerCase();
  showLogs = logsValue == 'true';

  // 解析首页公告。配置项可放在 config.txt 任意位置，也可放在 <gg> 区块内。
  final announcementEnabledValue = configContent
      .split(RegExp(r'\\r?\\n'))
      .map((line) => readConfigValue(line, '公告开关'))
      .firstWhere((value) => value.isNotEmpty, orElse: () => '')
      .toLowerCase();
  announcementEnabled = announcementEnabledValue == 'true';

  announcementTitle = configContent
      .split(RegExp(r'\\r?\\n'))
      .map((line) => readConfigValue(line, '公告标题'))
      .firstWhere((value) => value.isNotEmpty, orElse: () => '');

  final rawAnnouncementContent = configContent
      .split(RegExp(r'\\r?\\n'))
      .map((line) => readConfigValue(line, '公告内容'))
      .firstWhere((value) => value.isNotEmpty, orElse: () => '');
  announcementContent =
      decodeAnnouncementContentIfBase64(rawAnnouncementContent);

  final versionConditionValue = configContent
      .split(RegExp(r'\\r?\\n'))
      .map((line) => readConfigValue(line, '显示版本'))
      .firstWhere((value) => value.isNotEmpty, orElse: () => '');
  announcementVersionConditions = versionConditionValue
      .split('|')
      .map((condition) => condition.trim())
      .where((condition) => condition.isNotEmpty)
      .toList();

  debugPrint('公告开关：$announcementEnabled');
  debugPrint('公告标题：$announcementTitle');
  debugPrint('公告版本条件：$announcementVersionConditions');


  // 解析注册模式，未配置时默认使用 A 普通邮箱注册。
  final registrationModeValue = configContent
      .split(RegExp(r'\r?\n'))
      .map((line) => readConfigValue(line, 'purchaseRegistrationMode'))
      .firstWhere((value) => value.isNotEmpty, orElse: () => '')
      .toLowerCase();

  purchaseRegistrationMode = registrationModeValue == 'true';

  // 解析 website：每个花括号代表一个分类标题或网站项目。
  final websiteConfig = getConfigSection(configContent, 'website');
  websiteNavigation = RegExp(r'\{([^}]*)\}')
      .allMatches(websiteConfig)
      .map((match) {
        final item = <String, String>{};
        for (final field in RegExp(
          r'(zh_title|en_title|url|img)\s*:\s*"([^"]*)"',
        ).allMatches(match.group(1) ?? '')) {
          item[field.group(1)!] = field.group(2)!;
        }
        return item;
      })
      .where((item) =>
          (item['zh_title']?.isNotEmpty == true ||
              item['en_title']?.isNotEmpty == true))
      .toList();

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
    } else if (configName == 'manualProfileUrl') {
      manualProfileUrl = configValue;
    } else if (configName == 'manualPaidProfilesUrl') {
      manualPaidProfilesUrl = configValue;      
    } else if (configName == 'user_api') {
      user_api = configValue;       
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
  debugPrint('付费配置地址：$manualPaidProfilesUrl');
}


// ============================================================
// 替换订阅链接中的域名
// 只在实际请求网络时调用
// 不修改原始保存的订阅地址
// ============================================================

static Future<String> replaceSubscriptionDomain(
  String originalUrl,
) async {

/*
  if (originalUrl.isEmpty || domainReplacementRules.isEmpty) {
    return originalUrl;
  }
*/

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

  // 原有域名规则全部替换完成后，再替换用户参数。
  //replacedUrl = replaceUserVariables(replacedUrl);
  replacedUrl = await replaceUserVariables(replacedUrl);

  return replacedUrl;
}


/// 替换用户参数。
static Future<String> replaceUserVariables(String originalUrl) async {
  // 先判断原 URL 是否包含用户参数。
  final hasUserVariables =
      originalUrl.contains('【会员') ||
      originalUrl.contains('VIP]') ||
      originalUrl.contains('【vip') ||
      originalUrl.contains('{vip}') ||
      originalUrl.contains('{id}') ||
      originalUrl.contains('{ID}') ||
      originalUrl.contains('{user_id}') ||
      originalUrl.contains('{user_email}') ||
      originalUrl.contains('{invite_code}');


  // 包含用户参数且不是 VIP，就等待用户确认。
  if (hasUserVariables && !isVip) {
    final context = rootNavKey.currentState?.overlay?.context;

    if (context != null) {
      _vipPromptShowing = true;

      try {
        await showDialog<void>(
          context: context,
          useRootNavigator: true,
          barrierDismissible: false,
          builder: (dialogContext) {
            final isChinese = Localizations.localeOf(dialogContext)
                  .languageCode == 'zh';

            return AlertDialog(
              title: Text(
                isChinese ? 'VIP 专属配置' : 'VIP Exclusive Configuration',
              ),
              content: Text(
                isChinese
                    ? '该配置仅限 VIP 会员使用，请开通 VIP 后再使用。'
                    : 'This configuration is available to VIP members only. Please upgrade to VIP to use it.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: Text(isChinese ? '确定' : 'OK'),
                ),
              ],
            );
          },


        );
      } finally {
        _vipPromptShowing = false;
      }
    }

    return '';
  }

  // VIP 正常替换用户参数。
  String result = originalUrl;
  result = result.replaceAll('{VIP}', '');
  result = result.replaceAll('{user_id}', userId);
  result = result.replaceAll('{id}', userId);
  result = result.replaceAll('{ID}', userId);
  result = result.replaceAll('{email}', userEmail);  
  result = result.replaceAll('{user_email}', userEmail);
  result = result.replaceAll('{invite_code}', inviteCode);
  result = result.replaceAll('{sjc}', DateTime.now().millisecondsSinceEpoch.toString()); // 毫秒时间戳
  result = result.replaceAll('{', '');
  result = result.replaceAll('}', '');
  result = result.replaceAll(RegExp(r'【[^】]*】'), '');
  result = result.replaceAll(RegExp(r'\[[^\]]*\]'), '');
  debugPrint("替换后地址："+result);
  return result;
}



// ============================================================
// 手动免费配置列表
// 测试地址以后只需要修改这里。
// ============================================================


// 点击主页右上角 + 号时，打开付费配置底部弹窗。
static Future<void> showManualFreeProfiles(
  BuildContext context,
) async {
   debugPrint('付费配置地址:' + manualPaidProfilesUrl);
  if (manualPaidProfilesUrl.trim().isEmpty) return;
  debugPrint('付费配置被调用');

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
    throw StateError('自动免费配置地址尚未设置');
  }

  final httpClient = ref.read(httpClientProvider);
  final isChinese = ref.read(localePreferencesProvider).name.startsWith('zh');
  final region = ref.read(ConfigOptions.region);

  try {
    // 获取远程免费配置列表；只替换实际请求地址，不改动保存的原始链接。
    final response = await httpClient.get(
      await replaceSubscriptionDomain(sourceUrl),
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
          ? '请手动添加配置，即将打开配置添加选项。'
          : 'Please add a profile manually. The profile options will open shortly.');          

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


  // ============================================================
  // 生成连接专用配置
  // 1. 获取原始配置对应的 Core 完整 JSON。
  // 2. 根据远程域名替换规则修改节点服务器地址。
  // 3. 写入固定临时文件，不修改原始配置。
  // 4. 返回临时配置文件路径。
  // ============================================================
  static Future<String> generateConnectionConfig(
    WidgetRef ref,
    String profileId,
  ) async {
    // 获取原始配置文件路径。
    final profilePathResolver = ref.read(profilePathResolverProvider);
    final originalFile = profilePathResolver.file(profileId);
  
    if (!await originalFile.exists()) {
      throw StateError('原始配置文件不存在：${originalFile.path}');
    }
  
    // 让 Core 将原始配置解析成完整 JSON。
    final core = ref.read(hiddifyCoreServiceProvider);
    final configResult = await core
        .generateFullConfigByPath(originalFile.path)
        .run();
  
    final fullConfig = configResult.match(
      (error) => throw StateError('生成 Core 完整配置失败：$error'),
      (content) => content,
    );
  
    // 解析完整 JSON。
    final Map<String, dynamic> config =
        jsonDecode(fullConfig) as Map<String, dynamic>;
  
    // 递归替换所有节点 outbound 中的 server 地址。
    void replaceNodeServers(dynamic value) {
      if (value is Map) {
        // 只处理具有 type 和 server 字段的 outbound 节点。
        if (value['type'] is String && value['server'] is String) {
          value['server'] = replaceSubscriptionDomain(
            value['server'] as String,
          );
        }
  
        // 继续处理嵌套对象。
        for (final item in value.values) {
          replaceNodeServers(item);
        }
      } else if (value is List) {
        // 继续处理数组中的对象。
        for (final item in value) {
          replaceNodeServers(item);
        }
      }
    }
  
    replaceNodeServers(config);
  
    // 获取固定临时文件，每次连接时覆盖。
    final tempFile = profilePathResolver.tempFile('connection_temp');
  
    await tempFile.parent.create(recursive: true);
  
    // 写入替换后的完整配置。
    await tempFile.writeAsString(
      const JsonEncoder.withIndent('  ').convert(config),
      flush: true,
    );
  
    debugPrint('连接临时配置已生成：${tempFile.path}');
  
    return tempFile.path;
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
    return const MemberCenterContent();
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
      MemberPage.parseRemoteConfig(
        MemberPage.decodeConfigIfBase64(cachedConfig.content),
      );

      if (cachedConfig.isFresh) {
        debugPrint('本地 config.txt 未过期，直接使用缓存。');
        setState(() {
          _checkingCache = false;
          _initialized = true;
        });
        
        await MemberPage.autoDeleteMatchingSubscriptions(ref);//自动删除配置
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
        await MemberPage.autoDeleteMatchingSubscriptions(ref);//自动删除配置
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
  final bool loginFree;
  // 会员专属节点：需要根据 userId 判断是否有使用权限。
  final bool memberExclusive;
  final bool memberIdUnlocked;

  const _ManualProfileItem.subscription(
    this.subscription, {
    this.loginFree = false,
    this.memberExclusive = false,
    this.memberIdUnlocked = false,
  }) : singleNode = null;

  const _ManualProfileItem.singleNode(
    this.singleNode, {
    this.loginFree = false,
    this.memberExclusive = false,
    this.memberIdUnlocked = false,
  }) : subscription = null;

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

  // 缓存 SVG 图标的加载任务，避免界面重建时重复请求。
  final Map<String, Future<Uint8List?>> _svgIconCache = {};

  @override
  void initState() {
    super.initState();
    _loadProfiles();
  }

  // 自动识别付费配置是普通 JSON 还是 Base64 / Base64URL 编码的 JSON。
  Map<String, dynamic> _parsePaidProfilesJson(dynamic responseData) {
    if (responseData is Map) {
      return Map<String, dynamic>.from(responseData);
    }

    final original = responseData.toString().trim();
    if (original.isEmpty) {
      throw const FormatException('付费配置内容为空');
    }

    // 优先按普通 JSON 解析。
    try {
      final decodedJson = jsonDecode(original);
      if (decodedJson is Map) {
        return Map<String, dynamic>.from(decodedJson);
      }
    } catch (_) {
      // 普通 JSON 解析失败时，再尝试 Base64。
    }

    var encoded = original.replaceAll(RegExp(r'\s+'), '');
    if (encoded.isEmpty ||
        !RegExp(r'^[A-Za-z0-9+/_=-]+$').hasMatch(encoded)) {
      throw const FormatException('付费配置既不是有效 JSON，也不是有效 Base64');
    }

    // 同时兼容标准 Base64 和 Base64URL。
    encoded = encoded.replaceAll('-', '+').replaceAll('_', '/');
    while (encoded.length % 4 != 0) {
      encoded += '=';
    }

    try {
      final decodedText = utf8.decode(
        base64Decode(encoded),
        allowMalformed: false,
      ).trim();
      final decodedJson = jsonDecode(decodedText);

      if (decodedJson is! Map) {
        throw const FormatException('Base64 解码后的内容不是 JSON 对象');
      }

      return Map<String, dynamic>.from(decodedJson);
    } catch (error) {
      throw FormatException('付费配置 Base64 解码或 JSON 解析失败：$error');
    }
  }

  // 关键词在任意语言标签中出现，即表示登录后可免费使用。
  bool _containsLoginFreeKeyword(dynamic value) {
    const keywords = ['登录可用', '限时免费', '免费使用', '免费试用'];

    if (value is String) {
      return keywords.any((keyword) => value.contains(keyword));
    }
    if (value is Map) {
      return value.values.any(_containsLoginFreeKeyword);
    }
    if (value is Iterable) {
      return value.any(_containsLoginFreeKeyword);
    }
    return false;
  }

  // 根据登录状态、配置权限判断是否显示锁图标。
  bool _isProfileLocked(
    bool loginFree, {
    bool memberExclusive = false,
    bool memberIdUnlocked = false,
  }) {
    // 会员专属节点按 userId 判断；未登录时仍沿用原来的登录锁定规则。
    if (memberExclusive) return !MemberPage.isLoggedIn || !memberIdUnlocked;
    return !MemberPage.isLoggedIn || (!loginFree && !MemberPage.isVip);
  }

  // 检查会员专属标记。单节点会递归检查 JSON 中所有 server 字段，
  // 避免 server 实际位于 outbounds 内时漏掉专属权限。
  ({bool exclusive, bool showAll, bool idMatched}) _checkMemberExclusive(
    dynamic value,
  ) {
    String collectServerText(dynamic data) {
      if (data is Map) {
        final parts = <String>[];
        for (final entry in data.entries) {
          if (entry.key.toString() == 'server' && entry.value != null) {
            parts.add(entry.value.toString());
          }
          parts.add(collectServerText(entry.value));
        }
        return parts.join(' ');
      }
      if (data is Iterable) {
        return data.map(collectServerText).join(' ');
      }
      return '';
    }

    // 传入单节点 JSON 时只检查 server 字段；传入订阅 URL 时直接检查文本。
    final text = value is Map || value is Iterable
        ? collectServerText(value)
        : value?.toString() ?? '';
    const exclusiveKeywords = ['专属', '私人', '定制'];
    final exclusive = exclusiveKeywords.any(text.contains);
    // 「全部显示」只控制列表显示，不作为解锁条件。
    final showAll = text.contains('全部显示');
    final currentUserId = MemberPage.userId.trim();
    final idMatched = currentUserId.isNotEmpty && text.contains(currentUserId);
    return (exclusive: exclusive, showAll: showAll, idMatched: idMatched);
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
      // 先恢复本地会话和 VIP 状态，保证重启 App 后权限判断正确。
      await MemberPage.restoreCachedMemberStatus();

      final url = MemberPage.manualPaidProfilesUrl;
      final response = await ref
          .read(httpClientProvider)
          .get(url)
          .timeout(const Duration(seconds: 45));

      if (response.statusCode != 200) {
        throw Exception('HTTP \${response.statusCode}');
      }

      // 自动识别普通 JSON、Base64 和 Base64URL 格式。
      final json = _parsePaidProfilesJson(response.data);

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
          final memberRule = _checkMemberExclusive(sublink);
          // 「全部显示」只控制列表可见性；没有匹配当前 userId 时仍保持锁定。
          if (memberRule.exclusive &&
              !(memberRule.showAll || memberRule.idMatched)) {
            continue;
          }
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
              _ManualProfileItem.subscription(
                profile,
                loginFree: _containsLoginFreeKeyword(item['tags']),
                memberExclusive: memberRule.exclusive,
                memberIdUnlocked: memberRule.idMatched,
              ),
            );
          }
          continue;
        }

        // 单节点项目：「全部显示」只控制列表可见性；解锁仍必须匹配当前 userId。
        // 递归检查单节点 JSON 内所有 server 字段（包括 outbounds[].server）。
        final memberRule = _checkMemberExclusive(item);
        if (memberRule.exclusive &&
            !(memberRule.showAll || memberRule.idMatched)) {
          continue;
        }
        final rawOutbounds = item['outbounds'];
        if (rawOutbounds is List && rawOutbounds.isNotEmpty) {
          final hasTag = rawOutbounds.any(
            (outbound) =>
                outbound is Map &&
                outbound['tag'] != null &&
                outbound['tag'].toString().trim().isNotEmpty,
          );

          if (hasTag) {
            final nodeTag = rawOutbounds
                .whereType<Map>()
                .map((outbound) => outbound['tag']?.toString().trim() ?? '')
                .firstWhere((tag) => tag.isNotEmpty, orElse: () => '');

            loadedProfiles.add(
              _ManualProfileItem.singleNode(
                item,
                loginFree: _containsLoginFreeKeyword(nodeTag),
                memberExclusive: memberRule.exclusive,
                memberIdUnlocked: memberRule.idMatched,
              ),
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
        final isChinese = Localizations.localeOf(context).languageCode == 'zh';
        _error = isChinese
            ? '获取配置失败\n(请检查当前网络或代理连接后重试。)'
            : 'Failed to get configuration';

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

  // 下载 SVG 图标数据；网络请求失败时返回 null。
  Future<Uint8List?> _loadSvgIcon(String url) {
    return _svgIconCache.putIfAbsent(url, () async {
      try {
        final response = await ref.read(httpClientProvider).get<List<int>>(
              url,
              responseType: ResponseType.bytes,
            );
        final data = response.data;
        if (response.statusCode == 200 && data != null && data.isNotEmpty) {
          return Uint8List.fromList(data);
        }
      } catch (error) {
        debugPrint('加载 SVG 图标失败：$url，$error');
      }
      return null;
    });
  }

  // 加载远程图片，失败时回退到对应默认图标。
  Widget _buildRemoteIcon(String? iconUrl, IconData fallback) {
    const size = 34.0;
    if (iconUrl == null) return Icon(fallback, size: size);

    final extension = Uri.tryParse(iconUrl)?.path.toLowerCase().split('.').last ?? '';
    if (extension == 'svg') {
      return FutureBuilder<Uint8List?>(
        future: _loadSvgIcon(iconUrl),
        builder: (context, snapshot) {
          final bytes = snapshot.data;
          if (snapshot.connectionState != ConnectionState.done ||
              bytes == null ||
              bytes.isEmpty) {
            return Icon(fallback, size: size);
          }
          return SvgPicture.memory(
            bytes,
            width: size,
            height: size,
            fit: BoxFit.contain,
          );
        },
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

  // 登录可用配置未登录时显示提示，不执行配置添加。
  Future<void> _showLoginRequiredMessage() async {
    final isChinese =
        ref.read(localePreferencesProvider).name.startsWith('zh');

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(isChinese ? '请先登录' : 'Login required'),
        content: Text(
          isChinese
              ? '请先登录会员账号，然后再使用此配置。'
              : 'Please log in to your account before using this profile.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(isChinese ? '知道了' : 'OK'),
          ),
        ],
      ),
    );
  }

  // 未开通 VIP 时显示提示，不执行配置添加。
  Future<void> _showVipRequiredMessage() async {
    final isChinese =
        ref.read(localePreferencesProvider).name.startsWith('zh');

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(isChinese ? 'VIP 会员专属' : 'VIP Members Only'),
        content: Text(
          isChinese
              ? '该配置仅限 VIP 会员使用，请开通 VIP 后再添加。'
              : 'This profile is available to VIP members only. Please become a VIP member to use it.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(isChinese ? '知道了' : 'OK'),
          ),
        ],
      ),
    );
  }

  // 会员专属节点没有匹配 userId 时，提示用户该节点不属于当前账号。
  void _showMemberIdRequiredMessage() {
    final isChinese = Localizations.localeOf(context).languageCode == 'zh';
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            isChinese ? '该配置为指定会员专属配置，当前账号暂无使用权限。如需开通，请联系客服购买。' : 'This is an exclusive member profile and your account does not have access. Please contact customer support to purchase access.',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  // 专属定制配置：先展示远程 consent 说明，用户确认后再检查当前账号 ID。
  void _showCustomProfileContactMessage() {
    final isChinese = Localizations.localeOf(context).languageCode == 'zh';
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            isChinese
                ? '该配置为专属定制配置，如有需要，请联系客服定制后再使用。'
                : 'This is a VIP custom configuration. If you need it, please contact customer support to request customization before using it.',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  // 统一处理付费配置点击：先检查登录；订阅专属配置可先展示 consent，再检查账号 ID。
  void _handlePaidProfileTap({
    required bool loginFree,
    required Future<void> Function() addProfile,
    bool memberExclusive = false,
    bool memberIdUnlocked = false,
    bool memberIdCheckAfterConsent = false,
    bool vipCheckAfterConsent = false,
  }) {
    if (!MemberPage.isLoggedIn) {
      _showLoginRequiredMessage();
      return;
    }
    if (memberExclusive && !memberIdUnlocked) {
      if (memberIdCheckAfterConsent) {
        addProfile();
        return;
      }
      _showMemberIdRequiredMessage();
      return;
    }
    if (!loginFree && !MemberPage.isVip && !vipCheckAfterConsent) {
      _showVipRequiredMessage();
      return;
    }
    addProfile();
  }

  // 订阅卡片沿用原 FreeBtn 的样式和点击逻辑，并增加远程图标。
  Widget _buildSubscriptionCard(
    FreeProfile profile, {
    required bool loginFree,
    bool memberExclusive = false,
    bool memberIdUnlocked = false,
  }) {
    final locale = ref.watch(localePreferencesProvider);
    final isFa = locale.name == AppLocale.fa.name;
    final title = isFa ? profile.title.fa : profile.title.en;
    final tags = isFa ? profile.tags.fa : profile.tags.en;
    final parsedTitle = _parseIconTitle(title);
    final theme = Theme.of(context);

    return Material(
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: () => _handlePaidProfileTap(
          loginFree: loginFree,
          memberExclusive: memberExclusive,
          memberIdUnlocked: memberIdUnlocked,
          memberIdCheckAfterConsent: memberExclusive,
          vipCheckAfterConsent: true,
          addProfile: () => _addSubscriptionProfile(
            profile,
            checkMemberIdAfterConsent: memberExclusive,
            memberIdUnlocked: memberIdUnlocked,
            checkVipAfterConsent: !loginFree,
          ),
        ),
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
              // 未满足当前配置权限时，在卡片右侧显示锁图标。
              if (_isProfileLocked(
                loginFree,
                memberExclusive: memberExclusive,
                memberIdUnlocked: memberIdUnlocked,
              ))
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: Icon(
                    !MemberPage.isLoggedIn && loginFree
                        ? Icons.lock_open
                        : Icons.lock_outline,
                    size: 20,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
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
  Future<void> _addSubscriptionProfile(
    FreeProfile profile, {
    bool checkMemberIdAfterConsent = false,
    bool memberIdUnlocked = false,
    bool checkVipAfterConsent = false,
  }) async {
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

    // 专属定制配置先展示 consent；用户确认后，若当前账号没有匹配 ID，则提示联系客服。
    if (checkMemberIdAfterConsent && !memberIdUnlocked) {
      _showCustomProfileContactMessage();
      return;
    }

    // 付费订阅先展示 consent；用户确认后再检查 VIP 权限。
    if (checkVipAfterConsent && !MemberPage.isVip) {
      await _showVipRequiredMessage();
      return;
    }

    final isChinese = ref.read(localePreferencesProvider).name.startsWith('zh');
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        insetPadding: EdgeInsets.zero,
        contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        content: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            ),
            const SizedBox(width: 14),
            Text(isChinese ? '正在添加……' : 'Adding...'),
          ],
        ),
      ),
    );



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

      // 与其他订阅配置保持一致，直接使用原版 addManual 添加流程。
      await ref.read(addProfileNotifierProvider.notifier).addManual(
            url: profile.sublink,
            userOverride: userOverride,
          ).timeout(const Duration(seconds: 30));
    } catch (error, stackTrace) {
      debugPrint('添加付费订阅失败：$error\n$stackTrace');
      if (error is TimeoutException && mounted) {
        ref.read(inAppNotificationControllerProvider).showErrorToast(
          isChinese ? '添加超时，请检查网络后重试。' : 'Adding timed out. Please check your network and try again.',
        );
      }
    } finally {
      if (mounted) {
        Navigator.of(context, rootNavigator: true).pop();
      }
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
    /*
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(isChinese ? '正在添加……' : 'Adding...'),
      ),
    );
    */
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        insetPadding: EdgeInsets.zero,
        contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        content: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            ),
            const SizedBox(width: 14),
            Text(isChinese ? '正在添加……' : 'Adding...'),
          ],
        ),
      ),
    );


    try {
      await ref.read(addProfileNotifierProvider.notifier).addConfig(
            jsonEncode(node),
            name: name,
          ).timeout(const Duration(seconds: 30));
    } catch (error, stackTrace) {
      debugPrint('添加付费单节点失败：$error\n$stackTrace');
      if (error is TimeoutException && mounted) {
        ref.read(inAppNotificationControllerProvider).showErrorToast(
          isChinese ? '添加超时，请检查网络后重试。' : 'Adding timed out. Please check your network and try again.',
        );
      }
    } finally {
      if (mounted) {
        Navigator.of(context, rootNavigator: true).pop();
      }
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
                          return _buildSubscriptionCard(
                            item.subscription!,
                            loginFree: item.loginFree,
                            memberExclusive: item.memberExclusive,
                            memberIdUnlocked: item.memberIdUnlocked,
                          );
                        }

                        // 单节点显示 tag 名称，点击后走 addConfig。
                        final node = item.singleNode!;
                        return Card(
                          margin: EdgeInsets.zero,
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: () => _handlePaidProfileTap(
                              loginFree: item.loginFree,
                              memberExclusive: item.memberExclusive,
                              memberIdUnlocked: item.memberIdUnlocked,
                              addProfile: () => _addSingleNode(node),
                            ),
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
                                  // 未满足当前配置权限时，在卡片右侧显示锁图标。
                                  if (_isProfileLocked(
                                    item.loginFree,
                                    memberExclusive: item.memberExclusive,
                                    memberIdUnlocked: item.memberIdUnlocked,
                                  ))
                                    Padding(
                                      padding: const EdgeInsets.only(left: 8),
                                      child: Icon(
                                        !MemberPage.isLoggedIn && item.loginFree
                                            ? Icons.lock_open
                                            : Icons.lock_outline,
                                        size: 20,
                                        color: theme.colorScheme.onSurfaceVariant,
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






// ============================================================
// 会员中心完整功能
// 登录、注册、VIP、动态支付方式、订单、卡密、账号资料。
// 所有会员 API 请求统一从 MemberPage.user_api 读取地址。
// ============================================================

class MemberCenterContent extends ConsumerStatefulWidget {
  const MemberCenterContent({super.key});

  @override
  ConsumerState<MemberCenterContent> createState() => _MemberCenterContentState();
}

class _MemberSessionExpiredException implements Exception {
  const _MemberSessionExpiredException();

  @override
  String toString() => 'Member session expired';
}

class _MemberCenterContentState extends ConsumerState<MemberCenterContent> with WidgetsBindingObserver {
  static const String _cookieKey = 'member_session_cookie';
  static const String _profileCacheKey = 'member_profile_cache';
  static const String _profileRefreshTimeKey = 'member_profile_refresh_time';
  static const Duration _profileRefreshInterval = Duration(hours: 24);
  static const String _catalogCacheKey = 'member_catalog_cache';
  static const Duration _catalogCacheDuration = Duration(hours: 1);
  static const String _registrationCountKey = 'member_local_registration_count';
  static const String _registrationLastTimeKey = 'member_local_registration_last_time';
  static const String _registrationOrdersKey = 'member_local_registration_orders';

  // 页面不等待会员接口：先显示登录/注册入口，资料在后台验证。
  bool _loading = false;
  bool _busy = false;
  bool _loggedIn = false;
  bool _showRegister = false;
  bool _purchaseExpanded = false;
  bool _ordersExpanded = false;
  bool _ordersLoading = false;
  // 工单与客服：默认折叠，展开时才请求后端。
  bool _supportExpanded = false;
  bool _supportLoading = false;
  List<Map<String, dynamic>> _supportConversations = [];
  String? _openingSupportId;
  bool _supportWasAway = false;
  bool _supportRefreshScheduled = false;
  bool _catalogLoading = false;
  bool _showPasswordTools = false;
  bool _showEmailTools = false;

  String _cookie = '';
  String _error = '';
  String _notice = '';
  bool _messageSnackBarScheduled = false;
  String _orderType = 'member';
  String _successDialogOrderNo = '';

  Map<String, dynamic> _user = {};
  Map<String, dynamic> _vip = {};
  Map<String, dynamic>? _paymentResult;
  // 未登录时创建、登录后仍未完成的注册订单，独立于当前账号的会员订单展示。
  Map<String, dynamic>? _pendingRegistrationPaymentResult;
  bool _pendingRegistrationExpanded = false;

  List<Map<String, dynamic>> _packages = [];
  List<Map<String, dynamic>> _methods = [];
  List<Map<String, dynamic>> _orders = [];

  String? _packageId;
  String? _methodCode;
  String? _currencyCode;

  final GlobalKey _paymentCardKey = GlobalKey();
  final ScrollController _pageScrollController = ScrollController();
  final _identifierController = TextEditingController();
  final _loginPasswordController = TextEditingController();
  final _registerEmailController = TextEditingController();
  final _registerPasswordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();
  final _accountIdController = TextEditingController();
  final _purchaseEmailController = TextEditingController();
  final _purchasePasswordController = TextEditingController();
  final _inviteCodeController = TextEditingController();
  final _bindInviterCodeController = TextEditingController();
  final _redeemController = TextEditingController();
  final _newEmailController = TextEditingController();
  final _currentPasswordController = TextEditingController();
  final _newPasswordController = TextEditingController();

  bool get _isChinese =>
      ref.read(localePreferencesProvider).name.startsWith('zh');

  String _t(String zh, String en) => _isChinese ? zh : en;

  bool get _hasBoundInviter =>
      (_user['invited_by_user_id'] ?? '').toString().trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _generatePurchaseAccountId();
    _initialize();
  }

  // 从其他页面返回个人中心时，如果工单区域仍展开，则刷新列表。
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final isCurrent =
        (ModalRoute.of(context)?.isCurrent ?? true) && TickerMode.of(context);
    if (!isCurrent) {
      _supportWasAway = true;
      return;
    }

    if (_supportWasAway) {
      _supportWasAway = false;
      if (_loggedIn && _supportExpanded && !_supportRefreshScheduled) {
        _supportRefreshScheduled = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _supportRefreshScheduled = false;
          if (mounted &&
              _loggedIn &&
              _supportExpanded &&
              (ModalRoute.of(context)?.isCurrent ?? true)) {
            _loadSupportConversations();
          }
        });
      }
    }
  }

  // 从后台返回前台时触发一次本地重建，按当前时间重新计算 VIP 剩余天数，不请求后端。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted && _loggedIn) {
      setState(() {});
    }
  }

  // 本地生成 8 位数字账号 ID，不额外请求后端。
  void _generatePurchaseAccountId() {
    final random = math.Random.secure();
    _accountIdController.text =
        (10000000 + random.nextInt(90000000)).toString();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _identifierController.dispose();
    _loginPasswordController.dispose();
    _registerEmailController.dispose();
    _registerPasswordController.dispose();
    _confirmPasswordController.dispose();
    _accountIdController.dispose();
    _purchaseEmailController.dispose();
    _purchasePasswordController.dispose();
    _inviteCodeController.dispose();
    _bindInviterCodeController.dispose();
    _redeemController.dispose();
    _newEmailController.dispose();
    _currentPasswordController.dispose();
    _newPasswordController.dispose();
    _pageScrollController.dispose();
    super.dispose();
  }

  Map<String, dynamic> _mapOf(dynamic value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    return <String, dynamic>{};
  }

  String _errorText(dynamic data) {
    final map = _mapOf(data);
    final message = (map['message'] ?? '').toString().trim();
    final detail = (map['detail'] ?? '').toString().trim();
    if (message.isEmpty && detail.isEmpty) {
      return _t('请求失败，请稍后重试', 'Request failed. Please try again.');
    }
    if (detail.isEmpty || detail == message) return message.isEmpty ? detail : message;
    if (message.isEmpty) return detail;
    return message + '\n' + detail;
  }

  Future<Map<String, dynamic>> _request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? body,
    bool saveSessionCookie = false,
  }) async {
    final base = MemberPage.user_api.trim().replaceFirst(RegExp(r'/+$'), '');
    if (base.isEmpty) {
      throw Exception(_t(
        '尚未配置 user_api，请先在远程 config.txt 中设置 API 地址。',
        'user_api is not configured in remote config.txt.',
      ));
    }

    final client = HttpClient();
    try {
      final uri = Uri.parse(base + path);
      // 中文请求统一携带 lang=zh，保留接口原有查询参数。
      final language = ref.read(localePreferencesProvider).name;
      final timestamp = DateTime.now().millisecondsSinceEpoch;

      final requestUri = _isChinese
          ? uri.replace(queryParameters: {
              ...uri.queryParameters,
              'lang': language,
              't': timestamp.toString(),
              //'lang': 'zh',
            })
          : uri;
      final request = await client.openUrl(
        method,
        requestUri,
      ).timeout(const Duration(seconds: 20));
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      request.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      if (_cookie.isNotEmpty) {
        request.headers.set(HttpHeaders.cookieHeader, _cookie);
      }
      if (body != null) {
        request.add(utf8.encode(jsonEncode(body)));
      }

      final response = await request.close().timeout(const Duration(seconds: 30));
      final responseText = await utf8.decoder.bind(response).join();
      Map<String, dynamic> data;
      try {
        data = _mapOf(jsonDecode(responseText));
      } catch (_) {
        throw Exception(_t(
          '服务器返回了无法识别的数据。',
          'The server returned an invalid response.',
        ));
      }

      if (saveSessionCookie) {
        final setCookies = response.headers['set-cookie'] ?? const <String>[];
        for (final item in setCookies) {
          final match = RegExp(r'member_session=([^;]+)').firstMatch(item);
          if (match != null) {
            _cookie = 'member_session=' + match.group(1)!;
            final prefs = await SharedPreferences.getInstance();
            await prefs.setString(_cookieKey, _cookie);
            break;
          }
        }
      }

      if (path == '/api/me' && response.statusCode == 401) {
        throw const _MemberSessionExpiredException();
      }

      if (response.statusCode < 200 ||
          response.statusCode >= 300 ||
          data['success'] == false) {
        throw Exception(_errorText(data));
      }
      return data;
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _initialize() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _cookie = prefs.getString(_cookieKey) ?? '';

      if (_cookie.isNotEmpty) {
        // 先恢复本地资料，避免每次启动都请求会员接口。
        final cachedProfile = prefs.getString(_profileCacheKey);
        if (cachedProfile != null && cachedProfile.isNotEmpty) {
          try {
            final cachedData = _mapOf(jsonDecode(cachedProfile));
            final cachedUser = _mapOf(cachedData['user']);
            if (cachedUser.isNotEmpty) {
              _applyProfile(cachedUser);
            }
          } catch (error) {
            debugPrint('读取本地会员资料缓存失败：$error');
          }
        }

        final lastRefreshTime = prefs.getInt(_profileRefreshTimeKey) ?? 0;
        final refreshDue = lastRefreshTime <= 0 ||
            DateTime.now().difference(
                  DateTime.fromMillisecondsSinceEpoch(lastRefreshTime),
                ) >=
                _profileRefreshInterval;

        // 没有本地资料（旧版本升级）或缓存已超过 24 小时，才刷新一次。
        if (!_loggedIn || refreshDue) {
          try {
            await _loadProfile();
          } on _MemberSessionExpiredException {
            // 后端明确确认会话失效，才清除本地登录状态。
            await _clearSession();
          } catch (error) {
            // 网络异常、超时或服务器故障不应导致用户被强制退出。
            debugPrint('启动时刷新会员资料失败，保留本地登录状态：$error');
          }
        }
      }
    } catch (error) {
      // 本地存储读取异常也不主动删除已有会话凭证。
      debugPrint('恢复本地会员登录状态失败：$error');
    }

    // 购买并注册模式需要在注册页面展示套餐；套餐目录有本地缓存。
    if (MemberPage.purchaseRegistrationMode && !_loggedIn) {
      await _loadCatalog();
    }
    if (!mounted) return;
    setState(() => _loading = false);
  }

  Future<void> _clearSession() async {
    _cookie = '';
    _loggedIn = false;
    MemberPage.isLoggedIn = false;
    _user = {};
    _vip = {};
    //清空用户数据
    MemberPage.userId = '';
    MemberPage.userEmail = '';
    MemberPage.inviteCode = '';
    MemberPage.isVip = false;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_cookieKey);
    await prefs.remove(_profileCacheKey);
    await prefs.remove(_profileRefreshTimeKey);
  }

  // 将会员资料同步到页面状态和 App 内共享的会员参数。
  void _applyProfile(Map<String, dynamic> user) {
    _user = user;
    _vip = _mapOf(_user['vip']);
    _loggedIn = true;
    MemberPage.isLoggedIn = true;

    MemberPage.userId = (_user['account_id'] ?? '').toString();
    MemberPage.userEmail = (_user['email'] ?? '').toString();
    MemberPage.inviteCode = (_user['invite_code'] ?? '').toString();
    MemberPage.isVip = _vip['vip_active'] == true;

    MemberPage.autoProfilesUrl = Uri.parse(MemberPage.autoProfilesUrl).replace(queryParameters: {...Uri.parse(MemberPage.autoProfilesUrl).queryParameters, 'id': MemberPage.userId}).toString();
    MemberPage.manualProfileUrl = Uri.parse(MemberPage.manualProfileUrl).replace(queryParameters: {...Uri.parse(MemberPage.manualProfileUrl).queryParameters, 'id': MemberPage.userId}).toString();
    MemberPage.manualPaidProfilesUrl = Uri.parse(MemberPage.manualPaidProfilesUrl).replace(queryParameters: {...Uri.parse(MemberPage.manualPaidProfilesUrl).queryParameters, 'id': MemberPage.userId}).toString();
  }

  Future<void> _loadProfile() async {
    // /api/me 已包含 VIP 状态，只需一次请求即可恢复完整会员资料。
    final result = await _request('/api/me');
    final user = _mapOf(result['user']);
    if (user.isEmpty) {
      throw Exception(_t('服务器未返回有效的会员资料。', 'The server returned an invalid member profile.'));
    }

    _applyProfile(user);

    // 只有成功取得最新资料后才更新时间，失败时下次启动仍会重试。
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _profileCacheKey,
      jsonEncode({'user': _user}),
    );
    await prefs.setInt(
      _profileRefreshTimeKey,
      DateTime.now().millisecondsSinceEpoch,
    );
  }

  // 本地输入校验统一使用浮动提示，不触发任何后端请求。
  void _showLocalValidation(String message) {
    if (!mounted) return;
    setState(() {
      _error = '';
      _notice = '';
    });
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
      ));
  }

  // 邮箱只做基本格式校验；邮箱是否已注册仍由后端确认。
  bool _isValidEmail(String email) =>
      RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email);

  // 检查本地注册间隔。前两个账号不受限制，从第三个账号成功创建后开始计时。
  Future<bool> _canRegisterLocally() async {
    final prefs = await SharedPreferences.getInstance();
    final count = prefs.getInt(_registrationCountKey) ?? 0;
    if (count < MemberPage.registrationLimitStart) return true;

    final lastTime = prefs.getInt(_registrationLastTimeKey) ?? 0;
    if (lastTime <= 0) return true;

    final days = MemberPage.registrationLimitDays < 1
        ? 1
        : MemberPage.registrationLimitDays;
    final allowedAt = DateTime.fromMillisecondsSinceEpoch(lastTime)
        .add(Duration(days: days));
    if (DateTime.now().isBefore(allowedAt)) {
      _showLocalValidation(_t(
        '请勿频繁注册账号，您的注册次数已达到限制，请稍后再试。',
        'Please avoid frequent registrations. You have reached the registration limit. Please try again later.',
      ));
      return false;
    }
    return true;
  }

  // 只有账号真正创建成功后才计数；付款注册通过订单号避免重复计数。
  Future<void> _recordSuccessfulRegistration({String? orderNo}) async {
    final prefs = await SharedPreferences.getInstance();
    if (orderNo != null && orderNo.trim().isNotEmpty) {
      final recordedOrders =
          prefs.getStringList(_registrationOrdersKey) ?? <String>[];
      if (recordedOrders.contains(orderNo)) return;
      recordedOrders.add(orderNo);
      if (recordedOrders.length > 100) {
        recordedOrders.removeRange(0, recordedOrders.length - 100);
      }
      await prefs.setStringList(_registrationOrdersKey, recordedOrders);
    }

    final count = prefs.getInt(_registrationCountKey) ?? 0;
    final nextCount = count + 1;
    await prefs.setInt(_registrationCountKey, nextCount);
    if (nextCount >= MemberPage.registrationLimitStart) {
      await prefs.setInt(
        _registrationLastTimeKey,
        DateTime.now().millisecondsSinceEpoch,
      );
    }
  }

  Future<void> _login() async {
    if (_busy) return;
    final identifier = _identifierController.text.trim();
    final password = _loginPasswordController.text;
    if (identifier.length < 3) {
      _showLocalValidation(_t(
        '用户名、邮箱或会员 ID 至少需要 3 位。',
        'Username, email or Member ID must be at least 3 characters.',
      ));
      return;
    }
    if (password.trim().isEmpty || password.length < 6) {
      _showLocalValidation(_t(
        '密码至少需要 6 位。',
        'Password must be at least 6 characters.',
      ));
      return;
    }

    setState(() {
      _busy = true;
      _error = '';
      _notice = '';
    });
    try {
      await _request(
        '/api/login',
        method: 'POST',
        body: {
          'identifier': identifier,
          'password': password,
        },
        saveSessionCookie: true,
      );
      await _loadProfile();
      if (!mounted) return;
      setState(() {
        // 登录前创建的注册订单属于待创建的新账号，不能混入当前登录账号的付款信息。
        if (_paymentResult != null && _orderType == 'registration') {
          _pendingRegistrationPaymentResult = _paymentResult;
          _paymentResult = null;
        }
        _notice = _t('登录成功', 'Login successful.');
        _loginPasswordController.clear();
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _register() async {
    if (_busy) return;

    // 本地先检查邮箱和密码格式，只有输入基本有效时才请求后端。
    final email = _registerEmailController.text.trim();
    final password = _registerPasswordController.text;
    final confirmPassword = _confirmPasswordController.text;
    if (!await _canRegisterLocally()) return;
    if (!_isValidEmail(email)) {
      _showLocalValidation(_t('请输入有效的邮箱地址。', 'Enter a valid email address.'));
      return;
    }
    if (password.trim().isEmpty || password.length < 8 || password.length > 128) {
      _showLocalValidation(_t(
        '密码长度必须为 8 至 20 位。',
        'Password must be 8–20 characters long.',
      ));
      return;
    }

    if (password != confirmPassword) {
      _showLocalValidation(_t('两次输入的密码不一致。', 'The passwords do not match.'));
      return;
    }

    setState(() {
      _busy = true;
      _error = '';
      _notice = '';
    });
    try {
      await _request(
        '/api/register',
        method: 'POST',
        body: {
          'email': email,
          'password': password,
          'registration_mode': 'email',
          if (_inviteCodeController.text.trim().isNotEmpty)
            'invite_code': _inviteCodeController.text.trim(),
        },
      );
      await _recordSuccessfulRegistration();
      if (!mounted) return;
      setState(() {
        _showRegister = false;
        _identifierController.text = email;
        _registerPasswordController.clear();
        _confirmPasswordController.clear();
        _notice = _t(
          '注册成功，请使用邮箱和密码登录。',
          'Registration successful. Please log in with your email and password.',
        );
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _logout() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      await _request('/api/logout', method: 'POST');
    } catch (_) {
      // 即使服务端退出请求失败，也清理本地会话，避免继续使用失效 Cookie。
    }
    await _clearSession();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _orders.clear();
      _paymentResult = null;
      _notice = _t('已退出登录', 'Signed out.');
    });
  }

  Future<void> _loadCatalog({bool force = false}) async {
    if (_catalogLoading) return;
    setState(() {
      _catalogLoading = true;
      _error = '';
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      final cached = prefs.getString(_catalogCacheKey);
      if (!force && cached != null) {
        try {
          final saved = _mapOf(jsonDecode(cached));
          final savedAt = DateTime.tryParse((saved['saved_at'] ?? '').toString());
          if (savedAt != null &&
              DateTime.now().difference(savedAt) < _catalogCacheDuration) {
            _applyCatalog(saved);
            if (mounted) setState(() => _catalogLoading = false);
            return;
          }
        } catch (_) {}
      }

      final results = await Future.wait([
        _request('/api/purchase/packages'),
        _request('/api/payment/methods'),
      ]);
      final packageData = results[0];
      final methodData = results[1];
      final catalog = <String, dynamic>{
        'packages': packageData['packages'] ?? [],
        'methods': methodData['methods'] ?? [],
        'saved_at': DateTime.now().toIso8601String(),
      };
      _applyCatalog(catalog);
      await prefs.setString(_catalogCacheKey, jsonEncode(catalog));
    } catch (error) {
      if (mounted) {
        setState(() => _error = error.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => _catalogLoading = false);
    }
  }

  void _applyCatalog(Map<String, dynamic> data) {
    _packages = (data['packages'] as List? ?? [])
        .map((item) => _mapOf(item))
        .toList();
    _methods = (data['methods'] as List? ?? [])
        .map((item) => _mapOf(item))
        .toList();
    if (_packages.isNotEmpty &&
        !_packages.any((item) => item['id'].toString() == _packageId)) {
      _packageId = _packages.first['id'].toString();
    }
    if (_methods.isNotEmpty &&
        !_methods.any((item) => item['code'].toString() == _methodCode)) {
      _methodCode = _methods.first['code'].toString();
    }
    final currencies = _selectedCurrencies;
    if (!currencies.any((item) => item['code'].toString() == _currencyCode)) {
      _currencyCode = currencies.isEmpty ? null : currencies.first['code'].toString();
    }
  }

  List<Map<String, dynamic>> get _selectedCurrencies {
    final matchingMethods = _methods.where((item) =>
        item['code'].toString() == _methodCode).toList();
    if (matchingMethods.isEmpty) return [];
    final method = matchingMethods.first;
    return (method['currencies'] as List? ?? [])
        .map((item) => _mapOf(item))
        .toList();
  }

  String _paymentFieldLabel(String key) {
    if (!_isChinese) return key.replaceAll('_', ' ');
    const labels = <String, String>{
      'pay_address': '收款地址', 'address': '收款地址',
      'pay_amount': '应付金额', 'amount': '金额',
      'pay_currency': '支付币种', 'currency': '币种',
      'network': '区块链网络', 'payment_id': '支付编号',
      'payment_status': '支付状态', 'order_no': '订单号',
      'expires_at': '订单有效期', 'price_currency': '套餐计价币种',
      'actually_paid': '已支付金额', 'purchase_id': '支付编号',
      'payin_extra_id': '附加付款信息', 'memo': '备注', 'tag': '标签',
    };
    return labels[key] ?? key.replaceAll('_', ' ');
  }

  String _paymentActionText(String type) {
    if (!_isChinese) return type;
    switch (type.toLowerCase()) {
      case 'crypto':
      case 'crypto_payment': return '加密货币转账';
      case 'url':
      case 'redirect':
      case 'payment_url': return '在线付款';
      case 'qr':
      case 'qrcode':
      case 'qr_code': return '扫码付款';
      case 'address':
      case 'wallet': return '转账付款';
      default: return type.isEmpty ? '付款' : type;
    }
  }

  String _paymentFieldValue(String key, String value) {
    if (!_isChinese) return value;
    if (key == 'payment_status' || key == 'status') {
      switch (value.toLowerCase()) {
        case 'waiting':
        case 'pending': return '等待付款';
        case 'confirming': return '确认中';
        case 'confirmed': return '已确认';
        case 'sending': return '处理中';
        case 'finished':
        case 'paid': return '支付成功';
        case 'failed':
        case 'refunded': return '支付失败 / 已退款';
        case 'expired': return '已过期';
      }
    }
    return value;
  }

  Future<void> _createPayment({required bool registration}) async {
    if (_busy) return;
    if (registration && !await _canRegisterLocally()) return;
    // 校验所选套餐、支付方式和币种仍存在于本地目录中。
    final packageExists = _packages.any((item) => item['id'].toString() == _packageId);
    final methodExists = _methods.any((item) => item['code'].toString() == _methodCode);
    final currencyExists = _selectedCurrencies.any((item) => item['code'].toString() == _currencyCode);
    if (!packageExists || !methodExists || !currencyExists) {
      _showLocalValidation(_t(
        '请先选择有效的套餐、支付方式和币种。',
        'Select a valid package, payment method and currency.',
      ));
      return;
    }
    if (registration) {
      if (!RegExp(r'^\d{8}$').hasMatch(_accountIdController.text.trim())) {
        _generatePurchaseAccountId();
      }
      if (_purchasePasswordController.text.trim().isEmpty ||
          _purchasePasswordController.text.length < 8 ||
          _purchasePasswordController.text.length > 128) {
        _showLocalValidation(_t(
          '密码长度必须为 8 至 20 位。',
          'Password must be 8–20 characters long.',
        ));
        return;
      }
      if (_purchasePasswordController.text != _confirmPasswordController.text) {
        _showLocalValidation(_t('两次输入的密码不一致。', 'The passwords do not match.'));
        return;
      }
      final email = _purchaseEmailController.text.trim();
      if (email.isNotEmpty && !_isValidEmail(email)) {
        _showLocalValidation(_t('请输入有效的邮箱地址。', 'Enter a valid email address.'));
        return;
      }
    }

    setState(() {
      _busy = true;
      _error = '';
      _notice = '';
      _paymentResult = null;
    });
    try {
      final body = <String, dynamic>{
        'order_type': registration ? 'registration' : 'member',
        'method_code': _methodCode,
        'currency_code': _currencyCode,
        'package_id': _packageId,
      };
      if (registration) {
        body['account_id'] = _accountIdController.text.trim();
        body['password'] = _purchasePasswordController.text;
        if (_purchaseEmailController.text.trim().isNotEmpty) {
          body['email'] = _purchaseEmailController.text.trim();
        }
        if (_inviteCodeController.text.trim().isNotEmpty) {
          body['inviter_code'] = _inviteCodeController.text.trim();
        }
      }
      final data = await _request('/api/payment/create', method: 'POST', body: body);
      if (!mounted) return;
      setState(() {
        _orderType = registration ? 'registration' : 'member';
        _paymentResult = data;
        _purchasePasswordController.clear();
        _confirmPasswordController.clear();
        _notice = (data['message'] ?? _t('订单创建成功', 'Order created.')).toString();
      });
      // 订单付款信息渲染后，自动滚动到付款详情卡片。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final target = _paymentCardKey.currentContext;
        if (target == null) return;
        Scrollable.ensureVisible(
          target,
          duration: const Duration(milliseconds: 450),
          curve: Curves.easeInOut,
          alignment: 0.08,
        );
      });
    } catch (error) {
      if (!mounted) return;
      final message = error.toString().replaceFirst('Exception: ', '');
      if (registration &&
          (message.contains('账号 ID 已被注册') ||
              message.contains('账号 ID 正在被') ||
              message.contains('ACCOUNT_ID_TAKEN') ||
              message.contains('ACCOUNT_ID_RESERVED'))) {
        _generatePurchaseAccountId();
        setState(() => _error = _t(
          '刚生成的会员 ID 已被占用，已自动更换一个新 ID，请重新提交订单。',
          'The generated member ID is already in use. A new ID has been generated; please submit again.',
        ));
      } else {
        setState(() => _error = message);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refreshPaymentStatus() async {
    final order = _mapOf(_paymentResult?['order']);
    final orderNo = (order['order_no'] ?? '').toString();
    if (orderNo.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      final path = _orderType == 'member'
          ? '/api/member/purchase/status?order_no='
          : '/api/purchase/status?order_no=';
      final data = await _request(path + Uri.encodeQueryComponent(orderNo));
      if (!mounted) return;
      final updatedOrder = _mapOf(data['order']);
      setState(() {
        _paymentResult = {
          ...?_paymentResult,
          'order': updatedOrder,
          'payment': {
            ..._mapOf(_paymentResult?['payment']),
            ..._mapOf(data['payment']),
          },
        };
        _notice = _orderStatusText((updatedOrder['status'] ?? '').toString());
      });
      if (updatedOrder['status'] == 'paid') {
        if (_orderType == 'registration') {
          final accountId = (updatedOrder['account_id'] ??
                  _mapOf(_paymentResult?['order'])['account_id'] ??
                  _accountIdController.text)
              .toString();
          await _showRegistrationSuccessDialog(accountId, orderNo);
        } else if (_loggedIn) {
          await _loadProfile();
        }
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // 查询登录前创建的注册订单；只更新独立保存的订单，不触碰当前账号订单。
  Future<void> _refreshPendingRegistrationStatus() async {
    final saved = _pendingRegistrationPaymentResult;
    final order = _mapOf(saved?['order']);
    final orderNo = (order['order_no'] ?? '').toString();
    if (orderNo.isEmpty || _busy) return;
    setState(() { _busy = true; _error = ''; });
    try {
      final data = await _request('/api/purchase/status?order_no=' + Uri.encodeQueryComponent(orderNo));
      if (!mounted) return;
      final updatedOrder = _mapOf(data['order']);
      setState(() {
        _pendingRegistrationPaymentResult = {
          ...?saved,
          'order': updatedOrder,
          'payment': {..._mapOf(saved?['payment']), ..._mapOf(data['payment'])},
        };
        _notice = _orderStatusText((updatedOrder['status'] ?? '').toString());
      });
      if (updatedOrder['status'] == 'paid') {
        final accountId = (updatedOrder['account_id'] ?? order['account_id'] ?? '').toString();
        await _showRegistrationSuccessDialog(accountId, orderNo);
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // 已支付订单使用绿色状态标识，未支付状态沿用主题文字颜色。
  Widget _buildOrderStatus(String status) {
    final paid = status == 'paid';
    final color = paid ? Colors.green : Theme.of(context).colorScheme.onSurfaceVariant;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(paid ? Icons.check_circle_rounded : Icons.schedule_rounded, size: 18, color: color),
        const SizedBox(width: 6),
        Text(
          _t('订单状态：', 'Status: ') + _orderStatusText(status),
          style: TextStyle(color: color, fontWeight: paid ? FontWeight.w600 : FontWeight.normal),
        ),
      ],
    );
  }

  String _orderStatusText(String status) {
    switch (status) {
      case 'paid':
        return _t('订单已支付', 'Order paid.');
      case 'pending':
        return _t('等待支付中', 'Waiting for payment.');
      case 'expired':
        return _t('订单已过期', 'Order expired.');
      case 'cancelled':
        return _t('订单已取消', 'Order cancelled.');
      case 'failed':
        return _t('订单创建失败', 'Order failed.');
      default:
        return status.isEmpty ? _t('状态未知', 'Unknown status') : status;
    }
  }

  Future<void> _loadOrders() async {
    if (_ordersLoading) return;
    setState(() {
      _ordersLoading = true;
      _error = '';
    });
    try {
      final data = await _request('/api/member/purchase/orders');
      if (!mounted) return;
      setState(() {
        _orders = (data['orders'] as List? ?? [])
            .map((item) => _mapOf(item))
            .toList();
      });
    } catch (error) {
      if (mounted) setState(() => _error = error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _ordersLoading = false);
    }
  }

  Future<void> _redeem() async {
    if (_busy) return;
    final code = _redeemController.text.trim().toUpperCase();
    if (code.length <= 10 ||
        '-'.allMatches(code).length != 3 ||
        !RegExp(r'^[A-Z0-9-]+$').hasMatch(code) ||
        code.startsWith('-') ||
        code.endsWith('-') ||
        code.contains('--')) {
      _showLocalValidation(_t(
        '卡密格式不正确，请检查卡密内容。',
        'Invalid card format.',
      ));
      return;
    }
    setState(() {
      _busy = true;
      _error = '';
      _notice = '';
    });
    try {
      final data = await _request('/api/redeem', method: 'POST', body: {'code': code});
      await _loadProfile();
      if (!mounted) return;
      setState(() {
        _redeemController.clear();
        _notice = _errorText(data);
      });
    } catch (error) {
      if (mounted) setState(() => _error = error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _updateEmail() async {
    if (_busy) return;
    final email = _newEmailController.text.trim();
    if (!_isValidEmail(email)) {
      _showLocalValidation(_t('请输入有效的邮箱地址。', 'Enter a valid email address.'));
      return;
    }
    final currentEmail = (_user['email'] ?? '').toString().trim().toLowerCase();
    if (email.toLowerCase() == currentEmail) {
      _showLocalValidation(_t(
        '新邮箱不能与当前邮箱相同。',
        'The new email must be different from your current email.',
      ));
      return;
    }
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      await _request('/api/update-email', method: 'POST', body: {
        'email': email,
      });
      await _loadProfile();
      if (!mounted) return;
      setState(() {
        _showEmailTools = false;
        _notice = _t('邮箱修改成功', 'Email updated.');
      });
    } catch (error) {
      if (mounted) setState(() => _error = error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _changePassword() async {
    if (_busy) return;
    final currentPassword = _currentPasswordController.text;
    final newPassword = _newPasswordController.text;
    if (currentPassword.trim().isEmpty) {
      _showLocalValidation(_t('请输入当前密码。', 'Enter your current password.'));
      return;
    }
    if (newPassword.trim().isEmpty ||
        newPassword.length < 8 ||
        newPassword.length > 128) {
      _showLocalValidation(_t(
        '新密码长度必须为 8 至 20 位。',
        'New password must be 8–20 characters long.',
      ));
      return;
    }
    if (currentPassword == newPassword) {
      _showLocalValidation(_t(
        '新密码不能与当前密码相同。',
        'The new password must be different from the current password.',
      ));
      return;
    }
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      await _request('/api/change-password', method: 'POST', body: {
        'current_password': currentPassword,
        'new_password': newPassword,
      });
      if (!mounted) return;
      setState(() {
        _showPasswordTools = false;
        _currentPasswordController.clear();
        _newPasswordController.clear();
        _notice = _t('密码修改成功', 'Password updated.');
      });
    } catch (error) {
      if (mounted) setState(() => _error = error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // 点击绑定入口：已绑定时展示推广福利，未绑定时打开邀请码输入框。
  Future<void> _showInvitationActionDialog() async {
    if (_hasBoundInviter) {
      await _showReferralBenefitsDialog();
      return;
    }

    _bindInviterCodeController.clear();
    var localError = '';
    var submitting = false;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogBuilderContext, setDialogState) => AlertDialog(
          title: Text(_t('绑定邀请码，领取免费 VIP', 'Bind an invitation code & claim free VIP')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(_t(
                '填写好友的邀请码，绑定成功即可自动领取免费 VIP！好友也能获得邀请奖励，双方都有福利。',
                'Enter your friend’s invitation code and receive free VIP automatically after binding! Your friend also earns an invitation reward, so both of you benefit.',
              )),
              const SizedBox(height: 6),
              Text(
                _t('邀请码绑定后不能更换，请确认填写正确。', 'An invitation code cannot be changed after binding. Please check it carefully.'),
                style: Theme.of(dialogBuilderContext).textTheme.bodySmall?.copyWith(
                  color: Theme.of(dialogBuilderContext).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _bindInviterCodeController,
                autofocus: true,
                textCapitalization: TextCapitalization.characters,
                maxLength: 32,
                decoration: InputDecoration(
                  labelText: _t('邀请人邀请码', 'Inviter code'),
                  hintText: _t('请输入邀请码', 'Enter invitation code'),
                  border: const OutlineInputBorder(),
                  counterText: '',
                ),
              ),
              if (localError.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  localError,
                  style: TextStyle(color: Theme.of(dialogBuilderContext).colorScheme.error),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: submitting ? null : () => Navigator.of(dialogContext).pop(),
              child: Text(_t('取消', 'Cancel')),
            ),
            FilledButton(
              onPressed: submitting
                  ? null
                  : () async {
                      final code = _bindInviterCodeController.text.trim().toUpperCase();
                      final ownCode = (_user['invite_code'] ?? _user['account_id'] ?? '')
                          .toString()
                          .trim()
                          .toUpperCase();

                      // 空值和自己的邀请码在本地拦截，不请求后端。
                      if (code.isEmpty) {
                        setDialogState(() => localError = _t('请先填写邀请码', 'Please enter an invitation code.'));
                        return;
                      }
                      if (code == ownCode) {
                        setDialogState(() => localError = _t('不能绑定自己的邀请码', 'You cannot bind your own invitation code.'));
                        return;
                      }

                      setDialogState(() {
                        submitting = true;
                        localError = '';
                      });
                      try {
                        final result = await _request(
                          '/api/invitation/bind',
                          method: 'POST',
                          body: {'invite_code': code},
                        );
                        if (!mounted) return;
                        final boundUser = _mapOf(result['user']);
                        setState(() {
                          _user['invited_by_user_id'] =
                              boundUser['invited_by_user_id'] ?? 'bound';
                        });

                        // 绑定成功后刷新会员资料和 VIP 状态，确保奖励到账状态立即更新。
                        try {
                          await _loadProfile();
                        } catch (_) {
                          // 绑定本身已成功；资料刷新失败时保留本地绑定状态。
                        }
                        if (!mounted) return;
                        setState(() {
                          _user['invited_by_user_id'] ??= 'bound';
                        });
                        if (dialogContext.mounted) {
                          Navigator.of(dialogContext).pop();
                        }
                        ScaffoldMessenger.of(this.context).showSnackBar(
                          SnackBar(
                            content: Text(_t(
                              '恭喜！免费 VIP 奖励已自动到账，快去体验 HiYaVPN 吧！',
                              'Congratulations! Your free VIP reward has been credited automatically. Enjoy HiYaVPN!',
                            )),
                            duration: const Duration(seconds: 4),
                          ),
                        );
                      } catch (error) {
                        if (!dialogContext.mounted) return;
                        setDialogState(() {
                          submitting = false;
                          localError = error.toString().replaceFirst('Exception: ', '');
                        });
                      }
                    },
              child: submitting
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(_t('确认绑定', 'Confirm')),
            ),
          ],
        ),
      ),
    );
  }

  // 已绑定后不再提供修改入口，点击状态按钮时展示其他获取 VIP 福利的方式。
  Future<void> _showReferralBenefitsDialog() async {
    final rewardSettings = _mapOf(_user['invitation_rewards']);
    final inviterRewardDays =
        int.tryParse((rewardSettings['inviter_reward_days'] ?? 7).toString()) ?? 7;
    final inviteeRewardDays =
        int.tryParse((rewardSettings['invitee_reward_days'] ?? 3).toString()) ?? 3;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Row(
          children: [
            Icon(Icons.check_circle_rounded, color: Theme.of(context).colorScheme.primary),
            const SizedBox(width: 8),
            Expanded(child: Text(_t('已绑定邀请人', 'Inviter bound'))),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_t(
                '你的邀请关系已经绑定，无法再次更换。',
                'Your invitation link is already bound and cannot be changed.',
              )),
              const SizedBox(height: 14),
              Text(_t('还可以这样获得更多免费 VIP：', 'Here are more ways to earn free VIP:'),
                  style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 10),
              _referralBenefitItem(
                Icons.people_alt_outlined,
                _t('邀请好友', 'Invite friends'),
                _t(
                  '分享你的专属邀请码：好友绑定后自动获得 $inviteeRewardDays 天免费 VIP，你也会自动获得 $inviterRewardDays 天 VIP 奖励！邀请越多，福利越多。',
                  'Share your personal code: friends receive $inviteeRewardDays days of free VIP automatically after binding, and you receive $inviterRewardDays VIP reward days too! The more friends you invite, the more you earn.',
                ),
              ),
              const SizedBox(height: 12),
              _referralBenefitItem(
                Icons.public_rounded,
                _t('社区推广', 'Community promotion'),
                _t(
                  '在社交平台和网站论坛发布分享 HiYaVPN，或回复参与相关话题讨论，让更多人了解 HiYaVPN。（例如：X、Reddit、Facebook、Telegram、V2EX、网站、论坛等）',
                  'Share HiYaVPN on social media and online forums, or participate in relevant discussions by replying to posts to help more people discover HiYaVPN. (Examples: X, Reddit, Facebook, Telegram, V2EX, websites, and online forums.)',
                ),
              ),
              const SizedBox(height: 12),
              _referralBenefitItem(
                Icons.confirmation_number_outlined,
                _t('提交链接申请奖励', 'Submit a link for review'),
                _t(
                  '发布或回复分享内容后，复制对应的帖子或网页链接，前往「工单与客服」提交。经客服审核通过后，即可获得额外 VIP天数、VIP兑换卡密或专属节点使用权等奖励。',
                  'After sharing HiYaVPN in a post or reply, copy the post or webpage URL and submit it through "Support & Tickets". Once approved by our support team, you may receive extra VIP days, VIP redemption codes, or access to exclusive nodes as a reward.',
                ),
              ),
              const SizedBox(height: 12),
              Text(
                _t('发布或回复分享内容时，建议尽量带上自己的邀请链接或邀请码，以便确认归属。额外奖励将以客服审核结果为准。', 'When sharing HiYaVPN in a post or reply, we recommend including your invitation link or code whenever possible to help us identify the referral. Additional rewards are subject to our support team’s review.'),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
              ),
            ],
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(_t('知道了', 'Got it')),
          ),
        ],
      ),
    );
  }

  Widget _referralBenefitItem(IconData icon, String title, String description) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 20, color: colors.primary),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 3),
              Text(description, style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _copy(String value) async {
    if (value.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: value));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(_t('已复制', 'Copied'))),
    );
  }



  // 打开外部网页或支付链接。
  Future<void> _openUrl(String value) async {
    final uri = Uri.tryParse(value.trim());
    if (uri == null || !uri.hasScheme) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    bool password = false,
    TextInputType? keyboardType,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        controller: controller,
        obscureText: password,
        keyboardType: keyboardType,
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
          isDense: true,
        ),
      ),
    );
  }

  Widget _actionButton(String text, VoidCallback onPressed) {
    return SizedBox(
      width: double.infinity,
      child: FilledButton(
        onPressed: _busy ? null : onPressed,
        child: _busy
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Text(text),
      ),
    );
  }

  Widget _messageArea() {
    if (_error.isEmpty && _notice.isEmpty) return const SizedBox.shrink();
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_error.isNotEmpty)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.errorContainer,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              _error,
              style: TextStyle(color: Theme.of(context).colorScheme.onErrorContainer),
            ),
          ),
        if (_notice.isNotEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.secondaryContainer,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(_notice),
          ),
      ],
    );
  }

  // 未登录时展示会员权益介绍；不影响原有登录、注册及购买流程。
  Widget _buildAuthWelcome() {
    final colors = Theme.of(context).colorScheme;
    final theme = Theme.of(context);

    Widget benefit(IconData icon, String title, String subtitle) {
      return Expanded(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 13),
          decoration: BoxDecoration(
            color: colors.surfaceContainerLow,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: colors.outlineVariant.withValues(alpha: 0.55)),
          ),
          child: Column(
            children: [
              Icon(icon, color: colors.primary, size: 25),
              const SizedBox(height: 8),
              Text(title, textAlign: TextAlign.center,
                  style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text(subtitle, textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant)),
            ],
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(20, 22, 20, 20),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                colors.primary.withValues(alpha: 0.20),
                colors.primaryContainer.withValues(alpha: 0.58),
                colors.surface,
              ],
            ),
            border: Border.all(color: colors.primary.withValues(alpha: 0.18)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: colors.primary.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: Icon(Icons.workspace_premium_rounded,
                        color: colors.primary, size: 25),
                  ),
                  const SizedBox(width: 11),
                  Text(_t('HiYaVPN 会员中心', 'HiYaVPN Member Center'),
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.3,
                      )),
                  const Spacer(),
                  Icon(Icons.auto_awesome_rounded,
                      color: Colors.amber.shade700, size: 21),
                ],
              ),
              const SizedBox(height: 20),
              Text(
                _t('开启更优质的网络体验', 'Enjoy a better connection experience'),
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                  height: 1.2,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                _t(
                  '加入 HiYaVPN 会员，畅享 VIP 专属节点与更优质的线路服务。',
                  'Become a HiYaVPN member to enjoy VIP nodes and premium routing options.',
                ),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                  height: 1.5,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Row(
          // ListView 的子项在垂直方向是无界约束，不能使用 stretch 拉伸高度。
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            benefit(Icons.bolt_rounded, _t('VIP 专属节点', 'VIP Nodes'),
                _t('会员专享线路', 'Member access')),
            const SizedBox(width: 9),
            benefit(Icons.speed_rounded, _t('优质线路', 'Premium Routes'),
                _t('更多线路选择', 'More options')),
            const SizedBox(width: 9),
            benefit(Icons.support_agent_rounded, _t('专属支持', 'Member Support'),
                _t('使用问题协助', 'Help when needed')),
          ],
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(15),
          decoration: BoxDecoration(
            color: colors.tertiaryContainer.withValues(alpha: 0.48),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: colors.tertiary.withValues(alpha: 0.18)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.diamond_rounded, color: colors.tertiary, size: 25),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_t('需要专属节点或定制线路？', 'Need a dedicated node or custom route?'),
                        style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 5),
                    Text(
                      _t(
                        '如果你有更高的网络需求，可在登录后通过「工单与客服」联系我们，咨询专属节点及定制配置方案。',
                        'If you have specific network requirements, sign in and contact us through Support & Tickets to discuss dedicated nodes or custom configuration options.',
                      ),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                        height: 1.45,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
      ],
    );
  }

  Widget _buildAuthCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _showRegister
                  ? _t('创建账号', 'Create account')
                  : _t('会员登录', 'Member login'),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 16),
            if (!_showRegister) ...[
              _field(
                _identifierController,
                _t('邮箱 / 会员 ID', 'Email / Member ID'),
              ),
              _field(
                _loginPasswordController,
                _t('密码', 'Password'),
                password: true,
              ),
              _actionButton(_t('登录', 'Log in'), _login),
            ] else if (MemberPage.purchaseRegistrationMode) ...[
              Text(
                _t(
                  '先选择 VIP 套餐，付款成功后自动开通账号和会员。',
                  'Choose a VIP plan first. Your account and membership are activated after payment.',
                ),
              ),
              const SizedBox(height: 12),
              _buildPackageGrid(),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _accountIdController,
                      readOnly: true,
                      decoration: InputDecoration(
                        labelText: _t('自动生成的会员 ID', 'Generated member ID'),
                        border: const OutlineInputBorder(),
                        suffixIcon: IconButton(
                          tooltip: _t('重新生成 ID', 'Generate another ID'),
                          onPressed: _busy ? null : () => setState(_generatePurchaseAccountId),
                          icon: const Icon(Icons.refresh_rounded),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: _t('复制 ID', 'Copy ID'),
                    onPressed: () => _copy(_accountIdController.text),
                    icon: const Icon(Icons.copy_rounded),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.only(top: 4, bottom: 12),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    _t('付款成功后将使用此 ID 登录', 'Use this ID to log in after payment.'),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                  ),
                ),
              ),
              _field(
                _purchasePasswordController,
                _t('登录密码（至少 8 位）', 'Password (at least 8 characters)'),
                password: true,
              ),
              _field(
                _confirmPasswordController,
                _t('确认登录密码', 'Confirm password'),
                password: true,
              ),
              _field(
                _purchaseEmailController,
                _t('邮箱（可选）', 'Email (optional)'),
                keyboardType: TextInputType.emailAddress,
              ),
              _field(
                _inviteCodeController,
                _t('邀请码（可选）', 'Invitation code (optional)'),
              ),
              _buildPurchaseForm(registration: true),
            ] else ...[
              _field(
                _registerEmailController,
                _t('邮箱', 'Email'),
                keyboardType: TextInputType.emailAddress,
              ),
              _field(
                _registerPasswordController,
                _t('密码（8 至 20 位）', 'Password (8–20 characters)'),
                password: true,
              ),
              _field(
                _confirmPasswordController,
                _t('确认密码', 'Confirm password'),
                password: true,
              ),
              _field(
                _inviteCodeController,
                _t('邀请码（可选）', 'Invitation code (optional)'),
              ),
              _actionButton(_t('注册', 'Register'), _register),
            ],
            const SizedBox(height: 10),
            TextButton(
              onPressed: _busy
                  ? null
                  : () => setState(() {
                        _showRegister = !_showRegister;
                        _error = '';
                        _notice = '';
                      }),
              child: Text(
                _showRegister
                    ? _t('已有账号？返回登录', 'Already registered? Log in')
                    : _t('没有账号？立即注册', 'No account? Register'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // 解析后端提供的 VIP 到期时间；剩余天数由客户端根据该时间实时计算。
  DateTime? _parseVipExpiry(String value) {
    final raw = value.trim();
    if (raw.isEmpty) return null;
    final parsed = DateTime.tryParse(raw);
    if (parsed != null) return parsed;
    final timestamp = int.tryParse(raw);
    if (timestamp == null) return null;
    return DateTime.fromMillisecondsSinceEpoch(
      timestamp.abs() < 1000000000000 ? timestamp * 1000 : timestamp,
      isUtc: true,
    );
  }

  int? _calculateVipRemainingDays(String expiry) {
    final expiresAt = _parseVipExpiry(expiry);
    if (expiresAt == null) return null;
    final remaining = expiresAt.difference(DateTime.now());
    if (remaining.inSeconds <= 0) return 0;
    // 使用向上取整：不足完整一天时仍显示剩余 1 天。
    return (remaining.inSeconds / Duration.secondsPerDay).ceil();
  }

  String _formatVipExpiry(String value) {
    final date = _parseVipExpiry(value);
    if (date == null) return value.trim();
    final local = date.toLocal();
    String two(int number) => number.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)} ${two(local.hour)}:${two(local.minute)}';
  }

  // 按当前语言读取导航标题；缺少当前语言标题时隐藏该项目。
  String? _websiteTitle(Map<String, String> item) {
    final zh = item['zh_title']?.trim() ?? '';
    final en = item['en_title']?.trim() ?? '';
    return _isChinese
        ? (zh.isNotEmpty ? zh : null)
        : (en.isNotEmpty ? en : null);
  }

  Widget _websiteIcon(String imageUrl, {double size = 24}) {
    final url = imageUrl.trim();
    if (url.isEmpty) return Icon(Icons.language_rounded, size: size);
    return Image.network(
      url,
      width: size,
      height: size,
      fit: BoxFit.contain,
      errorBuilder: (_, __, ___) =>
          Icon(Icons.language_rounded, size: size),
    );
  }

  // 使用居中对话框展示远程网站导航，避免与套餐和支付方式的底部菜单样式重复。
  Future<void> _showWebsiteNavigation() async {
    final items = MemberPage.websiteNavigation;
    if (items.isEmpty) return;

    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (dialogContext) {
        final theme = Theme.of(dialogContext);
        final colors = theme.colorScheme;
        final screenSize = MediaQuery.sizeOf(dialogContext);
        final visibleItems = items.where((item) {
          final zh = item['zh_title']?.trim() ?? '';
          final en = item['en_title']?.trim() ?? '';
          return _isChinese ? zh.isNotEmpty : en.isNotEmpty;
        }).toList();

        return Dialog(
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 24,
            vertical: 24,
          ),
          clipBehavior: Clip.antiAlias,
          child: SizedBox(
            width: math.min(screenSize.width - 48, 560),
            height: math.min(screenSize.height * 0.76, 640),
            child: Column(
              children: [
                Container(
                  padding: const EdgeInsets.fromLTRB(20, 18, 12, 16),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        colors.primaryContainer.withValues(alpha: 0.72),
                        colors.surface,
                      ],
                    ),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: colors.primary.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Icon(
                          Icons.explore_rounded,
                          color: colors.primary,
                          size: 25,
                        ),
                      ),
                      const SizedBox(width: 13),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _t('热门网站导航', 'Popular Websites'),
                              style: theme.textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              _t('精选网站，快速访问', 'Quick access to useful websites'),
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: _t('关闭', 'Close'),
                        onPressed: () => Navigator.pop(dialogContext),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, color: colors.outlineVariant),
                Expanded(
                  child: visibleItems.isEmpty
                      ? Center(
                          child: Text(_t('暂无可用网站', 'No websites available')),
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 18),
                          itemCount: visibleItems.length,
                          itemBuilder: (context, index) {
                            final item = visibleItems[index];
                            final title = _websiteTitle(item);
                            if (title == null || title.isEmpty) {
                              return const SizedBox.shrink();
                            }

                            final url = item['url']?.trim() ?? '';
                            final image = item['img']?.trim() ?? '';

                            // 没有 url 的项目作为分类标题。
                            if (url.isEmpty) {
                              return Padding(
                                padding: const EdgeInsets.only(
                                  left: 4,
                                  top: 16,
                                  bottom: 7,
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      Icons.grid_view_rounded,
                                      size: 18,
                                      color: colors.primary,
                                    ),
                                    const SizedBox(width: 9),
                                    Expanded(
                                      child: Text(
                                        title,
                                        style: theme.textTheme.titleSmall
                                            ?.copyWith(
                                          fontWeight: FontWeight.w700,
                                          color: colors.primary,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            }

                            return Padding(
                              padding: const EdgeInsets.only(bottom: 5),
                              child: Material(
                                color: colors.surfaceContainerLow,
                                borderRadius: BorderRadius.circular(13),
                                child: ListTile(
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(13),
                                  ),
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                  ),
                                  leading: SizedBox(
                                    width: 38,
                                    height: 38,
                                    child: Center(
                                      child: _websiteIcon(image, size: 28),
                                    ),
                                  ),
                                  title: Text(
                                    title,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  trailing: Icon(
                                    Icons.open_in_new_rounded,
                                    size: 18,
                                    color: colors.onSurfaceVariant,
                                  ),
                                  onTap: () {
                                    Navigator.pop(dialogContext);
                                    _openUrl(url);
                                  },
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // 个人中心资料卡右下角的网站导航入口。
  Widget _buildWebsiteNavigationEntry(double width) {
    final colors = Theme.of(context).colorScheme;
    return SizedBox(
      width: width,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: _showWebsiteNavigation,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          decoration: BoxDecoration(
            color: colors.surfaceContainerHighest.withValues(alpha: 0.55),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              Icon(Icons.explore_rounded, size: 19, color: colors.primary),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _t('网站导航', 'Website Navigation'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      _t('常用热门网站', 'Popular & Useful Websites'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: colors.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildProfileCard() {
    final rewardSettings = _mapOf(_user['invitation_rewards']);
    final inviterRewardDays =
        int.tryParse((rewardSettings['inviter_reward_days'] ?? 7).toString()) ?? 7;
    final inviteeRewardDays =
        int.tryParse((rewardSettings['invitee_reward_days'] ?? 3).toString()) ?? 3;
    final accountId = (_user['account_id'] ?? _user['invite_code'] ?? '').toString();
    final email = (_user['email'] ?? '').toString();
    final permanent = _vip['is_permanent'] == true;
    final active = _vip['vip_active'] == true;
    final expires = (_vip['vip_expires_at'] ?? '').toString();
    final days = permanent ? null : _calculateVipRemainingDays(expires);
    final colors = Theme.of(context).colorScheme;

    Widget infoItem(IconData icon, String label, String value) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        decoration: BoxDecoration(
          color: colors.surfaceContainerHighest.withValues(alpha: 0.55),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            Icon(icon, size: 18, color: colors.primary),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  )),
                  const SizedBox(height: 3),
                  Text(value, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600)),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                CircleAvatar(
                  backgroundColor: colors.primaryContainer,
                  foregroundColor: colors.onPrimaryContainer,
                  child: const Icon(Icons.person_outline_rounded),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_t('会员账号', 'Member account'),
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        )),
                      const SizedBox(height: 2),
                      SelectableText(accountId.isEmpty ? '—' : accountId,
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.5,
                        )),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: _t('复制会员 ID', 'Copy member ID'),
                  onPressed: () => _copy(accountId),
                  icon: const Icon(Icons.copy_rounded),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: active
                      ? [colors.primaryContainer, colors.secondaryContainer]
                      : [colors.surfaceContainerHighest, colors.surfaceContainer],
                ),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: colors.outlineVariant),
              ),
              child: Row(
                children: [
                  Icon(
                    active ? Icons.verified_rounded : Icons.lock_outline_rounded,
                    size: 28,
                    color: active ? Colors.green : colors.onSurfaceVariant,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(active ? 'VIP' : _t('普通会员', 'Free member'),
                          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          )),
                        const SizedBox(height: 3),
                        Text(
                          permanent
                              ? _t('尊享永久 VIP 权益', 'Lifetime VIP membership')
                              : active
                                  ? _t('剩余天数：', 'Days remaining: ') + (days?.toString() ?? '—')
                                  : _t('开通 VIP，解锁完整权益', 'Upgrade to unlock VIP benefits'),
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                        if (expires.isNotEmpty && !permanent) ...[
                          const SizedBox(height: 4),
                          Text(
                            _t('到期时间  ', 'Expires  ') + _formatVipExpiry(expires),
                            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, constraints) {
                final itemWidth = (constraints.maxWidth - 10) / 2;
                return Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    SizedBox(
                      width: itemWidth,
                      child: infoItem(Icons.email_outlined, _t('邮箱', 'Email'),
                        email.isNotEmpty ? email : _t('未绑定', 'Not linked')),
                    ),
                    SizedBox(
                      width: itemWidth,
                      child: infoItem(Icons.people_outline_rounded,
                        _t('邀请人数', 'Invited members'),
                        (_user['total_invited'] ?? 0).toString()),
                    ),
                    SizedBox(
                      width: itemWidth,
                      child: infoItem(Icons.card_giftcard_rounded,
                        _t('邀请奖励天数', 'Reward days'),
                        (_user['total_reward_days'] ?? 0).toString()),
                    ),
                    if (MemberPage.websiteNavigation.any((item) => _websiteTitle(item) != null))
                      _buildWebsiteNavigationEntry(itemWidth),
                  ],
                );
              },
            ),
            const SizedBox(height: 14),
            // 我的邀请码：直接使用 /api/me 返回的邀请码，不额外请求后端。
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: colors.primaryContainer.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: colors.primary.withValues(alpha: 0.25),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(Icons.card_giftcard_rounded, color: colors.primary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _t('我的邀请码', 'My invitation code'),
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: _showInvitationActionDialog,
                        icon: Icon(
                          _hasBoundInviter
                              ? Icons.check_circle_rounded
                              : Icons.person_add_alt_1_rounded,
                          size: 17,
                        ),
                        label: Text(_hasBoundInviter
                            ? _t('已绑定', 'Bound')
                            : _t('绑定邀请人', 'Bind inviter')),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: SelectableText(
                          (_user['invite_code'] ?? accountId).toString().isNotEmpty
                              ? (_user['invite_code'] ?? accountId).toString()
                              : _t('暂无邀请码', 'No invitation code'),
                          style: Theme.of(context).textTheme.titleLarge?.copyWith(
                                color: colors.primary,
                                fontWeight: FontWeight.bold,
                                letterSpacing: 1.2,
                              ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: (_user['invite_code'] ?? accountId).toString().isEmpty
                              ? null
                              : () {
                                  final code = (_user['invite_code'] ?? accountId).toString();
                                  final baseUri = Uri.parse(MemberPage.invitationBaseUrl);
                                  final inviteUrl = baseUri.replace(
                                    queryParameters: {
                                      ...baseUri.queryParameters,
                                      'invite_code': code,
                                    },
                                  ).toString();
                                  _copy(inviteUrl);
                                },
                          icon: const Icon(Icons.link_rounded, size: 18),
                          label: Text(_t('复制链接', 'Copy link')),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: FilledButton.tonalIcon(
                          onPressed: (_user['invite_code'] ?? accountId).toString().isEmpty
                              ? null
                              : () => _copy((_user['invite_code'] ?? accountId).toString()),
                          icon: const Icon(Icons.copy_rounded, size: 18),
                          label: Text(_t('复制邀请码', 'Copy Code')),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    _t(
                      '🎁 邀请好友，一起畅享免费 VIP！',
                      '🎁 Invite friends and enjoy free VIP together!',
                    ),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _t(
                      '好友通过你的邀请链接注册，或手动填写你的邀请码完成绑定后，自动获得 $inviteeRewardDays 天免费 VIP；你也会获得 $inviterRewardDays 天 VIP 奖励！快把 HiYaVPN 分享给朋友吧！',
                      'Friends who register through your invitation link or manually enter your invitation code will receive $inviteeRewardDays days of free VIP, and you will earn $inviterRewardDays days of VIP rewards too. Share HiYaVPN with your friends!',
                    ),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                          height: 1.4,
                        ),
                  ),
                ],
              ),
            ),

          ],
        ),
      ),
    );
  }


  // 将邮箱、密码和退出登录操作放在个人中心列表末尾。
  Widget _buildAccountSettingsCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _t('账号设置', 'Account settings'),
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
            ),
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: () => setState(() => _showEmailTools = !_showEmailTools),
              child: Text(_t('修改 / 绑定邮箱', 'Update email')),
            ),
            if (_showEmailTools) ...[
              const SizedBox(height: 10),
              _field(_newEmailController, _t('新邮箱地址', 'New email address'),
                  keyboardType: TextInputType.emailAddress),
              _actionButton(_t('保存邮箱', 'Save email'), _updateEmail),
            ],
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: () => setState(() => _showPasswordTools = !_showPasswordTools),
              child: Text(_t('修改密码', 'Change password')),
            ),
            if (_showPasswordTools) ...[
              const SizedBox(height: 10),
              _field(_currentPasswordController, _t('当前密码', 'Current password'), password: true),
              _field(_newPasswordController, _t('新密码（至少 8 位）', 'New password (at least 8 characters)'), password: true),
              _actionButton(_t('确认修改', 'Change password'), _changePassword),
            ],
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _busy ? null : _logout,
              icon: const Icon(Icons.logout_rounded),
              label: Text(_t('退出登录', 'Log out')),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPackageGrid() {
    if (_catalogLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_packages.isEmpty) {
      return Text(_t('暂时没有可选套餐，请刷新列表。', 'No packages available. Refresh the list.'));
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = (constraints.maxWidth - 12) / 2;
        return Wrap(
          spacing: 12,
          runSpacing: 12,
          children: _packages.map((item) {
            final id = item['id'].toString();
            final selected = id == _packageId;
            final days = item['vip_days'];
            final duration = days.toString() == '0'
                ? _t('永久有效', 'Lifetime')
                : '${days.toString()}${_t(' 天', ' days')}';
            return SizedBox(
              width: width,
              child: Material(
                color: selected
                    ? Theme.of(context).colorScheme.primaryContainer
                    : Theme.of(context).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(14),
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: _busy ? null : () => setState(() => _packageId = id),
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: selected
                            ? Theme.of(context).colorScheme.primary
                            : Theme.of(context).dividerColor,
                        width: selected ? 2 : 1,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                item['name'].toString(),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontWeight: FontWeight.w600),
                              ),
                            ),
                            if (selected)
                              Icon(Icons.check_circle_rounded,
                                  size: 18, color: Theme.of(context).colorScheme.primary),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Text(
                          '\$${item['price']}',
                          style: Theme.of(context).textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.bold,
                                color: Theme.of(context).colorScheme.primary,
                              ),
                        ),
                        const SizedBox(height: 4),
                        Text(duration, style: Theme.of(context).textTheme.bodySmall),
                      ],
                    ),
                  ),
                ),
              ),
            );
          }).toList(),
        );
      },
    );
  }

  // 统一的底部选择面板：限制最大高度，选项较多时只在面板内部滚动。
  Future<String?> _showPurchaseSelection({
    required String title,
    required List<Map<String, String>> options,
    required String? selectedValue,
  }) {
    return showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        final colors = Theme.of(sheetContext).colorScheme;
        return Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(sheetContext).size.height * 0.65,
          ),
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 10),
                Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: colors.onSurfaceVariant.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 12, 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          style: Theme.of(sheetContext).textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                        ),
                      ),
                      IconButton(
                        tooltip: _t('关闭', 'Close'),
                        onPressed: () => Navigator.of(sheetContext).pop(),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                ),
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    itemCount: options.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 4),
                    itemBuilder: (context, index) {
                      final option = options[index];
                      final value = option['value'] ?? '';
                      final selected = value == selectedValue;
                      final subtitle = option['subtitle'] ?? '';
                      return Material(
                        color: selected ? colors.primaryContainer : Colors.transparent,
                        borderRadius: BorderRadius.circular(14),
                        child: ListTile(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                          title: Text(
                            option['title'] ?? value,
                            style: TextStyle(
                              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                              color: selected ? colors.onPrimaryContainer : null,
                            ),
                          ),
                          subtitle: subtitle.isEmpty
                              ? null
                              : Text(
                                  subtitle,
                                  style: TextStyle(
                                    color: selected
                                        ? colors.onPrimaryContainer.withValues(alpha: 0.8)
                                        : null,
                                  ),
                                ),
                          trailing: selected
                              ? Icon(Icons.check_circle_rounded, color: colors.primary)
                              : Icon(Icons.circle_outlined, color: colors.outlineVariant),
                          onTap: () => Navigator.of(sheetContext).pop(value),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // 选择入口统一使用表单样式，点击后打开受限高度的底部面板。
  Widget _purchaseSelector({
    required String label,
    required String value,
    required IconData icon,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: _busy ? null : onTap,
        child: InputDecorator(
          decoration: InputDecoration(
            labelText: label,
            floatingLabelBehavior: FloatingLabelBehavior.always,
            contentPadding: const EdgeInsets.fromLTRB(12, 16, 12, 16),
            border: const OutlineInputBorder(
              borderRadius: BorderRadius.all(Radius.circular(12)),
            ),
          ),
          child: Row(
            children: [
              Icon(icon, size: 20, color: Theme.of(context).colorScheme.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyLarge,
                ),
              ),
              const Icon(Icons.keyboard_arrow_down_rounded),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPurchaseForm({required bool registration}) {
    if (_catalogLoading) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (_packages.isEmpty || _methods.isEmpty) {
      return Column(
        children: [
          Text(_t('尚未取得套餐或支付方式。', 'Packages or payment methods are not loaded.')),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: _busy ? null : () => _loadCatalog(force: true),
            child: Text(_t('加载 / 刷新套餐和支付方式', 'Load / refresh packages and payment methods')),
          ),
        ],
      );
    }

    final currencies = _selectedCurrencies;
    final selectedPackage = _packages.cast<Map<String, dynamic>?>().firstWhere(
          (item) => item?['id'].toString() == _packageId,
          orElse: () => null,
        );
    final selectedMethod = _methods.cast<Map<String, dynamic>?>().firstWhere(
          (item) => item?['code'].toString() == _methodCode,
          orElse: () => null,
        );
    final selectedCurrency = currencies.cast<Map<String, dynamic>?>().firstWhere(
          (item) => item?['code'].toString() == _currencyCode,
          orElse: () => null,
        );

    String packageLabel(Map<String, dynamic>? item) {
      if (item == null) return _t('请选择 VIP 套餐', 'Choose a VIP package');
      final days = item['vip_days'];
      final duration = days.toString() == '0'
          ? _t('永久 VIP', 'Lifetime VIP')
          : days.toString() + _t(' 天', ' days');
      return item['name'].toString() + ' · ' + duration + ' · \$' + item['price'].toString();
    }

    String currencyLabel(Map<String, dynamic>? item) {
      if (item == null) return _t('请选择币种 / 网络', 'Choose currency / network');
      final name = (item['name'] ?? item['code'] ?? '').toString();
      final network = (item['network'] ?? '').toString();
      return network.isEmpty ? name : '$name · $network';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!registration) ...[
          _purchaseSelector(
            label: _t('选择 VIP 套餐', 'Choose VIP package'),
            value: packageLabel(selectedPackage),
            icon: Icons.workspace_premium_outlined,
            onTap: () async {
              final options = _packages.map((item) {
                final days = item['vip_days'];
                final duration = days.toString() == '0'
                    ? _t('永久 VIP', 'Lifetime VIP')
                    : days.toString() + _t(' 天', ' days');
                return {
                  'value': item['id'].toString(),
                  'title': item['name'].toString(),
                  'subtitle': duration + ' · \$' + item['price'].toString(),
                };
              }).toList();
              final value = await _showPurchaseSelection(
                title: _t('选择 VIP 套餐', 'Choose VIP package'),
                options: options,
                selectedValue: _packageId,
              );
              if (value != null && mounted) setState(() => _packageId = value);
            },
          ),
          const SizedBox(height: 12),
        ],
        _purchaseSelector(
          label: _t('支付方式', 'Payment method'),
          value: (selectedMethod?['name'] ?? _t('请选择支付方式', 'Choose payment method')).toString(),
          icon: Icons.account_balance_wallet_outlined,
          onTap: () async {
            final options = _methods.map((item) => {
                  'value': item['code'].toString(),
                  'title': item['name'].toString(),
                  'subtitle': (item['description'] ?? '').toString(),
                }).toList();
            final value = await _showPurchaseSelection(
              title: _t('选择支付方式', 'Choose payment method'),
              options: options,
              selectedValue: _methodCode,
            );
            if (value != null && mounted) {
              setState(() {
                _methodCode = value;
                final available = _selectedCurrencies;
                _currencyCode = available.isEmpty ? null : available.first['code'].toString();
              });
            }
          },
        ),
        const SizedBox(height: 12),
        _purchaseSelector(
          label: _t('币种 / 网络', 'Currency / network'),
          value: currencyLabel(selectedCurrency),
          icon: Icons.currency_exchange_rounded,
          onTap: currencies.isEmpty
              ? () {}
              : () async {
                  final options = currencies.map((item) {
                    final name = (item['name'] ?? item['code'] ?? '').toString();
                    final network = (item['network'] ?? '').toString();
                    return {
                      'value': item['code'].toString(),
                      'title': name,
                      'subtitle': network,
                    };
                  }).toList();
                  final value = await _showPurchaseSelection(
                    title: _t('选择币种 / 网络', 'Choose currency / network'),
                    options: options,
                    selectedValue: _currencyCode,
                  );
                  if (value != null && mounted) setState(() => _currencyCode = value);
                },
        ),
        const SizedBox(height: 12),
        _actionButton(
          registration ? _t('创建购买订单', 'Create purchase order') : _t('购买 VIP', 'Buy VIP'),
          () => _createPayment(registration: registration),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            onPressed: _busy ? null : () => _loadCatalog(force: true),
            icon: const Icon(Icons.refresh_rounded),
            label: Text(_t('刷新列表', 'Refresh')),
          ),
        ),
      ],
    );
  }

  Widget _buildPurchaseCard() {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        initiallyExpanded: _purchaseExpanded,
        onExpansionChanged: (expanded) {
          setState(() => _purchaseExpanded = expanded);
          if (expanded && _packages.isEmpty) _loadCatalog();
        },
        leading: const Icon(Icons.workspace_premium_outlined),
        title: Text(_t('购买 VIP', 'Buy VIP')),
        tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        childrenPadding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        children: [
          if (!_loggedIn && !MemberPage.purchaseRegistrationMode)
            Text(_t('普通邮箱注册模式下，请先注册并登录，再购买 VIP。', 'In email registration mode, register and log in before purchasing VIP.')),
          if (_loggedIn || MemberPage.purchaseRegistrationMode)
            _buildPurchaseForm(registration: !_loggedIn),
        ],
      ),
    );
  }

  Widget _buildRedeemCard() {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        initiallyExpanded: false,
        leading: const Icon(Icons.confirmation_number_outlined),
        title: Text(_t('卡密兑换', 'Redeem VIP card')),
        tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        childrenPadding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        children: [
          _field(_redeemController, _t('输入 VIP 卡密', 'Enter VIP card code')),
          const SizedBox(height: 12),
          _actionButton(_t('立即兑换', 'Redeem now'), _redeem),
        ],
      ),
    );
  }

  // 加载当前会员的工单列表；只在用户展开工单区域时请求。
  Future<void> _loadSupportConversations() async {
    if (_supportLoading) return;
    setState(() => _supportLoading = true);
    try {
      final data = await _request('/api/support/conversations');
      if (!mounted) return;
      setState(() {
        _supportConversations = (data['conversations'] as List? ?? [])
            .map((item) => _mapOf(item))
            .toList();
      });
    } catch (error) {
      if (mounted) _showSupportMessage(error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _supportLoading = false);
    }
  }

  void _showSupportMessage(String message) {
    if (!mounted || message.trim().isEmpty) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
      ));
  }

  // 创建工单：主题和内容由后端校验，重复待回复主题会显示后端提示。
  Future<void> _createSupportConversation() async {
    final subjectController = TextEditingController();
    final contentController = TextEditingController();
    String dialogError = '';
    bool submitting = false;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(_t('提交工单', 'Create a ticket')),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: subjectController,
                    maxLength: 120,
                    decoration: InputDecoration(
                      labelText: _t('工单主题', 'Subject'),
                      hintText: _t('简要描述你遇到的问题', 'Briefly describe the issue'),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: contentController,
                    minLines: 4,
                    maxLines: 7,
                    maxLength: 5000,
                    decoration: InputDecoration(
                      labelText: _t('问题内容', 'Message'),
                      hintText: _t('请详细描述问题，方便客服处理', 'Describe the issue in detail'),
                      alignLabelWithHint: true,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  if (dialogError.isNotEmpty)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        dialogError,
                        style: TextStyle(color: Theme.of(context).colorScheme.error),
                      ),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: submitting ? null : () => Navigator.of(dialogContext).pop(),
              child: Text(_t('取消', 'Cancel')),
            ),
            FilledButton.icon(
              onPressed: submitting ? null : () async {
                final subject = subjectController.text.trim();
                final content = contentController.text.trim();
                if (subject.isEmpty || content.isEmpty) {
                  setDialogState(() {
                    dialogError = _t('请填写工单主题和问题内容。', 'Enter a subject and message.');
                  });
                  return;
                }
                setDialogState(() {
                  submitting = true;
                  dialogError = '';
                });
                try {
                  await _request(
                    '/api/support/conversations',
                    method: 'POST',
                    body: {'subject': subject, 'content': content},
                  );
                  if (dialogContext.mounted) Navigator.of(dialogContext).pop();
                  await _loadSupportConversations();
                  _showSupportMessage(_t('工单已提交', 'Ticket submitted.'));
                } catch (error) {
                  setDialogState(() {
                    submitting = false;
                    dialogError = error.toString().replaceFirst('Exception: ', '');
                  });
                }
              },
              icon: submitting
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.send_rounded),
              label: Text(_t('提交', 'Submit')),
            ),
          ],
        ),
      ),
    );

    subjectController.dispose();
    contentController.dispose();
  }

  // 查看工单消息；聊天窗口打开期间每 30 秒自动检查客服回复。
  Future<void> _openSupportConversation(Map<String, dynamic> conversation) async {
    final id = (conversation['id'] ?? '').toString();
    if (id.isEmpty || _openingSupportId != null) return;

    // 请求详情期间锁定列表，避免连续点击打开多个窗口。
    setState(() => _openingSupportId = id);
    try {
      final detail = await _request('/api/support/conversations/${Uri.encodeComponent(id)}');
      if (!mounted) return;

      // 详情已加载，聊天窗口即将打开，立即停止列表项的加载圈。
      setState(() => _openingSupportId = null);

      final replyController = TextEditingController();
      final chatScrollController = ScrollController();
      Timer? messageRefreshTimer;
      var refreshInProgress = false;
      var messages = (detail['messages'] as List? ?? [])
          .map((item) => _mapOf(item))
          .toList();
      var sending = false;
      var dialogError = '';

      // 有新消息时滚动到底部；首次打开也定位到最新消息。
      var initialScrollScheduled = false;
      void scrollChatToBottom({bool animate = true}) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!chatScrollController.hasClients) return;
          final position = chatScrollController.position;
          if (animate) {
            chatScrollController.animateTo(
              position.maxScrollExtent,
              duration: const Duration(milliseconds: 250),
              curve: Curves.easeOut,
            );
          } else {
            chatScrollController.jumpTo(position.maxScrollExtent);
          }
        });
      }

      await showDialog<void>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, setDialogState) {
            // 首次构建聊天内容后，立即定位到最底部。
            if (!initialScrollScheduled) {
              initialScrollScheduled = true;
              scrollChatToBottom(animate: false);
            }

            // 定时器只在聊天窗口建立后启动；窗口关闭后会立即取消。
            messageRefreshTimer ??= Timer.periodic(
              const Duration(seconds: 30),
              (_) async {
                if (!dialogContext.mounted || refreshInProgress || sending) return;
                refreshInProgress = true;
                try {
                  final path = '/api/support/conversations/${Uri.encodeComponent(id)}';
                  final refreshed = await _request(path);
                  if (!dialogContext.mounted) return;

                  final updatedMessages = (refreshed['messages'] as List? ?? [])
                      .map((item) => _mapOf(item))
                      .toList();

                  // 只在检测到新的客服消息时自动滚动，避免打扰用户查看历史内容。
                  final oldMessageKeys = messages
                      .map((message) => '${message['id'] ?? message['created_at']}|${message['sender_role']}|${message['content']}')
                      .toSet();
                  final hasNewSupportReply = updatedMessages.any((message) {
                    final key = '${message['id'] ?? message['created_at']}|${message['sender_role']}|${message['content']}';
                    return message['sender_role'] == 'admin' && !oldMessageKeys.contains(key);
                  });

                  if (updatedMessages.length != messages.length ||
                      hasNewSupportReply) {
                    setDialogState(() => messages = updatedMessages);
                    if (hasNewSupportReply) {
                      scrollChatToBottom();
                    }
                  }
                } catch (error) {
                  // 自动刷新失败不打断聊天；用户仍可继续发送消息或等待下次刷新。
                  debugPrint('工单消息自动刷新失败：$error');
                } finally {
                  refreshInProgress = false;
                }
              },
            );

            return AlertDialog(
              title: Text(_t('工单详情', 'Ticket details')),
              content: SizedBox(
                width: 520,
                height: 440,
                child: Column(
                  children: [
                    Expanded(
                      child: messages.isEmpty
                          ? Center(child: Text(_t('暂无消息', 'No messages')))
                          : ListView.separated(
                              controller: chatScrollController,
                              itemCount: messages.length,
                              separatorBuilder: (_, __) => const SizedBox(height: 8),
                              itemBuilder: (context, index) {
                                final message = messages[index];
                                final isAdmin = message['sender_role'] == 'admin';
                                return Align(
                                  alignment: isAdmin ? Alignment.centerLeft : Alignment.centerRight,
                                  child: ConstrainedBox(
                                    constraints: const BoxConstraints(maxWidth: 420),
                                    child: Card(
                                      color: isAdmin
                                          ? Theme.of(context).colorScheme.surfaceContainerHighest
                                          : Theme.of(context).colorScheme.primaryContainer,
                                      child: Padding(
                                        padding: const EdgeInsets.all(12),
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(isAdmin ? _t('客服', 'Support') : _t('我', 'Me')),
                                            const SizedBox(height: 5),
                                            SelectableText((message['content'] ?? '').toString()),
                                            if ((message['created_at'] ?? '').toString().isNotEmpty) ...[
                                              const SizedBox(height: 5),
                                              Text(
                                                message['created_at'].toString(),
                                                style: Theme.of(context).textTheme.bodySmall,
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: replyController,
                      minLines: 2,
                      maxLines: 4,
                      maxLength: 5000,
                      decoration: InputDecoration(
                        hintText: _t('输入消息，回复客服…', 'Write a reply to support…'),
                        border: const OutlineInputBorder(),
                      ),
                    ),
                    if (dialogError.isNotEmpty)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          dialogError,
                          style: TextStyle(color: Theme.of(context).colorScheme.error),
                        ),
                      ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: sending ? null : () => Navigator.of(dialogContext).pop(),
                  child: Text(_t('关闭', 'Close')),
                ),
                FilledButton.icon(
                  onPressed: sending ? null : () async {
                    final content = replyController.text.trim();
                    if (content.isEmpty) {
                      setDialogState(() => dialogError = _t('请输入回复内容。', 'Enter a message first.'));
                      return;
                    }
                    setDialogState(() {
                      sending = true;
                      dialogError = '';
                    });
                    try {
                      final path = '/api/support/conversations/${Uri.encodeComponent(id)}';
                      await _request(path, method: 'POST', body: {'content': content});
                      final refreshed = await _request(path);
                      final updatedMessages = (refreshed['messages'] as List? ?? [])
                          .map((item) => _mapOf(item))
                          .toList();
                      setDialogState(() {
                        messages = updatedMessages;
                        sending = false;
                        replyController.clear();
                      });
                      scrollChatToBottom();
                    } catch (error) {
                      setDialogState(() {
                        sending = false;
                        dialogError = error.toString().replaceFirst('Exception: ', '');
                      });
                    }
                  },
                  icon: sending
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.send_rounded),
                  label: Text(_t('发送回复', 'Send reply')),
                ),
              ],
            );
          },
        ),
      );

      // 关闭窗口后只停止轮询并释放控制器，不再额外刷新工单列表。
      messageRefreshTimer?.cancel();
      replyController.dispose();
      chatScrollController.dispose();
    } catch (error) {
      _showSupportMessage(error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _openingSupportId = null);
    }
  }

  String _supportSubject(String firstMessage) {
    final match = RegExp(r'^【([^】]+)】').firstMatch(firstMessage);
    if (match != null) return match.group(1) ?? firstMessage;
    final firstLine = firstMessage.split('\n').first.trim();
    return firstLine.isEmpty ? _t('工单', 'Ticket') : firstLine;
  }

  Widget _buildSupportCard() {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        initiallyExpanded: _supportExpanded,
        onExpansionChanged: (expanded) {
          setState(() => _supportExpanded = expanded);
          if (expanded && _supportConversations.isEmpty) _loadSupportConversations();
        },
        leading: const Icon(Icons.support_agent_rounded),
        title: Text(_t('工单与客服', 'Support & Tickets')),
        subtitle: _supportConversations.isEmpty
            ? null
            : Text(_t('${_supportConversations.length} 个工单', '${_supportConversations.length} tickets')),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: [
          Align(
            alignment: Alignment.centerRight,
            child: Wrap(
              spacing: 8,
              children: [
                TextButton.icon(
                  onPressed: _supportLoading ? null : _loadSupportConversations,
                  icon: const Icon(Icons.refresh_rounded),
                  label: Text(_t('刷新', 'Refresh')),
                ),
                FilledButton.icon(
                  onPressed: _createSupportConversation,
                  icon: const Icon(Icons.add_rounded),
                  label: Text(_t('提交工单', 'New ticket')),
                ),
              ],
            ),
          ),
          if (_supportLoading)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_supportConversations.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(_t('暂无工单记录', 'No support tickets yet.')),
            )
          else
            ..._supportConversations.map((item) {
              final firstMessage = (item['first_message'] ?? '').toString();
              final lastMessage = (item['last_message'] ?? '').toString();
              final unread = int.tryParse((item['unread_count'] ?? 0).toString()) ?? 0;
              final waiting = item['last_sender_role'] != 'admin';
              final isOpening = _openingSupportId == (item['id'] ?? '').toString();
              return ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  unread > 0 ? Icons.mark_chat_unread_rounded : Icons.chat_bubble_outline_rounded,
                  color: unread > 0 ? Theme.of(context).colorScheme.primary : null,
                ),
                title: Text(_supportSubject(firstMessage), maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(
                  (waiting ? _t('等待客服回复', 'Waiting for support') : _t('客服已回复', 'Support replied')) +
                      (lastMessage.isEmpty ? '' : '\n$lastMessage'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: isOpening
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : unread > 0
                        ? Badge(label: Text(unread.toString()), child: const Icon(Icons.chevron_right_rounded))
                        : const Icon(Icons.chevron_right_rounded),
                isThreeLine: true,
                onTap: _openingSupportId != null ? null : () => _openSupportConversation(item),
              );
            }),
        ],
      ),
    );
  }

  Widget _buildOrdersCard() {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        initiallyExpanded: false,
        tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        onExpansionChanged: (expanded) {
          setState(() => _ordersExpanded = expanded);
          if (expanded && _orders.isEmpty) _loadOrders();
        },
        leading: const Icon(Icons.receipt_long_outlined),
        title: Text(_t('购买订单', 'Purchase orders')),
        childrenPadding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        children: [
          if (_ordersLoading)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator()),
            ),
          if (!_ordersLoading && _orders.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Center(child: Text(_t('暂无购买订单', 'No purchase orders'))),
            ),
          ..._orders.map((order) {
            final status = (order['status'] ?? '').toString();
            final orderNo = (order['order_no'] ?? '').toString();
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    (order['package_name'] ?? '').toString(),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: SelectableText(
                          orderNo,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                      IconButton(
                        tooltip: _t('复制订单号', 'Copy order number'),
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.copy_rounded, size: 18),
                        onPressed: () => _copy(orderNo),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          _t('金额：', 'Amount: ') +
                              '\$' +
                              (order['amount'] ?? '').toString(),
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ),
                      Text(
                        _orderStatusText(status),
                        style: TextStyle(
                          color: status == 'paid'
                              ? Colors.green
                              : Theme.of(context).colorScheme.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            );
          }),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: _ordersLoading ? null : _loadOrders,
              child: Text(_t('刷新订单', 'Refresh orders')),
            ),
          ),
        ],
      ),
    );
  }

  // 仅 Debug 测试：在本地模拟支付成功，不请求后端、不实际开通 VIP。
  Future<void> _simulatePaymentSuccessForTest() async {
    if (!kDebugMode || _paymentResult == null) return;
    final order = _mapOf(_paymentResult!['order']);
    final payment = _mapOf(_paymentResult!['payment']);
    final action = _mapOf(payment['action']);
    final orderNo = (order['order_no'] ?? '').toString();
    final accountId = (order['account_id'] ?? _accountIdController.text).toString();
    setState(() {
      _paymentResult = {
        ...?_paymentResult,
        'order': {
          ...order,
          'status': 'paid',
        },
        'payment': {
          ...payment,
          'status': 'finished',
          'payment_status': 'finished',
          'action': {
            ...action,
            'status': 'finished',
            'payment_status': 'finished',
          },
        },
      };
      _notice = _t(
        '测试模式：已在本地模拟付款成功，未向服务器确认，也未真实开通 VIP。',
        'Test mode: payment was simulated locally. The server was not notified and no VIP was activated.',
      );
    });
    if (_orderType == 'registration') {
      await _showRegistrationSuccessDialog(
        accountId,
        orderNo,
        recordRegistration: false,
      );
    }
  }

  // 注册订单付款成功后展示账号信息；同一订单只弹出一次。
  Future<void> _showRegistrationSuccessDialog(
    String accountId,
    String orderNo, {
    bool recordRegistration = true,
  }) async {
    if (accountId.trim().isEmpty ||
        (orderNo.isNotEmpty && _successDialogOrderNo == orderNo)) {
      return;
    }
    if (recordRegistration) {
      await _recordSuccessfulRegistration(orderNo: orderNo);
    }
    if (orderNo.isNotEmpty) _successDialogOrderNo = orderNo;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        final colors = Theme.of(dialogContext).colorScheme;
        return AlertDialog(
          icon: Icon(
            Icons.check_circle_rounded,
            color: Colors.green,
            size: 48,
          ),
          title: Text(_t('付款成功，账号已创建', 'Payment successful')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                _t('请保存好你的会员 ID', 'Please save your Member ID'),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 16,
                ),
                decoration: BoxDecoration(
                  color: colors.primaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: SelectableText(
                        accountId,
                        textAlign: TextAlign.center,
                        style: Theme.of(dialogContext).textTheme.headlineMedium?.copyWith(
                              color: colors.onPrimaryContainer,
                              fontWeight: FontWeight.bold,
                              letterSpacing: 1.5,
                            ),
                      ),
                    ),
                    IconButton(
                      tooltip: _t('复制会员 ID', 'Copy Member ID'),
                      onPressed: () async {
                        await Clipboard.setData(ClipboardData(text: accountId));
                        if (dialogContext.mounted) {
                          ScaffoldMessenger.of(dialogContext).showSnackBar(
                            SnackBar(content: Text(_t('会员 ID 已复制', 'Member ID copied'))),
                          );
                        }
                      },
                      icon: const Icon(Icons.copy_rounded),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Text(
                _t(
                  '以后请使用「会员 ID + 注册时设置的密码」登录。建议截图保存此 ID，并妥善保管注册密码。截图中不会显示密码。',
                  'Use your Member ID and the password you created during registration to log in next time. You can take a screenshot to save this ID. Keep your password safe; it is not shown here.',
                ),
                textAlign: TextAlign.center,
              ),
            ],
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(_t('确定', 'OK')),
            ),
          ],
        );
      },
    );

    if (!mounted) return;
    setState(() {
      _showRegister = false;
      _identifierController.text = accountId;
      _loginPasswordController.clear();
      _error = '';
      _notice = _loggedIn
          ? _t(
              '新账号已创建。请先退出当前账号，再使用上方会员 ID 和注册密码登录。',
              'Your new account is ready. Sign out of the current account, then log in with the Member ID above and your registration password.',
            )
          : _t(
              '已切换到登录界面，请使用会员 ID 和注册时设置的密码登录。',
              'Login is ready. Use your Member ID and registration password.',
            );
    });
    // 关闭成功弹窗后回到页面顶部，让用户立即看到会员登录表单。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_pageScrollController.hasClients) return;
      _pageScrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 450),
        curve: Curves.easeInOut,
      );
    });
  }

  // 登录后独立展示此前创建的注册订单，继续使用原付款链接，不重新创建订单。
  Widget _buildPendingRegistrationOrderCard() {
    final result = _pendingRegistrationPaymentResult;
    if (result == null) return const SizedBox.shrink();
    final order = _mapOf(result['order']);
    final action = _mapOf(_mapOf(result['payment'])['action']);
    final orderNo = (order['order_no'] ?? '').toString();
    final accountId = (order['account_id'] ?? '').toString();
    final status = (order['status'] ?? '').toString();
    final paymentUrl = (action['url'] ?? '').toString();
    final qrUrl = (action['qr_code'] ?? '').toString();
    return Card(
      child: ExpansionTile(
        initiallyExpanded: _pendingRegistrationExpanded,
        onExpansionChanged: (expanded) => setState(() => _pendingRegistrationExpanded = expanded),
        leading: const Icon(Icons.person_add_alt_1_outlined),
        title: Text(_t('之前创建的注册订单', 'Previous registration order')),
        subtitle: Text(_t('此订单用于创建新账号，不属于当前登录账号。', 'This order creates a new account and is not part of the account currently signed in.')),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: [
          if (orderNo.isNotEmpty) SelectableText(_t('订单号：', 'Order: ') + orderNo),
          if (accountId.isNotEmpty) SelectableText(_t('待创建会员 ID：', 'New Member ID: ') + accountId),
          if (order['package_name'] != null) Text(_t('购买套餐：', 'Package: ') + order['package_name'].toString()),
          if (order['amount'] != null) Text(_t('订单金额：', 'Amount: ') + order['amount'].toString()),
          _buildOrderStatus(status),
          const SizedBox(height: 8),
          if (qrUrl.startsWith('http'))
            OutlinedButton.icon(onPressed: () => _openUrl(qrUrl), icon: const Icon(Icons.qr_code_2_rounded), label: Text(_t('打开付款二维码', 'Open payment QR'))),
          if (paymentUrl.startsWith('http'))
            FilledButton.icon(onPressed: () => _openUrl(paymentUrl), icon: const Icon(Icons.open_in_new_rounded), label: Text(_t('继续支付此注册订单', 'Continue this registration payment'))),
          OutlinedButton.icon(onPressed: _busy ? null : _refreshPendingRegistrationStatus, icon: const Icon(Icons.refresh_rounded), label: Text(_t('查询此订单状态', 'Refresh this order status'))),
        ],
      ),
    );
  }

  Widget _buildPaymentCard() {
    if (_paymentResult == null) return const SizedBox.shrink();
    final order = _mapOf(_paymentResult!['order']);
    final payment = _mapOf(_paymentResult!['payment']);
    final action = _mapOf(payment['action']);
    final orderNo = (order['order_no'] ?? '').toString();
    final actionType = (action['type'] ?? '').toString();
    final registrationAccountId = _orderType == 'registration'
        ? (order['account_id'] ?? '').toString()
        : '';

    final values = <MapEntry<String, String>>[];
    for (final entry in action.entries) {
      if (entry.value == null || entry.value is Map || entry.value is List) continue;
      final value = entry.value.toString().trim();
      if (value.isNotEmpty && !['type', 'url', 'qr_code', 'button_text'].contains(entry.key)) {
        values.add(MapEntry(entry.key, _paymentFieldValue(entry.key, value)));
      }
    }

    return Card(
      key: _paymentCardKey,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(_t('付款信息', 'Payment details'), style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            if (orderNo.isNotEmpty) Text(_t('订单号：', 'Order: ') + orderNo),
            if (order['status'] != null)
              _buildOrderStatus(order['status'].toString()),
            if (actionType.isNotEmpty)
              Text(_t('付款方式：', 'Payment type: ') + _paymentActionText(actionType)),
            if (order['package_name'] != null)
              Text(_t('购买套餐：', 'Package: ') + order['package_name'].toString()),
            if (order['amount'] != null)
              Text(_t('订单金额：', 'Order amount: ') + '\$' + order['amount'].toString()),
            if (registrationAccountId.isNotEmpty)
              SelectableText(_t('会员 ID：', 'Member ID: ') + registrationAccountId),
            const Divider(),
            ...values.map((entry) => ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(_paymentFieldLabel(entry.key)),
                  subtitle: SelectableText(entry.value),
                  trailing: IconButton(
                    icon: const Icon(Icons.copy_rounded),
                    onPressed: () => _copy(entry.value),
                  ),
                )),
            if ((action['qr_code'] ?? '').toString().startsWith('http'))
              OutlinedButton.icon(
                onPressed: () => _openUrl(action['qr_code'].toString()),
                icon: const Icon(Icons.qr_code_2_rounded),
                label: Text(_t('打开付款二维码', 'Open payment QR')),
              ),
            if ((action['url'] ?? '').toString().startsWith('http'))
              FilledButton.icon(
                onPressed: () => _openUrl(action['url'].toString()),
                icon: const Icon(Icons.open_in_new_rounded),
                label: Text(
                  _isChinese
                      ? '前往付款'
                      : ((action['button_text'] ?? '').toString().isEmpty
                          ? 'Open payment page'
                          : action['button_text'].toString()),
                ),
              ),
            if (kDebugMode)
              OutlinedButton.icon(
                onPressed: _busy ? null : _simulatePaymentSuccessForTest,
                icon: const Icon(Icons.bug_report_rounded),
                label: Text(_t('测试：模拟付款成功', 'Test: simulate payment success')),
              ),
            OutlinedButton.icon(
              onPressed: _busy ? null : _refreshPaymentStatus,
              icon: const Icon(Icons.refresh_rounded),
              label: Text(_t('查询支付状态', 'Refresh payment status')),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // 登录、注册及已登录操作的反馈统一使用浮动提示，不占据页面顶部。
    if (!_messageSnackBarScheduled &&
        (_error.isNotEmpty || _notice.isNotEmpty)) {
      _messageSnackBarScheduled = true;
      final message = _error.isNotEmpty ? _error : _notice;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(message),
              behavior: SnackBarBehavior.floating,
            ),
          );
        setState(() {
          _error = '';
          _notice = '';
          _messageSnackBarScheduled = false;
        });
      });
    }

    return Scaffold(
      appBar: AppBar(
        centerTitle: true,
        title: Text(_t('个人中心', 'Member Center')),
        actions: [
          if (_loggedIn)
            IconButton(
              tooltip: _t('刷新会员资料', 'Refresh member profile'),
              onPressed: _busy
                  ? null
                  : () async {
                      setState(() => _busy = true);
                      try {
                        //远程配置失败时，不影响会员资料刷新
                        try {
                          await MemberPage.fetchRemoteConfig(forceRefresh: true);
                        } catch (error) {
                          debugPrint('手动更新远程配置失败');
                        }
                        

                        await _loadProfile();
                        if (mounted) setState(() => _notice = _t('资料已刷新', 'Profile refreshed.'));
                      } catch (error) {
                        if (error is _MemberSessionExpiredException) {
                          await _clearSession();
                          if (mounted) {
                            setState(() => _error = _t('登录已过期，请重新登录。', 'Your session has expired. Please log in again.'));
                          }
                        } else if (mounted) {
                          setState(() => _error = error.toString());
                        }
                      } finally {
                        if (mounted) setState(() => _busy = false);
                      }
                    },
              icon: const Icon(Icons.refresh_rounded),
            ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              controller: _pageScrollController,
              padding: const EdgeInsets.fromLTRB(0, 16, 0, 16),
              children: [
                if (_loggedIn) ...[
                  _buildProfileCard(),
                  const SizedBox(height: 12),
                  _buildPurchaseCard(),
                  const SizedBox(height: 12),
                  _buildRedeemCard(),
                  const SizedBox(height: 12),
                  _buildOrdersCard(),
                  const SizedBox(height: 12),
                  _buildSupportCard(),
                  const SizedBox(height: 12),
                  _buildAccountSettingsCard(),
                  const SizedBox(height: 12),
                ] else ...[
                  _buildAuthWelcome(),
                  _buildAuthCard(),
                ],
                _buildPendingRegistrationOrderCard(),
                _buildPaymentCard(),
                const SizedBox(height: 24),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
).hasMatch(encoded)) {
      return original;
    }

    try {
      encoded = encoded.replaceAll('-', '+').replaceAll('_', '/');
      while (encoded.length % 4 != 0) {
        encoded += '=';
      }

      final decoded = utf8.decode(
        base64Decode(encoded),
        allowMalformed: false,
      ).trim();

      if (decoded.isEmpty) return original;

      // 解码结果必须是可读文本，避免把普通字符串误判成 Base64。
      final controlCharacters = decoded.runes.where(
        (rune) => (rune < 32 && rune != 9 && rune != 10 && rune != 13) || rune == 127,
      ).length;
      if (controlCharacters > 0) return original;

      return decoded;
    } catch (error) {
      debugPrint('公告内容不是有效 Base64，按原文显示：$error');
      return original;
    }
  }

  // 比较 SemVer 版本条件，例如 <1.0.0、>=1.0.0、=1.2.0。
  // 多个条件用 | 分隔，所有条件都满足时才显示公告。
  static bool isAnnouncementVisibleForVersion(String appVersion) {
    if (announcementVersionConditions.isEmpty) return true;

    try {
      final current = Version.parse(appVersion.trim());
      for (final rawCondition in announcementVersionConditions) {
        final condition = rawCondition.trim();
        if (condition.isEmpty) continue;

        final match = RegExp(r'^(>=|<=|>|<|=)?\\s*(\\d+\\.\\d+\\.\\d+(?:-[0-9A-Za-z.-]+)?(?:\\+[0-9A-Za-z.-]+)?)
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

  // 首选域名。
  static const List<String> defaultConfigDomains = [
    'https://www.hiyavpn.com',
    'https://备用域名1.com',
    'https://备用域名2.com',
  ];

  // 获取本地缓存文件。
  static Future<File> _getConfigCacheFile() async {
    final directory = await getApplicationSupportDirectory();
    return File(p.join(directory.path, configCacheFileName));
  }

  // config.txt 中记录上次成功的域名，不额外创建缓存文件。
  static const String configDomainPrefix = '# last_domain=';

  // 读取本地缓存，并提取上次成功的域名。
  static Future<({String content, String? domain, bool isFresh})?> readConfigCache() async {
    try {
      final file = await _getConfigCacheFile();
      if (!await file.exists()) return null;

      final rawContent = await file.readAsString();
      if (rawContent.trim().isEmpty) return null;

      String? savedDomain;
      final lines = rawContent.split(RegExp(r'\r?\n'));
      final domainLineIndex = lines.indexWhere(
        (line) => line.trim().startsWith(configDomainPrefix),
      );

      if (domainLineIndex >= 0) {
        savedDomain = lines[domainLineIndex]
            .trim()
            .substring(configDomainPrefix.length)
            .trim();
        lines.removeAt(domainLineIndex);
      }

      final content = lines.join('\n').trim();
      if (content.isEmpty) return null;

      final modified = await file.lastModified();
      final age = DateTime.now().difference(modified);
      final isFresh = age < const Duration(hours: configCacheHours);

      return (
        content: content,
        domain: savedDomain?.isEmpty == true ? null : savedDomain,
        isFresh: isFresh,
      );
    } catch (error) {
      debugPrint('读取本地 config.txt 失败：$error');
      return null;
    }
  }

  // 保存配置内容，并把上次成功的域名写入同一个 config.txt。
  static Future<void> saveConfigCache(
    String content, {
    String? domain,
  }) async {
    try {
      final file = await _getConfigCacheFile();
      await file.parent.create(recursive: true);

      final savedContent = domain == null || domain.trim().isEmpty
          ? content
          : '$configDomainPrefix${normalizeConfigDomain(domain)}\n$content';

      await file.writeAsString(savedContent, flush: true);
      debugPrint('config.txt 已保存到本地：${file.path}');
    } catch (error) {
      debugPrint('保存本地 config.txt 失败：$error');
    }
  }

  // 统一域名格式，避免末尾斜杠造成重复请求。
  static String normalizeConfigDomain(String domain) {
    var value = domain.trim().replaceAll(RegExp(r'/+$'), '');
    if (!value.startsWith('http://') && !value.startsWith('https://')) {
      value = 'https://$value';
    }
    return value;
  }

  // 判断解码后的内容是否像有效的远程配置。
  static bool isValidConfigContent(String content) {
    return RegExp(
      r'<(peizi|yumin|website|app)>|show_member_center\s*={1,3}',
      caseSensitive: false,
    ).hasMatch(content);
  }

  // 自动识别 Base64 / Base64URL；不是 Base64 或解码后不像配置时保留原文。
  static String decodeConfigIfBase64(String content) {
    final original = content.trim();

    if (isValidConfigContent(original)) return original;

    var encoded = original.replaceAll(RegExp(r'\s+'), '');
    if (encoded.isEmpty ||
        !RegExp(r'^[A-Za-z0-9+/_-]*={0,2}$').hasMatch(encoded)) {
      return original;
    }

    try {
      encoded = encoded.replaceAll('-', '+').replaceAll('_', '/');
      while (encoded.length % 4 != 0) {
        encoded += '=';
      }

      final decoded = utf8.decode(
        base64Decode(encoded),
        allowMalformed: false,
      ).trim();

      return isValidConfigContent(decoded) ? decoded : original;
    } catch (error) {
      debugPrint('Base64 配置解码失败，按普通文本处理：$error');
      return original;
    }
  }

static List<String> autoDeleteTitleKeywords = [ '关键词1', '关键词2', '关键词3',]; 
static List<String> autoDeleteUrlKeywords = [ '关键词1', '关键词2', '关键词3', ];


// 域名替换规则
static List<String> domainReplacementRules = [];


// ============================================================
// 获取远程配置
// ============================================================

// 缓存本次应用启动的初始化任务，避免启动组件重建时重复请求远程配置。
static Future<bool>? _remoteConfigFuture;

static Future<bool> fetchRemoteConfig({bool forceRefresh = false}) {
  // 手动刷新时清除任务缓存，重新执行远程配置获取。
  if (forceRefresh) {
    _remoteConfigFuture = null;
  }

  return _remoteConfigFuture ??= _fetchRemoteConfig();
}

// 真正执行一次远程配置获取。
static Future<bool> _fetchRemoteConfig() async {
  // 1. 优先尝试上次成功的域名。
  final cache = await readConfigCache();
  final lastDomain = cache?.domain;

  if (lastDomain != null && lastDomain.isNotEmpty) {
    debugPrint('优先尝试上次成功的配置域名：$lastDomain');
    if (await fetchConfigFromDomain(lastDomain)) {
      return true;
    }
  }

  // 2. 上次成功域名不可用时，依次尝试默认备用域名。
  for (final domain in defaultConfigDomains) {
    final normalizedDomain = normalizeConfigDomain(domain);

    // 上一步已经尝试过的域名不重复请求。
    if (lastDomain != null &&
        normalizeConfigDomain(lastDomain) == normalizedDomain) {
      continue;
    }

    debugPrint('尝试默认备用域名：$normalizedDomain');
    if (await fetchConfigFromDomain(normalizedDomain)) {
      return true;
    }
  }

  // 3. 默认域名都失败后，再生成当前年份对应的动态域名。
  final currentYear = DateTime.now().year.toString();
  final encodedYear = base64Encode(utf8.encode(currentYear))
      .replaceAll('=', '')
      .toLowerCase();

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

  debugPrint('开始并发探测动态配置域名：$candidateDomains');

  final probeResults = await Future.wait(
    candidateDomains.map(probeRemoteDomain),
  );

  final validDomains = probeResults
      .whereType<Map<String, dynamic>>()
      .toList()
    ..sort(
      (left, right) => (left['响应时间'] as int)
          .compareTo(right['响应时间'] as int),
    );

  // 动态域名已通过 HTTPS / HTTP 的 <ok> 检测，按测速结果依次获取配置。
  for (final domainInfo in validDomains) {
    final domain = domainInfo['配置地址'] as String;
    debugPrint('尝试动态配置域名：$domain');

    if (await fetchConfigFromDomain(
      domain,
      alreadyValidated: true,
    )) {
      return true;
    }
  }


  debugPrint('所有远程配置域名均未能获取配置');
  return false;
}

// 从指定域名获取并解析 config.txt。
static Future<bool> fetchConfigFromDomain(
  String domain, {
  bool alreadyValidated = false,
}) async {
  final baseUrl = normalizeConfigDomain(domain);

  try {
    // 默认备用域名必须先通过根目录的 HTTP 200 + <ok> 检测。
    if (!alreadyValidated) {
      final rootResult = await requestRemoteText('$baseUrl/');
      if (rootResult == null ||
          rootResult['状态码'] != 200 ||
          !RegExp(r'<ok>[\s\S]*?</ok>', caseSensitive: false)
              .hasMatch(rootResult['内容'] as String)) {
        debugPrint('备用域名检测未通过：$baseUrl');
        return false;
      }
    }

    final configFileUrl = '$baseUrl/config.txt';
    debugPrint('正在获取配置：$configFileUrl');

    final requestResult = await requestRemoteText(configFileUrl);
    if (requestResult == null || requestResult['状态码'] != 200) {
      return false;
    }

    final rawContent = requestResult['内容'] as String;
    final configContent = decodeConfigIfBase64(rawContent);

    if (!isValidConfigContent(configContent)) {
      debugPrint('配置内容无效：$configFileUrl');
      return false;
    }

    // 保持原有解析逻辑不变。
    parseRemoteConfig(configContent);
    await saveConfigCache(configContent, domain: baseUrl);

    debugPrint('远程配置获取成功：$configFileUrl');
    debugPrint('自动链接：$autoProfilesUrl');
    debugPrint('手动链接：$manualProfileUrl');
    debugPrint('域名替换规则：$domainReplacementRules');

    return true;
  } catch (error, stackTrace) {
    debugPrint('获取远程配置失败：$baseUrl，$error\n$stackTrace');
    return false;
  }
}


// ============================================================
// 请求远程文本
// ============================================================

static Future<Map<String, dynamic>?> requestRemoteText(
  String requestUrl,
) async {

  final httpClient = HttpClient()
    ..connectionTimeout = const Duration(seconds: 18);

  try {

    final request = await httpClient
        .getUrl(Uri.parse(requestUrl))
        .timeout(const Duration(seconds: 18));


    final response = await request
        .close()
        .timeout(const Duration(seconds: 18));


    final responseBody = await response
        .transform(
          const Utf8Decoder(allowMalformed: true),
        )
        .join()
        .timeout(const Duration(seconds: 18));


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

// ============================================================
// 获取远程 APP 更新配置
// 从现有 config.txt 的 <app> 区块读取版本号、更新说明和各平台下载地址。
// ============================================================
@visibleForTesting
static Future<Map<String, String>?> Function()? appUpdateConfigLoaderOverrideForTesting;

static Future<Map<String, String>?> getRemoteAppUpdateConfig() async {
  final testLoader = appUpdateConfigLoaderOverrideForTesting;
  if (testLoader != null) return testLoader();
  try {
    // 更新检测时重新获取远程配置，确保使用最新的版本信息。
    await fetchRemoteConfig(forceRefresh: true);

    final cache = await readConfigCache();
    if (cache == null) {
      debugPrint('没有可用的远程配置缓存，无法检测 APP 更新');
      return null;
    }

    final appSection = getConfigSection(cache.content, 'app');
    if (appSection.isEmpty) {
      debugPrint('远程 config.txt 中没有找到 <app> 区块');
      return null;
    }

    final result = <String, String>{};

    for (final line in appSection.split(RegExp(r'\r?\n'))) {
      final text = line.trim();
      if (text.isEmpty) continue;

      final separator = text.indexOf(':');
      if (separator <= 0) continue;

      final key = text.substring(0, separator).trim();
      var value = text.substring(separator + 1).trim();

      // 去掉每条配置末尾的分号。
      if (value.endsWith(';')) {
        value = value.substring(0, value.length - 1).trim();
      }

      result[key] = value;
    }

    if ((result['版本号'] ?? '').isEmpty) {
      debugPrint('远程 APP 更新配置缺少版本号');
      return null;
    }

    debugPrint('远程 APP 更新配置读取成功：版本 ${result['版本号']}');
    return result;
  } catch (error, stackTrace) {
    debugPrint('读取远程 APP 更新配置失败：$error\n$stackTrace');
    return null;
  }
}


  // 根据当前系统读取 <app> 区块对应的平台下载地址，优先使用地址 1。
  static String getRemoteAppUpdateDownloadUrl(Map<String, String> config) {
    final platformKey = Platform.isAndroid
        ? 'Android'
        : Platform.isWindows
            ? 'Windows'
            : Platform.isIOS
                ? 'iOS'
                : Platform.isMacOS
                    ? 'macOS'
                    : Platform.isLinux
                        ? 'Linux'
                        : '';

    if (platformKey.isEmpty) return '';

    final first = (config['${platformKey}下载地址1'] ?? '').trim();
    final second = (config['${platformKey}下载地址2'] ?? '').trim();
    final selected = first.isNotEmpty ? first : second;

    final uri = Uri.tryParse(selected);
    if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http')) {
      return '';
    }
    return selected;
  }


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

  // 解析日志显示开关，未配置时默认隐藏。
  final logsValue = configContent
      .split(RegExp(r'\r?\n'))
      .map((line) => readConfigValue(line, 'showLogs'))
      .firstWhere((value) => value.isNotEmpty, orElse: () => '')
      .toLowerCase();
  showLogs = logsValue == 'true';


  // 解析注册模式，未配置时默认使用 A 普通邮箱注册。
  final registrationModeValue = configContent
      .split(RegExp(r'\r?\n'))
      .map((line) => readConfigValue(line, 'purchaseRegistrationMode'))
      .firstWhere((value) => value.isNotEmpty, orElse: () => '')
      .toLowerCase();

  purchaseRegistrationMode = registrationModeValue == 'true';

  // 解析 website：每个花括号代表一个分类标题或网站项目。
  final websiteConfig = getConfigSection(configContent, 'website');
  websiteNavigation = RegExp(r'\{([^}]*)\}')
      .allMatches(websiteConfig)
      .map((match) {
        final item = <String, String>{};
        for (final field in RegExp(
          r'(zh_title|en_title|url|img)\s*:\s*"([^"]*)"',
        ).allMatches(match.group(1) ?? '')) {
          item[field.group(1)!] = field.group(2)!;
        }
        return item;
      })
      .where((item) =>
          (item['zh_title']?.isNotEmpty == true ||
              item['en_title']?.isNotEmpty == true))
      .toList();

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
    } else if (configName == 'manualProfileUrl') {
      manualProfileUrl = configValue;
    } else if (configName == 'manualPaidProfilesUrl') {
      manualPaidProfilesUrl = configValue;      
    } else if (configName == 'user_api') {
      user_api = configValue;       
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
  debugPrint('付费配置地址：$manualPaidProfilesUrl');
}


// ============================================================
// 替换订阅链接中的域名
// 只在实际请求网络时调用
// 不修改原始保存的订阅地址
// ============================================================

static Future<String> replaceSubscriptionDomain(
  String originalUrl,
) async {

/*
  if (originalUrl.isEmpty || domainReplacementRules.isEmpty) {
    return originalUrl;
  }
*/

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

  // 原有域名规则全部替换完成后，再替换用户参数。
  //replacedUrl = replaceUserVariables(replacedUrl);
  replacedUrl = await replaceUserVariables(replacedUrl);

  return replacedUrl;
}


/// 替换用户参数。
static Future<String> replaceUserVariables(String originalUrl) async {
  // 先判断原 URL 是否包含用户参数。
  final hasUserVariables =
      originalUrl.contains('【会员') ||
      originalUrl.contains('VIP]') ||
      originalUrl.contains('【vip') ||
      originalUrl.contains('{vip}') ||
      originalUrl.contains('{id}') ||
      originalUrl.contains('{ID}') ||
      originalUrl.contains('{user_id}') ||
      originalUrl.contains('{user_email}') ||
      originalUrl.contains('{invite_code}');


  // 包含用户参数且不是 VIP，就等待用户确认。
  if (hasUserVariables && !isVip) {
    final context = rootNavKey.currentState?.overlay?.context;

    if (context != null) {
      _vipPromptShowing = true;

      try {
        await showDialog<void>(
          context: context,
          useRootNavigator: true,
          barrierDismissible: false,
          builder: (dialogContext) {
            final isChinese = Localizations.localeOf(dialogContext)
                  .languageCode == 'zh';

            return AlertDialog(
              title: Text(
                isChinese ? 'VIP 专属配置' : 'VIP Exclusive Configuration',
              ),
              content: Text(
                isChinese
                    ? '该配置仅限 VIP 会员使用，请开通 VIP 后再使用。'
                    : 'This configuration is available to VIP members only. Please upgrade to VIP to use it.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: Text(isChinese ? '确定' : 'OK'),
                ),
              ],
            );
          },


        );
      } finally {
        _vipPromptShowing = false;
      }
    }

    return '';
  }

  // VIP 正常替换用户参数。
  String result = originalUrl;
  result = result.replaceAll('{VIP}', '');
  result = result.replaceAll('{user_id}', userId);
  result = result.replaceAll('{id}', userId);
  result = result.replaceAll('{ID}', userId);
  result = result.replaceAll('{email}', userEmail);  
  result = result.replaceAll('{user_email}', userEmail);
  result = result.replaceAll('{invite_code}', inviteCode);
  result = result.replaceAll('{sjc}', DateTime.now().millisecondsSinceEpoch.toString()); // 毫秒时间戳
  result = result.replaceAll('{', '');
  result = result.replaceAll('}', '');
  result = result.replaceAll(RegExp(r'【[^】]*】'), '');
  result = result.replaceAll(RegExp(r'\[[^\]]*\]'), '');
  debugPrint("替换后地址："+result);
  return result;
}



// ============================================================
// 手动免费配置列表
// 测试地址以后只需要修改这里。
// ============================================================


// 点击主页右上角 + 号时，打开付费配置底部弹窗。
static Future<void> showManualFreeProfiles(
  BuildContext context,
) async {
   debugPrint('付费配置地址:' + manualPaidProfilesUrl);
  if (manualPaidProfilesUrl.trim().isEmpty) return;
  debugPrint('付费配置被调用');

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
    throw StateError('自动免费配置地址尚未设置');
  }

  final httpClient = ref.read(httpClientProvider);
  final isChinese = ref.read(localePreferencesProvider).name.startsWith('zh');
  final region = ref.read(ConfigOptions.region);

  try {
    // 获取远程免费配置列表；只替换实际请求地址，不改动保存的原始链接。
    final response = await httpClient.get(
      await replaceSubscriptionDomain(sourceUrl),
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
          ? '请手动添加配置，即将打开配置添加选项。'
          : 'Please add a profile manually. The profile options will open shortly.');          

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


  // ============================================================
  // 生成连接专用配置
  // 1. 获取原始配置对应的 Core 完整 JSON。
  // 2. 根据远程域名替换规则修改节点服务器地址。
  // 3. 写入固定临时文件，不修改原始配置。
  // 4. 返回临时配置文件路径。
  // ============================================================
  static Future<String> generateConnectionConfig(
    WidgetRef ref,
    String profileId,
  ) async {
    // 获取原始配置文件路径。
    final profilePathResolver = ref.read(profilePathResolverProvider);
    final originalFile = profilePathResolver.file(profileId);
  
    if (!await originalFile.exists()) {
      throw StateError('原始配置文件不存在：${originalFile.path}');
    }
  
    // 让 Core 将原始配置解析成完整 JSON。
    final core = ref.read(hiddifyCoreServiceProvider);
    final configResult = await core
        .generateFullConfigByPath(originalFile.path)
        .run();
  
    final fullConfig = configResult.match(
      (error) => throw StateError('生成 Core 完整配置失败：$error'),
      (content) => content,
    );
  
    // 解析完整 JSON。
    final Map<String, dynamic> config =
        jsonDecode(fullConfig) as Map<String, dynamic>;
  
    // 递归替换所有节点 outbound 中的 server 地址。
    void replaceNodeServers(dynamic value) {
      if (value is Map) {
        // 只处理具有 type 和 server 字段的 outbound 节点。
        if (value['type'] is String && value['server'] is String) {
          value['server'] = replaceSubscriptionDomain(
            value['server'] as String,
          );
        }
  
        // 继续处理嵌套对象。
        for (final item in value.values) {
          replaceNodeServers(item);
        }
      } else if (value is List) {
        // 继续处理数组中的对象。
        for (final item in value) {
          replaceNodeServers(item);
        }
      }
    }
  
    replaceNodeServers(config);
  
    // 获取固定临时文件，每次连接时覆盖。
    final tempFile = profilePathResolver.tempFile('connection_temp');
  
    await tempFile.parent.create(recursive: true);
  
    // 写入替换后的完整配置。
    await tempFile.writeAsString(
      const JsonEncoder.withIndent('  ').convert(config),
      flush: true,
    );
  
    debugPrint('连接临时配置已生成：${tempFile.path}');
  
    return tempFile.path;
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
    return const MemberCenterContent();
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
      MemberPage.parseRemoteConfig(
        MemberPage.decodeConfigIfBase64(cachedConfig.content),
      );

      if (cachedConfig.isFresh) {
        debugPrint('本地 config.txt 未过期，直接使用缓存。');
        setState(() {
          _checkingCache = false;
          _initialized = true;
        });
        
        await MemberPage.autoDeleteMatchingSubscriptions(ref);//自动删除配置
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
        await MemberPage.autoDeleteMatchingSubscriptions(ref);//自动删除配置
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
  final bool loginFree;
  // 会员专属节点：需要根据 userId 判断是否有使用权限。
  final bool memberExclusive;
  final bool memberIdUnlocked;

  const _ManualProfileItem.subscription(
    this.subscription, {
    this.loginFree = false,
    this.memberExclusive = false,
    this.memberIdUnlocked = false,
  }) : singleNode = null;

  const _ManualProfileItem.singleNode(
    this.singleNode, {
    this.loginFree = false,
    this.memberExclusive = false,
    this.memberIdUnlocked = false,
  }) : subscription = null;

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

  // 缓存 SVG 图标的加载任务，避免界面重建时重复请求。
  final Map<String, Future<Uint8List?>> _svgIconCache = {};

  @override
  void initState() {
    super.initState();
    _loadProfiles();
  }

  // 自动识别付费配置是普通 JSON 还是 Base64 / Base64URL 编码的 JSON。
  Map<String, dynamic> _parsePaidProfilesJson(dynamic responseData) {
    if (responseData is Map) {
      return Map<String, dynamic>.from(responseData);
    }

    final original = responseData.toString().trim();
    if (original.isEmpty) {
      throw const FormatException('付费配置内容为空');
    }

    // 优先按普通 JSON 解析。
    try {
      final decodedJson = jsonDecode(original);
      if (decodedJson is Map) {
        return Map<String, dynamic>.from(decodedJson);
      }
    } catch (_) {
      // 普通 JSON 解析失败时，再尝试 Base64。
    }

    var encoded = original.replaceAll(RegExp(r'\s+'), '');
    if (encoded.isEmpty ||
        !RegExp(r'^[A-Za-z0-9+/_=-]+$').hasMatch(encoded)) {
      throw const FormatException('付费配置既不是有效 JSON，也不是有效 Base64');
    }

    // 同时兼容标准 Base64 和 Base64URL。
    encoded = encoded.replaceAll('-', '+').replaceAll('_', '/');
    while (encoded.length % 4 != 0) {
      encoded += '=';
    }

    try {
      final decodedText = utf8.decode(
        base64Decode(encoded),
        allowMalformed: false,
      ).trim();
      final decodedJson = jsonDecode(decodedText);

      if (decodedJson is! Map) {
        throw const FormatException('Base64 解码后的内容不是 JSON 对象');
      }

      return Map<String, dynamic>.from(decodedJson);
    } catch (error) {
      throw FormatException('付费配置 Base64 解码或 JSON 解析失败：$error');
    }
  }

  // 关键词在任意语言标签中出现，即表示登录后可免费使用。
  bool _containsLoginFreeKeyword(dynamic value) {
    const keywords = ['登录可用', '限时免费', '免费使用', '免费试用'];

    if (value is String) {
      return keywords.any((keyword) => value.contains(keyword));
    }
    if (value is Map) {
      return value.values.any(_containsLoginFreeKeyword);
    }
    if (value is Iterable) {
      return value.any(_containsLoginFreeKeyword);
    }
    return false;
  }

  // 根据登录状态、配置权限判断是否显示锁图标。
  bool _isProfileLocked(
    bool loginFree, {
    bool memberExclusive = false,
    bool memberIdUnlocked = false,
  }) {
    // 会员专属节点按 userId 判断；未登录时仍沿用原来的登录锁定规则。
    if (memberExclusive) return !MemberPage.isLoggedIn || !memberIdUnlocked;
    return !MemberPage.isLoggedIn || (!loginFree && !MemberPage.isVip);
  }

  // 检查会员专属标记。单节点会递归检查 JSON 中所有 server 字段，
  // 避免 server 实际位于 outbounds 内时漏掉专属权限。
  ({bool exclusive, bool showAll, bool idMatched}) _checkMemberExclusive(
    dynamic value,
  ) {
    String collectServerText(dynamic data) {
      if (data is Map) {
        final parts = <String>[];
        for (final entry in data.entries) {
          if (entry.key.toString() == 'server' && entry.value != null) {
            parts.add(entry.value.toString());
          }
          parts.add(collectServerText(entry.value));
        }
        return parts.join(' ');
      }
      if (data is Iterable) {
        return data.map(collectServerText).join(' ');
      }
      return '';
    }

    // 传入单节点 JSON 时只检查 server 字段；传入订阅 URL 时直接检查文本。
    final text = value is Map || value is Iterable
        ? collectServerText(value)
        : value?.toString() ?? '';
    const exclusiveKeywords = ['专属', '私人', '定制'];
    final exclusive = exclusiveKeywords.any(text.contains);
    // 「全部显示」只控制列表显示，不作为解锁条件。
    final showAll = text.contains('全部显示');
    final currentUserId = MemberPage.userId.trim();
    final idMatched = currentUserId.isNotEmpty && text.contains(currentUserId);
    return (exclusive: exclusive, showAll: showAll, idMatched: idMatched);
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
      // 先恢复本地会话和 VIP 状态，保证重启 App 后权限判断正确。
      await MemberPage.restoreCachedMemberStatus();

      final url = MemberPage.manualPaidProfilesUrl;
      final response = await ref
          .read(httpClientProvider)
          .get(url)
          .timeout(const Duration(seconds: 45));

      if (response.statusCode != 200) {
        throw Exception('HTTP \${response.statusCode}');
      }

      // 自动识别普通 JSON、Base64 和 Base64URL 格式。
      final json = _parsePaidProfilesJson(response.data);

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
          final memberRule = _checkMemberExclusive(sublink);
          // 「全部显示」只控制列表可见性；没有匹配当前 userId 时仍保持锁定。
          if (memberRule.exclusive &&
              !(memberRule.showAll || memberRule.idMatched)) {
            continue;
          }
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
              _ManualProfileItem.subscription(
                profile,
                loginFree: _containsLoginFreeKeyword(item['tags']),
                memberExclusive: memberRule.exclusive,
                memberIdUnlocked: memberRule.idMatched,
              ),
            );
          }
          continue;
        }

        // 单节点项目：「全部显示」只控制列表可见性；解锁仍必须匹配当前 userId。
        // 递归检查单节点 JSON 内所有 server 字段（包括 outbounds[].server）。
        final memberRule = _checkMemberExclusive(item);
        if (memberRule.exclusive &&
            !(memberRule.showAll || memberRule.idMatched)) {
          continue;
        }
        final rawOutbounds = item['outbounds'];
        if (rawOutbounds is List && rawOutbounds.isNotEmpty) {
          final hasTag = rawOutbounds.any(
            (outbound) =>
                outbound is Map &&
                outbound['tag'] != null &&
                outbound['tag'].toString().trim().isNotEmpty,
          );

          if (hasTag) {
            final nodeTag = rawOutbounds
                .whereType<Map>()
                .map((outbound) => outbound['tag']?.toString().trim() ?? '')
                .firstWhere((tag) => tag.isNotEmpty, orElse: () => '');

            loadedProfiles.add(
              _ManualProfileItem.singleNode(
                item,
                loginFree: _containsLoginFreeKeyword(nodeTag),
                memberExclusive: memberRule.exclusive,
                memberIdUnlocked: memberRule.idMatched,
              ),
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
        final isChinese = Localizations.localeOf(context).languageCode == 'zh';
        _error = isChinese
            ? '获取配置失败\n(请检查当前网络或代理连接后重试。)'
            : 'Failed to get configuration';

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

  // 下载 SVG 图标数据；网络请求失败时返回 null。
  Future<Uint8List?> _loadSvgIcon(String url) {
    return _svgIconCache.putIfAbsent(url, () async {
      try {
        final response = await ref.read(httpClientProvider).get<List<int>>(
              url,
              responseType: ResponseType.bytes,
            );
        final data = response.data;
        if (response.statusCode == 200 && data != null && data.isNotEmpty) {
          return Uint8List.fromList(data);
        }
      } catch (error) {
        debugPrint('加载 SVG 图标失败：$url，$error');
      }
      return null;
    });
  }

  // 加载远程图片，失败时回退到对应默认图标。
  Widget _buildRemoteIcon(String? iconUrl, IconData fallback) {
    const size = 34.0;
    if (iconUrl == null) return Icon(fallback, size: size);

    final extension = Uri.tryParse(iconUrl)?.path.toLowerCase().split('.').last ?? '';
    if (extension == 'svg') {
      return FutureBuilder<Uint8List?>(
        future: _loadSvgIcon(iconUrl),
        builder: (context, snapshot) {
          final bytes = snapshot.data;
          if (snapshot.connectionState != ConnectionState.done ||
              bytes == null ||
              bytes.isEmpty) {
            return Icon(fallback, size: size);
          }
          return SvgPicture.memory(
            bytes,
            width: size,
            height: size,
            fit: BoxFit.contain,
          );
        },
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

  // 登录可用配置未登录时显示提示，不执行配置添加。
  Future<void> _showLoginRequiredMessage() async {
    final isChinese =
        ref.read(localePreferencesProvider).name.startsWith('zh');

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(isChinese ? '请先登录' : 'Login required'),
        content: Text(
          isChinese
              ? '请先登录会员账号，然后再使用此配置。'
              : 'Please log in to your account before using this profile.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(isChinese ? '知道了' : 'OK'),
          ),
        ],
      ),
    );
  }

  // 未开通 VIP 时显示提示，不执行配置添加。
  Future<void> _showVipRequiredMessage() async {
    final isChinese =
        ref.read(localePreferencesProvider).name.startsWith('zh');

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(isChinese ? 'VIP 会员专属' : 'VIP Members Only'),
        content: Text(
          isChinese
              ? '该配置仅限 VIP 会员使用，请开通 VIP 后再添加。'
              : 'This profile is available to VIP members only. Please become a VIP member to use it.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(isChinese ? '知道了' : 'OK'),
          ),
        ],
      ),
    );
  }

  // 会员专属节点没有匹配 userId 时，提示用户该节点不属于当前账号。
  void _showMemberIdRequiredMessage() {
    final isChinese = Localizations.localeOf(context).languageCode == 'zh';
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            isChinese ? '该配置为指定会员专属配置，当前账号暂无使用权限。如需开通，请联系客服购买。' : 'This is an exclusive member profile and your account does not have access. Please contact customer support to purchase access.',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  // 专属定制配置：先展示远程 consent 说明，用户确认后再检查当前账号 ID。
  void _showCustomProfileContactMessage() {
    final isChinese = Localizations.localeOf(context).languageCode == 'zh';
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            isChinese
                ? '该配置为专属定制配置，如有需要，请联系客服定制后再使用。'
                : 'This is a VIP custom configuration. If you need it, please contact customer support to request customization before using it.',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  // 统一处理付费配置点击：先检查登录；订阅专属配置可先展示 consent，再检查账号 ID。
  void _handlePaidProfileTap({
    required bool loginFree,
    required Future<void> Function() addProfile,
    bool memberExclusive = false,
    bool memberIdUnlocked = false,
    bool memberIdCheckAfterConsent = false,
    bool vipCheckAfterConsent = false,
  }) {
    if (!MemberPage.isLoggedIn) {
      _showLoginRequiredMessage();
      return;
    }
    if (memberExclusive && !memberIdUnlocked) {
      if (memberIdCheckAfterConsent) {
        addProfile();
        return;
      }
      _showMemberIdRequiredMessage();
      return;
    }
    if (!loginFree && !MemberPage.isVip && !vipCheckAfterConsent) {
      _showVipRequiredMessage();
      return;
    }
    addProfile();
  }

  // 订阅卡片沿用原 FreeBtn 的样式和点击逻辑，并增加远程图标。
  Widget _buildSubscriptionCard(
    FreeProfile profile, {
    required bool loginFree,
    bool memberExclusive = false,
    bool memberIdUnlocked = false,
  }) {
    final locale = ref.watch(localePreferencesProvider);
    final isFa = locale.name == AppLocale.fa.name;
    final title = isFa ? profile.title.fa : profile.title.en;
    final tags = isFa ? profile.tags.fa : profile.tags.en;
    final parsedTitle = _parseIconTitle(title);
    final theme = Theme.of(context);

    return Material(
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: () => _handlePaidProfileTap(
          loginFree: loginFree,
          memberExclusive: memberExclusive,
          memberIdUnlocked: memberIdUnlocked,
          memberIdCheckAfterConsent: memberExclusive,
          vipCheckAfterConsent: true,
          addProfile: () => _addSubscriptionProfile(
            profile,
            checkMemberIdAfterConsent: memberExclusive,
            memberIdUnlocked: memberIdUnlocked,
            checkVipAfterConsent: !loginFree,
          ),
        ),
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
              // 未满足当前配置权限时，在卡片右侧显示锁图标。
              if (_isProfileLocked(
                loginFree,
                memberExclusive: memberExclusive,
                memberIdUnlocked: memberIdUnlocked,
              ))
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: Icon(
                    !MemberPage.isLoggedIn && loginFree
                        ? Icons.lock_open
                        : Icons.lock_outline,
                    size: 20,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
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
  Future<void> _addSubscriptionProfile(
    FreeProfile profile, {
    bool checkMemberIdAfterConsent = false,
    bool memberIdUnlocked = false,
    bool checkVipAfterConsent = false,
  }) async {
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

    // 专属定制配置先展示 consent；用户确认后，若当前账号没有匹配 ID，则提示联系客服。
    if (checkMemberIdAfterConsent && !memberIdUnlocked) {
      _showCustomProfileContactMessage();
      return;
    }

    // 付费订阅先展示 consent；用户确认后再检查 VIP 权限。
    if (checkVipAfterConsent && !MemberPage.isVip) {
      await _showVipRequiredMessage();
      return;
    }

    final isChinese = ref.read(localePreferencesProvider).name.startsWith('zh');
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        insetPadding: EdgeInsets.zero,
        contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        content: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            ),
            const SizedBox(width: 14),
            Text(isChinese ? '正在添加……' : 'Adding...'),
          ],
        ),
      ),
    );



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

      // 与其他订阅配置保持一致，直接使用原版 addManual 添加流程。
      await ref.read(addProfileNotifierProvider.notifier).addManual(
            url: profile.sublink,
            userOverride: userOverride,
          ).timeout(const Duration(seconds: 30));
    } catch (error, stackTrace) {
      debugPrint('添加付费订阅失败：$error\n$stackTrace');
      if (error is TimeoutException && mounted) {
        ref.read(inAppNotificationControllerProvider).showErrorToast(
          isChinese ? '添加超时，请检查网络后重试。' : 'Adding timed out. Please check your network and try again.',
        );
      }
    } finally {
      if (mounted) {
        Navigator.of(context, rootNavigator: true).pop();
      }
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
    /*
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(isChinese ? '正在添加……' : 'Adding...'),
      ),
    );
    */
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        insetPadding: EdgeInsets.zero,
        contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        content: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            ),
            const SizedBox(width: 14),
            Text(isChinese ? '正在添加……' : 'Adding...'),
          ],
        ),
      ),
    );


    try {
      await ref.read(addProfileNotifierProvider.notifier).addConfig(
            jsonEncode(node),
            name: name,
          ).timeout(const Duration(seconds: 30));
    } catch (error, stackTrace) {
      debugPrint('添加付费单节点失败：$error\n$stackTrace');
      if (error is TimeoutException && mounted) {
        ref.read(inAppNotificationControllerProvider).showErrorToast(
          isChinese ? '添加超时，请检查网络后重试。' : 'Adding timed out. Please check your network and try again.',
        );
      }
    } finally {
      if (mounted) {
        Navigator.of(context, rootNavigator: true).pop();
      }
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
                          return _buildSubscriptionCard(
                            item.subscription!,
                            loginFree: item.loginFree,
                            memberExclusive: item.memberExclusive,
                            memberIdUnlocked: item.memberIdUnlocked,
                          );
                        }

                        // 单节点显示 tag 名称，点击后走 addConfig。
                        final node = item.singleNode!;
                        return Card(
                          margin: EdgeInsets.zero,
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: () => _handlePaidProfileTap(
                              loginFree: item.loginFree,
                              memberExclusive: item.memberExclusive,
                              memberIdUnlocked: item.memberIdUnlocked,
                              addProfile: () => _addSingleNode(node),
                            ),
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
                                  // 未满足当前配置权限时，在卡片右侧显示锁图标。
                                  if (_isProfileLocked(
                                    item.loginFree,
                                    memberExclusive: item.memberExclusive,
                                    memberIdUnlocked: item.memberIdUnlocked,
                                  ))
                                    Padding(
                                      padding: const EdgeInsets.only(left: 8),
                                      child: Icon(
                                        !MemberPage.isLoggedIn && item.loginFree
                                            ? Icons.lock_open
                                            : Icons.lock_outline,
                                        size: 20,
                                        color: theme.colorScheme.onSurfaceVariant,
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






// ============================================================
// 会员中心完整功能
// 登录、注册、VIP、动态支付方式、订单、卡密、账号资料。
// 所有会员 API 请求统一从 MemberPage.user_api 读取地址。
// ============================================================

class MemberCenterContent extends ConsumerStatefulWidget {
  const MemberCenterContent({super.key});

  @override
  ConsumerState<MemberCenterContent> createState() => _MemberCenterContentState();
}

class _MemberSessionExpiredException implements Exception {
  const _MemberSessionExpiredException();

  @override
  String toString() => 'Member session expired';
}

class _MemberCenterContentState extends ConsumerState<MemberCenterContent> with WidgetsBindingObserver {
  static const String _cookieKey = 'member_session_cookie';
  static const String _profileCacheKey = 'member_profile_cache';
  static const String _profileRefreshTimeKey = 'member_profile_refresh_time';
  static const Duration _profileRefreshInterval = Duration(hours: 24);
  static const String _catalogCacheKey = 'member_catalog_cache';
  static const Duration _catalogCacheDuration = Duration(hours: 1);
  static const String _registrationCountKey = 'member_local_registration_count';
  static const String _registrationLastTimeKey = 'member_local_registration_last_time';
  static const String _registrationOrdersKey = 'member_local_registration_orders';

  // 页面不等待会员接口：先显示登录/注册入口，资料在后台验证。
  bool _loading = false;
  bool _busy = false;
  bool _loggedIn = false;
  bool _showRegister = false;
  bool _purchaseExpanded = false;
  bool _ordersExpanded = false;
  bool _ordersLoading = false;
  // 工单与客服：默认折叠，展开时才请求后端。
  bool _supportExpanded = false;
  bool _supportLoading = false;
  List<Map<String, dynamic>> _supportConversations = [];
  String? _openingSupportId;
  bool _supportWasAway = false;
  bool _supportRefreshScheduled = false;
  bool _catalogLoading = false;
  bool _showPasswordTools = false;
  bool _showEmailTools = false;

  String _cookie = '';
  String _error = '';
  String _notice = '';
  bool _messageSnackBarScheduled = false;
  String _orderType = 'member';
  String _successDialogOrderNo = '';

  Map<String, dynamic> _user = {};
  Map<String, dynamic> _vip = {};
  Map<String, dynamic>? _paymentResult;
  // 未登录时创建、登录后仍未完成的注册订单，独立于当前账号的会员订单展示。
  Map<String, dynamic>? _pendingRegistrationPaymentResult;
  bool _pendingRegistrationExpanded = false;

  List<Map<String, dynamic>> _packages = [];
  List<Map<String, dynamic>> _methods = [];
  List<Map<String, dynamic>> _orders = [];

  String? _packageId;
  String? _methodCode;
  String? _currencyCode;

  final GlobalKey _paymentCardKey = GlobalKey();
  final ScrollController _pageScrollController = ScrollController();
  final _identifierController = TextEditingController();
  final _loginPasswordController = TextEditingController();
  final _registerEmailController = TextEditingController();
  final _registerPasswordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();
  final _accountIdController = TextEditingController();
  final _purchaseEmailController = TextEditingController();
  final _purchasePasswordController = TextEditingController();
  final _inviteCodeController = TextEditingController();
  final _bindInviterCodeController = TextEditingController();
  final _redeemController = TextEditingController();
  final _newEmailController = TextEditingController();
  final _currentPasswordController = TextEditingController();
  final _newPasswordController = TextEditingController();

  bool get _isChinese =>
      ref.read(localePreferencesProvider).name.startsWith('zh');

  String _t(String zh, String en) => _isChinese ? zh : en;

  bool get _hasBoundInviter =>
      (_user['invited_by_user_id'] ?? '').toString().trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _generatePurchaseAccountId();
    _initialize();
  }

  // 从其他页面返回个人中心时，如果工单区域仍展开，则刷新列表。
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final isCurrent =
        (ModalRoute.of(context)?.isCurrent ?? true) && TickerMode.of(context);
    if (!isCurrent) {
      _supportWasAway = true;
      return;
    }

    if (_supportWasAway) {
      _supportWasAway = false;
      if (_loggedIn && _supportExpanded && !_supportRefreshScheduled) {
        _supportRefreshScheduled = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _supportRefreshScheduled = false;
          if (mounted &&
              _loggedIn &&
              _supportExpanded &&
              (ModalRoute.of(context)?.isCurrent ?? true)) {
            _loadSupportConversations();
          }
        });
      }
    }
  }

  // 从后台返回前台时触发一次本地重建，按当前时间重新计算 VIP 剩余天数，不请求后端。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted && _loggedIn) {
      setState(() {});
    }
  }

  // 本地生成 8 位数字账号 ID，不额外请求后端。
  void _generatePurchaseAccountId() {
    final random = math.Random.secure();
    _accountIdController.text =
        (10000000 + random.nextInt(90000000)).toString();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _identifierController.dispose();
    _loginPasswordController.dispose();
    _registerEmailController.dispose();
    _registerPasswordController.dispose();
    _confirmPasswordController.dispose();
    _accountIdController.dispose();
    _purchaseEmailController.dispose();
    _purchasePasswordController.dispose();
    _inviteCodeController.dispose();
    _bindInviterCodeController.dispose();
    _redeemController.dispose();
    _newEmailController.dispose();
    _currentPasswordController.dispose();
    _newPasswordController.dispose();
    _pageScrollController.dispose();
    super.dispose();
  }

  Map<String, dynamic> _mapOf(dynamic value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    return <String, dynamic>{};
  }

  String _errorText(dynamic data) {
    final map = _mapOf(data);
    final message = (map['message'] ?? '').toString().trim();
    final detail = (map['detail'] ?? '').toString().trim();
    if (message.isEmpty && detail.isEmpty) {
      return _t('请求失败，请稍后重试', 'Request failed. Please try again.');
    }
    if (detail.isEmpty || detail == message) return message.isEmpty ? detail : message;
    if (message.isEmpty) return detail;
    return message + '\n' + detail;
  }

  Future<Map<String, dynamic>> _request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? body,
    bool saveSessionCookie = false,
  }) async {
    final base = MemberPage.user_api.trim().replaceFirst(RegExp(r'/+$'), '');
    if (base.isEmpty) {
      throw Exception(_t(
        '尚未配置 user_api，请先在远程 config.txt 中设置 API 地址。',
        'user_api is not configured in remote config.txt.',
      ));
    }

    final client = HttpClient();
    try {
      final uri = Uri.parse(base + path);
      // 中文请求统一携带 lang=zh，保留接口原有查询参数。
      final language = ref.read(localePreferencesProvider).name;
      final timestamp = DateTime.now().millisecondsSinceEpoch;

      final requestUri = _isChinese
          ? uri.replace(queryParameters: {
              ...uri.queryParameters,
              'lang': language,
              't': timestamp.toString(),
              //'lang': 'zh',
            })
          : uri;
      final request = await client.openUrl(
        method,
        requestUri,
      ).timeout(const Duration(seconds: 20));
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      request.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      if (_cookie.isNotEmpty) {
        request.headers.set(HttpHeaders.cookieHeader, _cookie);
      }
      if (body != null) {
        request.add(utf8.encode(jsonEncode(body)));
      }

      final response = await request.close().timeout(const Duration(seconds: 30));
      final responseText = await utf8.decoder.bind(response).join();
      Map<String, dynamic> data;
      try {
        data = _mapOf(jsonDecode(responseText));
      } catch (_) {
        throw Exception(_t(
          '服务器返回了无法识别的数据。',
          'The server returned an invalid response.',
        ));
      }

      if (saveSessionCookie) {
        final setCookies = response.headers['set-cookie'] ?? const <String>[];
        for (final item in setCookies) {
          final match = RegExp(r'member_session=([^;]+)').firstMatch(item);
          if (match != null) {
            _cookie = 'member_session=' + match.group(1)!;
            final prefs = await SharedPreferences.getInstance();
            await prefs.setString(_cookieKey, _cookie);
            break;
          }
        }
      }

      if (path == '/api/me' && response.statusCode == 401) {
        throw const _MemberSessionExpiredException();
      }

      if (response.statusCode < 200 ||
          response.statusCode >= 300 ||
          data['success'] == false) {
        throw Exception(_errorText(data));
      }
      return data;
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _initialize() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _cookie = prefs.getString(_cookieKey) ?? '';

      if (_cookie.isNotEmpty) {
        // 先恢复本地资料，避免每次启动都请求会员接口。
        final cachedProfile = prefs.getString(_profileCacheKey);
        if (cachedProfile != null && cachedProfile.isNotEmpty) {
          try {
            final cachedData = _mapOf(jsonDecode(cachedProfile));
            final cachedUser = _mapOf(cachedData['user']);
            if (cachedUser.isNotEmpty) {
              _applyProfile(cachedUser);
            }
          } catch (error) {
            debugPrint('读取本地会员资料缓存失败：$error');
          }
        }

        final lastRefreshTime = prefs.getInt(_profileRefreshTimeKey) ?? 0;
        final refreshDue = lastRefreshTime <= 0 ||
            DateTime.now().difference(
                  DateTime.fromMillisecondsSinceEpoch(lastRefreshTime),
                ) >=
                _profileRefreshInterval;

        // 没有本地资料（旧版本升级）或缓存已超过 24 小时，才刷新一次。
        if (!_loggedIn || refreshDue) {
          try {
            await _loadProfile();
          } on _MemberSessionExpiredException {
            // 后端明确确认会话失效，才清除本地登录状态。
            await _clearSession();
          } catch (error) {
            // 网络异常、超时或服务器故障不应导致用户被强制退出。
            debugPrint('启动时刷新会员资料失败，保留本地登录状态：$error');
          }
        }
      }
    } catch (error) {
      // 本地存储读取异常也不主动删除已有会话凭证。
      debugPrint('恢复本地会员登录状态失败：$error');
    }

    // 购买并注册模式需要在注册页面展示套餐；套餐目录有本地缓存。
    if (MemberPage.purchaseRegistrationMode && !_loggedIn) {
      await _loadCatalog();
    }
    if (!mounted) return;
    setState(() => _loading = false);
  }

  Future<void> _clearSession() async {
    _cookie = '';
    _loggedIn = false;
    MemberPage.isLoggedIn = false;
    _user = {};
    _vip = {};
    //清空用户数据
    MemberPage.userId = '';
    MemberPage.userEmail = '';
    MemberPage.inviteCode = '';
    MemberPage.isVip = false;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_cookieKey);
    await prefs.remove(_profileCacheKey);
    await prefs.remove(_profileRefreshTimeKey);
  }

  // 将会员资料同步到页面状态和 App 内共享的会员参数。
  void _applyProfile(Map<String, dynamic> user) {
    _user = user;
    _vip = _mapOf(_user['vip']);
    _loggedIn = true;
    MemberPage.isLoggedIn = true;

    MemberPage.userId = (_user['account_id'] ?? '').toString();
    MemberPage.userEmail = (_user['email'] ?? '').toString();
    MemberPage.inviteCode = (_user['invite_code'] ?? '').toString();
    MemberPage.isVip = _vip['vip_active'] == true;

    MemberPage.autoProfilesUrl = Uri.parse(MemberPage.autoProfilesUrl).replace(queryParameters: {...Uri.parse(MemberPage.autoProfilesUrl).queryParameters, 'id': MemberPage.userId}).toString();
    MemberPage.manualProfileUrl = Uri.parse(MemberPage.manualProfileUrl).replace(queryParameters: {...Uri.parse(MemberPage.manualProfileUrl).queryParameters, 'id': MemberPage.userId}).toString();
    MemberPage.manualPaidProfilesUrl = Uri.parse(MemberPage.manualPaidProfilesUrl).replace(queryParameters: {...Uri.parse(MemberPage.manualPaidProfilesUrl).queryParameters, 'id': MemberPage.userId}).toString();
  }

  Future<void> _loadProfile() async {
    // /api/me 已包含 VIP 状态，只需一次请求即可恢复完整会员资料。
    final result = await _request('/api/me');
    final user = _mapOf(result['user']);
    if (user.isEmpty) {
      throw Exception(_t('服务器未返回有效的会员资料。', 'The server returned an invalid member profile.'));
    }

    _applyProfile(user);

    // 只有成功取得最新资料后才更新时间，失败时下次启动仍会重试。
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _profileCacheKey,
      jsonEncode({'user': _user}),
    );
    await prefs.setInt(
      _profileRefreshTimeKey,
      DateTime.now().millisecondsSinceEpoch,
    );
  }

  // 本地输入校验统一使用浮动提示，不触发任何后端请求。
  void _showLocalValidation(String message) {
    if (!mounted) return;
    setState(() {
      _error = '';
      _notice = '';
    });
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
      ));
  }

  // 邮箱只做基本格式校验；邮箱是否已注册仍由后端确认。
  bool _isValidEmail(String email) =>
      RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email);

  // 检查本地注册间隔。前两个账号不受限制，从第三个账号成功创建后开始计时。
  Future<bool> _canRegisterLocally() async {
    final prefs = await SharedPreferences.getInstance();
    final count = prefs.getInt(_registrationCountKey) ?? 0;
    if (count < MemberPage.registrationLimitStart) return true;

    final lastTime = prefs.getInt(_registrationLastTimeKey) ?? 0;
    if (lastTime <= 0) return true;

    final days = MemberPage.registrationLimitDays < 1
        ? 1
        : MemberPage.registrationLimitDays;
    final allowedAt = DateTime.fromMillisecondsSinceEpoch(lastTime)
        .add(Duration(days: days));
    if (DateTime.now().isBefore(allowedAt)) {
      _showLocalValidation(_t(
        '请勿频繁注册账号，您的注册次数已达到限制，请稍后再试。',
        'Please avoid frequent registrations. You have reached the registration limit. Please try again later.',
      ));
      return false;
    }
    return true;
  }

  // 只有账号真正创建成功后才计数；付款注册通过订单号避免重复计数。
  Future<void> _recordSuccessfulRegistration({String? orderNo}) async {
    final prefs = await SharedPreferences.getInstance();
    if (orderNo != null && orderNo.trim().isNotEmpty) {
      final recordedOrders =
          prefs.getStringList(_registrationOrdersKey) ?? <String>[];
      if (recordedOrders.contains(orderNo)) return;
      recordedOrders.add(orderNo);
      if (recordedOrders.length > 100) {
        recordedOrders.removeRange(0, recordedOrders.length - 100);
      }
      await prefs.setStringList(_registrationOrdersKey, recordedOrders);
    }

    final count = prefs.getInt(_registrationCountKey) ?? 0;
    final nextCount = count + 1;
    await prefs.setInt(_registrationCountKey, nextCount);
    if (nextCount >= MemberPage.registrationLimitStart) {
      await prefs.setInt(
        _registrationLastTimeKey,
        DateTime.now().millisecondsSinceEpoch,
      );
    }
  }

  Future<void> _login() async {
    if (_busy) return;
    final identifier = _identifierController.text.trim();
    final password = _loginPasswordController.text;
    if (identifier.length < 3) {
      _showLocalValidation(_t(
        '用户名、邮箱或会员 ID 至少需要 3 位。',
        'Username, email or Member ID must be at least 3 characters.',
      ));
      return;
    }
    if (password.trim().isEmpty || password.length < 6) {
      _showLocalValidation(_t(
        '密码至少需要 6 位。',
        'Password must be at least 6 characters.',
      ));
      return;
    }

    setState(() {
      _busy = true;
      _error = '';
      _notice = '';
    });
    try {
      await _request(
        '/api/login',
        method: 'POST',
        body: {
          'identifier': identifier,
          'password': password,
        },
        saveSessionCookie: true,
      );
      await _loadProfile();
      if (!mounted) return;
      setState(() {
        // 登录前创建的注册订单属于待创建的新账号，不能混入当前登录账号的付款信息。
        if (_paymentResult != null && _orderType == 'registration') {
          _pendingRegistrationPaymentResult = _paymentResult;
          _paymentResult = null;
        }
        _notice = _t('登录成功', 'Login successful.');
        _loginPasswordController.clear();
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _register() async {
    if (_busy) return;

    // 本地先检查邮箱和密码格式，只有输入基本有效时才请求后端。
    final email = _registerEmailController.text.trim();
    final password = _registerPasswordController.text;
    final confirmPassword = _confirmPasswordController.text;
    if (!await _canRegisterLocally()) return;
    if (!_isValidEmail(email)) {
      _showLocalValidation(_t('请输入有效的邮箱地址。', 'Enter a valid email address.'));
      return;
    }
    if (password.trim().isEmpty || password.length < 8 || password.length > 128) {
      _showLocalValidation(_t(
        '密码长度必须为 8 至 20 位。',
        'Password must be 8–20 characters long.',
      ));
      return;
    }

    if (password != confirmPassword) {
      _showLocalValidation(_t('两次输入的密码不一致。', 'The passwords do not match.'));
      return;
    }

    setState(() {
      _busy = true;
      _error = '';
      _notice = '';
    });
    try {
      await _request(
        '/api/register',
        method: 'POST',
        body: {
          'email': email,
          'password': password,
          'registration_mode': 'email',
          if (_inviteCodeController.text.trim().isNotEmpty)
            'invite_code': _inviteCodeController.text.trim(),
        },
      );
      await _recordSuccessfulRegistration();
      if (!mounted) return;
      setState(() {
        _showRegister = false;
        _identifierController.text = email;
        _registerPasswordController.clear();
        _confirmPasswordController.clear();
        _notice = _t(
          '注册成功，请使用邮箱和密码登录。',
          'Registration successful. Please log in with your email and password.',
        );
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _logout() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      await _request('/api/logout', method: 'POST');
    } catch (_) {
      // 即使服务端退出请求失败，也清理本地会话，避免继续使用失效 Cookie。
    }
    await _clearSession();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _orders.clear();
      _paymentResult = null;
      _notice = _t('已退出登录', 'Signed out.');
    });
  }

  Future<void> _loadCatalog({bool force = false}) async {
    if (_catalogLoading) return;
    setState(() {
      _catalogLoading = true;
      _error = '';
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      final cached = prefs.getString(_catalogCacheKey);
      if (!force && cached != null) {
        try {
          final saved = _mapOf(jsonDecode(cached));
          final savedAt = DateTime.tryParse((saved['saved_at'] ?? '').toString());
          if (savedAt != null &&
              DateTime.now().difference(savedAt) < _catalogCacheDuration) {
            _applyCatalog(saved);
            if (mounted) setState(() => _catalogLoading = false);
            return;
          }
        } catch (_) {}
      }

      final results = await Future.wait([
        _request('/api/purchase/packages'),
        _request('/api/payment/methods'),
      ]);
      final packageData = results[0];
      final methodData = results[1];
      final catalog = <String, dynamic>{
        'packages': packageData['packages'] ?? [],
        'methods': methodData['methods'] ?? [],
        'saved_at': DateTime.now().toIso8601String(),
      };
      _applyCatalog(catalog);
      await prefs.setString(_catalogCacheKey, jsonEncode(catalog));
    } catch (error) {
      if (mounted) {
        setState(() => _error = error.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => _catalogLoading = false);
    }
  }

  void _applyCatalog(Map<String, dynamic> data) {
    _packages = (data['packages'] as List? ?? [])
        .map((item) => _mapOf(item))
        .toList();
    _methods = (data['methods'] as List? ?? [])
        .map((item) => _mapOf(item))
        .toList();
    if (_packages.isNotEmpty &&
        !_packages.any((item) => item['id'].toString() == _packageId)) {
      _packageId = _packages.first['id'].toString();
    }
    if (_methods.isNotEmpty &&
        !_methods.any((item) => item['code'].toString() == _methodCode)) {
      _methodCode = _methods.first['code'].toString();
    }
    final currencies = _selectedCurrencies;
    if (!currencies.any((item) => item['code'].toString() == _currencyCode)) {
      _currencyCode = currencies.isEmpty ? null : currencies.first['code'].toString();
    }
  }

  List<Map<String, dynamic>> get _selectedCurrencies {
    final matchingMethods = _methods.where((item) =>
        item['code'].toString() == _methodCode).toList();
    if (matchingMethods.isEmpty) return [];
    final method = matchingMethods.first;
    return (method['currencies'] as List? ?? [])
        .map((item) => _mapOf(item))
        .toList();
  }

  String _paymentFieldLabel(String key) {
    if (!_isChinese) return key.replaceAll('_', ' ');
    const labels = <String, String>{
      'pay_address': '收款地址', 'address': '收款地址',
      'pay_amount': '应付金额', 'amount': '金额',
      'pay_currency': '支付币种', 'currency': '币种',
      'network': '区块链网络', 'payment_id': '支付编号',
      'payment_status': '支付状态', 'order_no': '订单号',
      'expires_at': '订单有效期', 'price_currency': '套餐计价币种',
      'actually_paid': '已支付金额', 'purchase_id': '支付编号',
      'payin_extra_id': '附加付款信息', 'memo': '备注', 'tag': '标签',
    };
    return labels[key] ?? key.replaceAll('_', ' ');
  }

  String _paymentActionText(String type) {
    if (!_isChinese) return type;
    switch (type.toLowerCase()) {
      case 'crypto':
      case 'crypto_payment': return '加密货币转账';
      case 'url':
      case 'redirect':
      case 'payment_url': return '在线付款';
      case 'qr':
      case 'qrcode':
      case 'qr_code': return '扫码付款';
      case 'address':
      case 'wallet': return '转账付款';
      default: return type.isEmpty ? '付款' : type;
    }
  }

  String _paymentFieldValue(String key, String value) {
    if (!_isChinese) return value;
    if (key == 'payment_status' || key == 'status') {
      switch (value.toLowerCase()) {
        case 'waiting':
        case 'pending': return '等待付款';
        case 'confirming': return '确认中';
        case 'confirmed': return '已确认';
        case 'sending': return '处理中';
        case 'finished':
        case 'paid': return '支付成功';
        case 'failed':
        case 'refunded': return '支付失败 / 已退款';
        case 'expired': return '已过期';
      }
    }
    return value;
  }

  Future<void> _createPayment({required bool registration}) async {
    if (_busy) return;
    if (registration && !await _canRegisterLocally()) return;
    // 校验所选套餐、支付方式和币种仍存在于本地目录中。
    final packageExists = _packages.any((item) => item['id'].toString() == _packageId);
    final methodExists = _methods.any((item) => item['code'].toString() == _methodCode);
    final currencyExists = _selectedCurrencies.any((item) => item['code'].toString() == _currencyCode);
    if (!packageExists || !methodExists || !currencyExists) {
      _showLocalValidation(_t(
        '请先选择有效的套餐、支付方式和币种。',
        'Select a valid package, payment method and currency.',
      ));
      return;
    }
    if (registration) {
      if (!RegExp(r'^\d{8}$').hasMatch(_accountIdController.text.trim())) {
        _generatePurchaseAccountId();
      }
      if (_purchasePasswordController.text.trim().isEmpty ||
          _purchasePasswordController.text.length < 8 ||
          _purchasePasswordController.text.length > 128) {
        _showLocalValidation(_t(
          '密码长度必须为 8 至 20 位。',
          'Password must be 8–20 characters long.',
        ));
        return;
      }
      if (_purchasePasswordController.text != _confirmPasswordController.text) {
        _showLocalValidation(_t('两次输入的密码不一致。', 'The passwords do not match.'));
        return;
      }
      final email = _purchaseEmailController.text.trim();
      if (email.isNotEmpty && !_isValidEmail(email)) {
        _showLocalValidation(_t('请输入有效的邮箱地址。', 'Enter a valid email address.'));
        return;
      }
    }

    setState(() {
      _busy = true;
      _error = '';
      _notice = '';
      _paymentResult = null;
    });
    try {
      final body = <String, dynamic>{
        'order_type': registration ? 'registration' : 'member',
        'method_code': _methodCode,
        'currency_code': _currencyCode,
        'package_id': _packageId,
      };
      if (registration) {
        body['account_id'] = _accountIdController.text.trim();
        body['password'] = _purchasePasswordController.text;
        if (_purchaseEmailController.text.trim().isNotEmpty) {
          body['email'] = _purchaseEmailController.text.trim();
        }
        if (_inviteCodeController.text.trim().isNotEmpty) {
          body['inviter_code'] = _inviteCodeController.text.trim();
        }
      }
      final data = await _request('/api/payment/create', method: 'POST', body: body);
      if (!mounted) return;
      setState(() {
        _orderType = registration ? 'registration' : 'member';
        _paymentResult = data;
        _purchasePasswordController.clear();
        _confirmPasswordController.clear();
        _notice = (data['message'] ?? _t('订单创建成功', 'Order created.')).toString();
      });
      // 订单付款信息渲染后，自动滚动到付款详情卡片。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final target = _paymentCardKey.currentContext;
        if (target == null) return;
        Scrollable.ensureVisible(
          target,
          duration: const Duration(milliseconds: 450),
          curve: Curves.easeInOut,
          alignment: 0.08,
        );
      });
    } catch (error) {
      if (!mounted) return;
      final message = error.toString().replaceFirst('Exception: ', '');
      if (registration &&
          (message.contains('账号 ID 已被注册') ||
              message.contains('账号 ID 正在被') ||
              message.contains('ACCOUNT_ID_TAKEN') ||
              message.contains('ACCOUNT_ID_RESERVED'))) {
        _generatePurchaseAccountId();
        setState(() => _error = _t(
          '刚生成的会员 ID 已被占用，已自动更换一个新 ID，请重新提交订单。',
          'The generated member ID is already in use. A new ID has been generated; please submit again.',
        ));
      } else {
        setState(() => _error = message);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refreshPaymentStatus() async {
    final order = _mapOf(_paymentResult?['order']);
    final orderNo = (order['order_no'] ?? '').toString();
    if (orderNo.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      final path = _orderType == 'member'
          ? '/api/member/purchase/status?order_no='
          : '/api/purchase/status?order_no=';
      final data = await _request(path + Uri.encodeQueryComponent(orderNo));
      if (!mounted) return;
      final updatedOrder = _mapOf(data['order']);
      setState(() {
        _paymentResult = {
          ...?_paymentResult,
          'order': updatedOrder,
          'payment': {
            ..._mapOf(_paymentResult?['payment']),
            ..._mapOf(data['payment']),
          },
        };
        _notice = _orderStatusText((updatedOrder['status'] ?? '').toString());
      });
      if (updatedOrder['status'] == 'paid') {
        if (_orderType == 'registration') {
          final accountId = (updatedOrder['account_id'] ??
                  _mapOf(_paymentResult?['order'])['account_id'] ??
                  _accountIdController.text)
              .toString();
          await _showRegistrationSuccessDialog(accountId, orderNo);
        } else if (_loggedIn) {
          await _loadProfile();
        }
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // 查询登录前创建的注册订单；只更新独立保存的订单，不触碰当前账号订单。
  Future<void> _refreshPendingRegistrationStatus() async {
    final saved = _pendingRegistrationPaymentResult;
    final order = _mapOf(saved?['order']);
    final orderNo = (order['order_no'] ?? '').toString();
    if (orderNo.isEmpty || _busy) return;
    setState(() { _busy = true; _error = ''; });
    try {
      final data = await _request('/api/purchase/status?order_no=' + Uri.encodeQueryComponent(orderNo));
      if (!mounted) return;
      final updatedOrder = _mapOf(data['order']);
      setState(() {
        _pendingRegistrationPaymentResult = {
          ...?saved,
          'order': updatedOrder,
          'payment': {..._mapOf(saved?['payment']), ..._mapOf(data['payment'])},
        };
        _notice = _orderStatusText((updatedOrder['status'] ?? '').toString());
      });
      if (updatedOrder['status'] == 'paid') {
        final accountId = (updatedOrder['account_id'] ?? order['account_id'] ?? '').toString();
        await _showRegistrationSuccessDialog(accountId, orderNo);
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // 已支付订单使用绿色状态标识，未支付状态沿用主题文字颜色。
  Widget _buildOrderStatus(String status) {
    final paid = status == 'paid';
    final color = paid ? Colors.green : Theme.of(context).colorScheme.onSurfaceVariant;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(paid ? Icons.check_circle_rounded : Icons.schedule_rounded, size: 18, color: color),
        const SizedBox(width: 6),
        Text(
          _t('订单状态：', 'Status: ') + _orderStatusText(status),
          style: TextStyle(color: color, fontWeight: paid ? FontWeight.w600 : FontWeight.normal),
        ),
      ],
    );
  }

  String _orderStatusText(String status) {
    switch (status) {
      case 'paid':
        return _t('订单已支付', 'Order paid.');
      case 'pending':
        return _t('等待支付中', 'Waiting for payment.');
      case 'expired':
        return _t('订单已过期', 'Order expired.');
      case 'cancelled':
        return _t('订单已取消', 'Order cancelled.');
      case 'failed':
        return _t('订单创建失败', 'Order failed.');
      default:
        return status.isEmpty ? _t('状态未知', 'Unknown status') : status;
    }
  }

  Future<void> _loadOrders() async {
    if (_ordersLoading) return;
    setState(() {
      _ordersLoading = true;
      _error = '';
    });
    try {
      final data = await _request('/api/member/purchase/orders');
      if (!mounted) return;
      setState(() {
        _orders = (data['orders'] as List? ?? [])
            .map((item) => _mapOf(item))
            .toList();
      });
    } catch (error) {
      if (mounted) setState(() => _error = error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _ordersLoading = false);
    }
  }

  Future<void> _redeem() async {
    if (_busy) return;
    final code = _redeemController.text.trim().toUpperCase();
    if (code.length <= 10 ||
        '-'.allMatches(code).length != 3 ||
        !RegExp(r'^[A-Z0-9-]+$').hasMatch(code) ||
        code.startsWith('-') ||
        code.endsWith('-') ||
        code.contains('--')) {
      _showLocalValidation(_t(
        '卡密格式不正确，请检查卡密内容。',
        'Invalid card format.',
      ));
      return;
    }
    setState(() {
      _busy = true;
      _error = '';
      _notice = '';
    });
    try {
      final data = await _request('/api/redeem', method: 'POST', body: {'code': code});
      await _loadProfile();
      if (!mounted) return;
      setState(() {
        _redeemController.clear();
        _notice = _errorText(data);
      });
    } catch (error) {
      if (mounted) setState(() => _error = error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _updateEmail() async {
    if (_busy) return;
    final email = _newEmailController.text.trim();
    if (!_isValidEmail(email)) {
      _showLocalValidation(_t('请输入有效的邮箱地址。', 'Enter a valid email address.'));
      return;
    }
    final currentEmail = (_user['email'] ?? '').toString().trim().toLowerCase();
    if (email.toLowerCase() == currentEmail) {
      _showLocalValidation(_t(
        '新邮箱不能与当前邮箱相同。',
        'The new email must be different from your current email.',
      ));
      return;
    }
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      await _request('/api/update-email', method: 'POST', body: {
        'email': email,
      });
      await _loadProfile();
      if (!mounted) return;
      setState(() {
        _showEmailTools = false;
        _notice = _t('邮箱修改成功', 'Email updated.');
      });
    } catch (error) {
      if (mounted) setState(() => _error = error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _changePassword() async {
    if (_busy) return;
    final currentPassword = _currentPasswordController.text;
    final newPassword = _newPasswordController.text;
    if (currentPassword.trim().isEmpty) {
      _showLocalValidation(_t('请输入当前密码。', 'Enter your current password.'));
      return;
    }
    if (newPassword.trim().isEmpty ||
        newPassword.length < 8 ||
        newPassword.length > 128) {
      _showLocalValidation(_t(
        '新密码长度必须为 8 至 20 位。',
        'New password must be 8–20 characters long.',
      ));
      return;
    }
    if (currentPassword == newPassword) {
      _showLocalValidation(_t(
        '新密码不能与当前密码相同。',
        'The new password must be different from the current password.',
      ));
      return;
    }
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      await _request('/api/change-password', method: 'POST', body: {
        'current_password': currentPassword,
        'new_password': newPassword,
      });
      if (!mounted) return;
      setState(() {
        _showPasswordTools = false;
        _currentPasswordController.clear();
        _newPasswordController.clear();
        _notice = _t('密码修改成功', 'Password updated.');
      });
    } catch (error) {
      if (mounted) setState(() => _error = error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // 点击绑定入口：已绑定时展示推广福利，未绑定时打开邀请码输入框。
  Future<void> _showInvitationActionDialog() async {
    if (_hasBoundInviter) {
      await _showReferralBenefitsDialog();
      return;
    }

    _bindInviterCodeController.clear();
    var localError = '';
    var submitting = false;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogBuilderContext, setDialogState) => AlertDialog(
          title: Text(_t('绑定邀请码，领取免费 VIP', 'Bind an invitation code & claim free VIP')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(_t(
                '填写好友的邀请码，绑定成功即可自动领取免费 VIP！好友也能获得邀请奖励，双方都有福利。',
                'Enter your friend’s invitation code and receive free VIP automatically after binding! Your friend also earns an invitation reward, so both of you benefit.',
              )),
              const SizedBox(height: 6),
              Text(
                _t('邀请码绑定后不能更换，请确认填写正确。', 'An invitation code cannot be changed after binding. Please check it carefully.'),
                style: Theme.of(dialogBuilderContext).textTheme.bodySmall?.copyWith(
                  color: Theme.of(dialogBuilderContext).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _bindInviterCodeController,
                autofocus: true,
                textCapitalization: TextCapitalization.characters,
                maxLength: 32,
                decoration: InputDecoration(
                  labelText: _t('邀请人邀请码', 'Inviter code'),
                  hintText: _t('请输入邀请码', 'Enter invitation code'),
                  border: const OutlineInputBorder(),
                  counterText: '',
                ),
              ),
              if (localError.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  localError,
                  style: TextStyle(color: Theme.of(dialogBuilderContext).colorScheme.error),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: submitting ? null : () => Navigator.of(dialogContext).pop(),
              child: Text(_t('取消', 'Cancel')),
            ),
            FilledButton(
              onPressed: submitting
                  ? null
                  : () async {
                      final code = _bindInviterCodeController.text.trim().toUpperCase();
                      final ownCode = (_user['invite_code'] ?? _user['account_id'] ?? '')
                          .toString()
                          .trim()
                          .toUpperCase();

                      // 空值和自己的邀请码在本地拦截，不请求后端。
                      if (code.isEmpty) {
                        setDialogState(() => localError = _t('请先填写邀请码', 'Please enter an invitation code.'));
                        return;
                      }
                      if (code == ownCode) {
                        setDialogState(() => localError = _t('不能绑定自己的邀请码', 'You cannot bind your own invitation code.'));
                        return;
                      }

                      setDialogState(() {
                        submitting = true;
                        localError = '';
                      });
                      try {
                        final result = await _request(
                          '/api/invitation/bind',
                          method: 'POST',
                          body: {'invite_code': code},
                        );
                        if (!mounted) return;
                        final boundUser = _mapOf(result['user']);
                        setState(() {
                          _user['invited_by_user_id'] =
                              boundUser['invited_by_user_id'] ?? 'bound';
                        });

                        // 绑定成功后刷新会员资料和 VIP 状态，确保奖励到账状态立即更新。
                        try {
                          await _loadProfile();
                        } catch (_) {
                          // 绑定本身已成功；资料刷新失败时保留本地绑定状态。
                        }
                        if (!mounted) return;
                        setState(() {
                          _user['invited_by_user_id'] ??= 'bound';
                        });
                        if (dialogContext.mounted) {
                          Navigator.of(dialogContext).pop();
                        }
                        ScaffoldMessenger.of(this.context).showSnackBar(
                          SnackBar(
                            content: Text(_t(
                              '恭喜！免费 VIP 奖励已自动到账，快去体验 HiYaVPN 吧！',
                              'Congratulations! Your free VIP reward has been credited automatically. Enjoy HiYaVPN!',
                            )),
                            duration: const Duration(seconds: 4),
                          ),
                        );
                      } catch (error) {
                        if (!dialogContext.mounted) return;
                        setDialogState(() {
                          submitting = false;
                          localError = error.toString().replaceFirst('Exception: ', '');
                        });
                      }
                    },
              child: submitting
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(_t('确认绑定', 'Confirm')),
            ),
          ],
        ),
      ),
    );
  }

  // 已绑定后不再提供修改入口，点击状态按钮时展示其他获取 VIP 福利的方式。
  Future<void> _showReferralBenefitsDialog() async {
    final rewardSettings = _mapOf(_user['invitation_rewards']);
    final inviterRewardDays =
        int.tryParse((rewardSettings['inviter_reward_days'] ?? 7).toString()) ?? 7;
    final inviteeRewardDays =
        int.tryParse((rewardSettings['invitee_reward_days'] ?? 3).toString()) ?? 3;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Row(
          children: [
            Icon(Icons.check_circle_rounded, color: Theme.of(context).colorScheme.primary),
            const SizedBox(width: 8),
            Expanded(child: Text(_t('已绑定邀请人', 'Inviter bound'))),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_t(
                '你的邀请关系已经绑定，无法再次更换。',
                'Your invitation link is already bound and cannot be changed.',
              )),
              const SizedBox(height: 14),
              Text(_t('还可以这样获得更多免费 VIP：', 'Here are more ways to earn free VIP:'),
                  style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 10),
              _referralBenefitItem(
                Icons.people_alt_outlined,
                _t('邀请好友', 'Invite friends'),
                _t(
                  '分享你的专属邀请码：好友绑定后自动获得 $inviteeRewardDays 天免费 VIP，你也会自动获得 $inviterRewardDays 天 VIP 奖励！邀请越多，福利越多。',
                  'Share your personal code: friends receive $inviteeRewardDays days of free VIP automatically after binding, and you receive $inviterRewardDays VIP reward days too! The more friends you invite, the more you earn.',
                ),
              ),
              const SizedBox(height: 12),
              _referralBenefitItem(
                Icons.public_rounded,
                _t('社区推广', 'Community promotion'),
                _t(
                  '在社交平台和网站论坛发布分享 HiYaVPN，或回复参与相关话题讨论，让更多人了解 HiYaVPN。（例如：X、Reddit、Facebook、Telegram、V2EX、网站、论坛等）',
                  'Share HiYaVPN on social media and online forums, or participate in relevant discussions by replying to posts to help more people discover HiYaVPN. (Examples: X, Reddit, Facebook, Telegram, V2EX, websites, and online forums.)',
                ),
              ),
              const SizedBox(height: 12),
              _referralBenefitItem(
                Icons.confirmation_number_outlined,
                _t('提交链接申请奖励', 'Submit a link for review'),
                _t(
                  '发布或回复分享内容后，复制对应的帖子或网页链接，前往「工单与客服」提交。经客服审核通过后，即可获得额外 VIP天数、VIP兑换卡密或专属节点使用权等奖励。',
                  'After sharing HiYaVPN in a post or reply, copy the post or webpage URL and submit it through "Support & Tickets". Once approved by our support team, you may receive extra VIP days, VIP redemption codes, or access to exclusive nodes as a reward.',
                ),
              ),
              const SizedBox(height: 12),
              Text(
                _t('发布或回复分享内容时，建议尽量带上自己的邀请链接或邀请码，以便确认归属。额外奖励将以客服审核结果为准。', 'When sharing HiYaVPN in a post or reply, we recommend including your invitation link or code whenever possible to help us identify the referral. Additional rewards are subject to our support team’s review.'),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
              ),
            ],
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(_t('知道了', 'Got it')),
          ),
        ],
      ),
    );
  }

  Widget _referralBenefitItem(IconData icon, String title, String description) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 20, color: colors.primary),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 3),
              Text(description, style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _copy(String value) async {
    if (value.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: value));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(_t('已复制', 'Copied'))),
    );
  }



  // 打开外部网页或支付链接。
  Future<void> _openUrl(String value) async {
    final uri = Uri.tryParse(value.trim());
    if (uri == null || !uri.hasScheme) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    bool password = false,
    TextInputType? keyboardType,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        controller: controller,
        obscureText: password,
        keyboardType: keyboardType,
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
          isDense: true,
        ),
      ),
    );
  }

  Widget _actionButton(String text, VoidCallback onPressed) {
    return SizedBox(
      width: double.infinity,
      child: FilledButton(
        onPressed: _busy ? null : onPressed,
        child: _busy
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Text(text),
      ),
    );
  }

  Widget _messageArea() {
    if (_error.isEmpty && _notice.isEmpty) return const SizedBox.shrink();
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_error.isNotEmpty)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.errorContainer,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              _error,
              style: TextStyle(color: Theme.of(context).colorScheme.onErrorContainer),
            ),
          ),
        if (_notice.isNotEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.secondaryContainer,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(_notice),
          ),
      ],
    );
  }

  // 未登录时展示会员权益介绍；不影响原有登录、注册及购买流程。
  Widget _buildAuthWelcome() {
    final colors = Theme.of(context).colorScheme;
    final theme = Theme.of(context);

    Widget benefit(IconData icon, String title, String subtitle) {
      return Expanded(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 13),
          decoration: BoxDecoration(
            color: colors.surfaceContainerLow,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: colors.outlineVariant.withValues(alpha: 0.55)),
          ),
          child: Column(
            children: [
              Icon(icon, color: colors.primary, size: 25),
              const SizedBox(height: 8),
              Text(title, textAlign: TextAlign.center,
                  style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text(subtitle, textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant)),
            ],
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(20, 22, 20, 20),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                colors.primary.withValues(alpha: 0.20),
                colors.primaryContainer.withValues(alpha: 0.58),
                colors.surface,
              ],
            ),
            border: Border.all(color: colors.primary.withValues(alpha: 0.18)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: colors.primary.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: Icon(Icons.workspace_premium_rounded,
                        color: colors.primary, size: 25),
                  ),
                  const SizedBox(width: 11),
                  Text(_t('HiYaVPN 会员中心', 'HiYaVPN Member Center'),
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.3,
                      )),
                  const Spacer(),
                  Icon(Icons.auto_awesome_rounded,
                      color: Colors.amber.shade700, size: 21),
                ],
              ),
              const SizedBox(height: 20),
              Text(
                _t('开启更优质的网络体验', 'Enjoy a better connection experience'),
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                  height: 1.2,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                _t(
                  '加入 HiYaVPN 会员，畅享 VIP 专属节点与更优质的线路服务。',
                  'Become a HiYaVPN member to enjoy VIP nodes and premium routing options.',
                ),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                  height: 1.5,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Row(
          // ListView 的子项在垂直方向是无界约束，不能使用 stretch 拉伸高度。
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            benefit(Icons.bolt_rounded, _t('VIP 专属节点', 'VIP Nodes'),
                _t('会员专享线路', 'Member access')),
            const SizedBox(width: 9),
            benefit(Icons.speed_rounded, _t('优质线路', 'Premium Routes'),
                _t('更多线路选择', 'More options')),
            const SizedBox(width: 9),
            benefit(Icons.support_agent_rounded, _t('专属支持', 'Member Support'),
                _t('使用问题协助', 'Help when needed')),
          ],
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(15),
          decoration: BoxDecoration(
            color: colors.tertiaryContainer.withValues(alpha: 0.48),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: colors.tertiary.withValues(alpha: 0.18)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.diamond_rounded, color: colors.tertiary, size: 25),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_t('需要专属节点或定制线路？', 'Need a dedicated node or custom route?'),
                        style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 5),
                    Text(
                      _t(
                        '如果你有更高的网络需求，可在登录后通过「工单与客服」联系我们，咨询专属节点及定制配置方案。',
                        'If you have specific network requirements, sign in and contact us through Support & Tickets to discuss dedicated nodes or custom configuration options.',
                      ),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                        height: 1.45,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
      ],
    );
  }

  Widget _buildAuthCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _showRegister
                  ? _t('创建账号', 'Create account')
                  : _t('会员登录', 'Member login'),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 16),
            if (!_showRegister) ...[
              _field(
                _identifierController,
                _t('邮箱 / 会员 ID', 'Email / Member ID'),
              ),
              _field(
                _loginPasswordController,
                _t('密码', 'Password'),
                password: true,
              ),
              _actionButton(_t('登录', 'Log in'), _login),
            ] else if (MemberPage.purchaseRegistrationMode) ...[
              Text(
                _t(
                  '先选择 VIP 套餐，付款成功后自动开通账号和会员。',
                  'Choose a VIP plan first. Your account and membership are activated after payment.',
                ),
              ),
              const SizedBox(height: 12),
              _buildPackageGrid(),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _accountIdController,
                      readOnly: true,
                      decoration: InputDecoration(
                        labelText: _t('自动生成的会员 ID', 'Generated member ID'),
                        border: const OutlineInputBorder(),
                        suffixIcon: IconButton(
                          tooltip: _t('重新生成 ID', 'Generate another ID'),
                          onPressed: _busy ? null : () => setState(_generatePurchaseAccountId),
                          icon: const Icon(Icons.refresh_rounded),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: _t('复制 ID', 'Copy ID'),
                    onPressed: () => _copy(_accountIdController.text),
                    icon: const Icon(Icons.copy_rounded),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.only(top: 4, bottom: 12),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    _t('付款成功后将使用此 ID 登录', 'Use this ID to log in after payment.'),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                  ),
                ),
              ),
              _field(
                _purchasePasswordController,
                _t('登录密码（至少 8 位）', 'Password (at least 8 characters)'),
                password: true,
              ),
              _field(
                _confirmPasswordController,
                _t('确认登录密码', 'Confirm password'),
                password: true,
              ),
              _field(
                _purchaseEmailController,
                _t('邮箱（可选）', 'Email (optional)'),
                keyboardType: TextInputType.emailAddress,
              ),
              _field(
                _inviteCodeController,
                _t('邀请码（可选）', 'Invitation code (optional)'),
              ),
              _buildPurchaseForm(registration: true),
            ] else ...[
              _field(
                _registerEmailController,
                _t('邮箱', 'Email'),
                keyboardType: TextInputType.emailAddress,
              ),
              _field(
                _registerPasswordController,
                _t('密码（8 至 20 位）', 'Password (8–20 characters)'),
                password: true,
              ),
              _field(
                _confirmPasswordController,
                _t('确认密码', 'Confirm password'),
                password: true,
              ),
              _field(
                _inviteCodeController,
                _t('邀请码（可选）', 'Invitation code (optional)'),
              ),
              _actionButton(_t('注册', 'Register'), _register),
            ],
            const SizedBox(height: 10),
            TextButton(
              onPressed: _busy
                  ? null
                  : () => setState(() {
                        _showRegister = !_showRegister;
                        _error = '';
                        _notice = '';
                      }),
              child: Text(
                _showRegister
                    ? _t('已有账号？返回登录', 'Already registered? Log in')
                    : _t('没有账号？立即注册', 'No account? Register'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // 解析后端提供的 VIP 到期时间；剩余天数由客户端根据该时间实时计算。
  DateTime? _parseVipExpiry(String value) {
    final raw = value.trim();
    if (raw.isEmpty) return null;
    final parsed = DateTime.tryParse(raw);
    if (parsed != null) return parsed;
    final timestamp = int.tryParse(raw);
    if (timestamp == null) return null;
    return DateTime.fromMillisecondsSinceEpoch(
      timestamp.abs() < 1000000000000 ? timestamp * 1000 : timestamp,
      isUtc: true,
    );
  }

  int? _calculateVipRemainingDays(String expiry) {
    final expiresAt = _parseVipExpiry(expiry);
    if (expiresAt == null) return null;
    final remaining = expiresAt.difference(DateTime.now());
    if (remaining.inSeconds <= 0) return 0;
    // 使用向上取整：不足完整一天时仍显示剩余 1 天。
    return (remaining.inSeconds / Duration.secondsPerDay).ceil();
  }

  String _formatVipExpiry(String value) {
    final date = _parseVipExpiry(value);
    if (date == null) return value.trim();
    final local = date.toLocal();
    String two(int number) => number.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)} ${two(local.hour)}:${two(local.minute)}';
  }

  // 按当前语言读取导航标题；缺少当前语言标题时隐藏该项目。
  String? _websiteTitle(Map<String, String> item) {
    final zh = item['zh_title']?.trim() ?? '';
    final en = item['en_title']?.trim() ?? '';
    return _isChinese
        ? (zh.isNotEmpty ? zh : null)
        : (en.isNotEmpty ? en : null);
  }

  Widget _websiteIcon(String imageUrl, {double size = 24}) {
    final url = imageUrl.trim();
    if (url.isEmpty) return Icon(Icons.language_rounded, size: size);
    return Image.network(
      url,
      width: size,
      height: size,
      fit: BoxFit.contain,
      errorBuilder: (_, __, ___) =>
          Icon(Icons.language_rounded, size: size),
    );
  }

  // 使用居中对话框展示远程网站导航，避免与套餐和支付方式的底部菜单样式重复。
  Future<void> _showWebsiteNavigation() async {
    final items = MemberPage.websiteNavigation;
    if (items.isEmpty) return;

    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (dialogContext) {
        final theme = Theme.of(dialogContext);
        final colors = theme.colorScheme;
        final screenSize = MediaQuery.sizeOf(dialogContext);
        final visibleItems = items.where((item) {
          final zh = item['zh_title']?.trim() ?? '';
          final en = item['en_title']?.trim() ?? '';
          return _isChinese ? zh.isNotEmpty : en.isNotEmpty;
        }).toList();

        return Dialog(
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 24,
            vertical: 24,
          ),
          clipBehavior: Clip.antiAlias,
          child: SizedBox(
            width: math.min(screenSize.width - 48, 560),
            height: math.min(screenSize.height * 0.76, 640),
            child: Column(
              children: [
                Container(
                  padding: const EdgeInsets.fromLTRB(20, 18, 12, 16),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        colors.primaryContainer.withValues(alpha: 0.72),
                        colors.surface,
                      ],
                    ),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: colors.primary.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Icon(
                          Icons.explore_rounded,
                          color: colors.primary,
                          size: 25,
                        ),
                      ),
                      const SizedBox(width: 13),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _t('热门网站导航', 'Popular Websites'),
                              style: theme.textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              _t('精选网站，快速访问', 'Quick access to useful websites'),
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: _t('关闭', 'Close'),
                        onPressed: () => Navigator.pop(dialogContext),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, color: colors.outlineVariant),
                Expanded(
                  child: visibleItems.isEmpty
                      ? Center(
                          child: Text(_t('暂无可用网站', 'No websites available')),
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 18),
                          itemCount: visibleItems.length,
                          itemBuilder: (context, index) {
                            final item = visibleItems[index];
                            final title = _websiteTitle(item);
                            if (title == null || title.isEmpty) {
                              return const SizedBox.shrink();
                            }

                            final url = item['url']?.trim() ?? '';
                            final image = item['img']?.trim() ?? '';

                            // 没有 url 的项目作为分类标题。
                            if (url.isEmpty) {
                              return Padding(
                                padding: const EdgeInsets.only(
                                  left: 4,
                                  top: 16,
                                  bottom: 7,
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      Icons.grid_view_rounded,
                                      size: 18,
                                      color: colors.primary,
                                    ),
                                    const SizedBox(width: 9),
                                    Expanded(
                                      child: Text(
                                        title,
                                        style: theme.textTheme.titleSmall
                                            ?.copyWith(
                                          fontWeight: FontWeight.w700,
                                          color: colors.primary,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            }

                            return Padding(
                              padding: const EdgeInsets.only(bottom: 5),
                              child: Material(
                                color: colors.surfaceContainerLow,
                                borderRadius: BorderRadius.circular(13),
                                child: ListTile(
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(13),
                                  ),
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                  ),
                                  leading: SizedBox(
                                    width: 38,
                                    height: 38,
                                    child: Center(
                                      child: _websiteIcon(image, size: 28),
                                    ),
                                  ),
                                  title: Text(
                                    title,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  trailing: Icon(
                                    Icons.open_in_new_rounded,
                                    size: 18,
                                    color: colors.onSurfaceVariant,
                                  ),
                                  onTap: () {
                                    Navigator.pop(dialogContext);
                                    _openUrl(url);
                                  },
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // 个人中心资料卡右下角的网站导航入口。
  Widget _buildWebsiteNavigationEntry(double width) {
    final colors = Theme.of(context).colorScheme;
    return SizedBox(
      width: width,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: _showWebsiteNavigation,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          decoration: BoxDecoration(
            color: colors.surfaceContainerHighest.withValues(alpha: 0.55),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              Icon(Icons.explore_rounded, size: 19, color: colors.primary),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _t('网站导航', 'Website Navigation'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      _t('常用热门网站', 'Popular & Useful Websites'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: colors.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildProfileCard() {
    final rewardSettings = _mapOf(_user['invitation_rewards']);
    final inviterRewardDays =
        int.tryParse((rewardSettings['inviter_reward_days'] ?? 7).toString()) ?? 7;
    final inviteeRewardDays =
        int.tryParse((rewardSettings['invitee_reward_days'] ?? 3).toString()) ?? 3;
    final accountId = (_user['account_id'] ?? _user['invite_code'] ?? '').toString();
    final email = (_user['email'] ?? '').toString();
    final permanent = _vip['is_permanent'] == true;
    final active = _vip['vip_active'] == true;
    final expires = (_vip['vip_expires_at'] ?? '').toString();
    final days = permanent ? null : _calculateVipRemainingDays(expires);
    final colors = Theme.of(context).colorScheme;

    Widget infoItem(IconData icon, String label, String value) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        decoration: BoxDecoration(
          color: colors.surfaceContainerHighest.withValues(alpha: 0.55),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            Icon(icon, size: 18, color: colors.primary),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  )),
                  const SizedBox(height: 3),
                  Text(value, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600)),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                CircleAvatar(
                  backgroundColor: colors.primaryContainer,
                  foregroundColor: colors.onPrimaryContainer,
                  child: const Icon(Icons.person_outline_rounded),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_t('会员账号', 'Member account'),
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        )),
                      const SizedBox(height: 2),
                      SelectableText(accountId.isEmpty ? '—' : accountId,
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.5,
                        )),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: _t('复制会员 ID', 'Copy member ID'),
                  onPressed: () => _copy(accountId),
                  icon: const Icon(Icons.copy_rounded),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: active
                      ? [colors.primaryContainer, colors.secondaryContainer]
                      : [colors.surfaceContainerHighest, colors.surfaceContainer],
                ),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: colors.outlineVariant),
              ),
              child: Row(
                children: [
                  Icon(
                    active ? Icons.verified_rounded : Icons.lock_outline_rounded,
                    size: 28,
                    color: active ? Colors.green : colors.onSurfaceVariant,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(active ? 'VIP' : _t('普通会员', 'Free member'),
                          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          )),
                        const SizedBox(height: 3),
                        Text(
                          permanent
                              ? _t('尊享永久 VIP 权益', 'Lifetime VIP membership')
                              : active
                                  ? _t('剩余天数：', 'Days remaining: ') + (days?.toString() ?? '—')
                                  : _t('开通 VIP，解锁完整权益', 'Upgrade to unlock VIP benefits'),
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                        if (expires.isNotEmpty && !permanent) ...[
                          const SizedBox(height: 4),
                          Text(
                            _t('到期时间  ', 'Expires  ') + _formatVipExpiry(expires),
                            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, constraints) {
                final itemWidth = (constraints.maxWidth - 10) / 2;
                return Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    SizedBox(
                      width: itemWidth,
                      child: infoItem(Icons.email_outlined, _t('邮箱', 'Email'),
                        email.isNotEmpty ? email : _t('未绑定', 'Not linked')),
                    ),
                    SizedBox(
                      width: itemWidth,
                      child: infoItem(Icons.people_outline_rounded,
                        _t('邀请人数', 'Invited members'),
                        (_user['total_invited'] ?? 0).toString()),
                    ),
                    SizedBox(
                      width: itemWidth,
                      child: infoItem(Icons.card_giftcard_rounded,
                        _t('邀请奖励天数', 'Reward days'),
                        (_user['total_reward_days'] ?? 0).toString()),
                    ),
                    if (MemberPage.websiteNavigation.any((item) => _websiteTitle(item) != null))
                      _buildWebsiteNavigationEntry(itemWidth),
                  ],
                );
              },
            ),
            const SizedBox(height: 14),
            // 我的邀请码：直接使用 /api/me 返回的邀请码，不额外请求后端。
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: colors.primaryContainer.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: colors.primary.withValues(alpha: 0.25),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(Icons.card_giftcard_rounded, color: colors.primary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _t('我的邀请码', 'My invitation code'),
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: _showInvitationActionDialog,
                        icon: Icon(
                          _hasBoundInviter
                              ? Icons.check_circle_rounded
                              : Icons.person_add_alt_1_rounded,
                          size: 17,
                        ),
                        label: Text(_hasBoundInviter
                            ? _t('已绑定', 'Bound')
                            : _t('绑定邀请人', 'Bind inviter')),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: SelectableText(
                          (_user['invite_code'] ?? accountId).toString().isNotEmpty
                              ? (_user['invite_code'] ?? accountId).toString()
                              : _t('暂无邀请码', 'No invitation code'),
                          style: Theme.of(context).textTheme.titleLarge?.copyWith(
                                color: colors.primary,
                                fontWeight: FontWeight.bold,
                                letterSpacing: 1.2,
                              ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: (_user['invite_code'] ?? accountId).toString().isEmpty
                              ? null
                              : () {
                                  final code = (_user['invite_code'] ?? accountId).toString();
                                  final baseUri = Uri.parse(MemberPage.invitationBaseUrl);
                                  final inviteUrl = baseUri.replace(
                                    queryParameters: {
                                      ...baseUri.queryParameters,
                                      'invite_code': code,
                                    },
                                  ).toString();
                                  _copy(inviteUrl);
                                },
                          icon: const Icon(Icons.link_rounded, size: 18),
                          label: Text(_t('复制链接', 'Copy link')),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: FilledButton.tonalIcon(
                          onPressed: (_user['invite_code'] ?? accountId).toString().isEmpty
                              ? null
                              : () => _copy((_user['invite_code'] ?? accountId).toString()),
                          icon: const Icon(Icons.copy_rounded, size: 18),
                          label: Text(_t('复制邀请码', 'Copy Code')),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    _t(
                      '🎁 邀请好友，一起畅享免费 VIP！',
                      '🎁 Invite friends and enjoy free VIP together!',
                    ),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _t(
                      '好友通过你的邀请链接注册，或手动填写你的邀请码完成绑定后，自动获得 $inviteeRewardDays 天免费 VIP；你也会获得 $inviterRewardDays 天 VIP 奖励！快把 HiYaVPN 分享给朋友吧！',
                      'Friends who register through your invitation link or manually enter your invitation code will receive $inviteeRewardDays days of free VIP, and you will earn $inviterRewardDays days of VIP rewards too. Share HiYaVPN with your friends!',
                    ),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                          height: 1.4,
                        ),
                  ),
                ],
              ),
            ),

          ],
        ),
      ),
    );
  }


  // 将邮箱、密码和退出登录操作放在个人中心列表末尾。
  Widget _buildAccountSettingsCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _t('账号设置', 'Account settings'),
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
            ),
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: () => setState(() => _showEmailTools = !_showEmailTools),
              child: Text(_t('修改 / 绑定邮箱', 'Update email')),
            ),
            if (_showEmailTools) ...[
              const SizedBox(height: 10),
              _field(_newEmailController, _t('新邮箱地址', 'New email address'),
                  keyboardType: TextInputType.emailAddress),
              _actionButton(_t('保存邮箱', 'Save email'), _updateEmail),
            ],
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: () => setState(() => _showPasswordTools = !_showPasswordTools),
              child: Text(_t('修改密码', 'Change password')),
            ),
            if (_showPasswordTools) ...[
              const SizedBox(height: 10),
              _field(_currentPasswordController, _t('当前密码', 'Current password'), password: true),
              _field(_newPasswordController, _t('新密码（至少 8 位）', 'New password (at least 8 characters)'), password: true),
              _actionButton(_t('确认修改', 'Change password'), _changePassword),
            ],
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _busy ? null : _logout,
              icon: const Icon(Icons.logout_rounded),
              label: Text(_t('退出登录', 'Log out')),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPackageGrid() {
    if (_catalogLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_packages.isEmpty) {
      return Text(_t('暂时没有可选套餐，请刷新列表。', 'No packages available. Refresh the list.'));
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = (constraints.maxWidth - 12) / 2;
        return Wrap(
          spacing: 12,
          runSpacing: 12,
          children: _packages.map((item) {
            final id = item['id'].toString();
            final selected = id == _packageId;
            final days = item['vip_days'];
            final duration = days.toString() == '0'
                ? _t('永久有效', 'Lifetime')
                : '${days.toString()}${_t(' 天', ' days')}';
            return SizedBox(
              width: width,
              child: Material(
                color: selected
                    ? Theme.of(context).colorScheme.primaryContainer
                    : Theme.of(context).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(14),
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: _busy ? null : () => setState(() => _packageId = id),
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: selected
                            ? Theme.of(context).colorScheme.primary
                            : Theme.of(context).dividerColor,
                        width: selected ? 2 : 1,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                item['name'].toString(),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontWeight: FontWeight.w600),
                              ),
                            ),
                            if (selected)
                              Icon(Icons.check_circle_rounded,
                                  size: 18, color: Theme.of(context).colorScheme.primary),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Text(
                          '\$${item['price']}',
                          style: Theme.of(context).textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.bold,
                                color: Theme.of(context).colorScheme.primary,
                              ),
                        ),
                        const SizedBox(height: 4),
                        Text(duration, style: Theme.of(context).textTheme.bodySmall),
                      ],
                    ),
                  ),
                ),
              ),
            );
          }).toList(),
        );
      },
    );
  }

  // 统一的底部选择面板：限制最大高度，选项较多时只在面板内部滚动。
  Future<String?> _showPurchaseSelection({
    required String title,
    required List<Map<String, String>> options,
    required String? selectedValue,
  }) {
    return showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        final colors = Theme.of(sheetContext).colorScheme;
        return Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(sheetContext).size.height * 0.65,
          ),
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 10),
                Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: colors.onSurfaceVariant.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 12, 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          style: Theme.of(sheetContext).textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                        ),
                      ),
                      IconButton(
                        tooltip: _t('关闭', 'Close'),
                        onPressed: () => Navigator.of(sheetContext).pop(),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                ),
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    itemCount: options.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 4),
                    itemBuilder: (context, index) {
                      final option = options[index];
                      final value = option['value'] ?? '';
                      final selected = value == selectedValue;
                      final subtitle = option['subtitle'] ?? '';
                      return Material(
                        color: selected ? colors.primaryContainer : Colors.transparent,
                        borderRadius: BorderRadius.circular(14),
                        child: ListTile(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                          title: Text(
                            option['title'] ?? value,
                            style: TextStyle(
                              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                              color: selected ? colors.onPrimaryContainer : null,
                            ),
                          ),
                          subtitle: subtitle.isEmpty
                              ? null
                              : Text(
                                  subtitle,
                                  style: TextStyle(
                                    color: selected
                                        ? colors.onPrimaryContainer.withValues(alpha: 0.8)
                                        : null,
                                  ),
                                ),
                          trailing: selected
                              ? Icon(Icons.check_circle_rounded, color: colors.primary)
                              : Icon(Icons.circle_outlined, color: colors.outlineVariant),
                          onTap: () => Navigator.of(sheetContext).pop(value),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // 选择入口统一使用表单样式，点击后打开受限高度的底部面板。
  Widget _purchaseSelector({
    required String label,
    required String value,
    required IconData icon,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: _busy ? null : onTap,
        child: InputDecorator(
          decoration: InputDecoration(
            labelText: label,
            floatingLabelBehavior: FloatingLabelBehavior.always,
            contentPadding: const EdgeInsets.fromLTRB(12, 16, 12, 16),
            border: const OutlineInputBorder(
              borderRadius: BorderRadius.all(Radius.circular(12)),
            ),
          ),
          child: Row(
            children: [
              Icon(icon, size: 20, color: Theme.of(context).colorScheme.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyLarge,
                ),
              ),
              const Icon(Icons.keyboard_arrow_down_rounded),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPurchaseForm({required bool registration}) {
    if (_catalogLoading) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (_packages.isEmpty || _methods.isEmpty) {
      return Column(
        children: [
          Text(_t('尚未取得套餐或支付方式。', 'Packages or payment methods are not loaded.')),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: _busy ? null : () => _loadCatalog(force: true),
            child: Text(_t('加载 / 刷新套餐和支付方式', 'Load / refresh packages and payment methods')),
          ),
        ],
      );
    }

    final currencies = _selectedCurrencies;
    final selectedPackage = _packages.cast<Map<String, dynamic>?>().firstWhere(
          (item) => item?['id'].toString() == _packageId,
          orElse: () => null,
        );
    final selectedMethod = _methods.cast<Map<String, dynamic>?>().firstWhere(
          (item) => item?['code'].toString() == _methodCode,
          orElse: () => null,
        );
    final selectedCurrency = currencies.cast<Map<String, dynamic>?>().firstWhere(
          (item) => item?['code'].toString() == _currencyCode,
          orElse: () => null,
        );

    String packageLabel(Map<String, dynamic>? item) {
      if (item == null) return _t('请选择 VIP 套餐', 'Choose a VIP package');
      final days = item['vip_days'];
      final duration = days.toString() == '0'
          ? _t('永久 VIP', 'Lifetime VIP')
          : days.toString() + _t(' 天', ' days');
      return item['name'].toString() + ' · ' + duration + ' · \$' + item['price'].toString();
    }

    String currencyLabel(Map<String, dynamic>? item) {
      if (item == null) return _t('请选择币种 / 网络', 'Choose currency / network');
      final name = (item['name'] ?? item['code'] ?? '').toString();
      final network = (item['network'] ?? '').toString();
      return network.isEmpty ? name : '$name · $network';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!registration) ...[
          _purchaseSelector(
            label: _t('选择 VIP 套餐', 'Choose VIP package'),
            value: packageLabel(selectedPackage),
            icon: Icons.workspace_premium_outlined,
            onTap: () async {
              final options = _packages.map((item) {
                final days = item['vip_days'];
                final duration = days.toString() == '0'
                    ? _t('永久 VIP', 'Lifetime VIP')
                    : days.toString() + _t(' 天', ' days');
                return {
                  'value': item['id'].toString(),
                  'title': item['name'].toString(),
                  'subtitle': duration + ' · \$' + item['price'].toString(),
                };
              }).toList();
              final value = await _showPurchaseSelection(
                title: _t('选择 VIP 套餐', 'Choose VIP package'),
                options: options,
                selectedValue: _packageId,
              );
              if (value != null && mounted) setState(() => _packageId = value);
            },
          ),
          const SizedBox(height: 12),
        ],
        _purchaseSelector(
          label: _t('支付方式', 'Payment method'),
          value: (selectedMethod?['name'] ?? _t('请选择支付方式', 'Choose payment method')).toString(),
          icon: Icons.account_balance_wallet_outlined,
          onTap: () async {
            final options = _methods.map((item) => {
                  'value': item['code'].toString(),
                  'title': item['name'].toString(),
                  'subtitle': (item['description'] ?? '').toString(),
                }).toList();
            final value = await _showPurchaseSelection(
              title: _t('选择支付方式', 'Choose payment method'),
              options: options,
              selectedValue: _methodCode,
            );
            if (value != null && mounted) {
              setState(() {
                _methodCode = value;
                final available = _selectedCurrencies;
                _currencyCode = available.isEmpty ? null : available.first['code'].toString();
              });
            }
          },
        ),
        const SizedBox(height: 12),
        _purchaseSelector(
          label: _t('币种 / 网络', 'Currency / network'),
          value: currencyLabel(selectedCurrency),
          icon: Icons.currency_exchange_rounded,
          onTap: currencies.isEmpty
              ? () {}
              : () async {
                  final options = currencies.map((item) {
                    final name = (item['name'] ?? item['code'] ?? '').toString();
                    final network = (item['network'] ?? '').toString();
                    return {
                      'value': item['code'].toString(),
                      'title': name,
                      'subtitle': network,
                    };
                  }).toList();
                  final value = await _showPurchaseSelection(
                    title: _t('选择币种 / 网络', 'Choose currency / network'),
                    options: options,
                    selectedValue: _currencyCode,
                  );
                  if (value != null && mounted) setState(() => _currencyCode = value);
                },
        ),
        const SizedBox(height: 12),
        _actionButton(
          registration ? _t('创建购买订单', 'Create purchase order') : _t('购买 VIP', 'Buy VIP'),
          () => _createPayment(registration: registration),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            onPressed: _busy ? null : () => _loadCatalog(force: true),
            icon: const Icon(Icons.refresh_rounded),
            label: Text(_t('刷新列表', 'Refresh')),
          ),
        ),
      ],
    );
  }

  Widget _buildPurchaseCard() {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        initiallyExpanded: _purchaseExpanded,
        onExpansionChanged: (expanded) {
          setState(() => _purchaseExpanded = expanded);
          if (expanded && _packages.isEmpty) _loadCatalog();
        },
        leading: const Icon(Icons.workspace_premium_outlined),
        title: Text(_t('购买 VIP', 'Buy VIP')),
        tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        childrenPadding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        children: [
          if (!_loggedIn && !MemberPage.purchaseRegistrationMode)
            Text(_t('普通邮箱注册模式下，请先注册并登录，再购买 VIP。', 'In email registration mode, register and log in before purchasing VIP.')),
          if (_loggedIn || MemberPage.purchaseRegistrationMode)
            _buildPurchaseForm(registration: !_loggedIn),
        ],
      ),
    );
  }

  Widget _buildRedeemCard() {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        initiallyExpanded: false,
        leading: const Icon(Icons.confirmation_number_outlined),
        title: Text(_t('卡密兑换', 'Redeem VIP card')),
        tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        childrenPadding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        children: [
          _field(_redeemController, _t('输入 VIP 卡密', 'Enter VIP card code')),
          const SizedBox(height: 12),
          _actionButton(_t('立即兑换', 'Redeem now'), _redeem),
        ],
      ),
    );
  }

  // 加载当前会员的工单列表；只在用户展开工单区域时请求。
  Future<void> _loadSupportConversations() async {
    if (_supportLoading) return;
    setState(() => _supportLoading = true);
    try {
      final data = await _request('/api/support/conversations');
      if (!mounted) return;
      setState(() {
        _supportConversations = (data['conversations'] as List? ?? [])
            .map((item) => _mapOf(item))
            .toList();
      });
    } catch (error) {
      if (mounted) _showSupportMessage(error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _supportLoading = false);
    }
  }

  void _showSupportMessage(String message) {
    if (!mounted || message.trim().isEmpty) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
      ));
  }

  // 创建工单：主题和内容由后端校验，重复待回复主题会显示后端提示。
  Future<void> _createSupportConversation() async {
    final subjectController = TextEditingController();
    final contentController = TextEditingController();
    String dialogError = '';
    bool submitting = false;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(_t('提交工单', 'Create a ticket')),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: subjectController,
                    maxLength: 120,
                    decoration: InputDecoration(
                      labelText: _t('工单主题', 'Subject'),
                      hintText: _t('简要描述你遇到的问题', 'Briefly describe the issue'),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: contentController,
                    minLines: 4,
                    maxLines: 7,
                    maxLength: 5000,
                    decoration: InputDecoration(
                      labelText: _t('问题内容', 'Message'),
                      hintText: _t('请详细描述问题，方便客服处理', 'Describe the issue in detail'),
                      alignLabelWithHint: true,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  if (dialogError.isNotEmpty)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        dialogError,
                        style: TextStyle(color: Theme.of(context).colorScheme.error),
                      ),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: submitting ? null : () => Navigator.of(dialogContext).pop(),
              child: Text(_t('取消', 'Cancel')),
            ),
            FilledButton.icon(
              onPressed: submitting ? null : () async {
                final subject = subjectController.text.trim();
                final content = contentController.text.trim();
                if (subject.isEmpty || content.isEmpty) {
                  setDialogState(() {
                    dialogError = _t('请填写工单主题和问题内容。', 'Enter a subject and message.');
                  });
                  return;
                }
                setDialogState(() {
                  submitting = true;
                  dialogError = '';
                });
                try {
                  await _request(
                    '/api/support/conversations',
                    method: 'POST',
                    body: {'subject': subject, 'content': content},
                  );
                  if (dialogContext.mounted) Navigator.of(dialogContext).pop();
                  await _loadSupportConversations();
                  _showSupportMessage(_t('工单已提交', 'Ticket submitted.'));
                } catch (error) {
                  setDialogState(() {
                    submitting = false;
                    dialogError = error.toString().replaceFirst('Exception: ', '');
                  });
                }
              },
              icon: submitting
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.send_rounded),
              label: Text(_t('提交', 'Submit')),
            ),
          ],
        ),
      ),
    );

    subjectController.dispose();
    contentController.dispose();
  }

  // 查看工单消息；聊天窗口打开期间每 30 秒自动检查客服回复。
  Future<void> _openSupportConversation(Map<String, dynamic> conversation) async {
    final id = (conversation['id'] ?? '').toString();
    if (id.isEmpty || _openingSupportId != null) return;

    // 请求详情期间锁定列表，避免连续点击打开多个窗口。
    setState(() => _openingSupportId = id);
    try {
      final detail = await _request('/api/support/conversations/${Uri.encodeComponent(id)}');
      if (!mounted) return;

      // 详情已加载，聊天窗口即将打开，立即停止列表项的加载圈。
      setState(() => _openingSupportId = null);

      final replyController = TextEditingController();
      final chatScrollController = ScrollController();
      Timer? messageRefreshTimer;
      var refreshInProgress = false;
      var messages = (detail['messages'] as List? ?? [])
          .map((item) => _mapOf(item))
          .toList();
      var sending = false;
      var dialogError = '';

      // 有新消息时滚动到底部；首次打开也定位到最新消息。
      var initialScrollScheduled = false;
      void scrollChatToBottom({bool animate = true}) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!chatScrollController.hasClients) return;
          final position = chatScrollController.position;
          if (animate) {
            chatScrollController.animateTo(
              position.maxScrollExtent,
              duration: const Duration(milliseconds: 250),
              curve: Curves.easeOut,
            );
          } else {
            chatScrollController.jumpTo(position.maxScrollExtent);
          }
        });
      }

      await showDialog<void>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, setDialogState) {
            // 首次构建聊天内容后，立即定位到最底部。
            if (!initialScrollScheduled) {
              initialScrollScheduled = true;
              scrollChatToBottom(animate: false);
            }

            // 定时器只在聊天窗口建立后启动；窗口关闭后会立即取消。
            messageRefreshTimer ??= Timer.periodic(
              const Duration(seconds: 30),
              (_) async {
                if (!dialogContext.mounted || refreshInProgress || sending) return;
                refreshInProgress = true;
                try {
                  final path = '/api/support/conversations/${Uri.encodeComponent(id)}';
                  final refreshed = await _request(path);
                  if (!dialogContext.mounted) return;

                  final updatedMessages = (refreshed['messages'] as List? ?? [])
                      .map((item) => _mapOf(item))
                      .toList();

                  // 只在检测到新的客服消息时自动滚动，避免打扰用户查看历史内容。
                  final oldMessageKeys = messages
                      .map((message) => '${message['id'] ?? message['created_at']}|${message['sender_role']}|${message['content']}')
                      .toSet();
                  final hasNewSupportReply = updatedMessages.any((message) {
                    final key = '${message['id'] ?? message['created_at']}|${message['sender_role']}|${message['content']}';
                    return message['sender_role'] == 'admin' && !oldMessageKeys.contains(key);
                  });

                  if (updatedMessages.length != messages.length ||
                      hasNewSupportReply) {
                    setDialogState(() => messages = updatedMessages);
                    if (hasNewSupportReply) {
                      scrollChatToBottom();
                    }
                  }
                } catch (error) {
                  // 自动刷新失败不打断聊天；用户仍可继续发送消息或等待下次刷新。
                  debugPrint('工单消息自动刷新失败：$error');
                } finally {
                  refreshInProgress = false;
                }
              },
            );

            return AlertDialog(
              title: Text(_t('工单详情', 'Ticket details')),
              content: SizedBox(
                width: 520,
                height: 440,
                child: Column(
                  children: [
                    Expanded(
                      child: messages.isEmpty
                          ? Center(child: Text(_t('暂无消息', 'No messages')))
                          : ListView.separated(
                              controller: chatScrollController,
                              itemCount: messages.length,
                              separatorBuilder: (_, __) => const SizedBox(height: 8),
                              itemBuilder: (context, index) {
                                final message = messages[index];
                                final isAdmin = message['sender_role'] == 'admin';
                                return Align(
                                  alignment: isAdmin ? Alignment.centerLeft : Alignment.centerRight,
                                  child: ConstrainedBox(
                                    constraints: const BoxConstraints(maxWidth: 420),
                                    child: Card(
                                      color: isAdmin
                                          ? Theme.of(context).colorScheme.surfaceContainerHighest
                                          : Theme.of(context).colorScheme.primaryContainer,
                                      child: Padding(
                                        padding: const EdgeInsets.all(12),
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(isAdmin ? _t('客服', 'Support') : _t('我', 'Me')),
                                            const SizedBox(height: 5),
                                            SelectableText((message['content'] ?? '').toString()),
                                            if ((message['created_at'] ?? '').toString().isNotEmpty) ...[
                                              const SizedBox(height: 5),
                                              Text(
                                                message['created_at'].toString(),
                                                style: Theme.of(context).textTheme.bodySmall,
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: replyController,
                      minLines: 2,
                      maxLines: 4,
                      maxLength: 5000,
                      decoration: InputDecoration(
                        hintText: _t('输入消息，回复客服…', 'Write a reply to support…'),
                        border: const OutlineInputBorder(),
                      ),
                    ),
                    if (dialogError.isNotEmpty)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          dialogError,
                          style: TextStyle(color: Theme.of(context).colorScheme.error),
                        ),
                      ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: sending ? null : () => Navigator.of(dialogContext).pop(),
                  child: Text(_t('关闭', 'Close')),
                ),
                FilledButton.icon(
                  onPressed: sending ? null : () async {
                    final content = replyController.text.trim();
                    if (content.isEmpty) {
                      setDialogState(() => dialogError = _t('请输入回复内容。', 'Enter a message first.'));
                      return;
                    }
                    setDialogState(() {
                      sending = true;
                      dialogError = '';
                    });
                    try {
                      final path = '/api/support/conversations/${Uri.encodeComponent(id)}';
                      await _request(path, method: 'POST', body: {'content': content});
                      final refreshed = await _request(path);
                      final updatedMessages = (refreshed['messages'] as List? ?? [])
                          .map((item) => _mapOf(item))
                          .toList();
                      setDialogState(() {
                        messages = updatedMessages;
                        sending = false;
                        replyController.clear();
                      });
                      scrollChatToBottom();
                    } catch (error) {
                      setDialogState(() {
                        sending = false;
                        dialogError = error.toString().replaceFirst('Exception: ', '');
                      });
                    }
                  },
                  icon: sending
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.send_rounded),
                  label: Text(_t('发送回复', 'Send reply')),
                ),
              ],
            );
          },
        ),
      );

      // 关闭窗口后只停止轮询并释放控制器，不再额外刷新工单列表。
      messageRefreshTimer?.cancel();
      replyController.dispose();
      chatScrollController.dispose();
    } catch (error) {
      _showSupportMessage(error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _openingSupportId = null);
    }
  }

  String _supportSubject(String firstMessage) {
    final match = RegExp(r'^【([^】]+)】').firstMatch(firstMessage);
    if (match != null) return match.group(1) ?? firstMessage;
    final firstLine = firstMessage.split('\n').first.trim();
    return firstLine.isEmpty ? _t('工单', 'Ticket') : firstLine;
  }

  Widget _buildSupportCard() {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        initiallyExpanded: _supportExpanded,
        onExpansionChanged: (expanded) {
          setState(() => _supportExpanded = expanded);
          if (expanded && _supportConversations.isEmpty) _loadSupportConversations();
        },
        leading: const Icon(Icons.support_agent_rounded),
        title: Text(_t('工单与客服', 'Support & Tickets')),
        subtitle: _supportConversations.isEmpty
            ? null
            : Text(_t('${_supportConversations.length} 个工单', '${_supportConversations.length} tickets')),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: [
          Align(
            alignment: Alignment.centerRight,
            child: Wrap(
              spacing: 8,
              children: [
                TextButton.icon(
                  onPressed: _supportLoading ? null : _loadSupportConversations,
                  icon: const Icon(Icons.refresh_rounded),
                  label: Text(_t('刷新', 'Refresh')),
                ),
                FilledButton.icon(
                  onPressed: _createSupportConversation,
                  icon: const Icon(Icons.add_rounded),
                  label: Text(_t('提交工单', 'New ticket')),
                ),
              ],
            ),
          ),
          if (_supportLoading)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_supportConversations.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(_t('暂无工单记录', 'No support tickets yet.')),
            )
          else
            ..._supportConversations.map((item) {
              final firstMessage = (item['first_message'] ?? '').toString();
              final lastMessage = (item['last_message'] ?? '').toString();
              final unread = int.tryParse((item['unread_count'] ?? 0).toString()) ?? 0;
              final waiting = item['last_sender_role'] != 'admin';
              final isOpening = _openingSupportId == (item['id'] ?? '').toString();
              return ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  unread > 0 ? Icons.mark_chat_unread_rounded : Icons.chat_bubble_outline_rounded,
                  color: unread > 0 ? Theme.of(context).colorScheme.primary : null,
                ),
                title: Text(_supportSubject(firstMessage), maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(
                  (waiting ? _t('等待客服回复', 'Waiting for support') : _t('客服已回复', 'Support replied')) +
                      (lastMessage.isEmpty ? '' : '\n$lastMessage'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: isOpening
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : unread > 0
                        ? Badge(label: Text(unread.toString()), child: const Icon(Icons.chevron_right_rounded))
                        : const Icon(Icons.chevron_right_rounded),
                isThreeLine: true,
                onTap: _openingSupportId != null ? null : () => _openSupportConversation(item),
              );
            }),
        ],
      ),
    );
  }

  Widget _buildOrdersCard() {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        initiallyExpanded: false,
        tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        onExpansionChanged: (expanded) {
          setState(() => _ordersExpanded = expanded);
          if (expanded && _orders.isEmpty) _loadOrders();
        },
        leading: const Icon(Icons.receipt_long_outlined),
        title: Text(_t('购买订单', 'Purchase orders')),
        childrenPadding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        children: [
          if (_ordersLoading)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator()),
            ),
          if (!_ordersLoading && _orders.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Center(child: Text(_t('暂无购买订单', 'No purchase orders'))),
            ),
          ..._orders.map((order) {
            final status = (order['status'] ?? '').toString();
            final orderNo = (order['order_no'] ?? '').toString();
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    (order['package_name'] ?? '').toString(),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: SelectableText(
                          orderNo,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                      IconButton(
                        tooltip: _t('复制订单号', 'Copy order number'),
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.copy_rounded, size: 18),
                        onPressed: () => _copy(orderNo),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          _t('金额：', 'Amount: ') +
                              '\$' +
                              (order['amount'] ?? '').toString(),
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ),
                      Text(
                        _orderStatusText(status),
                        style: TextStyle(
                          color: status == 'paid'
                              ? Colors.green
                              : Theme.of(context).colorScheme.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            );
          }),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: _ordersLoading ? null : _loadOrders,
              child: Text(_t('刷新订单', 'Refresh orders')),
            ),
          ),
        ],
      ),
    );
  }

  // 仅 Debug 测试：在本地模拟支付成功，不请求后端、不实际开通 VIP。
  Future<void> _simulatePaymentSuccessForTest() async {
    if (!kDebugMode || _paymentResult == null) return;
    final order = _mapOf(_paymentResult!['order']);
    final payment = _mapOf(_paymentResult!['payment']);
    final action = _mapOf(payment['action']);
    final orderNo = (order['order_no'] ?? '').toString();
    final accountId = (order['account_id'] ?? _accountIdController.text).toString();
    setState(() {
      _paymentResult = {
        ...?_paymentResult,
        'order': {
          ...order,
          'status': 'paid',
        },
        'payment': {
          ...payment,
          'status': 'finished',
          'payment_status': 'finished',
          'action': {
            ...action,
            'status': 'finished',
            'payment_status': 'finished',
          },
        },
      };
      _notice = _t(
        '测试模式：已在本地模拟付款成功，未向服务器确认，也未真实开通 VIP。',
        'Test mode: payment was simulated locally. The server was not notified and no VIP was activated.',
      );
    });
    if (_orderType == 'registration') {
      await _showRegistrationSuccessDialog(
        accountId,
        orderNo,
        recordRegistration: false,
      );
    }
  }

  // 注册订单付款成功后展示账号信息；同一订单只弹出一次。
  Future<void> _showRegistrationSuccessDialog(
    String accountId,
    String orderNo, {
    bool recordRegistration = true,
  }) async {
    if (accountId.trim().isEmpty ||
        (orderNo.isNotEmpty && _successDialogOrderNo == orderNo)) {
      return;
    }
    if (recordRegistration) {
      await _recordSuccessfulRegistration(orderNo: orderNo);
    }
    if (orderNo.isNotEmpty) _successDialogOrderNo = orderNo;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        final colors = Theme.of(dialogContext).colorScheme;
        return AlertDialog(
          icon: Icon(
            Icons.check_circle_rounded,
            color: Colors.green,
            size: 48,
          ),
          title: Text(_t('付款成功，账号已创建', 'Payment successful')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                _t('请保存好你的会员 ID', 'Please save your Member ID'),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 16,
                ),
                decoration: BoxDecoration(
                  color: colors.primaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: SelectableText(
                        accountId,
                        textAlign: TextAlign.center,
                        style: Theme.of(dialogContext).textTheme.headlineMedium?.copyWith(
                              color: colors.onPrimaryContainer,
                              fontWeight: FontWeight.bold,
                              letterSpacing: 1.5,
                            ),
                      ),
                    ),
                    IconButton(
                      tooltip: _t('复制会员 ID', 'Copy Member ID'),
                      onPressed: () async {
                        await Clipboard.setData(ClipboardData(text: accountId));
                        if (dialogContext.mounted) {
                          ScaffoldMessenger.of(dialogContext).showSnackBar(
                            SnackBar(content: Text(_t('会员 ID 已复制', 'Member ID copied'))),
                          );
                        }
                      },
                      icon: const Icon(Icons.copy_rounded),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Text(
                _t(
                  '以后请使用「会员 ID + 注册时设置的密码」登录。建议截图保存此 ID，并妥善保管注册密码。截图中不会显示密码。',
                  'Use your Member ID and the password you created during registration to log in next time. You can take a screenshot to save this ID. Keep your password safe; it is not shown here.',
                ),
                textAlign: TextAlign.center,
              ),
            ],
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(_t('确定', 'OK')),
            ),
          ],
        );
      },
    );

    if (!mounted) return;
    setState(() {
      _showRegister = false;
      _identifierController.text = accountId;
      _loginPasswordController.clear();
      _error = '';
      _notice = _loggedIn
          ? _t(
              '新账号已创建。请先退出当前账号，再使用上方会员 ID 和注册密码登录。',
              'Your new account is ready. Sign out of the current account, then log in with the Member ID above and your registration password.',
            )
          : _t(
              '已切换到登录界面，请使用会员 ID 和注册时设置的密码登录。',
              'Login is ready. Use your Member ID and registration password.',
            );
    });
    // 关闭成功弹窗后回到页面顶部，让用户立即看到会员登录表单。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_pageScrollController.hasClients) return;
      _pageScrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 450),
        curve: Curves.easeInOut,
      );
    });
  }

  // 登录后独立展示此前创建的注册订单，继续使用原付款链接，不重新创建订单。
  Widget _buildPendingRegistrationOrderCard() {
    final result = _pendingRegistrationPaymentResult;
    if (result == null) return const SizedBox.shrink();
    final order = _mapOf(result['order']);
    final action = _mapOf(_mapOf(result['payment'])['action']);
    final orderNo = (order['order_no'] ?? '').toString();
    final accountId = (order['account_id'] ?? '').toString();
    final status = (order['status'] ?? '').toString();
    final paymentUrl = (action['url'] ?? '').toString();
    final qrUrl = (action['qr_code'] ?? '').toString();
    return Card(
      child: ExpansionTile(
        initiallyExpanded: _pendingRegistrationExpanded,
        onExpansionChanged: (expanded) => setState(() => _pendingRegistrationExpanded = expanded),
        leading: const Icon(Icons.person_add_alt_1_outlined),
        title: Text(_t('之前创建的注册订单', 'Previous registration order')),
        subtitle: Text(_t('此订单用于创建新账号，不属于当前登录账号。', 'This order creates a new account and is not part of the account currently signed in.')),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: [
          if (orderNo.isNotEmpty) SelectableText(_t('订单号：', 'Order: ') + orderNo),
          if (accountId.isNotEmpty) SelectableText(_t('待创建会员 ID：', 'New Member ID: ') + accountId),
          if (order['package_name'] != null) Text(_t('购买套餐：', 'Package: ') + order['package_name'].toString()),
          if (order['amount'] != null) Text(_t('订单金额：', 'Amount: ') + order['amount'].toString()),
          _buildOrderStatus(status),
          const SizedBox(height: 8),
          if (qrUrl.startsWith('http'))
            OutlinedButton.icon(onPressed: () => _openUrl(qrUrl), icon: const Icon(Icons.qr_code_2_rounded), label: Text(_t('打开付款二维码', 'Open payment QR'))),
          if (paymentUrl.startsWith('http'))
            FilledButton.icon(onPressed: () => _openUrl(paymentUrl), icon: const Icon(Icons.open_in_new_rounded), label: Text(_t('继续支付此注册订单', 'Continue this registration payment'))),
          OutlinedButton.icon(onPressed: _busy ? null : _refreshPendingRegistrationStatus, icon: const Icon(Icons.refresh_rounded), label: Text(_t('查询此订单状态', 'Refresh this order status'))),
        ],
      ),
    );
  }

  Widget _buildPaymentCard() {
    if (_paymentResult == null) return const SizedBox.shrink();
    final order = _mapOf(_paymentResult!['order']);
    final payment = _mapOf(_paymentResult!['payment']);
    final action = _mapOf(payment['action']);
    final orderNo = (order['order_no'] ?? '').toString();
    final actionType = (action['type'] ?? '').toString();
    final registrationAccountId = _orderType == 'registration'
        ? (order['account_id'] ?? '').toString()
        : '';

    final values = <MapEntry<String, String>>[];
    for (final entry in action.entries) {
      if (entry.value == null || entry.value is Map || entry.value is List) continue;
      final value = entry.value.toString().trim();
      if (value.isNotEmpty && !['type', 'url', 'qr_code', 'button_text'].contains(entry.key)) {
        values.add(MapEntry(entry.key, _paymentFieldValue(entry.key, value)));
      }
    }

    return Card(
      key: _paymentCardKey,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(_t('付款信息', 'Payment details'), style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            if (orderNo.isNotEmpty) Text(_t('订单号：', 'Order: ') + orderNo),
            if (order['status'] != null)
              _buildOrderStatus(order['status'].toString()),
            if (actionType.isNotEmpty)
              Text(_t('付款方式：', 'Payment type: ') + _paymentActionText(actionType)),
            if (order['package_name'] != null)
              Text(_t('购买套餐：', 'Package: ') + order['package_name'].toString()),
            if (order['amount'] != null)
              Text(_t('订单金额：', 'Order amount: ') + '\$' + order['amount'].toString()),
            if (registrationAccountId.isNotEmpty)
              SelectableText(_t('会员 ID：', 'Member ID: ') + registrationAccountId),
            const Divider(),
            ...values.map((entry) => ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(_paymentFieldLabel(entry.key)),
                  subtitle: SelectableText(entry.value),
                  trailing: IconButton(
                    icon: const Icon(Icons.copy_rounded),
                    onPressed: () => _copy(entry.value),
                  ),
                )),
            if ((action['qr_code'] ?? '').toString().startsWith('http'))
              OutlinedButton.icon(
                onPressed: () => _openUrl(action['qr_code'].toString()),
                icon: const Icon(Icons.qr_code_2_rounded),
                label: Text(_t('打开付款二维码', 'Open payment QR')),
              ),
            if ((action['url'] ?? '').toString().startsWith('http'))
              FilledButton.icon(
                onPressed: () => _openUrl(action['url'].toString()),
                icon: const Icon(Icons.open_in_new_rounded),
                label: Text(
                  _isChinese
                      ? '前往付款'
                      : ((action['button_text'] ?? '').toString().isEmpty
                          ? 'Open payment page'
                          : action['button_text'].toString()),
                ),
              ),
            if (kDebugMode)
              OutlinedButton.icon(
                onPressed: _busy ? null : _simulatePaymentSuccessForTest,
                icon: const Icon(Icons.bug_report_rounded),
                label: Text(_t('测试：模拟付款成功', 'Test: simulate payment success')),
              ),
            OutlinedButton.icon(
              onPressed: _busy ? null : _refreshPaymentStatus,
              icon: const Icon(Icons.refresh_rounded),
              label: Text(_t('查询支付状态', 'Refresh payment status')),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // 登录、注册及已登录操作的反馈统一使用浮动提示，不占据页面顶部。
    if (!_messageSnackBarScheduled &&
        (_error.isNotEmpty || _notice.isNotEmpty)) {
      _messageSnackBarScheduled = true;
      final message = _error.isNotEmpty ? _error : _notice;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(message),
              behavior: SnackBarBehavior.floating,
            ),
          );
        setState(() {
          _error = '';
          _notice = '';
          _messageSnackBarScheduled = false;
        });
      });
    }

    return Scaffold(
      appBar: AppBar(
        centerTitle: true,
        title: Text(_t('个人中心', 'Member Center')),
        actions: [
          if (_loggedIn)
            IconButton(
              tooltip: _t('刷新会员资料', 'Refresh member profile'),
              onPressed: _busy
                  ? null
                  : () async {
                      setState(() => _busy = true);
                      try {
                        //远程配置失败时，不影响会员资料刷新
                        try {
                          await MemberPage.fetchRemoteConfig(forceRefresh: true);
                        } catch (error) {
                          debugPrint('手动更新远程配置失败');
                        }
                        

                        await _loadProfile();
                        if (mounted) setState(() => _notice = _t('资料已刷新', 'Profile refreshed.'));
                      } catch (error) {
                        if (error is _MemberSessionExpiredException) {
                          await _clearSession();
                          if (mounted) {
                            setState(() => _error = _t('登录已过期，请重新登录。', 'Your session has expired. Please log in again.'));
                          }
                        } else if (mounted) {
                          setState(() => _error = error.toString());
                        }
                      } finally {
                        if (mounted) setState(() => _busy = false);
                      }
                    },
              icon: const Icon(Icons.refresh_rounded),
            ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              controller: _pageScrollController,
              padding: const EdgeInsets.fromLTRB(0, 16, 0, 16),
              children: [
                if (_loggedIn) ...[
                  _buildProfileCard(),
                  const SizedBox(height: 12),
                  _buildPurchaseCard(),
                  const SizedBox(height: 12),
                  _buildRedeemCard(),
                  const SizedBox(height: 12),
                  _buildOrdersCard(),
                  const SizedBox(height: 12),
                  _buildSupportCard(),
                  const SizedBox(height: 12),
                  _buildAccountSettingsCard(),
                  const SizedBox(height: 12),
                ] else ...[
                  _buildAuthWelcome(),
                  _buildAuthCard(),
                ],
                _buildPendingRegistrationOrderCard(),
                _buildPaymentCard(),
                const SizedBox(height: 24),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
)
            .firstMatch(condition);
        if (match == null) {
          debugPrint('忽略无效公告版本条件：$condition');
          return false;
        }

        final operator = match.group(1) ?? '=';
        final target = Version.parse(match.group(2)!);
        final matched = switch (operator) {
          '<' => current < target,
          '>' => current > target,
          '<=' => current <= target,
          '>=' => current >= target,
          '=' => current == target,
          _ => false,
        };

        if (!matched) return false;
      }
      return true;
    } catch (error) {
      debugPrint('公告版本比较失败：$error');
      return false;
    }
  }

  // 首页调用此方法即可显示公告；公告关闭或版本不匹配时自动隐藏。
  static Widget buildAnnouncementWidget(BuildContext context) {
    if (!announcementEnabled || announcementContent.trim().isEmpty) {
      return const SizedBox.shrink();
    }

    _appVersionFuture ??= PackageInfo.fromPlatform().then((info) => info.version);

    return FutureBuilder<String>(
      future: _appVersionFuture,
      builder: (context, snapshot) {
        if (!snapshot.hasData ||
            !isAnnouncementVisibleForVersion(snapshot.data!)) {
          return const SizedBox.shrink();
        }

        final theme = Theme.of(context);
        return Card(
          margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (announcementTitle.trim().isNotEmpty) ...[
                  Text(
                    announcementTitle,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                HtmlWidget(
                  announcementContent,
                  textStyle: theme.textTheme.bodyMedium,
                ),
              ],
            ),
          ),
        );
      },
    );
  }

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

  // 首选域名。
  static const List<String> defaultConfigDomains = [
    'https://www.hiyavpn.com',
    'https://备用域名1.com',
    'https://备用域名2.com',
  ];

  // 获取本地缓存文件。
  static Future<File> _getConfigCacheFile() async {
    final directory = await getApplicationSupportDirectory();
    return File(p.join(directory.path, configCacheFileName));
  }

  // config.txt 中记录上次成功的域名，不额外创建缓存文件。
  static const String configDomainPrefix = '# last_domain=';

  // 读取本地缓存，并提取上次成功的域名。
  static Future<({String content, String? domain, bool isFresh})?> readConfigCache() async {
    try {
      final file = await _getConfigCacheFile();
      if (!await file.exists()) return null;

      final rawContent = await file.readAsString();
      if (rawContent.trim().isEmpty) return null;

      String? savedDomain;
      final lines = rawContent.split(RegExp(r'\r?\n'));
      final domainLineIndex = lines.indexWhere(
        (line) => line.trim().startsWith(configDomainPrefix),
      );

      if (domainLineIndex >= 0) {
        savedDomain = lines[domainLineIndex]
            .trim()
            .substring(configDomainPrefix.length)
            .trim();
        lines.removeAt(domainLineIndex);
      }

      final content = lines.join('\n').trim();
      if (content.isEmpty) return null;

      final modified = await file.lastModified();
      final age = DateTime.now().difference(modified);
      final isFresh = age < const Duration(hours: configCacheHours);

      return (
        content: content,
        domain: savedDomain?.isEmpty == true ? null : savedDomain,
        isFresh: isFresh,
      );
    } catch (error) {
      debugPrint('读取本地 config.txt 失败：$error');
      return null;
    }
  }

  // 保存配置内容，并把上次成功的域名写入同一个 config.txt。
  static Future<void> saveConfigCache(
    String content, {
    String? domain,
  }) async {
    try {
      final file = await _getConfigCacheFile();
      await file.parent.create(recursive: true);

      final savedContent = domain == null || domain.trim().isEmpty
          ? content
          : '$configDomainPrefix${normalizeConfigDomain(domain)}\n$content';

      await file.writeAsString(savedContent, flush: true);
      debugPrint('config.txt 已保存到本地：${file.path}');
    } catch (error) {
      debugPrint('保存本地 config.txt 失败：$error');
    }
  }

  // 统一域名格式，避免末尾斜杠造成重复请求。
  static String normalizeConfigDomain(String domain) {
    var value = domain.trim().replaceAll(RegExp(r'/+$'), '');
    if (!value.startsWith('http://') && !value.startsWith('https://')) {
      value = 'https://$value';
    }
    return value;
  }

  // 判断解码后的内容是否像有效的远程配置。
  static bool isValidConfigContent(String content) {
    return RegExp(
      r'<(peizi|yumin|website|app)>|show_member_center\s*={1,3}',
      caseSensitive: false,
    ).hasMatch(content);
  }

  // 自动识别 Base64 / Base64URL；不是 Base64 或解码后不像配置时保留原文。
  static String decodeConfigIfBase64(String content) {
    final original = content.trim();

    if (isValidConfigContent(original)) return original;

    var encoded = original.replaceAll(RegExp(r'\s+'), '');
    if (encoded.isEmpty ||
        !RegExp(r'^[A-Za-z0-9+/_-]*={0,2}$').hasMatch(encoded)) {
      return original;
    }

    try {
      encoded = encoded.replaceAll('-', '+').replaceAll('_', '/');
      while (encoded.length % 4 != 0) {
        encoded += '=';
      }

      final decoded = utf8.decode(
        base64Decode(encoded),
        allowMalformed: false,
      ).trim();

      return isValidConfigContent(decoded) ? decoded : original;
    } catch (error) {
      debugPrint('Base64 配置解码失败，按普通文本处理：$error');
      return original;
    }
  }

static List<String> autoDeleteTitleKeywords = [ '关键词1', '关键词2', '关键词3',]; 
static List<String> autoDeleteUrlKeywords = [ '关键词1', '关键词2', '关键词3', ];


// 域名替换规则
static List<String> domainReplacementRules = [];


// ============================================================
// 获取远程配置
// ============================================================

// 缓存本次应用启动的初始化任务，避免启动组件重建时重复请求远程配置。
static Future<bool>? _remoteConfigFuture;

static Future<bool> fetchRemoteConfig({bool forceRefresh = false}) {
  // 手动刷新时清除任务缓存，重新执行远程配置获取。
  if (forceRefresh) {
    _remoteConfigFuture = null;
  }

  return _remoteConfigFuture ??= _fetchRemoteConfig();
}

// 真正执行一次远程配置获取。
static Future<bool> _fetchRemoteConfig() async {
  // 1. 优先尝试上次成功的域名。
  final cache = await readConfigCache();
  final lastDomain = cache?.domain;

  if (lastDomain != null && lastDomain.isNotEmpty) {
    debugPrint('优先尝试上次成功的配置域名：$lastDomain');
    if (await fetchConfigFromDomain(lastDomain)) {
      return true;
    }
  }

  // 2. 上次成功域名不可用时，依次尝试默认备用域名。
  for (final domain in defaultConfigDomains) {
    final normalizedDomain = normalizeConfigDomain(domain);

    // 上一步已经尝试过的域名不重复请求。
    if (lastDomain != null &&
        normalizeConfigDomain(lastDomain) == normalizedDomain) {
      continue;
    }

    debugPrint('尝试默认备用域名：$normalizedDomain');
    if (await fetchConfigFromDomain(normalizedDomain)) {
      return true;
    }
  }

  // 3. 默认域名都失败后，再生成当前年份对应的动态域名。
  final currentYear = DateTime.now().year.toString();
  final encodedYear = base64Encode(utf8.encode(currentYear))
      .replaceAll('=', '')
      .toLowerCase();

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

  debugPrint('开始并发探测动态配置域名：$candidateDomains');

  final probeResults = await Future.wait(
    candidateDomains.map(probeRemoteDomain),
  );

  final validDomains = probeResults
      .whereType<Map<String, dynamic>>()
      .toList()
    ..sort(
      (left, right) => (left['响应时间'] as int)
          .compareTo(right['响应时间'] as int),
    );

  // 动态域名已通过 HTTPS / HTTP 的 <ok> 检测，按测速结果依次获取配置。
  for (final domainInfo in validDomains) {
    final domain = domainInfo['配置地址'] as String;
    debugPrint('尝试动态配置域名：$domain');

    if (await fetchConfigFromDomain(
      domain,
      alreadyValidated: true,
    )) {
      return true;
    }
  }


  debugPrint('所有远程配置域名均未能获取配置');
  return false;
}

// 从指定域名获取并解析 config.txt。
static Future<bool> fetchConfigFromDomain(
  String domain, {
  bool alreadyValidated = false,
}) async {
  final baseUrl = normalizeConfigDomain(domain);

  try {
    // 默认备用域名必须先通过根目录的 HTTP 200 + <ok> 检测。
    if (!alreadyValidated) {
      final rootResult = await requestRemoteText('$baseUrl/');
      if (rootResult == null ||
          rootResult['状态码'] != 200 ||
          !RegExp(r'<ok>[\s\S]*?</ok>', caseSensitive: false)
              .hasMatch(rootResult['内容'] as String)) {
        debugPrint('备用域名检测未通过：$baseUrl');
        return false;
      }
    }

    final configFileUrl = '$baseUrl/config.txt';
    debugPrint('正在获取配置：$configFileUrl');

    final requestResult = await requestRemoteText(configFileUrl);
    if (requestResult == null || requestResult['状态码'] != 200) {
      return false;
    }

    final rawContent = requestResult['内容'] as String;
    final configContent = decodeConfigIfBase64(rawContent);

    if (!isValidConfigContent(configContent)) {
      debugPrint('配置内容无效：$configFileUrl');
      return false;
    }

    // 保持原有解析逻辑不变。
    parseRemoteConfig(configContent);
    await saveConfigCache(configContent, domain: baseUrl);

    debugPrint('远程配置获取成功：$configFileUrl');
    debugPrint('自动链接：$autoProfilesUrl');
    debugPrint('手动链接：$manualProfileUrl');
    debugPrint('域名替换规则：$domainReplacementRules');

    return true;
  } catch (error, stackTrace) {
    debugPrint('获取远程配置失败：$baseUrl，$error\n$stackTrace');
    return false;
  }
}


// ============================================================
// 请求远程文本
// ============================================================

static Future<Map<String, dynamic>?> requestRemoteText(
  String requestUrl,
) async {

  final httpClient = HttpClient()
    ..connectionTimeout = const Duration(seconds: 18);

  try {

    final request = await httpClient
        .getUrl(Uri.parse(requestUrl))
        .timeout(const Duration(seconds: 18));


    final response = await request
        .close()
        .timeout(const Duration(seconds: 18));


    final responseBody = await response
        .transform(
          const Utf8Decoder(allowMalformed: true),
        )
        .join()
        .timeout(const Duration(seconds: 18));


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

// ============================================================
// 获取远程 APP 更新配置
// 从现有 config.txt 的 <app> 区块读取版本号、更新说明和各平台下载地址。
// ============================================================
@visibleForTesting
static Future<Map<String, String>?> Function()? appUpdateConfigLoaderOverrideForTesting;

static Future<Map<String, String>?> getRemoteAppUpdateConfig() async {
  final testLoader = appUpdateConfigLoaderOverrideForTesting;
  if (testLoader != null) return testLoader();
  try {
    // 更新检测时重新获取远程配置，确保使用最新的版本信息。
    await fetchRemoteConfig(forceRefresh: true);

    final cache = await readConfigCache();
    if (cache == null) {
      debugPrint('没有可用的远程配置缓存，无法检测 APP 更新');
      return null;
    }

    final appSection = getConfigSection(cache.content, 'app');
    if (appSection.isEmpty) {
      debugPrint('远程 config.txt 中没有找到 <app> 区块');
      return null;
    }

    final result = <String, String>{};

    for (final line in appSection.split(RegExp(r'\r?\n'))) {
      final text = line.trim();
      if (text.isEmpty) continue;

      final separator = text.indexOf(':');
      if (separator <= 0) continue;

      final key = text.substring(0, separator).trim();
      var value = text.substring(separator + 1).trim();

      // 去掉每条配置末尾的分号。
      if (value.endsWith(';')) {
        value = value.substring(0, value.length - 1).trim();
      }

      result[key] = value;
    }

    if ((result['版本号'] ?? '').isEmpty) {
      debugPrint('远程 APP 更新配置缺少版本号');
      return null;
    }

    debugPrint('远程 APP 更新配置读取成功：版本 ${result['版本号']}');
    return result;
  } catch (error, stackTrace) {
    debugPrint('读取远程 APP 更新配置失败：$error\n$stackTrace');
    return null;
  }
}


  // 根据当前系统读取 <app> 区块对应的平台下载地址，优先使用地址 1。
  static String getRemoteAppUpdateDownloadUrl(Map<String, String> config) {
    final platformKey = Platform.isAndroid
        ? 'Android'
        : Platform.isWindows
            ? 'Windows'
            : Platform.isIOS
                ? 'iOS'
                : Platform.isMacOS
                    ? 'macOS'
                    : Platform.isLinux
                        ? 'Linux'
                        : '';

    if (platformKey.isEmpty) return '';

    final first = (config['${platformKey}下载地址1'] ?? '').trim();
    final second = (config['${platformKey}下载地址2'] ?? '').trim();
    final selected = first.isNotEmpty ? first : second;

    final uri = Uri.tryParse(selected);
    if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http')) {
      return '';
    }
    return selected;
  }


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

  // 解析日志显示开关，未配置时默认隐藏。
  final logsValue = configContent
      .split(RegExp(r'\r?\n'))
      .map((line) => readConfigValue(line, 'showLogs'))
      .firstWhere((value) => value.isNotEmpty, orElse: () => '')
      .toLowerCase();
  showLogs = logsValue == 'true';


  // 解析注册模式，未配置时默认使用 A 普通邮箱注册。
  final registrationModeValue = configContent
      .split(RegExp(r'\r?\n'))
      .map((line) => readConfigValue(line, 'purchaseRegistrationMode'))
      .firstWhere((value) => value.isNotEmpty, orElse: () => '')
      .toLowerCase();

  purchaseRegistrationMode = registrationModeValue == 'true';

  // 解析 website：每个花括号代表一个分类标题或网站项目。
  final websiteConfig = getConfigSection(configContent, 'website');
  websiteNavigation = RegExp(r'\{([^}]*)\}')
      .allMatches(websiteConfig)
      .map((match) {
        final item = <String, String>{};
        for (final field in RegExp(
          r'(zh_title|en_title|url|img)\s*:\s*"([^"]*)"',
        ).allMatches(match.group(1) ?? '')) {
          item[field.group(1)!] = field.group(2)!;
        }
        return item;
      })
      .where((item) =>
          (item['zh_title']?.isNotEmpty == true ||
              item['en_title']?.isNotEmpty == true))
      .toList();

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
    } else if (configName == 'manualProfileUrl') {
      manualProfileUrl = configValue;
    } else if (configName == 'manualPaidProfilesUrl') {
      manualPaidProfilesUrl = configValue;      
    } else if (configName == 'user_api') {
      user_api = configValue;       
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
  debugPrint('付费配置地址：$manualPaidProfilesUrl');
}


// ============================================================
// 替换订阅链接中的域名
// 只在实际请求网络时调用
// 不修改原始保存的订阅地址
// ============================================================

static Future<String> replaceSubscriptionDomain(
  String originalUrl,
) async {

/*
  if (originalUrl.isEmpty || domainReplacementRules.isEmpty) {
    return originalUrl;
  }
*/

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

  // 原有域名规则全部替换完成后，再替换用户参数。
  //replacedUrl = replaceUserVariables(replacedUrl);
  replacedUrl = await replaceUserVariables(replacedUrl);

  return replacedUrl;
}


/// 替换用户参数。
static Future<String> replaceUserVariables(String originalUrl) async {
  // 先判断原 URL 是否包含用户参数。
  final hasUserVariables =
      originalUrl.contains('【会员') ||
      originalUrl.contains('VIP]') ||
      originalUrl.contains('【vip') ||
      originalUrl.contains('{vip}') ||
      originalUrl.contains('{id}') ||
      originalUrl.contains('{ID}') ||
      originalUrl.contains('{user_id}') ||
      originalUrl.contains('{user_email}') ||
      originalUrl.contains('{invite_code}');


  // 包含用户参数且不是 VIP，就等待用户确认。
  if (hasUserVariables && !isVip) {
    final context = rootNavKey.currentState?.overlay?.context;

    if (context != null) {
      _vipPromptShowing = true;

      try {
        await showDialog<void>(
          context: context,
          useRootNavigator: true,
          barrierDismissible: false,
          builder: (dialogContext) {
            final isChinese = Localizations.localeOf(dialogContext)
                  .languageCode == 'zh';

            return AlertDialog(
              title: Text(
                isChinese ? 'VIP 专属配置' : 'VIP Exclusive Configuration',
              ),
              content: Text(
                isChinese
                    ? '该配置仅限 VIP 会员使用，请开通 VIP 后再使用。'
                    : 'This configuration is available to VIP members only. Please upgrade to VIP to use it.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: Text(isChinese ? '确定' : 'OK'),
                ),
              ],
            );
          },


        );
      } finally {
        _vipPromptShowing = false;
      }
    }

    return '';
  }

  // VIP 正常替换用户参数。
  String result = originalUrl;
  result = result.replaceAll('{VIP}', '');
  result = result.replaceAll('{user_id}', userId);
  result = result.replaceAll('{id}', userId);
  result = result.replaceAll('{ID}', userId);
  result = result.replaceAll('{email}', userEmail);  
  result = result.replaceAll('{user_email}', userEmail);
  result = result.replaceAll('{invite_code}', inviteCode);
  result = result.replaceAll('{sjc}', DateTime.now().millisecondsSinceEpoch.toString()); // 毫秒时间戳
  result = result.replaceAll('{', '');
  result = result.replaceAll('}', '');
  result = result.replaceAll(RegExp(r'【[^】]*】'), '');
  result = result.replaceAll(RegExp(r'\[[^\]]*\]'), '');
  debugPrint("替换后地址："+result);
  return result;
}



// ============================================================
// 手动免费配置列表
// 测试地址以后只需要修改这里。
// ============================================================


// 点击主页右上角 + 号时，打开付费配置底部弹窗。
static Future<void> showManualFreeProfiles(
  BuildContext context,
) async {
   debugPrint('付费配置地址:' + manualPaidProfilesUrl);
  if (manualPaidProfilesUrl.trim().isEmpty) return;
  debugPrint('付费配置被调用');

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
    throw StateError('自动免费配置地址尚未设置');
  }

  final httpClient = ref.read(httpClientProvider);
  final isChinese = ref.read(localePreferencesProvider).name.startsWith('zh');
  final region = ref.read(ConfigOptions.region);

  try {
    // 获取远程免费配置列表；只替换实际请求地址，不改动保存的原始链接。
    final response = await httpClient.get(
      await replaceSubscriptionDomain(sourceUrl),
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
          ? '请手动添加配置，即将打开配置添加选项。'
          : 'Please add a profile manually. The profile options will open shortly.');          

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


  // ============================================================
  // 生成连接专用配置
  // 1. 获取原始配置对应的 Core 完整 JSON。
  // 2. 根据远程域名替换规则修改节点服务器地址。
  // 3. 写入固定临时文件，不修改原始配置。
  // 4. 返回临时配置文件路径。
  // ============================================================
  static Future<String> generateConnectionConfig(
    WidgetRef ref,
    String profileId,
  ) async {
    // 获取原始配置文件路径。
    final profilePathResolver = ref.read(profilePathResolverProvider);
    final originalFile = profilePathResolver.file(profileId);
  
    if (!await originalFile.exists()) {
      throw StateError('原始配置文件不存在：${originalFile.path}');
    }
  
    // 让 Core 将原始配置解析成完整 JSON。
    final core = ref.read(hiddifyCoreServiceProvider);
    final configResult = await core
        .generateFullConfigByPath(originalFile.path)
        .run();
  
    final fullConfig = configResult.match(
      (error) => throw StateError('生成 Core 完整配置失败：$error'),
      (content) => content,
    );
  
    // 解析完整 JSON。
    final Map<String, dynamic> config =
        jsonDecode(fullConfig) as Map<String, dynamic>;
  
    // 递归替换所有节点 outbound 中的 server 地址。
    void replaceNodeServers(dynamic value) {
      if (value is Map) {
        // 只处理具有 type 和 server 字段的 outbound 节点。
        if (value['type'] is String && value['server'] is String) {
          value['server'] = replaceSubscriptionDomain(
            value['server'] as String,
          );
        }
  
        // 继续处理嵌套对象。
        for (final item in value.values) {
          replaceNodeServers(item);
        }
      } else if (value is List) {
        // 继续处理数组中的对象。
        for (final item in value) {
          replaceNodeServers(item);
        }
      }
    }
  
    replaceNodeServers(config);
  
    // 获取固定临时文件，每次连接时覆盖。
    final tempFile = profilePathResolver.tempFile('connection_temp');
  
    await tempFile.parent.create(recursive: true);
  
    // 写入替换后的完整配置。
    await tempFile.writeAsString(
      const JsonEncoder.withIndent('  ').convert(config),
      flush: true,
    );
  
    debugPrint('连接临时配置已生成：${tempFile.path}');
  
    return tempFile.path;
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
    return const MemberCenterContent();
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
      MemberPage.parseRemoteConfig(
        MemberPage.decodeConfigIfBase64(cachedConfig.content),
      );

      if (cachedConfig.isFresh) {
        debugPrint('本地 config.txt 未过期，直接使用缓存。');
        setState(() {
          _checkingCache = false;
          _initialized = true;
        });
        
        await MemberPage.autoDeleteMatchingSubscriptions(ref);//自动删除配置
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
        await MemberPage.autoDeleteMatchingSubscriptions(ref);//自动删除配置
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
  final bool loginFree;
  // 会员专属节点：需要根据 userId 判断是否有使用权限。
  final bool memberExclusive;
  final bool memberIdUnlocked;

  const _ManualProfileItem.subscription(
    this.subscription, {
    this.loginFree = false,
    this.memberExclusive = false,
    this.memberIdUnlocked = false,
  }) : singleNode = null;

  const _ManualProfileItem.singleNode(
    this.singleNode, {
    this.loginFree = false,
    this.memberExclusive = false,
    this.memberIdUnlocked = false,
  }) : subscription = null;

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

  // 缓存 SVG 图标的加载任务，避免界面重建时重复请求。
  final Map<String, Future<Uint8List?>> _svgIconCache = {};

  @override
  void initState() {
    super.initState();
    _loadProfiles();
  }

  // 自动识别付费配置是普通 JSON 还是 Base64 / Base64URL 编码的 JSON。
  Map<String, dynamic> _parsePaidProfilesJson(dynamic responseData) {
    if (responseData is Map) {
      return Map<String, dynamic>.from(responseData);
    }

    final original = responseData.toString().trim();
    if (original.isEmpty) {
      throw const FormatException('付费配置内容为空');
    }

    // 优先按普通 JSON 解析。
    try {
      final decodedJson = jsonDecode(original);
      if (decodedJson is Map) {
        return Map<String, dynamic>.from(decodedJson);
      }
    } catch (_) {
      // 普通 JSON 解析失败时，再尝试 Base64。
    }

    var encoded = original.replaceAll(RegExp(r'\s+'), '');
    if (encoded.isEmpty ||
        !RegExp(r'^[A-Za-z0-9+/_=-]+$').hasMatch(encoded)) {
      throw const FormatException('付费配置既不是有效 JSON，也不是有效 Base64');
    }

    // 同时兼容标准 Base64 和 Base64URL。
    encoded = encoded.replaceAll('-', '+').replaceAll('_', '/');
    while (encoded.length % 4 != 0) {
      encoded += '=';
    }

    try {
      final decodedText = utf8.decode(
        base64Decode(encoded),
        allowMalformed: false,
      ).trim();
      final decodedJson = jsonDecode(decodedText);

      if (decodedJson is! Map) {
        throw const FormatException('Base64 解码后的内容不是 JSON 对象');
      }

      return Map<String, dynamic>.from(decodedJson);
    } catch (error) {
      throw FormatException('付费配置 Base64 解码或 JSON 解析失败：$error');
    }
  }

  // 关键词在任意语言标签中出现，即表示登录后可免费使用。
  bool _containsLoginFreeKeyword(dynamic value) {
    const keywords = ['登录可用', '限时免费', '免费使用', '免费试用'];

    if (value is String) {
      return keywords.any((keyword) => value.contains(keyword));
    }
    if (value is Map) {
      return value.values.any(_containsLoginFreeKeyword);
    }
    if (value is Iterable) {
      return value.any(_containsLoginFreeKeyword);
    }
    return false;
  }

  // 根据登录状态、配置权限判断是否显示锁图标。
  bool _isProfileLocked(
    bool loginFree, {
    bool memberExclusive = false,
    bool memberIdUnlocked = false,
  }) {
    // 会员专属节点按 userId 判断；未登录时仍沿用原来的登录锁定规则。
    if (memberExclusive) return !MemberPage.isLoggedIn || !memberIdUnlocked;
    return !MemberPage.isLoggedIn || (!loginFree && !MemberPage.isVip);
  }

  // 检查会员专属标记。单节点会递归检查 JSON 中所有 server 字段，
  // 避免 server 实际位于 outbounds 内时漏掉专属权限。
  ({bool exclusive, bool showAll, bool idMatched}) _checkMemberExclusive(
    dynamic value,
  ) {
    String collectServerText(dynamic data) {
      if (data is Map) {
        final parts = <String>[];
        for (final entry in data.entries) {
          if (entry.key.toString() == 'server' && entry.value != null) {
            parts.add(entry.value.toString());
          }
          parts.add(collectServerText(entry.value));
        }
        return parts.join(' ');
      }
      if (data is Iterable) {
        return data.map(collectServerText).join(' ');
      }
      return '';
    }

    // 传入单节点 JSON 时只检查 server 字段；传入订阅 URL 时直接检查文本。
    final text = value is Map || value is Iterable
        ? collectServerText(value)
        : value?.toString() ?? '';
    const exclusiveKeywords = ['专属', '私人', '定制'];
    final exclusive = exclusiveKeywords.any(text.contains);
    // 「全部显示」只控制列表显示，不作为解锁条件。
    final showAll = text.contains('全部显示');
    final currentUserId = MemberPage.userId.trim();
    final idMatched = currentUserId.isNotEmpty && text.contains(currentUserId);
    return (exclusive: exclusive, showAll: showAll, idMatched: idMatched);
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
      // 先恢复本地会话和 VIP 状态，保证重启 App 后权限判断正确。
      await MemberPage.restoreCachedMemberStatus();

      final url = MemberPage.manualPaidProfilesUrl;
      final response = await ref
          .read(httpClientProvider)
          .get(url)
          .timeout(const Duration(seconds: 45));

      if (response.statusCode != 200) {
        throw Exception('HTTP \${response.statusCode}');
      }

      // 自动识别普通 JSON、Base64 和 Base64URL 格式。
      final json = _parsePaidProfilesJson(response.data);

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
          final memberRule = _checkMemberExclusive(sublink);
          // 「全部显示」只控制列表可见性；没有匹配当前 userId 时仍保持锁定。
          if (memberRule.exclusive &&
              !(memberRule.showAll || memberRule.idMatched)) {
            continue;
          }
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
              _ManualProfileItem.subscription(
                profile,
                loginFree: _containsLoginFreeKeyword(item['tags']),
                memberExclusive: memberRule.exclusive,
                memberIdUnlocked: memberRule.idMatched,
              ),
            );
          }
          continue;
        }

        // 单节点项目：「全部显示」只控制列表可见性；解锁仍必须匹配当前 userId。
        // 递归检查单节点 JSON 内所有 server 字段（包括 outbounds[].server）。
        final memberRule = _checkMemberExclusive(item);
        if (memberRule.exclusive &&
            !(memberRule.showAll || memberRule.idMatched)) {
          continue;
        }
        final rawOutbounds = item['outbounds'];
        if (rawOutbounds is List && rawOutbounds.isNotEmpty) {
          final hasTag = rawOutbounds.any(
            (outbound) =>
                outbound is Map &&
                outbound['tag'] != null &&
                outbound['tag'].toString().trim().isNotEmpty,
          );

          if (hasTag) {
            final nodeTag = rawOutbounds
                .whereType<Map>()
                .map((outbound) => outbound['tag']?.toString().trim() ?? '')
                .firstWhere((tag) => tag.isNotEmpty, orElse: () => '');

            loadedProfiles.add(
              _ManualProfileItem.singleNode(
                item,
                loginFree: _containsLoginFreeKeyword(nodeTag),
                memberExclusive: memberRule.exclusive,
                memberIdUnlocked: memberRule.idMatched,
              ),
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
        final isChinese = Localizations.localeOf(context).languageCode == 'zh';
        _error = isChinese
            ? '获取配置失败\n(请检查当前网络或代理连接后重试。)'
            : 'Failed to get configuration';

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

  // 下载 SVG 图标数据；网络请求失败时返回 null。
  Future<Uint8List?> _loadSvgIcon(String url) {
    return _svgIconCache.putIfAbsent(url, () async {
      try {
        final response = await ref.read(httpClientProvider).get<List<int>>(
              url,
              responseType: ResponseType.bytes,
            );
        final data = response.data;
        if (response.statusCode == 200 && data != null && data.isNotEmpty) {
          return Uint8List.fromList(data);
        }
      } catch (error) {
        debugPrint('加载 SVG 图标失败：$url，$error');
      }
      return null;
    });
  }

  // 加载远程图片，失败时回退到对应默认图标。
  Widget _buildRemoteIcon(String? iconUrl, IconData fallback) {
    const size = 34.0;
    if (iconUrl == null) return Icon(fallback, size: size);

    final extension = Uri.tryParse(iconUrl)?.path.toLowerCase().split('.').last ?? '';
    if (extension == 'svg') {
      return FutureBuilder<Uint8List?>(
        future: _loadSvgIcon(iconUrl),
        builder: (context, snapshot) {
          final bytes = snapshot.data;
          if (snapshot.connectionState != ConnectionState.done ||
              bytes == null ||
              bytes.isEmpty) {
            return Icon(fallback, size: size);
          }
          return SvgPicture.memory(
            bytes,
            width: size,
            height: size,
            fit: BoxFit.contain,
          );
        },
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

  // 登录可用配置未登录时显示提示，不执行配置添加。
  Future<void> _showLoginRequiredMessage() async {
    final isChinese =
        ref.read(localePreferencesProvider).name.startsWith('zh');

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(isChinese ? '请先登录' : 'Login required'),
        content: Text(
          isChinese
              ? '请先登录会员账号，然后再使用此配置。'
              : 'Please log in to your account before using this profile.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(isChinese ? '知道了' : 'OK'),
          ),
        ],
      ),
    );
  }

  // 未开通 VIP 时显示提示，不执行配置添加。
  Future<void> _showVipRequiredMessage() async {
    final isChinese =
        ref.read(localePreferencesProvider).name.startsWith('zh');

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(isChinese ? 'VIP 会员专属' : 'VIP Members Only'),
        content: Text(
          isChinese
              ? '该配置仅限 VIP 会员使用，请开通 VIP 后再添加。'
              : 'This profile is available to VIP members only. Please become a VIP member to use it.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(isChinese ? '知道了' : 'OK'),
          ),
        ],
      ),
    );
  }

  // 会员专属节点没有匹配 userId 时，提示用户该节点不属于当前账号。
  void _showMemberIdRequiredMessage() {
    final isChinese = Localizations.localeOf(context).languageCode == 'zh';
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            isChinese ? '该配置为指定会员专属配置，当前账号暂无使用权限。如需开通，请联系客服购买。' : 'This is an exclusive member profile and your account does not have access. Please contact customer support to purchase access.',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  // 专属定制配置：先展示远程 consent 说明，用户确认后再检查当前账号 ID。
  void _showCustomProfileContactMessage() {
    final isChinese = Localizations.localeOf(context).languageCode == 'zh';
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            isChinese
                ? '该配置为专属定制配置，如有需要，请联系客服定制后再使用。'
                : 'This is a VIP custom configuration. If you need it, please contact customer support to request customization before using it.',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  // 统一处理付费配置点击：先检查登录；订阅专属配置可先展示 consent，再检查账号 ID。
  void _handlePaidProfileTap({
    required bool loginFree,
    required Future<void> Function() addProfile,
    bool memberExclusive = false,
    bool memberIdUnlocked = false,
    bool memberIdCheckAfterConsent = false,
    bool vipCheckAfterConsent = false,
  }) {
    if (!MemberPage.isLoggedIn) {
      _showLoginRequiredMessage();
      return;
    }
    if (memberExclusive && !memberIdUnlocked) {
      if (memberIdCheckAfterConsent) {
        addProfile();
        return;
      }
      _showMemberIdRequiredMessage();
      return;
    }
    if (!loginFree && !MemberPage.isVip && !vipCheckAfterConsent) {
      _showVipRequiredMessage();
      return;
    }
    addProfile();
  }

  // 订阅卡片沿用原 FreeBtn 的样式和点击逻辑，并增加远程图标。
  Widget _buildSubscriptionCard(
    FreeProfile profile, {
    required bool loginFree,
    bool memberExclusive = false,
    bool memberIdUnlocked = false,
  }) {
    final locale = ref.watch(localePreferencesProvider);
    final isFa = locale.name == AppLocale.fa.name;
    final title = isFa ? profile.title.fa : profile.title.en;
    final tags = isFa ? profile.tags.fa : profile.tags.en;
    final parsedTitle = _parseIconTitle(title);
    final theme = Theme.of(context);

    return Material(
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: () => _handlePaidProfileTap(
          loginFree: loginFree,
          memberExclusive: memberExclusive,
          memberIdUnlocked: memberIdUnlocked,
          memberIdCheckAfterConsent: memberExclusive,
          vipCheckAfterConsent: true,
          addProfile: () => _addSubscriptionProfile(
            profile,
            checkMemberIdAfterConsent: memberExclusive,
            memberIdUnlocked: memberIdUnlocked,
            checkVipAfterConsent: !loginFree,
          ),
        ),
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
              // 未满足当前配置权限时，在卡片右侧显示锁图标。
              if (_isProfileLocked(
                loginFree,
                memberExclusive: memberExclusive,
                memberIdUnlocked: memberIdUnlocked,
              ))
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: Icon(
                    !MemberPage.isLoggedIn && loginFree
                        ? Icons.lock_open
                        : Icons.lock_outline,
                    size: 20,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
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
  Future<void> _addSubscriptionProfile(
    FreeProfile profile, {
    bool checkMemberIdAfterConsent = false,
    bool memberIdUnlocked = false,
    bool checkVipAfterConsent = false,
  }) async {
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

    // 专属定制配置先展示 consent；用户确认后，若当前账号没有匹配 ID，则提示联系客服。
    if (checkMemberIdAfterConsent && !memberIdUnlocked) {
      _showCustomProfileContactMessage();
      return;
    }

    // 付费订阅先展示 consent；用户确认后再检查 VIP 权限。
    if (checkVipAfterConsent && !MemberPage.isVip) {
      await _showVipRequiredMessage();
      return;
    }

    final isChinese = ref.read(localePreferencesProvider).name.startsWith('zh');
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        insetPadding: EdgeInsets.zero,
        contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        content: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            ),
            const SizedBox(width: 14),
            Text(isChinese ? '正在添加……' : 'Adding...'),
          ],
        ),
      ),
    );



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

      // 与其他订阅配置保持一致，直接使用原版 addManual 添加流程。
      await ref.read(addProfileNotifierProvider.notifier).addManual(
            url: profile.sublink,
            userOverride: userOverride,
          ).timeout(const Duration(seconds: 30));
    } catch (error, stackTrace) {
      debugPrint('添加付费订阅失败：$error\n$stackTrace');
      if (error is TimeoutException && mounted) {
        ref.read(inAppNotificationControllerProvider).showErrorToast(
          isChinese ? '添加超时，请检查网络后重试。' : 'Adding timed out. Please check your network and try again.',
        );
      }
    } finally {
      if (mounted) {
        Navigator.of(context, rootNavigator: true).pop();
      }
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
    /*
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(isChinese ? '正在添加……' : 'Adding...'),
      ),
    );
    */
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        insetPadding: EdgeInsets.zero,
        contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        content: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            ),
            const SizedBox(width: 14),
            Text(isChinese ? '正在添加……' : 'Adding...'),
          ],
        ),
      ),
    );


    try {
      await ref.read(addProfileNotifierProvider.notifier).addConfig(
            jsonEncode(node),
            name: name,
          ).timeout(const Duration(seconds: 30));
    } catch (error, stackTrace) {
      debugPrint('添加付费单节点失败：$error\n$stackTrace');
      if (error is TimeoutException && mounted) {
        ref.read(inAppNotificationControllerProvider).showErrorToast(
          isChinese ? '添加超时，请检查网络后重试。' : 'Adding timed out. Please check your network and try again.',
        );
      }
    } finally {
      if (mounted) {
        Navigator.of(context, rootNavigator: true).pop();
      }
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
                          return _buildSubscriptionCard(
                            item.subscription!,
                            loginFree: item.loginFree,
                            memberExclusive: item.memberExclusive,
                            memberIdUnlocked: item.memberIdUnlocked,
                          );
                        }

                        // 单节点显示 tag 名称，点击后走 addConfig。
                        final node = item.singleNode!;
                        return Card(
                          margin: EdgeInsets.zero,
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: () => _handlePaidProfileTap(
                              loginFree: item.loginFree,
                              memberExclusive: item.memberExclusive,
                              memberIdUnlocked: item.memberIdUnlocked,
                              addProfile: () => _addSingleNode(node),
                            ),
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
                                  // 未满足当前配置权限时，在卡片右侧显示锁图标。
                                  if (_isProfileLocked(
                                    item.loginFree,
                                    memberExclusive: item.memberExclusive,
                                    memberIdUnlocked: item.memberIdUnlocked,
                                  ))
                                    Padding(
                                      padding: const EdgeInsets.only(left: 8),
                                      child: Icon(
                                        !MemberPage.isLoggedIn && item.loginFree
                                            ? Icons.lock_open
                                            : Icons.lock_outline,
                                        size: 20,
                                        color: theme.colorScheme.onSurfaceVariant,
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






// ============================================================
// 会员中心完整功能
// 登录、注册、VIP、动态支付方式、订单、卡密、账号资料。
// 所有会员 API 请求统一从 MemberPage.user_api 读取地址。
// ============================================================

class MemberCenterContent extends ConsumerStatefulWidget {
  const MemberCenterContent({super.key});

  @override
  ConsumerState<MemberCenterContent> createState() => _MemberCenterContentState();
}

class _MemberSessionExpiredException implements Exception {
  const _MemberSessionExpiredException();

  @override
  String toString() => 'Member session expired';
}

class _MemberCenterContentState extends ConsumerState<MemberCenterContent> with WidgetsBindingObserver {
  static const String _cookieKey = 'member_session_cookie';
  static const String _profileCacheKey = 'member_profile_cache';
  static const String _profileRefreshTimeKey = 'member_profile_refresh_time';
  static const Duration _profileRefreshInterval = Duration(hours: 24);
  static const String _catalogCacheKey = 'member_catalog_cache';
  static const Duration _catalogCacheDuration = Duration(hours: 1);
  static const String _registrationCountKey = 'member_local_registration_count';
  static const String _registrationLastTimeKey = 'member_local_registration_last_time';
  static const String _registrationOrdersKey = 'member_local_registration_orders';

  // 页面不等待会员接口：先显示登录/注册入口，资料在后台验证。
  bool _loading = false;
  bool _busy = false;
  bool _loggedIn = false;
  bool _showRegister = false;
  bool _purchaseExpanded = false;
  bool _ordersExpanded = false;
  bool _ordersLoading = false;
  // 工单与客服：默认折叠，展开时才请求后端。
  bool _supportExpanded = false;
  bool _supportLoading = false;
  List<Map<String, dynamic>> _supportConversations = [];
  String? _openingSupportId;
  bool _supportWasAway = false;
  bool _supportRefreshScheduled = false;
  bool _catalogLoading = false;
  bool _showPasswordTools = false;
  bool _showEmailTools = false;

  String _cookie = '';
  String _error = '';
  String _notice = '';
  bool _messageSnackBarScheduled = false;
  String _orderType = 'member';
  String _successDialogOrderNo = '';

  Map<String, dynamic> _user = {};
  Map<String, dynamic> _vip = {};
  Map<String, dynamic>? _paymentResult;
  // 未登录时创建、登录后仍未完成的注册订单，独立于当前账号的会员订单展示。
  Map<String, dynamic>? _pendingRegistrationPaymentResult;
  bool _pendingRegistrationExpanded = false;

  List<Map<String, dynamic>> _packages = [];
  List<Map<String, dynamic>> _methods = [];
  List<Map<String, dynamic>> _orders = [];

  String? _packageId;
  String? _methodCode;
  String? _currencyCode;

  final GlobalKey _paymentCardKey = GlobalKey();
  final ScrollController _pageScrollController = ScrollController();
  final _identifierController = TextEditingController();
  final _loginPasswordController = TextEditingController();
  final _registerEmailController = TextEditingController();
  final _registerPasswordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();
  final _accountIdController = TextEditingController();
  final _purchaseEmailController = TextEditingController();
  final _purchasePasswordController = TextEditingController();
  final _inviteCodeController = TextEditingController();
  final _bindInviterCodeController = TextEditingController();
  final _redeemController = TextEditingController();
  final _newEmailController = TextEditingController();
  final _currentPasswordController = TextEditingController();
  final _newPasswordController = TextEditingController();

  bool get _isChinese =>
      ref.read(localePreferencesProvider).name.startsWith('zh');

  String _t(String zh, String en) => _isChinese ? zh : en;

  bool get _hasBoundInviter =>
      (_user['invited_by_user_id'] ?? '').toString().trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _generatePurchaseAccountId();
    _initialize();
  }

  // 从其他页面返回个人中心时，如果工单区域仍展开，则刷新列表。
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final isCurrent =
        (ModalRoute.of(context)?.isCurrent ?? true) && TickerMode.of(context);
    if (!isCurrent) {
      _supportWasAway = true;
      return;
    }

    if (_supportWasAway) {
      _supportWasAway = false;
      if (_loggedIn && _supportExpanded && !_supportRefreshScheduled) {
        _supportRefreshScheduled = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _supportRefreshScheduled = false;
          if (mounted &&
              _loggedIn &&
              _supportExpanded &&
              (ModalRoute.of(context)?.isCurrent ?? true)) {
            _loadSupportConversations();
          }
        });
      }
    }
  }

  // 从后台返回前台时触发一次本地重建，按当前时间重新计算 VIP 剩余天数，不请求后端。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted && _loggedIn) {
      setState(() {});
    }
  }

  // 本地生成 8 位数字账号 ID，不额外请求后端。
  void _generatePurchaseAccountId() {
    final random = math.Random.secure();
    _accountIdController.text =
        (10000000 + random.nextInt(90000000)).toString();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _identifierController.dispose();
    _loginPasswordController.dispose();
    _registerEmailController.dispose();
    _registerPasswordController.dispose();
    _confirmPasswordController.dispose();
    _accountIdController.dispose();
    _purchaseEmailController.dispose();
    _purchasePasswordController.dispose();
    _inviteCodeController.dispose();
    _bindInviterCodeController.dispose();
    _redeemController.dispose();
    _newEmailController.dispose();
    _currentPasswordController.dispose();
    _newPasswordController.dispose();
    _pageScrollController.dispose();
    super.dispose();
  }

  Map<String, dynamic> _mapOf(dynamic value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    return <String, dynamic>{};
  }

  String _errorText(dynamic data) {
    final map = _mapOf(data);
    final message = (map['message'] ?? '').toString().trim();
    final detail = (map['detail'] ?? '').toString().trim();
    if (message.isEmpty && detail.isEmpty) {
      return _t('请求失败，请稍后重试', 'Request failed. Please try again.');
    }
    if (detail.isEmpty || detail == message) return message.isEmpty ? detail : message;
    if (message.isEmpty) return detail;
    return message + '\n' + detail;
  }

  Future<Map<String, dynamic>> _request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? body,
    bool saveSessionCookie = false,
  }) async {
    final base = MemberPage.user_api.trim().replaceFirst(RegExp(r'/+$'), '');
    if (base.isEmpty) {
      throw Exception(_t(
        '尚未配置 user_api，请先在远程 config.txt 中设置 API 地址。',
        'user_api is not configured in remote config.txt.',
      ));
    }

    final client = HttpClient();
    try {
      final uri = Uri.parse(base + path);
      // 中文请求统一携带 lang=zh，保留接口原有查询参数。
      final language = ref.read(localePreferencesProvider).name;
      final timestamp = DateTime.now().millisecondsSinceEpoch;

      final requestUri = _isChinese
          ? uri.replace(queryParameters: {
              ...uri.queryParameters,
              'lang': language,
              't': timestamp.toString(),
              //'lang': 'zh',
            })
          : uri;
      final request = await client.openUrl(
        method,
        requestUri,
      ).timeout(const Duration(seconds: 20));
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      request.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      if (_cookie.isNotEmpty) {
        request.headers.set(HttpHeaders.cookieHeader, _cookie);
      }
      if (body != null) {
        request.add(utf8.encode(jsonEncode(body)));
      }

      final response = await request.close().timeout(const Duration(seconds: 30));
      final responseText = await utf8.decoder.bind(response).join();
      Map<String, dynamic> data;
      try {
        data = _mapOf(jsonDecode(responseText));
      } catch (_) {
        throw Exception(_t(
          '服务器返回了无法识别的数据。',
          'The server returned an invalid response.',
        ));
      }

      if (saveSessionCookie) {
        final setCookies = response.headers['set-cookie'] ?? const <String>[];
        for (final item in setCookies) {
          final match = RegExp(r'member_session=([^;]+)').firstMatch(item);
          if (match != null) {
            _cookie = 'member_session=' + match.group(1)!;
            final prefs = await SharedPreferences.getInstance();
            await prefs.setString(_cookieKey, _cookie);
            break;
          }
        }
      }

      if (path == '/api/me' && response.statusCode == 401) {
        throw const _MemberSessionExpiredException();
      }

      if (response.statusCode < 200 ||
          response.statusCode >= 300 ||
          data['success'] == false) {
        throw Exception(_errorText(data));
      }
      return data;
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _initialize() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _cookie = prefs.getString(_cookieKey) ?? '';

      if (_cookie.isNotEmpty) {
        // 先恢复本地资料，避免每次启动都请求会员接口。
        final cachedProfile = prefs.getString(_profileCacheKey);
        if (cachedProfile != null && cachedProfile.isNotEmpty) {
          try {
            final cachedData = _mapOf(jsonDecode(cachedProfile));
            final cachedUser = _mapOf(cachedData['user']);
            if (cachedUser.isNotEmpty) {
              _applyProfile(cachedUser);
            }
          } catch (error) {
            debugPrint('读取本地会员资料缓存失败：$error');
          }
        }

        final lastRefreshTime = prefs.getInt(_profileRefreshTimeKey) ?? 0;
        final refreshDue = lastRefreshTime <= 0 ||
            DateTime.now().difference(
                  DateTime.fromMillisecondsSinceEpoch(lastRefreshTime),
                ) >=
                _profileRefreshInterval;

        // 没有本地资料（旧版本升级）或缓存已超过 24 小时，才刷新一次。
        if (!_loggedIn || refreshDue) {
          try {
            await _loadProfile();
          } on _MemberSessionExpiredException {
            // 后端明确确认会话失效，才清除本地登录状态。
            await _clearSession();
          } catch (error) {
            // 网络异常、超时或服务器故障不应导致用户被强制退出。
            debugPrint('启动时刷新会员资料失败，保留本地登录状态：$error');
          }
        }
      }
    } catch (error) {
      // 本地存储读取异常也不主动删除已有会话凭证。
      debugPrint('恢复本地会员登录状态失败：$error');
    }

    // 购买并注册模式需要在注册页面展示套餐；套餐目录有本地缓存。
    if (MemberPage.purchaseRegistrationMode && !_loggedIn) {
      await _loadCatalog();
    }
    if (!mounted) return;
    setState(() => _loading = false);
  }

  Future<void> _clearSession() async {
    _cookie = '';
    _loggedIn = false;
    MemberPage.isLoggedIn = false;
    _user = {};
    _vip = {};
    //清空用户数据
    MemberPage.userId = '';
    MemberPage.userEmail = '';
    MemberPage.inviteCode = '';
    MemberPage.isVip = false;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_cookieKey);
    await prefs.remove(_profileCacheKey);
    await prefs.remove(_profileRefreshTimeKey);
  }

  // 将会员资料同步到页面状态和 App 内共享的会员参数。
  void _applyProfile(Map<String, dynamic> user) {
    _user = user;
    _vip = _mapOf(_user['vip']);
    _loggedIn = true;
    MemberPage.isLoggedIn = true;

    MemberPage.userId = (_user['account_id'] ?? '').toString();
    MemberPage.userEmail = (_user['email'] ?? '').toString();
    MemberPage.inviteCode = (_user['invite_code'] ?? '').toString();
    MemberPage.isVip = _vip['vip_active'] == true;

    MemberPage.autoProfilesUrl = Uri.parse(MemberPage.autoProfilesUrl).replace(queryParameters: {...Uri.parse(MemberPage.autoProfilesUrl).queryParameters, 'id': MemberPage.userId}).toString();
    MemberPage.manualProfileUrl = Uri.parse(MemberPage.manualProfileUrl).replace(queryParameters: {...Uri.parse(MemberPage.manualProfileUrl).queryParameters, 'id': MemberPage.userId}).toString();
    MemberPage.manualPaidProfilesUrl = Uri.parse(MemberPage.manualPaidProfilesUrl).replace(queryParameters: {...Uri.parse(MemberPage.manualPaidProfilesUrl).queryParameters, 'id': MemberPage.userId}).toString();
  }

  Future<void> _loadProfile() async {
    // /api/me 已包含 VIP 状态，只需一次请求即可恢复完整会员资料。
    final result = await _request('/api/me');
    final user = _mapOf(result['user']);
    if (user.isEmpty) {
      throw Exception(_t('服务器未返回有效的会员资料。', 'The server returned an invalid member profile.'));
    }

    _applyProfile(user);

    // 只有成功取得最新资料后才更新时间，失败时下次启动仍会重试。
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _profileCacheKey,
      jsonEncode({'user': _user}),
    );
    await prefs.setInt(
      _profileRefreshTimeKey,
      DateTime.now().millisecondsSinceEpoch,
    );
  }

  // 本地输入校验统一使用浮动提示，不触发任何后端请求。
  void _showLocalValidation(String message) {
    if (!mounted) return;
    setState(() {
      _error = '';
      _notice = '';
    });
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
      ));
  }

  // 邮箱只做基本格式校验；邮箱是否已注册仍由后端确认。
  bool _isValidEmail(String email) =>
      RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email);

  // 检查本地注册间隔。前两个账号不受限制，从第三个账号成功创建后开始计时。
  Future<bool> _canRegisterLocally() async {
    final prefs = await SharedPreferences.getInstance();
    final count = prefs.getInt(_registrationCountKey) ?? 0;
    if (count < MemberPage.registrationLimitStart) return true;

    final lastTime = prefs.getInt(_registrationLastTimeKey) ?? 0;
    if (lastTime <= 0) return true;

    final days = MemberPage.registrationLimitDays < 1
        ? 1
        : MemberPage.registrationLimitDays;
    final allowedAt = DateTime.fromMillisecondsSinceEpoch(lastTime)
        .add(Duration(days: days));
    if (DateTime.now().isBefore(allowedAt)) {
      _showLocalValidation(_t(
        '请勿频繁注册账号，您的注册次数已达到限制，请稍后再试。',
        'Please avoid frequent registrations. You have reached the registration limit. Please try again later.',
      ));
      return false;
    }
    return true;
  }

  // 只有账号真正创建成功后才计数；付款注册通过订单号避免重复计数。
  Future<void> _recordSuccessfulRegistration({String? orderNo}) async {
    final prefs = await SharedPreferences.getInstance();
    if (orderNo != null && orderNo.trim().isNotEmpty) {
      final recordedOrders =
          prefs.getStringList(_registrationOrdersKey) ?? <String>[];
      if (recordedOrders.contains(orderNo)) return;
      recordedOrders.add(orderNo);
      if (recordedOrders.length > 100) {
        recordedOrders.removeRange(0, recordedOrders.length - 100);
      }
      await prefs.setStringList(_registrationOrdersKey, recordedOrders);
    }

    final count = prefs.getInt(_registrationCountKey) ?? 0;
    final nextCount = count + 1;
    await prefs.setInt(_registrationCountKey, nextCount);
    if (nextCount >= MemberPage.registrationLimitStart) {
      await prefs.setInt(
        _registrationLastTimeKey,
        DateTime.now().millisecondsSinceEpoch,
      );
    }
  }

  Future<void> _login() async {
    if (_busy) return;
    final identifier = _identifierController.text.trim();
    final password = _loginPasswordController.text;
    if (identifier.length < 3) {
      _showLocalValidation(_t(
        '用户名、邮箱或会员 ID 至少需要 3 位。',
        'Username, email or Member ID must be at least 3 characters.',
      ));
      return;
    }
    if (password.trim().isEmpty || password.length < 6) {
      _showLocalValidation(_t(
        '密码至少需要 6 位。',
        'Password must be at least 6 characters.',
      ));
      return;
    }

    setState(() {
      _busy = true;
      _error = '';
      _notice = '';
    });
    try {
      await _request(
        '/api/login',
        method: 'POST',
        body: {
          'identifier': identifier,
          'password': password,
        },
        saveSessionCookie: true,
      );
      await _loadProfile();
      if (!mounted) return;
      setState(() {
        // 登录前创建的注册订单属于待创建的新账号，不能混入当前登录账号的付款信息。
        if (_paymentResult != null && _orderType == 'registration') {
          _pendingRegistrationPaymentResult = _paymentResult;
          _paymentResult = null;
        }
        _notice = _t('登录成功', 'Login successful.');
        _loginPasswordController.clear();
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _register() async {
    if (_busy) return;

    // 本地先检查邮箱和密码格式，只有输入基本有效时才请求后端。
    final email = _registerEmailController.text.trim();
    final password = _registerPasswordController.text;
    final confirmPassword = _confirmPasswordController.text;
    if (!await _canRegisterLocally()) return;
    if (!_isValidEmail(email)) {
      _showLocalValidation(_t('请输入有效的邮箱地址。', 'Enter a valid email address.'));
      return;
    }
    if (password.trim().isEmpty || password.length < 8 || password.length > 128) {
      _showLocalValidation(_t(
        '密码长度必须为 8 至 20 位。',
        'Password must be 8–20 characters long.',
      ));
      return;
    }

    if (password != confirmPassword) {
      _showLocalValidation(_t('两次输入的密码不一致。', 'The passwords do not match.'));
      return;
    }

    setState(() {
      _busy = true;
      _error = '';
      _notice = '';
    });
    try {
      await _request(
        '/api/register',
        method: 'POST',
        body: {
          'email': email,
          'password': password,
          'registration_mode': 'email',
          if (_inviteCodeController.text.trim().isNotEmpty)
            'invite_code': _inviteCodeController.text.trim(),
        },
      );
      await _recordSuccessfulRegistration();
      if (!mounted) return;
      setState(() {
        _showRegister = false;
        _identifierController.text = email;
        _registerPasswordController.clear();
        _confirmPasswordController.clear();
        _notice = _t(
          '注册成功，请使用邮箱和密码登录。',
          'Registration successful. Please log in with your email and password.',
        );
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _logout() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      await _request('/api/logout', method: 'POST');
    } catch (_) {
      // 即使服务端退出请求失败，也清理本地会话，避免继续使用失效 Cookie。
    }
    await _clearSession();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _orders.clear();
      _paymentResult = null;
      _notice = _t('已退出登录', 'Signed out.');
    });
  }

  Future<void> _loadCatalog({bool force = false}) async {
    if (_catalogLoading) return;
    setState(() {
      _catalogLoading = true;
      _error = '';
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      final cached = prefs.getString(_catalogCacheKey);
      if (!force && cached != null) {
        try {
          final saved = _mapOf(jsonDecode(cached));
          final savedAt = DateTime.tryParse((saved['saved_at'] ?? '').toString());
          if (savedAt != null &&
              DateTime.now().difference(savedAt) < _catalogCacheDuration) {
            _applyCatalog(saved);
            if (mounted) setState(() => _catalogLoading = false);
            return;
          }
        } catch (_) {}
      }

      final results = await Future.wait([
        _request('/api/purchase/packages'),
        _request('/api/payment/methods'),
      ]);
      final packageData = results[0];
      final methodData = results[1];
      final catalog = <String, dynamic>{
        'packages': packageData['packages'] ?? [],
        'methods': methodData['methods'] ?? [],
        'saved_at': DateTime.now().toIso8601String(),
      };
      _applyCatalog(catalog);
      await prefs.setString(_catalogCacheKey, jsonEncode(catalog));
    } catch (error) {
      if (mounted) {
        setState(() => _error = error.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => _catalogLoading = false);
    }
  }

  void _applyCatalog(Map<String, dynamic> data) {
    _packages = (data['packages'] as List? ?? [])
        .map((item) => _mapOf(item))
        .toList();
    _methods = (data['methods'] as List? ?? [])
        .map((item) => _mapOf(item))
        .toList();
    if (_packages.isNotEmpty &&
        !_packages.any((item) => item['id'].toString() == _packageId)) {
      _packageId = _packages.first['id'].toString();
    }
    if (_methods.isNotEmpty &&
        !_methods.any((item) => item['code'].toString() == _methodCode)) {
      _methodCode = _methods.first['code'].toString();
    }
    final currencies = _selectedCurrencies;
    if (!currencies.any((item) => item['code'].toString() == _currencyCode)) {
      _currencyCode = currencies.isEmpty ? null : currencies.first['code'].toString();
    }
  }

  List<Map<String, dynamic>> get _selectedCurrencies {
    final matchingMethods = _methods.where((item) =>
        item['code'].toString() == _methodCode).toList();
    if (matchingMethods.isEmpty) return [];
    final method = matchingMethods.first;
    return (method['currencies'] as List? ?? [])
        .map((item) => _mapOf(item))
        .toList();
  }

  String _paymentFieldLabel(String key) {
    if (!_isChinese) return key.replaceAll('_', ' ');
    const labels = <String, String>{
      'pay_address': '收款地址', 'address': '收款地址',
      'pay_amount': '应付金额', 'amount': '金额',
      'pay_currency': '支付币种', 'currency': '币种',
      'network': '区块链网络', 'payment_id': '支付编号',
      'payment_status': '支付状态', 'order_no': '订单号',
      'expires_at': '订单有效期', 'price_currency': '套餐计价币种',
      'actually_paid': '已支付金额', 'purchase_id': '支付编号',
      'payin_extra_id': '附加付款信息', 'memo': '备注', 'tag': '标签',
    };
    return labels[key] ?? key.replaceAll('_', ' ');
  }

  String _paymentActionText(String type) {
    if (!_isChinese) return type;
    switch (type.toLowerCase()) {
      case 'crypto':
      case 'crypto_payment': return '加密货币转账';
      case 'url':
      case 'redirect':
      case 'payment_url': return '在线付款';
      case 'qr':
      case 'qrcode':
      case 'qr_code': return '扫码付款';
      case 'address':
      case 'wallet': return '转账付款';
      default: return type.isEmpty ? '付款' : type;
    }
  }

  String _paymentFieldValue(String key, String value) {
    if (!_isChinese) return value;
    if (key == 'payment_status' || key == 'status') {
      switch (value.toLowerCase()) {
        case 'waiting':
        case 'pending': return '等待付款';
        case 'confirming': return '确认中';
        case 'confirmed': return '已确认';
        case 'sending': return '处理中';
        case 'finished':
        case 'paid': return '支付成功';
        case 'failed':
        case 'refunded': return '支付失败 / 已退款';
        case 'expired': return '已过期';
      }
    }
    return value;
  }

  Future<void> _createPayment({required bool registration}) async {
    if (_busy) return;
    if (registration && !await _canRegisterLocally()) return;
    // 校验所选套餐、支付方式和币种仍存在于本地目录中。
    final packageExists = _packages.any((item) => item['id'].toString() == _packageId);
    final methodExists = _methods.any((item) => item['code'].toString() == _methodCode);
    final currencyExists = _selectedCurrencies.any((item) => item['code'].toString() == _currencyCode);
    if (!packageExists || !methodExists || !currencyExists) {
      _showLocalValidation(_t(
        '请先选择有效的套餐、支付方式和币种。',
        'Select a valid package, payment method and currency.',
      ));
      return;
    }
    if (registration) {
      if (!RegExp(r'^\d{8}$').hasMatch(_accountIdController.text.trim())) {
        _generatePurchaseAccountId();
      }
      if (_purchasePasswordController.text.trim().isEmpty ||
          _purchasePasswordController.text.length < 8 ||
          _purchasePasswordController.text.length > 128) {
        _showLocalValidation(_t(
          '密码长度必须为 8 至 20 位。',
          'Password must be 8–20 characters long.',
        ));
        return;
      }
      if (_purchasePasswordController.text != _confirmPasswordController.text) {
        _showLocalValidation(_t('两次输入的密码不一致。', 'The passwords do not match.'));
        return;
      }
      final email = _purchaseEmailController.text.trim();
      if (email.isNotEmpty && !_isValidEmail(email)) {
        _showLocalValidation(_t('请输入有效的邮箱地址。', 'Enter a valid email address.'));
        return;
      }
    }

    setState(() {
      _busy = true;
      _error = '';
      _notice = '';
      _paymentResult = null;
    });
    try {
      final body = <String, dynamic>{
        'order_type': registration ? 'registration' : 'member',
        'method_code': _methodCode,
        'currency_code': _currencyCode,
        'package_id': _packageId,
      };
      if (registration) {
        body['account_id'] = _accountIdController.text.trim();
        body['password'] = _purchasePasswordController.text;
        if (_purchaseEmailController.text.trim().isNotEmpty) {
          body['email'] = _purchaseEmailController.text.trim();
        }
        if (_inviteCodeController.text.trim().isNotEmpty) {
          body['inviter_code'] = _inviteCodeController.text.trim();
        }
      }
      final data = await _request('/api/payment/create', method: 'POST', body: body);
      if (!mounted) return;
      setState(() {
        _orderType = registration ? 'registration' : 'member';
        _paymentResult = data;
        _purchasePasswordController.clear();
        _confirmPasswordController.clear();
        _notice = (data['message'] ?? _t('订单创建成功', 'Order created.')).toString();
      });
      // 订单付款信息渲染后，自动滚动到付款详情卡片。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final target = _paymentCardKey.currentContext;
        if (target == null) return;
        Scrollable.ensureVisible(
          target,
          duration: const Duration(milliseconds: 450),
          curve: Curves.easeInOut,
          alignment: 0.08,
        );
      });
    } catch (error) {
      if (!mounted) return;
      final message = error.toString().replaceFirst('Exception: ', '');
      if (registration &&
          (message.contains('账号 ID 已被注册') ||
              message.contains('账号 ID 正在被') ||
              message.contains('ACCOUNT_ID_TAKEN') ||
              message.contains('ACCOUNT_ID_RESERVED'))) {
        _generatePurchaseAccountId();
        setState(() => _error = _t(
          '刚生成的会员 ID 已被占用，已自动更换一个新 ID，请重新提交订单。',
          'The generated member ID is already in use. A new ID has been generated; please submit again.',
        ));
      } else {
        setState(() => _error = message);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refreshPaymentStatus() async {
    final order = _mapOf(_paymentResult?['order']);
    final orderNo = (order['order_no'] ?? '').toString();
    if (orderNo.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      final path = _orderType == 'member'
          ? '/api/member/purchase/status?order_no='
          : '/api/purchase/status?order_no=';
      final data = await _request(path + Uri.encodeQueryComponent(orderNo));
      if (!mounted) return;
      final updatedOrder = _mapOf(data['order']);
      setState(() {
        _paymentResult = {
          ...?_paymentResult,
          'order': updatedOrder,
          'payment': {
            ..._mapOf(_paymentResult?['payment']),
            ..._mapOf(data['payment']),
          },
        };
        _notice = _orderStatusText((updatedOrder['status'] ?? '').toString());
      });
      if (updatedOrder['status'] == 'paid') {
        if (_orderType == 'registration') {
          final accountId = (updatedOrder['account_id'] ??
                  _mapOf(_paymentResult?['order'])['account_id'] ??
                  _accountIdController.text)
              .toString();
          await _showRegistrationSuccessDialog(accountId, orderNo);
        } else if (_loggedIn) {
          await _loadProfile();
        }
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // 查询登录前创建的注册订单；只更新独立保存的订单，不触碰当前账号订单。
  Future<void> _refreshPendingRegistrationStatus() async {
    final saved = _pendingRegistrationPaymentResult;
    final order = _mapOf(saved?['order']);
    final orderNo = (order['order_no'] ?? '').toString();
    if (orderNo.isEmpty || _busy) return;
    setState(() { _busy = true; _error = ''; });
    try {
      final data = await _request('/api/purchase/status?order_no=' + Uri.encodeQueryComponent(orderNo));
      if (!mounted) return;
      final updatedOrder = _mapOf(data['order']);
      setState(() {
        _pendingRegistrationPaymentResult = {
          ...?saved,
          'order': updatedOrder,
          'payment': {..._mapOf(saved?['payment']), ..._mapOf(data['payment'])},
        };
        _notice = _orderStatusText((updatedOrder['status'] ?? '').toString());
      });
      if (updatedOrder['status'] == 'paid') {
        final accountId = (updatedOrder['account_id'] ?? order['account_id'] ?? '').toString();
        await _showRegistrationSuccessDialog(accountId, orderNo);
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // 已支付订单使用绿色状态标识，未支付状态沿用主题文字颜色。
  Widget _buildOrderStatus(String status) {
    final paid = status == 'paid';
    final color = paid ? Colors.green : Theme.of(context).colorScheme.onSurfaceVariant;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(paid ? Icons.check_circle_rounded : Icons.schedule_rounded, size: 18, color: color),
        const SizedBox(width: 6),
        Text(
          _t('订单状态：', 'Status: ') + _orderStatusText(status),
          style: TextStyle(color: color, fontWeight: paid ? FontWeight.w600 : FontWeight.normal),
        ),
      ],
    );
  }

  String _orderStatusText(String status) {
    switch (status) {
      case 'paid':
        return _t('订单已支付', 'Order paid.');
      case 'pending':
        return _t('等待支付中', 'Waiting for payment.');
      case 'expired':
        return _t('订单已过期', 'Order expired.');
      case 'cancelled':
        return _t('订单已取消', 'Order cancelled.');
      case 'failed':
        return _t('订单创建失败', 'Order failed.');
      default:
        return status.isEmpty ? _t('状态未知', 'Unknown status') : status;
    }
  }

  Future<void> _loadOrders() async {
    if (_ordersLoading) return;
    setState(() {
      _ordersLoading = true;
      _error = '';
    });
    try {
      final data = await _request('/api/member/purchase/orders');
      if (!mounted) return;
      setState(() {
        _orders = (data['orders'] as List? ?? [])
            .map((item) => _mapOf(item))
            .toList();
      });
    } catch (error) {
      if (mounted) setState(() => _error = error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _ordersLoading = false);
    }
  }

  Future<void> _redeem() async {
    if (_busy) return;
    final code = _redeemController.text.trim().toUpperCase();
    if (code.length <= 10 ||
        '-'.allMatches(code).length != 3 ||
        !RegExp(r'^[A-Z0-9-]+$').hasMatch(code) ||
        code.startsWith('-') ||
        code.endsWith('-') ||
        code.contains('--')) {
      _showLocalValidation(_t(
        '卡密格式不正确，请检查卡密内容。',
        'Invalid card format.',
      ));
      return;
    }
    setState(() {
      _busy = true;
      _error = '';
      _notice = '';
    });
    try {
      final data = await _request('/api/redeem', method: 'POST', body: {'code': code});
      await _loadProfile();
      if (!mounted) return;
      setState(() {
        _redeemController.clear();
        _notice = _errorText(data);
      });
    } catch (error) {
      if (mounted) setState(() => _error = error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _updateEmail() async {
    if (_busy) return;
    final email = _newEmailController.text.trim();
    if (!_isValidEmail(email)) {
      _showLocalValidation(_t('请输入有效的邮箱地址。', 'Enter a valid email address.'));
      return;
    }
    final currentEmail = (_user['email'] ?? '').toString().trim().toLowerCase();
    if (email.toLowerCase() == currentEmail) {
      _showLocalValidation(_t(
        '新邮箱不能与当前邮箱相同。',
        'The new email must be different from your current email.',
      ));
      return;
    }
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      await _request('/api/update-email', method: 'POST', body: {
        'email': email,
      });
      await _loadProfile();
      if (!mounted) return;
      setState(() {
        _showEmailTools = false;
        _notice = _t('邮箱修改成功', 'Email updated.');
      });
    } catch (error) {
      if (mounted) setState(() => _error = error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _changePassword() async {
    if (_busy) return;
    final currentPassword = _currentPasswordController.text;
    final newPassword = _newPasswordController.text;
    if (currentPassword.trim().isEmpty) {
      _showLocalValidation(_t('请输入当前密码。', 'Enter your current password.'));
      return;
    }
    if (newPassword.trim().isEmpty ||
        newPassword.length < 8 ||
        newPassword.length > 128) {
      _showLocalValidation(_t(
        '新密码长度必须为 8 至 20 位。',
        'New password must be 8–20 characters long.',
      ));
      return;
    }
    if (currentPassword == newPassword) {
      _showLocalValidation(_t(
        '新密码不能与当前密码相同。',
        'The new password must be different from the current password.',
      ));
      return;
    }
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      await _request('/api/change-password', method: 'POST', body: {
        'current_password': currentPassword,
        'new_password': newPassword,
      });
      if (!mounted) return;
      setState(() {
        _showPasswordTools = false;
        _currentPasswordController.clear();
        _newPasswordController.clear();
        _notice = _t('密码修改成功', 'Password updated.');
      });
    } catch (error) {
      if (mounted) setState(() => _error = error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // 点击绑定入口：已绑定时展示推广福利，未绑定时打开邀请码输入框。
  Future<void> _showInvitationActionDialog() async {
    if (_hasBoundInviter) {
      await _showReferralBenefitsDialog();
      return;
    }

    _bindInviterCodeController.clear();
    var localError = '';
    var submitting = false;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogBuilderContext, setDialogState) => AlertDialog(
          title: Text(_t('绑定邀请码，领取免费 VIP', 'Bind an invitation code & claim free VIP')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(_t(
                '填写好友的邀请码，绑定成功即可自动领取免费 VIP！好友也能获得邀请奖励，双方都有福利。',
                'Enter your friend’s invitation code and receive free VIP automatically after binding! Your friend also earns an invitation reward, so both of you benefit.',
              )),
              const SizedBox(height: 6),
              Text(
                _t('邀请码绑定后不能更换，请确认填写正确。', 'An invitation code cannot be changed after binding. Please check it carefully.'),
                style: Theme.of(dialogBuilderContext).textTheme.bodySmall?.copyWith(
                  color: Theme.of(dialogBuilderContext).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _bindInviterCodeController,
                autofocus: true,
                textCapitalization: TextCapitalization.characters,
                maxLength: 32,
                decoration: InputDecoration(
                  labelText: _t('邀请人邀请码', 'Inviter code'),
                  hintText: _t('请输入邀请码', 'Enter invitation code'),
                  border: const OutlineInputBorder(),
                  counterText: '',
                ),
              ),
              if (localError.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  localError,
                  style: TextStyle(color: Theme.of(dialogBuilderContext).colorScheme.error),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: submitting ? null : () => Navigator.of(dialogContext).pop(),
              child: Text(_t('取消', 'Cancel')),
            ),
            FilledButton(
              onPressed: submitting
                  ? null
                  : () async {
                      final code = _bindInviterCodeController.text.trim().toUpperCase();
                      final ownCode = (_user['invite_code'] ?? _user['account_id'] ?? '')
                          .toString()
                          .trim()
                          .toUpperCase();

                      // 空值和自己的邀请码在本地拦截，不请求后端。
                      if (code.isEmpty) {
                        setDialogState(() => localError = _t('请先填写邀请码', 'Please enter an invitation code.'));
                        return;
                      }
                      if (code == ownCode) {
                        setDialogState(() => localError = _t('不能绑定自己的邀请码', 'You cannot bind your own invitation code.'));
                        return;
                      }

                      setDialogState(() {
                        submitting = true;
                        localError = '';
                      });
                      try {
                        final result = await _request(
                          '/api/invitation/bind',
                          method: 'POST',
                          body: {'invite_code': code},
                        );
                        if (!mounted) return;
                        final boundUser = _mapOf(result['user']);
                        setState(() {
                          _user['invited_by_user_id'] =
                              boundUser['invited_by_user_id'] ?? 'bound';
                        });

                        // 绑定成功后刷新会员资料和 VIP 状态，确保奖励到账状态立即更新。
                        try {
                          await _loadProfile();
                        } catch (_) {
                          // 绑定本身已成功；资料刷新失败时保留本地绑定状态。
                        }
                        if (!mounted) return;
                        setState(() {
                          _user['invited_by_user_id'] ??= 'bound';
                        });
                        if (dialogContext.mounted) {
                          Navigator.of(dialogContext).pop();
                        }
                        ScaffoldMessenger.of(this.context).showSnackBar(
                          SnackBar(
                            content: Text(_t(
                              '恭喜！免费 VIP 奖励已自动到账，快去体验 HiYaVPN 吧！',
                              'Congratulations! Your free VIP reward has been credited automatically. Enjoy HiYaVPN!',
                            )),
                            duration: const Duration(seconds: 4),
                          ),
                        );
                      } catch (error) {
                        if (!dialogContext.mounted) return;
                        setDialogState(() {
                          submitting = false;
                          localError = error.toString().replaceFirst('Exception: ', '');
                        });
                      }
                    },
              child: submitting
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(_t('确认绑定', 'Confirm')),
            ),
          ],
        ),
      ),
    );
  }

  // 已绑定后不再提供修改入口，点击状态按钮时展示其他获取 VIP 福利的方式。
  Future<void> _showReferralBenefitsDialog() async {
    final rewardSettings = _mapOf(_user['invitation_rewards']);
    final inviterRewardDays =
        int.tryParse((rewardSettings['inviter_reward_days'] ?? 7).toString()) ?? 7;
    final inviteeRewardDays =
        int.tryParse((rewardSettings['invitee_reward_days'] ?? 3).toString()) ?? 3;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Row(
          children: [
            Icon(Icons.check_circle_rounded, color: Theme.of(context).colorScheme.primary),
            const SizedBox(width: 8),
            Expanded(child: Text(_t('已绑定邀请人', 'Inviter bound'))),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_t(
                '你的邀请关系已经绑定，无法再次更换。',
                'Your invitation link is already bound and cannot be changed.',
              )),
              const SizedBox(height: 14),
              Text(_t('还可以这样获得更多免费 VIP：', 'Here are more ways to earn free VIP:'),
                  style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 10),
              _referralBenefitItem(
                Icons.people_alt_outlined,
                _t('邀请好友', 'Invite friends'),
                _t(
                  '分享你的专属邀请码：好友绑定后自动获得 $inviteeRewardDays 天免费 VIP，你也会自动获得 $inviterRewardDays 天 VIP 奖励！邀请越多，福利越多。',
                  'Share your personal code: friends receive $inviteeRewardDays days of free VIP automatically after binding, and you receive $inviterRewardDays VIP reward days too! The more friends you invite, the more you earn.',
                ),
              ),
              const SizedBox(height: 12),
              _referralBenefitItem(
                Icons.public_rounded,
                _t('社区推广', 'Community promotion'),
                _t(
                  '在社交平台和网站论坛发布分享 HiYaVPN，或回复参与相关话题讨论，让更多人了解 HiYaVPN。（例如：X、Reddit、Facebook、Telegram、V2EX、网站、论坛等）',
                  'Share HiYaVPN on social media and online forums, or participate in relevant discussions by replying to posts to help more people discover HiYaVPN. (Examples: X, Reddit, Facebook, Telegram, V2EX, websites, and online forums.)',
                ),
              ),
              const SizedBox(height: 12),
              _referralBenefitItem(
                Icons.confirmation_number_outlined,
                _t('提交链接申请奖励', 'Submit a link for review'),
                _t(
                  '发布或回复分享内容后，复制对应的帖子或网页链接，前往「工单与客服」提交。经客服审核通过后，即可获得额外 VIP天数、VIP兑换卡密或专属节点使用权等奖励。',
                  'After sharing HiYaVPN in a post or reply, copy the post or webpage URL and submit it through "Support & Tickets". Once approved by our support team, you may receive extra VIP days, VIP redemption codes, or access to exclusive nodes as a reward.',
                ),
              ),
              const SizedBox(height: 12),
              Text(
                _t('发布或回复分享内容时，建议尽量带上自己的邀请链接或邀请码，以便确认归属。额外奖励将以客服审核结果为准。', 'When sharing HiYaVPN in a post or reply, we recommend including your invitation link or code whenever possible to help us identify the referral. Additional rewards are subject to our support team’s review.'),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
              ),
            ],
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(_t('知道了', 'Got it')),
          ),
        ],
      ),
    );
  }

  Widget _referralBenefitItem(IconData icon, String title, String description) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 20, color: colors.primary),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 3),
              Text(description, style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _copy(String value) async {
    if (value.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: value));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(_t('已复制', 'Copied'))),
    );
  }



  // 打开外部网页或支付链接。
  Future<void> _openUrl(String value) async {
    final uri = Uri.tryParse(value.trim());
    if (uri == null || !uri.hasScheme) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    bool password = false,
    TextInputType? keyboardType,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        controller: controller,
        obscureText: password,
        keyboardType: keyboardType,
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
          isDense: true,
        ),
      ),
    );
  }

  Widget _actionButton(String text, VoidCallback onPressed) {
    return SizedBox(
      width: double.infinity,
      child: FilledButton(
        onPressed: _busy ? null : onPressed,
        child: _busy
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Text(text),
      ),
    );
  }

  Widget _messageArea() {
    if (_error.isEmpty && _notice.isEmpty) return const SizedBox.shrink();
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_error.isNotEmpty)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.errorContainer,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              _error,
              style: TextStyle(color: Theme.of(context).colorScheme.onErrorContainer),
            ),
          ),
        if (_notice.isNotEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.secondaryContainer,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(_notice),
          ),
      ],
    );
  }

  // 未登录时展示会员权益介绍；不影响原有登录、注册及购买流程。
  Widget _buildAuthWelcome() {
    final colors = Theme.of(context).colorScheme;
    final theme = Theme.of(context);

    Widget benefit(IconData icon, String title, String subtitle) {
      return Expanded(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 13),
          decoration: BoxDecoration(
            color: colors.surfaceContainerLow,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: colors.outlineVariant.withValues(alpha: 0.55)),
          ),
          child: Column(
            children: [
              Icon(icon, color: colors.primary, size: 25),
              const SizedBox(height: 8),
              Text(title, textAlign: TextAlign.center,
                  style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text(subtitle, textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant)),
            ],
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(20, 22, 20, 20),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                colors.primary.withValues(alpha: 0.20),
                colors.primaryContainer.withValues(alpha: 0.58),
                colors.surface,
              ],
            ),
            border: Border.all(color: colors.primary.withValues(alpha: 0.18)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: colors.primary.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: Icon(Icons.workspace_premium_rounded,
                        color: colors.primary, size: 25),
                  ),
                  const SizedBox(width: 11),
                  Text(_t('HiYaVPN 会员中心', 'HiYaVPN Member Center'),
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.3,
                      )),
                  const Spacer(),
                  Icon(Icons.auto_awesome_rounded,
                      color: Colors.amber.shade700, size: 21),
                ],
              ),
              const SizedBox(height: 20),
              Text(
                _t('开启更优质的网络体验', 'Enjoy a better connection experience'),
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                  height: 1.2,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                _t(
                  '加入 HiYaVPN 会员，畅享 VIP 专属节点与更优质的线路服务。',
                  'Become a HiYaVPN member to enjoy VIP nodes and premium routing options.',
                ),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                  height: 1.5,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Row(
          // ListView 的子项在垂直方向是无界约束，不能使用 stretch 拉伸高度。
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            benefit(Icons.bolt_rounded, _t('VIP 专属节点', 'VIP Nodes'),
                _t('会员专享线路', 'Member access')),
            const SizedBox(width: 9),
            benefit(Icons.speed_rounded, _t('优质线路', 'Premium Routes'),
                _t('更多线路选择', 'More options')),
            const SizedBox(width: 9),
            benefit(Icons.support_agent_rounded, _t('专属支持', 'Member Support'),
                _t('使用问题协助', 'Help when needed')),
          ],
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(15),
          decoration: BoxDecoration(
            color: colors.tertiaryContainer.withValues(alpha: 0.48),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: colors.tertiary.withValues(alpha: 0.18)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.diamond_rounded, color: colors.tertiary, size: 25),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_t('需要专属节点或定制线路？', 'Need a dedicated node or custom route?'),
                        style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 5),
                    Text(
                      _t(
                        '如果你有更高的网络需求，可在登录后通过「工单与客服」联系我们，咨询专属节点及定制配置方案。',
                        'If you have specific network requirements, sign in and contact us through Support & Tickets to discuss dedicated nodes or custom configuration options.',
                      ),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                        height: 1.45,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
      ],
    );
  }

  Widget _buildAuthCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _showRegister
                  ? _t('创建账号', 'Create account')
                  : _t('会员登录', 'Member login'),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 16),
            if (!_showRegister) ...[
              _field(
                _identifierController,
                _t('邮箱 / 会员 ID', 'Email / Member ID'),
              ),
              _field(
                _loginPasswordController,
                _t('密码', 'Password'),
                password: true,
              ),
              _actionButton(_t('登录', 'Log in'), _login),
            ] else if (MemberPage.purchaseRegistrationMode) ...[
              Text(
                _t(
                  '先选择 VIP 套餐，付款成功后自动开通账号和会员。',
                  'Choose a VIP plan first. Your account and membership are activated after payment.',
                ),
              ),
              const SizedBox(height: 12),
              _buildPackageGrid(),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _accountIdController,
                      readOnly: true,
                      decoration: InputDecoration(
                        labelText: _t('自动生成的会员 ID', 'Generated member ID'),
                        border: const OutlineInputBorder(),
                        suffixIcon: IconButton(
                          tooltip: _t('重新生成 ID', 'Generate another ID'),
                          onPressed: _busy ? null : () => setState(_generatePurchaseAccountId),
                          icon: const Icon(Icons.refresh_rounded),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: _t('复制 ID', 'Copy ID'),
                    onPressed: () => _copy(_accountIdController.text),
                    icon: const Icon(Icons.copy_rounded),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.only(top: 4, bottom: 12),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    _t('付款成功后将使用此 ID 登录', 'Use this ID to log in after payment.'),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                  ),
                ),
              ),
              _field(
                _purchasePasswordController,
                _t('登录密码（至少 8 位）', 'Password (at least 8 characters)'),
                password: true,
              ),
              _field(
                _confirmPasswordController,
                _t('确认登录密码', 'Confirm password'),
                password: true,
              ),
              _field(
                _purchaseEmailController,
                _t('邮箱（可选）', 'Email (optional)'),
                keyboardType: TextInputType.emailAddress,
              ),
              _field(
                _inviteCodeController,
                _t('邀请码（可选）', 'Invitation code (optional)'),
              ),
              _buildPurchaseForm(registration: true),
            ] else ...[
              _field(
                _registerEmailController,
                _t('邮箱', 'Email'),
                keyboardType: TextInputType.emailAddress,
              ),
              _field(
                _registerPasswordController,
                _t('密码（8 至 20 位）', 'Password (8–20 characters)'),
                password: true,
              ),
              _field(
                _confirmPasswordController,
                _t('确认密码', 'Confirm password'),
                password: true,
              ),
              _field(
                _inviteCodeController,
                _t('邀请码（可选）', 'Invitation code (optional)'),
              ),
              _actionButton(_t('注册', 'Register'), _register),
            ],
            const SizedBox(height: 10),
            TextButton(
              onPressed: _busy
                  ? null
                  : () => setState(() {
                        _showRegister = !_showRegister;
                        _error = '';
                        _notice = '';
                      }),
              child: Text(
                _showRegister
                    ? _t('已有账号？返回登录', 'Already registered? Log in')
                    : _t('没有账号？立即注册', 'No account? Register'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // 解析后端提供的 VIP 到期时间；剩余天数由客户端根据该时间实时计算。
  DateTime? _parseVipExpiry(String value) {
    final raw = value.trim();
    if (raw.isEmpty) return null;
    final parsed = DateTime.tryParse(raw);
    if (parsed != null) return parsed;
    final timestamp = int.tryParse(raw);
    if (timestamp == null) return null;
    return DateTime.fromMillisecondsSinceEpoch(
      timestamp.abs() < 1000000000000 ? timestamp * 1000 : timestamp,
      isUtc: true,
    );
  }

  int? _calculateVipRemainingDays(String expiry) {
    final expiresAt = _parseVipExpiry(expiry);
    if (expiresAt == null) return null;
    final remaining = expiresAt.difference(DateTime.now());
    if (remaining.inSeconds <= 0) return 0;
    // 使用向上取整：不足完整一天时仍显示剩余 1 天。
    return (remaining.inSeconds / Duration.secondsPerDay).ceil();
  }

  String _formatVipExpiry(String value) {
    final date = _parseVipExpiry(value);
    if (date == null) return value.trim();
    final local = date.toLocal();
    String two(int number) => number.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)} ${two(local.hour)}:${two(local.minute)}';
  }

  // 按当前语言读取导航标题；缺少当前语言标题时隐藏该项目。
  String? _websiteTitle(Map<String, String> item) {
    final zh = item['zh_title']?.trim() ?? '';
    final en = item['en_title']?.trim() ?? '';
    return _isChinese
        ? (zh.isNotEmpty ? zh : null)
        : (en.isNotEmpty ? en : null);
  }

  Widget _websiteIcon(String imageUrl, {double size = 24}) {
    final url = imageUrl.trim();
    if (url.isEmpty) return Icon(Icons.language_rounded, size: size);
    return Image.network(
      url,
      width: size,
      height: size,
      fit: BoxFit.contain,
      errorBuilder: (_, __, ___) =>
          Icon(Icons.language_rounded, size: size),
    );
  }

  // 使用居中对话框展示远程网站导航，避免与套餐和支付方式的底部菜单样式重复。
  Future<void> _showWebsiteNavigation() async {
    final items = MemberPage.websiteNavigation;
    if (items.isEmpty) return;

    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (dialogContext) {
        final theme = Theme.of(dialogContext);
        final colors = theme.colorScheme;
        final screenSize = MediaQuery.sizeOf(dialogContext);
        final visibleItems = items.where((item) {
          final zh = item['zh_title']?.trim() ?? '';
          final en = item['en_title']?.trim() ?? '';
          return _isChinese ? zh.isNotEmpty : en.isNotEmpty;
        }).toList();

        return Dialog(
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 24,
            vertical: 24,
          ),
          clipBehavior: Clip.antiAlias,
          child: SizedBox(
            width: math.min(screenSize.width - 48, 560),
            height: math.min(screenSize.height * 0.76, 640),
            child: Column(
              children: [
                Container(
                  padding: const EdgeInsets.fromLTRB(20, 18, 12, 16),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        colors.primaryContainer.withValues(alpha: 0.72),
                        colors.surface,
                      ],
                    ),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: colors.primary.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Icon(
                          Icons.explore_rounded,
                          color: colors.primary,
                          size: 25,
                        ),
                      ),
                      const SizedBox(width: 13),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _t('热门网站导航', 'Popular Websites'),
                              style: theme.textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              _t('精选网站，快速访问', 'Quick access to useful websites'),
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: _t('关闭', 'Close'),
                        onPressed: () => Navigator.pop(dialogContext),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, color: colors.outlineVariant),
                Expanded(
                  child: visibleItems.isEmpty
                      ? Center(
                          child: Text(_t('暂无可用网站', 'No websites available')),
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 18),
                          itemCount: visibleItems.length,
                          itemBuilder: (context, index) {
                            final item = visibleItems[index];
                            final title = _websiteTitle(item);
                            if (title == null || title.isEmpty) {
                              return const SizedBox.shrink();
                            }

                            final url = item['url']?.trim() ?? '';
                            final image = item['img']?.trim() ?? '';

                            // 没有 url 的项目作为分类标题。
                            if (url.isEmpty) {
                              return Padding(
                                padding: const EdgeInsets.only(
                                  left: 4,
                                  top: 16,
                                  bottom: 7,
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      Icons.grid_view_rounded,
                                      size: 18,
                                      color: colors.primary,
                                    ),
                                    const SizedBox(width: 9),
                                    Expanded(
                                      child: Text(
                                        title,
                                        style: theme.textTheme.titleSmall
                                            ?.copyWith(
                                          fontWeight: FontWeight.w700,
                                          color: colors.primary,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            }

                            return Padding(
                              padding: const EdgeInsets.only(bottom: 5),
                              child: Material(
                                color: colors.surfaceContainerLow,
                                borderRadius: BorderRadius.circular(13),
                                child: ListTile(
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(13),
                                  ),
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                  ),
                                  leading: SizedBox(
                                    width: 38,
                                    height: 38,
                                    child: Center(
                                      child: _websiteIcon(image, size: 28),
                                    ),
                                  ),
                                  title: Text(
                                    title,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  trailing: Icon(
                                    Icons.open_in_new_rounded,
                                    size: 18,
                                    color: colors.onSurfaceVariant,
                                  ),
                                  onTap: () {
                                    Navigator.pop(dialogContext);
                                    _openUrl(url);
                                  },
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // 个人中心资料卡右下角的网站导航入口。
  Widget _buildWebsiteNavigationEntry(double width) {
    final colors = Theme.of(context).colorScheme;
    return SizedBox(
      width: width,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: _showWebsiteNavigation,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          decoration: BoxDecoration(
            color: colors.surfaceContainerHighest.withValues(alpha: 0.55),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              Icon(Icons.explore_rounded, size: 19, color: colors.primary),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _t('网站导航', 'Website Navigation'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      _t('常用热门网站', 'Popular & Useful Websites'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: colors.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildProfileCard() {
    final rewardSettings = _mapOf(_user['invitation_rewards']);
    final inviterRewardDays =
        int.tryParse((rewardSettings['inviter_reward_days'] ?? 7).toString()) ?? 7;
    final inviteeRewardDays =
        int.tryParse((rewardSettings['invitee_reward_days'] ?? 3).toString()) ?? 3;
    final accountId = (_user['account_id'] ?? _user['invite_code'] ?? '').toString();
    final email = (_user['email'] ?? '').toString();
    final permanent = _vip['is_permanent'] == true;
    final active = _vip['vip_active'] == true;
    final expires = (_vip['vip_expires_at'] ?? '').toString();
    final days = permanent ? null : _calculateVipRemainingDays(expires);
    final colors = Theme.of(context).colorScheme;

    Widget infoItem(IconData icon, String label, String value) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        decoration: BoxDecoration(
          color: colors.surfaceContainerHighest.withValues(alpha: 0.55),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            Icon(icon, size: 18, color: colors.primary),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  )),
                  const SizedBox(height: 3),
                  Text(value, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600)),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                CircleAvatar(
                  backgroundColor: colors.primaryContainer,
                  foregroundColor: colors.onPrimaryContainer,
                  child: const Icon(Icons.person_outline_rounded),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_t('会员账号', 'Member account'),
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        )),
                      const SizedBox(height: 2),
                      SelectableText(accountId.isEmpty ? '—' : accountId,
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.5,
                        )),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: _t('复制会员 ID', 'Copy member ID'),
                  onPressed: () => _copy(accountId),
                  icon: const Icon(Icons.copy_rounded),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: active
                      ? [colors.primaryContainer, colors.secondaryContainer]
                      : [colors.surfaceContainerHighest, colors.surfaceContainer],
                ),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: colors.outlineVariant),
              ),
              child: Row(
                children: [
                  Icon(
                    active ? Icons.verified_rounded : Icons.lock_outline_rounded,
                    size: 28,
                    color: active ? Colors.green : colors.onSurfaceVariant,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(active ? 'VIP' : _t('普通会员', 'Free member'),
                          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          )),
                        const SizedBox(height: 3),
                        Text(
                          permanent
                              ? _t('尊享永久 VIP 权益', 'Lifetime VIP membership')
                              : active
                                  ? _t('剩余天数：', 'Days remaining: ') + (days?.toString() ?? '—')
                                  : _t('开通 VIP，解锁完整权益', 'Upgrade to unlock VIP benefits'),
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                        if (expires.isNotEmpty && !permanent) ...[
                          const SizedBox(height: 4),
                          Text(
                            _t('到期时间  ', 'Expires  ') + _formatVipExpiry(expires),
                            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, constraints) {
                final itemWidth = (constraints.maxWidth - 10) / 2;
                return Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    SizedBox(
                      width: itemWidth,
                      child: infoItem(Icons.email_outlined, _t('邮箱', 'Email'),
                        email.isNotEmpty ? email : _t('未绑定', 'Not linked')),
                    ),
                    SizedBox(
                      width: itemWidth,
                      child: infoItem(Icons.people_outline_rounded,
                        _t('邀请人数', 'Invited members'),
                        (_user['total_invited'] ?? 0).toString()),
                    ),
                    SizedBox(
                      width: itemWidth,
                      child: infoItem(Icons.card_giftcard_rounded,
                        _t('邀请奖励天数', 'Reward days'),
                        (_user['total_reward_days'] ?? 0).toString()),
                    ),
                    if (MemberPage.websiteNavigation.any((item) => _websiteTitle(item) != null))
                      _buildWebsiteNavigationEntry(itemWidth),
                  ],
                );
              },
            ),
            const SizedBox(height: 14),
            // 我的邀请码：直接使用 /api/me 返回的邀请码，不额外请求后端。
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: colors.primaryContainer.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: colors.primary.withValues(alpha: 0.25),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(Icons.card_giftcard_rounded, color: colors.primary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _t('我的邀请码', 'My invitation code'),
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: _showInvitationActionDialog,
                        icon: Icon(
                          _hasBoundInviter
                              ? Icons.check_circle_rounded
                              : Icons.person_add_alt_1_rounded,
                          size: 17,
                        ),
                        label: Text(_hasBoundInviter
                            ? _t('已绑定', 'Bound')
                            : _t('绑定邀请人', 'Bind inviter')),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: SelectableText(
                          (_user['invite_code'] ?? accountId).toString().isNotEmpty
                              ? (_user['invite_code'] ?? accountId).toString()
                              : _t('暂无邀请码', 'No invitation code'),
                          style: Theme.of(context).textTheme.titleLarge?.copyWith(
                                color: colors.primary,
                                fontWeight: FontWeight.bold,
                                letterSpacing: 1.2,
                              ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: (_user['invite_code'] ?? accountId).toString().isEmpty
                              ? null
                              : () {
                                  final code = (_user['invite_code'] ?? accountId).toString();
                                  final baseUri = Uri.parse(MemberPage.invitationBaseUrl);
                                  final inviteUrl = baseUri.replace(
                                    queryParameters: {
                                      ...baseUri.queryParameters,
                                      'invite_code': code,
                                    },
                                  ).toString();
                                  _copy(inviteUrl);
                                },
                          icon: const Icon(Icons.link_rounded, size: 18),
                          label: Text(_t('复制链接', 'Copy link')),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: FilledButton.tonalIcon(
                          onPressed: (_user['invite_code'] ?? accountId).toString().isEmpty
                              ? null
                              : () => _copy((_user['invite_code'] ?? accountId).toString()),
                          icon: const Icon(Icons.copy_rounded, size: 18),
                          label: Text(_t('复制邀请码', 'Copy Code')),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    _t(
                      '🎁 邀请好友，一起畅享免费 VIP！',
                      '🎁 Invite friends and enjoy free VIP together!',
                    ),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _t(
                      '好友通过你的邀请链接注册，或手动填写你的邀请码完成绑定后，自动获得 $inviteeRewardDays 天免费 VIP；你也会获得 $inviterRewardDays 天 VIP 奖励！快把 HiYaVPN 分享给朋友吧！',
                      'Friends who register through your invitation link or manually enter your invitation code will receive $inviteeRewardDays days of free VIP, and you will earn $inviterRewardDays days of VIP rewards too. Share HiYaVPN with your friends!',
                    ),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                          height: 1.4,
                        ),
                  ),
                ],
              ),
            ),

          ],
        ),
      ),
    );
  }


  // 将邮箱、密码和退出登录操作放在个人中心列表末尾。
  Widget _buildAccountSettingsCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _t('账号设置', 'Account settings'),
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
            ),
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: () => setState(() => _showEmailTools = !_showEmailTools),
              child: Text(_t('修改 / 绑定邮箱', 'Update email')),
            ),
            if (_showEmailTools) ...[
              const SizedBox(height: 10),
              _field(_newEmailController, _t('新邮箱地址', 'New email address'),
                  keyboardType: TextInputType.emailAddress),
              _actionButton(_t('保存邮箱', 'Save email'), _updateEmail),
            ],
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: () => setState(() => _showPasswordTools = !_showPasswordTools),
              child: Text(_t('修改密码', 'Change password')),
            ),
            if (_showPasswordTools) ...[
              const SizedBox(height: 10),
              _field(_currentPasswordController, _t('当前密码', 'Current password'), password: true),
              _field(_newPasswordController, _t('新密码（至少 8 位）', 'New password (at least 8 characters)'), password: true),
              _actionButton(_t('确认修改', 'Change password'), _changePassword),
            ],
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _busy ? null : _logout,
              icon: const Icon(Icons.logout_rounded),
              label: Text(_t('退出登录', 'Log out')),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPackageGrid() {
    if (_catalogLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_packages.isEmpty) {
      return Text(_t('暂时没有可选套餐，请刷新列表。', 'No packages available. Refresh the list.'));
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = (constraints.maxWidth - 12) / 2;
        return Wrap(
          spacing: 12,
          runSpacing: 12,
          children: _packages.map((item) {
            final id = item['id'].toString();
            final selected = id == _packageId;
            final days = item['vip_days'];
            final duration = days.toString() == '0'
                ? _t('永久有效', 'Lifetime')
                : '${days.toString()}${_t(' 天', ' days')}';
            return SizedBox(
              width: width,
              child: Material(
                color: selected
                    ? Theme.of(context).colorScheme.primaryContainer
                    : Theme.of(context).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(14),
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: _busy ? null : () => setState(() => _packageId = id),
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: selected
                            ? Theme.of(context).colorScheme.primary
                            : Theme.of(context).dividerColor,
                        width: selected ? 2 : 1,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                item['name'].toString(),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontWeight: FontWeight.w600),
                              ),
                            ),
                            if (selected)
                              Icon(Icons.check_circle_rounded,
                                  size: 18, color: Theme.of(context).colorScheme.primary),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Text(
                          '\$${item['price']}',
                          style: Theme.of(context).textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.bold,
                                color: Theme.of(context).colorScheme.primary,
                              ),
                        ),
                        const SizedBox(height: 4),
                        Text(duration, style: Theme.of(context).textTheme.bodySmall),
                      ],
                    ),
                  ),
                ),
              ),
            );
          }).toList(),
        );
      },
    );
  }

  // 统一的底部选择面板：限制最大高度，选项较多时只在面板内部滚动。
  Future<String?> _showPurchaseSelection({
    required String title,
    required List<Map<String, String>> options,
    required String? selectedValue,
  }) {
    return showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        final colors = Theme.of(sheetContext).colorScheme;
        return Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(sheetContext).size.height * 0.65,
          ),
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 10),
                Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: colors.onSurfaceVariant.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 12, 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          style: Theme.of(sheetContext).textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                        ),
                      ),
                      IconButton(
                        tooltip: _t('关闭', 'Close'),
                        onPressed: () => Navigator.of(sheetContext).pop(),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                ),
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    itemCount: options.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 4),
                    itemBuilder: (context, index) {
                      final option = options[index];
                      final value = option['value'] ?? '';
                      final selected = value == selectedValue;
                      final subtitle = option['subtitle'] ?? '';
                      return Material(
                        color: selected ? colors.primaryContainer : Colors.transparent,
                        borderRadius: BorderRadius.circular(14),
                        child: ListTile(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                          title: Text(
                            option['title'] ?? value,
                            style: TextStyle(
                              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                              color: selected ? colors.onPrimaryContainer : null,
                            ),
                          ),
                          subtitle: subtitle.isEmpty
                              ? null
                              : Text(
                                  subtitle,
                                  style: TextStyle(
                                    color: selected
                                        ? colors.onPrimaryContainer.withValues(alpha: 0.8)
                                        : null,
                                  ),
                                ),
                          trailing: selected
                              ? Icon(Icons.check_circle_rounded, color: colors.primary)
                              : Icon(Icons.circle_outlined, color: colors.outlineVariant),
                          onTap: () => Navigator.of(sheetContext).pop(value),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // 选择入口统一使用表单样式，点击后打开受限高度的底部面板。
  Widget _purchaseSelector({
    required String label,
    required String value,
    required IconData icon,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: _busy ? null : onTap,
        child: InputDecorator(
          decoration: InputDecoration(
            labelText: label,
            floatingLabelBehavior: FloatingLabelBehavior.always,
            contentPadding: const EdgeInsets.fromLTRB(12, 16, 12, 16),
            border: const OutlineInputBorder(
              borderRadius: BorderRadius.all(Radius.circular(12)),
            ),
          ),
          child: Row(
            children: [
              Icon(icon, size: 20, color: Theme.of(context).colorScheme.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyLarge,
                ),
              ),
              const Icon(Icons.keyboard_arrow_down_rounded),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPurchaseForm({required bool registration}) {
    if (_catalogLoading) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (_packages.isEmpty || _methods.isEmpty) {
      return Column(
        children: [
          Text(_t('尚未取得套餐或支付方式。', 'Packages or payment methods are not loaded.')),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: _busy ? null : () => _loadCatalog(force: true),
            child: Text(_t('加载 / 刷新套餐和支付方式', 'Load / refresh packages and payment methods')),
          ),
        ],
      );
    }

    final currencies = _selectedCurrencies;
    final selectedPackage = _packages.cast<Map<String, dynamic>?>().firstWhere(
          (item) => item?['id'].toString() == _packageId,
          orElse: () => null,
        );
    final selectedMethod = _methods.cast<Map<String, dynamic>?>().firstWhere(
          (item) => item?['code'].toString() == _methodCode,
          orElse: () => null,
        );
    final selectedCurrency = currencies.cast<Map<String, dynamic>?>().firstWhere(
          (item) => item?['code'].toString() == _currencyCode,
          orElse: () => null,
        );

    String packageLabel(Map<String, dynamic>? item) {
      if (item == null) return _t('请选择 VIP 套餐', 'Choose a VIP package');
      final days = item['vip_days'];
      final duration = days.toString() == '0'
          ? _t('永久 VIP', 'Lifetime VIP')
          : days.toString() + _t(' 天', ' days');
      return item['name'].toString() + ' · ' + duration + ' · \$' + item['price'].toString();
    }

    String currencyLabel(Map<String, dynamic>? item) {
      if (item == null) return _t('请选择币种 / 网络', 'Choose currency / network');
      final name = (item['name'] ?? item['code'] ?? '').toString();
      final network = (item['network'] ?? '').toString();
      return network.isEmpty ? name : '$name · $network';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!registration) ...[
          _purchaseSelector(
            label: _t('选择 VIP 套餐', 'Choose VIP package'),
            value: packageLabel(selectedPackage),
            icon: Icons.workspace_premium_outlined,
            onTap: () async {
              final options = _packages.map((item) {
                final days = item['vip_days'];
                final duration = days.toString() == '0'
                    ? _t('永久 VIP', 'Lifetime VIP')
                    : days.toString() + _t(' 天', ' days');
                return {
                  'value': item['id'].toString(),
                  'title': item['name'].toString(),
                  'subtitle': duration + ' · \$' + item['price'].toString(),
                };
              }).toList();
              final value = await _showPurchaseSelection(
                title: _t('选择 VIP 套餐', 'Choose VIP package'),
                options: options,
                selectedValue: _packageId,
              );
              if (value != null && mounted) setState(() => _packageId = value);
            },
          ),
          const SizedBox(height: 12),
        ],
        _purchaseSelector(
          label: _t('支付方式', 'Payment method'),
          value: (selectedMethod?['name'] ?? _t('请选择支付方式', 'Choose payment method')).toString(),
          icon: Icons.account_balance_wallet_outlined,
          onTap: () async {
            final options = _methods.map((item) => {
                  'value': item['code'].toString(),
                  'title': item['name'].toString(),
                  'subtitle': (item['description'] ?? '').toString(),
                }).toList();
            final value = await _showPurchaseSelection(
              title: _t('选择支付方式', 'Choose payment method'),
              options: options,
              selectedValue: _methodCode,
            );
            if (value != null && mounted) {
              setState(() {
                _methodCode = value;
                final available = _selectedCurrencies;
                _currencyCode = available.isEmpty ? null : available.first['code'].toString();
              });
            }
          },
        ),
        const SizedBox(height: 12),
        _purchaseSelector(
          label: _t('币种 / 网络', 'Currency / network'),
          value: currencyLabel(selectedCurrency),
          icon: Icons.currency_exchange_rounded,
          onTap: currencies.isEmpty
              ? () {}
              : () async {
                  final options = currencies.map((item) {
                    final name = (item['name'] ?? item['code'] ?? '').toString();
                    final network = (item['network'] ?? '').toString();
                    return {
                      'value': item['code'].toString(),
                      'title': name,
                      'subtitle': network,
                    };
                  }).toList();
                  final value = await _showPurchaseSelection(
                    title: _t('选择币种 / 网络', 'Choose currency / network'),
                    options: options,
                    selectedValue: _currencyCode,
                  );
                  if (value != null && mounted) setState(() => _currencyCode = value);
                },
        ),
        const SizedBox(height: 12),
        _actionButton(
          registration ? _t('创建购买订单', 'Create purchase order') : _t('购买 VIP', 'Buy VIP'),
          () => _createPayment(registration: registration),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            onPressed: _busy ? null : () => _loadCatalog(force: true),
            icon: const Icon(Icons.refresh_rounded),
            label: Text(_t('刷新列表', 'Refresh')),
          ),
        ),
      ],
    );
  }

  Widget _buildPurchaseCard() {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        initiallyExpanded: _purchaseExpanded,
        onExpansionChanged: (expanded) {
          setState(() => _purchaseExpanded = expanded);
          if (expanded && _packages.isEmpty) _loadCatalog();
        },
        leading: const Icon(Icons.workspace_premium_outlined),
        title: Text(_t('购买 VIP', 'Buy VIP')),
        tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        childrenPadding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        children: [
          if (!_loggedIn && !MemberPage.purchaseRegistrationMode)
            Text(_t('普通邮箱注册模式下，请先注册并登录，再购买 VIP。', 'In email registration mode, register and log in before purchasing VIP.')),
          if (_loggedIn || MemberPage.purchaseRegistrationMode)
            _buildPurchaseForm(registration: !_loggedIn),
        ],
      ),
    );
  }

  Widget _buildRedeemCard() {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        initiallyExpanded: false,
        leading: const Icon(Icons.confirmation_number_outlined),
        title: Text(_t('卡密兑换', 'Redeem VIP card')),
        tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        childrenPadding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        children: [
          _field(_redeemController, _t('输入 VIP 卡密', 'Enter VIP card code')),
          const SizedBox(height: 12),
          _actionButton(_t('立即兑换', 'Redeem now'), _redeem),
        ],
      ),
    );
  }

  // 加载当前会员的工单列表；只在用户展开工单区域时请求。
  Future<void> _loadSupportConversations() async {
    if (_supportLoading) return;
    setState(() => _supportLoading = true);
    try {
      final data = await _request('/api/support/conversations');
      if (!mounted) return;
      setState(() {
        _supportConversations = (data['conversations'] as List? ?? [])
            .map((item) => _mapOf(item))
            .toList();
      });
    } catch (error) {
      if (mounted) _showSupportMessage(error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _supportLoading = false);
    }
  }

  void _showSupportMessage(String message) {
    if (!mounted || message.trim().isEmpty) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
      ));
  }

  // 创建工单：主题和内容由后端校验，重复待回复主题会显示后端提示。
  Future<void> _createSupportConversation() async {
    final subjectController = TextEditingController();
    final contentController = TextEditingController();
    String dialogError = '';
    bool submitting = false;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(_t('提交工单', 'Create a ticket')),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: subjectController,
                    maxLength: 120,
                    decoration: InputDecoration(
                      labelText: _t('工单主题', 'Subject'),
                      hintText: _t('简要描述你遇到的问题', 'Briefly describe the issue'),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: contentController,
                    minLines: 4,
                    maxLines: 7,
                    maxLength: 5000,
                    decoration: InputDecoration(
                      labelText: _t('问题内容', 'Message'),
                      hintText: _t('请详细描述问题，方便客服处理', 'Describe the issue in detail'),
                      alignLabelWithHint: true,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  if (dialogError.isNotEmpty)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        dialogError,
                        style: TextStyle(color: Theme.of(context).colorScheme.error),
                      ),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: submitting ? null : () => Navigator.of(dialogContext).pop(),
              child: Text(_t('取消', 'Cancel')),
            ),
            FilledButton.icon(
              onPressed: submitting ? null : () async {
                final subject = subjectController.text.trim();
                final content = contentController.text.trim();
                if (subject.isEmpty || content.isEmpty) {
                  setDialogState(() {
                    dialogError = _t('请填写工单主题和问题内容。', 'Enter a subject and message.');
                  });
                  return;
                }
                setDialogState(() {
                  submitting = true;
                  dialogError = '';
                });
                try {
                  await _request(
                    '/api/support/conversations',
                    method: 'POST',
                    body: {'subject': subject, 'content': content},
                  );
                  if (dialogContext.mounted) Navigator.of(dialogContext).pop();
                  await _loadSupportConversations();
                  _showSupportMessage(_t('工单已提交', 'Ticket submitted.'));
                } catch (error) {
                  setDialogState(() {
                    submitting = false;
                    dialogError = error.toString().replaceFirst('Exception: ', '');
                  });
                }
              },
              icon: submitting
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.send_rounded),
              label: Text(_t('提交', 'Submit')),
            ),
          ],
        ),
      ),
    );

    subjectController.dispose();
    contentController.dispose();
  }

  // 查看工单消息；聊天窗口打开期间每 30 秒自动检查客服回复。
  Future<void> _openSupportConversation(Map<String, dynamic> conversation) async {
    final id = (conversation['id'] ?? '').toString();
    if (id.isEmpty || _openingSupportId != null) return;

    // 请求详情期间锁定列表，避免连续点击打开多个窗口。
    setState(() => _openingSupportId = id);
    try {
      final detail = await _request('/api/support/conversations/${Uri.encodeComponent(id)}');
      if (!mounted) return;

      // 详情已加载，聊天窗口即将打开，立即停止列表项的加载圈。
      setState(() => _openingSupportId = null);

      final replyController = TextEditingController();
      final chatScrollController = ScrollController();
      Timer? messageRefreshTimer;
      var refreshInProgress = false;
      var messages = (detail['messages'] as List? ?? [])
          .map((item) => _mapOf(item))
          .toList();
      var sending = false;
      var dialogError = '';

      // 有新消息时滚动到底部；首次打开也定位到最新消息。
      var initialScrollScheduled = false;
      void scrollChatToBottom({bool animate = true}) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!chatScrollController.hasClients) return;
          final position = chatScrollController.position;
          if (animate) {
            chatScrollController.animateTo(
              position.maxScrollExtent,
              duration: const Duration(milliseconds: 250),
              curve: Curves.easeOut,
            );
          } else {
            chatScrollController.jumpTo(position.maxScrollExtent);
          }
        });
      }

      await showDialog<void>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, setDialogState) {
            // 首次构建聊天内容后，立即定位到最底部。
            if (!initialScrollScheduled) {
              initialScrollScheduled = true;
              scrollChatToBottom(animate: false);
            }

            // 定时器只在聊天窗口建立后启动；窗口关闭后会立即取消。
            messageRefreshTimer ??= Timer.periodic(
              const Duration(seconds: 30),
              (_) async {
                if (!dialogContext.mounted || refreshInProgress || sending) return;
                refreshInProgress = true;
                try {
                  final path = '/api/support/conversations/${Uri.encodeComponent(id)}';
                  final refreshed = await _request(path);
                  if (!dialogContext.mounted) return;

                  final updatedMessages = (refreshed['messages'] as List? ?? [])
                      .map((item) => _mapOf(item))
                      .toList();

                  // 只在检测到新的客服消息时自动滚动，避免打扰用户查看历史内容。
                  final oldMessageKeys = messages
                      .map((message) => '${message['id'] ?? message['created_at']}|${message['sender_role']}|${message['content']}')
                      .toSet();
                  final hasNewSupportReply = updatedMessages.any((message) {
                    final key = '${message['id'] ?? message['created_at']}|${message['sender_role']}|${message['content']}';
                    return message['sender_role'] == 'admin' && !oldMessageKeys.contains(key);
                  });

                  if (updatedMessages.length != messages.length ||
                      hasNewSupportReply) {
                    setDialogState(() => messages = updatedMessages);
                    if (hasNewSupportReply) {
                      scrollChatToBottom();
                    }
                  }
                } catch (error) {
                  // 自动刷新失败不打断聊天；用户仍可继续发送消息或等待下次刷新。
                  debugPrint('工单消息自动刷新失败：$error');
                } finally {
                  refreshInProgress = false;
                }
              },
            );

            return AlertDialog(
              title: Text(_t('工单详情', 'Ticket details')),
              content: SizedBox(
                width: 520,
                height: 440,
                child: Column(
                  children: [
                    Expanded(
                      child: messages.isEmpty
                          ? Center(child: Text(_t('暂无消息', 'No messages')))
                          : ListView.separated(
                              controller: chatScrollController,
                              itemCount: messages.length,
                              separatorBuilder: (_, __) => const SizedBox(height: 8),
                              itemBuilder: (context, index) {
                                final message = messages[index];
                                final isAdmin = message['sender_role'] == 'admin';
                                return Align(
                                  alignment: isAdmin ? Alignment.centerLeft : Alignment.centerRight,
                                  child: ConstrainedBox(
                                    constraints: const BoxConstraints(maxWidth: 420),
                                    child: Card(
                                      color: isAdmin
                                          ? Theme.of(context).colorScheme.surfaceContainerHighest
                                          : Theme.of(context).colorScheme.primaryContainer,
                                      child: Padding(
                                        padding: const EdgeInsets.all(12),
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(isAdmin ? _t('客服', 'Support') : _t('我', 'Me')),
                                            const SizedBox(height: 5),
                                            SelectableText((message['content'] ?? '').toString()),
                                            if ((message['created_at'] ?? '').toString().isNotEmpty) ...[
                                              const SizedBox(height: 5),
                                              Text(
                                                message['created_at'].toString(),
                                                style: Theme.of(context).textTheme.bodySmall,
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: replyController,
                      minLines: 2,
                      maxLines: 4,
                      maxLength: 5000,
                      decoration: InputDecoration(
                        hintText: _t('输入消息，回复客服…', 'Write a reply to support…'),
                        border: const OutlineInputBorder(),
                      ),
                    ),
                    if (dialogError.isNotEmpty)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          dialogError,
                          style: TextStyle(color: Theme.of(context).colorScheme.error),
                        ),
                      ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: sending ? null : () => Navigator.of(dialogContext).pop(),
                  child: Text(_t('关闭', 'Close')),
                ),
                FilledButton.icon(
                  onPressed: sending ? null : () async {
                    final content = replyController.text.trim();
                    if (content.isEmpty) {
                      setDialogState(() => dialogError = _t('请输入回复内容。', 'Enter a message first.'));
                      return;
                    }
                    setDialogState(() {
                      sending = true;
                      dialogError = '';
                    });
                    try {
                      final path = '/api/support/conversations/${Uri.encodeComponent(id)}';
                      await _request(path, method: 'POST', body: {'content': content});
                      final refreshed = await _request(path);
                      final updatedMessages = (refreshed['messages'] as List? ?? [])
                          .map((item) => _mapOf(item))
                          .toList();
                      setDialogState(() {
                        messages = updatedMessages;
                        sending = false;
                        replyController.clear();
                      });
                      scrollChatToBottom();
                    } catch (error) {
                      setDialogState(() {
                        sending = false;
                        dialogError = error.toString().replaceFirst('Exception: ', '');
                      });
                    }
                  },
                  icon: sending
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.send_rounded),
                  label: Text(_t('发送回复', 'Send reply')),
                ),
              ],
            );
          },
        ),
      );

      // 关闭窗口后只停止轮询并释放控制器，不再额外刷新工单列表。
      messageRefreshTimer?.cancel();
      replyController.dispose();
      chatScrollController.dispose();
    } catch (error) {
      _showSupportMessage(error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _openingSupportId = null);
    }
  }

  String _supportSubject(String firstMessage) {
    final match = RegExp(r'^【([^】]+)】').firstMatch(firstMessage);
    if (match != null) return match.group(1) ?? firstMessage;
    final firstLine = firstMessage.split('\n').first.trim();
    return firstLine.isEmpty ? _t('工单', 'Ticket') : firstLine;
  }

  Widget _buildSupportCard() {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        initiallyExpanded: _supportExpanded,
        onExpansionChanged: (expanded) {
          setState(() => _supportExpanded = expanded);
          if (expanded && _supportConversations.isEmpty) _loadSupportConversations();
        },
        leading: const Icon(Icons.support_agent_rounded),
        title: Text(_t('工单与客服', 'Support & Tickets')),
        subtitle: _supportConversations.isEmpty
            ? null
            : Text(_t('${_supportConversations.length} 个工单', '${_supportConversations.length} tickets')),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: [
          Align(
            alignment: Alignment.centerRight,
            child: Wrap(
              spacing: 8,
              children: [
                TextButton.icon(
                  onPressed: _supportLoading ? null : _loadSupportConversations,
                  icon: const Icon(Icons.refresh_rounded),
                  label: Text(_t('刷新', 'Refresh')),
                ),
                FilledButton.icon(
                  onPressed: _createSupportConversation,
                  icon: const Icon(Icons.add_rounded),
                  label: Text(_t('提交工单', 'New ticket')),
                ),
              ],
            ),
          ),
          if (_supportLoading)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_supportConversations.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(_t('暂无工单记录', 'No support tickets yet.')),
            )
          else
            ..._supportConversations.map((item) {
              final firstMessage = (item['first_message'] ?? '').toString();
              final lastMessage = (item['last_message'] ?? '').toString();
              final unread = int.tryParse((item['unread_count'] ?? 0).toString()) ?? 0;
              final waiting = item['last_sender_role'] != 'admin';
              final isOpening = _openingSupportId == (item['id'] ?? '').toString();
              return ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  unread > 0 ? Icons.mark_chat_unread_rounded : Icons.chat_bubble_outline_rounded,
                  color: unread > 0 ? Theme.of(context).colorScheme.primary : null,
                ),
                title: Text(_supportSubject(firstMessage), maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(
                  (waiting ? _t('等待客服回复', 'Waiting for support') : _t('客服已回复', 'Support replied')) +
                      (lastMessage.isEmpty ? '' : '\n$lastMessage'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: isOpening
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : unread > 0
                        ? Badge(label: Text(unread.toString()), child: const Icon(Icons.chevron_right_rounded))
                        : const Icon(Icons.chevron_right_rounded),
                isThreeLine: true,
                onTap: _openingSupportId != null ? null : () => _openSupportConversation(item),
              );
            }),
        ],
      ),
    );
  }

  Widget _buildOrdersCard() {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        initiallyExpanded: false,
        tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        onExpansionChanged: (expanded) {
          setState(() => _ordersExpanded = expanded);
          if (expanded && _orders.isEmpty) _loadOrders();
        },
        leading: const Icon(Icons.receipt_long_outlined),
        title: Text(_t('购买订单', 'Purchase orders')),
        childrenPadding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        children: [
          if (_ordersLoading)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator()),
            ),
          if (!_ordersLoading && _orders.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Center(child: Text(_t('暂无购买订单', 'No purchase orders'))),
            ),
          ..._orders.map((order) {
            final status = (order['status'] ?? '').toString();
            final orderNo = (order['order_no'] ?? '').toString();
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    (order['package_name'] ?? '').toString(),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: SelectableText(
                          orderNo,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                      IconButton(
                        tooltip: _t('复制订单号', 'Copy order number'),
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.copy_rounded, size: 18),
                        onPressed: () => _copy(orderNo),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          _t('金额：', 'Amount: ') +
                              '\$' +
                              (order['amount'] ?? '').toString(),
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ),
                      Text(
                        _orderStatusText(status),
                        style: TextStyle(
                          color: status == 'paid'
                              ? Colors.green
                              : Theme.of(context).colorScheme.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            );
          }),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: _ordersLoading ? null : _loadOrders,
              child: Text(_t('刷新订单', 'Refresh orders')),
            ),
          ),
        ],
      ),
    );
  }

  // 仅 Debug 测试：在本地模拟支付成功，不请求后端、不实际开通 VIP。
  Future<void> _simulatePaymentSuccessForTest() async {
    if (!kDebugMode || _paymentResult == null) return;
    final order = _mapOf(_paymentResult!['order']);
    final payment = _mapOf(_paymentResult!['payment']);
    final action = _mapOf(payment['action']);
    final orderNo = (order['order_no'] ?? '').toString();
    final accountId = (order['account_id'] ?? _accountIdController.text).toString();
    setState(() {
      _paymentResult = {
        ...?_paymentResult,
        'order': {
          ...order,
          'status': 'paid',
        },
        'payment': {
          ...payment,
          'status': 'finished',
          'payment_status': 'finished',
          'action': {
            ...action,
            'status': 'finished',
            'payment_status': 'finished',
          },
        },
      };
      _notice = _t(
        '测试模式：已在本地模拟付款成功，未向服务器确认，也未真实开通 VIP。',
        'Test mode: payment was simulated locally. The server was not notified and no VIP was activated.',
      );
    });
    if (_orderType == 'registration') {
      await _showRegistrationSuccessDialog(
        accountId,
        orderNo,
        recordRegistration: false,
      );
    }
  }

  // 注册订单付款成功后展示账号信息；同一订单只弹出一次。
  Future<void> _showRegistrationSuccessDialog(
    String accountId,
    String orderNo, {
    bool recordRegistration = true,
  }) async {
    if (accountId.trim().isEmpty ||
        (orderNo.isNotEmpty && _successDialogOrderNo == orderNo)) {
      return;
    }
    if (recordRegistration) {
      await _recordSuccessfulRegistration(orderNo: orderNo);
    }
    if (orderNo.isNotEmpty) _successDialogOrderNo = orderNo;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        final colors = Theme.of(dialogContext).colorScheme;
        return AlertDialog(
          icon: Icon(
            Icons.check_circle_rounded,
            color: Colors.green,
            size: 48,
          ),
          title: Text(_t('付款成功，账号已创建', 'Payment successful')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                _t('请保存好你的会员 ID', 'Please save your Member ID'),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 16,
                ),
                decoration: BoxDecoration(
                  color: colors.primaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: SelectableText(
                        accountId,
                        textAlign: TextAlign.center,
                        style: Theme.of(dialogContext).textTheme.headlineMedium?.copyWith(
                              color: colors.onPrimaryContainer,
                              fontWeight: FontWeight.bold,
                              letterSpacing: 1.5,
                            ),
                      ),
                    ),
                    IconButton(
                      tooltip: _t('复制会员 ID', 'Copy Member ID'),
                      onPressed: () async {
                        await Clipboard.setData(ClipboardData(text: accountId));
                        if (dialogContext.mounted) {
                          ScaffoldMessenger.of(dialogContext).showSnackBar(
                            SnackBar(content: Text(_t('会员 ID 已复制', 'Member ID copied'))),
                          );
                        }
                      },
                      icon: const Icon(Icons.copy_rounded),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Text(
                _t(
                  '以后请使用「会员 ID + 注册时设置的密码」登录。建议截图保存此 ID，并妥善保管注册密码。截图中不会显示密码。',
                  'Use your Member ID and the password you created during registration to log in next time. You can take a screenshot to save this ID. Keep your password safe; it is not shown here.',
                ),
                textAlign: TextAlign.center,
              ),
            ],
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(_t('确定', 'OK')),
            ),
          ],
        );
      },
    );

    if (!mounted) return;
    setState(() {
      _showRegister = false;
      _identifierController.text = accountId;
      _loginPasswordController.clear();
      _error = '';
      _notice = _loggedIn
          ? _t(
              '新账号已创建。请先退出当前账号，再使用上方会员 ID 和注册密码登录。',
              'Your new account is ready. Sign out of the current account, then log in with the Member ID above and your registration password.',
            )
          : _t(
              '已切换到登录界面，请使用会员 ID 和注册时设置的密码登录。',
              'Login is ready. Use your Member ID and registration password.',
            );
    });
    // 关闭成功弹窗后回到页面顶部，让用户立即看到会员登录表单。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_pageScrollController.hasClients) return;
      _pageScrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 450),
        curve: Curves.easeInOut,
      );
    });
  }

  // 登录后独立展示此前创建的注册订单，继续使用原付款链接，不重新创建订单。
  Widget _buildPendingRegistrationOrderCard() {
    final result = _pendingRegistrationPaymentResult;
    if (result == null) return const SizedBox.shrink();
    final order = _mapOf(result['order']);
    final action = _mapOf(_mapOf(result['payment'])['action']);
    final orderNo = (order['order_no'] ?? '').toString();
    final accountId = (order['account_id'] ?? '').toString();
    final status = (order['status'] ?? '').toString();
    final paymentUrl = (action['url'] ?? '').toString();
    final qrUrl = (action['qr_code'] ?? '').toString();
    return Card(
      child: ExpansionTile(
        initiallyExpanded: _pendingRegistrationExpanded,
        onExpansionChanged: (expanded) => setState(() => _pendingRegistrationExpanded = expanded),
        leading: const Icon(Icons.person_add_alt_1_outlined),
        title: Text(_t('之前创建的注册订单', 'Previous registration order')),
        subtitle: Text(_t('此订单用于创建新账号，不属于当前登录账号。', 'This order creates a new account and is not part of the account currently signed in.')),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: [
          if (orderNo.isNotEmpty) SelectableText(_t('订单号：', 'Order: ') + orderNo),
          if (accountId.isNotEmpty) SelectableText(_t('待创建会员 ID：', 'New Member ID: ') + accountId),
          if (order['package_name'] != null) Text(_t('购买套餐：', 'Package: ') + order['package_name'].toString()),
          if (order['amount'] != null) Text(_t('订单金额：', 'Amount: ') + order['amount'].toString()),
          _buildOrderStatus(status),
          const SizedBox(height: 8),
          if (qrUrl.startsWith('http'))
            OutlinedButton.icon(onPressed: () => _openUrl(qrUrl), icon: const Icon(Icons.qr_code_2_rounded), label: Text(_t('打开付款二维码', 'Open payment QR'))),
          if (paymentUrl.startsWith('http'))
            FilledButton.icon(onPressed: () => _openUrl(paymentUrl), icon: const Icon(Icons.open_in_new_rounded), label: Text(_t('继续支付此注册订单', 'Continue this registration payment'))),
          OutlinedButton.icon(onPressed: _busy ? null : _refreshPendingRegistrationStatus, icon: const Icon(Icons.refresh_rounded), label: Text(_t('查询此订单状态', 'Refresh this order status'))),
        ],
      ),
    );
  }

  Widget _buildPaymentCard() {
    if (_paymentResult == null) return const SizedBox.shrink();
    final order = _mapOf(_paymentResult!['order']);
    final payment = _mapOf(_paymentResult!['payment']);
    final action = _mapOf(payment['action']);
    final orderNo = (order['order_no'] ?? '').toString();
    final actionType = (action['type'] ?? '').toString();
    final registrationAccountId = _orderType == 'registration'
        ? (order['account_id'] ?? '').toString()
        : '';

    final values = <MapEntry<String, String>>[];
    for (final entry in action.entries) {
      if (entry.value == null || entry.value is Map || entry.value is List) continue;
      final value = entry.value.toString().trim();
      if (value.isNotEmpty && !['type', 'url', 'qr_code', 'button_text'].contains(entry.key)) {
        values.add(MapEntry(entry.key, _paymentFieldValue(entry.key, value)));
      }
    }

    return Card(
      key: _paymentCardKey,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(_t('付款信息', 'Payment details'), style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            if (orderNo.isNotEmpty) Text(_t('订单号：', 'Order: ') + orderNo),
            if (order['status'] != null)
              _buildOrderStatus(order['status'].toString()),
            if (actionType.isNotEmpty)
              Text(_t('付款方式：', 'Payment type: ') + _paymentActionText(actionType)),
            if (order['package_name'] != null)
              Text(_t('购买套餐：', 'Package: ') + order['package_name'].toString()),
            if (order['amount'] != null)
              Text(_t('订单金额：', 'Order amount: ') + '\$' + order['amount'].toString()),
            if (registrationAccountId.isNotEmpty)
              SelectableText(_t('会员 ID：', 'Member ID: ') + registrationAccountId),
            const Divider(),
            ...values.map((entry) => ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(_paymentFieldLabel(entry.key)),
                  subtitle: SelectableText(entry.value),
                  trailing: IconButton(
                    icon: const Icon(Icons.copy_rounded),
                    onPressed: () => _copy(entry.value),
                  ),
                )),
            if ((action['qr_code'] ?? '').toString().startsWith('http'))
              OutlinedButton.icon(
                onPressed: () => _openUrl(action['qr_code'].toString()),
                icon: const Icon(Icons.qr_code_2_rounded),
                label: Text(_t('打开付款二维码', 'Open payment QR')),
              ),
            if ((action['url'] ?? '').toString().startsWith('http'))
              FilledButton.icon(
                onPressed: () => _openUrl(action['url'].toString()),
                icon: const Icon(Icons.open_in_new_rounded),
                label: Text(
                  _isChinese
                      ? '前往付款'
                      : ((action['button_text'] ?? '').toString().isEmpty
                          ? 'Open payment page'
                          : action['button_text'].toString()),
                ),
              ),
            if (kDebugMode)
              OutlinedButton.icon(
                onPressed: _busy ? null : _simulatePaymentSuccessForTest,
                icon: const Icon(Icons.bug_report_rounded),
                label: Text(_t('测试：模拟付款成功', 'Test: simulate payment success')),
              ),
            OutlinedButton.icon(
              onPressed: _busy ? null : _refreshPaymentStatus,
              icon: const Icon(Icons.refresh_rounded),
              label: Text(_t('查询支付状态', 'Refresh payment status')),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // 登录、注册及已登录操作的反馈统一使用浮动提示，不占据页面顶部。
    if (!_messageSnackBarScheduled &&
        (_error.isNotEmpty || _notice.isNotEmpty)) {
      _messageSnackBarScheduled = true;
      final message = _error.isNotEmpty ? _error : _notice;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(message),
              behavior: SnackBarBehavior.floating,
            ),
          );
        setState(() {
          _error = '';
          _notice = '';
          _messageSnackBarScheduled = false;
        });
      });
    }

    return Scaffold(
      appBar: AppBar(
        centerTitle: true,
        title: Text(_t('个人中心', 'Member Center')),
        actions: [
          if (_loggedIn)
            IconButton(
              tooltip: _t('刷新会员资料', 'Refresh member profile'),
              onPressed: _busy
                  ? null
                  : () async {
                      setState(() => _busy = true);
                      try {
                        //远程配置失败时，不影响会员资料刷新
                        try {
                          await MemberPage.fetchRemoteConfig(forceRefresh: true);
                        } catch (error) {
                          debugPrint('手动更新远程配置失败');
                        }
                        

                        await _loadProfile();
                        if (mounted) setState(() => _notice = _t('资料已刷新', 'Profile refreshed.'));
                      } catch (error) {
                        if (error is _MemberSessionExpiredException) {
                          await _clearSession();
                          if (mounted) {
                            setState(() => _error = _t('登录已过期，请重新登录。', 'Your session has expired. Please log in again.'));
                          }
                        } else if (mounted) {
                          setState(() => _error = error.toString());
                        }
                      } finally {
                        if (mounted) setState(() => _busy = false);
                      }
                    },
              icon: const Icon(Icons.refresh_rounded),
            ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              controller: _pageScrollController,
              padding: const EdgeInsets.fromLTRB(0, 16, 0, 16),
              children: [
                if (_loggedIn) ...[
                  _buildProfileCard(),
                  const SizedBox(height: 12),
                  _buildPurchaseCard(),
                  const SizedBox(height: 12),
                  _buildRedeemCard(),
                  const SizedBox(height: 12),
                  _buildOrdersCard(),
                  const SizedBox(height: 12),
                  _buildSupportCard(),
                  const SizedBox(height: 12),
                  _buildAccountSettingsCard(),
                  const SizedBox(height: 12),
                ] else ...[
                  _buildAuthWelcome(),
                  _buildAuthCard(),
                ],
                _buildPendingRegistrationOrderCard(),
                _buildPaymentCard(),
                const SizedBox(height: 24),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
