import 'dart:async';
import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_tv_app/app/sites.dart';
import 'package:simple_live_tv_app/models/db/account.dart';
import 'package:simple_live_tv_app/services/db_service.dart';

class PlatformService extends GetxService {
  static PlatformService get instance => Get.find<PlatformService>();

  RxList<Account> accountList = RxList();

  void initAccount() {
    accountList.value = DBService.instance.getAllAccounts();
    // 自动更新
    for (var account in accountList) {
      accountLogin(account);
    }
  }

  // 更新指定的站点账户数据
  Future<void> updateAccount(Account ac) async {
    accountList.assignAll(
      accountList.map((a) => a.id == ac.id ? ac : a).toList(),
    );
    accountList.refresh();
    await DBService.instance.addAccount(ac);
  }

  Future<void> accountLogout(Account ac) async {
    var logout = ac.copyWith(
      id: ac.id,
      userName: '',
      credential: '',
      isActive: false,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    await updateAccount(logout);
  }

  Future<bool> accountLogin(Account ac) async {
    var site = Sites.allSites[ac.siteId]!;
    // 挂接 core 换发成功回调：播放期刷新出新凭证时回写本地库
    site.liveSite.onCredentialRefreshed = (newCredential) {
      if (newCredential.isEmpty) return;
      final current = accountList.firstWhereOrNull((a) => a.id == ac.id);
      if (current == null) return;
      if (!_credentialChanged(current.credential, newCredential)) return;
      var refreshed = current.copyWith(
        credential: newCredential,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      );
      updateAccount(refreshed);
    };
    AccountInfo info = await site.liveSite.getAccountInfo(credential: ac.credential);
    if (!info.isValid) {
      // ISS-220：刷新失败不覆盖旧 credential，只标记失效
      await updateAccount(ac.copyWith(
        isActive: false,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      ));
      SmartDialog.showToast('${site.name}账号失效，请重新设置');
      return false;
    }
    var resAc = ac.copyWith(
      userName: info.name,
      avatar: info.avatar,
      uid: info.uid,
      credential: info.credential,
      isActive: info.isValid,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    await updateAccount(resAc);
    site.liveSite.setSiteAttrs(resAc.credential);
    return info.isValid;
  }

  /// 凭证变化判定：先做字符串比较；两侧均为 JSON Map 时做键序无关深度比较；
  /// 非 JSON 凭证退回字符串比较。
  bool _credentialChanged(String oldC, String newC) {
    if (oldC == newC) return false;
    try {
      final o = jsonDecode(oldC);
      final n = jsonDecode(newC);
      if (o is Map && n is Map) {
        return !const DeepCollectionEquality().equals(o, n);
      }
    } catch (_) {
      // 非 JSON 凭证（普通串）走字符串比较结果
    }
    return true;
  }

  @override
  void onInit() {
    initAccount();
    super.onInit();
  }
}
