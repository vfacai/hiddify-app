import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:flutter_hooks/flutter_hooks.dart';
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
  static const int configCacheHours = 24;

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
    var cleaned = line.replaceFirst(RegExp(r'(?:;\s*//|\s+//).*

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
}), '').trim();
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