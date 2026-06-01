import 'dart:async';
import 'dart:convert';
import 'package:web_socket_channel/web_socket_channel.dart';

class SocketService {
  static const String _socketBaseUrl = 'ws://172.24.95.87:8080/api/ws/game';

  WebSocketChannel? _channel;
  bool _isIntentionalDisconnect = false; // Phân biệt thoát chủ động vs rớt mạng

  bool get isConnected => _channel != null;

  /// Kết nối Socket bằng Ticket.
  /// [onDisconnect] được gọi khi rớt mạng KHÔNG chủ động — GameProvider
  /// dùng callback này để trigger luồng reconnect.
  void connect(
    String ticket, {
    required Function() onConnect,
    required Function(Map<String, dynamic>) onMessage,
    Function()? onDisconnect, // ← THÊM MỚI
  }) {
    // Guard: Nếu đang có kết nối rồi thì bỏ qua
    if (_channel != null) return;

    _isIntentionalDisconnect = false;

    try {
      final wsUrl = Uri.parse('$_socketBaseUrl?ticket=$ticket');
      _channel = WebSocketChannel.connect(wsUrl);

      print('✅ Socket: Connected via Ticket!');
      onConnect();

      _channel!.stream.listen(
        (message) {
          try {
            final data = jsonDecode(message);
            onMessage(data);
          } catch (e) {
            print('❌ Lỗi parse JSON từ Socket: $e');
          }
        },
        onDone: () {
          print('⚠️ Socket: Disconnected (onDone)');
          _channel = null;
          // Chỉ gọi onDisconnect nếu KHÔNG phải do người dùng chủ động thoát
          if (!_isIntentionalDisconnect) {
            onDisconnect?.call();
          }
        },
        onError: (error) {
          print('❌ Socket Error: $error');
          _channel = null;
          if (!_isIntentionalDisconnect) {
            onDisconnect?.call();
          }
        },
        cancelOnError: true,
      );
    } catch (e) {
      print('❌ Lỗi khởi tạo Socket: $e');
      onDisconnect?.call();
    }
  }

  /// Ngắt kết nối CHỦ ĐỘNG (logout, leave room) — KHÔNG trigger reconnect.
  void disconnect() {
    _isIntentionalDisconnect = true; // Đánh dấu: đây là thoát có chủ ý
    _channel?.sink.close();
    _channel = null;
  }

  /// Gửi gói tin lên BaaS Server.
  void send(Map<String, dynamic> data) {
    if (isConnected) {
      _channel!.sink.add(jsonEncode(data));
      print('📤 Đã gửi: ${data['type']}');
    } else {
      print('⚠️ Socket chưa kết nối, không thể gửi: ${data['type']}');
    }
  }
}