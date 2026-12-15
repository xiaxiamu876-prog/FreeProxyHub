import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// 出口 IP：HTTPS 三源兜底，失败如实返回 null，不编数字。
class ExitInfo {
  ExitInfo(this.ip, this.country, this.city, this.org, this.source);
  final String ip, country, city, org, source;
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

Future<ExitInfo?> fetchExit() async {
  String? b = await _get('https://ipapi.co/json/');
  if (b != null) {
    try {
      final Map<String, dynamic> m = jsonDecode(b) as Map<String, dynamic>;
      if (m['ip'] != null) {
        return ExitInfo('${m['ip']}', '${m['country_name'] ?? ''}',
            '${m['city'] ?? ''}', '${m['org'] ?? ''}', 'ipapi.co');
      }
    } catch (_) {}
  }
  b = await _get('https://ipwho.is/');
  if (b != null) {
    try {
      final Map<String, dynamic> m = jsonDecode(b) as Map<String, dynamic>;
      if (m['success'] == true) {
        final Map<String, dynamic> conn =
            (m['connection'] as Map<String, dynamic>?) ?? {};
        return ExitInfo('${m['ip']}', '${m['country'] ?? ''}',
            '${m['city'] ?? ''}', '${conn['isp'] ?? ''}', 'ipwho.is');
      }
    } catch (_) {}
  }
  b = await _get('https://api.ipify.org?format=json');
  if (b != null) {
    try {
      final Map<String, dynamic> m = jsonDecode(b) as Map<String, dynamic>;
      if (m['ip'] != null) return ExitInfo('${m['ip']}', '', '', '', 'ipify');
    } catch (_) {}
  }
  return null;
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
