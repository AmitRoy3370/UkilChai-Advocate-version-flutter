// lib/ChatRelatedPages/chat_list_model.dart

class ChatListModel {
  final String id;
  final String title;
  final String otherUserIdOrGroupId;
  final String lastMessage;
  final DateTime timeStamp;
  final String type; // "Chat" | "GroupChat"
  final bool read;

  ChatListModel({
    required this.id,
    required this.title,
    required this.otherUserIdOrGroupId,
    required this.lastMessage,
    required this.timeStamp,
    required this.type,
    required this.read,
  });

  bool get isGroup => type == 'GroupChat';

  factory ChatListModel.fromJson(Map<String, dynamic> json) {
    return ChatListModel(
      id: (json['id'] ?? '').toString(),
      title: (json['title'] ?? '').toString().trim(),
      otherUserIdOrGroupId:
          (json['otherUserIdOrGroupId'] ?? '').toString(),
      lastMessage: (json['lastMessage'] ?? '').toString(),
      timeStamp: json['timeStamp'] != null
          ? DateTime.parse(json['timeStamp'].toString()).toLocal()
          : DateTime.fromMillisecondsSinceEpoch(0),
      type: (json['type'] ?? 'Chat').toString(),
      read: json['read'] == true,
    );
  }

  ChatListModel copyWith({
    String? id,
    String? title,
    String? otherUserIdOrGroupId,
    String? lastMessage,
    DateTime? timeStamp,
    String? type,
    bool? read,
  }) {
    return ChatListModel(
      id: id ?? this.id,
      title: title ?? this.title,
      otherUserIdOrGroupId:
          otherUserIdOrGroupId ?? this.otherUserIdOrGroupId,
      lastMessage: lastMessage ?? this.lastMessage,
      timeStamp: timeStamp ?? this.timeStamp,
      type: type ?? this.type,
      read: read ?? this.read,
    );
  }
}