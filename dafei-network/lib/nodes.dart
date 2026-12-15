import 'dart:async';
import 'dart:convert';
import 'dart:io';

class NodeItem {
  NodeItem({
    required this.name,
    required this.server,
    required this.port,
    required this.type,
    required this.yaml,
    required this.json,
    this.source = '我的节点',
    this.countryCn = '',
    this.flag = '',
  });
  final String name;
  final String server;
  final int port;
  final String type;
  final String yaml; // Mihomo proxies 条目
  final String json; // sing-box outbound
  final String source;
  final String countryCn;
  final String flag;
  int? delayMs; // null=未测, -1=不可用
}

class ParseResult {
  ParseResult(this.nodes, this.summary, {this.subUrl = '', this.rawYaml = ''});
  final List<NodeItem> nodes;
  final String summary;
  final String subUrl;
  final String rawYaml;
}


/// 从节点名识别地区：国旗 emoji 优先，其次中英文地名关键词，认不出归「未知地区」。
/// 只按实际节点名判断，不预置任何国家。
const Map<String, String> _codeCn = <String, String>{
  'JP':'日本','US':'美国','KR':'韩国','TW':'台湾','HK':'香港','SG':'新加坡','DE':'德国',
  'GB':'英国','FR':'法国','NL':'荷兰','CA':'加拿大','AU':'澳大利亚','IN':'印度','RU':'俄罗斯',
  'TR':'土耳其','BR':'巴西','MX':'墨西哥','ES':'西班牙','IT':'意大利','CH':'瑞士','SE':'瑞典',
  'NO':'挪威','FI':'芬兰','DK':'丹麦','PL':'波兰','AT':'奥地利','BE':'比利时','IE':'爱尔兰',
  'PT':'葡萄牙','CZ':'捷克','HU':'匈牙利','RO':'罗马尼亚','BG':'保加利亚','GR':'希腊',
  'UA':'乌克兰','IL':'以色列','AE':'阿联酋','SA':'沙特阿拉伯','QA':'卡塔尔','TH':'泰国',
  'VN':'越南','MY':'马来西亚','ID':'印度尼西亚','PH':'菲律宾','KH':'柬埔寨','MM':'缅甸',
  'NP':'尼泊尔','PK':'巴基斯坦','BD':'孟加拉国','LK':'斯里兰卡','NZ':'新西兰','ZA':'南非',
  'EG':'埃及','NG':'尼日利亚','KE':'肯尼亚','AR':'阿根廷','CL':'智利','CO':'哥伦比亚',
  'PE':'秘鲁','IS':'冰岛','EE':'爱沙尼亚','LV':'拉脱维亚','LT':'立陶宛','SK':'斯洛伐克',
  'SI':'斯洛文尼亚','HR':'克罗地亚','RS':'塞尔维亚','LU':'卢森堡','MT':'马耳他','CY':'塞浦路斯',
  'MO':'澳门','MN':'蒙古','KZ':'哈萨克斯坦','UZ':'乌兹别克斯坦','GE':'格鲁吉亚','AM':'亚美尼亚',
  'AZ':'阿塞拜疆','IR':'伊朗','IQ':'伊拉克','JO':'约旦','LB':'黎巴嫩','KW':'科威特','OM':'阿曼',
  'BH':'巴林','MA':'摩洛哥','DZ':'阿尔及利亚','TN':'突尼斯','GH':'加纳','AO':'安哥拉',
  'UY':'乌拉圭','PY':'巴拉圭','BO':'玻利维亚','EC':'厄瓜多尔','VE':'委内瑞拉','GT':'危地马拉',
  'CR':'哥斯达黎加','PA':'巴拿马','DO':'多米尼加','PR':'波多黎各','JM':'牙买加','BS':'巴哈马',
};
const Map<String, String> _kwCode = <String, String>{
  '日本':'JP','东京':'JP','大阪':'JP','japan':'JP','tokyo':'JP','osaka':'JP',
  '美国':'US','洛杉矶':'US','纽约':'US','硅谷':'US','西雅图':'US','芝加哥':'US','达拉斯':'US',
  'usa':'US','america':'US','los angeles':'US','new york':'US','seattle':'US','san jose':'US',
  '韩国':'KR','首尔':'KR','korea':'KR','seoul':'KR',
  '台湾':'TW','台北':'TW','taiwan':'TW','taipei':'TW',
  '香港':'HK','hong kong':'HK','hongkong':'HK',
  '新加坡':'SG','singapore':'SG',
  '德国':'DE','法兰克福':'DE','germany':'DE','frankfurt':'DE',
  '英国':'GB','伦敦':'GB','london':'GB','united kingdom':'GB',
  '法国':'FR','巴黎':'FR','france':'FR','paris':'FR',
  '荷兰':'NL','阿姆斯特丹':'NL','netherlands':'NL','amsterdam':'NL',
  '加拿大':'CA','多伦多':'CA','canada':'CA','toronto':'CA','vancouver':'CA',
  '澳大利亚':'AU','悉尼':'AU','澳洲':'AU','australia':'AU','sydney':'AU',
  '印度':'IN','孟买':'IN','india':'IN','mumbai':'IN',
  '俄罗斯':'RU','莫斯科':'RU','russia':'RU','moscow':'RU',
  '土耳其':'TR','伊斯坦布尔':'TR','turkey':'TR','istanbul':'TR',
  '泰国':'TH','曼谷':'TH','thailand':'TH','bangkok':'TH',
  '越南':'VN','vietnam':'VN','马来西亚':'MY','吉隆坡':'MY','malaysia':'MY',
  '印度尼西亚':'ID','雅加达':'ID','indonesia':'ID','jakarta':'ID',
  '菲律宾':'PH','马尼拉':'PH','philippines':'PH','manila':'PH',
  '巴西':'BR','brazil':'BR','墨西哥':'MX','mexico':'MX','西班牙':'ES','spain':'ES',
  '意大利':'IT','italy':'IT','瑞士':'CH','switzerland':'CH','瑞典':'SE','sweden':'SE',
  '芬兰':'FI','finland':'FI','挪威':'NO','norway':'NO','波兰':'PL','poland':'PL',
  '阿联酋':'AE','迪拜':'AE','dubai':'AE','以色列':'IL','israel':'IL',
  '新西兰':'NZ','new zealand':'NZ','南非':'ZA','south africa':'ZA',
  '阿根廷':'AR','argentina':'AR','智利':'CL','chile':'CL',
};
String flagOfCode(String code) => String.fromCharCodes(
    code.codeUnits.map((int c) => 0x1F1E6 + c - 65));
(String, String) detectRegion(String name) {
  final List<int> runes = name.runes.toList();
  for (int i = 0; i + 1 < runes.length; i++) {
    if (runes[i] >= 0x1F1E6 && runes[i] <= 0x1F1FF &&
        runes[i + 1] >= 0x1F1E6 && runes[i + 1] <= 0x1F1FF) {
      final String code = String.fromCharCodes(<int>[
        runes[i] - 0x1F1E6 + 65, runes[i + 1] - 0x1F1E6 + 65]);
      return (_codeCn[code] ?? code, flagOfCode(code));
    }
  }
  final String low = name.toLowerCase();
  for (final MapEntry<String, String> e in _kwCode.entries) {
    if (low.contains(e.key)) {
      return (_codeCn[e.value] ?? e.value, flagOfCode(e.value));
    }
  }
  return ('未知地区', '🌐');
}

String _q(String v) => '"${v.replaceAll('\\', '\\\\').replaceAll('"', '\\"')}"';

NodeItem _mk(String name, String type, String server, int port, String yamlExtra,
    String jsonExtra,
    {String source = '我的节点', String countryCn = '', String flag = ''}) {
  final String sbType = type == 'ss' ? 'shadowsocks' : type;
  final (String, String) reg =
      countryCn.isEmpty ? detectRegion(name) : (countryCn, flag);
  return NodeItem(
    name: name,
    server: server,
    port: port,
    type: type,
    source: source,
    countryCn: reg.$1,
    flag: reg.$2,
    yaml:
        '  - {name: ${_q(name)}, type: $type, server: ${_q(server)}, port: $port$yamlExtra}\n',
    json:
        '{"type":"$sbType","tag":${_q(name)},"server":${_q(server)},"server_port":$port$jsonExtra}',
  );
}

/// 订阅自适应解析：订阅URL / Base64 / Clash YAML / vmess|vless|trojan|ss|socks5|http 链接
ParseResult parseImport(String input) {
  String s = input.trim();
  if (s.isEmpty) return ParseResult([], '空的，什么都没粘贴');
  if ((s.startsWith('http://') || s.startsWith('https://')) &&
      !s.contains(' ') &&
      !s.contains('\n')) {
    return ParseResult([], '订阅链接（连接时由内核拉取）', subUrl: s);
  }
  if (!s.contains('://') && s.length > 40) {
    try {
      s = utf8.decode(base64.decode(base64.normalize(s.replaceAll(RegExp(r'\s'), ''))));
    } catch (_) {}
  }
  if (s.contains('proxies:') && !s.contains('://')) {
    final int i = s.indexOf('proxies:');
    String block = s.substring(i + 8);
    final int g = block.indexOf(RegExp(r'^proxy-groups:', multiLine: true));
    if (g > 0) block = block.substring(0, g);
    final List<NodeItem> nodes = [];
    for (final RegExpMatch m
        in RegExp(r'-\s*name:\s*["\x27]?([^"\x27\n,}]+)').allMatches(block)) {
      final String name = m.group(1)!.trim();
      final (String, String) reg = detectRegion(name);
      nodes.add(NodeItem(
          name: name, server: '', port: 0, type: 'clash', yaml: '', json: '',
          countryCn: reg.$1, flag: reg.$2));
    }
    return ParseResult(nodes, 'Clash YAML · ${nodes.length} 个节点',
        rawYaml: block.trim());
  }
  final List<NodeItem> nodes = [];
  for (final String line in s.split(RegExp(r'\s+'))) {
    try {
      final NodeItem? n = _parseLink(line.trim());
      if (n != null) nodes.add(n);
    } catch (_) {}
  }
  return ParseResult(nodes, nodes.isEmpty ? '没认出来，检查一下格式' : '${nodes.length} 个节点');
}

NodeItem? _parseLink(String link) {
  if (link.startsWith('vmess://')) {
    final Map<String, dynamic> o =
        jsonDecode(utf8.decode(base64.decode(base64.normalize(link.substring(8)))));
    final String name = '${o['ps'] ?? 'vmess'}';
    final String add = '${o['add']}';
    final int port = int.parse('${o['port'] ?? 443}');
    final String net = '${o['net'] ?? 'tcp'}';
    final String host = '${o['host'] ?? ''}';
    final String path = '${o['path'] ?? '/'}';
    final bool tls = o['tls'] == 'tls';
    return _mk(name, 'vmess', add, port,
        ', uuid: ${_q('${o['id']}')}, alterId: ${o['aid'] ?? 0}, cipher: auto, udp: true, tls: $tls, network: $net, ws-opts: {path: ${_q(path)}, headers: {Host: ${_q(host)}}}',
        ',"uuid":${_q('${o['id']}')},"security":"auto"${tls ? ',"tls":{"enabled":true,"server_name":${_q(host.isEmpty ? add : host)}}' : ''}${net == 'ws' ? ',"transport":{"type":"ws","path":${_q(path)},"headers":{"Host":${_q(host)}}}' : ''}');
  }
  if (link.startsWith('vless://') || link.startsWith('trojan://')) {
    final bool vless = link.startsWith('vless://');
    final Uri u = Uri.parse(link);
    final String name = u.fragment.isEmpty
        ? (vless ? 'vless' : 'trojan')
        : Uri.decodeComponent(u.fragment);
    final Map<String, String> qs = u.queryParameters;
    final String type = qs['type'] ?? 'tcp';
    final String host = qs['host'] ?? qs['sni'] ?? u.host;
    final String path = qs['path'] ?? '/';
    final bool tls =
        qs['security'] == 'tls' || qs['security'] == 'reality' || !vless;
    final String cred = Uri.decodeComponent(u.userInfo);
    return _mk(name, vless ? 'vless' : 'trojan', u.host, u.port,
        '${vless ? ', uuid: ${_q(cred)}' : ', password: ${_q(cred)}'}, udp: true, tls: $tls, servername: ${_q(host)}, network: $type, ws-opts: {path: ${_q(path)}, headers: {Host: ${_q(host)}}}${qs.containsKey('pbk') ? ', reality-opts: {public-key: ${_q(qs['pbk']!)}, short-id: ${_q(qs['sid'] ?? '')}}' : ''}',
        '${vless ? ',"uuid":${_q(cred)}' : ',"password":${_q(cred)}'}${tls ? ',"tls":{"enabled":true,"server_name":${_q(host)}${qs.containsKey('pbk') ? ',"reality":{"enabled":true,"public_key":${_q(qs['pbk']!)},"short_id":${_q(qs['sid'] ?? '')}}' : ''}}' : ''}${type == 'ws' ? ',"transport":{"type":"ws","path":${_q(path)},"headers":{"Host":${_q(host)}}}' : ''}');
  }
  if (link.startsWith('ss://')) {
    String body = link.substring(5);
    String name = 'ss';
    final int h = body.indexOf('#');
    if (h >= 0) {
      name = Uri.decodeComponent(body.substring(h + 1));
      body = body.substring(0, h);
    }
    final int at = body.lastIndexOf('@');
    String userinfo, hostport;
    if (at >= 0) {
      userinfo = utf8.decode(base64.decode(base64.normalize(body.substring(0, at))));
      hostport = body.substring(at + 1);
    } else {
      final String dec = utf8.decode(base64.decode(base64.normalize(body)));
      final int a2 = dec.lastIndexOf('@');
      userinfo = dec.substring(0, a2);
      hostport = dec.substring(a2 + 1);
    }
    final List<String> mp = userinfo.split(':');
    final List<String> hp = hostport.split(':');
    return _mk(name, 'ss', hp[0], int.parse(hp[1]),
        ', cipher: ${_q(mp[0])}, password: ${_q(mp.sublist(1).join(':'))}, udp: true',
        ',"method":${_q(mp[0])},"password":${_q(mp.sublist(1).join(':'))}');
  }
  if (link.startsWith('socks5://') || link.startsWith('http://') || link.startsWith('https://')) {
    final Uri u = Uri.parse(link);
    final String type = link.startsWith('socks5') ? 'socks5' : 'http';
    return _mk('${u.host}:${u.port}', type, u.host, u.port, ', udp: true', '');
  }
  return null;
}

/// 真实 TCP 连通延迟（毫秒），失败返回 -1。不编数字。
Future<int> tcpDelay(String host, int port,
    {Duration timeout = const Duration(seconds: 4)}) async {
  if (host.isEmpty || port == 0) return -1;
  final Stopwatch sw = Stopwatch()..start();
  try {
    final Socket s = await Socket.connect(host, port, timeout: timeout);
    sw.stop();
    s.destroy();
    return sw.elapsedMilliseconds;
  } catch (_) {
    return -1;
  }
}

const List<String> kEmergencyMirrors = <String>[
  'https://cdn.jsdelivr.net/gh/EDT-Pages/Proxy-List@main/data/',
  'https://testingcf.jsdelivr.net/gh/EDT-Pages/Proxy-List@main/data/',
  'https://fastly.jsdelivr.net/gh/EDT-Pages/Proxy-List@main/data/',
  'https://gcore.jsdelivr.net/gh/EDT-Pages/Proxy-List@main/data/',
  'https://ghfast.top/https://raw.githubusercontent.com/EDT-Pages/Proxy-List/main/data/',
  'https://gh-proxy.com/https://raw.githubusercontent.com/EDT-Pages/Proxy-List/main/data/',
  'https://raw.githubusercontent.com/EDT-Pages/Proxy-List/main/data/',
];

/// 拉取应急公开节点（CM 公开池 socks5/http/https），镜像兜底，过滤中国节点。
/// 公开节点只供临时看公开内容，勿登重要账号。
Future<List<NodeItem>> fetchEmergency({String? countryCn}) async {
  final List<NodeItem> all = [];
  for (final String proto in <String>['socks5', 'http', 'https']) {
    List<dynamic>? data;
    for (final String base in kEmergencyMirrors) {
      try {
        final HttpClient client = HttpClient()
          ..connectionTimeout = const Duration(seconds: 10);
        final HttpClientRequest req =
            await client.getUrl(Uri.parse('$base$proto.json'));
        final HttpClientResponse resp =
            await req.close().timeout(const Duration(seconds: 15));
        if (resp.statusCode != 200) {
          client.close(force: true);
          continue;
        }
        final String body = await resp.transform(utf8.decoder).join();
        client.close(force: true);
        data = jsonDecode(body) as List<dynamic>;
        break;
      } catch (_) {
        continue;
      }
    }
    if (data == null) continue;
    for (final dynamic e in data) {
      final Map<String, dynamic> m = e as Map<String, dynamic>;
      final String cn = '${m['country_cn'] ?? ''}';
      if (cn == '中国' || m['country'] == 'CN') continue;
      if (countryCn != null && cn != countryCn) continue;
      final String ip = '${m['ip']}';
      final int port = (m['port'] as num).toInt();
      final String city = '${m['city'] ?? ''}';
      all.add(_mk('$cn $city $proto'.trim(), proto == 'https' ? 'http' : proto,
          ip, port, ', udp: true${proto == 'https' ? ', tls: true' : ''}',
          proto == 'https' ? ',"tls":{"enabled":true}' : '',
          source: 'CM公开池 EDT-Pages/Proxy-List', countryCn: cn, flag: '${m['country_emoji'] ?? ''}'));
    }
  }
  return all;
}
