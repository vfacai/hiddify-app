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
  static Widget 启动拦截({required Widget child}) {
    return MemberStartupGate(child: child);
  }

// ============================================================
// 远程配置模块
// ============================================================

static String 自动链接 = '';
static String 手动链接 = '';

static List<String> 自动删除订阅标题关键词 = [ '关键词1', '关键词2', '关键词3', ]; 
static List<String> 自动删除订阅链接关键词 = [ '关键词1', '关键词2', '关键词3', ];


// 域名替换规则
static List<String> 域名替换规则 = [];


// ============================================================
// 获取远程配置
// ============================================================

static Future<bool> 获取远程配置() async {

  // 获取当前年份并进行 Base64 编码
  final 当前年份 = DateTime.now().year.toString();

  final 编码年份 = base64Encode(
    utf8.encode(当前年份),
  ).replaceAll('=', '').toLowerCase();


  // 生成候选域名
  const 域名后缀 = [
    '.com',
    '.xyz',
    '.top',
    '.cc',
    '.website',
  ];

  final 候选域名 = 域名后缀
      .map((后缀) => '$编码年份$后缀')
      .toList();

  debugPrint('配置候选域名：$候选域名');


  // 并发探测所有候选域名
  final 探测结果 = await Future.wait(
    候选域名.map(探测远程域名),
  );


  // 筛选有效域名，并按照响应速度排序
  final 有效域名 = 探测结果
      .whereType<Map<String, dynamic>>()
      .toList()
    ..sort(
      (甲, 乙) => (甲['响应时间'] as int)
          .compareTo(乙['响应时间'] as int),
    );


  // 保留原代码中的本地测试地址
  有效域名.insert(0, {
    '配置地址': 'http://127.0.0.1',
    '响应时间': 0,
  });


  if (有效域名.isEmpty) {
    debugPrint('没有找到有效配置域名');
    return false;
  }


  // 按照响应速度依次获取 config.txt
  for (final 域名信息 in 有效域名) {

    final 配置地址 = 域名信息['配置地址'] as String;

    final 配置文件地址 = '$配置地址/config.txt';

    debugPrint('正在获取配置：$配置文件地址');


    final 请求结果 = await 请求远程文本(配置文件地址);

    if (请求结果 == null) continue;


    final 状态码 = 请求结果['状态码'] as int;

    final 配置内容 = 请求结果['内容'] as String;

    if (状态码 != 200) continue;


    // 解析配置文件
    解析远程配置(配置内容);


    debugPrint('远程配置获取成功：$配置文件地址');

    debugPrint('自动链接：$自动链接');
    debugPrint('手动链接：$手动链接');
    debugPrint('域名替换规则：$域名替换规则');

    return true;
  }


  debugPrint('所有有效域名均未能获取配置');
  return false;
}


// ============================================================
// 请求远程文本
// ============================================================

static Future<Map<String, dynamic>?> 请求远程文本(
  String 请求地址,
) async {

  final 网络客户端 = HttpClient()
    ..connectionTimeout = const Duration(seconds: 8);

  try {

    final 请求 = await 网络客户端
        .getUrl(Uri.parse(请求地址))
        .timeout(const Duration(seconds: 8));


    final 响应 = await 请求
        .close()
        .timeout(const Duration(seconds: 8));


    final 响应内容 = await 响应
        .transform(
          const Utf8Decoder(allowMalformed: true),
        )
        .join()
        .timeout(const Duration(seconds: 8));


    return {
      '状态码': 响应.statusCode,
      '内容': 响应内容,
    };

  } catch (错误) {

    debugPrint('请求失败：$请求地址，$错误');

    return null;

  } finally {

    网络客户端.close(force: true);

  }
}


// ============================================================
// 探测远程域名
// HTTPS 优先，失败后尝试 HTTP
// ============================================================

static Future<Map<String, dynamic>?> 探测远程域名(
  String 域名,
) async {

  final 计时器 = Stopwatch()..start();


  for (final 协议 in ['https', 'http']) {

    final 配置地址 = '$协议://$域名';

    final 请求结果 = await 请求远程文本('$配置地址/');

    if (请求结果 == null) continue;


    final 状态码 = 请求结果['状态码'] as int;

    final 响应内容 = 请求结果['内容'] as String;


    // 检查是否包含 <ok>...</ok>
    final 包含有效标记 = RegExp(
      r'<ok>[\s\S]*?</ok>',
    ).hasMatch(响应内容);


    if (状态码 == 200 && 包含有效标记) {

      计时器.stop();

      debugPrint(
        '有效域名：$配置地址，响应时间：${计时器.elapsedMilliseconds}ms',
      );


      return {
        '配置地址': 配置地址,
        '响应时间': 计时器.elapsedMilliseconds,
      };
    }
  }


  计时器.stop();

  debugPrint('域名无效：$域名');

  return null;
}


// ============================================================
// 获取指定配置区块
// ============================================================

static String 获取配置区块(
  String 配置内容,
  String 区块名称,
) {

  final 匹配结果 = RegExp(
    '<$区块名称>([\\s\\S]*?)</$区块名称>',
  ).firstMatch(配置内容);


  return 匹配结果?.group(1)?.trim() ?? '';
}


// ============================================================
// 解析远程配置
// 目前只读取订阅链接和域名替换规则
// ============================================================

static void 解析远程配置(
  String 配置内容,
) {

  // 解析 peizi：订阅链接
  final 链接配置 = 获取配置区块(
    配置内容,
    'peizi',
  );


  for (final 配置行 in 链接配置.split(RegExp(r'\r?\n'))) {

    final 分隔位置 = 配置行.indexOf('===');

    if (分隔位置 < 0) continue;


    final 配置名称 = 配置行.substring(0, 分隔位置).trim();

    final 配置值 = 配置行.substring(分隔位置 + 3).trim();


    if (配置名称 == '_autoFreeProfilesUrl') {
      自动链接 = 配置值;

    } else if (配置名称 == '_url') {
      手动链接 = 配置值;

    // 自动删除订阅标题关键词
    } else if (配置名称 == '_自动删除订阅标题关键词') {
      自动删除订阅标题关键词 = 配置值.split('|');

    // 自动删除订阅链接关键词
    } else if (配置名称 == '_自动删除订阅链接关键词') {
      自动删除订阅链接关键词 = 配置值.split('|');
    }

  }


  // 解析 yumin：域名替换规则
  final 域名配置 = 获取配置区块(
    配置内容,
    'yumin',
  );


  域名替换规则 = 域名配置
      .split(RegExp(r'\r?\n'))
      .map((规则) => 规则.trim())
      .where((规则) => 规则.contains('@==@'))
      .toList();


  debugPrint('远程配置解析完成');

  debugPrint('自动链接：$自动链接');

  debugPrint('手动链接：$手动链接');

  debugPrint('域名替换规则：$域名替换规则');
}


// ============================================================
// 替换订阅链接中的域名
// 只在实际请求网络时调用
// 不修改原始保存的订阅地址
// ============================================================

static String 替换订阅域名(
  String 原始链接,
) {

  if (原始链接.isEmpty || 域名替换规则.isEmpty) {
    return 原始链接;
  }


  String 替换后的链接 = 原始链接;


  for (final 规则 in 域名替换规则) {

    final 规则内容 = 规则.split('@==@');

    if (规则内容.length != 2) continue;


    final 旧域名 = 规则内容[0].trim();

    final 新域名 = 规则内容[1].trim();


    if (旧域名.isEmpty || 新域名.isEmpty) continue;


    替换后的链接 = 替换后的链接.replaceAll(
      旧域名,
      新域名,
    );
  }


  return 替换后的链接;
}


















// ============================================================
// 自动删除指定关键词的订阅
// ============================================================

// 执行自动删除
static Future<void> 自动删除指定订阅(WidgetRef ref) async {
  final 订阅列表 = await ref.read(profileRepositoryProvider).requireValue
      .watchAll()
      .first;

  for (final 订阅 in 订阅列表.getOrElse((_) => [])) {
    if (订阅 is! RemoteProfileEntity) continue;

    final 标题匹配 = 自动删除订阅标题关键词.any(
      (词) => 词.isNotEmpty && 订阅.name.toLowerCase().contains(词.toLowerCase()),
    );

    final 链接匹配 = 自动删除订阅链接关键词.any(
      (词) => 词.isNotEmpty && 订阅.url.toLowerCase().contains(词.toLowerCase()),
    );

    if (标题匹配 || 链接匹配) {
      await ref.read(profileRepositoryProvider).requireValue
          .deleteById(订阅.id, 订阅.active)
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
  bool _初始化完成 = false;
  bool _初始化失败 = false;
  bool _中文界面 = true;

  @override
  void initState() {
    super.initState();
    // 等首帧绘制后再请求远程配置，确保用户能看到初始化动画。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _开始初始化();
    });
  }

  Future<void> _开始初始化() async {
    _中文界面 = ref.read(localePreferencesProvider).name.startsWith('zh');

    var 成功 = false;
    try {
      成功 = await MemberPage.获取远程配置();
    } catch (错误, 堆栈) {
      debugPrint('会员初始化失败：$错误\n$堆栈');
    }

    if (!mounted) return;
    setState(() {
      _初始化完成 = 成功;
      _初始化失败 = !成功;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_初始化完成) return widget.child;

    final 提示文字 = _初始化失败
        ? (_中文界面 ? '初始化失败' : 'Initialization failed')
        : (_中文界面 ? '正在初始化……' : 'Initializing...');

    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!_初始化失败) const CircularProgressIndicator(),
              const SizedBox(height: 20),
              Text(提示文字),
            ],
          ),
        ),
      ),
    );
  }
}
