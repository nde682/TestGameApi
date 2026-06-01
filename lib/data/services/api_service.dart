import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class ApiService {
  // Đổi IP nếu chạy trên máy thật (VD: "http://192.168.1.X:8080/api")
  static const String baseUrl = "http://172.24.95.87:8081/api";

  // --- AUTHENTICATION ---

  Future<Map<String, dynamic>> login(String username, String password) async {
    final url = Uri.parse('$baseUrl/auth/login');
    try {
      final response = await http.post(
        url,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'username': username, 'password': password}),
      );

      // In log ra màn hình console để chắc chắn App nhận được đúng JSON giống Postman
      print("=== LOGIN RESPONSE ===");
      print(response.body); 

      if (response.statusCode == 200) {
        return jsonDecode(response.body); // Parse JSON bình thường!
      } else {
        throw Exception("Đăng nhập thất bại: ${response.body}");
      }
    } catch (e) {
      throw Exception("Lỗi kết nối: $e");
    }
  }

  Future<Map<String, dynamic>> register(String username, String password, String email, String nickname) async {
    final url = Uri.parse('$baseUrl/auth/register');
    try {
      final response = await http.post(
        url,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'username': username,
          'password': password,
          'email': email,
          'nickname': nickname,
        }),
      );

      if (response.statusCode == 200) {
        return jsonDecode(response.body);
      } else {
        throw Exception("Đăng ký thất bại: ${response.body}");
      }
    } catch (e) {
      throw Exception("Lỗi kết nối: $e");
    }
  }

  // --- GAME LOBBY (REST API) ---
  
  // Lấy danh sách phòng đang hoạt động (cho màn hình Lobby)
  Future<List<dynamic>> getActiveRooms() async {
    final url = Uri.parse('$baseUrl/rooms'); // Cần đảm bảo Backend có endpoint này
    try {
      final headers = await _getHeaders();
      final response = await http.get(url, headers: headers);

      if (response.statusCode == 200) {
        return jsonDecode(response.body) as List<dynamic>;
      } else {
        return []; // Trả về rỗng nếu lỗi
      }
    } catch (e) {
      print("Lỗi lấy danh sách phòng: $e");
      return [];
    }
  }

  // Tạo phòng mới qua API (Nếu backend hỗ trợ tạo qua REST)
  Future<Map<String, dynamic>> createRoom(String roomName) async {
    final url = Uri.parse('$baseUrl/rooms/create');
    final headers = await _getHeaders();
    
    final response = await http.post(
      url, 
      headers: headers,
      body: jsonEncode({'name': roomName}) // Backend cần nhận param 'name'
    );

    if (response.statusCode == 200) {
      return jsonDecode(response.body);
    } else {
      throw Exception("Không thể tạo phòng: ${response.body}");
    }
  }

  // --- HELPER ---

  // Tự động lấy Token từ bộ nhớ đệm để gắn vào Header
  Future<Map<String, String>> _getHeaders() async {
    SharedPreferences prefs = await SharedPreferences.getInstance();
    String? token = prefs.getString("jwt_token");
    
    return {
      'Content-Type': 'application/json',
      'Authorization': 'Bearer ${token ?? ""}',
    };
  }

  // --- WEB_SOCKET TICKET ---
  
  static const String websocketurl = "http://172.24.95.87:8080/api/v1/game-clients/ws-ticket";
  /// Gọi lên Dev Server để xin Vé (Ticket) kết nối WebSocket với BaaS
  Future<String?> getSocketTicket() async {
    // Lưu ý: Thay đổi url cho đúng với đường dẫn API của bạn
    final url = Uri.parse('$websocketurl'); 
    
    try {
      // 1. Lấy thông tin từ bộ nhớ máy (SharedPreferences)
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('jwt_token') ?? '';
      final playerId = prefs.getString('user_id') ?? '';
      final playerName = prefs.getString('username') ?? '';

      // 2. Gửi request dạng POST kèm Header và Body
      final response = await http.post(
        url, 
        headers: {
          'Content-Type': 'application/json',
          'x-api-key': '578101274ad54fdf918db07236908ab4', // Thêm API Key của bạn vào đây
        },
        body: jsonEncode({
          'playerId': playerId,
          'playerName': playerName,
        }),
      );

      // 3. Xử lý kết quả trả về
      if (response.statusCode == 200) {
        // Trả về chuỗi vé trực tiếp (giả định server trả về chuỗi trơn như bạn báo lỗi lúc nãy)
        return jsonDecode(response.body)['message']; 
      } else {
        print("❌ Lỗi lấy ticket: ${response.statusCode} - ${response.body}");
        return null;
      }
    } catch (e) {
      print("❌ Lỗi kết nối lấy ticket: $e");
      return null;
    }
  }
}