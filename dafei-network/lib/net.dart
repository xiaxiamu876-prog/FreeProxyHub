import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// 出口 IP 多源 HTTPS（免费层）：ipapi.co / ipwho.is 取归属，
/// proxycheck.io 免费层取 proxy/type/risk/asn。失败降级并标注来源，
/// 纯净度=100-risk（proxycheck 实测）或按类型估算（明确标估算），不编造。
class ExitInfo {
  ExitInfo(this.ip, this.country, this.city, this.org, this.source,
      {this.asn = '', this.ipType = '', this.risk = -1, this.purity = -1,
      this.purityEstimated = true, this.isProxy = ''});
  final String ip, country, city, org, source;
  final String asn; // AS15169
  final String ipType; // 家宽/机房/移动/商业/未知
  final int risk; // 0-100 封控风险，-1 未知
  final int purity; // 0-100 纯净度，-1 未知
  final bool purityEstimated;
  final String isProxy; // yes/no/''
  String get riskLabel => risk < 0
      ? '未知'
      : risk >= 66 ? '高（易被封控）' : risk >= 33 ? '中' : '低';
}

Future<String?> _get(String url, {Duration t = const Duration(seconds: 8)}) async {
  final HttpClient c = HttpClient()..connectionTimeout = t;
  c.findProxy = HttpClient.findProxyFromEnvironment;
  try {
    final HttpClientRequest r = await c.getUrl(Uri.parse(url));
    r.headers.set('user-agent', 'DafeiNetwork/1.0');
    final HttpClientResponse resp = await r.close().timeout(t);
    if (resp.statusCode != 200) return null;
    return await resp.transform(utf8.decoder).join().timeout(t);
  } catch (_) {
    return null;
  } finally {
    c.close(force: true);
  }
}

String _classifyType(String type, String org) {
  final String s = '$type $org'.toLowerCase();
  if (s.contains('residential') || s.contains('家宽')) return '家宽';
  if (RegExp(r'mobile|cellular|wireless|移动|电信|联通').hasMatch(s) &&
      !s.contains('hosting')) { return '移动/宽带'; }
  if (RegExp(r'hosting|datacenter|data center|cloud|server|机房|云').hasMatch(s)) {
    return '机房';
  }
  if (s.contains('business')) return '商业/机房';
  if (s.contains('vpn') || s.contains('proxy')) return '代理/VPN';
  return type.isEmpty ? '未知' : type;
}

Future<ExitInfo?> fetchExit() async {
  String ip = '', country = '', city = '', org = '', asn = '';
  final List<String> sources = <String>[];
  String? b = await _get('https://ipapi.co/json/');
  if (b != null) {
    try {
      final Map<String, dynamic> m = jsonDecode(b) as Map<String, dynamic>;
      if (m['ip'] != null) {
        ip = '${m['ip']}'; country = '${m['country_name'] ?? ''}';
        city = '${m['city'] ?? ''}'; org = '${m['org'] ?? ''}';
        asn = '${m['asn'] ?? ''}'; sources.add('ipapi.co');
      }
    } catch (_) {}
  }
  if (ip.isEmpty) {
    b = await _get('https://ipwho.is/');
    if (b != null) {
      try {
        final Map<String, dynamic> m = jsonDecode(b) as Map<String, dynamic>;
        if (m['success'] == true) {
          final Map<String, dynamic> conn =
              (m['connection'] as Map<String, dynamic>?) ?? {};
          ip = '${m['ip']}'; country = '${m['country'] ?? ''}';
          city = '${m['city'] ?? ''}'; org = '${conn['isp'] ?? conn['org'] ?? ''}';
          asn = conn['asn'] != null ? 'AS${conn['asn']}' : '';
          sources.add('ipwho.is');
        }
      } catch (_) {}
    }
  }
  if (ip.isEmpty) {
    b = await _get('https://api.ipify.org?format=json');
    if (b != null) {
      try {
        final Map<String, dynamic> m = jsonDecode(b) as Map<String, dynamic>;
        if (m['ip'] != null) { ip = '${m['ip']}'; sources.add('ipify'); }
      } catch (_) {}
    }
  }
  if (ip.isEmpty) return null;
  // proxycheck 免费层：proxy/type/risk/asn（无 key 有日限额，失败降级）
  String type = '', isProxy = '';
  int risk = -1;
  b = await _get('https://proxycheck.io/v2/$ip?vpn=1&asn=1&risk=1');
  if (b != null) {
    try {
      final Map<String, dynamic> m = jsonDecode(b) as Map<String, dynamic>;
      final Map<String, dynamic>? d = m[ip] as Map<String, dynamic>?;
      if (m['status'] == 'ok' && d != null) {
        type = '${d['type'] ?? ''}'; isProxy = '${d['proxy'] ?? ''}';
        risk = (d['risk'] as num?)?.toInt() ?? -1;
        if (asn.isEmpty) asn = '${d['asn'] ?? ''}';
        if (org.isEmpty) org = '${d['provider'] ?? ''}';
        if (country.isEmpty) country = '${d['country'] ?? ''}';
        if (city.isEmpty) city = '${d['city'] ?? ''}';
        sources.add('proxycheck.io');
      }
    } catch (_) {}
  }
  final String ipType = _classifyType(type, org);
  final bool estimated = risk < 0;
  final int purity = risk >= 0
      ? (100 - risk).clamp(0, 100)
      : switch (ipType) {
          '家宽' => 85, '移动/宽带' => 75, '商业/机房' => 45,
          '机房' => 35, '代理/VPN' => 20, _ => -1,
        };
  if (risk < 0 && purity >= 0) risk = 100 - purity;
  return ExitInfo(ip, country, city, org, sources.join('+'),
      asn: asn, ipType: ipType, risk: risk, purity: purity,
      purityEstimated: estimated, isProxy: isProxy);
}

/// 服务测速探针：状态码 + 响应内容特征双校验，真能用才算通。
/// 只测到有响应（CDN 边缘/重定向/拦截页）不算通——国内直连 Claude
/// 这类被墙服务必须显示不通。失败返回 -1。
class ServiceProbe {
  const ServiceProbe(this.url, this.status, this.contains);
  final String url;
  final int status; // 期望状态码（200 或 204）
  final List<String> contains; // 正文须含其一（小写比对），204 为空
}
const Map<String, ServiceProbe> kServiceProbes = <String, ServiceProbe>{
  'YouTube': ServiceProbe('https://www.youtube.com/generate_204', 204, []),
  'Google': ServiceProbe('https://www.google.com/generate_204', 204, []),
  'Claude': ServiceProbe('https://claude.ai/login', 200, ['claude']),
  'ChatGPT': ServiceProbe('https://chatgpt.com/', 200, ['chatgpt']),
  'GitHub': ServiceProbe('https://github.com/', 200, ['githubassets', 'sign in to github']),
  'Telegram': ServiceProbe('https://telegram.org/', 200, ['telegram']),
  'X': ServiceProbe('https://x.com/', 200, ['x.com', 'twitter']),
  'Netflix': ServiceProbe('https://www.netflix.com/', 200, ['netflix']),
  '维基百科': ServiceProbe('https://zh.wikipedia.org/wiki/Wikipedia', 200, ['维基', 'wikipedia']),
  '百度': ServiceProbe('https://www.baidu.com/', 200, ['百度', 'baidu']),
  '哔哩哔哩': ServiceProbe('https://www.bilibili.com/', 200, ['哔哩哔哩', 'bilibili']),
};
const List<String> _kBlockPhrases = <String>[
  'not available in your country', 'unsupported_country', 'unsupported country',
  'access denied', 'attention required', 'just a moment', 'enable javascript and cookies',
];

Future<int> serviceDelay(String name) async {
  final ServiceProbe? probe = kServiceProbes[name];
  if (probe == null) return -1;
  final Stopwatch sw = Stopwatch()..start();
  final HttpClient c = HttpClient()
    ..connectionTimeout = const Duration(seconds: 6);
  c.findProxy = HttpClient.findProxyFromEnvironment;
  try {
    final HttpClientRequest r = await c.getUrl(Uri.parse(probe.url));
    r.headers.set('user-agent',
        'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/120 Mobile Safari/537.36');
    r.headers.set('accept-language', 'zh-CN,zh;q=0.9,en;q=0.8');
    final HttpClientResponse resp =
        await r.close().timeout(const Duration(seconds: 8));
    if (resp.statusCode != probe.status) {
      await resp.drain<void>().timeout(const Duration(seconds: 2));
      return -1;
    }
    if (probe.contains.isEmpty) { // 204 探针：状态对即通
      await resp.drain<void>().timeout(const Duration(seconds: 2));
      sw.stop();
      return sw.elapsedMilliseconds;
    }
    // 读正文前 128KB 校验内容特征
    final StringBuffer buf = StringBuffer();
    await for (final List<int> chunk in resp.timeout(const Duration(seconds: 6))) {
      buf.write(utf8.decode(chunk, allowMalformed: true));
      if (buf.length > 131072) break;
    }
    final String body = buf.toString().toLowerCase();
    if (body.length < 200) return -1; // 空壳/边缘响应不算通
    if (_kBlockPhrases.any(body.contains)) return -1; // 地区封锁/拦截页
    if (!probe.contains.any((String s) => body.contains(s.toLowerCase()))) {
      return -1;
    }
    sw.stop();
    return sw.elapsedMilliseconds;
  } catch (_) {
    return -1;
  } finally {
    c.close(force: true);
  }
}

/// 电脑版内核：进程管理 + Windows 系统代理（注册表）。
/// 内核 exe 放在程序旁 cores/ 或同目录：mihomo.exe / sing-box.exe。
class WindowsKernel {
  Process? _proc;
  String _savedProxy = '';
  bool get running => _proc != null;

  String _exeDir() => File(Platform.resolvedExecutable).parent.path;

  String? findCore(String kernel) {
    final String name = kernel == 'singbox' ? 'sing-box.exe' : 'mihomo.exe';
    for (final String p in <String>[
      '${_exeDir()}\\cores\\$name',
      '${_exeDir()}\\$name',
    ]) {
      if (File(p).existsSync()) return p;
    }
    return null;
  }

  Future<bool> start(String kernel, String configText) async {
    if (!Platform.isWindows) return false;
    final String? core = findCore(kernel);
    if (core == null) return false;
    final Directory dir = Directory('${_exeDir()}\\data')..createSync(recursive: true);
    final File cfg = File(
        '${dir.path}\\${kernel == 'singbox' ? 'sing-box.json' : 'clash.yaml'}');
    await cfg.writeAsString(configText);
    await stop();
    try {
      _proc = await Process.start(
        core,
        kernel == 'singbox'
            ? <String>['run', '-c', cfg.path]
            : <String>['-d', dir.path, '-f', cfg.path],
        workingDirectory: dir.path,
      );
      _proc!.exitCode.then((_) => _proc = null);
    } catch (_) {
      _proc = null;
      return false;
    }
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    if (_proc == null) return false;
    await _setSystemProxy(true);
    return true;
  }

  Future<void> stop() async {
    if (_proc != null) {
      await _setSystemProxy(false);
      _proc!.kill();
      _proc = null;
    }
  }

  Future<void> _setSystemProxy(bool on) async {
    if (!Platform.isWindows) return;
    const String key =
        r'HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings';
    try {
      if (on) {
        final ProcessResult q = await Process.run(
            'reg', <String>['query', key, '/v', 'ProxyServer']);
        final RegExpMatch? m =
            RegExp(r'ProxyServer\s+REG_SZ\s+(.+)').firstMatch('${q.stdout}');
        _savedProxy = m?.group(1)?.trim() ?? '';
        await Process.run('reg', <String>[
          'add', key, '/v', 'ProxyServer', '/t', 'REG_SZ',
          '/d', '127.0.0.1:7890', '/f'
        ]);
        await Process.run('reg', <String>[
          'add', key, '/v', 'ProxyEnable', '/t', 'REG_DWORD', '/d', '1', '/f'
        ]);
      } else {
        if (_savedProxy.isNotEmpty) {
          await Process.run('reg', <String>[
            'add', key, '/v', 'ProxyServer', '/t', 'REG_SZ',
            '/d', _savedProxy, '/f'
          ]);
        }
        await Process.run('reg', <String>[
          'add', key, '/v', 'ProxyEnable', '/t', 'REG_DWORD', '/d', '0', '/f'
        ]);
      }
    } catch (_) {}
  }
}
