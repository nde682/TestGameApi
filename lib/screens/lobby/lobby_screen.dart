import 'dart:async';
import 'package:caro_online/utils/ReconnectNavigator';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../providers/game_provider.dart';
import '../game/game_screen.dart';

class LobbyScreen extends StatefulWidget {
  const LobbyScreen({Key? key}) : super(key: key);

  @override
  State<LobbyScreen> createState() => _LobbyScreenState();
}

class _LobbyScreenState extends State<LobbyScreen> with ReconnectNavigator {
  bool _isMatchmakingDialogOpen = false;
  bool _isNavigating = false;

  // ✅ Lưu reference listener để removeListener đúng cách
  late VoidCallback _roomListener;
  StreamSubscription? _alertSubscription;

  @override
  void initState() {
    super.initState();
    listenReconnect();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _refreshLobby();
      _listenForMatchmaking();
    });
  }

  @override
  void dispose() {
    // ✅ Remove listener đúng cách — tránh zombie callback
    try {
      Provider.of<GameProvider>(context, listen: false)
          .removeListener(_roomListener);
    } catch (_) {}
    _alertSubscription?.cancel();
    cancelReconnectListener();
    super.dispose();
  }

  Future<void> _refreshLobby() async {
    // ✅ Kiểm tra mounted trước khi dùng context
    if (!mounted) return;
    Provider.of<GameProvider>(context, listen: false).fetchLobbyRooms();
  }

  void _listenForMatchmaking() {
    final provider = Provider.of<GameProvider>(context, listen: false);

    // 1. Lắng nghe alert — chỉ hiện toast, không navigate
    _alertSubscription = provider.alertStream.listen((msg) {
      if (!mounted) return;
      // Bỏ qua các message liên quan kick/leave — GameScreen tự xử lý
      if (msg.contains('bị chủ phòng') || msg.contains('mời ra ngoài')) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(msg), backgroundColor: Colors.blueGrey),
      );
    });

    // 2. ✅ Lưu listener vào biến để removeListener được
    _roomListener = () {
      if (!mounted) return;

      if (provider.currentRoom != null && !_isNavigating) {
        _isNavigating = true;

        if (_isMatchmakingDialogOpen) {
          Navigator.of(context, rootNavigator: true).pop();
          _isMatchmakingDialogOpen = false;
        }

        // ✅ Dùng push thông thường — LobbyScreen vẫn sống trong stack
        // Khi GameScreen pop về, .then() chạy an toàn vì LobbyScreen vẫn mounted
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const GameScreen()),
        ).then((_) {
          if (!mounted) return;
          _isNavigating = false;
          // Clear currentRoom nếu còn sót (trường hợp bị kick/leave)
          final p = Provider.of<GameProvider>(context, listen: false);
          if (p.currentRoom == null) {
            _refreshLobby();
          } else {
            // Vẫn còn room (edge case) → clear để không re-navigate
            // Provider đã tự clear trong leaveRoom/kick, nhưng phòng thủ thêm
            _refreshLobby();
          }
        });
      }
    };

    provider.addListener(_roomListener);
  }

  // ==========================================
  // CÁC HÀM XỬ LÝ NÚT BẤM
  // ==========================================
  void _joinRoom(String roomId) {
    if (roomId.isEmpty) return;
    Provider.of<GameProvider>(context, listen: false).joinRoom(roomId);
  }

  void _startMatchmaking() {
    final provider = Provider.of<GameProvider>(context, listen: false);
    provider.joinQueue();

    _isMatchmakingDialogOpen = true;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF252540),
        title: const Text('Đang tìm đối thủ...',
            style: TextStyle(color: Colors.white)),
        content: const SizedBox(
          height: 100,
          child: Center(
              child: CircularProgressIndicator(color: Colors.pinkAccent)),
        ),
        actions: [
          TextButton(
            onPressed: () {
              provider.leaveQueue();
              Navigator.of(context, rootNavigator: true).pop();
            },
            child: const Text('Hủy', style: TextStyle(color: Colors.redAccent)),
          ),
        ],
      ),
    ).then((_) {
      _isMatchmakingDialogOpen = false;
    });
  }

  void _showJoinByIdDialog() {
    final TextEditingController idController = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Vào phòng bằng ID',
            style: TextStyle(fontWeight: FontWeight.bold)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Nhập ID của phòng bạn muốn tham gia:'),
            const SizedBox(height: 10),
            TextField(
              controller: idController,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                labelText: 'Nhập Room ID',
                prefixIcon: Icon(Icons.meeting_room),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Hủy', style: TextStyle(color: Colors.grey)),
          ),
          ElevatedButton(
            onPressed: () {
              final String roomId = idController.text.trim();
              if (roomId.isNotEmpty) {
                Navigator.pop(ctx);
                _joinRoom(roomId);
              } else {
                ScaffoldMessenger.of(ctx).showSnackBar(
                  const SnackBar(content: Text('Vui lòng nhập ID phòng!')),
                );
              }
            },
            style:
                ElevatedButton.styleFrom(backgroundColor: Colors.blueAccent),
            child: const Text('Vào Phòng',
                style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  void _showCreateRoomDialog() {
    String roomName = 'Phòng của tôi';
    bool block2Ends = true;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF252540),
        title: const Text('Tạo phòng', style: TextStyle(color: Colors.white)),
        content: TextField(
          style: const TextStyle(color: Colors.white),
          decoration:
              const InputDecoration(labelText: 'Tên phòng (Tùy chọn)'),
          onChanged: (val) => roomName = val,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child:
                const Text('Hủy', style: TextStyle(color: Colors.white54)),
          ),
          ElevatedButton(
            onPressed: () {
              Provider.of<GameProvider>(context, listen: false)
                  .createCustomRoom(roomName, block2Ends);
              Navigator.pop(ctx);
            },
            child: const Text('Tạo'),
          ),
        ],
      ),
    );
  }

  // ==========================================
  // BUILD
  // ==========================================
  @override
  Widget build(BuildContext context) {
    final provider = Provider.of<GameProvider>(context);
    final rooms = provider.lobbyRooms;

    return Scaffold(
      backgroundColor: const Color(0xFF1A1A2E),
      appBar: AppBar(
        title: const Text('Sảnh Chờ'),
        backgroundColor: const Color(0xFF252540),
        actions: [
          IconButton(
              icon: const Icon(Icons.refresh), onPressed: _refreshLobby),
        ],
      ),
      body: rooms.isEmpty
          ? const Center(
              child: Text('Chưa có phòng nào. Hãy tạo phòng mới!',
                  style: TextStyle(color: Colors.white54)))
          : ListView.builder(
              itemCount: rooms.length,
              itemBuilder: (ctx, i) {
                final room = rooms[i];
                return Card(
                  color: const Color(0xFF252540),
                  margin: const EdgeInsets.symmetric(
                      horizontal: 10, vertical: 5),
                  child: ListTile(
                    title: Text(room.roomId,
                        style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold)),
                    subtitle: Text('Trạng thái: ${room.status}',
                        style: const TextStyle(color: Colors.white54)),
                    trailing: ElevatedButton(
                      onPressed: () => _joinRoom(room.roomId),
                      style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.blueAccent),
                      child: const Text('Vào',
                          style: TextStyle(color: Colors.white)),
                    ),
                  ),
                );
              },
            ),
      floatingActionButton: Column(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          FloatingActionButton.extended(
            heroTag: 'btnMatch',
            onPressed: _startMatchmaking,
            backgroundColor: Colors.orangeAccent,
            icon: const Icon(Icons.flash_on, color: Colors.white),
            label: const Text('Ghép Trận',
                style: TextStyle(
                    color: Colors.white, fontWeight: FontWeight.bold)),
          ),
          const SizedBox(height: 10),
          FloatingActionButton.extended(
            heroTag: 'btnCreate',
            onPressed: _showCreateRoomDialog,
            backgroundColor: Colors.pinkAccent,
            icon: const Icon(Icons.add, color: Colors.white),
            label: const Text('Tạo Phòng',
                style: TextStyle(color: Colors.white)),
          ),
          const SizedBox(height: 10),
          FloatingActionButton(
            heroTag: 'btnJoin',
            onPressed: _showJoinByIdDialog,
            backgroundColor: Colors.blueGrey,
            child: const Icon(Icons.login, color: Colors.white),
          ),
          const SizedBox(height: 10),
        ],
      ),
    );
  }
}