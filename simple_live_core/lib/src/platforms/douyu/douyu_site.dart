import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:html_unescape/html_unescape.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_core/src/common/convert_helper.dart';
import 'package:simple_live_core/src/common/http_client.dart';
import 'package:simple_live_core/src/platforms/douyu/douyu_utils.dart';


/// 斗鱼接口部分文本（如房间名）会带 HTML 实体（`&nbsp;` 等）；统一解码后再展示。
final HtmlUnescape _douyuHtmlUnescape = HtmlUnescape();
String _decodeDouyuText(String value) => _douyuHtmlUnescape.convert(value);

class DouyuSite implements LiveSite {
  @override
  String id = "douyu";

  @override
  String name = "斗鱼直播";

  @override
  void Function(String credential)? onCredentialRefreshed;

  String _cookie = '';

  String _dy_did = '';

  String _ltp0 = '';

  @override
  LiveDanmaku getDanmaku() => DouyuDanmaku();

  @override
  Future<List<LiveCategory>> getCategories() async {
    List<LiveCategory> categories = [];
    var result = await HttpClient.instance.getJson("https://m.douyu.com/api/cate/list");
    var subCateList = result["data"]["cate2Info"] as List;
    for (var item in result["data"]["cate1Info"]) {
      var cate1Id = item["cate1Id"];
      var cate1Name = item["cate1Name"];
      List<LiveSubCategory> subCategories = [];
      subCateList.where((x) => x["cate1Id"] == cate1Id).forEach((element) {
        subCategories.add(LiveSubCategory(
          pic: element["icon"],
          id: element["cate2Id"].toString(),
          parentId: cate1Id.toString(),
          name: element["cate2Name"].toString(),
        ));
      });
      categories.add(
        LiveCategory(
          id: cate1Id.toString(),
          name: cate1Name.toString(),
          children: subCategories,
        ),
      );
    }
    // 根据ID排序
    categories.sort((a, b) => int.parse(a.id).compareTo(int.parse(b.id)));

    return categories;
  }

  /// 是否在列表中显示「未开播·轮播录像」房间（列表项 rst==3）。
  /// 默认 false = 隐藏（Howe 2026-12-28 定）；由 App / TV 端设置项在启动与切换时写入。
  /// 依据：rst==3 与详情接口 videoLoop==1 基本一一对应（2026-12-28 抽样 120 条，119 条吻合）；
  /// 存在约 1% 误判（真直播房被标 rst==3），故必须有开关可关掉过滤；缺失/异常时按真直播处理（不误杀）。
  static bool showReplayRooms = false;

  /// 列表项是否真在直播：type==1 且（开关打开 或 不是轮播录像房）。
  static bool _isLiveListItem(Map item) {
    final isReplay = item["rst"]?.toString() == "3";
    return item["type"] == 1 && (showReplayRooms || !isReplay);
  }

  @override
  Future<LiveCategoryResult> getCategoryRooms(LiveSubCategory category, {int page = 1}) async {
    var result = await HttpClient.instance.getJson(
      "https://www.douyu.com/gapi/rkc/directory/mixList/2_${category.id}/$page",
      queryParameters: {},
    );

    var items = <LiveRoomItem>[];
    for (var item in result['data']['rl']) {
      if (!_isLiveListItem(item)) {
        continue;
      }
      var roomItem = LiveRoomItem(
        cover: item['rs16'].toString(),
        online: item['ol'],
        roomId: item['rid'].toString(),
        title: _decodeDouyuText(item['rn'].toString()),
        userName: item['nn'].toString(),
      );
      items.add(roomItem);
    }
    var hasMore = page < result['data']['pgcnt'];
    return LiveCategoryResult(hasMore: hasMore, items: items);
  }

  @override
  Future<List<LivePlayQuality>> getPlayQualities(
      {required LiveRoomDetail detail}) async {
    // 优先网页接口：免登录即可拿到全部档位（原画/蓝光/超清/高清）。
    // 微信小程序接口（roomPlayer）服务端只发 720p 且忽略 rate，故仅作兜底。
    var qualities = await _fetchWebQualities(detail.roomId);
    if (qualities.isNotEmpty) {
      return qualities;
    }

    // ③ 网页接口为空且持有 LTP0 时，即时换发 cookie 并重试一次网页接口
    if (_ltp0.isNotEmpty) {
      try {
        var newCred = await DouyuUtils.refreshCookie(
            did: _dy_did, ltp0: _ltp0, cookie: _cookie);
        var newCookie = newCred['cookie']?.toString() ?? '';
        if (newCookie.isNotEmpty && newCookie != _cookie) {
          setSiteAttrs(jsonEncode(newCred));
          qualities = await _fetchWebQualities(detail.roomId);
          if (qualities.isNotEmpty) {
            onCredentialRefreshed?.call(jsonEncode(newCred));
            return qualities;
          }
        }
      } catch (e, s) {
        // 即时刷新本身失败：不阻断兜底（继续走微信小程序接口）
        CoreLog.e('douyu 即时刷新/重试失败：$e', s);
      }
    }

    // 兜底：微信小程序接口（免登录、无需 cookie、流地址长时效，但仅 720p）
    try {
      final miniData = await DouyuUtils.miniRoomPlayer(detail.roomId);
      final rateList = miniData['rate_list'] as List? ?? const [];
      final fallbackQualities = <LivePlayQuality>[];
      for (final item in rateList) {
        fallbackQualities.add(LivePlayQuality(
          quality: item['name'].toString(),
          data: DouyuMiniPlayData(int.tryParse(item['rate'].toString()) ?? 0),
        ));
      }
      return fallbackQualities;
    } catch (e) {
      // 兜底也失败：归一化为可读错误，避免原始类型异常冒泡
      throw Exception("获取斗鱼清晰度失败（网页/小程序接口均不可用）: $e");
    }
  }

  /// 网页接口取清晰度；失败或空列表时返回空，调用方负责兜底/重试。
  Future<List<LivePlayQuality>> _fetchWebQualities(String roomId) async {
    try {
      var data = await DouyuUtils.sign(roomId, cookie: _cookie);
      var result = await HttpClient.instance.postJson(
        "https://www.douyu.com/lapi/live/getH5PlayV1/$roomId",
        data: data,
        formUrlEncoded: true,
        header: DouyuUtils.requestHeader(roomId: roomId, cookie: _cookie),
      );

      var cdns = <String>[];
      for (var item in result["data"]["cdnsWithName"]) {
        cdns.add(item["cdn"].toString());
      }

      // 如果cdn以scdn开头，将其放到最后
      cdns.sort((a, b) {
        if (a.startsWith("scdn") && !b.startsWith("scdn")) {
          return 1;
        } else if (!a.startsWith("scdn") && b.startsWith("scdn")) {
          return -1;
        }
        return 0;
      });

      List<LivePlayQuality> qualities = [];
      for (var item in result["data"]["multirates"]) {
        qualities.add(LivePlayQuality(
          quality: item["name"].toString(),
          data: DouyuPlayData(item["rate"], cdns),
        ));
      }
      return qualities;
    } catch (_) {
      // 网页接口失败（签名/风控/网络），返回空由上层处理兜底/重试
      return <LivePlayQuality>[];
    }
  }

  @override
  Future<LivePlayUrl> getPlayUrls(
      {required LiveRoomDetail detail,
      required LivePlayQuality quality}) async {
    // 小程序接口路径：直接按所选码率请求，返回单条长时效 FLV 地址
    final q = quality.data;
    if (q is DouyuMiniPlayData) {
      try {
        final miniData =
            await DouyuUtils.miniRoomPlayer(detail.roomId, rate: q.rate);
        final url = miniData['live_url']?.toString() ?? '';
        return LivePlayUrl(urls: url.isEmpty ? const [] : [url]);
      } catch (e) {
        throw Exception("获取斗鱼播放地址失败（小程序接口异常）: $e");
      }
    }
    var data = quality.data as DouyuPlayData;

    List<String> urls = [];
    for (var item in data.cdns) {
      var url = await getPlayUrl(detail.roomId, data.rate, item);
      if (url.isNotEmpty) {
        // if expire=300 and cdn is ws then add &expire=0
        // user must be live in oversea
        // cookie is better, cookie needs refreshed every 7 days
        if (url.contains('expire=300') && url.contains('fcdn=ws')) {
          url = '$url&expire=0';
        }
        urls.add(url);
      }
    }
    return LivePlayUrl(urls: urls);
  }

  Future<String> getPlayUrl(String roomId, int rate, String cdn) async {
    var sign = await DouyuUtils.sign(roomId, rate: rate, cdn: cdn, cookie: _cookie);
    var result = await HttpClient.instance.postJson(
      "https://www.douyu.com/lapi/live/getH5PlayV1/$roomId",
      data: sign,
      formUrlEncoded: true,
      header: DouyuUtils.requestHeader(roomId: roomId, cookie: _cookie),
    );

    return "${result["data"]["rtmp_url"]}/${HtmlUnescape().convert(result["data"]["rtmp_live"].toString())}";
  }

  @override
  Future<LiveCategoryResult> getRecommendRooms({int page = 1}) async {
    var result = await HttpClient.instance.getJson(
      "https://www.douyu.com/japi/weblist/apinc/allpage/6/$page",
      queryParameters: {},
    );

    var items = <LiveRoomItem>[];
    for (var item in result['data']['rl']) {
      if (!_isLiveListItem(item)) {
        continue;
      }
      var roomItem = LiveRoomItem(
        cover: item['rs16'].toString(),
        online: item['ol'],
        roomId: item['rid'].toString(),
        title: _decodeDouyuText(item['rn'].toString()),
        userName: item['nn'].toString(),
      );
      items.add(roomItem);
    }
    var hasMore = page < result['data']['pgcnt'];
    return LiveCategoryResult(hasMore: hasMore, items: items);
  }

  @override
  Future<LiveRoomDetail> getRoomDetail(
      {required String roomId, bool includeDanmaku = true}) async {
    Map roomInfo = await _getRoomInfo(roomId);

    return LiveRoomDetail(
      cover: roomInfo["room_pic"].toString(),
      online: int.tryParse(roomInfo["room_biz_all"]["hot"].toString()) ?? 0,
      roomId: roomInfo["room_id"].toString(),
      title: _decodeDouyuText(roomInfo["room_name"].toString()),
      userName: roomInfo["owner_name"].toString(),
      userAvatar: roomInfo["owner_avatar"].toString(),
      introduction: roomInfo["show_details"].toString(),
      notice: "",
      status: roomInfo["show_status"] == 1 && roomInfo["videoLoop"] != 1 && !roomInfo["room_name"].startsWith("【回放】"),
      danmakuData: roomInfo["room_id"].toString(),
      data: "",
      url: "https://www.douyu.com/$roomId",
      isRecord: roomInfo["videoLoop"] == 1,
      startTime: parseStartTime(roomInfo["show_time"]),
    );
  }

  @override
  Future<LiveSearchRoomResult> searchRooms(String keyword, {int page = 1}) async {
    var did = DouyuUtils.generateRandomString(32);
    var result = await HttpClient.instance.getJson(
      "https://www.douyu.com/japi/search/api/searchShow",
      queryParameters: {
        "kw": keyword,
        "page": page,
        "pageSize": 20,
      },
      header: {
        'User-Agent':
            'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/114.0.0.0 Safari/537.36 Edg/114.0.1823.51',
        'referer': 'https://www.douyu.com/search/',
        'Cookie': 'dy_did=$did;acf_did=$did'
      },
    );
    if (result['error'] != 0) {
      throw Exception(result['msg']);
    }
    var items = <LiveRoomItem>[];
    for (var item in result["data"]["relateShow"]) {
      var roomItem = LiveRoomItem(
        roomId: item["rid"].toString(),
        title: _decodeDouyuText(item["roomName"].toString()),
        cover: item["roomSrc"].toString(),
        userName: item["nickName"].toString(),
        online: parseHotNum(item["hot"].toString()),
      );
      items.add(roomItem);
    }
    var hasMore = result["data"]["relateShow"].isNotEmpty;
    return LiveSearchRoomResult(hasMore: hasMore, items: items);
  }

  Future<Map> _getRoomInfo(String roomId) async {
    var result =
        await HttpClient.instance.getJson("https://www.douyu.com/betard/$roomId", queryParameters: {}, header: {
      'referer': 'https://www.douyu.com/$roomId',
      'user-agent':
          'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/114.0.0.0 Safari/537.36 Edg/114.0.1823.43',
    });
    Map roomInfo;
    if (result is String) {
      roomInfo = json.decode(result)["room"];
    } else {
      roomInfo = result["room"];
    }
    return roomInfo;
  }



  @override
  Future<LiveSearchAnchorResult> searchAnchors(String keyword, {int page = 1}) async {
    var did = DouyuUtils.generateRandomString(32);
    var result = await HttpClient.instance.getJson(
      "https://www.douyu.com/japi/search/api/searchUser",
      queryParameters: {
        "kw": keyword,
        "page": page,
        "pageSize": 20,
        "filterType": 1,
      },
      header: {
        'User-Agent':
            'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/114.0.0.0 Safari/537.36 Edg/114.0.1823.51',
        'referer': 'https://www.douyu.com/search/',
        'Cookie': 'dy_did=$did;acf_did=$did'
      },
    );

    var items = <LiveAnchorItem>[];
    for (var item in result["data"]["relateUser"]) {
      var liveStatus = (int.tryParse(item["anchorInfo"]["isLive"].toString()) ?? 0) == 1;
      var roomType = (int.tryParse(item["anchorInfo"]["roomType"].toString()) ?? 0);
      var roomItem = LiveAnchorItem(
        roomId: item["anchorInfo"]["rid"].toString(),
        avatar: item["anchorInfo"]["avatar"].toString(),
        userName: item["anchorInfo"]["nickName"].toString(),
        liveStatus: liveStatus && roomType == 0,
      );
      items.add(roomItem);
    }
    var hasMore = result["data"]["relateUser"].isNotEmpty;
    return LiveSearchAnchorResult(hasMore: hasMore, items: items);
  }

  @override
  Future<bool> getLiveStatus({required String roomId}) async {
    var roomInfo = await _getRoomInfo(roomId);
    return roomInfo["show_status"] == 1 && roomInfo["videoLoop"] != 1 && !roomInfo["room_name"].startsWith("【回放】");
  }

  int parseHotNum(String hn) {
    try {
      var num = double.parse(hn.replaceAll("万", ""));
      if (hn.contains("万")) {
        num *= 10000;
      }
      return num.round();
    } catch (_) {
      return -999;
    }
  }

  @override
  Future<List<LiveSuperChatMessage>> getSuperChatMessage({required String roomId}) {
    //尚不支持
    return Future.value([]);
  }

  @override
  Future<void> setSiteAttrs(String data) async {
    final Map<String, dynamic> map;
    try {
      map = jsonDecode(data) as Map<String, dynamic>;
    } catch (e) {
      return;
    }
    if (map.containsKey('cookie') && map['cookie'] is! String) {
      CoreLog.w('DouyuSite.setSiteAttrs: cookie 字段类型异常（${map['cookie'].runtimeType}），已忽略');
    }
    if (map['cookie'] is String) {
      _cookie = map['cookie'] as String;
    }
    if (map.containsKey('dy_did') && map['dy_did'] is! String) {
      CoreLog.w('DouyuSite.setSiteAttrs: dy_did 字段类型异常（${map['dy_did'].runtimeType}），已忽略');
    }
    if (map['dy_did'] is String) {
      _dy_did = map['dy_did'] as String;
      DouyuUtils.setDyDid(_dy_did);
    }
    if (map.containsKey('LTP0') && map['LTP0'] is! String) {
      CoreLog.w('DouyuSite.setSiteAttrs: LTP0 字段类型异常（${map['LTP0'].runtimeType}），已忽略');
    }
    if (map['LTP0'] is String) {
      _ltp0 = map['LTP0'] as String;
    }
  }

  @override
  Future<AccountInfo> getAccountInfo({required String credential}) async {
    AccountInfo info = AccountInfo();
    final Map<String, dynamic> map;
    try {
      map = jsonDecode(credential) as Map<String, dynamic>;
    } catch (e) {
      return info;
    }
    // 先验证 再设置（上游 86a3470c：避免把未验证的 credential 直接写回）
    String dy_did = map['dy_did'] is String ? map['dy_did'] as String : '';
    String ltp0 = map['LTP0'] is String ? map['LTP0'] as String : '';
    String cookie = map['cookie'] is String ? map['cookie'] as String : '';

    Map<String, dynamic> newCredential =
        await DouyuUtils.refreshCookie(did: dy_did, ltp0: ltp0, cookie: cookie);
    var newCookie = newCredential['cookie']?.toString() ?? '';
    // 换发失败（空 cookie）时不抹掉内存态：沿用原 cookie（仅把 isValid 判失效），
    // 避免连带丢掉 LTP0/dy_did 等字段（对抗审查 P2 T3）。
    final applied = (newCookie.isEmpty && cookie.isNotEmpty)
        ? (Map<String, dynamic>.from(newCredential)..['cookie'] = cookie)
        : newCredential;
    setSiteAttrs(jsonEncode(applied));
    // 阶段4 P1-1：以实际生效的 credential 为准——换发失败时保留原 cookie，
    // 不得因「换发返回空」把有效账号判成失效。
    newCookie = applied['cookie']?.toString() ?? newCookie;
    // ② 收紧 isValid：非空 + 含 acf_jwt_token + **未确知过期**（三态，读不到 exp 不误杀）
    bool hasJwt = newCookie.contains('acf_jwt_token=');
    bool? expired = hasJwt ? await DouyuUtils.tryIsCookieExpired(newCookie) : null;
    bool isValid = newCookie.isNotEmpty && hasJwt && (expired != true);
    // ⑤ 诊断日志：只打布尔与 ltp0 有无，不含 cookie 值
    CoreLog.i('[斗鱼诊断] getAccountInfo 新cookie非空=${newCookie.isNotEmpty} '
        '含acf_jwt_token=$hasJwt 过期三态=$expired ltp0=${ltp0.isEmpty ? '无' : '有'}');
    return AccountInfo(
      uid: DouyuUtils.pickCookie(newCookie, 'acf_uid'),
      name: Uri.decodeComponent(DouyuUtils.pickCookie(newCookie, 'acf_nickname')),
      avatar: '${Uri.decodeComponent(DouyuUtils.pickCookie(newCookie, 'acf_avatar'))}middle.jpg',
      credential: jsonEncode(newCredential),
      isValid: isValid,
    );
  }

  @override
  Future<QRCode> getQRCode() async {
    var didRes = await HttpClient.instance.getText(
      'https://passport.douyu.com/lapi/did/api/get',
      queryParameters: {'client_id': '1', 'callback': 'cb'},
      header: DouyuUtils.requestHeader(isLogin: true),
    );
    var text = (didRes).trim();
    if (text.isNotEmpty && !text.startsWith('{')) {
      final start = text.indexOf('(');
      final end = text.lastIndexOf(')');
      if (start != -1 && end > start) {
        text = text.substring(start + 1, end).trim();
      }
    }
    _dy_did = (jsonDecode(text) as Map<String, dynamic>)['data']['did'] ?? '10000000000000000000000000001501';
    DouyuUtils.setDyDid(_dy_did);
    var result = await HttpClient.instance.postJson(
      'https://passport.douyu.com/scan/generateCode',
      data: {'client_id': '1', 'isMultiAccount': '0'},
      formUrlEncoded: true,
      header: DouyuUtils.requestHeader(isLogin: true),
    );
    if (result["error"] != 0) {
      throw result["data"];
    }
    QRCode qrCode = QRCode(
      expireAt: DateTime.now().millisecondsSinceEpoch ~/ 1000 + 300,
      key: result["data"]["code"],
      url: result["data"]["url"],
    );
    return qrCode;
  }

  @override
  Future<QRPollResult> getQRPollResult({required String qrcodeKey}) async {
    var pollHeader = DouyuUtils.requestHeader(isLogin: true);
    pollHeader['X-Requested-With'] = 'XMLHttpRequest';
    var resp = await HttpClient.instance.getResponse(
      'https://passport.douyu.com/japi/scan/auth',
      responseType: ResponseType.json,
      queryParameters: {
        'code': qrcodeKey,
        'time': DateTime.now().millisecondsSinceEpoch.toString(),
      },
      header: pollHeader,
    );
    QRPollResult qrPollResult = QRPollResult(status: QRStatus.failed);
    var resData = resp.data;
    switch (resData['error']) {
      case -2:
        qrPollResult.status = QRStatus.unscanned;
        qrPollResult.message = resData['msg'];
      case 1:
        qrPollResult.status = QRStatus.scanned;
        qrPollResult.message = resData['msg'];
      case -1:
        qrPollResult.status = QRStatus.expired;
        qrPollResult.message = resData['msg'];
      case 0:
        final url = resData['data']?['url'] as String?;
        if (url == null || url.isEmpty) {
          throw StateError('斗鱼未返回登录确认地址');
        }
        // 这里就会下发 set-cookie lip0 通过 refreshCookie获取最新cookie
        // cookie-jar maybe better
        var pollCookie = resp.headers['set-cookie']!;
        final ltp0 = DouyuUtils.pickSetCookie(pollCookie, 'LTP0');
        // refreshCookie 现返回 Map（上游 86a3470c 改签名）；改用其中回传的 did/LTP0/cookie，
        // 以便服务端换发新 did 时也能带回持久层
        final newCred =
            await DouyuUtils.refreshCookie(did: _dy_did, ltp0: ltp0, cookie: _cookie);
        // 拼装一下
        final Map<String, dynamic> credentialJson = {
          'dy_did': newCred['dy_did'] ?? _dy_did,
          'LTP0': newCred['LTP0'] ?? ltp0,
          'cookie': newCred['cookie'] ?? '',
        };
        qrPollResult.credential = jsonEncode(credentialJson);
        qrPollResult.status = QRStatus.scanned;
      default:
        throw StateError('斗鱼暂时无法确认登录，请刷新重试');
    }
    return qrPollResult;
  }

  /// 获取当前登录账号在斗鱼关注的主播。
  ///
  /// 接口：GET https://www.douyu.com/wgapi/livenc/liveweb/follow/list
  /// 认证：登录 Cookie；**一次性返回全部关注**（无分页），故仅第 1 页有效。
  /// 未登录时返回 `error/code == -1`（msg 含「用户未登陆」）→ 抛异常（三态之「失败」）。
  @override
  Future<List<LiveAnchorItem>> getFollowedAnchors({int page = 1}) async {
    if (page > 1) {
      return <LiveAnchorItem>[];
    }
    var result = await HttpClient.instance.getJson(
      "https://www.douyu.com/wgapi/livenc/liveweb/follow/list",
      queryParameters: {"sort": "0", "cid1": "0"},
      header: DouyuUtils.requestHeader(cookie: _cookie),
    );
    var code = (result is Map) ? (result["error"] ?? result["code"] ?? 0) : 0;
    if (result is Map && asT<int?>(code) != 0) {
      throw Exception("斗鱼关注列表获取失败：${result["msg"] ?? result["error"]}");
    }
    var data = asT<Map<String, dynamic>>(result["data"]);
    var list = asT<List<dynamic>>(data?["list"]) ?? const [];
    var items = <LiveAnchorItem>[];
    for (var e in list) {
      var m = asT<Map<String, dynamic>>(e);
      if (m == null) continue;
      var roomId = (m["room_id"] ?? "").toString();
      if (roomId.isEmpty || roomId == "0") continue;
      items.add(LiveAnchorItem(
        roomId: roomId,
        avatar: (m["avatar_small"] ?? m["room_src"] ?? "").toString(),
        userName: (m["nickname"] ?? "").toString(),
        liveStatus: (asT<int?>(m["show_status"]) ?? 0) == 1 &&
            (asT<int?>(m["videoLoop"]) ?? 1) == 0,
      ));
    }
    return items;
  }

  @override
  Future<List<LiveRoomItem>> getAccountLiveFollows({int followCount = 0}) {
    // TODO: implement getAccountLiveFollows
    throw UnimplementedError();
  }
}

class DouyuPlayData {
  final int rate;
  final List<String> cdns;

  DouyuPlayData(this.rate, this.cdns);
}

/// 小程序接口码率载荷（rate 为 roomPlayer 的 rate 参数）
class DouyuMiniPlayData {
  final int rate;

  DouyuMiniPlayData(this.rate);
}
