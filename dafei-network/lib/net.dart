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

/// 服务测速：真实 HTTPS 请求计时。连上节点（系统代理/TUN）时走节点，
/// 没连时测的是当前直连，结果文案会说明。失败返回 -1。
const Map<String, String> kServiceUrls = <String, String>{
  'YouTube': 'https://www.youtube.com/generate_204',
  'Google': 'https://www.google.com/generate_204',
  'Claude': 'https://claude.ai/',
  'ChatGPT': 'https://chatgpt.com/',
  'GitHub': 'https://github.com/',
  'Telegram': 'https://telegram.org/',
  'X': 'https://x.com/',
  'Netflix': 'https://www.netflix.com/',
  '维基百科': 'https://zh.wikipedia.org/',
  '百度': 'https://www.baidu.com/',
  '哔哩哔哩': 'https://www.bilibili.com/',
};

Future<int> serviceDelay(String url) async {
  final Stopwatch sw = Stopwatch()..start();
  final HttpClient c = HttpClient()
    ..connectionTimeout = const Duration(seconds: 6);
  c.findProxy = HttpClient.findProxyFromEnvironment;
  try {
    final HttpClientRequest r = await c.getUrl(Uri.parse(url));
    r.headers.set('user-agent', 'Mozilla/5.0 DafeiNetwork');
    final HttpClientResponse resp =
        await r.close().timeout(const Duration(seconds: 8));
    await resp.drain<void>().timeout(const Duration(seconds: 4));
    sw.stop();
    return resp.statusCode < 500 ? sw.elapsedMilliseconds : -1;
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
