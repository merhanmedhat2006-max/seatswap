import 'package:flutter/material.dart';

import '../i18n.dart';
import '../models.dart';
import '../photos.dart';
import '../repo.dart';
import '../notify_system.dart';
import '../theme.dart';
import '../widgets.dart';
import '../errors.dart';

/// Chat between the rider and the driver of one ride. Messages arrive over
/// Supabase Realtime, so nothing here polls.
class RideChatScreen extends StatefulWidget {
  const RideChatScreen({
    super.key,
    required this.repo,
    required this.bookingId,
    required this.counterpartName,
    this.counterpartAvatar = '',
  });

  final SeatRepo repo;
  final String bookingId;
  final String counterpartName;
  final String counterpartAvatar;

  @override
  State<RideChatScreen> createState() => _RideChatScreenState();
}

class _RideChatScreenState extends State<RideChatScreen> {
  final TextEditingController _input = TextEditingController();
  bool _sending = false;

  /// Created once for this open thread. Building a new stream inside build()
  /// subscribes a second channel on every rebuild, which is how the same
  /// message could end up on screen twice.
  late final Stream<List<ChatMessage>> _stream =
      widget.repo.messages(widget.bookingId);

  @override
  void initState() {
    super.initState();
    // While this thread is on screen her messages are in front of her, so they
    // do not also ring as notifications.
    openChatBookingId = widget.bookingId;
  }

  @override
  void dispose() {
    if (openChatBookingId == widget.bookingId) openChatBookingId = null;
    _input.dispose();
    super.dispose();
  }

  /// One entry per message id, in send order, so a local copy and the realtime
  /// row for the same message collapse into one bubble.
  List<ChatMessage> _byId(List<ChatMessage> rows) {
    final Map<String, ChatMessage> unique = <String, ChatMessage>{};
    for (final ChatMessage m in rows) {
      unique[m.id.isEmpty
          ? '${m.senderId}-${m.createdAt.microsecondsSinceEpoch}'
          : m.id] = m;
    }
    return unique.values.toList()
      ..sort((ChatMessage a, ChatMessage b) => a.createdAt.compareTo(b.createdAt));
  }

  Future<void> _send() async {
    final String text = _input.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      await widget.repo.sendMessage(widget.bookingId, text);
      _input.clear();
    } catch (e) {
      if (mounted) toast(context, friendly(e, fallback: T('مش قادر أبعت', 'Could not send')));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final String me = widget.repo.profile.id;
    return Scaffold(
      appBar: AppBar(
        leading: Padding(
          padding: const EdgeInsets.all(8),
          child: AvatarPhoto(
            repo: widget.repo,
            path: widget.counterpartAvatar,
            name: widget.counterpartName,
            size: 34,
          ),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(T('محادثة الرحلة', 'Ride chat'),
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            Text(widget.counterpartName,
                style: const TextStyle(fontSize: 11.5, color: C.muted)),
          ],
        ),
      ),
      body: Column(
        children: <Widget>[
          Expanded(
            child: StreamBuilder<List<ChatMessage>>(
              stream: _stream,
              builder: (BuildContext context,
                  AsyncSnapshot<List<ChatMessage>> snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting &&
                    !snapshot.hasData) {
                  return const Center(
                      child: CircularProgressIndicator(color: C.cyan));
                }
                final List<ChatMessage> messages =
                    _byId(snapshot.data ?? <ChatMessage>[]);
                if (messages.isEmpty) {
                  return EmptyState(
                    icon: Icons.chat_bubble_outline,
                    title: T('لسه مفيش رسايل', 'No messages yet'),
                    subtitle: T('ابعت أول رسالة للسواق',
                        'Send the first message'),
                  );
                }
                return ListView.builder(
                  reverse: true,
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                  itemCount: messages.length,
                  itemBuilder: (BuildContext context, int index) {
                    final ChatMessage m = messages[messages.length - 1 - index];
                    final bool mine = m.senderId == me;
                    return Align(
                      alignment: mine
                          ? AlignmentDirectional.centerEnd
                          : AlignmentDirectional.centerStart,
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 10),
                        constraints: BoxConstraints(
                            maxWidth: MediaQuery.of(context).size.width * 0.75),
                        decoration: BoxDecoration(
                          color: mine ? C.navy : Colors.white,
                          borderRadius: BorderRadius.circular(14),
                          border: mine ? null : Border.all(color: C.line),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              m.body,
                              style: TextStyle(
                                fontSize: 13.5,
                                height: 1.45,
                                color: mine ? Colors.white : C.ink,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              clockTime(m.createdAt),
                              style: TextStyle(
                                fontSize: 9.5,
                                color: mine ? Colors.white70 : C.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
          SafeArea(
            top: false,
            child: Container(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              color: Colors.white,
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: TextField(
                      controller: _input,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _send(),
                      decoration: InputDecoration(
                        hintText: T('اكتب رسالة', 'Write a message'),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    onPressed: _sending ? null : _send,
                    style: IconButton.styleFrom(backgroundColor: C.navy),
                    icon: _sending
                        ? const SizedBox(
                            height: 16,
                            width: 16,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.white))
                        : const Icon(Icons.send, color: Colors.white, size: 18),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
