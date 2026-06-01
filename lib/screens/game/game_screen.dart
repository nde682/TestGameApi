import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../data/models/game_room.dart';
import '../../providers/game_provider.dart';
import 'board_painter.dart';

class GameScreen extends StatefulWidget {
  const GameScreen({Key? key}) : super(key: key);

  @override
  State<GameScreen> createState() => _GameScreenState();
}

class _GameScreenState extends State<GameScreen>
    with SingleTickerProviderStateMixin {
  final TransformationController _transformationController =
      TransformationController();

  final int boardSize = 40;
  final double cellSize = 35.0;

  StreamSubscription? _chatSubscription;
  StreamSubscription? _alertSubscription; // ← Thay _kickSubscription
  final TextEditingController _chatController = TextEditingController();

  String? _myChatMsg;
  String? _opponentChatMsg;
  Timer? _myChatTimer;
  Timer? _opponentChatTimer;

  Timer? _turnTimer;
  int _secondsLeft = 120;
  String? _lastTurn;
  String? _lastStatus;

  // Flag duy nhất kiểm soát việc thoát — set true trước khi navigate
  bool _isExiting = false;

  @override
  void initState() {
    super.initState();
    final provider = Provider.of<GameProvider>(context, listen: false);

    provider.addListener(_onProviderUpdate);

    // ✅ Lắng nghe alertStream để bắt kick trực tiếp từ server
    // Provider đã add 'Bạn đã bị chủ phòng đuổi ra ngoài!' vào alertStream
    // khi nhận PLAYER_KICKED và _currentRoom được set null
    _alertSubscription = provider.alertStream.listen((msg) {
      if (!mounted || _isExiting) return;
      if (msg.contains('bị chủ phòng') || msg.contains('bị kích') || msg.contains('mời ra ngoài')) {
        // Bị kick → thoát ngay, không cần thêm snack bar vì _exitToLobby sẽ hiển thị
        _exitToLobby(message: msg);
      }
    });

    // Lắng nghe chat
    _chatSubscription = provider.chatStream.listen((msgPayload) {
      if (!mounted) return;
      final String senderId = msgPayload['senderId']?.toString() ?? '';
      final String text = msgPayload['text']?.toString() ?? '';
      final String myId = provider.currentUserId?.toString() ?? '';

      setState(() {
        if (senderId == myId) {
          _myChatMsg = text;
          _myChatTimer?.cancel();
          _myChatTimer = Timer(const Duration(seconds: 3), () {
            if (mounted) setState(() => _myChatMsg = null);
          });
        } else {
          _opponentChatMsg = text;
          _opponentChatTimer?.cancel();
          _opponentChatTimer = Timer(const Duration(seconds: 3), () {
            if (mounted) setState(() => _opponentChatMsg = null);
          });
        }
      });
    });

    // Căn giữa bàn cờ
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final double boardPixelSize = boardSize * cellSize;
      final screenWidth = MediaQuery.of(context).size.width;
      final screenHeight = MediaQuery.of(context).size.height;
      _transformationController.value = Matrix4.identity()
        ..translate(
          -(boardPixelSize - screenWidth) / 2,
          -(boardPixelSize - screenHeight) / 2,
        );
    });
  }

  @override
  void dispose() {
    try {
      Provider.of<GameProvider>(context, listen: false)
          .removeListener(_onProviderUpdate);
    } catch (_) {}
    _chatSubscription?.cancel();
    _alertSubscription?.cancel();
    _turnTimer?.cancel();
    _myChatTimer?.cancel();
    _opponentChatTimer?.cancel();
    _chatController.dispose();
    _transformationController.dispose();
    super.dispose();
  }

  // ============================================================
  // CORE: Thoát về Lobby — chỉ chạy 1 lần duy nhất
  // ============================================================
  void _exitToLobby({String? message}) {
    // Guard: nếu đã đang thoát rồi thì bỏ qua hoàn toàn
    if (_isExiting) return;
    _isExiting = true;
    _turnTimer?.cancel();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;

      // ✅ Pop về LobbyScreen đang có trong stack — không tạo mới
      // Tránh crash 'widget unmounted' khi LobbyScreen cũ vẫn còn trong stack
      Navigator.of(context).pop();

      if (message != null && message.isNotEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(message),
            backgroundColor: Colors.redAccent,
            duration: const Duration(seconds: 3),
          ),
        );
      }
    });
  }

  // ============================================================
  // PROVIDER LISTENER
  // ============================================================
  void _onProviderUpdate() {
    if (!mounted || _isExiting) return;

    final provider = Provider.of<GameProvider>(context, listen: false);
    final room = provider.currentRoom;
    final myId = provider.currentUserId ?? '';

    // currentRoom = null có thể do:
    // 1. Bị kick → _alertSubscription đã bắt và gọi _exitToLobby rồi
    // 2. Tự rời phòng qua _handleLeave → _isExiting = true rồi
    // Nên ở đây KHÔNG cần xử lý thêm khi room == null
    if (room == null) return;

    // Kiểm tra mình còn trong phòng không
    final bool iAmInRoom = room.players.any((p) => p.username == myId);
    if (!iAmInRoom) {
      // Trường hợp phòng vẫn tồn tại nhưng mình không còn trong danh sách
      // (edge case: server update room trước khi set currentRoom = null)
      _exitToLobby(message: 'Bạn đã bị kích ra khỏi phòng!');
      return;
    }

    // Xử lý timer lượt
    if (room.status == 'PLAYING') {
      if (room.currentTurn != _lastTurn) {
        _lastTurn = room.currentTurn;
        _resetTurnTimer();
      }
    } else {
      _turnTimer?.cancel();
      _turnTimer = null;
      _lastTurn = null;
    }

    // Xử lý game over
    if (room.status == 'FINISHED' && _lastStatus != 'FINISHED') {
      _lastStatus = 'FINISHED';
      _turnTimer?.cancel();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _showGameResultDialog(room, myId);
      });
    }

    if (room.status != 'FINISHED') {
      _lastStatus = room.status;
    }
  }

  void _resetTurnTimer() {
    _turnTimer?.cancel();
    setState(() => _secondsLeft = 120);
    _turnTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_secondsLeft > 0) {
        setState(() => _secondsLeft--);
      } else {
        timer.cancel();
      }
    });
  }

  void _showGameResultDialog(GameRoom room, String? myId) {
    final bool isDraw =
        room.winner == null || room.winner!.isEmpty || room.winner == 'DRAW';
    final bool isWin = !isDraw && room.winner == myId;

    final String title;
    final String content;
    final Color titleColor;

    if (isDraw) {
      title = 'HÒA CỜ! 🤝';
      content = 'Trận đấu diễn ra vô cùng kịch tính, bất phân thắng bại!';
      titleColor = Colors.orangeAccent;
    } else if (isWin) {
      title = 'CHIẾN THẮNG! 🏆';
      content = 'Chúc mừng bạn xuất sắc đánh bại đối thủ!';
      titleColor = Colors.greenAccent;
    } else {
      title = 'THẤT BẠI! 😢';
      content = 'Rất tiếc! Bạn đã thua trận này, hãy phục thù nhé.';
      titleColor = Colors.redAccent;
    }

    showDialog(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF252540),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
        title: Text(title,
            style: TextStyle(
                color: titleColor, fontWeight: FontWeight.bold, fontSize: 22),
            textAlign: TextAlign.center),
        content: Text(content,
            style: const TextStyle(color: Colors.white70, fontSize: 15),
            textAlign: TextAlign.center),
        actions: [
          Center(
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.blueAccent,
                padding:
                    const EdgeInsets.symmetric(horizontal: 30, vertical: 10),
              ),
              onPressed: () => Navigator.pop(ctx),
              child: const Text('XÁC NHẬN',
                  style: TextStyle(
                      color: Colors.white, fontWeight: FontWeight.bold)),
            ),
          ),
        ],
      ),
    );
  }

  void _sendChat() {
    final text = _chatController.text.trim();
    if (text.isEmpty) return;
    Provider.of<GameProvider>(context, listen: false).sendChat(text);
    _chatController.clear();
    FocusScope.of(context).unfocus();
  }

  void _onBoardTap(int x, int y) {
    final provider = Provider.of<GameProvider>(context, listen: false);
    final room = provider.currentRoom;
    if (room == null || room.status != 'PLAYING') return;
    if (room.currentTurn != provider.currentUserId) return;
    provider.sendMove(x, y);
  }

  void _handleLeave(BuildContext context, GameProvider provider,
      {bool isPlaying = false}) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF252540),
        title: const Text('Rời phòng?', style: TextStyle(color: Colors.white)),
        content: Text(
          isPlaying
              ? 'Bạn sẽ bị xử thua nếu thoát ngang ván đấu!'
              : 'Chắc chắn muốn rời phòng chờ?',
          style: const TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Hủy', style: TextStyle(color: Colors.white54)),
          ),
          ElevatedButton(
            style:
                ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () {
              Navigator.pop(ctx); // Đóng dialog
              // ✅ Set _isExiting = true TRƯỚC khi gọi leaveRoom
              // để _onProviderUpdate không xử lý khi currentRoom = null
              _isExiting = true;
              _turnTimer?.cancel();
              provider.leaveRoom();
              // ✅ Pop về LobbyScreen cũ trong stack
              Navigator.of(context).pop();
            },
            child:
                const Text('Rời đi', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  void _kickPlayer(Player guest) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF252540),
        title:
            const Text('Kích người chơi', style: TextStyle(color: Colors.white)),
        content: Text('Bạn muốn đuổi ${guest.displayName}?',
            style: const TextStyle(color: Colors.white70)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Hủy', style: TextStyle(color: Colors.white54)),
          ),
          ElevatedButton(
            style:
                ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () {
              Provider.of<GameProvider>(context, listen: false)
                  .kickPlayer(guest.username);
              Navigator.pop(ctx);
            },
            child: const Text('Đuổi', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  // ============================================================
  // BUILD
  // ============================================================
  @override
  Widget build(BuildContext context) {
    final provider = Provider.of<GameProvider>(context);
    final room = provider.currentRoom;
    final String myId = provider.currentUserId ?? '';
    final Map<String, String> nameCache = provider.playerNameCache;

    final reconnectState = provider.reconnectState;
    final bool isReconnecting = reconnectState != ReconnectState.none;

    final displayRoom = room ?? provider.roomBeforeDisconnect;

    if (displayRoom == null || _isExiting) {
      return const Scaffold(
        backgroundColor: Color(0xFF1A1A2E),
        body:
            Center(child: CircularProgressIndicator(color: Colors.pinkAccent)),
      );
    }

    Player? me;
    Player? opponent;
    for (final p in displayRoom.players) {
      if (p.username == myId) {
        me = p;
      } else {
        opponent = p;
      }
    }

    final String myDisplayName =
        nameCache[me?.username] ?? me?.username ?? 'Bạn';
    final String opponentDisplayName =
        nameCache[opponent?.username] ?? opponent?.username ?? 'Đối thủ';

    final bool isPlaying = displayRoom.status == 'PLAYING';
    final bool amIHost = me != null && me.role == 'HOST';

    final String turnText;
    final Color turnColor;
    if (isReconnecting) {
      turnText = 'Đang kết nối lại...';
      turnColor = Colors.orangeAccent;
    } else if (isPlaying) {
      final bool isMyTurn = displayRoom.currentTurn == myId;
      turnText =
          isMyTurn ? 'Lượt bạn ($_secondsLeft s)' : 'Địch đánh ($_secondsLeft s)';
      turnColor = isMyTurn ? Colors.greenAccent : Colors.amberAccent;
    } else if (displayRoom.status == 'FINISHED') {
      turnText = 'Trận kết thúc';
      turnColor = Colors.orangeAccent;
    } else {
      turnText = 'Phòng chờ';
      turnColor = Colors.orangeAccent;
    }

    return Scaffold(
      backgroundColor: const Color(0xFF1A1A2E),
      appBar: AppBar(
        backgroundColor: const Color(0xFF252540),
        title: Text('Phòng: ${displayRoom.roomId}',
            style: const TextStyle(fontSize: 15)),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: isReconnecting
              ? null
              : () => _handleLeave(context, provider, isPlaying: isPlaying),
        ),
        actions: [
          Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16.0),
              child: Text(turnText,
                  style: TextStyle(
                      color: turnColor,
                      fontWeight: FontWeight.bold,
                      fontSize: 14)),
            ),
          ),
        ],
      ),
      body: Stack(
        children: [
          Column(
            children: [
              // Header 2 người chơi
              Container(
                padding: const EdgeInsets.all(12),
                color: const Color(0xFF1D1D33),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    _buildPlayerInfo(me,
                        displayName: myDisplayName, isLeft: true),
                    const Text('VS',
                        style: TextStyle(
                            color: Colors.white54,
                            fontSize: 18,
                            fontWeight: FontWeight.bold)),
                    _buildPlayerInfo(
                      opponent,
                      displayName: opponentDisplayName,
                      isLeft: false,
                      isHostMe: amIHost,
                      onKick:
                          opponent != null ? () => _kickPlayer(opponent!) : null,
                    ),
                  ],
                ),
              ),

              // Bàn cờ
              Expanded(
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: InteractiveViewer(
                        transformationController: _transformationController,
                        minScale: 0.5,
                        maxScale: 2.0,
                        constrained: false,
                        child: BigBoardWidget(
                          boardSize: boardSize,
                          cellSize: cellSize,
                          boardData: displayRoom.board,
                          onTap: isReconnecting ? (_, __) {} : _onBoardTap,
                        ),
                      ),
                    ),
                    Positioned(
                      top: 15,
                      left: 15,
                      right: 15,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          AnimatedOpacity(
                            duration: const Duration(milliseconds: 200),
                            opacity: _myChatMsg != null ? 1.0 : 0.0,
                            child: _myChatMsg != null
                                ? _buildFloatingBubble(_myChatMsg!, isLeft: true)
                                : const SizedBox.shrink(),
                          ),
                          AnimatedOpacity(
                            duration: const Duration(milliseconds: 200),
                            opacity: _opponentChatMsg != null ? 1.0 : 0.0,
                            child: _opponentChatMsg != null
                                ? _buildFloatingBubble(_opponentChatMsg!,
                                    isLeft: false)
                                : const SizedBox.shrink(),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

              // Chat + nút hành động
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                color: const Color(0xFF252540),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _chatController,
                            enabled: !isReconnecting,
                            style: const TextStyle(
                                color: Colors.white, fontSize: 14),
                            decoration: InputDecoration(
                              hintText: 'Nhập tin nhắn gắn kết tình bạn...',
                              hintStyle:
                                  const TextStyle(color: Colors.white54),
                              filled: true,
                              fillColor: const Color(0xFF1A1A2E),
                              contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 15, vertical: 0),
                              border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(20),
                                  borderSide: BorderSide.none),
                            ),
                            onSubmitted: (_) => _sendChat(),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.send, color: Colors.blueAccent),
                          onPressed: isReconnecting ? null : _sendChat,
                        ),
                      ],
                    ),
                    if (!isPlaying && !isReconnecting) ...[
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        height: 45,
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: amIHost
                                ? Colors.pinkAccent
                                : (me?.isReady == true
                                    ? Colors.green
                                    : Colors.blueAccent),
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10)),
                          ),
                          onPressed: () => amIHost
                              ? provider.startGame()
                              : provider.toggleReady(),
                          child: Text(
                            displayRoom.status == 'FINISHED'
                                ? (amIHost
                                    ? 'BẮT ĐẦU VÁN MỚI 🔄'
                                    : (me?.isReady == true
                                        ? 'HỦY SẴN SÀNG'
                                        : 'SẴN SÀNG CHƠI LẠI'))
                                : (amIHost
                                    ? 'BẮT ĐẦU TRẬN ĐẤU'
                                    : (me?.isReady == true
                                        ? 'HỦY SẴN SÀNG'
                                        : 'SẴN SÀNG')),
                            style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                                color: Colors.white),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),

          // Overlay reconnect
          if (isReconnecting)
            _buildReconnectOverlay(
              reconnectState,
              provider.reconnectCountdown,
              provider.roomBeforeDisconnect,
            ),
        ],
      ),
    );
  }

  // ============================================================
  // WIDGETS
  // ============================================================
  Widget _buildFloatingBubble(String msg, {required bool isLeft}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      constraints: const BoxConstraints(maxWidth: 160),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.only(
          topLeft: const Radius.circular(16),
          topRight: const Radius.circular(16),
          bottomLeft: isLeft ? Radius.zero : const Radius.circular(16),
          bottomRight: isLeft ? const Radius.circular(16) : Radius.zero,
        ),
        boxShadow: [
          BoxShadow(
              color: Colors.black.withOpacity(0.4),
              blurRadius: 8,
              offset: const Offset(0, 4)),
        ],
      ),
      child: Text(msg,
          style: const TextStyle(
              color: Colors.black87,
              fontSize: 13,
              fontWeight: FontWeight.w600),
          maxLines: 3,
          overflow: TextOverflow.ellipsis),
    );
  }

  Widget _buildPlayerInfo(
    Player? p, {
    required String displayName,
    required bool isLeft,
    bool isHostMe = false,
    VoidCallback? onKick,
  }) {
    if (p == null) {
      return const SizedBox(
          width: 80,
          child: Center(
              child: Text('Chờ...',
                  style: TextStyle(color: Colors.white54, fontSize: 13))));
    }

    return Column(
      children: [
        Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                    color:
                        p.side == 'X' ? Colors.cyanAccent : Colors.redAccent,
                    width: 2),
              ),
              child: CircleAvatar(
                radius: 24,
                backgroundColor: Colors.grey[800],
                child: Text(p.side,
                    style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                        color: p.side == 'X'
                            ? Colors.cyanAccent
                            : Colors.redAccent)),
              ),
            ),
            if (isHostMe && !isLeft)
              Positioned(
                top: -5,
                right: -5,
                child: GestureDetector(
                  onTap: onKick,
                  child: Container(
                    padding: const EdgeInsets.all(4),
                    decoration: const BoxDecoration(
                        color: Colors.red, shape: BoxShape.circle),
                    child:
                        const Icon(Icons.close, size: 12, color: Colors.white),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 5),
        Text(displayName,
            style: const TextStyle(
                color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
            overflow: TextOverflow.ellipsis,
            maxLines: 1),
        if (p.role == 'HOST')
          const Text('Chủ phòng',
              style: TextStyle(color: Colors.orangeAccent, fontSize: 10))
        else
          Text(p.isReady ? 'Sẵn sàng' : 'Chờ...',
              style: TextStyle(
                  color: p.isReady ? Colors.greenAccent : Colors.white54,
                  fontSize: 10)),
      ],
    );
  }

  Widget _buildReconnectOverlay(
      ReconnectState state, int countdown, GameRoom? oldRoom) {
    if (state == ReconnectState.failed) {
      return Container(
        color: Colors.black87,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.signal_wifi_off,
                  color: Colors.redAccent, size: 64),
              const SizedBox(height: 16),
              const Text('Mất kết nối',
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: 22,
                      fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              const Text('Không thể kết nối lại.\nTrận đấu đã kết thúc.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white70, fontSize: 15)),
              const SizedBox(height: 24),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.blueAccent,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 28, vertical: 12)),
                icon: const Icon(Icons.home, color: Colors.white),
                label: const Text('Về Sảnh',
                    style: TextStyle(color: Colors.white, fontSize: 16)),
                onPressed: () =>
                    Navigator.of(context).popUntil((r) => r.isFirst),
              ),
            ],
          ),
        ),
      );
    }

    return Container(
      color: Colors.black.withOpacity(0.75),
      child: Center(
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 32),
          padding: const EdgeInsets.all(28),
          decoration: BoxDecoration(
              color: const Color(0xFF252540),
              borderRadius: BorderRadius.circular(16)),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(
                  color: Colors.cyanAccent, strokeWidth: 3),
              const SizedBox(height: 20),
              const Text('Đang kết nối lại...',
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              if (oldRoom != null)
                Text('Phòng: ${oldRoom.roomId}',
                    style: const TextStyle(color: Colors.white54, fontSize: 13)),
              const SizedBox(height: 16),
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                        color: countdown > 10
                            ? Colors.cyanAccent
                            : Colors.redAccent,
                        width: 2.5)),
                child: Center(
                  child: Text('$countdown',
                      style: TextStyle(
                          color: countdown > 10
                              ? Colors.cyanAccent
                              : Colors.redAccent,
                          fontSize: 24,
                          fontWeight: FontWeight.bold)),
                ),
              ),
              const SizedBox(height: 12),
              Text('Tự động hủy sau $countdown giây',
                  style: const TextStyle(color: Colors.white38, fontSize: 12)),
            ],
          ),
        ),
      ),
    );
  }
}