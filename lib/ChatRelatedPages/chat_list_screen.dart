// lib/ChatRelatedPages/chat_list_screen.dart

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'chat_list_model.dart';
import 'chat_service.dart';
import 'chat_screen.dart';
import 'chat_socket_service.dart';                 // your existing STOMP ws service
import '../GroupChat/GroupChatScreen.dart';
import '../GroupChat/GroupChatModels.dart';
import '../GroupChat/GroupChatServices.dart';
import '../GroupChat/GroupChatWebSocket.dart';      // your existing group ws service

/// Register this once in `main.dart`:
///   final routeObserver = RouteObserver<ModalRoute<void>>();
///   MaterialApp(navigatorObservers: [routeObserver], ...)
/// and make it accessible to this screen (pass it in or use a global).
/// The screen below uses a simple static accessor to keep this file standalone.
class ChatListRouteObserver extends RouteObserver<ModalRoute<void>> {
  static final ChatListRouteObserver instance = ChatListRouteObserver._();
  ChatListRouteObserver._();
}

class ChatListScreen extends StatefulWidget {
  final String currentUserId;
  final String currentUserName;

  const ChatListScreen({
    super.key,
    required this.currentUserId,
    required this.currentUserName,
  });

  @override
  State<ChatListScreen> createState() => _ChatListScreenState();
}

class _ChatListScreenState extends State<ChatListScreen>
    with RouteAware {
  final TextEditingController _searchController = TextEditingController();

  List<ChatListModel> _all = [];
  bool _isLoading = true;
  String? _error;

  // ---- Polling + WS driven refresh ----
  Timer? _pollTimer;
  Timer? _debounceTimer;
  static const Duration _pollInterval = Duration(seconds: 5);

  // WS listeners we register and must clean up.
  Function(Map<String, dynamic>)? _wsMessageHandler;
  Function(bool)? _wsConnectionHandler;
  Function(GroupMessageModel)? _groupMessageHandler;

  bool _isRefreshing = false; // guard against overlapping fetches

  @override
  void initState() {
    super.initState();
    _attachWebSocket();
    _startPolling();
    _load(showLoading: true);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Subscribe to route changes so we can reload when the user comes back
    // from a chat detail screen.
    final route = ModalRoute.of(context);
    if (route is PageRoute) {
      ChatListRouteObserver.instance.subscribe(this, route);
    }
  }

  /// Called when the screen is re-entered after a child route pops.
  @override
  void didPopNext() {
    // A chat screen just closed — force a fresh list right now.
    _load(showLoading: false);
  }

  @override
  void dispose() {
    ChatListRouteObserver.instance.unsubscribe(this);
    _pollTimer?.cancel();
    _debounceTimer?.cancel();
    _detachWebSocket();
    _searchController.dispose();
    super.dispose();
  }

  // ==================== WebSocket hook-in ====================
  //
  // The list only needs to know *that* something changed — the server is
  // still the source of truth. So we debounce any WS event into a single
  // `_load()` call.

  void _attachWebSocket() {
    // 1-on-1 message listener
    _wsMessageHandler = (data) {
      final sender = (data['sender'] ?? '').toString();
      final receiver = (data['receiver'] ?? '').toString();
      // Only refresh if this involves me. Cheap filter to avoid
      // refreshing on unrelated traffic.
      if (sender == widget.currentUserId || receiver == widget.currentUserId) {
        _scheduleRefresh();
      }
    };
    ChatWebSocketService().onMessage = _wsMessageHandler;

    // Connection listener — when we reconnect, refresh immediately
    // so we don't miss anything that arrived while offline.
    _wsConnectionHandler = (connected) {
      if (connected) _scheduleRefresh();
    };
    ChatWebSocketService().onConnectionChanged = _wsConnectionHandler;

    // Group chat listener — any group message should nudge the list.
    _groupMessageHandler = (_) => _scheduleRefresh();
    GroupChatWebSocket.addMessageListener(_groupMessageHandler!);
  }

  void _detachWebSocket() {
    ChatWebSocketService().onMessage = null;
    ChatWebSocketService().onConnectionChanged = null;
    if (_groupMessageHandler != null) {
      GroupChatWebSocket.removeMessageListener(_groupMessageHandler!);
    }
  }

  void _startPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(_pollInterval, (_) {
      if (!mounted) return;
      _load(showLoading: false);
    });
  }

  /// Debounce: multiple WS events within 500 ms collapse into one refresh.
  void _scheduleRefresh() {
    _debounceTimer?.cancel();
    _debounceTimer = Timer(const Duration(milliseconds: 500), () {
      if (!mounted) return;
      _load(showLoading: false);
    });
  }

  // ==================== Load ====================

  Future<void> _load({bool showLoading = true}) async {
    if (!mounted) return;
    if (_isRefreshing) return; // avoid overlapping network calls
    _isRefreshing = true;

    if (showLoading && _all.isEmpty) {
      setState(() {
        _isLoading = true;
        _error = null;
      });
    }

    try {
      final list = await ChatService.seeFullChatList(widget.currentUserId);

      // Defensive: keep only rows that involve someone else.
      final filtered = list.where((c) {
        if (c.otherUserIdOrGroupId.trim().isEmpty) return false;
        if (!c.isGroup && c.otherUserIdOrGroupId == widget.currentUserId) {
          return false;
        }
        return true;
      }).toList();

      if (!mounted) return;
      setState(() {
        _all = filtered;
        _isLoading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _error = e.toString();
      });
    } finally {
      _isRefreshing = false;
    }
  }

  List<ChatListModel> get _visible {
    final q = _searchController.text.trim().toLowerCase();
    if (q.isEmpty) return _all;
    return _all.where((c) {
      return c.title.toLowerCase().contains(q) ||
          c.lastMessage.toLowerCase().contains(q);
    }).toList();
  }

  // ==================== Navigation ====================

  Future<void> _openConversation(ChatListModel item) async {
    if (item.isGroup) {
      bool isAdmin = false;
      try {
        final group = await GroupChatServices()
            .getGroupById(item.otherUserIdOrGroupId);
        isAdmin = (group as dynamic)?.creatorId == widget.currentUserId ||
            ((group as dynamic)?.admins is List &&
                ((group as dynamic).admins as List)
                    .contains(widget.currentUserId));
      } catch (_) {
        isAdmin = false;
      }

      if (!mounted) return;
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => GroupChatScreen(
            groupId: item.otherUserIdOrGroupId,
            groupName: item.title.isEmpty ? 'Group' : item.title,
            currentUserId: widget.currentUserId,
            currentUserName: widget.currentUserName,
            isAdmin: isAdmin,
          ),
        ),
      );
      // `didPopNext` will also fire — this is a belt-and-braces refresh.
      _load(showLoading: false);
      return;
    }

    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ChatScreen(
          currentUser: widget.currentUserId,
          otherUser: item.otherUserIdOrGroupId,
          othersName: item.title.isEmpty ? 'User' : item.title,
          myName: widget.currentUserName,
          otherUserId: item.otherUserIdOrGroupId,
        ),
      ),
    );
    _load(showLoading: false);
  }

  // ==================== Build ====================

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.grey[100],
      appBar: AppBar(
        title: const Text('Chats'),
        backgroundColor: Colors.green[700],
        foregroundColor: Colors.white,
        elevation: 0,
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: () => _load(showLoading: false),
            tooltip: 'Refresh',
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
            child: TextField(
              controller: _searchController,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                hintText: 'Search conversations',
                prefixIcon: const Icon(Icons.search),
                filled: true,
                fillColor: Colors.white,
                contentPadding: const EdgeInsets.symmetric(vertical: 0),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(24),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
          Expanded(child: _buildBody()),
        ],
      ),
    );
  }

  Widget _buildBody() {
    if (_isLoading && _all.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && _all.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.wifi_off, size: 64, color: Colors.red[300]),
              const SizedBox(height: 16),
              Text(
                'Could not load chats',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: Colors.red[300],
                ),
              ),
              const SizedBox(height: 8),
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.grey[600], fontSize: 12),
              ),
              const SizedBox(height: 16),
              ElevatedButton(
                onPressed: () => _load(showLoading: true),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.green[700],
                ),
                child: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }

    final visible = _visible;
    if (visible.isEmpty) {
      return RefreshIndicator(
        onRefresh: () => _load(showLoading: false),
        child: ListView(
          children: [
            const SizedBox(height: 120),
            Icon(Icons.forum_outlined, size: 64, color: Colors.grey[400]),
            const SizedBox(height: 12),
            Center(
              child: Text(
                _searchController.text.isEmpty
                    ? 'No conversations yet'
                    : 'No matches',
                style: TextStyle(fontSize: 16, color: Colors.grey[600]),
              ),
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: () => _load(showLoading: false),
      color: Colors.green[700],
      child: ListView.separated(
        itemCount: visible.length,
        separatorBuilder: (_, __) => const Divider(
          height: 1,
          indent: 76,
          endIndent: 12,
        ),
        itemBuilder: (context, index) {
          final item = visible[index];
          return _ConversationTile(
            item: item,
            onTap: () => _openConversation(item),
          );
        },
      ),
    );
  }
}

// ==================== Conversation Tile ====================

class _ConversationTile extends StatelessWidget {
  final ChatListModel item;
  final VoidCallback onTap;

  const _ConversationTile({required this.item, required this.onTap});

  String _timeAgo(DateTime t) {
    if (t.millisecondsSinceEpoch == 0) return '';
    final diff = DateTime.now().difference(t);
    if (diff.inDays > 7) return DateFormat('MMM d').format(t);
    if (diff.inDays > 0) return '${diff.inDays}d';
    if (diff.inHours > 0) return '${diff.inHours}h';
    if (diff.inMinutes > 0) return '${diff.inMinutes}m';
    return 'now';
  }

  String _avatarInitial() {
    final t = item.title.trim();
    if (t.isEmpty) return item.isGroup ? 'G' : 'U';
    return t[0].toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final unread = !item.read;
    final timeAgo = _timeAgo(item.timeStamp);

    return Material(
      color: Colors.white,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          child: Row(
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  CircleAvatar(
                    radius: 26,
                    backgroundColor: item.isGroup
                        ? Colors.green[100]
                        : Colors.blue[100],
                    child: item.isGroup
                        ? Icon(
                            Icons.group,
                            color: Colors.green[700],
                            size: 26,
                          )
                        : Text(
                            _avatarInitial(),
                            style: TextStyle(
                              color: Colors.blue[700],
                              fontWeight: FontWeight.bold,
                              fontSize: 18,
                            ),
                          ),
                  ),
                  if (unread)
                    Positioned(
                      right: -2,
                      top: -2,
                      child: Container(
                        width: 12,
                        height: 12,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Colors.green[700],
                          border: Border.all(color: Colors.white, width: 2),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            item.title.isEmpty
                                ? (item.isGroup ? 'Group' : 'User')
                                : item.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight:
                                  unread ? FontWeight.w700 : FontWeight.w600,
                              color: Colors.black87,
                            ),
                          ),
                        ),
                        if (timeAgo.isNotEmpty) ...[
                          const SizedBox(width: 8),
                          Text(
                            timeAgo,
                            style: TextStyle(
                              fontSize: 12,
                              color: unread
                                  ? Colors.green[700]
                                  : Colors.grey[500],
                              fontWeight:
                                  unread ? FontWeight.w600 : FontWeight.normal,
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        if (item.isGroup)
                          Padding(
                            padding: const EdgeInsets.only(right: 4),
                            child: Icon(
                              Icons.group,
                              size: 12,
                              color: Colors.green[700],
                            ),
                          ),
                        Expanded(
                          child: Text(
                            item.lastMessage.isEmpty
                                ? 'No messages yet'
                                : item.lastMessage,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              color: unread
                                  ? Colors.black87
                                  : Colors.grey[600],
                              fontWeight:
                                  unread ? FontWeight.w500 : FontWeight.normal,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}