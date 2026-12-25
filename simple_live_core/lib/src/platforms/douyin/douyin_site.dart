import 'dart:convert';
import 'dart:math';

import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_core/src/common/convert_helper.dart';
import 'package:simple_live_core/src/common/http_client.dart';
import 'package:simple_live_core/src/platforms/douyin/douyin_utils.dart';
import 'package:simple_live_core/src/platforms/douyin/model/douyin_user_info.dart';

import 'douyin_request_params.dart';

class DouyinSite implements LiveSite {
  @override
  Future<List<LiveAnchorItem>> getFollowedAnchors({int page = 1}) {
    return Future.value(<LiveAnchorItem>[]);
  }

  @override
  String id = "douyin";

  @override
  String name = "抖音直播";

  @override
  void Function(String credential)? onCredentialRefreshed;

  @override
  LiveDanmaku getDanmaku() => DouyinDanmaku();

  bool hlsFirst = false;

  //only search
  String _cookie = '';
  String _sec_uid = '';

  Map<String, dynamic> headers = {
    "Authority": DouyinRequestParams.kDefaultAuthority,
    "Referer": DouyinRequestParams.kDefaultReferer,
    "User-Agent": DouyinRequestParams.kDefaultUserAgent,
  };

  Future<Map<String, dynamic>> getRequestHeaders({
    bool search = false,
  }) async {
    try {
      var resCookie = headers['cookie'] ?? '';
      if (resCookie.isEmpty) {
        var head = await HttpClient.instance.head("https://live.douyin.com", header: headers);
        head.headers["set-cookie"]?.forEach((element) {
          var cookie = element.split(";")[0];
          if (cookie.contains("ttwid")) {
            resCookie = cookie;
            headers['cookie'] = resCookie; // refresh
          }
        });
      }
      if (search && _cookie.isNotEmpty) {
        resCookie = '$resCookie; $_cookie';
      }
      return {...headers, 'cookie': resCookie};
    } catch (e) {
      CoreLog.error(e);
      return headers;
    }
  }

  @override
  Future<List<LiveCategory>> getCategories() async {
    List<LiveCategory> categories = [];
    var result = await HttpClient.instance.getText(
      "https://live.douyin.com/",
      queryParameters: {},
      header: await getRequestHeaders(),
    );

    // 抖音首页已改 RSC 载荷：用括号配平扫描提取（上游 168797e4），旧正则会在第一个 `],` 处截断
    var categoryData = _extractCategoryData(result);

    for (var item in categoryData) {
      List<LiveSubCategory> subs = [];
      var id = '${item["partition"]["id_str"]},${item["partition"]["type"]}';
      for (var subItem in item["sub_partition"]) {
        var subCategory = LiveSubCategory(
          id: '${subItem["partition"]["id_str"]},${subItem["partition"]["type"]}',
          name: asT<String?>(subItem["partition"]["title"]) ?? "",
          parentId: id,
          pic: "",
        );
        subs.add(subCategory);
      }

      var category = LiveCategory(
        children: subs,
        id: id,
        name: asT<String?>(item["partition"]["title"]) ?? "",
      );
      subs.insert(
          0,
          LiveSubCategory(
            id: category.id,
            name: category.name,
            parentId: category.id,
            pic: "",
          ));
      categories.add(category);
    }
    return categories;
  }

  /// 从抖音首页 HTML/RSC 载荷中提取 categoryData 数组，避免正则越界匹配（上游 168797e4 原样）
  List<dynamic> _extractCategoryData(String html) {
    const escapedKey = r'\"categoryData\":[';
    const plainKey = '"categoryData":[';
    var start = html.indexOf(escapedKey);
    var isEscaped = true;
    var arrayStart = -1;
    if (start != -1) {
      arrayStart = start + escapedKey.length - 1;
    } else {
      start = html.indexOf(plainKey);
      if (start == -1) {
        throw Exception("未能从抖音页面提取到分类数据");
      }
      isEscaped = false;
      arrayStart = start + plainKey.length - 1;
    }

    var snippet = html.substring(arrayStart);
    if (isEscaped) {
      snippet = snippet.replaceAll(r'\"', '"').replaceAll(r'\\', r'\');
    }

    var depth = 0;
    var inString = false;
    var escaped = false;
    var arrayEnd = -1;
    for (var i = 0; i < snippet.length; i++) {
      var ch = snippet.codeUnitAt(i);
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (ch == 0x5C /* \ */) {
          escaped = true;
        } else if (ch == 0x22 /* " */) {
          inString = false;
        }
        continue;
      }
      if (ch == 0x22 /* " */) {
        inString = true;
      } else if (ch == 0x5B /* [ */) {
        depth++;
      } else if (ch == 0x5D /* ] */) {
        depth--;
        if (depth == 0) {
          arrayEnd = i;
          break;
        }
      }
    }
    if (arrayEnd == -1) {
      throw Exception("抖音分类数据 JSON 结构不完整");
    }
    return json.decode(snippet.substring(0, arrayEnd + 1)) as List<dynamic>;
  }

  @override
  Future<LiveCategoryResult> getCategoryRooms(LiveSubCategory category, {int page = 1}) async {
    var ids = category.id.split(',');
    var partitionId = ids[0];
    var partitionType = ids[1];
    var queryParameters = {
      "aid": '6383',
      "app_name": "douyin_web",
      "live_id": '1',
      "device_platform": "web",
      "language": "zh-CN",
      "enter_from": "link_share",
      "cookie_enabled": "true",
      "screen_width": "1980",
      "screen_height": "1080",
      "browser_language": "zh-CN",
      "browser_platform": "Win32",
      "browser_name": "Edge",
      "browser_version": "125.0.0.0",
      "browser_online": "true",
      "count": '15',
      "offset": ((page - 1) * 15).toString(),
      "partition": partitionId,
      "partition_type": partitionType,
      "req_from": '2'
    };
    var categoryRoomUrl = "https://live.douyin.com/webcast/web/partition/detail/room/v2/";
    var targetUrl = DouyinUtils.buildRequestUrl(categoryRoomUrl, queryParameters);
    var result = await HttpClient.instance.getJson(
      targetUrl,
      header: await getRequestHeaders(),
    );

    var hasMore = (result["data"]["data"] as List).length >= 15;
    var items = <LiveRoomItem>[];
    for (var item in result["data"]["data"]) {
      var roomItem = LiveRoomItem(
        roomId: item["web_rid"],
        title: item["room"]["title"].toString(),
        cover: item["room"]["cover"]["url_list"][0].toString(),
        userName: item["room"]["owner"]["nickname"].toString(),
        online: int.tryParse(item["room"]["room_view_stats"]["display_value"].toString()) ?? 0,
      );
      items.add(roomItem);
    }
    return LiveCategoryResult(hasMore: hasMore, items: items);
  }

  @override
  Future<LiveCategoryResult> getRecommendRooms({int page = 1}) async {
    var result = await HttpClient.instance.getJson(
      "https://live.douyin.com/webcast/feed/",
      queryParameters: {
        "aid": "6383",
        "app_name": "douyin_web",
        "need_map": "1",
        "is_draw": "1",
        "inner_from_drawer": "0",
        "enter_source": "web_homepage_hot_web_live_card",
        "source_key": "web_homepage_hot_web_live_card"
      },
      header: await getRequestHeaders(),
    );

    var hasMore = (result["data"] as List).length >= 15;
    var items = <LiveRoomItem>[];
    for (var i in result["data"]) {
      var item = i['data'];
      var roomItem = LiveRoomItem(
        roomId: item["owner"]["web_rid"],
        title: item["title"].toString(),
        cover: item["cover"]["url_list"][0].toString(),
        userName: item["owner"]["nickname"].toString(),
        online: int.tryParse(item["room_view_stats"]["display_value"].toString()) ?? 0,
      );
      items.add(roomItem);
    }
    return LiveCategoryResult(hasMore: hasMore, items: items);
  }

  @override
  Future<LiveRoomDetail> getRoomDetail(
      {required String roomId, bool includeDanmaku = true}) async {
    // 有两种roomId，一种是webRid，一种是roomId
    // roomId是一次性的，用户每次重新开播都会生成一个新的roomId
    // roomId一般长度为19位，例如：7376429659866598196
    // webRid是固定的，用户每次开播都是同一个webRid
    // webRid一般长度为11-12位，例如：416144012050
    // 这里简单进行判断，如果roomId长度小于15，则认为是webRid
    var webRid = roomId;
    if (roomId.length > 16) {
      // 19位 roomId 优先直接走 reflow/info 接口：一次请求含 create_time（开播时间），
      // 且比先转 webRid 再走 web/enter（两次请求）更省；失败再回退旧路径
      try {
        return await getRoomDetailByRoomId(roomId);
      } catch (e) {
        CoreLog.error(e);
      }
      webRid = await _getWebRid(roomId);
    }
    return await getRoomDetailByWebRid(webRid);
  }

  /// 非webRid转webRid
  Future<String> _getWebRid(String roomId) async {
    var baseUrl = "https://webcast.amemv.com/douyin/webcast/reflow/";
    var response = await HttpClient.instance.getText(
      "$baseUrl$roomId",
    );
    final reg = RegExp(r'mysteryMan\\":1,\\\"webRid\\\":\\\"([^\\"]+)\\\",\\\"desensitizedNickname');
    var webRid = reg.firstMatch(response)?.group(1) ?? "";
    return webRid.isEmpty ? roomId : webRid;
  }

  /// 通过roomId获取直播间信息
  /// - [roomId] 直播间ID
  /// - 返回直播间信息
  Future<LiveRoomDetail> getRoomDetailByRoomId(String roomId) async {
    // 读取房间信息
    var roomData = await _getRoomDataByRoomId(roomId);

    // 通过房间信息获取WebRid
    var webRid = roomData["data"]["room"]["owner"]["web_rid"].toString();

    // 读取用户唯一ID，用于弹幕连接
    // 似乎这个参数不是必须的，先随机生成一个
    //var userUniqueId = await _getUserUniqueId(webRid);
    var userUniqueId = generateRandomNumber(12).toString();

    var room = roomData["data"]["room"];
    var owner = room["owner"];

    var status = asT<int?>(room["status"]) ?? 0;

    // roomId是一次性的，用户每次重新开播都会生成一个新的roomId
    // 所以如果roomId对应的直播间状态不是直播中，就通过webRid获取直播间信息
    if (status == 4) {
      var result = await getRoomDetailByWebRid(webRid);
      return result;
    }

    var roomStatus = status == 2;
    // 主要是为了获取cookie,用于弹幕websocket连接
    var headers = await getRequestHeaders();

    return LiveRoomDetail(
      roomId: webRid,
      title: room["title"].toString(),
      cover: roomStatus ? room["cover"]["url_list"][0].toString() : "",
      userName: owner["nickname"].toString(),
      userAvatar: owner["avatar_thumb"]["url_list"][0].toString(),
      online: roomStatus ? asT<int?>(room["room_view_stats"]["display_value"]) ?? 0 : 0,
      status: roomStatus,
      url: "https://live.douyin.com/$webRid",
      introduction: owner["signature"].toString(),
      notice: "",
      danmakuData: DouyinDanmakuArgs(
        webRid: webRid,
        roomId: roomId,
        userId: userUniqueId,
        cookie: headers["cookie"],
      ),
      data: room["stream_url"],
      startTime: roomStatus ? parseStartTime(room["create_time"]) : null,
    );
  }

  /// 通过WebRid获取直播间信息
  /// - [webRid] 直播间RID
  /// - 返回直播间信息
  Future<LiveRoomDetail> getRoomDetailByWebRid(String webRid) async {
    try {
      var result = await _getRoomDetailByWebRidApi(webRid);
      return result;
    } catch (e) {
      CoreLog.error(e);
    }
    return await _getRoomDetailByWebRidHtml(webRid);
  }

  /// 通过WebRid访问直播间API，从API中获取直播间信息
  /// - [webRid] 直播间RID
  /// - 返回直播间信息
  Future<LiveRoomDetail> _getRoomDetailByWebRidApi(String webRid) async {
    // 读取房间信息
    var data = await _getRoomDataByApi(webRid);
    var roomData = data["data"][0];
    var userData = data["user"];
    var roomId = roomData["id_str"].toString();

    // 读取用户唯一ID，用于弹幕连接
    // 似乎这个参数不是必须的，先随机生成一个
    //var userUniqueId = await _getUserUniqueId(webRid) ;
    var userUniqueId = generateRandomNumber(12).toString();

    var owner = roomData["owner"];

    var roomStatus = (asT<int?>(roomData["status"]) ?? 0) == 2;

    // 主要是为了获取cookie,用于弹幕websocket连接
    var headers = await getRequestHeaders();
    // 抖音 web/enter 接口不返回 create_time（开播时间），
    // 仅在开播中时用 roomId（id_str）补查一次 reflow/info 接口获取
    int? startTime = roomStatus ? parseStartTime(roomData["create_time"]) : null;
    if (roomStatus && startTime == null) {
      try {
        var reflowData = await _getRoomDataByRoomId(roomId);
        // 防御式取值：data/room 可能缺失（原写法会抛 [] called on null）
        var roomMap = asT<Map<String, dynamic>>(
            asT<Map<String, dynamic>>(reflowData["data"])?["room"]);
        startTime = parseStartTime(roomMap?["create_time"]);
      } catch (e) {
        CoreLog.error(e);
      }
    }
    return LiveRoomDetail(
      roomId: webRid,
      title: roomData["title"].toString(),
      cover: roomStatus ? roomData["cover"]["url_list"][0].toString() : "",
      userName: roomStatus ? owner["nickname"].toString() : userData["nickname"].toString(),
      userAvatar: roomStatus
          ? owner["avatar_thumb"]["url_list"][0].toString()
          : userData["avatar_thumb"]["url_list"][0].toString(),
      online: roomStatus ? asT<int?>(roomData["room_view_stats"]["display_value"]) ?? 0 : 0,
      status: roomStatus,
      url: "https://live.douyin.com/$webRid",
      introduction: owner?["signature"]?.toString() ?? "",
      notice: "",
      danmakuData: DouyinDanmakuArgs(
        webRid: webRid,
        roomId: roomId,
        userId: userUniqueId,
        cookie: headers["cookie"],
      ),
      data: roomStatus ? roomData["stream_url"] : {},
      startTime: startTime,
    );
  }

  /// 通过WebRid访问直播间网页，从网页HTML中获取直播间信息
  /// - [webRid] 直播间RID
  /// - 返回直播间信息
  Future<LiveRoomDetail> _getRoomDetailByWebRidHtml(String webRid) async {
    var roomData = await _getRoomDataByHtml(webRid);
    var roomId = roomData["roomStore"]["roomInfo"]["room"]["id_str"].toString();
    var userUniqueId = roomData["userStore"]["odin"]["user_unique_id"].toString();

    var room = roomData["roomStore"]["roomInfo"]["room"];
    var owner = room["owner"];
    var anchor = roomData["roomStore"]["roomInfo"]["anchor"];
    var roomStatus = (asT<int?>(room["status"]) ?? 0) == 2;

    // 主要是为了获取cookie,用于弹幕websocket连接
    var headers = await getRequestHeaders();

    return LiveRoomDetail(
      roomId: webRid,
      title: room["title"].toString(),
      cover: roomStatus ? room["cover"]["url_list"][0].toString() : "",
      userName: roomStatus ? owner["nickname"].toString() : anchor["nickname"].toString(),
      userAvatar: roomStatus
          ? owner["avatar_thumb"]["url_list"][0].toString()
          : anchor["avatar_thumb"]["url_list"][0].toString(),
      online: roomStatus ? asT<int?>(room["room_view_stats"]["display_value"]) ?? 0 : 0,
      status: roomStatus,
      url: "https://live.douyin.com/$webRid",
      introduction: owner?["signature"]?.toString() ?? "",
      notice: "",
      danmakuData: DouyinDanmakuArgs(
        webRid: webRid,
        roomId: roomId,
        userId: userUniqueId,
        cookie: headers["cookie"],
      ),
      data: roomStatus ? room["stream_url"] : {},
      startTime: roomStatus ? parseStartTime(room["create_time"]) : null,
    );
  }

  /// 读取用户的唯一ID
  /// - [webRid] 直播间RID
  // ignore: unused_element
  Future<String> _getUserUniqueId(String webRid) async {
    try {
      var webInfo = await _getRoomDataByHtml(webRid);
      return webInfo["userStore"]["odin"]["user_unique_id"].toString();
    } catch (e) {
      return generateRandomNumber(12).toString();
    }
  }

  /// 进入直播间前需要先获取cookie
  /// - [webRid] 直播间RID
  Future<String> _getWebCookie(String webRid) async {
    var headResp = await HttpClient.instance.head(
      "https://live.douyin.com/$webRid",
      header: headers,
    );
    var dyCookie = "";
    headResp.headers["set-cookie"]?.forEach((element) {
      var cookie = element.split(";")[0];
      if (cookie.contains("ttwid")) {
        dyCookie += "$cookie;";
      }
      if (cookie.contains("__ac_nonce")) {
        dyCookie += "$cookie;";
      }
      if (cookie.contains("msToken")) {
        dyCookie += "$cookie;";
      }
    });
    return dyCookie;
  }

  /// 通过webRid获取直播间Web信息
  /// - [webRid] 直播间RID
  Future<Map> _getRoomDataByHtml(String webRid) async {
    var dyCookie = await _getWebCookie(webRid);
    var result = await HttpClient.instance.getText(
      "https://live.douyin.com/$webRid",
      queryParameters: {},
      header: {
        "Authority":DouyinRequestParams.kDefaultAuthority,
        "Referer": DouyinRequestParams.kDefaultReferer,
        "Cookie": dyCookie,
        "User-Agent": DouyinRequestParams.kDefaultUserAgent,
      },
    );

    var renderData = RegExp(r'\{\\"state\\":\{\\"appStore.*?\]\\n').firstMatch(result)?.group(0) ?? "";
    var str = renderData.trim().replaceAll('\\"', '"').replaceAll(r"\\", r"\").replaceAll(']\\n', "");
    var renderDataJson = json.decode(str);
    return renderDataJson["state"];
  }

  /// 通过webRid获取直播间Web信息
  /// - [webRid] 直播间RID
  Future<Map> _getRoomDataByApi(String webRid) async {
    var requestHeader = await getRequestHeaders();
    var queryParams = {
      'app_name': 'douyin_web',
      'enter_from': 'web_live',
      'live_id': '1',
      'web_rid': webRid,
      'is_need_double_stream': "false"
    };
    var targetUrl = DouyinUtils.buildRequestUrl("https://live.douyin.com/webcast/room/web/enter/", queryParams);
    CoreLog.d("targetUrl: $targetUrl");
    var result = await HttpClient.instance.getJson(
      targetUrl,
      header: requestHeader,
    );
    return result["data"];
  }

  /// 通过roomId获取直播间信息
  /// - [roomId] 直播间ID
  Future<Map> _getRoomDataByRoomId(String roomId) async {
    var result = await HttpClient.instance.getJson(
      'https://webcast.amemv.com/webcast/room/reflow/info/',
      queryParameters: {
        "type_id": 0,
        "live_id": 1,
        "room_id": roomId,
        "sec_user_id": "",
        "version_code": "99.99.99",
        "app_id": 6383,
      },
      header: await getRequestHeaders(),
    );
    return result;
  }

  @override
  Future<List<LivePlayQuality>> getPlayQualities({required LiveRoomDetail detail}) async {
    List<LivePlayQuality> qualities = [];

    var qulityList = detail.data["live_core_sdk_data"]["pull_data"]["options"]["qualities"];
    var streamData = detail.data["live_core_sdk_data"]["pull_data"]["stream_data"].toString();

    if (!streamData.startsWith('{')) {
      var flvList = (detail.data["flv_pull_url"] as Map).values.cast<String>().toList();
      var hlsList = (detail.data["hls_pull_url_map"] as Map).values.cast<String>().toList();
      for (var quality in qulityList) {
        int level = quality["level"];
        List<String> urls = [];
        var flvIndex = flvList.length - level;
        if (flvIndex >= 0 && flvIndex < flvList.length) {
          urls.add(flvList[flvIndex]);
        }
        var hlsIndex = hlsList.length - level;
        if (hlsIndex >= 0 && hlsIndex < hlsList.length) {
          urls.add(hlsList[hlsIndex]);
        }
        var qualityItem = LivePlayQuality(
          quality: quality["name"],
          sort: level,
          data: urls,
        );
        if (urls.isNotEmpty) {
          qualities.add(qualityItem);
        }
      }
    } else {
      var qualityData = json.decode(streamData)["data"] as Map;
      for (var quality in qulityList) {
        List<String> urls = [];
        var flvUrl = qualityData[quality["sdk_key"]]?["main"]?["flv"]?.toString();

        if (flvUrl != null && flvUrl.isNotEmpty) {
          urls.add(flvUrl);
        }
        var hlsUrl = qualityData[quality["sdk_key"]]?["main"]?["hls"]?.toString();
        if (hlsUrl != null && hlsUrl.isNotEmpty) {
          if (hlsFirst) {
            urls.insert(0, hlsUrl);
          } else {
            urls.add(hlsUrl);
          }
        }
        var qualityItem = LivePlayQuality(
          quality: quality["name"],
          sort: quality["level"],
          data: urls,
        );
        if (urls.isNotEmpty) {
          qualities.add(qualityItem);
        }
      }

      //   // 真原画 media_kit 不支持 hvc1编码
      //   try{
      //     String realOriginStream =  (qualityData['ao']['main']['flv'] as String).replaceAll('&only_audio=1','');
      //     List<String> urls = [realOriginStream];
      //     var realQualityItem = LivePlayQuality(
      //       quality: "真原画",
      //       sort: 10,
      //       data: urls,
      //     );
      //     qualities.add(realQualityItem);
      //   }catch(e){
      //     CoreLog.error("未找到 ao 流 $e");
      //   }
    }
    // 2026-11-28 同步上游 ce6c0dc7：访客模式下剔除 fake「原画」
    // 2026-12-08 同步上游 f6037042：上游已撤该剔除（重新启用原画；原画为可播 H.264 档；真实 hvc1 原画另行处理）→ 本行随之注释
    // qualities.removeWhere((item) => item.quality == '原画');
    qualities.sort((a, b) => b.sort.compareTo(a.sort));
    return qualities;
  }

  @override
  Future<LivePlayUrl> getPlayUrls({required LiveRoomDetail detail, required LivePlayQuality quality}) async {
    return LivePlayUrl(urls: quality.data);
  }

  @override
  Future<LiveSearchRoomResult> searchRooms(String keyword, {int page = 1}) async {
    String serverUrl = "https://www.douyin.com/aweme/v1/web/live/search/";
    var headResp = await getRequestHeaders(search: true);
    var dyCookie = headResp['cookie'];
    var encodeKey = Uri.encodeComponent(keyword);
    var webid = await DouyinUtils.getWebId();
    var result = await HttpClient.instance.getJson(
      serverUrl,
      queryParameters: {
        "device_platform": "webapp",
        "aid": "6383",
        "channel": "channel_pc_web",
        "search_channel": "aweme_live",
        "keyword": keyword,
        "search_source": "normal_search",
        "query_correct_type": "1",
        "is_filter_search": "0",
        "from_group_id": "",
        "offset": "${(page-1)*15}",
        "count": "15",
        "update_version_code": "170400",
        "pc_client_type": "1",
        "pc_libra_divert": "Windows",
        "version_code": "170400",
        "version_name": "17.4.0",
        "cookie_enabled": "true",
        "browser_language": "zh-CN",
        "browser_platform": "Win32",
        "browser_name": "Edge",
        "browser_version": "127.0.0.0",
        "browser_online": "true",
        "engine_name": "Blink",
        "engine_version": "127.0.0.0",
        "os_name": "Windows",
        "os_version": "10",
        "platform": "PC",
        "effective_type": "4g",
        "round_trip_time": "50",
        "webid": webid ?? "7616385997602096690"
      },
      header: {
        "Authority": 'www.douyin.com',
        'accept': 'application/json, text/plain, */*',
        'accept-language': 'zh-CN,zh;q=0.9,en;q=0.8',
        'cookie': dyCookie,
        'priority': 'u=1, i',
        'referer': 'https://www.douyin.com/search/$encodeKey?type=live',
        'sec-ch-ua': '"Microsoft Edge";v="125", "Chromium";v="125", "Not.A/Brand";v="24"',
        'sec-ch-ua-mobile': '?0',
        'sec-ch-ua-platform': '"Windows"',
        'sec-fetch-dest': 'empty',
        'sec-fetch-mode': 'cors',
        'sec-fetch-site': 'same-origin',
        'user-agent': DouyinRequestParams.kDefaultUserAgent,
      },
    );
    if (result == "" || result == 'blocked') {
      throw Exception("抖音直播搜索被限制，请稍后再试");
    }
    var items = <LiveRoomItem>[];
    for (var item in result["data"] ?? []) {
      var itemData = json.decode(item["lives"]["rawdata"].toString());
      var roomItem = LiveRoomItem(
        roomId: itemData["owner"]["web_rid"].toString(),
        title: itemData["title"].toString(),
        cover: itemData["cover"]["url_list"][0].toString(),
        userName: itemData["owner"]["nickname"].toString(),
        online: int.tryParse(itemData["stats"]["total_user"].toString()) ?? 0,
      );
      items.add(roomItem);
    }
    return LiveSearchRoomResult(hasMore: items.length >= 10, items: items);
  }

  @override
  Future<LiveSearchAnchorResult> searchAnchors(String keyword, {int page = 1}) async {
    throw Exception("抖音暂不支持搜索主播，请直接搜索直播间");
  }

  @override
  Future<bool> getLiveStatus({required String roomId}) async {
    var result = await getRoomDetail(roomId: roomId);
    return result.status;
  }

  @override
  Future<List<LiveSuperChatMessage>> getSuperChatMessage({required String roomId}) {
    return Future.value(<LiveSuperChatMessage>[]);
  }

  //生成指定长度的16进制随机字符串
  String generateRandomString(int length) {
    var random = Random.secure();
    var values = List<int>.generate(length, (i) => random.nextInt(16));
    StringBuffer stringBuffer = StringBuffer();
    for (var item in values) {
      stringBuffer.write(item.toRadixString(16));
    }
    return stringBuffer.toString();
  }

  // 生成随机的数字
  int generateRandomNumber(int length) {
    var random = Random.secure();
    var values = List<int>.generate(length, (i) => random.nextInt(10));
    StringBuffer stringBuffer = StringBuffer();
    for (var item in values) {
      stringBuffer.write(item);
    }
    return int.tryParse(stringBuffer.toString()) ?? Random().nextInt(1000000000);
  }

  /// 读取A-Bogus签名后的URL
  /// - [url] 原始URL
  /// - 返回签名后的URL
  ///
  /// 服务端代码：https://github.com/dengmin/a-bogus，请自行部署后使用
  Future<String> getAbogusUrl(String url) async {
    try {
      var signResult = await HttpClient.instance.postJson(
        "https://dy.nsapps.cn/abogus",
        queryParameters: {},
        header: {"Content-Type": "application/json"},
        data: {"url": url, "userAgent": DouyinRequestParams.kDefaultUserAgent},
      );
      return signResult["data"]["url"];
    } catch (e) {
      CoreLog.error(e);
      return url;
    }
  }

  // 更新 douyin._cookie 参数
  void _updateDouyinCookie(String cookie) {
    if (cookie.isEmpty) {
      _cookie = '';
      headers.remove('cookie');
    } else {
      _cookie = cookie;
      headers['cookie'] = cookie;
    }
  }

  @override
  void setSiteAttrs(String data) {
    final Map<String, dynamic> map;
    try {
      map = jsonDecode(data) as Map<String, dynamic>;
    } catch (e) {
      return;
    }
    if (map.containsKey('cookie') && map['cookie'] is! String) {
      CoreLog.w('DouyinSite.setSiteAttrs: cookie 字段类型异常（${map['cookie'].runtimeType}），已忽略');
    }
    if (map['cookie'] is String) {
      _updateDouyinCookie(map['cookie'] as String);
    }
    if (map.containsKey('hlsFirst') && map['hlsFirst'] is! bool) {
      CoreLog.w('DouyinSite.setSiteAttrs: hlsFirst 字段类型异常（${map['hlsFirst'].runtimeType}），已忽略');
    }
    if (map['hlsFirst'] is bool) {
      hlsFirst = map['hlsFirst'] as bool;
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
    if (map.containsKey('cookie') && map['cookie'] is! String) {
      CoreLog.w('DouyinSite.getAccountInfo: cookie 字段类型异常（${map['cookie'].runtimeType}），已忽略');
    }
    final cookie = map['cookie'] is String ? map['cookie'] as String : '';
    if (cookie.isEmpty) {
      return info;
    }
    try {
      final url = "https://live.douyin.com/webcast/user/me/";
      final result = await HttpClient.instance.getJson(
        url,
        queryParameters: {
          "aid": DouyinRequestParams.aidValue,
        },
        header: {
          "user-agent": DouyinRequestParams.kDefaultUserAgent,
          'accept': 'application/json, text/plain, */*',
          'accept-language': 'zh-CN,zh;q=0.9,en;q=0.8',
          "Cookie": cookie,
        },
      );
      if (result is Map<String, dynamic>) {
        final data = result["data"];
        if (data is Map<String, dynamic>) {
          var model = DouyinUserInfoModel.fromJson(data);
          _sec_uid = model.sec_uid ?? '';
          info = info.copyWith(
            name: model.nickname,
            uid: model.id,
            avatar: model.avatar,
            credential: credential,
            isValid: true,
          );
        }
      }
    } catch (e) {
      CoreLog.error(e);
    }
    return info;
  }

  @override
  Future<QRCode> getQRCode() {
    // TODO: implement getQRCode
    throw UnimplementedError();
  }

  @override
  Future<QRPollResult> getQRPollResult({required String qrcodeKey}) {
    // TODO: implement getQRPollResult
    throw UnimplementedError();
  }

  @override
  Future<List<LiveRoomItem>> getAccountLiveFollows({int followCount = 0}) async {
    if (_sec_uid.isEmpty || followCount == 0) {
      return [];
    }
    List<LiveRoomItem> res = [];
    try {
      int offset = 0;
      var maxCount = 0;
      var lengthRes = await _getUserFollowings();
      if (lengthRes is Map<String, dynamic>) {
        maxCount = lengthRes['mix_count'] ?? 0;
        maxCount = maxCount < followCount ? maxCount : followCount;
      }
      while (offset < maxCount) {
        var result = await _getUserFollowings(offset: offset);
        if (result is Map<String, dynamic> && result.containsKey('followings')) {
          res = (result['followings'] as List<dynamic>?)?.map(
                (follow) {
                  int liveStatus = follow['live_status'] ?? 0;
                  return LiveRoomItem(
                    site: id,
                    roomId: follow['room_id_str']! as String,
                    title: liveStatus == 1 ? '正在直播' : '',
                    cover: follow['avatar_medium']['url_list'][0] as String,
                    userName: follow['nickname']! as String,
                    liveState: liveStatus + 1, // 0: 未直播 1: 正在直播 配平
                  );
                },
              ).toList() ??
              [];
        }
        offset += 20;
      }
    } catch (e) {
      CoreLog.error('Error(douyin_live_follows):$e');
    }
    return res;
  }

  Future<dynamic> _getUserFollowings({int offset = 0}) async {
    final result = await HttpClient.instance.getJson(
      "https://live.douyin.com/aweme/v1/web/user/following/list/",
      queryParameters: {
        "device_platform": "webapp",
        "aid": "6383",
        "channel": "channel_pc_web",
        "sec_user_id": _sec_uid,
        "offset": offset,
        "min_time": "0",
        "max_time": "0",
        "source_type": "4", // 4 sort by relevance
        "is_top": "1",
        "cookie_enabled": "true",
        "count": "20" // edit it unuseful
      },
      header: {
        "user-agent": DouyinRequestParams.kDefaultUserAgent,
        'referer': 'https://live.douyin.com/',
        'accept': 'application/json, text/plain, */*',
        'accept-language': 'zh-CN,zh;q=0.9,en;q=0.8',
        "Cookie": _cookie,
      },
    );
    return result;
  }
}
