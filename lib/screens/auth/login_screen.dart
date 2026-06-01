import 'package:caro_online/screens/profile/profile_screen.dart';
import 'package:caro_online/utils/ReconnectNavigator';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../providers/game_provider.dart';
import 'register_screen.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({Key? key}) : super(key: key);

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

// ← Thêm mixin ReconnectNavigator để bắt tín hiệu reconnect thành công
class _LoginScreenState extends State<LoginScreen> with ReconnectNavigator {
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();

  bool _isLoading = true; // Bắt đầu true vì cần chờ kiểm tra auto-login

  @override
  void initState() {
    super.initState();
    listenReconnect(); // ← Lắng nghe reconnect thành công

    // Chạy sau khi widget đã mount xong
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkAutoLogin();
    });
  }

  @override
  void dispose() {
    cancelReconnectListener(); // ← Hủy subscription
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  /// Kiểm tra token cũ khi app khởi động.
  /// Nếu có token hợp lệ → kết nối socket → chờ RECONNECT hoặc vào Profile.
  Future<void> _checkAutoLogin() async {
    final provider = Provider.of<GameProvider>(context, listen: false);

    try {
      final bool hasSession = await provider.tryAutoLogin();

      if (!mounted) return;

      if (!hasSession) {
        // Không có token → ở lại màn đăng nhập
        setState(() => _isLoading = false);
        return;
      }

      // Có token → đang chờ server phản hồi RECONNECT.
      // Đặt timeout 4 giây: nếu trong 4s nhận được RECONNECT → mixin navigate vào GameScreen.
      // Nếu không → vào ProfileScreen.
      await Future.delayed(const Duration(seconds: 4));

      if (!mounted) return;

      // Kiểm tra: nếu mixin đã navigate rồi thì currentRoom sẽ có giá trị
      // và LoginScreen đã bị replace → không cần làm gì thêm.
      // Nếu chưa navigate (không trong phòng) → vào ProfileScreen.
      if (provider.currentRoom == null && provider.reconnectState == ReconnectState.none) {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => const ProfileScreen()),
        );
      }
      // Nếu reconnectState == reconnecting → mixin đang xử lý, ở lại chờ
    } catch (e) {
      print('Auto-login error: $e');
      if (mounted) setState(() => _isLoading = false);
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _handleLogin() async {
    final username = _usernameController.text.trim();
    final password = _passwordController.text.trim();

    if (username.isEmpty || password.isEmpty) {
      _showMsg("Vui lòng nhập đầy đủ thông tin!");
      return;
    }

    setState(() => _isLoading = true);
    final provider = Provider.of<GameProvider>(context, listen: false);

    try {
      await provider.login(username, password);

      if (mounted) {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => const ProfileScreen()),
        );
      }
    } catch (e) {
      if (mounted) {
        _showMsg("Đăng nhập thất bại! Kiểm tra lại tài khoản/mật khẩu.");
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _showMsg(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: Colors.redAccent),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Khi đang kiểm tra auto-login → hiện màn hình loading thay vì form đăng nhập
    // Tránh flash UI form rồi lại navigate đi ngay
    if (_isLoading) {
      return const Scaffold(
        backgroundColor: Color(0xFF1A1A2E),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.videogame_asset, size: 80, color: Colors.cyanAccent),
              SizedBox(height: 24),
              Text(
                "CARO MASTER",
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 28,
                  fontWeight: FontWeight.bold,
                ),
              ),
              SizedBox(height: 32),
              CircularProgressIndicator(color: Colors.pinkAccent),
              SizedBox(height: 16),
              Text(
                "Đang khởi động...",
                style: TextStyle(color: Colors.white54, fontSize: 14),
              ),
            ],
          ),
        ),
      );
    }

    // Màn hình đăng nhập bình thường (giữ nguyên code cũ)
    return Scaffold(
      backgroundColor: const Color(0xFF1A1A2E),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(30),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.videogame_asset, size: 100, color: Colors.cyanAccent),
              const SizedBox(height: 20),
              const Text(
                "CARO MASTER",
                style: TextStyle(color: Colors.white, fontSize: 32, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 10),
              const Text(
                "Đăng nhập để chiến ngay",
                style: TextStyle(color: Colors.white54, fontSize: 14),
              ),
              const SizedBox(height: 50),

              TextField(
                controller: _usernameController,
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.person, color: Colors.cyanAccent),
                  hintText: "Tên đăng nhập",
                  hintStyle: const TextStyle(color: Colors.white38),
                  filled: true,
                  fillColor: const Color(0xFF0F3460),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
              const SizedBox(height: 15),

              TextField(
                controller: _passwordController,
                obscureText: true,
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.lock, color: Colors.cyanAccent),
                  hintText: "Mật khẩu",
                  hintStyle: const TextStyle(color: Colors.white38),
                  filled: true,
                  fillColor: const Color(0xFF0F3460),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
              const SizedBox(height: 30),

              SizedBox(
                width: double.infinity,
                height: 55,
                child: ElevatedButton(
                  onPressed: _handleLogin,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.pinkAccent,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    elevation: 5,
                  ),
                  child: const Text(
                    "ĐĂNG NHẬP",
                    style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16),
                  ),
                ),
              ),
              const SizedBox(height: 20),

              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Text("Chưa có tài khoản? ", style: TextStyle(color: Colors.white60)),
                  GestureDetector(
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const RegisterScreen()),
                    ),
                    child: const Text(
                      "Đăng ký ngay",
                      style: TextStyle(color: Colors.cyanAccent, fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}