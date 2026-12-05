// lib/ChatRelatedPages/chat_service.dart

import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'chat_list_model.dart';

class ChatService {
  static const String _baseUrl = 'https://ukilchai.abrdns.com/api/chat';

  static Future<String?> _getToken() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('jwt_token');
  }

  /// Returns the Messenger-style conversation list for [userId].
  ///
  /// Backend endpoint: GET /api/chat/seeFullChatList?userId=...
  /// Response: JSON array of:
  /// { id, title, otherUserIdOrGroupId, lastMessage, timeStamp, type, read }
  static Future<List<ChatListModel>> seeFullChatList(String userId) async {
    try {
      final token = await _getToken();
      if (token == null || token.isEmpty) {
        throw Exception('No authentication token');
      }

      final uri = Uri.parse('$_baseUrl/seeFullChatList')
          .replace(queryParameters: {'userId': userId});

      final response = await http.get(
        uri,
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
          'Authorization': 'Bearer $token',
        },
      ).timeout(const Duration(seconds: 20));

      if (response.statusCode != 200) {
        throw Exception(
          'Failed to load chat list (HTTP ${response.statusCode}): ${response.body}',
        );
      }

      final decoded = jsonDecode(response.body);

      // Accept either a bare array or { data: [...] }.
      final List<dynamic> raw;
      if (decoded is List) {
        raw = decoded;
      } else if (decoded is Map<String, dynamic> && decoded['data'] is List) {
        raw = decoded['data'] as List<dynamic>;
      } else {
        raw = const [];
      }

      final list = raw
          .whereType<Map<String, dynamic>>()
          .map(ChatListModel.fromJson)
          .toList();

      // Sort newest-first (defensive — server should already do it).
      list.sort((a, b) => b.timeStamp.compareTo(a.timeStamp));
      return list;
    } catch (e) {
      rethrow;
    }
  }
}