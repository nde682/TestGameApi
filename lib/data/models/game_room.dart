class GameRoom {
  String roomId;
  String status; // WAITING, PLAYING, FINISHED
  Map<String, String> board; // key: "x,y", value: "X" or "O"
  List<Player> players;
  bool ruleBlock2Ends;
  String? currentTurn;
  String? winner;

  // Giữ lại cục gameState gốc từ server để dễ parse lại & trả về toJson
  Map<String, dynamic> rawGameState; 

  GameRoom({
    required this.roomId,
    required this.status,
    required this.board,
    required this.players,
    required this.ruleBlock2Ends,
    required this.rawGameState,
    this.currentTurn,
    this.winner,
  });

  factory GameRoom.fromJson(Map<String, dynamic> json) {
    List<String> pIds = [];
    if (json['players'] != null) {
      pIds = List<String>.from(json['players']);
    }

    Map<String, dynamic> gameState = json['gameState'] ?? {};
    
    // Parse board
    Map<String, String> parsedBoard = {};
    if (gameState['board'] != null) {
      final boardRaw = gameState['board'] as Map<String, dynamic>;
      boardRaw.forEach((key, value) {
        parsedBoard[key] = value.toString();
      });
    }

    bool parsedRule = gameState['ruleBlock2Ends'] ?? false;

    // Parse players
    List<Player> parsedPlayers = [];
    for (int i = 0; i < pIds.length; i++) {
      parsedPlayers.add(Player(
        id: 0,
        username: pIds[i], 
        displayName:  pIds[i],
        avatar: "", 
        role: i == 0 ? "HOST" : "GUEST",
        side: i == 0 ? "X" : "O",
        isReady: gameState['ready_${pIds[i]}'] == true,
        coin: 0,
      ));
    }

    return GameRoom(
      roomId: json['roomId'] ?? "",
      status: json['status'] ?? "WAITING",
      board: parsedBoard,
      players: parsedPlayers,
      ruleBlock2Ends: parsedRule,
      rawGameState: gameState,
      currentTurn: json['currentTurn'],
      winner: gameState['winnerId'],
    );
  }

  // --- HÀM CẬP NHẬT KHI CÓ NƯỚC ĐI MỚI (TỪ SERVER GỬI VỀ) ---
  void updateGameState(Map<String, dynamic> newState, String nextTurn) {
    rawGameState = newState;
    currentTurn = nextTurn;
    
    // Cập nhật lại bàn cờ mới
    if (newState['board'] != null) {
      Map<String, String> newBoard = {};
      (newState['board'] as Map<String, dynamic>).forEach((key, value) {
        newBoard[key] = value.toString();
      });
      board = newBoard;
    }
    
    // Cập nhật winner nếu có
    if (newState['winnerId'] != null) {
      winner = newState['winnerId'];
    }
  }

  // Cung cấp toJson() để GameProvider dùng khi cần
  Map<String, dynamic> toJson() {
    return {
      'roomId': roomId,
      'status': status,
      'players': players.map((p) => p.username).toList(), // Trả về list ID
      'gameState': rawGameState,
      'currentTurn': currentTurn,
    };
  }
}

class Player {
  int id;
  String username;
  String displayName;
  String avatar;
  String role;
  String side;
  bool isReady;
  int coin;

  Player({
    required this.id,
    required this.username,
    required this.displayName,
    required this.avatar,
    required this.role,
    required this.side,
    required this.isReady,
    required this.coin,
  });
}