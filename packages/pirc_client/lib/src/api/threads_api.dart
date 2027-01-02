import 'package:meta/meta.dart';

import '../api_client.dart';
import '../errors.dart';
import '../json.dart';
import '../models/shared_file.dart';
import '../timeline/snapshot_state.dart' show interactionFromJson;
import '../timeline/types.dart' show Interaction;
import 'pots_api.dart';

/// The newest message of a thread, as the chat list shows it.
///
/// Provisional: the Gateway adds `lastMessage` in M7 step 0.
@immutable
class ThreadLastMessage {
  const ThreadLastMessage({
    this.authorKind = '',
    this.authorId,
    this.authorName,
    this.authorAppearance,
    this.firstLine = '',
    this.createdAt = 0,
  });

  factory ThreadLastMessage.fromJson(Object? json) => ThreadLastMessage(
    authorKind: str(field(json, 'authorKind')) ?? '',
    authorId: text(field(json, 'authorId')),
    authorName: str(field(json, 'authorName')),
    authorAppearance: PotAppearance.fromJson(field(json, 'authorAppearance')),
    firstLine:
        str(field(json, 'body'))?.split('\n').first ??
        str(field(json, 'firstLine')) ??
        '',
    createdAt: number(field(json, 'createdAt')) ?? 0,
  );

  /// `user`, `pot` or `system`.
  final String authorKind;
  final String? authorId;

  /// A deleted pot's name.
  final String? authorName;

  /// A deleted pot's look: a creature or a solid colour as it was, or the
  /// default creature when it had a picture. Null while the pot exists.
  final PotAppearance? authorAppearance;
  final String firstLine;
  final int createdAt;
}

/// A conversation: a pot's direct thread, a group, or a DM between two pots.
@immutable
class PotThread {
  const PotThread({
    required this.id,
    required this.kind,
    this.name = '',
    this.avatarColor,
    this.avatarCustomColor,
    this.avatarImage,
    this.hostPotId,
    this.projectId,
    this.pots = const [],
    this.lastSeq = 0,
    this.updatedAt = 0,
    this.revision = 0,
    this.unread = 0,
    this.lastMessage,
    this.deletedPotAppearance,
    this.cleanupPending = false,
  });

  factory PotThread.fromJson(Object? json) => PotThread(
    id: text(field(json, 'id')) ?? '',
    kind: str(field(json, 'kind')) ?? '',
    name: str(field(json, 'name')) ?? '',
    avatarColor: number(field(json, 'avatarColor')),
    avatarCustomColor: str(field(json, 'avatarCustomColor')),
    avatarImage: str(field(json, 'avatarImage')),
    hostPotId: text(field(json, 'hostPotId')),
    projectId: text(field(json, 'projectId')),
    pots: [
      for (final pot in array(field(json, 'pots')) ?? const []) ?text(pot),
    ],
    lastSeq: number(field(json, 'lastSeq')) ?? 0,
    updatedAt: number(field(json, 'updatedAt')) ?? 0,
    revision: number(field(json, 'revision')) ?? 0,
    unread: number(field(json, 'unread')) ?? 0,
    lastMessage: field(json, 'lastMessage') is Map
        ? ThreadLastMessage.fromJson(field(json, 'lastMessage'))
        : null,
    deletedPotAppearance: PotAppearance.fromJson(
      field(json, 'deletedPotAppearance'),
    ),
    cleanupPending: field(json, 'cleanupPending') == true,
  );

  final String id;

  /// `direct`, `group` or `pot_dm`.
  final String kind;

  /// A group's name, or a deleted pot's name on its old threads.
  final String name;

  /// A group's colour, 1–5.
  final int? avatarColor;

  /// A group's own colour, `#RRGGBB`, shown in place of [avatarColor], which
  /// is then the nearest given one.
  final String? avatarCustomColor;

  /// A group's image ID (provisional, step 0).
  final String? avatarImage;
  final String? hostPotId;
  final String? projectId;

  /// The member pots: the direct thread's pot, a DM's two, a group's members.
  final List<String> pots;
  final int lastSeq;
  final int updatedAt;

  /// Sent back with a group edit (provisional, step 0).
  final int revision;

  /// Messages after the read position (provisional, step 0).
  final int unread;

  /// Provisional, step 0.
  final ThreadLastMessage? lastMessage;

  /// A direct thread whose pot was deleted: the look the pot had (a creature
  /// or a solid colour, or the default creature when it had a picture), for
  /// the row. Null while the pot exists: its look is the pot's own.
  final PotAppearance? deletedPotAppearance;

  /// A deleted pot's direct thread while its files are still on their host,
  /// which has not confirmed their removal.
  final bool cleanupPending;

  bool get isDirect => kind == 'direct';
  bool get isGroup => kind == 'group';
  bool get isPotDm => kind == 'pot_dm';
}

/// What a system message points at. The item's own route has its state.
@immutable
sealed class ThreadCard {
  const ThreadCard();

  /// The card of a message, or null when it has none.
  static ThreadCard? fromJson(Object? json) {
    if (json is! Map) return null;
    String id(String key) => text(field(json, key)) ?? '';
    return switch (str(field(json, 'kind'))) {
      'model_approval' => ModelApprovalCard(id('approvalId')),
      'budget_request' => BudgetRequestCard(id('requestId')),
      'work' => WorkSessionCard(
        workId: id('workId'),
        sessionId: id('sessionId'),
      ),
      'handover' => HandoverCard(id('handoverId')),
      'loop_guard' => LoopGuardCard(id('rootId')),
      'effect_approval' => EffectApprovalCard(id('approvalId')),
      'notice' => NoticeCard(
        code: str(field(json, 'code')) ?? '',
        potId: text(field(json, 'potId')),
        values: switch (field(json, 'values')) {
          final Map values => values.cast(),
          _ => const {},
        },
      ),
      'question' => PotQuestionCard(
        sessionId: id('sessionId'),
        interaction: interactionFromJson(field(json, 'interaction')),
      ),
      final kind => UnknownCard(kind ?? '', json.cast()),
    };
  }

  String get kind;
}

/// `GET /api/model-approvals/{approvalId}`.
final class ModelApprovalCard extends ThreadCard {
  const ModelApprovalCard(this.approvalId);
  final String approvalId;
  @override
  String get kind => 'model_approval';
}

/// `GET /api/budget-requests/{requestId}`.
final class BudgetRequestCard extends ThreadCard {
  const BudgetRequestCard(this.requestId);
  final String requestId;
  @override
  String get kind => 'budget_request';
}

/// `GET /api/pot-works/{workId}`; the work runs in [sessionId].
final class WorkSessionCard extends ThreadCard {
  const WorkSessionCard({required this.workId, required this.sessionId});
  final String workId;
  final String sessionId;
  @override
  String get kind => 'work';
}

/// `GET /api/handovers/{handoverId}`: a pot proposes a handover.
final class HandoverCard extends ThreadCard {
  const HandoverCard(this.handoverId);
  final String handoverId;
  @override
  String get kind => 'handover';
}

/// `GET /api/causal-roots/{rootId}`: the loop guard suspended the root.
final class LoopGuardCard extends ThreadCard {
  const LoopGuardCard(this.rootId);
  final String rootId;
  @override
  String get kind => 'loop_guard';
}

/// `GET /api/effect-approvals/{approvalId}`: the gate asks before a call.
final class EffectApprovalCard extends ThreadCard {
  const EffectApprovalCard(this.approvalId);
  final String approvalId;

  @override
  String get kind => 'effect_approval';
}

/// The pot asks the user; answered in the chat.
final class PotQuestionCard extends ThreadCard {
  const PotQuestionCard({required this.sessionId, required this.interaction});

  /// The pot's session, whose interaction route takes the answer.
  final String sessionId;
  final Interaction interaction;
  @override
  String get kind => 'question';
}

/// What a Gateway notice says, as a code with values. The message's body
/// keeps the English sentence.
final class NoticeCard extends ThreadCard {
  const NoticeCard({required this.code, this.potId, this.values = const {}});

  final String code;
  final String? potId;
  final Map<String, Object?> values;
  @override
  String get kind => 'notice';
}

/// A card kind this client does not know; shown as a plain notice.
final class UnknownCard extends ThreadCard {
  const UnknownCard(this.kind, this.raw);
  @override
  final String kind;
  final Map<String, Object?> raw;
}

/// One item a confirmed handover moved, as a message's label names it.
@immutable
class MessageHandoverItem {
  const MessageHandoverItem({
    required this.kind,
    required this.ref,
    this.label = '',
    this.fit = 'ok',
  });

  factory MessageHandoverItem.fromJson(Object? json) => MessageHandoverItem(
    kind: str(field(json, 'kind')) ?? '',
    ref: text(field(json, 'ref')) ?? '',
    label: str(field(json, 'label')) ?? '',
    fit: str(field(json, 'fit')) ?? 'ok',
  );

  /// `responsibility`, `reminder`, `work` or `group_host`; another value is
  /// kept as it comes.
  final String kind;
  final String ref;
  final String label;

  /// `ok`, `narrowed` or `stop`: an item that stopped did not move.
  final String fit;

  bool get isWork => kind == 'work';
}

/// A confirmed handover made from a message (`features.messageHandovers`):
/// enough to draw its label without another request. The whole handover is
/// `GET /api/handovers/{id}`.
@immutable
class MessageHandover {
  const MessageHandover({
    required this.id,
    this.fromPotId,
    this.toKind = 'user',
    this.toPotId,
    this.toName,
    this.state = 'applied',
    this.appliedAt = 0,
    this.items = const [],
  });

  factory MessageHandover.fromJson(Object? json) => MessageHandover(
    id: text(field(json, 'id')) ?? '',
    fromPotId: text(field(json, 'fromPotId')),
    toKind: str(field(json, 'toKind')) ?? 'user',
    toPotId: text(field(json, 'toPotId')),
    toName: text(field(json, 'toName')),
    state: str(field(json, 'state')) ?? 'applied',
    appliedAt: number(field(json, 'appliedAt')) ?? 0,
    items: [
      for (final item in array(field(json, 'items')) ?? const [])
        MessageHandoverItem.fromJson(item),
    ],
  );

  final String id;

  /// Null once the giving pot is deleted.
  final String? fromPotId;

  /// `pot` or `user`.
  final String toKind;

  /// The pot that took over; null for the user and once that pot is deleted.
  final String? toPotId;

  /// The receiving pot's name, once it is deleted.
  final String? toName;

  /// Always `applied`: only confirmed handovers are listed.
  final String state;
  final int appliedAt;
  final List<MessageHandoverItem> items;

  /// The items that moved: those that did not stop at the receiver.
  Iterable<MessageHandoverItem> get moved =>
      items.where((item) => item.fit != 'stop');
}

/// One message in a thread.
@immutable
class ThreadMessage {
  const ThreadMessage({
    required this.id,
    required this.threadId,
    required this.seq,
    required this.authorKind,
    this.authorId,
    this.authorName,
    this.authorAppearance,
    this.body = '',
    this.cut = false,
    this.mentions = const [],
    this.all = false,
    this.createdAt = 0,
    this.card,
    this.senderTrust,
    this.wakeId,
    this.handovers = const [],
    this.files = const [],
    this.onlyFiles = false,
  });

  factory ThreadMessage.fromJson(Object? json) => ThreadMessage(
    id: text(field(json, 'id')) ?? '',
    threadId: text(field(json, 'threadId')) ?? '',
    seq: number(field(json, 'seq')) ?? 0,
    authorKind: str(field(json, 'authorKind')) ?? '',
    authorId: text(field(json, 'authorId')),
    authorName: str(field(json, 'authorName')),
    authorAppearance: PotAppearance.fromJson(field(json, 'authorAppearance')),
    body: str(field(json, 'body')) ?? '',
    cut: field(json, 'cut') == true,
    mentions: [
      for (final pot in array(field(json, 'mentions')) ?? const []) ?text(pot),
    ],
    all: field(json, 'all') == true,
    createdAt: number(field(json, 'createdAt')) ?? 0,
    card: ThreadCard.fromJson(field(json, 'card')),
    senderTrust: str(field(json, 'senderTrust')),
    wakeId: text(field(json, 'wakeId')),
    handovers: [
      for (final handover in array(field(json, 'handovers')) ?? const [])
        MessageHandover.fromJson(handover),
    ],
    files: [
      for (final file in array(field(json, 'files')) ?? const [])
        ?SharedFile.fromJson(file),
    ],
    onlyFiles: field(json, 'onlyFiles') == true,
  );

  final String id;
  final String threadId;
  final int seq;

  /// `user`, `pot` or `system`.
  final String authorKind;

  /// The pot's ID when a pot wrote it; kept after the pot is deleted.
  final String? authorId;

  /// Set only when the author pot was deleted: its name.
  final String? authorName;

  /// Set only when the author pot was deleted: its look (a creature or a
  /// solid colour as it was, or the default creature when it had a picture).
  final PotAppearance? authorAppearance;
  final String body;

  /// [body] is the first part of a longer answer; [ThreadsApi.fullText] has
  /// all of it. False on a Gateway without `features.messageFullText`.
  final bool cut;

  /// Pot IDs the user mentioned.
  final List<String> mentions;

  /// The user woke every member.
  final bool all;
  final int createdAt;
  final ThreadCard? card;

  /// A pot's message: its sender's context trust when it was sent (P42),
  /// `clean` or `external`.
  final String? senderTrust;

  /// The reply (`GET /api/threads/{id}/replies`) that produced this pot
  /// message; null for every other message and on a Gateway without
  /// `features.threadReplies`.
  final String? wakeId;

  /// The confirmed handovers made from this message, oldest first; empty
  /// when there are none and on a Gateway without
  /// `features.messageHandovers`. Only a handover that recorded this message
  /// as its source is listed: the app never gives one to the latest message.
  final List<MessageHandover> handovers;

  /// The files that came with the message, in their order.
  final List<SharedFile> files;

  /// The message is its [files] alone: [body] names them, for an app that
  /// shows none.
  final bool onlyFiles;

  /// What the author wrote.
  String get words => onlyFiles && files.isNotEmpty ? '' : body;

  bool get fromUser => authorKind == 'user';
  bool get fromPot => authorKind == 'pot';
  bool get isSystem => authorKind == 'system';

  /// The author pot was deleted; show [authorName] instead of its profile.
  bool get authorDeleted => authorName != null;
}

/// Where a reply is: the phases of a pot's round for one message.
///
/// An open reply is [received], [thinking], [replying] or [stopping]; the
/// rest are over. A phase this client does not know is [unknown].
enum ReplyPhase {
  /// Queued for the pot, or being sent to it.
  received,

  /// The pot's session took the message; nothing is written yet.
  thinking,

  /// The session wrote its first text. The reply is posted when the run ends.
  replying,

  /// A stop was asked and its outcome is not known yet.
  stopping,

  /// Ended; [ThreadReply.messageIds] are the messages it produced (maybe
  /// none).
  done,

  /// Ended without an answer; [ThreadReply.reason] says why.
  failed,

  /// The Gateway did not deliver it; [ThreadReply.reason] says why.
  refused,

  /// Ended because the user stopped it; no answer was posted.
  stopped,

  /// A phase a newer Gateway added.
  unknown;

  static ReplyPhase parse(String? name) => ReplyPhase.values.firstWhere(
    (phase) => phase.name == name && phase != unknown,
    orElse: () => unknown,
  );

  /// Not over yet.
  bool get isOpen => switch (this) {
    received || thinking || replying || stopping => true,
    _ => false,
  };

  /// The pot has the message and the run goes on (the three dots, once the
  /// reply is [replying]).
  bool get isRunning => this == thinking || this == replying;
}

/// One reply round of a pot in a thread (`GET /api/threads/{id}/replies`).
///
/// A hint only prompts a read: apply a reply only when its [version] is
/// newer than the one held, and treat one past [expiresAt] (on the
/// Gateway's clock, see [ThreadReplies.now]) as not in progress.
@immutable
class ThreadReply {
  const ThreadReply({
    required this.id,
    required this.threadId,
    required this.potId,
    required this.phase,
    required this.version,
    this.triggerMessageId,
    this.createdAt = 0,
    this.startedAt,
    this.expiresAt,
    this.settledAt,
    this.messageIds = const [],
    this.reason,
    this.waiting,
    this.checking = false,
    this.joined = false,
    this.busyElsewhere = false,
    this.asking = false,
    this.notSent = false,
  });

  factory ThreadReply.fromJson(Object? json) => ThreadReply(
    id: text(field(json, 'id')) ?? '',
    threadId: text(field(json, 'threadId')) ?? '',
    potId: text(field(json, 'potId')) ?? '',
    triggerMessageId: text(field(json, 'triggerMessageId')),
    phase: ReplyPhase.parse(str(field(json, 'phase'))),
    version: number(field(json, 'version')) ?? 0,
    createdAt: number(field(json, 'createdAt')) ?? 0,
    startedAt: number(field(json, 'startedAt')),
    expiresAt: number(field(json, 'expiresAt')),
    settledAt: number(field(json, 'settledAt')),
    messageIds: [
      for (final id in array(field(json, 'messageIds')) ?? const []) ?text(id),
    ],
    reason: str(field(json, 'reason')),
    waiting: str(field(json, 'waiting')),
    checking: field(json, 'checking') == true,
    joined: field(json, 'joined') == true,
    busyElsewhere: field(json, 'busyElsewhere') == true,
    asking: field(json, 'asking') == true,
    notSent: field(json, 'notSent') == true,
  );

  final String id;
  final String threadId;
  final String potId;

  /// The message that caused the round.
  final String? triggerMessageId;
  final ReplyPhase phase;

  /// Up by one at every phase change.
  final int version;
  final int createdAt;

  /// When the pot's session took the message.
  final int? startedAt;

  /// While open: when the reply lapses unless the session shows signs of
  /// life, in the Gateway's clock. Null once over.
  final int? expiresAt;
  final int? settledAt;

  /// The pot's messages this round produced (also while it is open: a pot
  /// can write before it ends), oldest first.
  final List<String> messageIds;

  /// Why a [ReplyPhase.failed] or [ReplyPhase.refused] reply did not answer.
  final String? reason;

  /// Why a reply still queued waits (`features.messageTakeBack`): `paused`
  /// or `host_away`. Its message can be taken back meanwhile.
  final String? waiting;

  /// The Gateway does not know yet whether the pot got the message.
  final bool checking;

  /// Its message went into the reply that was under way.
  final bool joined;

  /// Still queued while the pot works on something outside this thread. Its
  /// message can be taken back meanwhile.
  final bool busyElsewhere;

  /// The pot asked the user something and waits for the answer.
  final bool asking;

  /// A stop met its message before the pot had it. It is not sent by itself
  /// and can be taken back (`features.messageNotSent`).
  final bool notSent;

  /// Whether the reply is still live at [now] (the Gateway's clock).
  bool liveAt(int now) =>
      phase.isOpen && (expiresAt == null || expiresAt! > now);
}

/// A thread's replies and the Gateway's clock when it answered.
@immutable
class ThreadReplies {
  const ThreadReplies({required this.replies, required this.now});

  factory ThreadReplies.fromJson(Object? json) => ThreadReplies(
    replies: [
      for (final reply in array(field(json, 'replies')) ?? const [])
        ThreadReply.fromJson(reply),
    ],
    now: number(field(json, 'now')) ?? 0,
  );

  /// Open and recently settled, oldest first.
  final List<ThreadReply> replies;

  /// The Gateway's clock (milliseconds): compare [ThreadReply.expiresAt]
  /// with it, not with the device's.
  final int now;
}

/// What a stop request found.
enum ReplyStopResult {
  /// Recorded; the session is being stopped.
  stopping,

  /// The round ended because of the stop.
  stopped,

  /// The reply had already ended on its own; nothing was stopped.
  tooLate,

  unknown;

  static ReplyStopResult parse(String? name) => switch (name) {
    'stopping' => stopping,
    'stopped' => stopped,
    'too_late' => tooLate,
    _ => unknown,
  };
}

/// The answer to stopping a reply.
@immutable
class ReplyStop {
  const ReplyStop({
    required this.reply,
    required this.result,
    required this.now,
  });

  factory ReplyStop.fromJson(Object? json) => ReplyStop(
    reply: ThreadReply.fromJson(field(json, 'reply')),
    result: ReplyStopResult.parse(str(field(json, 'result'))),
    now: number(field(json, 'now')) ?? 0,
  );

  final ThreadReply reply;
  final ReplyStopResult result;
  final int now;
}

/// A pot that a posted message did not wake, and why.
@immutable
class RefusedWake {
  const RefusedWake({required this.potId, this.code = '', this.reason = ''});

  factory RefusedWake.fromJson(Object? json) => RefusedWake(
    potId: text(field(json, 'potId')) ?? '',
    code: str(field(json, 'code')) ?? '',
    reason: str(field(json, 'reason')) ?? '',
  );

  final String potId;
  final String code;
  final String reason;
}

/// The answer to posting a message: it, the pots it woke, and those it did
/// not.
@immutable
class PostedMessage {
  const PostedMessage({
    required this.message,
    this.woken = const [],
    this.refused = const [],
  });

  factory PostedMessage.fromJson(Object? json) => PostedMessage(
    message: ThreadMessage.fromJson(field(json, 'message')),
    woken: [
      for (final pot in array(field(json, 'woken')) ?? const []) ?text(pot),
    ],
    refused: [
      for (final item in array(field(json, 'refused')) ?? const [])
        RefusedWake.fromJson(item),
    ],
  );

  final ThreadMessage message;
  final List<String> woken;
  final List<RefusedWake> refused;
}

/// `/api/threads`: conversations with and between pots.
class ThreadsApi {
  const ThreadsApi(this.api);
  final ApiClient api;

  static String path(String id) => '/api/threads/${Uri.encodeComponent(id)}';

  PotThread _thread(Object? reply) =>
      PotThread.fromJson(field(reply, 'thread'));

  Future<List<PotThread>> list() async => [
    for (final thread
        in array(field(await api.get('/api/threads'), 'threads')) ?? const [])
      PotThread.fromJson(thread),
  ];

  /// The pot's direct thread, made on first use.
  Future<PotThread> direct(String potId) async =>
      _thread(await api.get('/api/pots/${Uri.encodeComponent(potId)}/thread'));

  Future<PotThread> read(String id) async => _thread(await api.get(path(id)));

  /// A group of 2–16 member pots with a host among them.
  Future<PotThread> createGroup({
    required String name,
    required String hostPotId,
    required List<String> memberPotIds,
    int? avatarColor,
    String? avatarCustomColor,
    String? avatarImage,
    String? projectId,
    String? creationId,
  }) async => _thread(
    await api.post('/api/threads', {
      'name': name,
      'hostPotId': hostPotId,
      'memberPotIds': memberPotIds,
      'avatarColor': ?avatarColor,
      'avatarCustomColor': ?avatarCustomColor,
      'avatarImage': ?avatarImage,
      'projectId': ?projectId,
      'creationId': ?creationId,
    }),
  );

  /// Edits a group. [removeAvatarImage] sends `avatarImage: null`;
  /// [removeAvatarColor] sends `avatarColor: null` (the members' faces).
  /// [avatarColor] alone also removes the group's own colour;
  /// [avatarCustomColor] goes with the nearest given one.
  Future<PotThread> update(
    String id, {
    required int revision,
    String? name,
    int? avatarColor,
    String? avatarCustomColor,
    bool removeAvatarColor = false,
    String? avatarImage,
    bool removeAvatarImage = false,
    String? hostPotId,
    List<String>? memberPotIds,
  }) async {
    assert(avatarImage == null || !removeAvatarImage);
    assert(avatarColor == null || !removeAvatarColor);
    return _thread(
      await api.patch(path(id), {
        'revision': revision,
        'name': ?name,
        if (removeAvatarColor)
          'avatarColor': null
        else
          'avatarColor': ?avatarColor,
        'avatarCustomColor': ?avatarCustomColor,
        if (removeAvatarImage)
          'avatarImage': null
        else
          'avatarImage': ?avatarImage,
        'hostPotId': ?hostPotId,
        'memberPotIds': ?memberPotIds,
      }),
    );
  }

  /// Deletes a group. Provisional: the route comes with M7 step 0.
  Future<void> delete(String id) => api.delete(path(id));

  /// Moves the read position to [seq]. Provisional, step 0.
  Future<void> markRead(String id, int seq) =>
      api.post('${path(id)}/read', {'seq': seq});

  /// All of a message that was [ThreadMessage.cut].
  Future<String> fullText(String id, String messageId) async =>
      str(
        field(
          await api.get(
            '${path(id)}/messages/${Uri.encodeComponent(messageId)}/full',
          ),
          'body',
        ),
      ) ??
      (throw TransportException('The Gateway sent no text'));

  /// 50 messages, newest last; [before] is a `seq` to page back from.
  Future<List<ThreadMessage>> messages(String id, {int? before}) async => [
    for (final message
        in array(
              field(
                await api.get(
                  '${path(id)}/messages',
                  query: {'before': ?before?.toString()},
                ),
                'messages',
              ),
            ) ??
            const [])
      ThreadMessage.fromJson(message),
  ];

  /// The thread's open and recently settled replies (announced as
  /// `features.threadReplies`; read again after a `thread_replies_changed`
  /// hint for the thread).
  Future<ThreadReplies> replies(String id) async =>
      ThreadReplies.fromJson(await api.get('${path(id)}/replies'));

  /// Stops [replyId] in a direct thread, naming the [version] the user saw.
  /// A repeated or late stop answers as the reply stands. A group has no
  /// stop (409 `stop_unsupported`); a changed reply is [StaleReply].
  Future<ReplyStop> stopReply(
    String id,
    String replyId, {
    required int version,
  }) async => ReplyStop.fromJson(
    await api.post('${path(id)}/replies/${Uri.encodeComponent(replyId)}/stop', {
      'version': version,
    }),
  );

  /// Takes back the user's [messageId] from every pot still waiting for it.
  /// True when no pot had it, so the message is gone. 409
  /// `already_delivered` once none waits.
  Future<bool> takeBack(String id, String messageId) async =>
      field(
        await api.post(
          '${path(id)}/messages/${Uri.encodeComponent(messageId)}/take-back',
          const <String, Object?>{},
        ),
        'removed',
      ) ==
      true;

  /// Posts as the user. In a group the host wakes, plus the [mentions]
  /// (pot IDs), or every member with [all].
  Future<PostedMessage> post(
    String id,
    String body, {
    List<String> mentions = const [],
    bool all = false,
    List<String> fileIds = const [],
  }) async => PostedMessage.fromJson(
    await api.post('${path(id)}/messages', {
      'body': body,
      if (mentions.isNotEmpty) 'mentions': mentions,
      if (all) 'all': true,
      if (fileIds.isNotEmpty) 'fileIds': fileIds,
    }),
  );
}
