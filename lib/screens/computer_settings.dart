import '../widgets/connection_input_dialog.dart';
import 'package:flutter/material.dart';

import '../app_controller.dart';
import '../services/computer_service.dart';
import '../services/platform_bridge.dart';
import 'backup_manager.dart';
import 'publication_manager.dart';
import '../widgets/account_sync_banner.dart';
import 'map_settings.dart';

class ComputerSettings extends StatefulWidget {
  const ComputerSettings({super.key, required this.controller});
  final AppController controller;
  @override
  State<ComputerSettings> createState() => _ComputerSettingsState();
}

class _ComputerSettingsState extends State<ComputerSettings> {
  @override
  void initState() {
    super.initState();
    widget.controller.refreshServiceEntrances();
  }

  late final _address = TextEditingController(
    text:
        widget.controller.computer?.baseUrl ??
        widget.controller.savedServiceAddress,
  );
  late final _name = TextEditingController(
    text: widget.controller.computer?.name,
  );
  final _password = TextEditingController();
  final _invite = TextEditingController();
  bool _registering = false;
  bool _busy = false;
  int _selectionRevision = 0;
  String? _message;
  Future<void> _changeAddress() async {
    final value = await showDialog<String>(
      context: context,
      builder: (_) => ConnectionInputDialog(
        title: '添加或修改服务地址',
        message: '用于同一 NAS 的内外网入口。验证成功后切换，本机路线、照片和账号保留；失败时继续保留原连接。',
        label: '迹忆服务地址',
        confirm: widget.controller.computer == null ? '记住地址' : '验证并切换',
        initialValue:
            widget.controller.computer?.baseUrl ??
            widget.controller.savedServiceAddress,
      ),
    );
    if (value == null || !mounted) return;
    if (widget.controller.computer == null) {
      try {
        await widget.controller.saveServiceAddressPreference(value);
        if (mounted) {
          setState(() {
            _address.text = widget.controller.savedServiceAddress;
            _message = '地址已记住，下次只需填写用户名和密码。';
          });
        }
      } catch (error) {
        if (mounted) setState(() => _message = error.toString());
      }
      return;
    }
    await _switchAddress(value);
  }

  Future<String?> _askPassword() => showDialog<String>(
    context: context,
    builder: (_) => ConnectionInputDialog(
      title: '重新验证当前账号',
      message:
          '当前账号：${widget.controller.computer?.name ?? ""}。只更新登录凭据，保留本机路线、照片和未同步内容。',
      label: '当前账号密码',
      confirm: '验证并保留记录',
      password: true,
    ),
  );

  Future<void> _switchAddress(String value, {bool renew = false}) async {
    setState(() {
      _busy = true;
      _message = '正在连接，全部本机记录会保留…';
    });
    try {
      if (renew) {
        final password = await _askPassword();
        if (password == null) {
          if (mounted) setState(() => _message = '已取消验证，本机内容保留。');
          return;
        }
        await widget.controller.renewServiceLogin(value, password);
      } else {
        try {
          await widget.controller.changeServiceAddress(value);
        } on ServiceResponseException catch (error) {
          if (error.statusCode != 401 || !mounted) rethrow;
          final password = await _askPassword();
          if (password == null) {
            if (mounted) setState(() => _message = '凭据已过期，本机内容保留；稍后可重新验证。');
            return;
          }
          await widget.controller.renewServiceLogin(value, password);
        }
      }
      if (mounted) {
        setState(() {
          _address.text = widget.controller.computer!.baseUrl;
          _message = '已连接，本机记录、照片和账号已保留，可继续同步。';
        });
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _message = error.toString().replaceFirst('Bad state: ', ''),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _selectionRevision++;
        });
      }
    }
  }

  Future<void> _logoutAccount() async {
    try {
      await widget.controller.logout();
    } catch (error) {
      if (!mounted ||
          widget.controller.pendingFavoritesCount == 0 ||
          widget.controller.accountSyncing ||
          widget.controller.transferring) {
        rethrow;
      }
      final discard = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('还有收藏未同步'),
          content: Text(
            '还有 ${widget.controller.pendingFavoritesCount} 项收藏变更没有保存到 NAS。可保留数据，联网后重试；如果仍然退出，这些未同步的变更会被清空。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('保留并稍后重试'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('清空并退出'),
            ),
          ],
        ),
      );
      if (discard != true) throw StateError('已保留未同步收藏，请联网后重试退出。');
      await widget.controller.logout(discardUnsyncedFavorites: true);
    }
  }

  Future<void> _connect() async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final connection = await ComputerService.signIn(
        address: _address.text,
        name: _name.text,
        password: _password.text,
        invite: _registering ? _invite.text : null,
      );
      await widget.controller.setComputer(connection);
      _password.clear();
      if (mounted) setState(() => _message = '登录成功，正在自动恢复备份并同步收藏；可继续浏览 App。');
    } catch (error) {
      if (mounted) {
        setState(
          () => _message = error.toString().replaceFirst(
            RegExp(r'^(FormatException|HttpException): '),
            '',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.controller,
    builder: (context, _) => _build(context),
  );

  Widget _build(BuildContext context) {
    final connected = widget.controller.computer;
    return Scaffold(
      appBar: AppBar(title: const Text('连接电脑／NAS')),
      body: ListView(
        padding: const EdgeInsets.all(22),
        children: [
          const Icon(Icons.home_outlined, size: 44, color: Color(0xFF406647)),
          const SizedBox(height: 16),
          Text(
            connected == null ? '把记忆放在自己的电脑' : '已连接 ${connected.name} 的电脑相册',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 10),
          const Text(
            '在电脑或 NAS 部署迹忆服务并设置账号。同一 Wi-Fi 下填写迹忆服务地址；外网填写可直接访问该服务的 HTTPS 地址，飞牛管理页面地址不能代替迹忆服务地址。',
          ),
          const SizedBox(height: 18),
          if (_busy && connected == null)
            const Column(
              children: [
                LinearProgressIndicator(),
                SizedBox(height: 8),
                Text('正在连接账号，请稍候…', style: TextStyle(fontSize: 12)),
              ],
            ),
          AccountSyncBanner(controller: widget.controller),
          OutlinedButton.icon(
            onPressed: () => Navigator.of(
              context,
            ).push(MaterialPageRoute(builder: (_) => const MapSettings())),
            icon: const Icon(Icons.map_outlined),
            label: const Text('地图配置'),
          ),
          const SizedBox(height: 12),
          if (widget.controller.serviceEndpoints.isNotEmpty) ...[
            DropdownButtonFormField<String>(
              key: ValueKey(
                '${connected?.baseUrl ?? widget.controller.savedServiceAddress}-${widget.controller.serviceEndpoints.length}-$_selectionRevision',
              ),
              initialValue:
                  connected?.baseUrl ?? widget.controller.savedServiceAddress,
              isExpanded: true,
              decoration: const InputDecoration(labelText: '服务器入口'),
              items: widget.controller.serviceEndpoints
                  .map(
                    (e) => DropdownMenuItem(
                      value: e.address,
                      child: Text(
                        '${e.label} · ${e.address}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  )
                  .toList(),
              onChanged: _busy
                  ? null
                  : (value) async {
                      if (value == null) return;
                      if (connected != null) {
                        await _switchAddress(value);
                      } else {
                        await widget.controller.saveServiceAddressPreference(
                          value,
                        );
                        if (mounted) setState(() => _address.text = value);
                      }
                    },
            ),
            TextButton.icon(
              onPressed: _busy ? null : _changeAddress,
              icon: const Icon(Icons.add_link),
              label: const Text('添加／修改服务地址'),
            ),
            SelectableText(
              connected?.baseUrl ?? widget.controller.savedServiceAddress,
              style: const TextStyle(fontSize: 12),
            ),
            if (widget.controller.serviceEndpoints.any(
              (e) => e.address != connected?.baseUrl,
            ))
              Align(
                alignment: Alignment.centerLeft,
                child: PopupMenuButton<String>(
                  enabled: !_busy,
                  tooltip: '删除不再使用的服务器地址',
                  itemBuilder: (_) => widget.controller.serviceEndpoints
                      .where((e) => e.address != connected?.baseUrl)
                      .map(
                        (e) => PopupMenuItem(
                          value: e.address,
                          child: Row(
                            children: [
                              const Icon(Icons.delete_outline, size: 18),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  e.address,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                      .toList(),
                  onSelected: (address) async {
                    final confirmed = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: const Text('删除这个服务器地址？'),
                        content: Text(
                          '$address\n只从本机地址列表中移除，不会删除服务器上的记录。若服务器仍会提供这个旧地址，迹忆也会记住你的删除选择。',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(ctx, false),
                            child: const Text('取消'),
                          ),
                          FilledButton(
                            onPressed: () => Navigator.pop(ctx, true),
                            child: const Text('删除地址'),
                          ),
                        ],
                      ),
                    );
                    if (confirmed != true || !mounted) return;
                    await widget.controller.forgetServiceAddress(address);
                    if (mounted) {
                      setState(() {
                        _address.text = widget.controller.savedServiceAddress;
                        _message = '旧地址已删除，账号和记录保留。';
                      });
                    }
                  },
                  child: const Padding(
                    padding: EdgeInsets.symmetric(vertical: 10, horizontal: 12),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.delete_outline, size: 18),
                        SizedBox(width: 6),
                        Text('删除旧地址'),
                      ],
                    ),
                  ),
                ),
              ),
            const Text(
              '地址会记住。内外网入口应指向同一台 NAS；切换不退出、不删除本机内容。',
              style: TextStyle(fontSize: 12),
            ),
            if (_busy) const LinearProgressIndicator(),
          ],
          if (connected == null) ...[
            if (widget.controller.logoutPending)
              FilledButton(
                onPressed: _busy
                    ? null
                    : () async {
                        setState(() => _busy = true);
                        try {
                          await widget.controller.logout();
                          if (mounted) {
                            setState(() => _message = '本机数据已清理，可以重新登录。');
                          }
                        } catch (_) {
                          if (mounted) setState(() => _message = '暂时未能清理，请重试。');
                        } finally {
                          if (mounted) setState(() => _busy = false);
                        }
                      },
                child: const Text('重试清理本机数据'),
              ),
            if (widget.controller.serviceEndpoints.isEmpty)
              TextField(
                controller: _address,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: '迹忆服务地址',
                  hintText: 'http://192.168.1.8:8788',
                ),
              ),
            const SizedBox(height: 12),
            TextField(
              controller: _name,
              decoration: const InputDecoration(labelText: '用户名'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _password,
              obscureText: true,
              autocorrect: false,
              decoration: const InputDecoration(labelText: '密码（至少 8 位）'),
            ),
            if (_registering) ...[
              const SizedBox(height: 12),
              TextField(
                controller: _invite,
                autocorrect: false,
                decoration: const InputDecoration(
                  labelText: '管理员提供的邀请码',
                  helperText: '服务地址须与邀请信息一致；也可粘贴整段邀请信息。',
                  helperMaxLines: 2,
                ),
              ),
            ],
            const SizedBox(height: 20),
            FilledButton(
              onPressed: _busy ? null : _connect,
              child: Text(
                _busy
                    ? '正在连接…'
                    : _registering
                    ? '加入并连接'
                    : '登录并连接',
              ),
            ),
            TextButton(
              onPressed: _busy
                  ? null
                  : () => setState(() => _registering = !_registering),
              child: Text(_registering ? '已有账号，返回登录' : '使用邀请码加入小圈子'),
            ),
          ] else ...[
            if (widget.controller.serviceEndpoints.isEmpty)
              TextButton.icon(
                onPressed: _busy ? null : _changeAddress,
                icon: const Icon(Icons.add_link),
                label: const Text('添加服务地址 · 保留本机记录'),
              ),
            TextButton.icon(
              onPressed: _busy
                  ? null
                  : () => _switchAddress(connected.baseUrl, renew: true),
              icon: const Icon(Icons.verified_user_outlined),
              label: const Text('重新验证当前账号 · 保留记录'),
            ),
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => BackupManager(controller: widget.controller),
                ),
              ),
              icon: const Icon(Icons.backup_outlined),
              label: const Text('备份与恢复'),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) =>
                      PublicationManager(controller: widget.controller),
                ),
              ),
              icon: const Icon(Icons.manage_accounts_outlined),
              label: const Text('发布与分享管理'),
            ),
            const SizedBox(height: 8),
            FilledButton.tonal(
              onPressed: () async {
                try {
                  await PlatformBridge.openUrl(connected.baseUrl);
                } catch (_) {
                  if (mounted) {
                    setState(() => _message = '暂时无法打开浏览器，请手动访问电脑地址。');
                  }
                }
              },
              child: const Text('打开电脑相册与分享管理'),
            ),
            TextButton(
              onPressed: _busy
                  ? null
                  : () async {
                      final confirmed = await showDialog<bool>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: const Text('退出电脑账号？'),
                          content: const Text(
                            '退出会结束当前徒步，并清空本机记录、照片、收藏与下载。NAS 上的备份和已发布内容保留。未备份的内容将无法恢复，请先确认已保存。',
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(ctx, false),
                              child: const Text('取消'),
                            ),
                            FilledButton(
                              onPressed: () => Navigator.pop(ctx, true),
                              child: const Text('退出账号'),
                            ),
                          ],
                        ),
                      );
                      if (confirmed != true || !mounted) return;
                      setState(() => _busy = true);
                      try {
                        await _logoutAccount();
                        _name.clear();
                        _password.clear();
                        _invite.clear();
                        if (context.mounted) {
                          final messenger = ScaffoldMessenger.of(context);
                          Navigator.of(context).popUntil((r) => r.isFirst);
                          messenger.showSnackBar(
                            const SnackBar(
                              content: Text('已退出并清空本机数据，NAS 备份保留。'),
                            ),
                          );
                        }
                      } catch (error) {
                        if (mounted) {
                          setState(
                            () => _message =
                                '退出未完成：${error.toString().replaceFirst("Bad state: ", "")}',
                          );
                        }
                      } finally {
                        if (mounted) setState(() => _busy = false);
                      }
                    },
              child: const Text('退出电脑账号'),
            ),
          ],
          if (_message != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 18),
              child: Text(_message!),
            ),
          const Divider(height: 32),
          const Text(
            '私人备份与分享分开操作。备份会保存完整原始路线、文字和照片；生成链接只上传本次选中的分享副本。局域网链接只有能访问电脑的设备可打开，微信外网分享还需配置 HTTPS 入口。',
            style: TextStyle(
              fontSize: 12,
              height: 1.8,
              color: Color(0xFF69776D),
            ),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _address.dispose();
    _name.dispose();
    _password.dispose();
    _invite.dispose();
    super.dispose();
  }
}
