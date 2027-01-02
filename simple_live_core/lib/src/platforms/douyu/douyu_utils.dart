import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:simple_live_core/src/common/core_error.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_core/src/common/http_client.dart';
import 'package:simple_live_core/src/common/parse_cookie.dart';

class DouyuUtils {
  // params
  static String _did = '10000000000000000000000000001501';

  static final int _encCacheTTL = 5 * 60;

  static Map<String, dynamic> _encKey = {};

  // api
  // douyu-enc
  static final _apiDouyuEnc = "https://www.douyu.com/wgapi/livenc/liveweb/websec/getEncryption";

  // safe auth
  static final _apiDouyuPassport = 'https://passport.douyu.com/lapi/passport/iframe/safeAuth';

  static final douyuOrigin = 'https://www.douyu.com';

  static final douyuLoginReferer = 'https://passport.douyu.com/index/login?type=login&client_id=1';

  // douyu-live-stream
  static Map<String, String> requestHeader({String roomId = '', String cookie = '', bool isLogin = false}) {
    var referer = roomId.isEmpty ? douyuOrigin : '$douyuOrigin/$roomId';
    if (isLogin) {
      referer = douyuLoginReferer;
    }
    var res = {
      'accept': '*/*',
      'accept-encoding': 'gzip, deflate, br, zstd',
      'accept-language': 'zh-CN,zh;q=0.9,en;q=0.8,en-GB;q=0.7,en-US;q=0.6,zh-Hans;q=0.5',
      'origin': douyuOrigin,
      'referer': referer,
      "content-type": "application/x-www-form-urlencoded",
      'user-agent':
          'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/114.0.0.0 Safari/537.36 Edg/114.0.1823.43',
      'cookie': 'dy_did=$_did; acf_did=$_did',
    };
    if (cookie.isNotEmpty) {
      res['cookie'] = cookie;
    }
    return res;
  }

  static void setDyDid(String dy_did) {
    if (dy_did.isNotEmpty) {
      _did = dy_did;
    }
  }

  /// 双守卫（第二轮）：并发调用共用同一次换发，避免「启动刷新」与「播放期刷新」
  /// 并发用同一 LTP0 去 safeAuth 换发（斗鱼对并发换发不友好）。
  static Future<Map<String, dynamic>>? _refreshInFlight;
  static String _refreshInFlightKey = '';

  static Future<Map<String, dynamic>> refreshCookie({String did = '', String ltp0 = '', String cookie = ''}) {
    // **按参数键复用**：仅当在飞请求的 did/ltp0/cookie 完全一致才复用（对抗审查 P2 T2）
    final key = '$did|$ltp0|$cookie';
    final inFlight = _refreshInFlight;
    if (inFlight != null && _refreshInFlightKey == key) {
      CoreLog.i('[斗鱼诊断] refresh 进行中 → 复用同一次换发（single-flight）');
      return inFlight;
    }
    final fut = _doRefreshCookie(did: did, ltp0: ltp0, cookie: cookie);
    _refreshInFlight = fut;
    _refreshInFlightKey = key;
    return fut.whenComplete(() {
      if (identical(_refreshInFlight, fut)) {
        _refreshInFlight = null;
        _refreshInFlightKey = '';
      }
    });
  }

  static Future<Map<String, dynamic>> _doRefreshCookie({String did = '', String ltp0 = '', String cookie = ''}) async {
    setDyDid(did);
    // expired-> refresh
    bool cookieExpired = await isCookieExpired(cookie);
    // 三态：null=网络异常/无法判定（阶段4 P1-1：不可据此判失效）
    bool? validExpire = await validateCookie(cookie);
    final willRefresh = (cookieExpired || validExpire == true) && ltp0.isNotEmpty;
    // ⑤ 诊断日志（只打字段名/布尔，不含 cookie 值）
    CoreLog.i('[斗鱼诊断] refresh cookieExpired=$cookieExpired validExpire=$validExpire '
        'ltp0=${ltp0.isEmpty ? '(空)' : '(有)'} → ${willRefresh ? '换发' : '跳过'}');
    if (willRefresh) {
      final fresh = await getNewCookies(did: did, ltp0: ltp0, cookie: cookie);
      cookie = fresh.cookie;
      // LTP0 随换发轮转：set-cookie 下发新值则回填，避免下轮用旧 LTP0（阶段4 P1-2）
      if (fresh.ltp0.isNotEmpty) {
        ltp0 = fresh.ltp0;
      }
    }
    Map<String, dynamic> map = {
      'cookie': cookie,
      'dy_did': did,
      'LTP0': ltp0,
    };
    return map;
  }

  /// 返回值：cookie（换发失败为空串）+ set-cookie 轮转出的新 LTP0（无则空串）。
  static Future<({String cookie, String ltp0})> getNewCookies(
      {String did = '', String ltp0 = '', String cookie = ''}) async {
    // milliseconds not sec
    final t = DateTime.now().millisecondsSinceEpoch.toString();
    final query = <String, dynamic>{
      'client_id': '1',
      't': t,
      '_': t,
      'callback': 'axiosJsonpCallback',
    };
    // douyu 有cookie会话残留绑定did需要重启，暂时写死did
    String newLtp0 = '';
    try {
      final resp = await HttpClient.instance.getResponse(
        _apiDouyuPassport,
        queryParameters: query,
        header: requestHeader(cookie: 'dy_did=$did;LTP0=$ltp0'),
      );
      final rawSetCookie = resp.headers['set-cookie'] ?? const <String>[];
      cookie = rawSetCookie
          .map((raw) => raw.split(';').first.trim())
          .where((s) => s.contains('='))
          .join('; ');
      // LTP0 可能一次性/轮转：把 set-cookie 里的新值回填给上层（阶段4 P1-2）
      final rotatedLtp0 = pickSetCookie(rawSetCookie, 'LTP0');
      if (rotatedLtp0.isNotEmpty) {
        newLtp0 = rotatedLtp0;
      }
      // check again（三态：null=无法判定，保留新 cookie 不丢弃）
      bool? validAgain = await validateCookie(cookie);
      cookie = (validAgain == true) ? '' : cookie;
      // ⑤ 诊断日志：只打字段名与空/非空（不含 cookie 值）
      final names = cookie.isEmpty
          ? '(空)'
          : cookie.split(';').map((s) => s.split('=').first.trim()).join(',');
      CoreLog.i('[斗鱼诊断] 换发结果 新cookie字段=$names 空=${cookie.isEmpty} '
          'LTP0轮转=${newLtp0.isNotEmpty}');
    } catch (e, s) {
      CoreLog.e('Douyu refresh cookie error: ${e.toString()}', s);
      cookie = '';
    }
    return (cookie: cookie, ltp0: newLtp0);
  }

  // expired -> true
  /// 过期判定（布尔，无法判定按「已过期」处理——供内部刷新决策用）。
  static Future<bool> isCookieExpired(String cookie) async =>
      (await tryIsCookieExpired(cookie)) ?? true;

  /// 过期判定**三态**：true=已过期；false=未过期；null=无法判定（无 JWT/无 exp/解析失败）。
  /// 供 site 层收紧 isValid 用——只在**确知过期**时才判失效，避免「读不到 exp」误杀有效账号。
  static Future<bool?> tryIsCookieExpired(String cookie) async {
    final jwt = _getJwtToken(cookie);
    if (jwt == null) return null;
    try {
      var payload = decodeJwtPayload(jwt);
      var exp = payload['exp'];
      if (exp is! int) return null;
      final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      checkRes = nowSec >= exp;
    } catch (_) {
      return null;
    }
    return checkRes;
  }

  static String? _getJwtToken(String cookie) {
    if (cookie.isNotEmpty) {
      for (final pair in cookie.split(';')) {
        final p = pair.trim();
        if (p.startsWith('acf_jwt_token=')) {
          return p.substring('acf_jwt_token='.length);
        }
      }
    }
    return null;
  }

  /// 是否已失效（公开：供 site 层收紧 isValid 判定用，见方案②）。
  /// **三态**：true=确知失效；false=确知有效；null=网络异常/无法判定（不可据此翻转账号状态）。
  static Future<bool?> validateCookie(String cookie) async {
    // acf_uid
    String uid = pickCookie(cookie, 'acf_uid');
    if (uid.isEmpty) {
      return true;
    }
    // 6657 24小时轮播
    try {
      // sign（内部含取加密参数的请求）一并放进 try：异常不外抛 refreshCookie→getAccountInfo；
      // 异常本身返回 null（无法判定），不当作「已失效」（阶段4 P1-1）
      var data = await sign('6657', cookie: cookie);
      var result = await HttpClient.instance.postJson(
        "https://www.douyu.com/lapi/live/getH5PlayV1/6657",
        data: data,
        formUrlEncoded: true,
        header: requestHeader(roomId: '6657', cookie: cookie),
      );
      // ④（第二轮收窄）：斗鱼 HTTP 200 但 body 里可能是错误码——**仅鉴权类**才判过期；
      // 业务类错误（房间不存在等）不触发换发，避免 getNewCookies 失败返回 '' 误清好 cookie。
      if (result is Map) {
        final code = result['error'] ?? result['code'];
        if (_isAuthError(code)) {
          CoreLog.i('douyu cookie is expired. (auth code: $code)');
          return true;
        }
      }
      CoreLog.i('douyu cookie is not expired.');
    } catch (e) {
      // 网络/解析异常 → 无法判定（阶段4 P1-1）：既不判失效、也不触发虚假换发
      CoreLog.i('douyu cookie validate unknown (network error): $e');
      return null;
    }
    return false;
  }

  /// 鉴权类错误码（cookie 失效）。斗鱼失效返回 `error=909` / msg「cookie过期」；
  /// 集合按诊断确认前先保守取 909（见方案④「鉴权码集合待诊断确认」）。
  static bool _isAuthError(dynamic code) {
    if (code == null) return false;
    final c = code.toString();
    return c == '909' || c.contains('过期');
  }

  static bool _encKeyCheck() {
    return (_encKey["expire_at"] ?? 0) > (DateTime.now().millisecondsSinceEpoch ~/ 1000);
  }

  static Future<void> _encKeyUpdate({String cookie = ''}) async {
    if (_encKeyCheck()) {
      return;
    }
    try {
      var res = await HttpClient.instance.getJson(
        _apiDouyuEnc,
        queryParameters: {
          "did": _did,
        },
        header: requestHeader(cookie: cookie),
      );
      // cookie expired return error '909' & msg 'cookie过期'
      if(res['error'] != 0){
        return;
      }
      res['data']?["expire_at"] = DateTime.now().millisecondsSinceEpoch ~/ 1000 + _encCacheTTL;
      _encKey = res['data'];
    } catch (e, s) {
      CoreLog.e('Douyu encKey update: ${e.toString()}', s);
    }
  }

  // 用于流/登录/弹幕，暂时只需要流获取
  static Future<String> sign(String rid, {int rate = -1, String cdn = "hw-h5", String cookie = ''}) async {
    var ts = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    await _encKeyUpdate(cookie: cookie);
    String randStr = _encKey["rand_str"] ?? "";
    int encTime = _encKey["enc_time"] ?? 1;
    String salt = (_encKey['is_special'] ?? 0) == 1 ? "" : "$rid$ts";
    String key = _encKey['key'] ?? '';

    String secret = randStr;
    // 其实只有一次
    for (var i = 0; i < encTime; i++) {
      secret = md5.convert(utf8.encode("$secret$key")).toString();
    }
    String auth = md5.convert(utf8.encode("$secret$key$salt")).toString();
    var postData = Uri(
      queryParameters: {
        'enc_data': _encKey['enc_data'],
        'tt': '$ts',
        'did': _did,
        'auth': auth,
        'cdn': cdn,
        'ver': 'Douyu_new',
        'rate': '$rate',
        'hevc': '1',
        'fa': '0',
        'ive': '0',
      },
    ).query;
    return postData;
  }

  // todo: 获取real_rid 暂未发现 fake_id

  // 从set-cookie中获取字段
  static String pickSetCookie(List<String> raw, String name) {
    for (final e in raw) {
      final c = Cookie.fromSetCookieValue(e);
      if (c.name == name) {
        return c.value;
      }
    }
    return '';
  }

  // 从cookie 中获取字段
  static String pickCookie(String? cookie, String name) {
    if (cookie == null || cookie.isEmpty) return '';

    for (final part in cookie.split(';')) {
      final p = part.trim();
      if (p.isEmpty) continue;
      final i = p.indexOf('=');
      if (i <= 0) continue;
      if (p.substring(0, i).trim() == name) {
        return p.substring(i + 1).trim();
      }
    }
    return '';
  }

  /// 微信小程序直播接口（2026-10-07 逆向自斗鱼官方小程序）
  /// 免登录：token 为小程序内写死值，did 用默认设备号即可，无需 cookie 与 sign；
  /// 流地址长时效（expire=0），实测可播。
  static const String _miniApi =
      'https://wxapp.douyucdn.cn/api/nc/stream/roomPlayer';
  static const String _miniDid = '100000000000000000000000000015q1';

  static Map<String, String> miniRequestHeader() {
    return {
      'user-agent':
          'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/114.0.0.0 Safari/537.36 Edg/114.0.1823.43',
    };
  }

  /// 小程序 roomPlayer 接口，成功返回 data（含 live_url / rate_list）
  static Future<Map<String, dynamic>> miniRoomPlayer(String roomId,
      {int rate = 1}) async {
    final result = await HttpClient.instance.postJson(
      _miniApi,
      data: {
        'room_id': roomId,
        'token': 'wxapp',
        'rate': '$rate',
        'did': _miniDid,
        'big_ct': 'cpn-androidmpro',
        'is_Mix': 'false',
      },
      formUrlEncoded: true,
      header: miniRequestHeader(),
    );
    if ((result?['error'] ?? -1) != 0) {
      throw CoreError(result?['msg']?.toString() ?? '小程序接口错误');
    }
    return result?['data'] as Map<String, dynamic>;
  }

  //生成指定长度的16进制随机字符串
  static String generateRandomString(int length) {
    var random = Random.secure();
    var values = List<int>.generate(length, (i) => random.nextInt(16));
    StringBuffer stringBuffer = StringBuffer();
    for (var item in values) {
      stringBuffer.write(item.toRadixString(16));
    }
    return stringBuffer.toString();
  }
}
