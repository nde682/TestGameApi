// File: lib/data/models/game_action.dart

class GameAction {
  final String type; 
  final String roomId;
  final String? playerId; // Thêm trường này
  final int x;
  final int y;
  final Map<String, String>? board; // Thêm trường này để lưu bàn cờ
  final List<String>? players;      // Thêm trường này
  final bool ruleBlock2Ends;
  final String content; 

  GameAction({
    this.type = "",
    required this.roomId,
    this.playerId,
    this.x = -1,
    this.y = -1,
    this.board,
    this.players,
    this.ruleBlock2Ends = false,
    this.content = "",
  });

  // Chuyển đối tượng thành JSON khớp 100% với cấu trúc yêu cầu của Server
  Map<String, dynamic> toJson() {
    Map<String, dynamic> payloadData = {};

    if (type == "SEND_ACTION") {
      payloadData = {
        'playerId': playerId,
        'x': x,
        'y': y,
        'gameState': {
          'board': board ?? {},
          'players': players ?? [],
          'ruleBlock2Ends': ruleBlock2Ends,
        },
      };
    } else if (type == "SEND_CHAT") {
      payloadData = {
        'text': content,
      };
    }

    return {
      'type': type,
      'roomId': roomId,
      'payload': payloadData,
    };
  }
}