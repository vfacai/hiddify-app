import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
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
  static Widget memberName001({required Widget child}) {
    return MemberStartupGate(child: child);
  }

// ============================================================
// 远程配置模块
// ============================================================

static String memberName002 = '';
static String memberName003 = '';

static List<String> memberName004 = [ '关键词1', '关键词2', '关键词3', ]; 
static List<String> memberName005 = [ '关键词1', '关键词2', '关键词3', ];


// 域名替换规则
static List<String> memberName006 = [];


// ============================================================
// 获取远程配置
// ============================================================

static Future<bool> memberName007() async {

  // 获取当前年份并进行 Base64 编码
  final memberName008 = DateTime.now().year.toString();

  final memberName009 = base64Encode(
    utf8.encode(memberName008),
  ).replaceAll('=', '').toLowerCase();


  // 生成候选域名
  const memberName010 = [
    '.com',
    '.xyz',
    '.top',
    '.cc',
    '.website',
  ];

  final memberName011 = memberName010
      .map((memberName012) => '$memberName009$memberName012')
      .toList();

  debugPrint('配置候选域名：$memberName011');


  // 并发探测所有候选域名
  final memberName013 = await Future.wait(
    memberName011.map(memberName014),
  );


  // 筛选有效域名，并按照响应速度排序
  final memberName015 = memberName013
      .whereType<Map<String, dynamic>>()
      .toList()
    ..sort(
      (memberName016, memberName017) => (memberName016['响应时间'] as int)
          .compareTo(memberName017['响应时间'] as int),
    );


  // 保留原代码中的本地测试地址
  memberName015.insert(0, {
    '配置地址': 'http://127.0.0.1',
    '响应时间': 0,
  });


  if (memberName015.isEmpty) {
    debugPrint('没有找到有效配置域名');
    return false;
  }


  // 按照响应速度依次获取 config.txt
  for (final memberName018 in memberName015) {

    final memberName019 = memberName018['配置地址'] as String;

    final memberName020 = '$memberName019/config.txt';

    debugPrint('正在获取配置：$memberName020');


    final memberName021 = await memberName022(memberName020);

    if (memberName021 == null) continue;


    final memberName023 = memberName021['状态码'] as int;

    final memberName024 = memberName021['内容'] as String;

    if (memberName023 != 200) continue;


    // 解析配置文件
    memberName025(memberName024);


    debugPrint('远程配置获取成功：$memberName020');

    debugPrint('自动链接：$memberName002');
    debugPrint('手动链接：$memberName003');
    debugPrint('域名替换规则：$memberName006');

    return true;
  }


  debugPrint('所有有效域名均未能获取配置');
  return false;
}


// ============================================================
// 请求远程文本
// ============================================================

static Future<Map<String, dynamic>?> memberName022(
  String memberName026,
) async {

  final memberName027 = HttpClient()
    ..connectionTimeout = const Duration(seconds: 8);

  try {

    final memberName028 = await memberName027
        .getUrl(Uri.parse(memberName026))
        .timeout(const Duration(seconds: 8));


    final memberName029 = await memberName028
        .close()
        .timeout(const Duration(seconds: 8));


    final memberName030 = await memberName029
        .transform(
          const Utf8Decoder(allowMalformed: true),
        )
        .join()
        .timeout(const Duration(seconds: 8));


    return {
      '状态码': memberName029.statusCode,
      '内容': memberName030,
    };

  } catch (memberName031) {

    debugPrint('请求失败：$memberName026，$memberName031');

    return null;

  } finally {

    memberName027.close(force: true);

  }
}


// ============================================================
// 探测远程域名
// HTTPS 优先，失败后尝试 HTTP
// ============================================================

static Future<Map<String, dynamic>?> memberName014(
  String memberName032,
) async {

  final memberName033 = Stopwatch()..start();


  for (final memberName034 in ['https', 'http']) {

    final memberName019 = '$memberName034://$memberName032';

    final memberName021 = await memberName022('$memberName019/');

    if (memberName021 == null) continue;


    final memberName023 = memberName021['状态码'] as int;

    final memberName030 = memberName021['内容'] as String;


    // 检查是否包含 <ok>...</ok>
    final memberName035 = RegExp(
      r'<ok>[\s\S]*?</ok>',
    ).hasMatch(memberName030);


    if (memberName023 == 200 && memberName035) {

      memberName033.stop();

      debugPrint(
        '有效域名：$memberName019，响应时间：${计时器.elapsedMilliseconds}ms',
      );


      return {
        '配置地址': memberName019,
        '响应时间': memberName033.elapsedMilliseconds,
      };
    }
  }


  memberName033.stop();

  debugPrint('域名无效：$memberName032');

  return null;
}


// ============================================================
// 获取指定配置区块
// ============================================================

static String memberName036(
  String memberName024,
  String memberName037,
) {

  final memberName038 = RegExp(
    '<$memberName037>([\\s\\S]*?)</$memberName037>',
  ).firstMatch(memberName024);


  return memberName038?.group(1)?.trim() ?? '';
}


// ============================================================
// 解析远程配置
// 目前只读取订阅链接和域名替换规则
// ============================================================

static void memberName025(
  String memberName024,
) {

  // 解析 peizi：订阅链接
  final memberName039 = memberName036(
    memberName024,
    'peizi',
  );


  for (final memberName040 in memberName039.split(RegExp(r'\r?\n'))) {

    final memberName041 = memberName040.indexOf('===');

    if (memberName041 < 0) continue;


    final memberName042 = memberName040.substring(0, memberName041).trim();

    final memberName043 = memberName040.substring(memberName041 + 3).trim();


    if (memberName042 == '_autoFreeProfilesUrl') {
      memberName002 = memberName043;

    } else if (memberName042 == '_url') {
      memberName003 = memberName043;

    // 自动删除订阅标题关键词
    } else if (memberName042 == '_自动删除订阅标题关键词') {
      memberName004 = memberName043.split('|');

    // 自动删除订阅链接关键词
    } else if (memberName042 == '_自动删除订阅链接关键词') {
      memberName005 = memberName043.split('|');
    }

  }


  // 解析 yumin：域名替换规则
  final memberName044 = memberName036(
    memberName024,
    'yumin',
  );


  memberName006 = memberName044
      .split(RegExp(r'\r?\n'))
      .map((memberName045) => memberName045.trim())
      .where((memberName045) => memberName045.contains('@==@'))
      .toList();


  debugPrint('远程配置解析完成');

  debugPrint('自动链接：$memberName002');

  debugPrint('手动链接：$memberName003');

  debugPrint('域名替换规则：$memberName006');
}


// ============================================================
// 替换订阅链接中的域名
// 只在实际请求网络时调用
// 不修改原始保存的订阅地址
// ============================================================

static String memberName046(
  String memberName047,
) {

  if (memberName047.isEmpty || memberName006.isEmpty) {
    return memberName047;
  }


  String memberName048 = memberName047;


  for (final memberName045 in memberName006) {

    final memberName049 = memberName045.split('@==@');

    if (memberName049.length != 2) continue;


    final memberName050 = memberName049[0].trim();

    final memberName051 = memberName049[1].trim();


    if (memberName050.isEmpty || memberName051.isEmpty) continue;


    memberName048 = memberName048.replaceAll(
      memberName050,
      memberName051,
    );
  }


  return memberName048;
}


















// ============================================================
// 自动删除指定关键词的订阅
// ============================================================

// 执行自动删除
static Future<void> memberName052(WidgetRef ref) async {
  final memberName053 = await ref.read(profileRepositoryProvider).requireValue
      .watchAll()
      .first;

  for (final memberName054 in memberName053.getOrElse((_) => [])) {
    if (memberName054 is! RemoteProfileEntity) continue;

    final memberName055 = memberName004.any(
      (memberName056) => memberName056.isNotEmpty && memberName054.name.toLowerCase().contains(memberName056.toLowerCase()),
    );

    final memberName057 = memberName005.any(
      (memberName056) => memberName056.isNotEmpty && memberName054.url.toLowerCase().contains(memberName056.toLowerCase()),
    );

    if (memberName055 || memberName057) {
      await ref.read(profileRepositoryProvider).requireValue
          .deleteById(memberName054.id, memberName054.active)
          .run();
    }
  }
}

}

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
  bool _memberName058 = false;
  bool _memberName059 = false;
  bool _memberName060 = true;

  @override
  void initState() {
    super.initState();
    // 等首帧绘制后再请求远程配置，确保用户能看到初始化动画。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _memberName061();
    });
  }

  Future<void> _memberName061() async {
    _memberName060 = ref.read(localePreferencesProvider).name.startsWith('zh');

    var memberName062 = false;
    try {
      memberName062 = await MemberPage.memberName007();
    } catch (memberName031, memberName063) {
      debugPrint('会员初始化失败：$memberName031\n$memberName063');
    }

    if (!mounted) return;
    setState(() {
      _memberName058 = memberName062;
      _memberName059 = !memberName062;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_memberName058) return widget.child;

    final memberName064 = _memberName059
        ? (_memberName060 ? '初始化失败' : 'Initialization failed')
        : (_memberName060 ? '正在初始化……' : 'Initializing...');

    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!_memberName059) const CircularProgressIndicator(),
              const SizedBox(height: 20),
              Text(memberName064),
            ],
          ),
        ),
      ),
    );
  }
}
