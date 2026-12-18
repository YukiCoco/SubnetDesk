// Host visitor window: lists every peer connected to this device, with a Disconnect
// button for each. It runs as the `--cm` process and stays above other windows.

import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common/widgets/subnet_ui.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/widgets/tabbar_widget.dart';
import 'package:flutter_hbb/models/chat_model.dart';
import 'package:flutter_hbb/models/cm_file_model.dart';
import 'package:flutter_hbb/utils/platform_channel.dart';
import 'package:get/get.dart';
import 'package:percent_indicator/linear_percent_indicator.dart';
import 'package:provider/provider.dart';
import 'package:window_manager/window_manager.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../common.dart';
import '../../common/widgets/chat_page.dart';
import '../../models/file_model.dart';
import '../../models/platform_model.dart';
import '../../models/server_model.dart';

class DesktopServerPage extends StatefulWidget {
  const DesktopServerPage({Key? key}) : super(key: key);

  @override
  State<DesktopServerPage> createState() => _DesktopServerPageState();
}

class _DesktopServerPageState extends State<DesktopServerPage>
    with WindowListener, AutomaticKeepAliveClientMixin {
  final tabController = gFFI.serverModel.tabController;

  _DesktopServerPageState() {
    gFFI.ffiModel.updateEventListener(gFFI.sessionId, "");
    Get.put<DesktopTabController>(tabController);
    tabController.onRemoved = (_, id) {
      onRemoveId(id);
    };
  }

  @override
  void initState() {
    windowManager.addListener(this);
    super.initState();
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  void onWindowClose() {
    // The window has no close control; it goes away by itself once every visitor has
    // left. Any other close (the window manager, a session logout) still ends the
    // sessions. On Linux a session logout closes every window in the session, which says
    // nothing about whether the operator wanted the peers gone, so it is not treated as
    // the operator's request.
    final byOperator = !isLinux;
    Future.wait([
      gFFI.serverModel.closeAll(byOperator: byOperator),
      gFFI.close(),
    ]).then((_) {
      if (isMacOS) {
        RdPlatformChannel.instance.terminate();
      } else {
        windowManager.setPreventClose(false);
        windowManager.close();
      }
    });
    super.onWindowClose();
  }

  void onRemoveId(String id) {
    if (tabController.state.value.tabs.isEmpty) {
      windowManager.close();
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: gFFI.serverModel),
        ChangeNotifierProvider.value(value: gFFI.chatModel),
      ],
      child: Consumer<ServerModel>(
        builder: (context, serverModel, child) {
          final body = Scaffold(
            backgroundColor: Theme.of(context).colorScheme.background,
            body: const _VisitorWindow(),
          );
          return isLinux
              ? buildVirtualWindowFrame(context, body)
              : workaroundWindowBorder(
                  context,
                  Container(
                    decoration: BoxDecoration(
                      border: Border.all(color: MyTheme.color(context).border!),
                    ),
                    child: body,
                  ),
                );
        },
      ),
    );
  }

  @override
  bool get wantKeepAlive => true;
}

class _VisitorWindow extends StatefulWidget {
  const _VisitorWindow();

  @override
  State<_VisitorWindow> createState() => _VisitorWindowState();
}

class _VisitorWindowState extends State<_VisitorWindow> {
  @override
  void initState() {
    super.initState();
    final serverModel = gFFI.serverModel;
    serverModel.tabController.onSelected = (clientIdStr) {
      final clientId = int.tryParse(clientIdStr);
      if (clientId == null) return;
      final client = serverModel.clients.firstWhereOrNull(
        (e) => e.id == clientId,
      );
      if (client == null) return;
      gFFI.chatModel.changeCurrentKey(MessageKey(client.peerId, client.id));
      if (client.unreadChatMessageCount.value > 0) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          client.unreadChatMessageCount.value = 0;
          gFFI.chatModel.showChatPage(MessageKey(client.peerId, client.id));
        });
      }
      windowManager.setTitle(getWindowNameWithId(client.peerId));
      gFFI.cmFileModel.updateCurrentClientId(client.id);
    };
    gFFI.chatModel.isConnManager = true;
    serverModel.updateClientState();
  }

  @override
  Widget build(BuildContext context) {
    final serverModel = Provider.of<ServerModel>(context);
    final chatModel = Provider.of<ChatModel>(context);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      serverModel.fitVisitorWindow();
    });
    final showSidePage = chatModel.isShowCMSidePage;
    final collapsed = serverModel.visitorWindowCollapsed && !showSidePage;
    // The window frame can take a few pixels from the requested size; give the title
    // bar whatever height is left rather than overflowing the collapsed window.
    return LayoutBuilder(
      builder: (context, constraints) => Column(
        children: [
          SizedBox(
            height: min(constraints.maxHeight, kVisitorWindowTitleHeight),
            child: _buildTitleBar(context, serverModel, collapsed),
          ),
          if (!collapsed)
            Expanded(
              child: showSidePage
                  ? Row(
                      children: [
                        Expanded(child: _buildSidePage(serverModel)),
                        const VerticalDivider(width: 1),
                        SizedBox(
                          width: kVisitorWindowWidth - kVisitorWindowChrome,
                          child: _buildVisitorList(serverModel),
                        ),
                      ],
                    )
                  : _buildVisitorList(serverModel),
            ),
        ],
      ),
    );
  }

  Widget _buildTitleBar(
    BuildContext context,
    ServerModel serverModel,
    bool collapsed,
  ) {
    final theme = Theme.of(context);
    final active = serverModel.clients.where((c) => !c.disconnected).length;
    return Row(
      children: [
        Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanStart: (_) => windowManager.startDragging(),
            child: Row(
              children: [
                const SizedBox(width: 12),
                loadIcon(18),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    subnetText(context, '来访提示', 'Visitors'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (active > 0)
                  Container(
                    margin: const EdgeInsets.only(left: 8),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primary,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      '$active',
                      style: TextStyle(
                        color: theme.colorScheme.onPrimary,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        IconButton(
          tooltip: collapsed
              ? subnetText(context, '展开', 'Expand')
              : subnetText(context, '收起', 'Collapse'),
          onPressed: () => serverModel.setVisitorWindowCollapsed(!collapsed),
          icon: Icon(
            collapsed ? Icons.expand_more_rounded : Icons.expand_less_rounded,
            size: 20,
          ),
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints.tightFor(width: 36, height: 36),
          splashRadius: 18,
        ),
        const SizedBox(width: 4),
      ],
    );
  }

  Widget _buildVisitorList(ServerModel serverModel) {
    final clients = serverModel.clients;
    final Widget list = clients.isEmpty
        ? Center(child: Text(translate('Waiting')))
        : ListView.builder(
            padding: const EdgeInsets.only(bottom: kVisitorListBottomPadding),
            itemCount: clients.length,
            itemExtent: kVisitorRowHeight,
            itemBuilder: (context, index) => _VisitorRow(
              key: ValueKey(clients[index].id),
              client: clients[index],
              onToggleSidePage: () => _toggleSidePage(index),
            ),
          );
    // The visitor's keyboard drives this desktop too: keep its keys off these buttons.
    return ExcludeFocus(excluding: !allowRemoteCMModification(), child: list);
  }

  Widget _buildSidePage(ServerModel serverModel) {
    final selected = serverModel.tabController.state.value.selected;
    if (selected < 0 || selected >= serverModel.clients.length) {
      return const Offstage();
    }
    if (serverModel.clients[selected].type_() == ClientType.file) {
      return _FileTransferLogPage();
    }
    return ChatPage(type: ChatPageType.desktopCM);
  }

  /// Opens the chat or file-activity panel for the visitor at [index], switches the open
  /// panel to that visitor, or closes the panel if it already shows that visitor.
  Future<void> _toggleSidePage(int index) async {
    final serverModel = gFFI.serverModel;
    final chatModel = gFFI.chatModel;
    final selected = serverModel.tabController.state.value.selected;
    if (chatModel.isShowCMSidePage && selected == index) {
      await chatModel.toggleCMSidePage();
      return;
    }
    serverModel.tabController.jumpTo(index);
    if (!chatModel.isShowCMSidePage) {
      await chatModel.toggleCMSidePage();
    }
  }
}

class _VisitorRow extends StatelessWidget {
  final Client client;
  final VoidCallback onToggleSidePage;

  const _VisitorRow({
    Key? key,
    required this.client,
    required this.onToggleSidePage,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final detailStyle = TextStyle(fontSize: 12, color: theme.hintColor);
    final details = [
      if (client.peerAddress.isNotEmpty) client.peerAddress,
      _sessionLabel(context),
    ].join(' · ');
    return Container(
      margin: const EdgeInsets.fromLTRB(8, 0, 8, 6),
      padding: const EdgeInsets.only(left: 10, right: 6),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.dividerColor),
      ),
      child: Row(
        children: [
          _buildAvatar(),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  client.name.isEmpty ? client.peerAddress : client.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  details,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: detailStyle,
                ),
                const SizedBox(height: 2),
                client.disconnected
                    ? Text(
                        translate('Disconnected'),
                        style: detailStyle.copyWith(
                          color: theme.colorScheme.error,
                        ),
                      )
                    : _ConnectedTime(
                        since: client.connectedAt,
                        style: detailStyle,
                      ),
              ],
            ),
          ),
          ..._buildActions(context),
        ],
      ),
    );
  }

  String _sessionLabel(BuildContext context) {
    switch (client.type_()) {
      case ClientType.remote:
        return subnetText(context, '远程控制', 'Remote control');
      case ClientType.file:
        return translate('Transfer file');
      case ClientType.camera:
        return translate('View camera');
      case ClientType.terminal:
        return translate('Terminal');
      case ClientType.portForward:
        return '${translate('Port Forward')} ${client.portForward}';
    }
  }

  Widget _buildAvatar() {
    final fallback = Container(
      width: 36,
      height: 36,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: str2color(client.name),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        client.name.isNotEmpty
            ? client.name.characters.first.toUpperCase()
            : '?',
        style: const TextStyle(
          color: Colors.white,
          fontSize: 18,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
    return buildAvatarWidget(
          avatar: client.avatar,
          size: 36,
          borderRadius: 10,
          fallback: fallback,
        ) ??
        fallback;
  }

  List<Widget> _buildActions(BuildContext context) {
    if (client.disconnected) {
      return [
        _pillButton(context, label: translate('Close'), onPressed: _close),
      ];
    }
    final type = client.type_();
    final hasSidePage =
        type == ClientType.remote ||
        type == ClientType.file ||
        type == ClientType.camera;
    return [
      if (client.incomingVoiceCall) ...[
        _iconAction(
          icon: Icons.call_rounded,
          color: Colors.green,
          tooltip: translate('Accept'),
          onPressed: () =>
              bind.cmHandleIncomingVoiceCall(id: client.id, accept: true),
        ),
        _iconAction(
          icon: Icons.call_end_rounded,
          color: Colors.red,
          tooltip: translate('Dismiss'),
          onPressed: () =>
              bind.cmHandleIncomingVoiceCall(id: client.id, accept: false),
        ),
      ] else if (client.inVoiceCall)
        _iconAction(
          icon: Icons.call_end_rounded,
          color: Colors.red,
          tooltip: translate('Stop voice call'),
          onPressed: () => bind.cmCloseVoiceCall(id: client.id),
        ),
      if (hasSidePage)
        Stack(
          children: [
            _iconAction(
              icon: type == ClientType.file
                  ? Icons.swap_vert_rounded
                  : Icons.chat_bubble_outline_rounded,
              tooltip: type == ClientType.file
                  ? subnetText(context, '文件记录', 'File activity')
                  : translate('Chat'),
              onPressed: onToggleSidePage,
            ),
            Positioned(
              top: 2,
              right: 2,
              child: unreadMessageCountBuilder(
                client.unreadChatMessageCount,
                size: 14,
                fontSize: 9,
              ),
            ),
          ],
        ),
      const SizedBox(width: 4),
      _pillButton(
        context,
        label: translate('Disconnect'),
        danger: true,
        onPressed: () => bind.cmCloseConnection(connId: client.id),
      ),
    ];
  }

  Widget _iconAction({
    required IconData icon,
    required String tooltip,
    required VoidCallback onPressed,
    Color? color,
  }) {
    return IconButton(
      tooltip: tooltip,
      onPressed: () => checkClickTime(client.id, onPressed),
      icon: Icon(icon, size: 18, color: color),
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 32, height: 32),
      splashRadius: 16,
    );
  }

  Widget _pillButton(
    BuildContext context, {
    required String label,
    required VoidCallback onPressed,
    bool danger = false,
  }) {
    final colors = Theme.of(context).colorScheme;
    return TextButton(
      onPressed: () => checkClickTime(client.id, onPressed),
      style: TextButton.styleFrom(
        foregroundColor: danger ? Colors.white : colors.primary,
        backgroundColor: danger ? colors.error : colors.surfaceContainerHighest,
        minimumSize: const Size(0, 30),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: const StadiumBorder(),
        textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
      ),
      child: Text(label),
    );
  }

  Future<void> _close() async {
    await bind.cmRemoveDisconnectedConnection(connId: client.id);
    if (await bind.cmGetClientsLength() == 0) {
      windowManager.close();
    }
  }
}

class _ConnectedTime extends StatefulWidget {
  final DateTime since;
  final TextStyle style;

  const _ConnectedTime({required this.since, required this.style});

  @override
  State<_ConnectedTime> createState() => _ConnectedTimeState();
}

class _ConnectedTimeState extends State<_ConnectedTime> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final elapsed = DateTime.now().difference(widget.since);
    return Text(
      '${translate('Connected')} ${formatDurationToTime(elapsed)}',
      style: widget.style,
    );
  }
}

void checkClickTime(int id, Function() callback) async {
  if (allowRemoteCMModification()) {
    callback();
    return;
  }
  var clickCallbackTime = DateTime.now().millisecondsSinceEpoch;
  await bind.cmCheckClickTime(connId: id);
  Timer(const Duration(milliseconds: 120), () async {
    var d = clickCallbackTime - await bind.cmGetClickTime();
    if (d > 120) callback();
  });
}

bool allowRemoteCMModification() {
  return option2bool(
    kOptionAllowRemoteCmModification,
    bind.mainGetLocalOption(key: kOptionAllowRemoteCmModification),
  );
}

class _FileTransferLogPage extends StatefulWidget {
  _FileTransferLogPage({Key? key}) : super(key: key);

  @override
  State<_FileTransferLogPage> createState() => __FileTransferLogPageState();
}

class __FileTransferLogPageState extends State<_FileTransferLogPage> {
  @override
  Widget build(BuildContext context) {
    return statusList();
  }

  Widget generateCard(Widget child) {
    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        borderRadius: BorderRadius.all(Radius.circular(15.0)),
      ),
      child: child,
    );
  }

  iconLabel(CmFileLog item) {
    switch (item.action) {
      case CmFileAction.none:
        return Container();
      case CmFileAction.localToRemote:
      case CmFileAction.remoteToLocal:
        return Column(
          children: [
            Transform.rotate(
              angle: item.action == CmFileAction.remoteToLocal ? 0 : pi,
              child: SvgPicture.asset(
                "assets/arrow.svg",
                colorFilter: svgColor(Theme.of(context).tabBarTheme.labelColor),
              ),
            ),
            Text(
              item.action == CmFileAction.remoteToLocal
                  ? translate('Send')
                  : translate('Receive'),
            ),
          ],
        );
      case CmFileAction.remove:
        return Column(
          children: [
            Icon(Icons.delete, color: Theme.of(context).tabBarTheme.labelColor),
            Text(translate('Delete')),
          ],
        );
      case CmFileAction.createDir:
        return Column(
          children: [
            Icon(
              Icons.create_new_folder,
              color: Theme.of(context).tabBarTheme.labelColor,
            ),
            Text(translate('Create Folder')),
          ],
        );
      case CmFileAction.rename:
        return Column(
          children: [
            Icon(
              Icons.drive_file_move_outlined,
              color: Theme.of(context).tabBarTheme.labelColor,
            ),
            Text(translate('Rename')),
          ],
        );
    }
  }

  Widget statusList() {
    return PreferredSize(
      preferredSize: const Size(200, double.infinity),
      child: Container(
        padding: const EdgeInsets.all(12.0),
        child: Obx(() {
          final jobTable = gFFI.cmFileModel.currentJobTable;
          statusListView(List<CmFileLog> jobs) => ListView.builder(
            controller: ScrollController(),
            itemBuilder: (BuildContext context, int index) {
              final item = jobs[index];
              return Padding(
                padding: const EdgeInsets.only(bottom: 5),
                child: generateCard(
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          SizedBox(
                            width: 50,
                            child: iconLabel(item),
                          ).paddingOnly(left: 15),
                          const SizedBox(width: 16.0),
                          Expanded(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  item.fileName,
                                ).paddingSymmetric(vertical: 10),
                                if (item.totalSize > 0)
                                  Text(
                                    '${translate("Total")} ${readableFileSize(item.totalSize.toDouble())}',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: MyTheme.darkGray,
                                    ),
                                  ),
                                if (item.totalSize > 0)
                                  Offstage(
                                    offstage: item.state != JobState.inProgress,
                                    child: Text(
                                      '${translate("Speed")} ${readableFileSize(item.speed)}/s',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: MyTheme.darkGray,
                                      ),
                                    ),
                                  ),
                                Offstage(
                                  offstage:
                                      !(item.isTransfer() &&
                                          item.state != JobState.inProgress),
                                  child: Text(
                                    translate(item.display()),
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: MyTheme.darkGray,
                                    ),
                                  ),
                                ),
                                if (item.totalSize > 0)
                                  Offstage(
                                    offstage: item.state != JobState.inProgress,
                                    child: LinearPercentIndicator(
                                      padding: EdgeInsets.only(right: 15),
                                      animateFromLastPercent: true,
                                      center: Text(
                                        '${(item.finishedSize / item.totalSize * 100).toStringAsFixed(0)}%',
                                      ),
                                      barRadius: Radius.circular(15),
                                      percent:
                                          item.finishedSize / item.totalSize,
                                      progressColor: MyTheme.accent,
                                      backgroundColor: Theme.of(
                                        context,
                                      ).hoverColor,
                                      lineHeight: kDesktopFileTransferRowHeight,
                                    ).paddingSymmetric(vertical: 15),
                                  ),
                              ],
                            ),
                          ),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [],
                          ),
                        ],
                      ),
                    ],
                  ).paddingSymmetric(vertical: 10),
                ),
              );
            },
            itemCount: jobTable.length,
          );

          return jobTable.isEmpty
              ? generateCard(
                  Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        SvgPicture.asset(
                          "assets/transfer.svg",
                          colorFilter: svgColor(
                            Theme.of(context).tabBarTheme.labelColor,
                          ),
                          height: 40,
                        ).paddingOnly(bottom: 10),
                        Text(
                          translate("No transfers in progress"),
                          textAlign: TextAlign.center,
                          textScaler: TextScaler.linear(1.20),
                          style: TextStyle(
                            color: Theme.of(context).tabBarTheme.labelColor,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              : statusListView(jobTable);
        }),
      ),
    );
  }
}
