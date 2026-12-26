part of 'app_sync_service.dart';

enum AddDeviceStage { preparing, waiting, connecting, done, failed }

/// 已连接设备上的一次"添加设备"：生成加入链接，等新设备打开后完成配对。
///
/// 持有链接即视为授权，与当面扫码配对相同；链接 10 分钟内有效且只能用一次。
class AddDeviceSession extends ChangeNotifier {
  AddDeviceSession._(this._service);
  final AppSyncService _service;
  AddDeviceStage _stage = AddDeviceStage.preparing;
  DeviceJoinLink? _link;
  DateTime? _expiresAt;
  String? _error, _joinedDevice;
  bool _cancelled = false;
  bool _receiptPending = false;
  bool _receiptFailed = false;
  GatewayMailbox? _mailbox;
  String? _openedVault;

  AddDeviceStage get stage => _stage;
  DeviceJoinLink? get link => _link;
  DateTime? get expiresAt => _expiresAt;
  String? get error => _error;
  String? get joinedDevice => _joinedDevice;
  bool get receiptPending => _receiptPending;
  bool get receiptFailed => _receiptFailed;
  bool get active =>
      !_cancelled && _stage != AddDeviceStage.done && _stage != AddDeviceStage.failed;

  void _set(AddDeviceStage stage) {
    if (_cancelled) return;
    _stage = stage;
    notifyListeners();
  }

  void _check() {
    if (_cancelled || _service._closed) throw StateError('已取消');
  }

  Future<void> _start() async {
    final service = _service;
    try {
      service._requirePrepared();
      service._requireNormalMode();
      final origin = await service.gatewayOrigin();
      if (origin == null || !service.canSync) {
        throw const FormatException('请先连接同步服务器');
      }
      final invitation = await service.createInvitation();
      _check();
      final payload = Map<String, Object?>.of(invitation.toQrPayload());
      final link = DeviceJoinLink.create(origin, payload.remove('secret')! as String);
      final mailbox = _mailbox = GatewayMailbox(origin, link.mailbox);
      final vault = service.relayVaultId!;
      await mailbox.open(vault: vault, device: service.identity!.deviceId,
          signer: service._local!.keys.signer, invitation: jsonEncode(payload));
      _openedVault = vault;
      _check();
      _link = link;
      _expiresAt = invitation.expiresAt;
      _set(AddDeviceStage.waiting);
      final deadline = invitation.expiresAt;
      bool cancelled() => _cancelled || service._closed;
      final response = await mailbox.waitFor('response', deadline: deadline, cancelled: cancelled);
      _set(AddDeviceStage.connecting);
      final session = await service.acceptResponse(response);
      final guest = session.response.transcript.responder;
      if (guest.deviceId == service.identity!.deviceId) {
        throw const FormatException('请在另一台设备上打开加入链接');
      }
      // 新设备持有一次性秘密即为授权，与扫描配对二维码一致。
      await mailbox.write('host', await session.confirmShortCode(session.shortCode));
      await session.acceptConfirmation(
          await mailbox.waitFor('guest', deadline: deadline, cancelled: cancelled));
      _check();
      final grant = await service.finishHost(session);
      if (grant['hosted_invite'] is! String) throw StateError('同步服务器授权生成失败');
      await mailbox.write('grant', grant);
      _joinedDevice = guest.deviceId;
      _receiptPending = true;
      // 即使关闭自动同步，也尽力将新成员控制记录推送到网关，避免对端接收失败。
      if (service.automaticEnabled) {
        service._automatic?.request();
      } else {
        unawaited(service.syncRelay().then<void>((_) {}, onError: (Object _) {}));
      }
      _set(AddDeviceStage.done);
      try {
        final done = await mailbox.waitFor('done',
            deadline: DateTime.now().toUtc().add(const Duration(minutes: 3)), cancelled: cancelled);
        _receiptPending = false;
        if (done['ok'] != true && !_cancelled) {
          _receiptFailed = true;
          _error = '新设备已完成配对，但登记同步服务器失败，请在新设备上点「重试连接」';
        }
        if (!_cancelled) notifyListeners();
      } catch (_) {
        if (!_cancelled) {
          _receiptPending = false;
          notifyListeners();
        }
      }
      service._automatic?.request();
    } catch (error) {
      if (_cancelled) return;
      _error = error is FormatException
          ? error.message
          : error is SocketException || error is TimeoutException || error is HttpException
          ? '无法连接同步服务器，请检查网络后重试'
          : '添加设备未完成，请重新生成加入链接';
      _set(AddDeviceStage.failed);
    } finally {
      _mailbox?.close();
    }
  }

  void cancel() {
    if (_cancelled) return;
    final unfinished = active;
    _cancelled = true;
    final mailbox = _mailbox;
    final vault = _openedVault;
    final local = _service._local;
    if (unfinished && mailbox != null && vault != null && local != null) {
      // 尽力通知网关立即释放临时配对信箱，避免重开 4 次撞上限。
      unawaited(mailbox
          .closeBox(vault: vault, device: local.keys.deviceId, signer: local.keys.signer)
          .catchError((Object _) {})
          .whenComplete(mailbox.close));
    } else {
      mailbox?.close();
    }
    if (unfinished) _service.cancelPairing();
    if (identical(_service._joining, this)) _service._joining = null;
  }
}

extension _AppSyncJoin on AppSyncService {
  Future<void> _joinWithLink(String text, void Function(String step)? onProgress,
      bool Function()? cancelled, bool leaveCurrentVault) async {
    final link = DeviceJoinLink.parse(text);
    bool stopped() => _closed || (cancelled?.call() ?? false);
    void step(String message) {
      if (!stopped()) onProgress?.call(message);
    }
    step('正在读取加入链接');
    if (!prepared) await prepare(AppSyncService._defaultDeviceName());
    _requireNormalMode();
    final mailbox = GatewayMailbox(link.origin, link.mailbox);
    try {
      final slots = await mailbox.read();
      final raw = slots?['invitation'];
      if (raw is! Map<String, Object?>) {
        throw const FormatException('加入链接已过期或已被使用，请在已连接的设备上重新生成');
      }
      final payload = {...raw, 'secret': link.secret};
      final vault = payload['vault_id'];
      final reconnect = hasVault && vault == relayVaultId;
      if (hasVault && !reconnect) {
        if (!leaveCurrentVault && !await _isSoloVault()) {
          throw VaultSwitchRequired(await _vaultSummary());
        }
        // 先验证邀请签名和有效期，再退出本机原有的空间；便签数据不受影响。
        await PairingInvitation.fromQr(payload);
        step('正在退出本机原有的同步空间');
        await _leaveVault();
      }
      if (reconnect && await gatewayOrigin() == link.origin) return;
      final session = await respondToInvitation(payload);
      final host = session.response.transcript.initiator;
      if (host.deviceId == identity!.deviceId) {
        throw const FormatException('请在另一台设备上打开加入链接');
      }
      if (reconnect && !_sameMember(_authorize(relayVaultId!, host.deviceId), host)) {
        throw const FormatException('链接来自不在本资料库中的设备');
      }
      final deadline = session.response.transcript.expiresAt;
      await mailbox.write('response', session.response.toJson());
      step('等待已连接设备确认');
      await session.acceptConfirmation(
          await mailbox.waitFor('host', deadline: deadline, cancelled: stopped));
      await mailbox.write('guest', await session.confirmShortCode(session.shortCode));
      final grant = await mailbox.waitFor('grant', deadline: deadline, cancelled: stopped);
      step('正在接收资料库密钥');
      if (reconnect) {
        final invite = grant['hosted_invite'];
        if (invite is! String) throw const FormatException('已连接设备没有提供同步服务器授权');
        await _rememberHostedGrant(invite, host);
      } else {
        await _finishGuest(session, grant);
      }
      final pending = await pendingHostedInvite();
      if (pending == null) throw const FormatException('已连接设备没有提供同步服务器授权');
      step('正在连接同步服务器');
      try {
        await enableHosted(pending);
      } catch (_) {
        try { await mailbox.write('done', {'ok': false}); } catch (_) {}
        rethrow;
      }
      try { await mailbox.write('done', {'ok': true}); } catch (_) {}
    } finally {
      mailbox.close();
    }
  }

  /// 本机自建、没有其他成员、也从未连接过服务器的空间：退出它不会影响任何其他设备，无需确认。
  Future<bool> _isSoloVault() async =>
      hasVault && !_requiresNewIdentity && !hasMembershipConflict && verifiedPeers.isEmpty &&
      (await _relaySetting()).isEmpty && await pendingHostedInvite() == null;

  /// 说明原空间里有什么，供用户决定是否切换。
  Future<List<String>> _vaultSummary() async {
    final reasons = <String>[];
    final peers = verifiedPeers.length;
    if (peers > 0) reasons.add('原空间里还有 $peers 台其他设备（它们不受影响，之后可在它们上面撤销本机）');
    final relay = await _relaySetting();
    if (relay.startsWith('gateway+')) {
      reasons.add('原空间连接着同步服务器 ${Uri.tryParse(relay.substring(8))?.authority ?? relay.substring(8)}');
    } else if (relay.isNotEmpty) {
      reasons.add('原空间保存了旧版的节点地址 ${Uri.tryParse(relay)?.authority ?? relay}');
    }
    if (await pendingHostedInvite() != null) reasons.add('原空间有一次未完成的服务器登记');
    if (hasMembershipConflict) reasons.add('原空间的成员记录有冲突');
    if (reasons.isEmpty) reasons.add('本机已加入另一个同步空间');
    return reasons;
  }

  /// 退出当前空间：先记下"正在退出"，中途中断时下次启动会自动完成，不会卡在半退出状态。
  Future<void> _leaveVault() => _run(() async {
    _requirePrepared();
    _requireNormalMode();
    if (!hasVault) return;
    final local = _local!, vault = relayVaultId!, pending = _pendingKey;
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setBool(AppSyncService._leavingKey, true)) throw StateError('退出状态保存失败');
    _automatic?.suspend();
    await _runtime?.stop();
    _runtime = null;
    await _controller?.stop();
    await _membershipChanges?.cancel();
    _controller = null;
    _membershipChanges = null;
    _baselineReady = false;
    _listeningPort = null;
    _paused = false;
    await prefs.remove('sync.relay.$vault');
    if (pending != null) await secrets.delete(pending);
    await secrets.delete('sync.gateway.newVault.${local.keys.deviceId}');
    _automaticEndpoint = '';
    _relayMessages.remove(vault);
    _relaySettingsRevision++;
    _lastRound = null;
    await _prepare(local.identity.name);
    if (hasVault) throw StateError('退出原同步空间失败');
  });

  Future<void> _finishLeave(LocalDeviceIdentity local) async {
    final prefs = await SharedPreferences.getInstance();
    final restoring = db.raw.select('SELECT requires_new_identity FROM sync_local WHERE id=1')
        .single['requires_new_identity'] == 1;
    if (!restoring) {
      db.leaveSyncVault();
      await _membershipStore(local).discard();
      if (await root.exists()) await root.delete(recursive: true);
      await root.create(recursive: true);
    }
    if (!await prefs.remove(AppSyncService._leavingKey)) throw StateError('退出状态保存失败');
  }
}

/// 加入新空间前需要用户确认退出本机当前所在的空间。
class VaultSwitchRequired implements Exception {
  const VaultSwitchRequired(this.reasons);
  final List<String> reasons;
  @override
  String toString() => '这台设备已在另一个同步空间里：${reasons.join('；')}';
}
