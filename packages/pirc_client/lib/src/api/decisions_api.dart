import 'package:meta/meta.dart';

import '../api_client.dart';
import '../json.dart';
import '../models/capabilities.dart';
import 'pots_api.dart';

/// A pot's request for more budget (`/api/budget-requests`).
@immutable
class BudgetRequest {
  const BudgetRequest({
    required this.id,
    required this.potId,
    this.window = 'month',
    this.amountMicros,
    this.tokens,
    this.reason = '',
    this.state = 'pending',
    this.approvedAmountMicros,
    this.approvedTokens,
    this.createdAt = 0,
    this.answeredAt,
    this.contextTrust,
  });

  factory BudgetRequest.fromJson(Object? json) => BudgetRequest(
    id: text(field(json, 'id')) ?? '',
    potId: text(field(json, 'potId')) ?? '',
    window: str(field(json, 'window')) ?? 'month',
    amountMicros: number(field(json, 'amountMicros')),
    tokens: number(field(json, 'tokens')),
    reason: str(field(json, 'reason')) ?? '',
    state: str(field(json, 'state')) ?? 'pending',
    approvedAmountMicros: number(field(json, 'approvedAmountMicros')),
    approvedTokens: number(field(json, 'approvedTokens')),
    createdAt: number(field(json, 'createdAt')) ?? 0,
    answeredAt: number(field(json, 'answeredAt')),
    contextTrust: str(field(json, 'contextTrust')),
  );

  final String id;
  final String potId;

  /// `month` (money) or `day` (tokens).
  final String window;

  /// The money asked for, in micro-dollars.
  final int? amountMicros;

  /// The tokens asked for.
  final int? tokens;
  final String reason;

  /// `pending`, `approved`, `approved_amount` or `denied`.
  final String state;
  final int? approvedAmountMicros;
  final int? approvedTokens;
  final int createdAt;
  final int? answeredAt;

  /// `clean` or `external`: the trust of the context that asked (P42).
  final String? contextTrust;

  bool get pending => state == 'pending';

  /// `money` or `tokens`: the unit of an answer's `amount`.
  String get unit => amountMicros != null ? 'money' : 'tokens';
}

/// Where a handover sends items: a pot, the user, or nowhere (retire only).
@immutable
class HandoverTo {
  const HandoverTo.pot(String this.potId) : kind = 'pot';
  const HandoverTo.user() : kind = 'user', potId = null;
  const HandoverTo.none() : kind = 'none', potId = null;
  const HandoverTo._(this.kind, this.potId);

  factory HandoverTo.fromJson(Object? json) => HandoverTo._(
    str(field(json, 'kind')) ?? 'none',
    text(field(json, 'potId')),
  );

  /// `pot`, `user` or `none`.
  final String kind;
  final String? potId;

  Map<String, Object?> toJson() => {'kind': kind, 'potId': ?potId};
}

/// One item of a handover with its fit at the receiver.
@immutable
class HandoverEntry {
  const HandoverEntry({required this.item, this.fit = 'ok', this.reason});

  factory HandoverEntry.fromJson(Object? json) => HandoverEntry(
    item: HeldItem.fromJson(json),
    fit: str(field(json, 'fit')) ?? 'ok',
    reason: str(field(json, 'reason')),
  );

  final HeldItem item;

  /// `ok`, `narrowed` or `stop`; checked again on confirm.
  final String fit;
  final String? reason;
}

/// A consent that a handover or a retirement ends: it is never passed on,
/// so whoever takes over asks again.
@immutable
class EndingConsent {
  const EndingConsent({
    required this.potId,
    required this.target,
    this.effectClass,
  });

  factory EndingConsent.fromJson(Object? json) => EndingConsent(
    potId: text(field(json, 'potId')) ?? '',
    target: str(field(json, 'target')) ?? '',
    effectClass: str(field(json, 'effectClass')),
  );

  /// The pot it was given to.
  final String potId;

  /// The target of the call, or the title of the work.
  final String target;

  /// Null for leave to start work on a model.
  final String? effectClass;
}

/// Moving a pot's items to another pot or the user (`/api/handovers`).
@immutable
class Handover {
  const Handover({
    required this.id,
    required this.to,
    this.toName,
    this.fromPotId,
    this.proposedBy = 'user',
    this.reason = '',
    this.state = 'proposed',
    this.revision = 0,
    this.items = const [],
    this.consents = const [],
    this.createdAt = 0,
    this.appliedAt,
    this.contextTrust,
    this.threadId,
    this.messageId,
  });

  factory Handover.fromJson(Object? json) => Handover(
    id: text(field(json, 'id')) ?? '',
    to: HandoverTo.fromJson(field(json, 'to')),
    toName: text(field(json, 'toName')),
    fromPotId: text(field(json, 'fromPotId')),
    proposedBy: str(field(json, 'proposedBy')) ?? 'user',
    reason: str(field(json, 'reason')) ?? '',
    state: str(field(json, 'state')) ?? 'proposed',
    revision: number(field(json, 'revision')) ?? 0,
    items: [
      for (final item in array(field(json, 'items')) ?? const [])
        HandoverEntry.fromJson(item),
    ],
    consents: [
      for (final item in array(field(json, 'consents')) ?? const [])
        EndingConsent.fromJson(item),
    ],
    createdAt: number(field(json, 'createdAt')) ?? 0,
    appliedAt: number(field(json, 'appliedAt')),
    contextTrust: str(field(json, 'contextTrust')),
    threadId: text(field(json, 'threadId')),
    messageId: text(field(json, 'messageId')),
  );

  final String id;
  final HandoverTo to;

  /// The receiving pot's name, once it is deleted and [to] names no pot.
  final String? toName;

  /// Null once the giving pot is deleted.
  final String? fromPotId;

  /// `user` or `pot`.
  final String proposedBy;
  final String reason;

  /// `proposed`, `applied` or `rejected`.
  final String state;

  /// Sent back with confirm.
  final int revision;
  final List<HandoverEntry> items;

  /// While proposed: what confirming would end.
  final List<EndingConsent> consents;
  final int createdAt;
  final int? appliedAt;

  /// `clean` or `external`: the trust of the proposer's context; the user's
  /// own proposals are clean (P42).
  final String? contextTrust;

  /// The thread and message the proposal was made from, or null when that
  /// was not known (every earlier handover): such a handover shows no label
  /// on any message, and the app never guesses one.
  final String? threadId;
  final String? messageId;
}

/// A time-limited grant from an "allow for" answer: calls of [effectClass]
/// toward [target] from one work session (or the pot's own session) until
/// [expiresAt].
@immutable
class EffectGrant {
  const EffectGrant({
    required this.id,
    this.scopeKind = 'pot',
    this.scopeId = '',
    this.effectClass = '',
    this.target = '',
    this.expiresAt = 0,
    this.active = false,
    this.reason,
  });

  static EffectGrant? fromJson(Object? json) => json is Map
      ? EffectGrant(
          id: text(field(json, 'id')) ?? '',
          scopeKind: str(field(json, 'scopeKind')) ?? 'pot',
          scopeId: text(field(json, 'scopeId')) ?? '',
          effectClass: str(field(json, 'effectClass')) ?? '',
          target: str(field(json, 'target')) ?? '',
          expiresAt: number(field(json, 'expiresAt')) ?? 0,
          active: field(json, 'active') == true,
          reason: str(field(json, 'reason')),
        )
      : null;

  final String id;

  /// `pot` or `work_session`.
  final String scopeKind;
  final String scopeId;
  final String effectClass;
  final String target;

  /// Epoch milliseconds.
  final int expiresAt;

  /// Not expired, and the pot's settings have not changed since.
  final bool active;

  /// A raw page access grant covers only calls that state this reason.
  final String? reason;
}

/// The effect classes of the gate (plans/security.md, Step 3).
const effectClasses = [
  'read',
  'internal',
  'reversible_effect',
  'irreversible_or_outbound',
  'raw_page_access',
];

/// A call the gate asks the user about (`/api/effect-approvals`). It binds
/// one exact call: [op], the arguments behind [argsDigest], [target],
/// [effectClass] and the session it came from.
@immutable
class EffectApproval {
  const EffectApproval({
    required this.id,
    required this.potId,
    this.potName,
    this.sessionId,
    this.op = '',
    this.argsPreview = '',
    this.argsDigest = '',
    this.args,
    this.grantDurationsS,
    this.target = '',
    this.effectClass = '',
    this.trust = 'external',
    this.origin = '',
    this.userAsked = false,
    this.causalRoot,
    this.reason,
    this.usesBrowserProfile = false,
    this.keepsBrowserLogins = false,
    this.state = 'pending',
    this.denyReason,
    this.grant,
    this.createdAt = 0,
    this.answeredAt,
    this.usedAt,
  });

  factory EffectApproval.fromJson(Object? json) => EffectApproval(
    id: text(field(json, 'id')) ?? '',
    potId: text(field(json, 'potId')) ?? '',
    potName: text(field(json, 'potName')),
    sessionId: text(field(json, 'sessionId')),
    op: str(field(json, 'op')) ?? '',
    argsPreview: str(field(json, 'argsPreview')) ?? '',
    argsDigest: str(field(json, 'argsDigest')) ?? '',
    args: str(field(json, 'args')),
    grantDurationsS: switch (array(field(json, 'grantDurationsS'))) {
      null => null,
      final list => [for (final d in list) ?number(d)],
    },
    target: str(field(json, 'target')) ?? '',
    effectClass: str(field(json, 'effectClass')) ?? '',
    trust: str(field(json, 'trust')) ?? 'external',
    origin: str(field(json, 'origin')) ?? '',
    userAsked: field(json, 'userAsked') == true,
    causalRoot: text(field(json, 'causalRoot')),
    reason: str(field(json, 'reason')),
    usesBrowserProfile: field(json, 'usesBrowserProfile') == true,
    keepsBrowserLogins: field(json, 'keepsBrowserLogins') == true,
    state: str(field(json, 'state')) ?? 'pending',
    denyReason: str(field(json, 'denyReason')),
    grant: EffectGrant.fromJson(field(json, 'grant')),
    createdAt: number(field(json, 'createdAt')) ?? 0,
    answeredAt: number(field(json, 'answeredAt')),
    usedAt: number(field(json, 'usedAt')),
  );

  final String id;

  /// Empty for work whose pot was deleted: its card has no pot.
  final String potId;

  /// What the deleted pot was called (`Butler (deleted)`), for the card of
  /// its work; null for every other card.
  final String? potName;

  /// The work session the call came from; null for the pot's own session.
  final String? sessionId;

  /// The pot operation (`pot.work.open`) or the tool (`bash`).
  final String op;

  /// The arguments cut to 4000 characters (lists only). Never review an
  /// allow on it: read the approval for [args].
  final String argsPreview;

  /// Echoed in an allow answer: the user saw these arguments.
  final String argsDigest;

  /// All the arguments as canonical JSON; only when one approval is read.
  final String? args;

  /// The "allow for" durations in seconds this call may be given; only when
  /// one approval is read. Empty: it can be allowed once only.
  final List<int>? grantDurationsS;
  final String target;

  /// One of [effectClasses].
  final String effectClass;

  /// `clean` or `external`: the effective trust the call was made at.
  final String trust;

  /// `user`, `pot`, `event`, `self` or `system`: the run that made it.
  final String origin;

  /// The user's own message asked for it in an external context.
  final bool userAsked;

  /// Cards with the same root belong on one sheet.
  final String? causalRoot;

  /// Why the pot needs the page itself (P40).
  final String? reason;

  /// The call uses a browser profile: the pot's kept one, with any site logged
  /// in there ([keepsBrowserLogins]), or a temporary one.
  final bool usesBrowserProfile;

  /// The pot kept its browser logins when the card was made, so the call uses
  /// its kept profile. Only meaningful when [usesBrowserProfile]; false when
  /// the server does not send it.
  final bool keepsBrowserLogins;

  /// `pending`, `allowed_once`, `allowed_for`, `denied`, `used` or
  /// `expired`.
  final String state;
  final String? denyReason;
  final EffectGrant? grant;
  final int createdAt;
  final int? answeredAt;
  final int? usedAt;

  bool get pending => state == 'pending';
  bool get external => trust == 'external';
}

/// The causal root behind one user message, event, review or reminder
/// (`/api/causal-roots`).
@immutable
class CausalRoot {
  const CausalRoot({
    required this.id,
    this.originKind = '',
    this.originRef = '',
    this.threadId,
    this.initiatorPot = '',
    this.depthLimit = 0,
    this.fanoutLimit = 0,
    this.budgetMoneyMicros = 0,
    this.budgetTokens = 0,
    this.spentMoneyMicros = 0,
    this.spentTokens = 0,
    this.reservedMoneyMicros = 0,
    this.reservedTokens = 0,
    this.state = 'active',
    this.suspendReason,
    this.suspendedAt,
    this.lastProgressAt = 0,
    this.createdAt = 0,
    this.wakesSinceProgress = 0,
    this.messagesSinceProgress = 0,
  });

  factory CausalRoot.fromJson(Object? json) => CausalRoot(
    id: text(field(json, 'id')) ?? '',
    originKind: str(field(json, 'originKind')) ?? '',
    originRef: text(field(json, 'originRef')) ?? '',
    threadId: text(field(json, 'threadId')),
    initiatorPot: text(field(json, 'initiatorPot')) ?? '',
    depthLimit: number(field(json, 'depthLimit')) ?? 0,
    fanoutLimit: number(field(json, 'fanoutLimit')) ?? 0,
    budgetMoneyMicros: number(field(json, 'budgetMoneyMicros')) ?? 0,
    budgetTokens: number(field(json, 'budgetTokens')) ?? 0,
    spentMoneyMicros: number(field(json, 'spentMoneyMicros')) ?? 0,
    spentTokens: number(field(json, 'spentTokens')) ?? 0,
    reservedMoneyMicros: number(field(json, 'reservedMoneyMicros')) ?? 0,
    reservedTokens: number(field(json, 'reservedTokens')) ?? 0,
    state: str(field(json, 'state')) ?? 'active',
    suspendReason: str(field(json, 'suspendReason')),
    suspendedAt: number(field(json, 'suspendedAt')),
    lastProgressAt: number(field(json, 'lastProgressAt')) ?? 0,
    createdAt: number(field(json, 'createdAt')) ?? 0,
    wakesSinceProgress: number(field(json, 'wakesSinceProgress')) ?? 0,
    messagesSinceProgress: number(field(json, 'messagesSinceProgress')) ?? 0,
  );

  final String id;

  /// `user_message`, `event`, `review` or `reminder`.
  final String originKind;
  final String originRef;

  /// Where the user sees it; null means the initiator's direct thread.
  final String? threadId;
  final String initiatorPot;
  final int depthLimit;
  final int fanoutLimit;
  final int budgetMoneyMicros;
  final int budgetTokens;
  final int spentMoneyMicros;
  final int spentTokens;
  final int reservedMoneyMicros;
  final int reservedTokens;

  /// `active`, `suspended` or `stopped`.
  final String state;
  final String? suspendReason;
  final int? suspendedAt;
  final int lastProgressAt;
  final int createdAt;
  final int wakesSinceProgress;
  final int messagesSinceProgress;

  bool get suspended => state == 'suspended';
}

/// The answer to resuming a root: the root and the pots woken again.
@immutable
class ResumedRoot {
  const ResumedRoot({required this.root, this.kicked = const []});

  factory ResumedRoot.fromJson(Object? json) => ResumedRoot(
    root: CausalRoot.fromJson(field(json, 'causalRoot')),
    kicked: [
      for (final pot in array(field(json, 'kicked')) ?? const []) ?text(pot),
    ],
  );

  final CausalRoot root;
  final List<String> kicked;
}

/// A confirmation the Gateway itself asks for in a chat (a schedule, a
/// calendar change, a memory) that waits for the user
/// (`/api/pending-proposals`). The card is in the chat's snapshot; [title] is
/// its question.
@immutable
class PendingProposal {
  const PendingProposal({
    required this.sessionId,
    required this.interactionId,
    required this.epoch,
    this.sessionName = '',
    this.kind = '',
    this.title = '',
    this.createdAt = 0,
    this.expiresAt,
  });

  factory PendingProposal.fromJson(Object? json) => PendingProposal(
    sessionId: text(field(json, 'sessionId')) ?? '',
    interactionId: text(field(json, 'interactionId')) ?? '',
    epoch: text(field(json, 'epoch')) ?? '0',
    sessionName: str(field(json, 'sessionName')) ?? '',
    kind: str(field(json, 'kind')) ?? '',
    title: str(field(json, 'title')) ?? '',
    createdAt: number(field(json, 'createdAt')) ?? 0,
    expiresAt: number(field(json, 'expiresAt')),
  );

  final String sessionId;
  final String interactionId;

  /// The runner epoch an answer and a notification's click name.
  final String epoch;
  final String sessionName;

  /// `schedule`, `calendar` or `memory`.
  final String kind;
  final String title;
  final int createdAt;

  /// Null for one that does not expire.
  final int? expiresAt;
}

/// What waits on the user: model approvals, effect approvals, budget
/// requests, handovers, suspended causal roots and the Gateway's own
/// confirmations.
class DecisionsApi {
  const DecisionsApi(this.api);
  final ApiClient api;

  static String _id(String id) => Uri.encodeComponent(id);

  /// The waiting confirmations of every chat, newest first. Only a Gateway
  /// with [Capabilities.listsPendingProposals] has the route.
  Future<List<PendingProposal>> pendingProposals() async => [
    for (final proposal
        in array(field(await api.get('/api/pending-proposals'), 'proposals')) ??
            const [])
      PendingProposal.fromJson(proposal),
  ];

  /// Newest first; [state] is `pending`, `allowed_once`, `denied`, `used` or
  /// `expired`.
  Future<List<ModelApproval>> approvals({String? state}) async => [
    for (final approval
        in array(
              field(
                await api.get('/api/model-approvals', query: {'state': ?state}),
                'approvals',
              ),
            ) ??
            const [])
      ModelApproval.fromJson(approval),
  ];

  Future<ModelApproval> approval(String id) async => ModelApproval.fromJson(
    field(await api.get('/api/model-approvals/${_id(id)}'), 'approval'),
  );

  /// [answer] is `deny` or `allow_once`; [reason] goes only with `deny`.
  /// For `allow_once`, pass the [instructionDigest] of the instruction shown
  /// to the user. An answered or expired approval answers 409.
  Future<ModelApproval> answerApproval(
    String id, {
    required String answer,
    String? reason,
    String? instructionDigest,
  }) async {
    assert(answer == 'deny' || answer == 'allow_once');
    assert(reason == null || answer == 'deny');
    return ModelApproval.fromJson(
      field(
        await api.post('/api/model-approvals/${_id(id)}/answer', {
          'answer': answer,
          'reason': ?reason,
          'instructionDigest': ?instructionDigest,
        }),
        'approval',
      ),
    );
  }

  /// [state] is `pending`, `approved`, `approved_amount` or `denied`.
  Future<List<BudgetRequest>> budgetRequests({String? state}) async => [
    for (final request
        in array(
              field(
                await api.get('/api/budget-requests', query: {'state': ?state}),
                'budgetRequests',
              ),
            ) ??
            const [])
      BudgetRequest.fromJson(request),
  ];

  Future<BudgetRequest> budgetRequest(String id) async =>
      BudgetRequest.fromJson(
        field(
          await api.get('/api/budget-requests/${_id(id)}'),
          'budgetRequest',
        ),
      );

  /// [answer] is `approve`, `approve_amount` (with [amount] in the request's
  /// unit) or `deny`.
  Future<BudgetRequest> answerBudgetRequest(
    String id, {
    required String answer,
    int? amount,
  }) async {
    assert(
      answer == 'approve' || answer == 'approve_amount' || answer == 'deny',
    );
    return BudgetRequest.fromJson(
      field(
        await api.post('/api/budget-requests/${_id(id)}/answer', {
          'answer': answer,
          'amount': ?amount,
        }),
        'budgetRequest',
      ),
    );
  }

  /// [state] is `proposed`, `applied` or `rejected`.
  Future<List<Handover>> handovers({String? state}) async => [
    for (final handover
        in array(
              field(
                await api.get('/api/handovers', query: {'state': ?state}),
                'handovers',
              ),
            ) ??
            const [])
      Handover.fromJson(handover),
  ];

  Future<Handover> handover(String id) async => Handover.fromJson(
    field(await api.get('/api/handovers/${_id(id)}'), 'handover'),
  );

  /// Proposes moving [items] (all the pot holds when null) to [to], which is
  /// a pot or the user. Confirm applies it.
  Future<Handover> createHandover({
    required String fromPotId,
    required HandoverTo to,
    List<HeldItem>? items,
    String? reason,
    String? threadId,
    String? messageId,
  }) async {
    assert(to.kind != 'none');
    assert(messageId == null || threadId != null);
    return Handover.fromJson(
      field(
        await api.post('/api/handovers', {
          'fromPotId': fromPotId,
          'to': to.toJson(),
          'items': ?items?.map((item) => item.toRef()).toList(),
          'reason': ?reason,
          'threadId': ?threadId,
          'messageId': ?messageId,
        }),
        'handover',
      ),
    );
  }

  Future<Handover> confirmHandover(String id, {required int revision}) async =>
      Handover.fromJson(
        field(
          await api.post('/api/handovers/${_id(id)}/confirm', {
            'revision': revision,
          }),
          'handover',
        ),
      );

  Future<Handover> rejectHandover(String id) async => Handover.fromJson(
    field(await api.post('/api/handovers/${_id(id)}/reject'), 'handover'),
  );

  /// Newest first; [state] is `pending`, `allowed_once`, `allowed_for`,
  /// `denied`, `used` or `expired`. List items carry [EffectApproval.argsPreview]
  /// only; read one approval for its full arguments.
  Future<List<EffectApproval>> effectApprovals({String? state}) async => [
    for (final approval
        in array(
              field(
                await api.get(
                  '/api/effect-approvals',
                  query: {'state': ?state},
                ),
                'effectApprovals',
              ),
            ) ??
            const [])
      EffectApproval.fromJson(approval),
  ];

  /// One approval with its full [EffectApproval.args] and
  /// [EffectApproval.grantDurationsS].
  Future<EffectApproval> effectApproval(String id) async =>
      EffectApproval.fromJson(
        field(
          await api.get('/api/effect-approvals/${_id(id)}'),
          'effectApproval',
        ),
      );

  /// [answer] is `deny` (with an optional [reason]), `allow_once`, or
  /// `allow_for` with [durationS] (one of the approval's
  /// [EffectApproval.grantDurationsS]). An allow echoes the [argsDigest] of
  /// the arguments shown to the user. An answered or expired approval is
  /// answered 409.
  Future<EffectApproval> answerEffectApproval(
    String id, {
    required String answer,
    String? reason,
    int? durationS,
    String? argsDigest,
  }) async {
    if (answer != 'deny' && answer != 'allow_once' && answer != 'allow_for') {
      throw ArgumentError.value(answer, 'answer');
    }
    final allow = answer != 'deny';
    if (allow && (argsDigest == null || argsDigest.isEmpty)) {
      throw ArgumentError('An allow answer echoes the reviewed argsDigest');
    }
    if (allow && reason != null) {
      throw ArgumentError('A reason is only for a deny answer');
    }
    if (!allow && argsDigest != null) {
      throw ArgumentError('An arguments digest is only for an allow answer');
    }
    if ((answer == 'allow_for') != (durationS != null)) {
      throw ArgumentError('durationS goes with allow_for only');
    }
    return EffectApproval.fromJson(
      field(
        await api.post('/api/effect-approvals/${_id(id)}/answer', {
          'answer': answer,
          'reason': ?reason,
          'durationS': ?durationS,
          'argsDigest': ?argsDigest,
        }),
        'effectApproval',
      ),
    );
  }

  Future<CausalRoot> causalRoot(String id) async => CausalRoot.fromJson(
    field(await api.get('/api/causal-roots/${_id(id)}'), 'causalRoot'),
  );

  /// Lifts a suspension; its queued wakes may deliver again.
  Future<ResumedRoot> resumeCausalRoot(String id) async => ResumedRoot.fromJson(
    await api.post('/api/causal-roots/${_id(id)}/resume'),
  );

  /// Fails the root's queued wakes. This cannot be undone.
  Future<CausalRoot> stopCausalRoot(String id) async => CausalRoot.fromJson(
    field(await api.post('/api/causal-roots/${_id(id)}/stop'), 'causalRoot'),
  );
}
