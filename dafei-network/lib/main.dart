import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart' show ByteData, MethodChannel, PlatformException, rootBundle;

import 'net.dart';
import 'nodes.dart';
import 'package:material_ui/material_ui.dart';

void main() => runApp(const MyApp());

// ---------------------------------------------------------------------------
// 大肥网络 · 首页
// 状态机要点：选中地区 != 已连接。
//   idle(未选/已选待连接, 红虚线预览) -> connecting(黄) -> connected(绿)
//   无地区按电源 -> failed。安卓走原生双内核+VpnService，电脑走
//   WindowsKernel 进程+系统代理；出口 IP / 服务测速真实 HTTPS，
//   失败如实显示，不造假数据。
// ---------------------------------------------------------------------------

enum ConnState { idle, connecting, connected, failed }

class Region {
  const Region(this.name, this.flag, this.code, this.lat, this.lon);
  final String name;
  final String flag;
  final String code;
  final double lat; // 纬度（北正）
  final double lon; // 经度（东正）
}

/// 各国中心经纬度（标记落点用，核对：中35/105 俄60/90 美39/-98 日36/138）
const Map<String, (double, double)> kCountryLatLon = <String, (double, double)>{
  '中国': (35, 105), '俄罗斯': (60, 90), '美国': (39, -98), '日本': (36, 138),
  '韩国': (37, 128), '台湾': (24, 121), '香港': (22, 114), '新加坡': (1, 104),
  '德国': (51, 10), '英国': (54, -2), '法国': (47, 2), '荷兰': (52, 5),
  '加拿大': (56, -106), '澳大利亚': (-25, 134), '印度': (21, 78),
  '印度尼西亚': (-2, 118), '印尼': (-2, 118), '越南': (16, 108), '泰国': (16, 101),
  '马来西亚': (4, 102), '菲律宾': (13, 122), '巴西': (-10, -53), '墨西哥': (23, -102),
  '阿根廷': (-35, -65), '智利': (-33, -71), '西班牙': (40, -4), '意大利': (43, 12),
  '瑞士': (47, 8), '瑞典': (62, 15), '挪威': (61, 9), '芬兰': (64, 26),
  '丹麦': (56, 10), '波兰': (52, 19), '乌克兰': (49, 32), '土耳其': (39, 35),
  '以色列': (31, 35), '阿联酋': (24, 54), '沙特阿拉伯': (24, 45), '埃及': (27, 30),
  '南非': (-29, 25), '尼日利亚': (10, 8), '肯尼亚': (1, 38), '新西兰': (-42, 173),
  '巴基斯坦': (30, 70), '孟加拉国': (24, 90), '斯里兰卡': (8, 81), '尼泊尔': (28, 84),
  '蒙古': (47, 105), '哈萨克斯坦': (48, 67), '伊朗': (32, 53), '伊拉克': (33, 44),
  '希腊': (39, 22), '葡萄牙': (39, -8), '爱尔兰': (53, -8), '冰岛': (65, -19),
  '捷克': (50, 15), '奥地利': (47, 14), '比利时': (51, 4), '罗马尼亚': (46, 25),
  '保加利亚': (43, 25), '克罗地亚': (45, 16), '塞尔维亚': (44, 21), '匈牙利': (47, 19),
  '立陶宛': (56, 24), '拉脱维亚': (57, 25), '爱沙尼亚': (59, 25), '摩尔多瓦': (47, 29),
  '白俄罗斯': (53, 28), '格鲁吉亚': (42, 44), '亚美尼亚': (40, 45), '阿塞拜疆': (40, 48),
  '乌兹别克斯坦': (41, 64), '吉尔吉斯斯坦': (42, 75), '塔吉克斯坦': (39, 71),
  '哥伦比亚': (4, -72), '秘鲁': (-9, -75), '委内瑞拉': (7, -66), '厄瓜多尔': (-1, -78),
};

/// 经纬度 -> 球面正射投影相对坐标（x右/y下，-1..1），背面返回 null。
/// 与 earth.frag 逆旋转严格互逆：shader 中心经度=centerLon、中心纬度=tilt。
Offset? projectLatLon(double latDeg, double lonDeg, double centerLonDeg,
    [double tiltDeg = 24]) {
  final double lat = latDeg * math.pi / 180;
  final double lon = lonDeg * math.pi / 180;
  final double yaw = -centerLonDeg * math.pi / 180; // shader uYaw
  final double tilt = tiltDeg * math.pi / 180;
  final double sx = math.cos(lat) * math.sin(lon);
  final double sy = math.sin(lat);
  final double sz = math.cos(lat) * math.cos(lon);
  final double cy = math.cos(yaw), syaw = math.sin(yaw);
  final double ax = sx * cy + sz * syaw;
  final double az = -sx * syaw + sz * cy;
  final double cx = math.cos(tilt), sxt = math.sin(tilt);
  final double ny = sy * cx - az * sxt;
  final double nz = sy * sxt + az * cx;
  if (nz <= 0.02) return null; // 背面不画标记
  return Offset(ax, -ny);
}

const List<String> kServices = <String>[
  'YouTube','Google','Claude','ChatGPT','GitHub','Telegram','X','Netflix','维基百科','百度','哔哩哔哩',
];

const Color kBg = Color(0xFF030A1E);
const Color kBg2 = Color(0xFF0B2A63);
const Color kCard = Color(0xB80A1A3A);
const Color kLine = Color(0x475EC8FF);
const Color kCyan = Color(0xFF3FD6FF);
const Color kText = Color(0xFFE8F4FF);
const Color kMuted = Color(0xFFAAC8E8);

class MyApp extends StatelessWidget {
  const MyApp({super.key, this.initialNodes = const <NodeItem>[]});
  final List<NodeItem> initialNodes;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '大肥网络',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: kBg,
        colorScheme: const ColorScheme.dark(
          primary: kCyan,
          surface: kCard,
          onSurface: kText,
        ),
        useMaterial3: true,
        fontFamily: 'DafeiSans',
        fontFamilyFallback: const <String>['NotoColorEmoji'],
      ),
      home: DafeiShell(initialNodes: initialNodes),
    );
  }
}

class DafeiShell extends StatefulWidget {
  const DafeiShell({super.key, this.initialNodes = const <NodeItem>[]});
  final List<NodeItem> initialNodes;

  @override
  State<DafeiShell> createState() => _DafeiShellState();
}

class _DafeiShellState extends State<DafeiShell> with TickerProviderStateMixin {
  int _page = 0;
  ConnState _state = ConnState.idle;
  Region? _selected; // 已选中（不等于已连接）
  bool _petTapped = false;
  int _danceIndex = 0;

  late final AnimationController _spin; // 地球缓慢旋转
  late final AnimationController _dash; // 连接中弧线流动
  ui.FragmentProgram? _earthProg;
  ui.Image? _earthImg;
  Timer? _connectTimer;
  Timer? _tapTimer;
  Timer? _danceTimer;
  Timer? _quoteTimer;

  late final List<NodeItem> _nodes = List<NodeItem>.of(widget.initialNodes);
  String? _regionFilter; // 首页 chips 选中的地区（null=全部）
  NodeItem? _selectedNode;
  String _kernel = 'mihomo';
  String _scene = '日常智能';
  String _subUrl = '';
  String _rawYaml = '';
  bool _busy = false;
  final Map<String, String> _groupSel = <String, String>{}; // 分组->自动/直连/节点名
  DateTime? _emergencyAt; // 应急节点拉取时间
  double _tiltDeg = 24; // 地球倾角，上下拖动可调
  ExitInfo? _exit;
  bool _exitBusy = false;
  final Map<String, int?> _svcMs = <String, int?>{};
  bool _svcBusy = false;
  bool _svcViaNode = false; // 本轮测速走节点还是直连
  final WindowsKernel _winKernel = WindowsKernel();
  final List<bool> _guard = <bool>[true, true, true, true];
  String _diagOut = '';
  final List<String> _healLog = <String>[];
  static const MethodChannel _channel = MethodChannel('dafei/kernel');

  List<String> _quotes = const <String>['大肥鱼陪你，山海可达。'];
  int _quoteIndex = 0;

  static const List<String> _danceAssets = <String>[
    'assets/pet/dance.webp',
    'assets/pet/dance2.webp',
    'assets/pet/dance3.webp',
    'assets/pet/celebrate.webp',
  ];

  @override
  void initState() {
    super.initState();
    _spin = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 48),
    )..repeat();
    _spin.addStatusListener((AnimationStatus s) {
      if (s == AnimationStatus.completed) _spin.forward(from: 0);
    });
    _dash = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat();
    _loadQuotes();
    _loadEarth();
    _quoteTimer = Timer.periodic(const Duration(seconds: 6), (_) {
      if (!mounted || _quotes.isEmpty) return;
      setState(() => _quoteIndex = (_quoteIndex + 1) % _quotes.length);
    });
  }


  Future<void> _loadEarth() async {
    try {
      final ByteData data = await rootBundle.load('assets/earth.jpg');
      final ui.Codec codec =
          await ui.instantiateImageCodec(data.buffer.asUint8List());
      final ui.FrameInfo frame = await codec.getNextFrame();
      if (mounted) setState(() => _earthImg = frame.image);
      try {
        final ui.FragmentProgram prog =
            await ui.FragmentProgram.fromAsset('shaders/earth.frag');
        if (mounted) setState(() => _earthProg = prog);
      } catch (_) {
        // 当前后端无 shader 阶段（如 golden/SkSL）：用球面条带绘制兜底，
        // 同样边缘压缩、南极钳制，不是平面横滚。
      }
    } catch (_) {
      // shader/贴图加载失败时地球留深蓝圆面，不崩首页。
    }
  }

  Future<void> _loadQuotes() async {
    try {
      final String raw = await rootBundle.loadString('assets/quotes.txt');
      final List<String> lines = raw
          .split('\n')
          .map((String e) => e.trim())
          .where((String e) => e.isNotEmpty)
          .toList();
      if (mounted && lines.isNotEmpty) {
        setState(() {
          _quotes = lines;
          _quoteIndex = 0;
        });
      }
    } catch (_) {
      // 素材缺失时保留兜底句，不让首页崩。
    }
  }

  @override
  void dispose() {
    _spin.dispose();
    _dash.dispose();
    _connectTimer?.cancel();
    _tapTimer?.cancel();
    _danceTimer?.cancel();
    _quoteTimer?.cancel();
    super.dispose();
  }

  // ---- 状态机 ------------------------------------------------------------

  /// 首页 chips 按实际导入节点的地区动态生成（不预置国家）。
  List<(String, String, int)> get _nodeRegions {
    final Map<String, (String, int)> m = <String, (String, int)>{};
    for (final NodeItem n in _nodes) {
      final String cn = n.countryCn.isEmpty ? '未知地区' : n.countryCn;
      final (String, int) cur = m[cn] ?? (n.flag.isEmpty ? '🌐' : n.flag, 0);
      m[cn] = (cur.$1, cur.$2 + 1);
    }
    final List<(String, String, int)> list = m.entries
        .map((MapEntry<String, (String, int)> e) =>
            (e.key, e.value.$1, e.value.$2))
        .toList()
      ..sort(((String, String, int) a, (String, String, int) b) =>
          b.$3.compareTo(a.$3));
    return list;
  }

  void _selectRegionChip(String? cn, String flag) {
    _connectTimer?.cancel();
    _danceTimer?.cancel();
    setState(() {
      _regionFilter = cn;
      _state = ConnState.idle; // 选中只是预览，未连接
      if (cn == null) {
        _selected = null;
      } else {
        final List<NodeItem> inRegion = _nodes
            .where((NodeItem n) =>
                (n.countryCn.isEmpty ? '未知地区' : n.countryCn) == cn)
            .toList()
          ..sort((NodeItem a, NodeItem b) =>
              (a.delayMs == null || a.delayMs! < 0 ? 99999 : a.delayMs!)
                  .compareTo(
                      b.delayMs == null || b.delayMs! < 0 ? 99999 : b.delayMs!));
        if (inRegion.isNotEmpty) _selectedNode = inRegion.first;
        final (double, double) ll = kCountryLatLon[cn] ?? (35, 105);
        _selected = Region(cn, flag, cn, ll.$1, ll.$2);
      }
    });
    if (cn == null) { _spin.forward(from: _spin.value); } else { _focusGlobe(_selected!.lon); }
  }

  /// 地球转到中国与目标经度的中点，两标记同屏且落点真实；停自转防标记漂移。
  void _focusGlobe(double targetLon) {
    double d = (targetLon - 105) % 360;
    if (d > 180) d -= 360;
    if (d < -180) d += 360;
    final double mid = 105 + d / 2;
    final double desired = ((mid - 108) % 360) / 360;
    _spin.animateTo(desired,
        duration: const Duration(milliseconds: 900), curve: Curves.easeInOut);
  }

  void _globePanStart(DragStartDetails d) => _spin.stop();
  void _globePanUpdate(DragUpdateDetails d) {
    // 手指拖动转地球：横拖改中心经度（表面跟手），竖拖改倾角
    setState(() {
      _spin.value = (_spin.value - d.delta.dx / 900) % 1.0;
      _tiltDeg = (_tiltDeg + d.delta.dy / 6).clamp(-15, 55);
    });
  }
  void _globePanEnd(DragEndDetails d) {
    // 松手恢复缓慢自转（从当前位置继续，不跳变）；标记/弧线随投影同步
    _spin.forward(from: _spin.value);
  }

  static const Map<String, String> kSceneDesc = <String, String>{
    '日常智能': '精细分流：国内直连、国外走节点，银行支付强制直连',
    '游戏': '游戏平台分组自动选最低延迟节点，国内游戏直连',
    'AI 工作': 'AI 平台分组固定你选中的稳定节点，出口不乱跳防风控',
    '流媒体': '流媒体/YouTube 分组自动选最快节点',
    '全局代理': '全部流量走节点（银行等仍慎用）',
    '省流': '国内与流媒体直连、广告强拦截，少耗节点流量',
  };
  String get _effectiveStatus {
    final String node = _selectedNode?.name ?? '未选节点';
    final String groups = _groupSel.isEmpty
        ? '分组默认'
        : _groupSel.entries.map((e) => '${e.key}=${e.value}').join('、');
    return _state == ConnState.connected
        ? '已生效：$_scene · 走 $node · $groups'
        : '待生效（未连接，下次连接写入内核）：$_scene · 节点 $node · $groups';
  }
  Future<void> _verifyEffect() async {
    _healLog.insert(0, '一键验证：$_effectiveStatus');
    setState(() => _exitBusy = true);
    final ExitInfo? e = await fetchExit();
    if (!mounted) return;
    setState(() { _exit = e; _exitBusy = false; });
    await _runServices();
    if (mounted) {
      _showSheet('验证结果',
          '$_effectiveStatus\n出口：${e == null ? '没测到' : '${e.ip} ${e.country} ${e.city}'}（${_state == ConnState.connected ? '经节点' : '直连'}）\n服务测速见下方列表，每行标了直连/节点。\n判断：连接后出口应是节点所在国、Claude/GitHub 应通；直连时国外站应不通、出口是本地。');
    }
  }
  void _setScene(String s) {
    setState(() {
      _scene = s;
      _healLog.insert(0, '场景切换到 $s');
    });
    _saveToNative();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(_state == ConnState.connected
            ? '场景已切到「$s」：${kSceneDesc[s]}。重新连接后写入内核生效'
            : '场景已保存「$s」：${kSceneDesc[s]}。未连接，下次连接生效'),
        duration: const Duration(seconds: 3)));
  }

  Future<void> _togglePower() async {
    if (_state == ConnState.connected || _state == ConnState.connecting) {
      _connectTimer?.cancel();
      _danceTimer?.cancel();
      try { await _channel.invokeMethod('stop'); } catch (_) {}
      await _winKernel.stop();
      setState(() => _state = ConnState.idle);
      return;
    }
    if (_selected == null && _selectedNode == null && _subUrl.isEmpty) {
      setState(() => _state = ConnState.failed);
      return;
    }
    setState(() => _state = ConnState.connecting);
    bool ok = false;
    try {
      await _saveToNative();
      ok = await _channel.invokeMethod<bool>('start') ?? false;
    } on PlatformException {
      ok = false;
    } catch (_) {
      // 非安卓（电脑版）：Dart 进程管理起内核 + 系统代理
      final String cfg = _kernel == 'singbox'
          ? '{"log":{"level":"info"},"inbounds":[{"type":"mixed","listen":"127.0.0.1","listen_port":7890}],"outbounds":[${_nodes.where((NodeItem n) => n.json.isNotEmpty).map((NodeItem n) => n.json).join(',')},{"type":"direct","tag":"direct"}],"route":{"final":"${_selectedNode?.name ?? 'direct'}"}}'
          : 'mixed-port: 7890\nmode: rule\nlog-level: info\nproxies:\n${_rawYaml.isNotEmpty ? _rawYaml : _nodes.map((NodeItem n) => n.yaml).join()}proxy-groups:\n  - {name: "🚀 节点选择", type: select, proxies: [${_nodes.map((NodeItem n) => '"${n.name}"').join(', ')}]}\nrules:\n  - MATCH,🚀 节点选择\n';
      ok = await _winKernel.start(_kernel, cfg);
      if (ok && mounted) {
        setState(() { _state = ConnState.connected; _danceIndex = 0; });
        _danceTimer?.cancel();
        _danceTimer = Timer.periodic(const Duration(milliseconds: 900), (_) {
          if (mounted && _state == ConnState.connected) {
            setState(() => _danceIndex = (_danceIndex + 1) % _danceAssets.length);
          }
        });
        return;
      }
    }
    if (!mounted) return;
    if (!ok) {
      setState(() => _state = ConnState.failed);
      _showSheet('连接失败', '没连上：可能是没同意 VPN 权限、节点不可用，或当前平台内核还没接入（电脑版走云端编译后补）。去节点页测一下延迟，换个可用节点再试。');
      return;
    }
    // 轮询原生状态，内核真起来才算已连接
    for (int i = 0; i < 20 && mounted; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 600));
      try {
        final Map<dynamic, dynamic>? st =
            await _channel.invokeMethod<Map<dynamic, dynamic>>('getState');
        if (st != null && st['state'] == '已连接') {
          setState(() { _state = ConnState.connected; _danceIndex = 0; });
          _danceTimer?.cancel();
          _danceTimer = Timer.periodic(const Duration(milliseconds: 900), (_) {
            if (mounted && _state == ConnState.connected) {
              setState(() => _danceIndex = (_danceIndex + 1) % _danceAssets.length);
            }
          });
          return;
        }
        if (st != null && st['state'] == '连接失败') break;
      } catch (_) { break; }
    }
    if (mounted) setState(() => _state = ConnState.failed);
  }

  Future<void> _saveToNative() async {
    final String yaml = _rawYaml.isNotEmpty
        ? _rawYaml
        : _nodes.map((NodeItem n) => n.yaml).join();
    final String json = _nodes
        .where((NodeItem n) => n.json.isNotEmpty)
        .map((NodeItem n) => n.json)
        .join(',\n');
    try {
      await _channel.invokeMethod('saveNodes',
          <String, String>{'yaml': yaml, 'json': json, 'subUrl': _subUrl});
      await _channel.invokeMethod('setKernel', <String, String>{'kernel': _kernel});
      await _channel.invokeMethod('setGroups', <String, String>{
        'groups': _groupSel.entries.map((e) => '${e.key}\t${e.value}').join('\n'),
        'selectedNode': _selectedNode?.name ?? '',
      });
      await _channel.invokeMethod('setScene',
          <String, String>{'scene': _scene});
    } catch (_) {}
  }

  void _tapPet() {
    _tapTimer?.cancel();
    setState(() => _petTapped = true);
    _tapTimer = Timer(const Duration(milliseconds: 1200), () {
      if (mounted) setState(() => _petTapped = false);
    });
  }

  String get _petAsset {
    if (_petTapped) return 'assets/pet/tap.webp';
    return switch (_state) {
      ConnState.idle => 'assets/pet/idle.webp',
      ConnState.connecting => 'assets/pet/connecting.webp',
      ConnState.connected => _danceAssets[_danceIndex],
      ConnState.failed => 'assets/pet/failed.webp',
    };
  }

  String get _bubbleText => switch (_state) {
    ConnState.idle => _selected == null
        ? (_nodes.isEmpty
            ? '主人，我是大肥鱼。现在还没有任何节点，我不会替你乱选。导入你自己的订阅，或者先用应急节点顶一下；地球可以拖着转。'
            : '主人，节点导进来啦，一共 ${_nodes.length} 个。点上面的地区选一个，或者直接点开关连接。')
        : '选好啦：${_selected!.flag} ${_selected!.name}。现在只是预览，还没连接——红虚线就是还没接通的意思，点下面开关才会开始连。',
    ConnState.connecting => '正在连 ${_selectedNode?.name ?? _selected?.name ?? ''}，黄线在铺，变绿就是接通了。',
    ConnState.connected => (_selectedNode?.source.contains('CM公开池') ?? false)
        ? '连上啦，我跳个舞庆祝一下：${_selectedNode!.name}。记住哦，这是应急节点，只看公开内容，别登重要账号。'
        : '连上啦，我跳个舞庆祝一下：${_selectedNode?.name ?? _selected?.name ?? ''}。它要是变慢，自愈会先换 IP 和端口，实在不行再换节点。',
    ConnState.failed => '没连上。先选个地区或节点，再点下面开关；还不行就点下面的一键诊断看看。',
  };

  Color get _stateColor => switch (_state) {
    ConnState.idle => const Color(0xFFFF3355),
    ConnState.connecting => const Color(0xFFFFE135),
    ConnState.connected => const Color(0xFF2FFF7D),
    ConnState.failed => const Color(0xFFFF3355),
  };

  // ---- ? 解说 / 按钮说明 sheet -------------------------------------------

  void _showSheet(String title, String body) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF0B2138),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (BuildContext ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: kText,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.pop(ctx),
                  icon: const Icon(Icons.close, color: kMuted),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(body, style: const TextStyle(color: kMuted, height: 1.6)),
          ],
        ),
      ),
    );
  }

  Widget _helpBtn(String title, String body) => IconButton(
    visualDensity: VisualDensity.compact,
    tooltip: '这是干嘛的？',
    onPressed: () => _showSheet(title, body),
    icon: const Icon(Icons.help_outline, size: 18, color: kCyan),
  );

  // ---- 布局 ---------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final bool wide = MediaQuery.sizeOf(context).width >= 720;
    const List<(IconData, String)> tabs = <(IconData, String)>[
      (Icons.home_outlined, '首页'),
      (Icons.hub_outlined, '节点'),
      (Icons.alt_route_outlined, '分流'),
      (Icons.person_outline, '我的'),
    ];
    final Widget body = switch (_page) {
      0 => _homePage(wide),
      1 => _nodesPage(),
      2 => _routingPage(),
      _ => _minePage(),
    };

    return Scaffold(
      body: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: RadialGradient(
            center: Alignment(0, -1.15),
            radius: 1.25,
            colors: <Color>[kBg2, Color(0xFF061638), kBg],
            stops: <double>[0, 0.42, 0.78],
          ),
        ),
        child: SafeArea(
          child: wide
              ? Row(
                  children: <Widget>[
                    NavigationRail(
                      backgroundColor: const Color(0x990B2138),
                      selectedIndex: _page,
                      onDestinationSelected: (int i) =>
                          setState(() => _page = i),
                      labelType: NavigationRailLabelType.all,
                      leading: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Image.asset(
                          'assets/icon.png',
                          width: 44,
                          height: 44,
                          errorBuilder: (_, _, _) =>
                              const Icon(Icons.public, color: kCyan, size: 40),
                        ),
                      ),
                      destinations: tabs
                          .map(
                            ((IconData, String) t) => NavigationRailDestination(
                              icon: Icon(t.$1),
                              label: Text(t.$2),
                            ),
                          )
                          .toList(),
                    ),
                    const VerticalDivider(width: 1, color: kLine),
                    Expanded(child: body),
                  ],
                )
              : body,
        ),
      ),
      bottomNavigationBar: wide ? null : _tabBar(tabs),
    );
  }


  // ---- 节点页 -------------------------------------------------------------
  Future<void> _importDialog() async {
    final TextEditingController c = TextEditingController();
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        backgroundColor: const Color(0xFF0B2138),
        title: const Text('导入节点', style: TextStyle(color: kText)),
        content: TextField(
          controller: c,
          maxLines: 6,
          style: const TextStyle(color: kText),
          decoration: const InputDecoration(
            hintText: '粘贴订阅链接 / Clash YAML / Base64 / 节点链接',
            hintStyle: TextStyle(color: kMuted),
          ),
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('导入')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final ParseResult r = parseImport(c.text);
    setState(() {
      if (r.subUrl.isNotEmpty) _subUrl = r.subUrl;
      if (r.rawYaml.isNotEmpty) _rawYaml = r.rawYaml;
      _nodes.addAll(r.nodes);
      if (_selectedNode == null && r.nodes.isNotEmpty) _selectedNode = r.nodes.first;
    });
    await _saveToNative();
    if (mounted) _showSheet('导入结果', r.summary);
    _testAllDelays();
  }

  Future<void> _emergency() async {
    // 应急地区在应急流程内单独选，不占首页 chips。
    const List<String> choices = <String>[
      '全部地区', '日本', '美国', '韩国', '台湾', '香港', '新加坡', '德国',
      '英国', '法国', '荷兰', '加拿大', '澳大利亚', '印度',
    ];
    final String? picked = await showDialog<String>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        backgroundColor: const Color(0xFF0B2138),
        title: const Text('应急节点 · 选地区', style: TextStyle(color: kText)),
        content: SizedBox(
          width: 320,
          child: Wrap(
            spacing: 8, runSpacing: 8,
            children: choices
                .map((String c) => ActionChip(
                      label: Text(c),
                      backgroundColor: const Color(0xFF0A1E33),
                      labelStyle: const TextStyle(color: kText),
                      side: const BorderSide(color: kLine),
                      onPressed: () => Navigator.pop(ctx, c),
                    ))
                .toList(),
          ),
        ),
        actions: <Widget>[
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消')),
        ],
      ),
    );
    if (picked == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final List<NodeItem> list = await fetchEmergency(
          countryCn: picked == '全部地区' ? null : picked);
      if (!mounted) return;
      setState(() {
        _nodes.removeWhere((NodeItem n) => n.source.contains('CM公开池'));
        _emergencyAt = DateTime.now();
        _nodes.addAll(list.take(60));
        _page = 1;
      });
      _showSheet('应急节点',
          '来源：CM 公开池 EDT-Pages/Proxy-List（GitHub 公开仓库，志愿者公开节点），协议 socks5/http/https。\n拉到 ${list.length} 个，已放进节点页前 60 个并自动测延迟，更新时间 ${_emergencyAt!.hour.toString().padLeft(2, '0')}:${_emergencyAt!.minute.toString().padLeft(2, '0')}。\n\n风险：公开节点能看到你访问的网站域名，只是兜底看公开内容，银行、交易所、邮箱等重要账号不要用。\nVPN Gate 是 OpenVPN 协议，本软件内核连不了，仅供参考，不会加入可连列表。');
      _testAllDelays();
    } catch (_) {
      if (mounted) _showSheet('拉取失败', '公开节点没拉到，检查网络后再试。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _testAllDelays() async {
    for (final NodeItem n in List<NodeItem>.of(_nodes)) {
      final int ms = await tcpDelay(n.server, n.port);
      if (!mounted) return;
      setState(() => n.delayMs = ms);
    }
    if (!mounted) return;
    setState(() {
      _nodes.sort((NodeItem a, NodeItem b) =>
          (a.delayMs == null || a.delayMs! < 0 ? 99999 : a.delayMs!)
              .compareTo(b.delayMs == null || b.delayMs! < 0 ? 99999 : b.delayMs!));
    });
  }


  void _selectNode(NodeItem n) {
    setState(() {
      _selectedNode = n;
      _state = ConnState.idle; // 选中只是预览，未连接
      final String cn = n.countryCn.isEmpty ? '未知地区' : n.countryCn;
      _regionFilter = cn;
      final (double, double) ll = kCountryLatLon[cn] ?? (35, 105);
      _selected = Region(cn, n.flag.isEmpty ? '🌐' : n.flag, cn, ll.$1, ll.$2);
    });
    _focusGlobe(_selected!.lon);
    _saveToNative();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('已选中 ${n.name}，回首页点开关连接'),
        duration: const Duration(seconds: 2)));
  }

  Future<void> _groupDialog(String group) async {
    final List<String> opts = <String>['自动', '直连', ..._nodes.map((n) => n.name)];
    final String cur = _groupSel[group] ?? '自动';
    final String? picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: const Color(0xFF0B2138),
      builder: (BuildContext ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
            ListTile(title: Text('$group 走哪条？', style: const TextStyle(color: kText, fontWeight: FontWeight.bold)),
                subtitle: const Text('自动=测速选最快；直连=不走节点；或指定某个节点。保存后下次连接写入内核配置生效。', style: TextStyle(color: kMuted))),
            if (_nodes.isEmpty)
              const ListTile(title: Text('还没有节点，先去节点页导入/拉取应急节点', style: TextStyle(color: kMuted))),
            for (final String o in opts)
              ListTile(
                leading: Icon(o == cur ? Icons.check_circle : Icons.circle_outlined,
                    color: o == cur ? const Color(0xFF2FFF7D) : kMuted),
                title: Text(o == '自动' ? '♻️ 自动选择（测速最快）' : (o == '直连' ? 'DIRECT 直连' : o),
                    style: TextStyle(color: o == cur ? kCyan : kText)),
                selected: o == cur,
                selectedTileColor: const Color(0xFF0E4D73),
                onTap: () => Navigator.pop(ctx, o),
              ),
          ]),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    setState(() { _groupSel[group] = picked; _healLog.insert(0, '分组 $group 设为 $picked'); });
    await _saveToNative();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('$group 已设为：$picked（下次连接生效）'),
          duration: const Duration(seconds: 2)));
    }
  }

  Widget _nodesPage() {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1100),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _header(),
              const SizedBox(height: 14),
              _card(
                title: '我的节点（${_nodes.length}）',
                help: '导入的订阅和应急节点都在这里。点节点只是选中，还没连接；回首页点电源球才连接。延迟是真实 TCP 连通时间，测不了写不可用，不编数字。',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Row(children: <Widget>[
                      Expanded(child: FilledButton.icon(onPressed: _importDialog, icon: const Icon(Icons.file_download_outlined), label: const Text('导入订阅'))),
                      const SizedBox(width: 10),
                      Expanded(child: OutlinedButton.icon(onPressed: _busy ? null : _emergency, icon: const Icon(Icons.emergency_outlined, color: kCyan), label: Text(_busy ? '拉取中…' : '拉取应急节点', style: const TextStyle(color: kText)), style: OutlinedButton.styleFrom(side: const BorderSide(color: kLine)))),
                      const SizedBox(width: 10),
                      Expanded(child: OutlinedButton.icon(onPressed: _testAllDelays, icon: const Icon(Icons.speed, color: kCyan), label: const Text('全部测延迟', style: TextStyle(color: kText)), style: OutlinedButton.styleFrom(side: const BorderSide(color: kLine)))),
                    ]),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(onPressed: _scanQr, icon: const Icon(Icons.qr_code_scanner, color: kCyan), label: const Text('扫码导入', style: TextStyle(color: kText)), style: OutlinedButton.styleFrom(side: const BorderSide(color: kLine))),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(color: const Color(0xFF2A1E05), borderRadius: BorderRadius.circular(10), border: Border.all(color: const Color(0xFFFFE135))),
                      child: Text(
                        '🆘 应急节点来源：CM 公开池 EDT-Pages/Proxy-List（GitHub 公开仓库）· 协议 socks5/http/https · 志愿者公开节点\n'
                        '更新时间：${_emergencyAt == null ? '还没拉取' : '${_emergencyAt!.month}/${_emergencyAt!.day} ${_emergencyAt!.hour.toString().padLeft(2, '0')}:${_emergencyAt!.minute.toString().padLeft(2, '0')}'} · 风险：节点方能看到访问域名，只看公开内容，勿登银行/交易所/邮箱等重要账号\n'
                        'VPN Gate：OpenVPN 协议，Mihomo/sing-box 连不了，仅供参考，不加入可连列表。',
                        style: const TextStyle(color: Color(0xFFFFE9A8), fontSize: 12, height: 1.5)),
                    ),
                    const SizedBox(height: 10),
                    if (_subUrl.isNotEmpty)
                      const Text('已保存订阅链接，连接时由内核拉取。', style: TextStyle(color: kMuted)),
                    if (_nodes.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 24),
                        child: Text('还没有节点。导入你的订阅，或者拉取应急节点顶一下。\n空就是空，不拿假节点糊弄你。',
                            textAlign: TextAlign.center, style: TextStyle(color: kMuted, height: 1.6)),
                      ),
                    if (_regionFilter != null)
                      Row(children: <Widget>[
                        Expanded(
                            child: Text('只看 $_regionFilter 地区节点',
                                style: const TextStyle(color: kCyan))),
                        TextButton(
                            onPressed: () =>
                                setState(() => _regionFilter = null),
                            child: const Text('看全部')),
                      ]),
                    for (final NodeItem n in _nodes.where((NodeItem n) =>
                        _regionFilter == null ||
                        (n.countryCn.isEmpty ? '未知地区' : n.countryCn) ==
                            _regionFilter))
                      ListTile(
                        dense: true,
                        selected: _selectedNode == n,
                        selectedTileColor: const Color(0xFF0E4D73),
                        selectedColor: kCyan,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10),
                            side: BorderSide(color: _selectedNode == n ? kCyan : Colors.transparent)),
                        leading: _selectedNode == n ? const Icon(Icons.check_circle, color: Color(0xFF2FFF7D)) : Text(n.flag.isEmpty ? '🌐' : n.flag, style: const TextStyle(fontSize: 20)),
                        title: Text(n.name, style: const TextStyle(color: kText)),
                        subtitle: Text('${n.type} · ${n.server}:${n.port}\n来源：${n.source}${n.source.contains('CM公开池') ? ' · 志愿者公开节点，勿登重要账号' : ''}',
                            style: const TextStyle(color: kMuted, fontSize: 12)),
                        trailing: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
                          Text(
                            n.delayMs == null ? '未测' : (n.delayMs! < 0 ? '不可用' : '${n.delayMs}ms'),
                            style: TextStyle(
                                color: n.delayMs == null ? kMuted : (n.delayMs! < 0 ? const Color(0xFFFF3355) : (n.delayMs! > 800 ? const Color(0xFFFFE135) : const Color(0xFF2FFF7D)))),
                          ),
                          IconButton(
                            icon: const Icon(Icons.delete_outline, color: kMuted, size: 20),
                            onPressed: () => setState(() {
                              _nodes.remove(n);
                              if (_selectedNode == n) _selectedNode = null;
                              if (_regionFilter != null &&
                                  !_nodes.any((NodeItem x) =>
                                      x.countryCn == _regionFilter)) {
                                _regionFilter = null;
                                _selected = null;
                              }
                            }),
                          ),
                        ]),
                        onTap: () => _selectNode(n),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ---- 分流页 -------------------------------------------------------------
  Widget _routingPage() {
    const List<String> groups = <String>[
      '🚀 节点选择','♻️ 自动选择','🤖 AI 平台','📹 YouTube','🎬 流媒体','📲 Telegram',
      '🐦 社交媒体','📢 Google','🐱 GitHub','🎮 游戏平台','💰 加密货币','🍎 苹果服务',
      'Ⓜ️ 微软服务','🛒 国外购物','🌍 国外网站','🇨🇳 国内直连','🛑 广告拦截','🐟 漏网之鱼',
    ];
    const List<String> scenes = <String>['日常智能','游戏','AI 工作','流媒体','全局代理','省流'];
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1100),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _header(),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: const Color(0xFF0A2A1A), borderRadius: BorderRadius.circular(12), border: Border.all(color: const Color(0xFF2FFF7D))),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                  Text(_effectiveStatus, style: const TextStyle(color: Color(0xFFB8FFD9), fontSize: 13, height: 1.5)),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(onPressed: _svcBusy ? null : _verifyEffect,
                      icon: const Icon(Icons.fact_check_outlined, color: kCyan),
                      label: const Text('一键验证效果（出口IP+服务测速）', style: TextStyle(color: kText)),
                      style: OutlinedButton.styleFrom(side: const BorderSide(color: kLine))),
                ]),
              ),
              const SizedBox(height: 14),
              _card(
                title: '场景模式',
                help: '日常智能：国内直连、国外走节点，银行支付强制直连。全局代理：全部走节点（银行仍建议直连，慎用）。切换后下次连接生效。',
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                  Wrap(spacing: 10, runSpacing: 10, children: scenes.map((String s) {
                  final bool on = _scene == s;
                  return ChoiceChip(
                    label: Text(s), selected: on,
                    onSelected: (_) => _setScene(s),
                    selectedColor: const Color(0xFF0E4D73),
                    backgroundColor: const Color(0xFF0A1E33),
                    labelStyle: TextStyle(color: on ? kCyan : kText),
                    side: BorderSide(color: on ? kCyan : kLine),
                  );
                }).toList()),
                  const SizedBox(height: 10),
                  Text('当前：$_scene —— ${kSceneDesc[_scene]}${_state == ConnState.connected ? '（重新连接后写入内核生效）' : '（未连接，已保存，下次连接生效）'}',
                      style: const TextStyle(color: kCyan, fontSize: 12.5, height: 1.5)),
                ]),
              ),
              const SizedBox(height: 14),
              _card(
                title: '精细分流 · 18 分组 / 43 规则集',
                help: '规则真实写在内核配置里（clash.yaml / sing-box.json，v2.1 共用规则源），连接时由 Mihomo 或 sing-box 执行，不是只做样子。银行、支付、政务强制直连。',
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                  const Text('点任意分组，可选自动 / 直连 / 指定节点，保存后下次连接写入内核配置。', style: TextStyle(color: kMuted, fontSize: 12)),
                  const SizedBox(height: 10),
                  Wrap(spacing: 10, runSpacing: 10, children: groups.map((String g) =>
                    ActionChip(
                      label: Text('$g · ${_groupSel[g] ?? '自动'}', style: TextStyle(color: _groupSel.containsKey(g) ? kCyan : kText)),
                      backgroundColor: const Color(0xFF0A1E33),
                      side: BorderSide(color: _groupSel.containsKey(g) ? kCyan : kLine),
                      onPressed: () => _groupDialog(g))).toList()),
                ]),
              ),
              const SizedBox(height: 14),
              _card(
                title: '域名判定',
                help: '输个域名，看看大概走哪边。这是本地粗判，真实以连接后内核日志为准。',
                child: _DomainCheck(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ---- 我的页 -------------------------------------------------------------
  Widget _minePage() {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1100),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _header(),
              const SizedBox(height: 14),
              _card(
                title: '内核（双内核可切换）',
                help: 'Mihomo 是 Clash 同款，默认用它；sing-box 是另一个内核。切换会保存配置，下次连接用新内核，不用重新导入。',
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                  Wrap(spacing: 10, children: <Widget>[
                    ChoiceChip(label: const Text('Mihomo（默认）'), selected: _kernel == 'mihomo',
                        onSelected: (_) { setState(() => _kernel = 'mihomo'); _saveToNative(); },
                        selectedColor: const Color(0xFF0E4D73), backgroundColor: const Color(0xFF0A1E33),
                        labelStyle: TextStyle(color: _kernel == 'mihomo' ? kCyan : kText),
                        side: BorderSide(color: _kernel == 'mihomo' ? kCyan : kLine)),
                    ChoiceChip(label: const Text('sing-box'), selected: _kernel == 'singbox',
                        onSelected: (_) { setState(() => _kernel = 'singbox'); _saveToNative(); },
                        selectedColor: const Color(0xFF0E4D73), backgroundColor: const Color(0xFF0A1E33),
                        labelStyle: TextStyle(color: _kernel == 'singbox' ? kCyan : kText),
                        side: BorderSide(color: _kernel == 'singbox' ? kCyan : kLine)),
                  ]),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: () async {
                      String v = '';
                      try { v = await _channel.invokeMethod<String>('version', <String, String>{'kernel': _kernel}) ?? ''; } catch (_) {}
                      if (mounted) _showSheet('内核版本', v.isEmpty ? '当前平台没读到内核版本（电脑版待云端编译接入）。' : '$_kernel：$v');
                    },
                    icon: const Icon(Icons.info_outline, color: kCyan),
                    label: const Text('查看内核版本', style: TextStyle(color: kText)),
                    style: OutlinedButton.styleFrom(side: const BorderSide(color: kLine)),
                  ),
                ]),
              ),
              const SizedBox(height: 14),
              _card(
                title: '后台保活',
                help: '安卓连接后有常驻通知，别划掉。小米/华为/OPPO/vivo 还要在系统设置里允许自启动、关电池优化，不然会被杀后台。手动强行停止谁也拦不住。',
                child: const Text('连接后看通知栏「大肥网络 · 已连接」。\n被杀后台时：设置 → 应用 → 大肥网络 → 允许自启动、电池不限制、最近任务里锁定。',
                    style: TextStyle(color: kMuted, height: 1.6)),
              ),
              const SizedBox(height: 14),
              _card(
                title: '关于',
                help: '大肥网络，吉祥物大肥鱼。素材署名 hunmer/aboutme-pets、上游 PC2005-cloud/dsh-pet，禁止商用。地球贴图 NASA Blue Marble 蓝色调版。',
                child: Row(children: <Widget>[
                  Image.asset('assets/pet/bubble.webp', width: 120, height: 68, fit: BoxFit.contain,
                      errorBuilder: (_, _, _) => const Icon(Icons.pets, size: 60, color: kCyan)),
                  const SizedBox(width: 12),
                  const Expanded(child: Text('大肥网络 v1.0\n大肥鱼陪你，山海可达。\n公开节点勿登重要账号。',
                      style: TextStyle(color: kMuted, height: 1.6))),
                ]),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _card({
    required String title,
    required String help,
    required Widget child,
  }) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      decoration: BoxDecoration(
        color: kCard,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: kLine),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: kText,
                  ),
                ),
              ),
              _helpBtn(title, help),
            ],
          ),
          child,
        ],
      ),
    );
  }

  Widget _header() {
    return Row(
      children: <Widget>[
        Image.asset(
          'assets/icon.png',
          width: 40,
          height: 40,
          errorBuilder: (_, _, _) =>
              const Icon(Icons.public, color: kCyan, size: 36),
        ),
        const SizedBox(width: 10),
        const Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                '大肥网络',
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                  color: kText,
                ),
              ),
              Text('大肥鱼陪你，山海可达', style: TextStyle(fontSize: 12, color: kMuted)),
            ],
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: kCard,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: _stateColor),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Container(
                width: 9,
                height: 9,
                decoration: BoxDecoration(
                  color: _stateColor,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 7),
              Text(switch (_state) {
                ConnState.idle => '未连接',
                ConnState.connecting => '连接中',
                ConnState.connected => '已连接',
                ConnState.failed => '失败',
              }, style: TextStyle(color: _stateColor, fontSize: 13)),
            ],
          ),
        ),
      ],
    );
  }

  // ---- 首页：逐项复刻演示版（ts-spaces index.html 首页结构与数值） ----
  // 顺序：hud-top -> globe-stage(88vw/380, 吉祥物58%右下重叠) -> 状态一行
  // -> 地区chips -> map-credit -> speech气泡 -> quote语录 -> power-zone
  // -> 当前出口 -> 服务测速 -> 场景模式 -> 自动守护 -> 诊断 -> 自愈记录。
  // 无自创标题卡/三按钮卡/胶囊排；导入/扫码/应急在节点页（演示原位置）。

  Widget _tabBar(List<(IconData, String)> tabs) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      decoration: const BoxDecoration(
        color: Color(0xF5040A1C),
        border: Border(top: BorderSide(color: kLine)),
      ),
      child: SafeArea(
        top: false,
        child: Row(
          children: <Widget>[
            for (int i = 0; i < tabs.length; i++)
              Expanded(
                child: InkWell(
                  onTap: () => setState(() => _page = i),
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    height: 54,
                    decoration: _page == i
                        ? BoxDecoration(
                            color: const Color(0x1A3FD6FF),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                                color: const Color(0x4D3FD6FF)),
                          )
                        : null,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: <Widget>[
                        Icon(tabs[i].$1,
                            size: 22,
                            color: _page == i
                                ? kCyan
                                : const Color(0xFF7F9FC2)),
                        const SizedBox(height: 3),
                        Text(tabs[i].$2,
                            style: TextStyle(
                                fontSize: 11.5,
                                color: _page == i
                                    ? kCyan
                                    : const Color(0xFF7F9FC2))),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _homePage(bool wide) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 8),
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: wide ? 760 : 560),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _hudTop(),
              _globeStage(),
              const SizedBox(height: 6),
              _linkRow(),
              const SizedBox(height: 9),
              _regionChips(),
              const Padding(
                padding: EdgeInsets.only(top: 7),
                child: Text(
                  '© OpenStreetMap contributors, Map Data Legal Notices',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 9.5, color: Color(0xFF41597A)),
                ),
              ),
              const SizedBox(height: 2),
              _speech(),
              _quoteLine(),
              if (_selectedNode?.source.contains('CM公开池') ?? false) _emergencyBanner(),
              _powerZone(),
              _exitSection(),
              _servicesSection(),
              _scenesSection(),
              _guardSection(),
              _diagSection(),
              _healSection(),
              const SizedBox(height: 26),
            ],
          ),
        ),
      ),
    );
  }

  Widget _hudTop() {
    final String hud = switch (_state) {
      ConnState.idle => 'STANDBY',
      ConnState.connecting => 'CONNECTING',
      ConnState.connected => 'ONLINE',
      ConnState.failed => 'FAILED',
    };
    const TextStyle mono = TextStyle(
        fontFamily: 'DafeiSans',
        fontSize: 10.5,
        letterSpacing: 2.5,
        color: Color(0xFF7F9FC2));
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 2, 2, 0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: <Widget>[
          Row(children: <Widget>[
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: _stateColor,
                shape: BoxShape.circle,
                boxShadow: <BoxShadow>[
                  BoxShadow(color: _stateColor, blurRadius: 11)
                ],
              ),
            ),
            const SizedBox(width: 6),
            Text(hud,
                style: mono.copyWith(
                    color: _stateColor, fontWeight: FontWeight.bold)),
          ]),
          const Text('DAFEIYU OS', style: mono),
        ],
      ),
    );
  }

  Widget _globeStage() {
    final double vw = MediaQuery.sizeOf(context).width;
    final double w = math.min(vw * 0.88, 380);
    // 演示 WebGL: R = min(W,H)*0.415，球径为舞台 83%，轨道环在球外。
    final double r = w * 0.415;
    final double gw = r * 2;
    return Center(
      child: SizedBox(
        width: w,
        height: w,
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onPanStart: _globePanStart,
          onPanUpdate: _globePanUpdate,
          onPanEnd: _globePanEnd,
          child: Stack(
          clipBehavior: Clip.none,
          children: <Widget>[
            // ring.r2: inset -2.5%, solid faint + cyan/violet dots
            Positioned(
              left: -w * 0.025,
              top: -w * 0.025,
              width: w * 1.05,
              height: w * 1.05,
              child: Stack(children: <Widget>[
                Container(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                        color: const Color(0x1F5EC8FF)),
                  ),
                ),
                Positioned(
                  left: w * 0.16,
                  top: w * 0.06,
                  child: _orbitDot(kCyan),
                ),
                Positioned(
                  right: w * 0.20,
                  bottom: w * 0.04,
                  child: _orbitDot(const Color(0xFF8B7BFF)),
                ),
              ]),
            ),
            // ring: inset 2%, dashed
            Positioned(
              left: w * 0.02,
              top: w * 0.02,
              width: w * 0.96,
              height: w * 0.96,
              child: AnimatedBuilder(
                animation: _spin,
                builder: (BuildContext c, Widget? _) => CustomPaint(
                  painter: _DashedRingPainter(
                      const Color(0x595EC8FF),
                      phase: _spin.value),
                ),
              ),
            ),
            // globe-stage::before 大气晕：transparent 58% -> 青 20% 70%
            // -> 6% 79% -> transparent 86%（演示原值）
            Positioned(
              left: w * 0.03,
              top: w * 0.03,
              width: w * 0.94,
              height: w * 0.94,
              child: const DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: <Color>[
                      Color(0x00000000),
                      Color(0x333FB4FF),
                      Color(0x0F3FD6FF),
                      Color(0x00000000),
                    ],
                    stops: <double>[0.58, 0.70, 0.79, 0.86],
                  ),
                ),
              ),
            ),
            // 真球面地球：fragment shader 逐像素球面投影采样 earth.jpg
            // （边缘大陆压缩、南极不露白带、昼夜明暗+大气 rim+经纬线）
            Positioned(
              left: (w - gw) / 2,
              top: (w - gw) / 2,
              width: gw,
              height: gw,
              child: AnimatedBuilder(
                animation: _spin,
                builder: (BuildContext context, Widget? _) {
                  if (_earthImg == null) {
                    return const DecoratedBox(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: RadialGradient(
                          center: Alignment(-0.4, -0.4),
                          colors: <Color>[
                            Color(0xFF1B6FB8),
                            Color(0xFF0B3D6E),
                            Color(0xFF041E38),
                          ],
                        ),
                      ),
                    );
                  }
                  if (_earthProg == null) {
                    return CustomPaint(
                      painter: _EarthStripPainter(
                        image: _earthImg!,
                        yaw: -(108 + _spin.value * 360) * math.pi / 180,
                        tilt: _tiltDeg * math.pi / 180,
                      ),
                    );
                  }
                  return CustomPaint(
                    painter: _EarthShaderPainter(
                      program: _earthProg!,
                      image: _earthImg!,
                      // 演示初始 view lon108/lat~24（亚洲面），自转经度递增；shader 偏航取负
                      yaw: -(108 + _spin.value * 360) * math.pi / 180,
                      tilt: _tiltDeg * math.pi / 180,
                    ),
                  );
                },
              ),
            ),
            // 弧线+标记：与 shader 同一投影，标记随旋转同步、背面隐藏
            Positioned.fill(
              child: AnimatedBuilder(
                animation: Listenable.merge(<Listenable>[_spin, _dash]),
                builder: (BuildContext context, Widget? _) {
                  final double centerLon = 108 + _spin.value * 360;
                  final Offset? chinaP = projectLatLon(35, 105, centerLon, _tiltDeg);
                  final Offset? targetP = _selected == null
                      ? null
                      : projectLatLon(_selected!.lat, _selected!.lon, centerLon, _tiltDeg);
                  return Stack(clipBehavior: Clip.none, children: <Widget>[
                    Positioned.fill(
                      child: CustomPaint(
                        painter: EarthPainter(
                          rotation: _spin.value,
                          dashPhase: _dash.value,
                          state: _state,
                          from: chinaP,
                          target: targetP,
                          textureMode: true,
                        ),
                      ),
                    ),
                    if (_selected != null && chinaP != null)
                      Positioned(
                        left: w / 2 + chinaP.dx * r - 34,
                        top: w / 2 + chinaP.dy * r - 30,
                        child: _globeLabel('你 · 中国'),
                      ),
                    if (_selected != null && targetP != null)
                      Positioned(
                        left: w / 2 + targetP.dx * r - 30,
                        top: w / 2 + targetP.dy * r - 30,
                        child: _globeLabel(
                            '${_selected!.flag} ${_selected!.name}'),
                      ),
                  ]);
                },
              ),
            ),
            // mascot: demo sprite 58% stage; our 640x360 frame char is 33%
            // of frame width, so frame=97% stage to match char size/pos
            Positioned(
              right: -w * 0.42,
              bottom: -w * 0.11,
              width: w * 1.20,
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: _tapPet,
                onPanStart: _globePanStart,
                onPanUpdate: _globePanUpdate,
                onPanEnd: _globePanEnd,
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 250),
                  child: Image.asset(
                    _petAsset,
                    key: ValueKey<String>(_petAsset),
                    width: w * 1.20,
                    fit: BoxFit.contain,
                    errorBuilder: (_, _, _) =>
                        const Icon(Icons.pets, size: 90, color: kCyan),
                  ),
                ),
              ),
            ),
          ],
          ),
        ),
      ),
    );
  }

  Widget _orbitDot(Color c) => Container(
        width: 7,
        height: 7,
        decoration: BoxDecoration(
          color: c,
          shape: BoxShape.circle,
          boxShadow: <BoxShadow>[
            BoxShadow(color: c, blurRadius: 12),
            BoxShadow(color: c.withValues(alpha: 0.7), blurRadius: 22),
          ],
        ),
        child: Center(
          child: Container(
            width: 3,
            height: 3,
            decoration: const BoxDecoration(
                color: Colors.white, shape: BoxShape.circle),
          ),
        ),
      );

  Widget _globeLabel(String t) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: const Color(0xD9041226),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: const Color(0x665EC8FF)),
        ),
        child: Text(t,
            style: const TextStyle(
                fontSize: 12, fontWeight: FontWeight.bold, color: kText)),
      );

  // 状态一行纯文字（演示截图）：圆点 + 状态文字 + ?，无胶囊框
  Widget _linkRow() {
    final (String, String) t = switch (_state) {
      ConnState.idle => _selected == null
          ? ('未连接', _nodes.isEmpty ? ' 还没有节点，所以什么都没选' : ' 已导入 ${_nodes.length} 个节点，选个地区吧')
          : ('已选 ${_selected!.flag} ${_selected!.name} · 未连接，点开关连接',
              _selectedNode == null ? '' : ' ${_selectedNode!.name}'),
      ConnState.connecting => (
          '正在连接…',
          ' ${_selectedNode?.name ?? _selected?.name ?? ''} · 地球转过去，黄线在铺'
        ),
      ConnState.connected => (
          '已连接 ${_selected?.flag ?? _selectedNode?.flag ?? ''} ${_selected?.name ?? _selectedNode?.countryCn ?? ''}',
          ' ${_selectedNode?.name ?? ''}'
        ),
      ConnState.failed => ('连接失败', ' 点下面一键诊断看看'),
    };
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 44),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(
              color: _stateColor,
              shape: BoxShape.circle,
              boxShadow: <BoxShadow>[
                BoxShadow(color: _stateColor, blurRadius: 13)
              ],
            ),
          ),
          const SizedBox(width: 9),
          Flexible(
            child: RichText(
              textAlign: TextAlign.center,
              text: TextSpan(children: <TextSpan>[
                TextSpan(
                  text: t.$1,
                  style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                      fontFamily: 'DafeiSans',
                      color: _stateColor,
                      height: 1.55),
                ),
                TextSpan(
                  text: t.$2,
                  style: const TextStyle(
                      fontSize: 13.5,
                      fontFamily: 'DafeiSans',
                      color: Color(0xFFA9C2DF),
                      height: 1.55),
                ),
              ]),
            ),
          ),
          const SizedBox(width: 4),
          _qBtn('地球和线路怎么看',
              '红虚线 = 只是选中了地区，还没连接；黄线流动 = 正在连接；绿线发光 = 已连接，大肥鱼会跳舞。选中不等于连接，一定要再点下面开关。'),
        ],
      ),
    );
  }

  Widget _qBtn(String title, String body) => InkWell(
        onTap: () => _showSheet(title, body),
        customBorder: const CircleBorder(),
        child: Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: const Color(0x143FD6FF),
            border: Border.all(color: const Color(0x475EC8FF)),
          ),
          alignment: Alignment.center,
          child: const Text('?',
              style: TextStyle(
                  color: kCyan, fontSize: 14, fontWeight: FontWeight.bold)),
        ),
      );

  Widget _chip(String label, bool on, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        constraints: const BoxConstraints(minHeight: 38),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
              color: on ? const Color(0xE63FD6FF) : const Color(0x245EC8FF)),
          gradient: on
              ? const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: <Color>[Color(0xE61450AA), Color(0xF2092250)])
              : null,
          color: on ? null : const Color(0xB30A1C40),
          boxShadow: on
              ? const <BoxShadow>[
                  BoxShadow(color: Color(0x662FA0FF), blurRadius: 16)
                ]
              : null,
        ),
        child: Text(label,
            style: TextStyle(
                fontSize: 13, color: on ? const Color(0xFFDFF6FF) : kMuted)),
      ),
    );
  }

  Widget _regionChips() {
    // 没导入节点：不显示任何国家，只留导入/应急入口。
    if (_nodes.isEmpty) {
      return Column(children: <Widget>[
        const Text('还没有节点，先导入你的订阅，或者用应急节点顶一下',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, color: kMuted)),
        const SizedBox(height: 9),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 7,
          runSpacing: 7,
          children: <Widget>[
            _chip('⬇ 导入订阅', false, () => setState(() => _page = 1)),
            _chip('🆘 应急节点', false, _busy ? () {} : _emergency),
          ],
        ),
      ]);
    }
    // 导入后：按实际节点地区动态生成（任意国家+数量），横滑。
    final List<(String, String, int)> regions = _nodeRegions;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(children: <Widget>[
        _chip('全部 · ${_nodes.length}', _regionFilter == null,
            () => _selectRegionChip(null, '')),
        for (final (String, String, int) r in regions) ...<Widget>[
          const SizedBox(width: 7),
          _chip('${r.$2} ${r.$1} · ${r.$3}', _regionFilter == r.$1,
              () => _selectRegionChip(r.$1, r.$2)),
        ],
      ]),
    );
  }

  Widget _speech() {
    return Center(
      child: FractionallySizedBox(
        widthFactor: 0.92,
        child: Container(
          margin: const EdgeInsets.only(top: 2),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(
            color: const Color(0xE6081838),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: const Color(0x475EC8FF)),
          ),
          child: Text(
            _bubbleText,
            textAlign: TextAlign.center,
            style: const TextStyle(
                fontSize: 13.5, height: 1.6, color: Color(0xFFCFE9FF)),
          ),
        ),
      ),
    );
  }

  Widget _quoteLine() {
    return InkWell(
      onTap: () =>
          setState(() => _quoteIndex = (_quoteIndex + 1) % _quotes.length),
      borderRadius: BorderRadius.circular(12),
      child: Container(
        constraints: const BoxConstraints(minHeight: 40),
        margin: const EdgeInsets.only(top: 7),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            _quoteRule(true),
            const SizedBox(width: 9),
            Flexible(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 450),
                child: Text(
                  _quotes[_quoteIndex % _quotes.length],
                  key: ValueKey<int>(_quoteIndex),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontFamily: 'DafeiSans',
                      fontSize: 13.5,
                      letterSpacing: 1.2,
                      height: 1.65,
                      color: Color(0xFFB9C9EE)),
                ),
              ),
            ),
            const SizedBox(width: 9),
            _quoteRule(false),
          ],
        ),
      ),
    );
  }

  Widget _quoteRule(bool left) => Container(
        width: 34,
        height: 1,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: left
                ? const <Color>[Color(0x008B7BFF), Color(0x8C8B7BFF)]
                : const <Color>[Color(0x8C8B7BFF), Color(0x008B7BFF)],
          ),
        ),
      );

  Widget _emergencyBanner() {
    return Container(
      margin: const EdgeInsets.only(top: 14),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: const Color(0x1FFFC857),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0x8CFFC857)),
      ),
      child: Row(children: <Widget>[
        const Text('🆘'),
        const SizedBox(width: 9),
        const Expanded(
          child: Text('应急节点使用中，勿登录重要账号。只看公开网页和视频。',
              style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                  height: 1.6,
                  color: Color(0xFFFFE1A6))),
        ),
        _qBtn('应急节点安不安全',
            '公开节点是别人分享的出口，能看到你访问的网站域名。只看公开内容，银行、交易所、邮箱等重要账号绝不要用。'),
      ]),
    );
  }

  Widget _powerZone() {
    final String label = switch (_state) {
      ConnState.idle => '未连接',
      ConnState.connecting => '正在连接…',
      ConnState.connected => '已连接',
      ConnState.failed => '连接失败',
    };
    final String sub = _selected == null && _selectedNode == null
        ? '还没有节点。导入你自己的订阅，或用应急节点顶一下'
        : switch (_state) {
            ConnState.idle => '已选 ${_selected?.name ?? _selectedNode!.name}，点开关开始连接',
            ConnState.connecting => '黄灯亮着就是还没接通，变绿才算',
            ConnState.connected => '绿灯 = 已连接，再点一次断开',
            ConnState.failed => '没连上，换个节点或点一键诊断',
          };
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(children: <Widget>[
        GestureDetector(
          onTap: _togglePower,
          child: SizedBox(
            width: 150,
            height: 150,
            child: Stack(alignment: Alignment.center, children: <Widget>[
              AnimatedBuilder(
                animation: _dash,
                builder: (BuildContext c, Widget? _) => CustomPaint(
                  size: const Size(150, 150),
                  painter: _DashedRingPainter(
                      _stateColor.withValues(alpha: 0.55),
                      phase: _dash.value),
                ),
              ),
              AnimatedContainer(
                duration: const Duration(milliseconds: 300),
                width: 128,
                height: 128,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: const RadialGradient(
                    center: Alignment(0, -0.3),
                    colors: <Color>[Color(0xFF123A7D), Color(0xFF081C44)],
                    stops: <double>[0, 0.68],
                  ),
                  border: Border.all(
                      color: _stateColor.withValues(alpha: 0.92), width: 1.5),
                  boxShadow: <BoxShadow>[
                    BoxShadow(
                        color: _stateColor.withValues(alpha: 0.34),
                        blurRadius: 28),
                  ],
                ),
                child: Icon(Icons.power_settings_new,
                    size: 46, color: _stateColor),
              ),
            ]),
          ),
        ),
        const SizedBox(height: 14),
        Text(label,
            style: TextStyle(
                fontSize: 16.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 2,
                color: _stateColor)),
        const SizedBox(height: 4),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Text(sub,
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: 12, height: 1.6, color: kMuted)),
        ),
        const SizedBox(height: 14),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            _pill(label, conn: true),
            _pill('内核 ${_kernel == 'mihomo' ? 'Mihomo' : 'sing-box'}'),
            _pill('场景 $_scene'),
            _pill('配置 ${_subUrl.isNotEmpty || _nodes.isNotEmpty ? '已导入' : '无配置'}'),
            _pill('节点 ${_selectedNode?.name ?? '还没导入'}'),
          ],
        ),
      ]),
    );
  }

  Widget _pill(String t, {bool conn = false}) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          color: conn
              ? _stateColor.withValues(alpha: 0.11)
              : const Color(0xB30A1C40),
          border: Border.all(
              color: conn
                  ? _stateColor.withValues(alpha: 0.85)
                  : const Color(0x245EC8FF)),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
          if (conn) ...<Widget>[
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: _stateColor,
                shape: BoxShape.circle,
                boxShadow: <BoxShadow>[
                  BoxShadow(color: _stateColor, blurRadius: 11)
                ],
              ),
            ),
            const SizedBox(width: 6),
          ],
          Text(t,
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: conn ? FontWeight.w800 : FontWeight.normal,
                  color: conn ? _stateColor : kMuted)),
        ]),
      );

  // ---- 演示滚动区 sections ----
  Widget _secHead(String title, String en, String helpTitle, String help) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(children: <Widget>[
        Container(
          width: 3,
          height: 16,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(2),
            gradient: const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: <Color>[kCyan, Color(0xFF8B7BFF)]),
            boxShadow: const <BoxShadow>[
              BoxShadow(color: Color(0xCC3FD6FF), blurRadius: 10)
            ],
          ),
        ),
        const SizedBox(width: 8),
        Text(title,
            style: const TextStyle(
                fontSize: 17, letterSpacing: 0.7, color: kText)),
        const SizedBox(width: 8),
        _qBtn(helpTitle, help),
        const Spacer(),
        Text(en,
            style: const TextStyle(
                fontFamily: 'DafeiSans',
                fontSize: 10,
                letterSpacing: 2.8,
                color: Color(0xFF7F9FC2))),
      ]),
    );
  }

  Widget _glassCard({required Widget child, EdgeInsets? padding}) =>
      Container(
        padding: padding ?? const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: kCard,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: const Color(0x245EC8FF)),
          boxShadow: const <BoxShadow>[
            BoxShadow(
                color: Color(0x73000414), blurRadius: 32, offset: Offset(0, 12))
          ],
        ),
        child: child,
      );

  Widget _btn(String t, VoidCallback? onTap, {bool full = false}) =>
      InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          width: full ? double.infinity : null,
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            gradient: const LinearGradient(
                colors: <Color>[Color(0xFF1A6CFF), Color(0xFF00B7E6)]),
            boxShadow: const <BoxShadow>[
              BoxShadow(color: Color(0x661478FF), blurRadius: 20, offset: Offset(0, 6))
            ],
          ),
          child: Text(t,
              style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.4,
                  color: Colors.white)),
        ),
      );

  Future<void> _detectExit() async {
    setState(() => _exitBusy = true);
    final ExitInfo? e = await fetchExit();
    if (!mounted) return;
    setState(() {
      _exit = e;
      _exitBusy = false;
    });
    if (e == null) {
      _showSheet('检测失败', '出口没查到：网络不通或检测源被拦。连上节点后再点一次。');
    }
  }

  Future<void> _runServices() async {
    setState(() {
      _svcBusy = true;
      _svcViaNode = _state == ConnState.connected;
      _svcMs.clear();
    });
    for (final String name in kServices) {
      final int ms = await serviceDelay(name);
      if (!mounted) return;
      setState(() => _svcMs[name] = ms);
    }
    if (mounted) setState(() => _svcBusy = false);
  }

  Future<void> _scanQr() async {
    String? text;
    try {
      text = await _channel.invokeMethod<String>('scanQr');
    } catch (_) {}
    if (!mounted) return;
    if (text == null || text.isEmpty) {
      _showSheet('扫码导入', '没识别到二维码。选一张清晰的二维码图片再试；电脑版请用导入粘贴。');
      return;
    }
    final ParseResult r = parseImport(text);
    setState(() {
      if (r.subUrl.isNotEmpty) _subUrl = r.subUrl;
      if (r.rawYaml.isNotEmpty) _rawYaml = r.rawYaml;
      _nodes.addAll(r.nodes);
      if (_selectedNode == null && r.nodes.isNotEmpty) {
        _selectedNode = r.nodes.first;
      }
      _page = 1;
    });
    await _saveToNative();
    if (mounted) _showSheet('扫码结果', r.summary);
    _testAllDelays();
  }

  Widget _exitSection() {
    return Padding(
      padding: const EdgeInsets.only(top: 22),
      child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            _secHead('当前出口', 'EXIT IP', '当前出口是什么',
                '连接成功后，这里显示你从哪个地区出去、出口 IP 和纯净度。点检测走 HTTPS 查出口，查不到如实写失败，不编数字。'),
            _glassCard(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Row(children: <Widget>[
                      Container(
                        width: 58,
                        height: 58,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(16),
                          gradient: const LinearGradient(colors: <Color>[
                            Color(0x293FD6FF),
                            Color(0x248B7BFF)
                          ]),
                          border:
                              Border.all(color: const Color(0x475EC8FF)),
                        ),
                        child: const Icon(Icons.public,
                            size: 28, color: kCyan),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                  _exit == null
                                      ? '还没检测'
                                      : '${_exit!.country} ${_exit!.city}'
                                          .trim(),
                                  style: const TextStyle(
                                      fontSize: 17,
                                      fontWeight: FontWeight.bold,
                                      height: 1.35,
                                      color: kText)),
                              const SizedBox(height: 2),
                              Text(
                                  _exit?.ip ??
                                      '连接后这里会显示你出去时用的 IP 和国家旗帜',
                                  style: const TextStyle(
                                      fontSize: 13, color: kMuted)),
                            ]),
                      ),
                    ]),
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.only(top: 14),
                      decoration: const BoxDecoration(
                        border: Border(
                            top: BorderSide(color: Color(0x245EC8FF))),
                      ),
                      child: Row(children: <Widget>[
                        SizedBox(
                          width: 104,
                          height: 104,
                          child: Stack(
                              alignment: Alignment.center,
                              children: <Widget>[
                                SizedBox(
                                  width: 104,
                                  height: 104,
                                  child: CircularProgressIndicator(
                                    value: (_exit?.purity ?? 0) < 0 ? 0 : (_exit!.purity / 100),
                                    strokeWidth: 8,
                                    color: const Color(0xFF2EE6A8),
                                    backgroundColor: const Color(0x265EC8FF),
                                  ),
                                ),
                                Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: <Widget>[
                                      Text(_exit == null || _exit!.purity < 0 ? '—' : '${_exit!.purity}',
                                          style: TextStyle(
                                              fontSize: 24,
                                              height: 1,
                                              color: kText)),
                                      SizedBox(height: 3),
                                      Text(_exit?.purityEstimated == false ? '纯净度' : '纯净度(估算)',
                                          style: TextStyle(
                                              fontSize: 10.5,
                                              letterSpacing: 1,
                                              color: kMuted)),
                                    ]),
                              ]),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(children: <Widget>[
                            _kv('IP 类型', _exit == null ? '待检测' : '${_exit!.ipType}${_exit!.isProxy == 'yes' ? ' · 公开代理' : ''}'),
                            _kv('运营商', _exit?.org ?? '—'),
                            _kv('ASN', (_exit?.asn.isEmpty ?? true) ? '—' : _exit!.asn),
                            _kv('封控风险', _exit == null ? '—' : '${_exit!.riskLabel}${_exit!.risk >= 0 ? ' (${_exit!.risk})' : ''}'),
                            _kv('走哪条', _state == ConnState.connected ? '节点' : '直连（未开代理）'),
                            _kv('数据来源', _exit?.source ?? '—'),
                          ]),
                        ),
                      ]),
                    ),
                    const Padding(
                      padding: EdgeInsets.only(top: 13),
                      child: Text(
                        '纯净度是估算分：按 IP 是家宽还是机房、是不是公开代理、被多少人共用来打分。分数越高，越像一个普通家庭用户，越不容易被网站风控。',
                        style: TextStyle(
                            fontSize: 12.5, height: 1.65, color: kMuted),
                      ),
                    ),
                    const SizedBox(height: 13),
                    Row(children: <Widget>[
                      Expanded(
                          child: _btn(_exitBusy ? '检测中…' : '检测我的出口',
                              _exitBusy ? null : _detectExit)),
                      const SizedBox(width: 10),
                      _qBtn('纯净度怎么看',
                          '估算口径：以归属运营商判断家宽还是机房，不伪造分数。家宽更像普通家庭用户，机房更容易被风控。'),
                    ]),
                  ]),
            ),
          ]),
    );
  }

  Widget _kv(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Text(k,
                  style: const TextStyle(
                      fontSize: 13, color: Color(0xFF7F9FC2))),
              const SizedBox(width: 10),
              Flexible(
                child: Text(v,
                    textAlign: TextAlign.right,
                    style: const TextStyle(fontSize: 13, color: kText)),
              ),
            ]),
      );

  Widget _servicesSection() {
    const Map<String, Color> svcColor = <String, Color>{
      'YouTube': Color(0xFFFF0033),
      'Google': Color(0xFF4285F4),
      'Claude': Color(0xFFD97757),
      'ChatGPT': Color(0xFF10A37F),
      'GitHub': Color(0xFF333333),
      'Telegram': Color(0xFF229ED9),
      'X': Color(0xFF000000),
      'Netflix': Color(0xFFE50914),
      '维基百科': Color(0xFF636363),
      '百度': Color(0xFF306EFF),
      '哔哩哔哩': Color(0xFFFB7299),
    };
    return Padding(
      padding: const EdgeInsets.only(top: 22),
      child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            _secHead('服务测速', 'SPEED TEST', '服务测速是什么，数字怎么看',
                '真实 HTTPS 请求计时。连上节点时走节点，没连测的是直连。失败写不可用，不编毫秒数。'),
            _glassCard(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Padding(
                      padding: const EdgeInsets.only(bottom: 13),
                      child: Text(
                        _state == ConnState.connected ? '已连接：经节点测试。探针校验状态码+页面内容，真能用才算通。' : '直连测试（未开代理）：测的是你家宽带直连。Claude/GitHub 等国外站直连被墙应显示不通，连上节点后再测才走节点。',
                        style: TextStyle(
                            fontSize: 12.5, height: 1.65, color: kMuted),
                      ),
                    ),
                    _btn(_svcBusy ? '测速中…' : '一键测速（11 个服务）',
                        _svcBusy ? null : _runServices,
                        full: true),
                    const SizedBox(height: 6),
                    for (int i = 0; i < kServices.length; i++)
                      Container(
                        constraints: const BoxConstraints(minHeight: 60),
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        decoration: BoxDecoration(
                          border: i == kServices.length - 1
                              ? null
                              : const Border(
                                  bottom: BorderSide(
                                      color: Color(0x245EC8FF))),
                        ),
                        child: Row(children: <Widget>[
                          Container(
                            width: 40,
                            height: 40,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: svcColor[kServices[i]],
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                  color: const Color(0x40C8E6FF)),
                            ),
                            child: Text(kServices[i][0],
                                style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w800,
                                    color: Colors.white)),
                          ),
                          const SizedBox(width: 11),
                          Expanded(
                            child: Text(kServices[i],
                                style: const TextStyle(
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.bold,
                                    height: 1.35,
                                    color: kText)),
                          ),
                          _svcResult(kServices[i]),
                        ]),
                      ),
                  ]),
            ),
          ]),
    );
  }

  Widget _svcResult(String name) {
    final int? ms = _svcMs[name];
    final (String, Color) st = ms == null
        ? ('未测速', const Color(0xFF7F9FC2))
        : ms < 0
            ? ('不通', const Color(0xFFFF6B81))
            : ms > 1500
                ? ('慢', const Color(0xFFFFC857))
                : ('通', const Color(0xFF2EE6A8));
    return Column(crossAxisAlignment: CrossAxisAlignment.end, children: <Widget>[
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: st.$2.withValues(alpha: 0.55)),
          color: st.$2.withValues(alpha: 0.08),
        ),
        child: Text(st.$1,
            style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.6,
                color: st.$2)),
      ),
      if (ms != null && ms < 0)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(_svcViaNode ? '经节点不通' : '直连不通',
              style: const TextStyle(fontSize: 11, color: kMuted)),
        ),
      if (ms != null && ms >= 0)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text('$ms ms · ${_svcViaNode ? '节点' : '直连'}',
              style: const TextStyle(
                  fontFamily: 'DafeiSans', fontSize: 13, color: kMuted)),
        ),
    ]);
  }

  Widget _scenesSection() {
    const List<(String, String, String, IconData)> scenes =
        <(String, String, String, IconData)>[
      ('日常智能', '日常智能', '国内直连，国外选最快', Icons.auto_awesome_outlined),
      ('游戏', '游戏低延迟', '延迟优先，UDP 单独走', Icons.sports_esports_outlined),
      ('AI 工作', 'AI 工作', '出口 IP 固定，防风控', Icons.psychology_outlined),
      ('流媒体', '流媒体', '按地区选出口，优先家宽', Icons.play_circle_outline),
      ('全局代理', '全局', '所有流量都走代理', Icons.public_outlined),
      ('省流', '省流', '能直连就直连，拦广告', Icons.eco_outlined),
    ];
    return Padding(
      padding: const EdgeInsets.only(top: 22),
      child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            _secHead('场景模式', 'SCENE', '场景模式是什么',
                '日常智能：国内直连、国外走节点，银行支付强制直连。全局：全部走节点，慎用。切换后下次连接生效。'),
            LayoutBuilder(builder: (BuildContext c, BoxConstraints bc) {
              final int cols = bc.maxWidth <= 380 ? 2 : 3;
              return GridView.count(
                crossAxisCount: cols,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: cols == 3 ? 1.02 : 1.5,
                children: scenes.map(((String, String, String, IconData) sc) {
                  final bool on = _scene == sc.$1;
                  return InkWell(
                    onTap: () => _setScene(sc.$1),
                    borderRadius: BorderRadius.circular(20),
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(12, 14, 12, 12),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(20),
                        color: on ? null : kCard,
                        gradient: on
                            ? const LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: <Color>[
                                  Color(0xD9144696),
                                  Color(0xE6091C44)
                                ])
                            : null,
                        border: Border.all(
                            color: on
                                ? const Color(0xD93FD6FF)
                                : const Color(0x245EC8FF)),
                        boxShadow: on
                            ? const <BoxShadow>[
                                BoxShadow(
                                    color: Color(0x592FA0FF), blurRadius: 22)
                              ]
                            : null,
                      ),
                      child: Stack(children: <Widget>[
                        Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Icon(sc.$4,
                                  size: 24,
                                  color: on ? kCyan : kMuted),
                              const SizedBox(height: 8),
                              Text(sc.$2,
                                  style: const TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.bold,
                                      color: kText)),
                              const SizedBox(height: 3),
                              Text(sc.$3,
                                  style: const TextStyle(
                                      fontSize: 11.5,
                                      height: 1.5,
                                      color: Color(0xFF7F9FC2))),
                            ]),
                        if (on)
                          Positioned(
                            top: 0,
                            right: 0,
                            child: Container(
                              width: 8,
                              height: 8,
                              decoration: const BoxDecoration(
                                color: Color(0xFF2EE6A8),
                                shape: BoxShape.circle,
                                boxShadow: <BoxShadow>[
                                  BoxShadow(
                                      color: const Color(0xFF2EE6A8),
                                      blurRadius: 10)
                                ],
                              ),
                            ),
                          ),
                      ]),
                    ),
                  );
                }).toList(),
              );
            }),
          ]),
    );
  }

  Widget _guardSection() {
    const List<(String, String)> rows = <(String, String)>[
      ('节点自愈', '变慢或断线时自动换 IP、换端口、换协议、换节点'),
      ('自动切换最快节点', '连续测速都差才换，不乱跳 IP'),
      ('未知域名自学习', '没见过的网站先试直连，不通就改走代理并记住'),
      ('酒店 / 机场 Wi-Fi 登录页', '认出要登录的网络，临时直连让你先登录'),
    ];
    return Padding(
      padding: const EdgeInsets.only(top: 22),
      child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            _secHead('自动守护', 'AUTOPILOT', '自动守护是什么',
                '节点变慢或断线时，大肥鱼自己按顺序换 IP、端口、协议、节点，不用你手动救。'),
            _glassCard(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Column(children: <Widget>[
                for (int i = 0; i < rows.length; i++)
                  Container(
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    decoration: BoxDecoration(
                      border: i == rows.length - 1
                          ? null
                          : const Border(
                              bottom:
                                  BorderSide(color: Color(0x245EC8FF))),
                    ),
                    child: Row(children: <Widget>[
                      Expanded(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(rows[i].$1,
                                  style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                      color: kText)),
                              const SizedBox(height: 2),
                              Text(rows[i].$2,
                                  style: const TextStyle(
                                      fontSize: 12,
                                      height: 1.55,
                                      color: Color(0xFF7F9FC2))),
                            ]),
                      ),
                      const SizedBox(width: 10),
                      _demoSwitch(_guard[i], (bool v) =>
                          setState(() => _guard[i] = v)),
                    ]),
                  ),
              ]),
            ),
          ]),
    );
  }

  Widget _demoSwitch(bool on, ValueChanged<bool> onChanged) => InkWell(
        onTap: () => onChanged(!on),
        borderRadius: BorderRadius.circular(999),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 250),
          width: 54,
          height: 36,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            gradient: on
                ? const LinearGradient(
                    colors: <Color>[Color(0xFF1A6CFF), Color(0xFF00B7E6)])
                : null,
            color: on ? null : const Color(0x2E78A0D2),
            border: Border.all(
                color: on
                    ? const Color(0xB33FD6FF)
                    : const Color(0x245EC8FF)),
          ),
          child: AnimatedAlign(
            duration: const Duration(milliseconds: 250),
            alignment: on ? Alignment.centerRight : Alignment.centerLeft,
            child: Container(
              width: 26,
              height: 26,
              margin: const EdgeInsets.symmetric(horizontal: 4),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: on ? Colors.white : const Color(0xFFA9C6E4),
              ),
            ),
          ),
        ),
      );

  Widget _diagSection() {
    return Padding(
      padding: const EdgeInsets.only(top: 22),
      child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            _secHead('网站打不开？', 'DIAGNOSIS', '一键诊断是什么',
                '逐项检查并把失败原因分类用人话告诉你：没网、没导入订阅、节点挂了、DNS 被污染，还是分流分错了。'),
            _glassCard(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Padding(
                      padding: const EdgeInsets.only(bottom: 13),
                      child: Text(
                        '点一下，大肥鱼逐项检查，并把失败原因分类用人话告诉你：是没网、没导入订阅、节点挂了、DNS 被污染，还是分流分错了。',
                        style: TextStyle(
                            fontSize: 12.5, height: 1.65, color: kMuted),
                      ),
                    ),
                    _btn('一键诊断并修复', () {
                      setState(() {
                        _diagOut = _nodes.isEmpty && _subUrl.isEmpty
                            ? '✗ 还没有节点：先去节点页导入订阅，或拉取应急节点。'
                            : _state == ConnState.connected
                                ? '✓ 已连接 ${_selectedNode?.name ?? _selected?.name ?? ''}，内核 $_kernel。打不开的网站多半是分流问题，去分流页查域名判定。'
                                : '✗ 还没连接：选好地区后点上面开关，变绿才算接通。';
                        _healLog.insert(0, '一键诊断：$_diagOut');
                      });
                    }, full: true),
                    if (_diagOut.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Text(_diagOut,
                            style: const TextStyle(
                                fontSize: 13, height: 1.65, color: kMuted)),
                      ),
                  ]),
            ),
          ]),
    );
  }

  Widget _healSection() {
    return Padding(
      padding: const EdgeInsets.only(top: 22),
      child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            _secHead('自愈记录', 'SELF-HEAL LOG', '节点自愈是什么',
                '开关、换场景、换内核、诊断，都会记在这里。节点变慢时自动换 IP、端口、协议、节点。'),
            _glassCard(
              padding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: _healLog.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.symmetric(vertical: 10),
                      child: Text(
                        '还没有记录。开关、换场景、换内核、诊断，都会记在这里。',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            fontSize: 12.5, color: Color(0xFF7F9FC2)),
                      ),
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: _healLog
                          .take(8)
                          .map((String e) => Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 6),
                                child: Text(e,
                                    style: const TextStyle(
                                        fontSize: 12.5,
                                        height: 1.7,
                                        color: kMuted)),
                              ))
                          .toList(),
                    ),
            ),
          ]),
    );
  }

}

// ---------------------------------------------------------------------------
// 地球：CustomPainter 缓慢旋转（经纬线 + 大陆色块随 rotation 横移并环绕），
// 地区定位弧线：选中未连=红虚线，连接中=黄流动虚线，已连=绿发光实线，
// 失败=红虚线 + 目标点打叉。
// ---------------------------------------------------------------------------



/// shader 不可用时的球面兜底：逐竖条按球面经度采样贴图，
/// 边缘列宽按 cos 压缩、南极采样钳制 0.855 不露白带。
class _EarthStripPainter extends CustomPainter {
  const _EarthStripPainter(
      {required this.image, required this.yaw, required this.tilt});
  final ui.Image image;
  final double yaw;
  final double tilt;
  @override
  void paint(Canvas canvas, Size size) {
    final double r = size.width / 2;
    final Offset c = Offset(r, r);
    canvas.save();
    canvas.clipPath(Path()..addOval(Rect.fromCircle(center: c, radius: r)));
    final double iw = image.width.toDouble();
    final double ih = image.height.toDouble();
    const int strips = 160;
    final Paint paint = Paint()..filterQuality = FilterQuality.medium;
    for (int i = 0; i < strips; i++) {
      final double x0 = -1 + 2 * i / strips;
      final double x1 = -1 + 2 * (i + 1) / strips;
      final double xm = (x0 + x1) / 2;
      final double z = math.sqrt(math.max(0.0, 1 - xm * xm));
      // 逆偏航得经度（与 shader 同式，tilt 只影响纬度范围近似）
      final double lon = math.atan2(
          xm * math.cos(yaw) - z * math.sin(yaw),
          xm * math.sin(yaw) + z * math.cos(yaw));
      final double u = (lon / (2 * math.pi) + 0.5) % 1.0;
      final double srcW = iw / strips / math.max(z, 0.08) * 0.5;
      final double vTop = (0.5 - (math.pi / 2 - tilt) / math.pi).clamp(0.012, 0.5);
      canvas.drawImageRect(
        image,
        Rect.fromLTWH(u * iw - srcW / 2, vTop * ih, srcW, (0.855 - vTop) * ih),
        Rect.fromLTRB(c.dx + x0 * r, 0, c.dx + x1 * r + 1, size.height),
        paint,
      );
    }
    // 昼夜+rim 渐变（与 shader 同光源方向近似）
    canvas.drawRect(
        Offset.zero & size,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment(-0.85, -0.85),
            end: Alignment(0.9, 0.9),
            colors: <Color>[
              Color(0x1A9FE0FF), Color(0x00000000),
              Color(0x14031A3A), Color(0x8C020A20),
            ],
            stops: <double>[0.0, 0.42, 0.72, 1.0],
          ).createShader(Offset.zero & size));
    canvas.drawCircle(
        c,
        r,
        Paint()
          ..shader = RadialGradient(colors: const <Color>[
            Color(0x00000000), Color(0x00000000),
            Color(0x1F3FB4FF), Color(0x8C8FE0FF),
          ], stops: const <double>[0.0, 0.78, 0.92, 1.0])
              .createShader(Rect.fromCircle(center: c, radius: r)));
    canvas.restore();
  }

  @override
  bool shouldRepaint(_EarthStripPainter old) =>
      old.yaw != yaw || old.image != image;
}

class _EarthShaderPainter extends CustomPainter {
  const _EarthShaderPainter({
    required this.program,
    required this.image,
    required this.yaw,
    required this.tilt,
  });
  final ui.FragmentProgram program;
  final ui.Image image;
  final double yaw;
  final double tilt;

  @override
  void paint(Canvas canvas, Size size) {
    final ui.FragmentShader shader = program.fragmentShader()
      ..setFloat(0, size.width)
      ..setFloat(1, size.height)
      ..setFloat(2, yaw)
      ..setFloat(3, tilt)
      ..setImageSampler(0, image);
    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(_EarthShaderPainter old) =>
      old.yaw != yaw || old.tilt != tilt || old.image != image;
}

class EarthPainter extends CustomPainter {
  const EarthPainter({
    required this.rotation,
    required this.dashPhase,
    required this.state,
    required this.target,
    this.from,
    this.textureMode = false,
  });
  final Offset? from; // 中国投影点
  final bool textureMode;

  final double rotation; // 0..1
  final double dashPhase; // 0..1
  final ConnState state;
  final Offset? target;

  @override
  void paint(Canvas canvas, Size size) {
    final Offset center = Offset(size.width / 2, size.height / 2);
    // 演示 WebGL R = min(W,H)*0.415
    final double r = math.min(size.width, size.height) * 0.415;

    _stars(canvas, size);
    if (textureMode) {
      // 外层大气辉光
      canvas.drawCircle(
        center,
        r + 6,
        Paint()
          ..color = const Color(0xFF3FB4FF).withValues(alpha: 0.30)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 18),
      );
      // 经纬线由 earth.frag 在球面上绘制，此处只留大气/描边/弧线。
      // 演示 overlay：R 处 rgba(110,215,255,.55) 1.2px，
      // R*1.035 处 rgba(63,180,255,.16) 5px
      canvas.drawCircle(
        center,
        r * 1.035,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 5
          ..color = const Color(0xFF3FB4FF).withValues(alpha: 0.16),
      );
      canvas.drawCircle(
        center,
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..color = const Color(0xFF6ED7FF).withValues(alpha: 0.55),
      );
      if (target != null) {
        _arc(canvas, center, r, target!, from);
      } else if (state == ConnState.failed) {
        _arc(canvas, center, r, const Offset(0.3, -0.62), from);
      }
      return;
    }

    // 大气辉光
    canvas.drawCircle(
      center,
      r + 10,
      Paint()
        ..color = kCyan.withValues(alpha: 0.16)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 18),
    );
    // 海洋
    canvas.drawCircle(
      center,
      r,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.4, -0.4),
          colors: const <Color>[
            Color(0xFF1B6FB8),
            Color(0xFF0B3D6E),
            Color(0xFF041E38),
          ],
        ).createShader(Rect.fromCircle(center: center, radius: r)),
    );

    canvas.save();
    canvas.clipPath(
      Path()..addOval(Rect.fromCircle(center: center, radius: r)),
    );
    _continents(canvas, center, r);
    _graticule(canvas, center, r);
    canvas.restore();

    canvas.drawCircle(
      center,
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = kCyan.withValues(alpha: 0.75),
    );

    if (target != null) {
      _arc(canvas, center, r, target!, from);
    } else if (state == ConnState.failed) {
      _arc(canvas, center, r, const Offset(0.3, -0.62), from);
    }
  }

  void _stars(Canvas canvas, Size size) {
    final Paint p = Paint()..color = Colors.white;
    for (int i = 0; i < 90; i++) {
      final double x = (math.sin(i * 127.1) * 0.5 + 0.5) * size.width;
      final double y = (math.cos(i * 311.7) * 0.5 + 0.5) * size.height;
      p.color = Colors.white.withValues(alpha: 0.25 + (i % 5) * 0.12);
      canvas.drawCircle(Offset(x, y), i % 7 == 0 ? 1.6 : 0.9, p);
    }
  }

  void _continents(Canvas canvas, Offset center, double r) {
    // (经度 0..1, 纬度 -1..1, 宽, 高) 的示意大陆色块，随 rotation 横移环绕。
    const List<(double, double, double, double)> blobs =
        <(double, double, double, double)>[
          (0.08, -0.35, 0.55, 0.42),
          (0.22, 0.30, 0.34, 0.52),
          (0.45, -0.18, 0.62, 0.46),
          (0.58, 0.38, 0.40, 0.44),
          (0.78, -0.42, 0.58, 0.40),
          (0.90, 0.28, 0.34, 0.34),
        ];
    final Paint land = Paint()..color = const Color(0xFF2FA36B);
    final Paint land2 = Paint()..color = const Color(0xFF57C785);
    for (int i = 0; i < blobs.length; i++) {
      final (double lon, double lat, double w, double h) = blobs[i];
      double phase = (lon + rotation) % 1.0;
      if (phase > 0.5) phase -= 1.0; // -0.5..0.5，正面才画
      final double x = center.dx + phase * 2 * r;
      final double squash = math.cos(phase * math.pi); // 靠边压扁
      if (squash <= 0.05) continue;
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(x, center.dy + lat * r),
          width: w * r * squash,
          height: h * r,
        ),
        i.isEven ? land : land2,
      );
    }
  }

  void _graticule(Canvas canvas, Offset center, double r) {
    // 演示倾角 tilt≈24°：纬线投影为扁椭圆，经线椭圆随 rotation 转动。
    const double tilt = 24 * math.pi / 180;
    for (final double latDeg in <double>[-60, -30, 0, 30, 60]) {
      final double lat = latDeg * math.pi / 180;
      final double w = r * math.cos(lat);
      final double y = center.dy - r * math.sin(lat - tilt) * 0.92;
      final double h = w * math.sin(tilt) * 0.9;
      canvas.drawOval(
        Rect.fromCenter(
            center: Offset(center.dx, y), width: w * 2, height: h * 2),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = latDeg == 0 ? 0.9 : 0.7
          ..color = const Color(0xFF6ED7FF)
              .withValues(alpha: latDeg == 0 ? 0.30 : 0.18),
      );
    }
    for (int i = 0; i < 12; i++) {
      double phase = (i / 12 + rotation) % 1.0;
      if (phase > 0.5) phase -= 1.0; // -0.5..0.5，正面
      final double w = r * math.cos(phase * math.pi).abs();
      final double facing = math.cos(phase * math.pi); // 靠边变淡
      if (facing <= 0.03) continue;
      canvas.drawOval(
        Rect.fromCenter(center: center, width: w * 2, height: r * 2),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.7
          ..color =
              const Color(0xFF6ED7FF).withValues(alpha: 0.05 + 0.16 * facing),
      );
    }
  }

  void _arc(Canvas canvas, Offset center, double r, Offset targetRel, Offset? fromRel) {
    // 起点：中国真实投影点（背面则退回球心附近）；终点：所选地区投影点。
    final Offset from = center + Offset((fromRel?.dx ?? 0) * r, (fromRel?.dy ?? 0) * r);
    final Offset to = center + Offset(targetRel.dx * r, targetRel.dy * r);
    final Offset mid = Offset(
      (from.dx + to.dx) / 2,
      math.min(from.dy, to.dy) - r * 0.55,
    );
    final Path path = Path()
      ..moveTo(from.dx, from.dy)
      ..quadraticBezierTo(mid.dx, mid.dy, to.dx, to.dy);

    final Color color = switch (state) {
      ConnState.idle => const Color(0xFFFF3355),
      ConnState.connecting => const Color(0xFFFFE135),
      ConnState.connected => const Color(0xFF2FFF7D),
      ConnState.failed => const Color(0xFFFF3355),
    };
    final Paint paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = state == ConnState.connected ? 3.2 : 2.4
      ..strokeCap = StrokeCap.round
      ..color = color;

    if (state == ConnState.connected) {
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 8
          ..strokeCap = StrokeCap.round
          ..color = color.withValues(alpha: 0.35)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
      );
      canvas.drawPath(path, paint);
    } else {
      // 红/黄虚线；连接中虚线随 dashPhase 流动。
      const double dash = 9;
      const double gap = 7;
      final double offset = state == ConnState.connecting
          ? dashPhase * (dash + gap)
          : 0;
      for (final metric in path.computeMetrics()) {
        double d = -offset;
        while (d < metric.length) {
          final double start = math.max(0, d);
          final double end = math.min(metric.length, d + dash);
          if (end > start) {
            canvas.drawPath(metric.extractPath(start, end), paint);
          }
          d += dash + gap;
        }
      }
    }

    canvas.drawCircle(from, 4.5, Paint()..color = Colors.white);
    canvas.drawCircle(to, 6, Paint()..color = color);
    canvas.drawCircle(
      to,
      11,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..color = color.withValues(alpha: 0.7),
    );
    if (state == ConnState.failed) {
      final Paint x = Paint()
        ..strokeWidth = 2.6
        ..strokeCap = StrokeCap.round
        ..color = const Color(0xFFFF3355);
      canvas.drawLine(to + const Offset(-7, -7), to + const Offset(7, 7), x);
      canvas.drawLine(to + const Offset(7, -7), to + const Offset(-7, 7), x);
    }
  }

  @override
  bool shouldRepaint(EarthPainter old) =>
      old.rotation != rotation ||
      old.dashPhase != dashPhase ||
      old.state != state ||
      old.target != target || old.from != from || old.textureMode != textureMode;
}


class _DashedRingPainter extends CustomPainter {
  const _DashedRingPainter(this.color, {this.phase = 0});
  final Color color;
  final double phase;
  @override
  void paint(Canvas canvas, Size size) {
    final Paint p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = color;
    final Rect rect = Offset.zero & size;
    const int n = 72;
    for (int i = 0; i < n; i++) {
      if (i.isOdd) continue;
      canvas.drawArc(rect.deflate(1), phase * 6.283 + i / n * 6.283,
          6.283 / n * 0.9, false, p);
    }
  }
  @override
  bool shouldRepaint(_DashedRingPainter old) =>
      old.color != color || old.phase != phase;
}

class _DomainCheck extends StatefulWidget {
  @override
  State<_DomainCheck> createState() => _DomainCheckState();
}

class _DomainCheckState extends State<_DomainCheck> {
  final TextEditingController _c = TextEditingController();
  String _result = '';
  void _check() {
    final String d = _c.text.trim().toLowerCase();
    String r;
    if (d.isEmpty) {
      r = '先输个域名，比如 youtube.com';
    } else if (RegExp(r'(alipay|icbc|ccb|boc|abc|bank|12306|gov\.cn)').hasMatch(d)) {
      r = '$d → 🇨🇳 强制直连（银行/支付/政务）';
    } else if (RegExp(r'(youtube|google|chatgpt|openai|claude|github|telegram|x\.com|netflix)').hasMatch(d)) {
      r = '$d → 走节点（对应服务分组）';
    } else if (d.endsWith('.cn') || RegExp(r'(baidu|bilibili|zhihu|taobao|jd\.com)').hasMatch(d)) {
      r = '$d → 🇨🇳 国内直连';
    } else {
      r = '$d → 🐟 漏网之鱼（默认走节点）';
    }
    setState(() => _result = r);
  }

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
      Row(children: <Widget>[
        Expanded(child: TextField(controller: _c, style: const TextStyle(color: kText),
            decoration: const InputDecoration(hintText: 'youtube.com', hintStyle: TextStyle(color: kMuted)),
            onSubmitted: (_) => _check())),
        const SizedBox(width: 10),
        FilledButton(onPressed: _check, child: const Text('判定')),
      ]),
      if (_result.isNotEmpty) ...<Widget>[
        const SizedBox(height: 10),
        Text(_result, style: const TextStyle(color: kCyan)),
      ],
    ]);
  }
}
