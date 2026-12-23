import 'package:simple_live_core/src/common/qr_status.dart';
import 'package:simple_live_core/src/model/account_info.dart';
import 'package:simple_live_core/src/model/account_qr_code.dart';
import 'package:simple_live_core/src/model/live_anchor_item.dart';

import '../interface/live_danmaku.dart';
import '../model/live_category_result.dart';
import '../model/live_message.dart';
import '../model/live_play_url.dart';
import '../model/live_room_detail.dart';
import '../model/live_search_result.dart';

import '../model/live_category.dart';
import '../model/live_play_quality.dart';
import '../model/live_room_item.dart';

class LiveSite {
  /// 站点唯一ID
  String id = "";

  /// 站点名称
  String name = "";

  /// 站点名称
  LiveDanmaku getDanmaku() => LiveDanmaku();

  /// 读取网站的分类
  Future<List<LiveCategory>> getCategories() {
    return Future.value(<LiveCategory>[]);
  }

  /// 搜索直播间
  Future<LiveSearchRoomResult> searchRooms(String keyword, {int page = 1}) {
    return Future.value(LiveSearchRoomResult(hasMore: false, items: <LiveRoomItem>[]));
  }

  /// 搜索直播间
  Future<LiveSearchAnchorResult> searchAnchors(String keyword, {int page = 1}) {
    return Future.value(LiveSearchAnchorResult(hasMore: false, items: <LiveAnchorItem>[]));
  }

  /// 读取类目下房间
  Future<LiveCategoryResult> getCategoryRooms(LiveSubCategory category, {int page = 1}) {
    return Future.value(LiveCategoryResult(hasMore: false, items: <LiveRoomItem>[]));
  }

  /// 读取推荐的房间
  Future<LiveCategoryResult> getRecommendRooms({int page = 1}) {
    return Future.value(LiveCategoryResult(hasMore: false, items: <LiveRoomItem>[]));
  }

  /// 读取房间详情
  /// [includeDanmaku] = false 时不获取弹幕服务器信息（仅需房间信息的场景，如关注列表状态刷新，可减少请求/降低风控）
  Future<LiveRoomDetail> getRoomDetail(
      {required String roomId, bool includeDanmaku = true}) {
    return Future.value(LiveRoomDetail(
      cover: '',
      online: 0,
      roomId: '',
      status: false,
      title: '',
      url: '',
      userAvatar: '',
      userName: '',
    ));
  }

  /// 读取房间清晰度
  Future<List<LivePlayQuality>> getPlayQualities({required LiveRoomDetail detail}) {
    return Future.value(<LivePlayQuality>[]);
  }

  /// 读取播放链接
  Future<LivePlayUrl> getPlayUrls({required LiveRoomDetail detail, required LivePlayQuality quality}) {
    return Future.value(LivePlayUrl(urls: []));
  }

  /// 查询直播状态
  Future<bool> getLiveStatus({required String roomId}) {
    return Future.value(false);
  }

  /// 读取指定房间的SC
  Future<List<LiveSuperChatMessage>> getSuperChatMessage({required String roomId}) {
    return Future.value([]);
  }

  /// 配置站点参数，包括不限于 cookie/ua
  ///
  /// `data` string2json来适配不同平台的credentials
  void setSiteAttrs(String data) {}

  /// 获取登录二维码
  Future<QRCode> getQRCode() {
    return Future.value(QRCode(key: '', url: ''));
  }

  /// 获取二维码扫码状态
  Future<QRPollResult> getQRPollResult({required String qrcodeKey}) {
    return Future.value(QRPollResult(status: QRStatus.failed));
  }

  /// core 刷新出**新且非空**凭证时回调，交 app 持久化。
  /// 站点实现类在换发成功后调用即可，core 不强制消费方必须设置。
  void Function(String credential)? onCredentialRefreshed;

  /// data follow: login or init -> getAccountInfo(== check credential like cookie/did etc)
  /// if account_info.isValid == true -> save -> setSiteAttrs->
  /// because every site is singleInstant
  /// 获取账号数据
  Future<AccountInfo> getAccountInfo({required String credential}) {
    return Future.value(AccountInfo());
  }

  /// 获取当前登录账号在平台上关注的直播主播（需已通过 setSiteAttrs 注入登录态）。
  ///
  /// 返回该页的主播列表；`page` 从 1 开始。不支持/未登录/失败时返回空列表，
  /// 调用方需自行区分「空」与「失败」（失败应抛异常）。
  Future<List<LiveAnchorItem>> getFollowedAnchors({int page = 1}) {
    return Future.value(<LiveAnchorItem>[]);
  }

  /// 获取登录平台账号用户所有关注直播情况
  Future<List<LiveRoomItem>> getAccountLiveFollows({int followCount = 0}) {
    return Future.value([]);
  }
}
