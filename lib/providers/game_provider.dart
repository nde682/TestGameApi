import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:jwt_decoder/jwt_decoder.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/models/game_room.dart';
import '../data/models/user_profile.dart';
import '../data/services/api_service.dart';
import '../data/services/socket_service.dart';

// Enum mô tả trạng thái reconnect — GameScreen dùng để render UI phù hợp
enum ReconnectState {
  none,           // Bình thường, không có gì xảy ra
  reconnecting,   // Đang thử kết nối lại (hiện overlay loading)
  failed,         // Hết grace period, không thể vào phòng cũ nữa
}

class GameProvider with ChangeNotifier {
  final ApiService _apiService = ApiService();
  final SocketService _socketService = SocketService();

  static const String baseUrl = 'http://172.24.95.87:8081/api';

  // --- THÔNG TIN USER ---
  String? _token;
  String? _currentUserId;
  String? _currentUsername;

  final Map<String, String> _playerNameCache = {}; // {"1": "ndehehe"}
  Map<String, String> get playerNameCache => _playerNameCache;
  bool _isRestoringSession = false;
  UserProfile? _userProfile;
  UserProfile? get userProfile => _userProfile;

  // --- TRẠNG THÁI GAME ---
  List<GameRoom> _lobbyRooms = [];
  List<GameRoom> get lobbyRooms => _lobbyRooms;

  GameRoom? _currentRoom;
  GameRoom? get currentRoom => _currentRoom;

  final _kickedController = StreamController<void>.broadcast();
  Stream<void> get kickedStream => _kickedController.stream;

  Map<String, dynamic>? _lastGameResult;
  Map<String, dynamic>? get lastGameResult => _lastGameResult;

  bool _isSearchingMatch = false;
  bool get isSearchingMatch => _isSearchingMatch;

  String? get currentUsername => _currentUsername;
  String? get currentUserId => _currentUserId;
  bool get isConnected => _socketService.isConnected;

  // =============================================
  // THÊM MỚI: STATE QUẢN LÝ RECONNECT
  // =============================================
  ReconnectState _reconnectState = ReconnectState.none;
  ReconnectState get reconnectState => _reconnectState;

  int _reconnectCountdown = 30;
  int get reconnectCountdown => _reconnectCountdown;

  // Phòng mà player đang ở trước khi mất kết nối — giữ lại để hiện UI
  GameRoom? _roomBeforeDisconnect;
  GameRoom? get roomBeforeDisconnect => _roomBeforeDisconnect;

  Timer? _reconnectTimer;      // Đếm ngược 30s hiển thị trên UI
  Timer? _reconnectRetryTimer; // Cứ 3s thử kết nối lại 1 lần
  // =============================================

  // --- STREAM CONTROLLERS ---
  final _chatStreamController = StreamController<Map<String, dynamic>>.broadcast();
  Stream<Map<String, dynamic>> get chatStream => _chatStreamController.stream;

  final _alertStreamController = StreamController<String>.broadcast();
  Stream<String> get alertStream => _alertStreamController.stream;
  final _reconnectSuccessController = StreamController<GameRoom>.broadcast();
  Stream<GameRoom> get reconnectSuccessStream => _reconnectSuccessController.stream;

  @override
  void dispose() {
    _chatStreamController.close();
    _alertStreamController.close();
    _cancelReconnectTimers();
    _socketService.disconnect();
    _reconnectSuccessController.close();
    _kickedController.close();
    super.dispose();
  }

  // ==========================================
  // 1. CÁC HÀM REST API (Giữ nguyên)
  // ==========================================
  Future<bool> tryAutoLogin() async {
    final prefs = await SharedPreferences.getInstance();
    if (!prefs.containsKey('jwt_token')) return false;

    _token = prefs.getString('jwt_token');
    _currentUsername = prefs.getString('username');
    _currentUserId = prefs.getString('user_id');

    // ✅ Khôi phục map id → username
    final cacheJson = prefs.getString('player_name_cache');
    if (cacheJson != null) {
      final Map<String, dynamic> decoded = jsonDecode(cacheJson);
      decoded.forEach((k, v) => _playerNameCache[k] = v.toString());
    }
    // Đảm bảo user hiện tại luôn có trong cache
    if (_currentUserId != null && _currentUsername != null) {
      _playerNameCache[_currentUserId!] = _currentUsername!;
    }

    await fetchUserProfile();
    _isRestoringSession = true;
    await connectSocket();
    Future.delayed(const Duration(seconds: 5), () => _isRestoringSession = false);
    return true;
  }
  Future<void> login(String username, String password) async {
    final data = await _apiService.login(username, password);
    _token = data['accessToken'] ?? data['token'];
    if (_token == null) throw Exception('Không tìm thấy Token!');

    _currentUsername = username;

    try {
      Map<String, dynamic> decodedToken = JwtDecoder.decode(_token!);
      _currentUserId = decodedToken['userId']?.toString() ?? '0';
    } catch (e) {
      _currentUserId = '0';
    }

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('jwt_token', _token!);
    await prefs.setString('username', _currentUsername!);
    await prefs.setString('user_id', _currentUserId!);

    // ✅ Lưu map id → username vào cache và SharedPreferences
    _playerNameCache[_currentUserId!] = _currentUsername!;
    await prefs.setString('player_name_cache', 
        jsonEncode(_playerNameCache)); // lưu để dùng sau F5

    await fetchUserProfile();
    await connectSocket();
    notifyListeners();
  }

  Future<void> register(String username, String password, String email, String nickname) async {
    await _apiService.register(username, password, email, nickname);
  }

  Future<void> logout() async {
    _cancelReconnectTimers();
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
    _token = null;
    _currentUsername = null;
    _currentUserId = null;
    _userProfile = null;
    _currentRoom = null;
    _roomBeforeDisconnect = null;
    _reconnectState = ReconnectState.none;
    _socketService.disconnect();
    notifyListeners();
  }

  Future<bool> fetchUserProfile() async {
    if (_token == null) return false;
    try {
      final response = await http.get(
        Uri.parse('$baseUrl/user/profile'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $_token',
        },
      );
      if (response.statusCode == 200) {
        _userProfile = UserProfile.fromJson(jsonDecode(response.body));
        notifyListeners();
        return true;
      }
      return false;
    } catch (e) {
      return false;
    }
  }

  Future<void> fetchLobbyRoomsRest() async {
    try {
      final listData = await _apiService.getActiveRooms();
      _lobbyRooms = listData.map((e) => GameRoom.fromJson(e)).toList();
      notifyListeners();
    } catch (e) {
      print('Lỗi lấy danh sách phòng: $e');
    }
  }

  // ==========================================
  // 2. KẾT NỐI SOCKET — ĐÃ THÊM onDisconnect
  // ==========================================
  Future<void> connectSocket() async {
    if (_socketService.isConnected) return;

    final ticket = await _apiService.getSocketTicket();
    if (ticket == null) {
      _alertStreamController.add('Không thể lấy vé kết nối Socket!');
      return;
    }

    // Capture flag tại thời điểm này để dùng trong closure
    final bool isRestoring = _isRestoringSession;

    _socketService.connect(
      ticket,
      onConnect: () {
        if (isRestoring) {
          // Sau F5: hỏi server xem mình có đang trong phòng nào không
          print('🔄 Đang restore session, gửi RECONNECT...');
          _sendReconnectCommand();
        } else {
          // Kết nối bình thường: lấy danh sách phòng
          fetchLobbyRooms();
        }
      },
      onMessage: _handleIncomingMessage,
      onDisconnect: _handleUnexpectedDisconnect,
    );
  }

  // ==========================================
  // THÊM MỚI: XỬ LÝ MẤT KẾT NỐI BẤT NGỜ
  // ==========================================

  /// Được gọi bởi SocketService khi rớt mạng không chủ động.
  void _handleUnexpectedDisconnect() {
    print('🔴 Mất kết nối bất ngờ. Bắt đầu luồng reconnect...');

    // Nếu đang trong phòng → lưu lại phòng cũ và bắt đầu reconnect
    if (_currentRoom != null) {
      _roomBeforeDisconnect = _currentRoom;
      _reconnectState = ReconnectState.reconnecting;
      _reconnectCountdown = 30;
      notifyListeners();

      _startReconnectCountdown();
      _startReconnectRetry();
    }
    // Nếu không trong phòng → chỉ cần reconnect socket bình thường, không cần UI đặc biệt
    else {
      _scheduleSimpleReconnect();
    }
  }

  /// Đếm ngược 30 giây hiển thị trên UI cho người chơi thấy
  void _startReconnectCountdown() {
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_reconnectCountdown <= 0) {
        timer.cancel();
        // Nếu đến 0 mà vẫn chưa reconnect thành công → báo thất bại
        if (_reconnectState == ReconnectState.reconnecting) {
          _onReconnectFailed();
        }
        return;
      }
      _reconnectCountdown--;
      notifyListeners();
    });
  }

  /// Cứ 3 giây thử lấy ticket mới và kết nối lại WebSocket
  void _startReconnectRetry() {
    _reconnectRetryTimer?.cancel();
    // Thử ngay lần đầu không cần chờ
    _attemptReconnect();
    // Sau đó cứ 3 giây thử lại nếu chưa thành công
    _reconnectRetryTimer = Timer.periodic(const Duration(seconds: 3), (timer) {
      if (_reconnectState != ReconnectState.reconnecting) {
        timer.cancel();
        return;
      }
      _attemptReconnect();
    });
  }

  /// 1 lần thử reconnect: lấy ticket mới → kết nối WS → gửi lệnh RECONNECT
  Future<void> _attemptReconnect() async {
    if (_socketService.isConnected) {
      // WebSocket đã kết nối lại rồi → gửi lệnh RECONNECT lên server
      _sendReconnectCommand();
      return;
    }

    print('🔄 Đang thử reconnect...');
    final ticket = await _apiService.getSocketTicket();
    if (ticket == null) {
      print('⚠️ Không lấy được ticket, thử lại sau...');
      return;
    }

    // Kết nối WebSocket mới — onDisconnect tiếp tục được đăng ký để handle lần rớt tiếp theo
    _socketService.connect(
      ticket,
      onConnect: () {
        print('✅ WebSocket reconnected! Gửi lệnh RECONNECT lên server...');
        _sendReconnectCommand();
      },
      onMessage: _handleIncomingMessage,
      onDisconnect: _handleUnexpectedDisconnect,
    );
  }

  /// Gửi lệnh RECONNECT lên Java server để lấy lại snapshot phòng
  void _sendReconnectCommand() {
    _socketService.send({'type': 'RECONNECT', 'payload': {}});
  }

  /// Hủy toàn bộ timer liên quan đến reconnect
  void _cancelReconnectTimers() {
    _reconnectTimer?.cancel();
    _reconnectRetryTimer?.cancel();
    _reconnectTimer = null;
    _reconnectRetryTimer = null;
  }

  /// Gọi khi reconnect thất bại (hết 30 giây)
void _onReconnectFailed() {
  _cancelReconnectTimers();
  _isRestoringSession = false;

  if (_reconnectState == ReconnectState.reconnecting) {
    // Đang reconnect thật sự (đang chơi rồi mất mạng) → báo lỗi
    _alertStreamController.add('Không thể kết nối lại. Trận đấu đã kết thúc.');
  }
  // Nếu chỉ đang restore session sau F5 → không cần báo lỗi

  _reconnectState = ReconnectState.none;
  _currentRoom = null;
  _roomBeforeDisconnect = null;
  notifyListeners();
}

  /// Reconnect đơn giản khi không trong phòng (chỉ cần lấy ticket và kết nối lại)
  void _scheduleSimpleReconnect() {
    Future.delayed(const Duration(seconds: 2), () async {
      if (!_socketService.isConnected) {
        await connectSocket();
      }
    });
  }

  // ==========================================
  // 3. XỬ LÝ MESSAGE TỪ JAVA
  // ==========================================
  void _handleIncomingMessage(Map<String, dynamic> data) {
    final String type = data['type'] ?? 'UNKNOWN';
    final payload = data['payload'] ?? {};

    switch (type) {
      case 'FETCH_ROOM_LIST':
        if (payload is List) {
          _lobbyRooms = payload.map((e) => GameRoom.fromJson(e)).toList();
          notifyListeners();
        }
        break;

      case 'CREATE_ROOM':
      case 'JOIN_ROOM':
      case 'TOGGLE_READY':
      case 'START_GAME':
        _currentRoom = GameRoom.fromJson(payload);
        notifyListeners();
        break;

      case 'GAME_STATE_UPDATE':
        if (_currentRoom != null && payload['newState'] != null) {
          try {
            _currentRoom!.updateGameState(payload['newState'], payload['nextTurn'] ?? '');
          } catch (e) {
            print('Lỗi update trạng thái cờ: $e');
          }
        }
        notifyListeners();
        break;

      case 'GAME_OVER':
        if (_currentRoom != null && payload['newState'] != null) {
          try {
            _currentRoom!.updateGameState(payload['newState'], payload['nextTurn'] ?? '');
            _currentRoom!.status = 'FINISHED';
          } catch (e) {
            print('Lỗi update Game Over: $e');
          }
        }
        _lastGameResult = payload;
        notifyListeners();
        break;

      case 'SEND_CHAT':
        Map<String, dynamic> chatData = Map<String, dynamic>.from(payload is Map ? payload : {});
        chatData['senderId'] = data['senderId'] ?? data['playerId'] ?? '';
        _chatStreamController.add(chatData);
        break;

      case 'LEAVE_ROOM':
        _currentRoom = null;
        notifyListeners();
        break;

      // ← THÊM MỚI: Server báo reconnect thành công + trả về snapshot phòng
      case 'RECONNECT':
        _handleReconnectSuccess(payload);
        break;

      // ← THÊM MỚI: Server báo có người trong phòng mình bị mất kết nối
      case 'PLAYER_DISCONNECTED':
        _handleOpponentDisconnected(payload);
        break;

      case 'SYSTEM_ALERT':
        _handleSystemAlert(payload);
        break;

      case 'ERROR':
        final String errorMsg = payload['error'] ?? payload['message'] ?? 'Lỗi không xác định!';
        if (payload['status'] == 'RECONNECT_FAILED') {
          // Không trong phòng nào → coi như session bình thường, không phải lỗi
          _isRestoringSession = false;
          _onReconnectFailed(); // reset state về none, LoginScreen sẽ vào ProfileScreen
        } else {
          _alertStreamController.add('Lỗi: $errorMsg');
          _isSearchingMatch = false;
          notifyListeners();
        }
        break;
    }
  }

  // ==========================================
  // THÊM MỚI: XỬ LÝ KẾT QUẢ RECONNECT
  // ==========================================

  /// Server trả về RECONNECT message với room state đầy đủ
 void _handleReconnectSuccess(Map<String, dynamic> payload) {
    print('🎉 Reconnect thành công! Khôi phục trạng thái phòng...');
    _cancelReconnectTimers();
    _isRestoringSession = false;

    GameRoom? restoredRoom;
    final roomData = payload['room'];
    if (roomData != null) {
      restoredRoom = GameRoom.fromJson(roomData);
      _currentRoom = restoredRoom;
    }

    _roomBeforeDisconnect = null;
    _reconnectState = ReconnectState.none;
    _reconnectCountdown = 30;
    notifyListeners();

    // Chỉ navigate vào GameScreen nếu thực sự có phòng
    if (restoredRoom != null) {
      _reconnectSuccessController.add(restoredRoom);
    }
    // Nếu không có room → user đang ở lobby trước F5, không navigate → LoginScreen tự vào ProfileScreen
  }

  /// Server báo một player trong phòng mình đang mất kết nối (grace period đang chạy)
  void _handleOpponentDisconnected(Map<String, dynamic> payload) {
    final String disconnectedId = payload['disconnectedPlayerId'] ?? '';
    final int gracePeriod = payload['gracePeriodSeconds'] ?? 30;
    final String msg = payload['message'] ?? 'Đối thủ mất kết nối, đang chờ kết nối lại...';

    print('⚠️ Player [$disconnectedId] mất kết nối. Grace period: ${gracePeriod}s');
    _alertStreamController.add(msg);
    // Không thay đổi _currentRoom, UI sẽ tự hiện thông báo qua alertStream
  }

  void _handleSystemAlert(Map<String, dynamic> payload) {
    final status = payload['status'];
    final msg = payload['message'];
    final leftPlayerId = payload['leftPlayerId'];

    if (status == 'SEARCHING') _isSearchingMatch = true;
    if (status == 'IDLE') _isSearchingMatch = false;

    if (status == 'MATCHED') {
      _isSearchingMatch = false;
      _currentRoom = GameRoom.fromJson(payload['room']);
      _alertStreamController.add('Ghép trận thành công!');
    }

    if (status == 'PLAYER_KICKED') {
        final room = GameRoom.fromJson(payload['room']);

        final stillInRoom = room.players.any(
          (p) => p.username == _currentUserId,
        );

        if (stillInRoom) {
          _currentRoom = room;
        } else {
          _currentRoom = null;

          _alertStreamController.add(
            'Bạn đã bị chủ phòng đuổi ra ngoài!',
          );
          
    }

  notifyListeners();
  return;
    }

    if (status == 'KICKED_FROM_ROOM') {
      _kickedController.add(null);
      _currentRoom = null;
      notifyListeners();
      return;
    }

    if (leftPlayerId != null && _currentRoom != null) {
      _alertStreamController.add(msg.toString());
      
      // --- ĐOẠN CODE THÊM MỚI ĐỂ FIX LỖI ---
      // Trường hợp 1: Nếu backend có gửi kèm cục thông tin 'room' mới nhất
      if (payload['room'] != null) {
        _currentRoom = GameRoom.fromJson(payload['room']);
      } 
      // Trường hợp 2: Fallback tự xử lý ở Client nếu backend không gửi kèm room
      else {
        // Xoá người chơi đã rời khỏi danh sách
        _currentRoom!.players.removeWhere((p) => p.username == leftPlayerId);
        
        // Reset trạng thái phòng về chờ để hiện lại nút Sẵn Sàng / Bắt Đầu
        _currentRoom!.status = 'WAITING'; 
        
        // Đặt lại winner/currentTurn (nếu ván đấu đang diễn ra bị hủy)
        _currentRoom!.winner = null;
        _currentRoom!.currentTurn = null;
      }
      // -------------------------------------
      
    } else if (msg != null && status != 'MATCHED' && status != 'KICKED_FROM_ROOM') {
      _alertStreamController.add(msg.toString());
    }
    notifyListeners();
  }

  // ==========================================
  // 4. GỬI LỆNH LÊN JAVA (Giữ nguyên)
  // ==========================================
  void _sendAction({required String type, String? roomId, Map<String, dynamic>? payload}) {
    if (!_socketService.isConnected) return;
    _socketService.send({
      'type': type,
      if (roomId != null) 'roomId': roomId,
      'payload': payload ?? {},
    });
  }

  void joinQueue() => _sendAction(type: 'JOIN_QUEUE');
  void leaveQueue() => _sendAction(type: 'LEAVE_QUEUE');
  void fetchLobbyRooms() => _sendAction(type: 'FETCH_ROOM_LIST');

  void createCustomRoom(String roomName, bool ruleBlock2Ends) {
    _sendAction(type: 'CREATE_ROOM', payload: {'roomName': roomName, 'ruleBlock2Ends': ruleBlock2Ends});
  }

  void joinRoom(String roomId) {
    _sendAction(type: 'JOIN_ROOM', payload: {'roomId': roomId});
  }

  void leaveRoom() {
    if (_currentRoom != null) {
      _sendAction(type: 'LEAVE_ROOM', roomId: _currentRoom!.roomId);
    }
  }

  void toggleReady() {
    if (_currentRoom != null) _sendAction(type: 'TOGGLE_READY', roomId: _currentRoom!.roomId);
  }

  void startGame() {
    if (_currentRoom != null) {
      _sendAction(
        type: 'START_GAME',
        roomId: _currentRoom!.roomId,
        payload: {'ruleBlock2Ends': _currentRoom!.ruleBlock2Ends, 'board': {}},
      );
    }
  }

  void kickPlayer(String targetId) {
    if (_currentRoom != null) {
      _sendAction(type: 'KICK_PLAYER', roomId: _currentRoom!.roomId, payload: {'targetId': targetId});
    }
  }

  void sendChat(String text) {
    if (_currentRoom != null) {
      _sendAction(type: 'SEND_CHAT', roomId: _currentRoom!.roomId, payload: {'text': text});
    }
  }

  void sendMove(int x, int y) {
    if (_currentRoom != null) {
      _sendAction(
        type: 'SEND_ACTION',
        roomId: _currentRoom!.roomId,
        payload: {
          'playerId': _currentUserId,
          'x': x,
          'y': y,
          'gameState': {
            'board': _currentRoom!.board,
            'players': _currentRoom!.players.map((p) => p.username).toList(),
            'ruleBlock2Ends': _currentRoom!.ruleBlock2Ends,
          },
        },
      );
    }
  }
}