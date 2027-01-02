// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appTitle => 'pirc';

  @override
  String get tabChat => 'Chat';

  @override
  String get tabWork => 'Work';

  @override
  String get tabActivity => 'Activity';

  @override
  String get tabCalendar => 'Calendar';

  @override
  String get settings => 'Settings';

  @override
  String get back => 'Back';

  @override
  String get potCropTitle => 'Adjust image';

  @override
  String get potCropHint => 'Drag to move · Pinch or scroll to zoom';

  @override
  String get potCropHintDragging => 'Release to place';

  @override
  String get potCropCanvasLabel =>
      'Drag to move; pinch, scroll or use the slider to zoom';

  @override
  String get potCropZoom => 'Zoom';

  @override
  String get potCropBrightness => 'Brightness';

  @override
  String get potCropPreview => 'Preview';

  @override
  String get potCropPreviewList => '48 · List';

  @override
  String get potCropPreviewDark => 'Dark';

  @override
  String get potCropReset => 'Reset';

  @override
  String get potCropChange => 'Change image';

  @override
  String get potCropErrorTitle => 'Could not use this picture';

  @override
  String get potCropPickFailed => 'The file picker could not open.';

  @override
  String get potCropPictureNotRead => 'This picture could not be read.';

  @override
  String get potCropPictureTooLarge => 'This picture is too large.';

  @override
  String get potCropPictureUnsupported => 'Choose a PNG, JPEG or WebP picture.';

  @override
  String get emptyChat => 'No pots or groups yet';

  @override
  String get chatOnline => 'Connected';

  @override
  String get chatNewTooltip => 'New pot or group';

  @override
  String get searchChat => 'Search pots, groups and messages';

  @override
  String get searchClear => 'Clear search';

  @override
  String get chatFilterUnread => 'Unread';

  @override
  String get chatFilterPots => 'Pots';

  @override
  String get chatFilterGroups => 'Groups';

  @override
  String get chatEmptyFilter => 'No chats here.';

  @override
  String get chatNoMessages => 'No messages yet';

  @override
  String get chatAuthorYou => 'You';

  @override
  String chatPreviewBy(String name, String message) {
    return '$name: $message';
  }

  @override
  String groupMemberCount(int count) {
    return '$count people';
  }

  @override
  String get potPaused => 'Paused';

  @override
  String get potWorking => 'Working';

  @override
  String get potUnavailable => 'Unavailable';

  @override
  String get chatDeletedPot => 'Deleted';

  @override
  String get chatCleanupPending => 'Waiting for the host to clean up';

  @override
  String get chatNewPot => 'New pot';

  @override
  String get chatNewGroup => 'Create group';

  @override
  String get newSheetTitle => 'New';

  @override
  String get newSheetNote =>
      'New conversations (work) start from the top right of the Work tab.';

  @override
  String get newPotDetail =>
      'Set its name, avatar, personality and what it looks after';

  @override
  String get newGroupDetail =>
      'Bring a few pots together to talk, with one as host';

  @override
  String get newGroupNeedsTwo => 'Create at least two pots first';

  @override
  String approvalSheetTitle(String pot, String model) {
    return '$pot wants to use $model';
  }

  @override
  String get approvalRowWork => 'Work';

  @override
  String get approvalRowModel => 'Model';

  @override
  String get approvalRowInstruction => 'Work instruction';

  @override
  String get approvalExpandInstruction =>
      'Expand the instruction before allowing work.';

  @override
  String get approvalInstructionUnavailable =>
      'The instruction is unavailable. Ask for a new approval before allowing work.';

  @override
  String get approvalExpired => 'Approval expired';

  @override
  String get approvalRowWhy => 'Why';

  @override
  String get approvalRowBudget => 'Budget';

  @override
  String get approvalNotStarted => 'Not started';

  @override
  String approvalEstimate(String cost, String pot, String left) {
    return 'Estimated $cost · $pot has $left left this month';
  }

  @override
  String approvalEstimateNoLimit(String cost) {
    return 'Estimated $cost · no money limit';
  }

  @override
  String approvalNote(String model, String pot) {
    return 'You set $model to “Ask you”. Allowing works for this time only; to stop being asked, change it to “Direct” in $pot\'s settings.';
  }

  @override
  String get deny => 'Deny';

  @override
  String get denyWithReason => 'Deny with a reason';

  @override
  String get allowOnce => 'Allow once';

  @override
  String denyReasonHint(String pot) {
    return 'Tell $pot why, for example “Compare once more with Sonnet and list what differs”';
  }

  @override
  String get denyAndSend => 'Deny and send the reason';

  @override
  String get answered => 'Answered';

  @override
  String get answeredAllowedOnce => 'Allowed once';

  @override
  String get answeredUsed => 'Allowed once (used)';

  @override
  String get answeredDenied => 'Denied';

  @override
  String get answeredDismissed => 'Dismissed';

  @override
  String answeredDeniedWithReason(String reason) {
    return 'Denied: $reason';
  }

  @override
  String budgetSheetTitle(String pot) {
    return '$pot asks for more budget';
  }

  @override
  String get budgetRowAsk => 'Asks for';

  @override
  String budgetMoreMoney(String amount) {
    return '$amount more this month';
  }

  @override
  String budgetMoreTokens(String tokens) {
    return '$tokens more tokens today';
  }

  @override
  String budgetLeftMoney(String amount) {
    return '$amount left this month';
  }

  @override
  String budgetLeftTokens(String tokens) {
    return '$tokens tokens left today';
  }

  @override
  String get budgetDismiss => 'Dismiss request';

  @override
  String budgetNote(String pot) {
    return 'Approving raises $pot\'s limit for the current period only.';
  }

  @override
  String get approve => 'Approve';

  @override
  String get approveOtherAmount => 'Approve another amount';

  @override
  String get approveThisAmount => 'Approve this amount';

  @override
  String get budgetAmountMoneyHint => 'Amount in US dollars';

  @override
  String get budgetAmountTokensHint => 'Number of tokens';

  @override
  String get answeredApproved => 'Approved';

  @override
  String answeredApprovedAmount(String amount) {
    return 'Approved $amount';
  }

  @override
  String get emptyWork => 'No sessions yet';

  @override
  String get emptyActivity => 'No activity yet';

  @override
  String get emptyCalendar => 'Nothing scheduled';

  @override
  String get nothingOpen => 'Select an item to open it';

  @override
  String get language => 'Language';

  @override
  String get languageSystem => 'Follow the system';

  @override
  String get languageEnglish => 'English';

  @override
  String get languageTraditionalChinese => '繁體中文';

  @override
  String get languageLoading => 'Loading Chinese text…';

  @override
  String get replyLanguageGroup => 'Replies';

  @override
  String get replyLanguage => 'Reply language';

  @override
  String get replyLanguageRow => 'Write to me in';

  @override
  String get replyLanguageNote =>
      'The language pots and agents write to you in, on every device. Pots use it from their next reply, Work from when its agent next starts. Write in another language, or ask for one, and they use that.';

  @override
  String replyLanguageElsewhere(String language) {
    return 'The app was last set to $language, on another device. To use the language of this one, choose “Same as the app” again.';
  }

  @override
  String get replyLanguageApp => 'Same as the app';

  @override
  String get replyLanguageTraditionalChinese => 'Traditional Chinese';

  @override
  String get replyLanguageEnglish => 'English';

  @override
  String get replyLanguageLoading => 'Loading the setting';

  @override
  String get replyLanguageSaving => 'Saving';

  @override
  String get replyLanguageLoadFailed => 'This setting could not be read.';

  @override
  String get replyLanguageOffline =>
      'Can be changed when the Gateway is reachable.';

  @override
  String get replyLanguageSaveFailed => 'The change was not saved.';

  @override
  String get replyLanguageUnknown =>
      'Not sure the change reached the Gateway. The current setting was read again.';

  @override
  String get compactionGroup => 'Compaction';

  @override
  String get compactionPercent => 'Compact automatically at';

  @override
  String compactionPercentValue(int percent) {
    return '$percent%';
  }

  @override
  String compactionPercentAutomatic(int percent) {
    return 'Automatic · $percent%';
  }

  @override
  String get compactionPercentAutomaticUnknown => 'Automatic';

  @override
  String get compactionPercentUseAutomatic => 'Use automatic';

  @override
  String compactionPercentTokens(int tokens, String model, int window) {
    final intl.NumberFormat tokensNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String tokensString = tokensNumberFormat.format(tokens);
    final intl.NumberFormat windowNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String windowString = windowNumberFormat.format(window);

    return 'Compacts at about $tokensString tokens with $model ($windowString in all).';
  }

  @override
  String get compactionPercentNoModel =>
      'The number of tokens depends on each conversation\'s model.';

  @override
  String get compactionPercentNote =>
      'Share of the context window, for every model. Automatic is 80%, or 400,000 tokens when that comes first: models lose track of details in a very long context. Lower costs less, but compacts more often and forgets details; higher remembers more, but every request costs more. Applies when an agent next starts.';

  @override
  String get compactionPercentLoading => 'Loading the setting';

  @override
  String get compactionPercentSaving => 'Saving';

  @override
  String get compactionPercentLoadFailed => 'This setting could not be read.';

  @override
  String get compactionPercentOffline =>
      'Can be changed when the Gateway is reachable.';

  @override
  String get compactionPercentSaveFailed => 'The change was not saved.';

  @override
  String get compactionPercentUnknown =>
      'Not sure the change reached the Gateway. The current setting was read again.';

  @override
  String get appearance => 'Appearance';

  @override
  String get appearanceSystem => 'Follow the system';

  @override
  String get appearanceLight => 'Light';

  @override
  String get appearanceDark => 'Dark';

  @override
  String get appIcon => 'App icon';

  @override
  String get appIconFollow => 'Follow light and dark';

  @override
  String get appIconFollowDetail =>
      'Show the light icon while the app looks light and the dark icon otherwise. The icon changes when you leave the app.';

  @override
  String get appIconFollowDetailAndroid =>
      'Show the light icon while the app looks light and the dark icon otherwise. The icon changes when you leave the app. Some home screens can lose or move the icon when it changes.';

  @override
  String get appIconDark => 'Dark';

  @override
  String get appIconLight => 'Light';

  @override
  String get pairTitle => 'Pair this device';

  @override
  String get pairChecking => 'Checking…';

  @override
  String get pairPaired => 'Paired';

  @override
  String get pairAppTooOld =>
      'This app is too old for the Gateway. Update the app.';

  @override
  String get pairUnreachable => 'The Gateway could not be reached.';

  @override
  String get offlineBanner => 'Offline. What you see may be out of date.';

  @override
  String get reconnecting => 'Reconnecting…';

  @override
  String get connNoInternet => 'No internet connection';

  @override
  String get connGatewayUnreachable => 'Not connected to the Gateway';

  @override
  String offlineBannerReason(String reason) {
    return '$reason. What you see may be out of date.';
  }

  @override
  String offlineSavedBanner(String reason, String time) {
    return '$reason · showing $time';
  }

  @override
  String get cacheUpdating => 'Updating…';

  @override
  String get sendNotSent => 'Not sent';

  @override
  String sendNotSentReason(String reason) {
    return 'Not sent · $reason';
  }

  @override
  String get sendUncertainDetail =>
      'Check the conversation before sending again; the draft is kept.';

  @override
  String get savedStateWaiting => 'Waiting for the latest state';

  @override
  String get sharedComputerTitle =>
      'This is a shared computer, do not keep data on this device';

  @override
  String get sharedComputerNote =>
      'Lists and conversations are kept in memory only and are gone when you close the tab.';

  @override
  String get listLoading => 'Loading';

  @override
  String get loadingTitle => 'Reconnecting and fetching the latest state…';

  @override
  String get loadingNote => 'No buttons are shown until the state is known.';

  @override
  String get upgradeTitle => 'Update the app';

  @override
  String get upgradeBody =>
      'This version of the app is too old for your Gateway. Update it to continue.';

  @override
  String get signedOutTitle => 'Sign in again';

  @override
  String get signedOutBody =>
      'Your sign-in has ended. Reload the page to sign in again.';

  @override
  String get tokenUnreadableTitle => 'pirc could not read its sign-in';

  @override
  String get tokenUnreadableBody =>
      'The sign-in is kept in this device\'s secure storage, which did not give it back. Try again. If it keeps failing, restart the device. Your pairing is kept.';

  @override
  String get tokenUnreadableBodyMac =>
      'The sign-in is kept in your Mac\'s login keychain, and pirc was not allowed to read it or could not. Try again. If macOS asks for your password, enter it and choose Always Allow. Your pairing is kept.';

  @override
  String get tokenUnreadableAgain => 'It still could not be read.';

  @override
  String get openDrawer => 'Open the menu';

  @override
  String get closeDrawer => 'Close the menu';

  @override
  String get gatewayConnected => 'Gateway connected';

  @override
  String get hosts => 'Hosts';

  @override
  String get hostsFailed => 'The hosts could not be loaded.';

  @override
  String get noHosts => 'No host is connected.';

  @override
  String get hostIdle => 'No work running';

  @override
  String hostRowTitle(String name) {
    return 'pirc · $name';
  }

  @override
  String get hostWorkOffline => 'This machine\'s Work is offline';

  @override
  String get hostRowOffline => 'Offline';

  @override
  String hostRemovalsWaiting(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Waiting for the host to put away $count removed projects',
      one: 'Waiting for the host to put away 1 removed project',
    );
    return '$_temp0';
  }

  @override
  String get hostDuplicate =>
      'A second machine with this identity was refused. Stop the one you no longer use.';

  @override
  String get potsCannotReply => 'Pots cannot reply right now';

  @override
  String hostRunning(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count sessions running',
      one: '1 session running',
    );
    return '$_temp0';
  }

  @override
  String get switchToLight => 'Switch to light';

  @override
  String get switchToDark => 'Switch to dark';

  @override
  String get workSubtitle => 'By project';

  @override
  String get searchWork => 'Search work and projects';

  @override
  String get filterAll => 'All';

  @override
  String get filterNeedsYou => 'Needs you';

  @override
  String get filterRunning => 'Running';

  @override
  String get filterMine => 'Mine';

  @override
  String get filterPots => 'Opened by pots';

  @override
  String get noteNeedsYou =>
      'Work that needs your answer, approval or review. Reading it is not handling it: a row leaves only when it is handled.';

  @override
  String get notePots =>
      'A pot coordinates the work it opens. You can answer, stop or take it over.';

  @override
  String get noteMine => 'Only the work you opened.';

  @override
  String groupCount(int count) {
    return '$count';
  }

  @override
  String get noProject => 'No project';

  @override
  String fromPot(String name) {
    return 'From $name';
  }

  @override
  String get fromYou => 'You';

  @override
  String get stateWaiting => 'Waiting for your answer';

  @override
  String get stateRunning => 'Running';

  @override
  String get stateQueued => 'Queued';

  @override
  String get stateStopping => 'Stopping…';

  @override
  String get stateIdle => 'Idle';

  @override
  String get stateSettled => 'Settled';

  @override
  String approvalWaiting(String model) {
    return 'Not started · waiting for you to approve $model';
  }

  @override
  String get needsYouPill => 'Needs you';

  @override
  String get yesterday => 'Yesterday';

  @override
  String get pinned => 'Pinned';

  @override
  String get moreActions => 'More actions';

  @override
  String get actionRename => 'Rename';

  @override
  String get actionPin => 'Pin';

  @override
  String get actionUnpin => 'Unpin';

  @override
  String get actionSettle => 'Settle';

  @override
  String get actionUnsettle => 'Reopen';

  @override
  String get actionDelete => 'Delete…';

  @override
  String get deleteWorkTitle => 'Delete this work?';

  @override
  String get deleteWorkBody =>
      'Its conversation is deleted. This cannot be undone.';

  @override
  String get deleteWorkRunBody =>
      'Its conversation is deleted and the scheduled run in it stops. The task goes on. This cannot be undone.';

  @override
  String get delete => 'Delete';

  @override
  String get cancel => 'Cancel';

  @override
  String get save => 'Save';

  @override
  String get leaveTitle => 'Save your changes?';

  @override
  String get leaveDiscardTitle => 'Discard your changes?';

  @override
  String get leaveBody => 'What you changed here is not saved.';

  @override
  String get leaveDiscard => 'Discard';

  @override
  String get leaveKeep => 'Keep editing';

  @override
  String actionFailed(String message) {
    return 'That did not work: $message';
  }

  @override
  String get emptyFilter => 'Nothing here.';

  @override
  String get listFailed => 'The list could not be loaded.';

  @override
  String get retry => 'Try again';

  @override
  String get newConversation => 'New conversation';

  @override
  String get questionWaits => 'A question waits for you';

  @override
  String get newContent => 'New content';

  @override
  String get turnFailed => 'This turn failed.';

  @override
  String get turnInterrupted => 'Interrupted.';

  @override
  String get turnStopped => 'Stopped.';

  @override
  String toolSteps(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count tool steps',
      one: '1 tool step',
    );
    return '$_temp0';
  }

  @override
  String toolFailures(int count) {
    return '$count failed';
  }

  @override
  String get stepFailed => 'Failed';

  @override
  String get stepDone => 'Done';

  @override
  String get sessionDeleted => 'This work was deleted.';

  @override
  String get sessionFailed => 'This work could not be loaded.';

  @override
  String get conversationStale => 'Not up to date. Trying again.';

  @override
  String get partialOutputLost => 'Some output was lost while reconnecting.';

  @override
  String transcriptMissing(String path) {
    return 'The transcript of this conversation is missing: $path. Nothing is written until you continue.';
  }

  @override
  String get transcriptContinue => 'Continue without the history';

  @override
  String get transcriptContinueFailed => 'Could not continue. Try again.';

  @override
  String get controlledElsewhere => 'Controlled by another device';

  @override
  String controlledByName(String name) {
    return 'Controlled by $name';
  }

  @override
  String continuedOn(String name) {
    return 'Continued on $name';
  }

  @override
  String takeoverConfirm(String name) {
    return '$name was just working here. Send anyway?';
  }

  @override
  String get anotherDevice => 'Another device';

  @override
  String get takeControl => 'Take control';

  @override
  String get dockGoal => 'Goal';

  @override
  String get dockTodo => 'Tasks';

  @override
  String dockQueue(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count queued messages',
      one: '1 queued message',
    );
    return '$_temp0';
  }

  @override
  String get queueSendNow => 'Send now';

  @override
  String get queueRemove => 'Remove';

  @override
  String get queueClear => 'Clear queue';

  @override
  String dockNotSent(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count messages not sent',
      one: '1 message not sent',
    );
    return '$_temp0';
  }

  @override
  String get notSentPutBack => 'Put back';

  @override
  String get whenSteer => 'Steer';

  @override
  String get whenQueue => 'Queue';

  @override
  String get sendSteerAction => 'Send as steer';

  @override
  String get sendQueueAction => 'Send to queue';

  @override
  String get sendChoiceHint =>
      'Drag up to Steer or Queue, then release. Shift+F10 opens the choices.';

  @override
  String get thinkingOff => 'Off';

  @override
  String get thinkingMinimal => 'Minimal';

  @override
  String get thinkingLow => 'Low';

  @override
  String get thinkingMedium => 'Medium';

  @override
  String get thinkingHigh => 'High';

  @override
  String get thinkingXhigh => 'Extra high';

  @override
  String get thinkingMax => 'Max';

  @override
  String get thinkingDefault => 'Default thinking';

  @override
  String get modelRow => 'Model';

  @override
  String get thinkingRow => 'Thinking';

  @override
  String get modelDefault => 'Default model';

  @override
  String modelSignInRemoved(String models) {
    return 'Claude subscription sign-in was removed from pirc, so you can no longer use $models. Choose another model.';
  }

  @override
  String modelNoLongerAvailable(String model) {
    return 'Unavailable: $model';
  }

  @override
  String modelNotConnected(String model) {
    return 'Not connected: $model';
  }

  @override
  String modelDropped(String models) {
    return 'The Gateway no longer serves $models. Choose another model.';
  }

  @override
  String modelProviderOff(String provider, String models) {
    return '$provider is signed out or no longer set up, so you cannot use $models. Sign in or set it up again in Settings, or choose another model.';
  }

  @override
  String get thinkingUnsupported => 'This model has no thinking levels';

  @override
  String get composerLocked => 'Take over to send messages';

  @override
  String get composerChecking => 'Reading the latest state…';

  @override
  String get composerReadOnly => 'Another device controls this work';

  @override
  String get composerOffline => 'Offline. Your draft is kept.';

  @override
  String get composerHint => 'Message…';

  @override
  String get expandDraft => 'Expand draft';

  @override
  String get commandRejected => 'The work refused this message.';

  @override
  String refusedBecause(String reason) {
    return 'The work refused this message: $reason';
  }

  @override
  String get refusedHostOffline =>
      'The host is offline, so the message was not sent.';

  @override
  String get refusedAuthority =>
      'pirc could not confirm this device\'s control, so the agent did not get the message.';

  @override
  String get refusedSettings =>
      'The model settings were refused, so the message was not sent.';

  @override
  String get refusedGatewayRestart =>
      'The Gateway restarted before it could pass the message on.';

  @override
  String get refusedControlMoved =>
      'Another device took control, so the message was not sent.';

  @override
  String get refusedModel => 'The selected model is unavailable.';

  @override
  String get refusedFirstPending =>
      'The first message of this conversation has not been sent. Send it again or discard it first.';

  @override
  String get staleEnvironment =>
      'The work\'s environment changed. Your draft is kept.';

  @override
  String get attach => 'Attach files';

  @override
  String get stopWork => 'Stop this work';

  @override
  String get send => 'Send';

  @override
  String get notSureArrived => 'Not sure it arrived';

  @override
  String get checkStatus => 'Check status';

  @override
  String removeAttachment(String name) {
    return 'Remove $name';
  }

  @override
  String get composerRestoreBlocked =>
      'Clear the draft and attachments to restore this message.';

  @override
  String get pickWorkspace => 'Choose a project';

  @override
  String get firstSending => 'Sending…';

  @override
  String get firstRefused => 'The first message was refused.';

  @override
  String get sendAgain => 'Send again';

  @override
  String get firstNotSent => 'Not sent.';

  @override
  String uploadingProgress(String name, int percent) {
    return 'Uploading $name: $percent%';
  }

  @override
  String get rowNotSent => 'Not sent';

  @override
  String get takingControl => 'Taking control…';

  @override
  String get noControlNotSent =>
      'Couldn\'t take control of this conversation. Your message was not sent.';

  @override
  String heldNotSent(String name) {
    return '$name controls this conversation. Your message was not sent.';
  }

  @override
  String get firstEarlierHeld =>
      'The Gateway may still hold the earlier message, so the changed one was not sent.';

  @override
  String get firstStartAnother => 'Start another conversation';

  @override
  String get firstEdit => 'Edit message';

  @override
  String get firstDiscard => 'Discard';

  @override
  String get firstDiscardTitle => 'Discard this message?';

  @override
  String get firstDiscardBody =>
      'The message was not sent. Its conversation is deleted.';

  @override
  String get newConversationEmpty =>
      'Choose a project and write the first message.';

  @override
  String get noWorkspaces => 'No projects yet.';

  @override
  String hostOffline(String host) {
    return '$host · offline';
  }

  @override
  String get workspaceHostOffline => 'Its host is offline';

  @override
  String get workspaceUnavailable =>
      'Its mode is not available on this Gateway';

  @override
  String handledElsewhere(String title) {
    return '$title · handled on another device';
  }

  @override
  String answeredOn(String name, String time) {
    return 'Answered on $name · $time';
  }

  @override
  String answeredOnName(String name) {
    return 'Answered on $name';
  }

  @override
  String approvedOn(String name) {
    return 'Approved on $name';
  }

  @override
  String declinedOn(String name) {
    return 'Declined on $name';
  }

  @override
  String get questionAnswered => 'Answered';

  @override
  String get questionOther => 'Other (type your own answer)';

  @override
  String get sessionUntitled => 'New session';

  @override
  String get approvalAutoModeTitle =>
      'Auto mode: allow a potentially dangerous action?';

  @override
  String get approvalReadOnlyTitle => 'Read-only mode: allow this action?';

  @override
  String approvalMessage(
    String label,
    String tool,
    String place,
    String text,
    String reason,
  ) {
    return '$label ($tool, in $place):\n\n$text\n\nReason: $reason';
  }

  @override
  String get approvalLabelFileChange => 'File change';

  @override
  String get approvalLabelInput => 'Input';

  @override
  String get approvalLabelScript => 'Script';

  @override
  String get approvalLabelCommand => 'Command';

  @override
  String get confirmMemoryAdd => 'Add USER memory?';

  @override
  String get confirmMemoryReplace => 'Replace USER memory?';

  @override
  String get confirmMemoryRemove => 'Remove USER memory?';

  @override
  String get confirmMemoryChange => 'Change USER memory?';

  @override
  String get confirmScheduleCreate => 'Schedule this task?';

  @override
  String confirmScheduleChange(String title) {
    return 'Change the schedule “$title”?';
  }

  @override
  String confirmScheduleDelete(String title) {
    return 'Delete the schedule “$title”?';
  }

  @override
  String get confirmScheduleButton => 'Schedule';

  @override
  String get confirmKeepButton => 'Keep it';

  @override
  String get confirmDeclineButton => 'Don\'t';

  @override
  String get confirmEventCreate => 'Create this event?';

  @override
  String get confirmEventUpdate => 'Save these event changes?';

  @override
  String get confirmEventDelete => 'Delete this event?';

  @override
  String get confirmEventReview => 'Review this calendar change?';

  @override
  String get confirmGoalReplace => 'Replace goal';

  @override
  String confirmGoalReplaceMessage(String goal) {
    return 'Replace the goal \"$goal\"?';
  }

  @override
  String get confirmGoalClear => 'Clear goal';

  @override
  String get confirmGoalClearMessage => 'Remove the session goal?';

  @override
  String get confirmTodosClear => 'Clear todos';

  @override
  String get confirmFolderAdd => 'Add this folder to the conversation?';

  @override
  String confirmFolderAddRead(String folder) {
    return 'The agent asks to read the files in $folder';
  }

  @override
  String confirmFolderAddWrite(String folder) {
    return 'The agent asks to read and change the files in $folder';
  }

  @override
  String confirmFolderAddReason(String reason) {
    return 'Reason: $reason';
  }

  @override
  String get confirmFolderAddNote =>
      'It opens with your next message. You can remove it in the conversation at any time.';

  @override
  String get confirmTodosClearMessage => 'Delete all current todo items?';

  @override
  String get confirmBrowserTakeOver => 'Take over the browser';

  @override
  String get confirmBrowserTakeOverMessage =>
      'Open the Browser tab in the side panel and press \"Take over\". When finished, press \"Return control\" there, or confirm here.';

  @override
  String cardMemoryCurrent(String id) {
    return 'Current memory ($id):';
  }

  @override
  String get cardMemoryForgotten => '(forgotten)';

  @override
  String get cardMemoryProposed => 'Proposed memory:';

  @override
  String get cardMemoryQuote => 'Your words:';

  @override
  String get cardMemoryNote =>
      'Your decision is saved immediately. The assistant will see it on its next turn. USER applies to new chats and coding sessions on every node.';

  @override
  String cardEventProposed(String title) {
    return 'Proposed event: $title';
  }

  @override
  String get cardEventCurrent => 'Current event:';

  @override
  String get cardEventAfter => 'After approval:';

  @override
  String cardEventWhen(String start, String end, String zone) {
    return 'When: $start → $end ($zone)';
  }

  @override
  String cardEventWhenAllDay(String start, String end, String zone) {
    return 'When: $start → $end ($zone), all day';
  }

  @override
  String cardEventRepeats(String rule) {
    return 'Repeats: $rule';
  }

  @override
  String cardEveryDays(int count) {
    return 'Every $count days';
  }

  @override
  String cardEveryWeeks(int count) {
    return 'Every $count weeks';
  }

  @override
  String cardEveryMonths(int count) {
    return 'Every $count months';
  }

  @override
  String cardEveryYears(int count) {
    return 'Every $count years';
  }

  @override
  String cardRepeatOn(String days) {
    return 'on $days';
  }

  @override
  String cardRepeatUntil(String date) {
    return 'until $date';
  }

  @override
  String cardRepeatCount(int count) {
    return '$count times';
  }

  @override
  String get cardListSeparator => ', ';

  @override
  String get cardClauseSeparator => ', ';

  @override
  String cardEventReminders(String minutes) {
    return 'Reminders: $minutes minutes before';
  }

  @override
  String cardEventLocation(String location) {
    return 'Location: $location';
  }

  @override
  String cardEventDescription(String description) {
    return 'Description: $description';
  }

  @override
  String cardEditScope(String scope) {
    return 'Edit scope: $scope';
  }

  @override
  String cardDeleteScope(String scope) {
    return 'Delete scope: $scope';
  }

  @override
  String get cardScopeOccurrence => 'this occurrence only';

  @override
  String get cardScopeFollowing => 'this and following occurrences';

  @override
  String get cardScopeSeries => 'the whole series';

  @override
  String cardScheduleWorkspace(String name, String host) {
    return '$name on $host';
  }

  @override
  String cardScheduleWhere(String place) {
    return 'Where: $place';
  }

  @override
  String cardScheduleWhereNew(String place) {
    return 'Where: $place (a new session each run)';
  }

  @override
  String cardScheduleCron(String expression, String zone) {
    return 'cron \"$expression\" ($zone)';
  }

  @override
  String cardScheduleOnce(String time, String zone) {
    return 'once at $time ($zone)';
  }

  @override
  String cardScheduleWhen(String when) {
    return 'When: $when';
  }

  @override
  String cardScheduleNext(String when, String time, String zone) {
    return 'When: $when; next $time ($zone)';
  }

  @override
  String cardScheduleModel(String model) {
    return 'Model: $model';
  }

  @override
  String cardScheduleModelThinking(String model, String thinking) {
    return 'Model: $model, thinking $thinking';
  }

  @override
  String get cardScheduleModelDefault => 'default';

  @override
  String get cardScheduleNotifyNone => 'Notifications: none';

  @override
  String get cardScheduleNotifyNeedsYou =>
      'Notifications: only when it needs you';

  @override
  String get cardScheduleDeletes =>
      'The schedule and its run history are deleted; run sessions stay.';

  @override
  String get agentProjectUntrusted =>
      'This workspace\'s .pirc/config.json sets hooks, env, allowedPaths or defaultModel; they were ignored because the workspace is not trusted (or they changed since it was trusted). Review and trust them in the workspace\'s Settings.';

  @override
  String agentIgnoredModel(String model) {
    return ' The ignored defaultModel is $model.';
  }

  @override
  String get agentAutoModeRetired =>
      'features.autoMode.enabled is retired: set features.autoMode.mode to \"read-only\", \"auto\" or \"full-access\" instead. Until then enabled: false means full-access (no approval checks) and enabled: true means auto.';

  @override
  String agentNotFeature(String name) {
    return 'features.$name is not a feature and is ignored.';
  }

  @override
  String agentNotSetting(String name) {
    return 'features.autoMode.$name is not a setting and is ignored.';
  }

  @override
  String agentSettingInvalid(String name, String used) {
    return 'features.autoMode.$name is not valid; $used.';
  }

  @override
  String get agentUsesReadOnly => 'read-only is used';

  @override
  String get agentUsesFalse => 'false is used';

  @override
  String get agentUsesDefault => 'the default is used';

  @override
  String get agentUsesText => 'entries that are not text are ignored';

  @override
  String get agentAutoModeObject =>
      'features.autoMode must be an object; until it is corrected the approval mode is read-only.';

  @override
  String agentFeatureBool(String name) {
    return 'features.$name.enabled must be true or false; $name is off until it is corrected.';
  }

  @override
  String agentFeatureObject(String name) {
    return 'features.$name must be an object; $name is off until it is corrected.';
  }

  @override
  String agentMemoryConfig(String summary, String fields) {
    return 'Workspace memory configuration: $summary $fields Fix features.workspaceMemory in the node config.json and restart the agent.';
  }

  @override
  String get agentMemoryUnknown =>
      'unknown fields were ignored; valid settings remain in effect.';

  @override
  String get agentMemoryInvalid =>
      'invalid fields use defaults or fail closed; valid settings remain in effect.';

  @override
  String agentField(String field, String problem) {
    return '$field: $problem';
  }

  @override
  String get agentFieldUnknown => 'unknown field (ignored)';

  @override
  String get agentFieldOption => 'expected a supported option';

  @override
  String agentFieldType(String type) {
    return 'expected $type';
  }

  @override
  String agentFieldAtLeast(String value) {
    return 'must be at least $value';
  }

  @override
  String agentFieldOver(String value) {
    return 'must be greater than $value';
  }

  @override
  String agentHookPattern(String matcher, String command) {
    return 'Hook matcher \"$matcher\" is not a valid pattern; the hook runs for every tool until it is corrected: $command';
  }

  @override
  String agentHookRetired(String matcher) {
    return 'Hook matcher \"$matcher\" names the retired code tool; it now applies to ptc. Match \"ptc\" instead.';
  }

  @override
  String agentHookTimeout(String name, String command) {
    return 'Hook $name timed out: $command';
  }

  @override
  String agentHookExited(String name, String code, String detail) {
    return 'Hook $name exited $code: $detail';
  }

  @override
  String agentHookStart(String name, String detail) {
    return 'Hook $name failed to start: $detail';
  }

  @override
  String get agentHandoffRefresh => 'Handoff committed; a panel refresh failed';

  @override
  String get agentWarmUpFailed =>
      'Compaction succeeded, but cache warm-up failed; the next turn will continue normally.';

  @override
  String agentToolsIgnored(String names) {
    return 'Tool list: $names ignored; ptc and ptc_docs come with any capability';
  }

  @override
  String agentToolsUnknown(String names) {
    return 'Tool list: unknown or unavailable capabilities $names grant nothing';
  }

  @override
  String agentRunStart(String detail) {
    return 'Failed to start run: $detail';
  }

  @override
  String agentCrashed(String detail) {
    return 'Agent loop crashed: $detail';
  }

  @override
  String agentBackgroundResult(String detail) {
    return 'A background result could not be recorded: $detail';
  }

  @override
  String agentInstructionNotRun(String reason) {
    return 'A pot\'s instruction was not run: $reason.';
  }

  @override
  String get agentContextNotSaved =>
      'Unable to persist the context snapshot; the live inspector is still available.';

  @override
  String agentImagesOmitted(String count, String limit) {
    return 'Omitted $count older images from this model request to fit the $limit MiB inference limit. Saved history is unchanged; use /compact to reduce the conversation.';
  }

  @override
  String agentTurnLimit(String count) {
    return 'Stopped after $count turns';
  }

  @override
  String agentTurnLimitTeam(String count) {
    return 'Stopped after $count turns; team work may still be pending.';
  }

  @override
  String get agentCheckpointOutside =>
      'This allowed file operation is outside the checkpoint workspace and will not be captured.';

  @override
  String get agentCheckpointFull =>
      'The checkpoint store is full: this change cannot be undone.';

  @override
  String get agentCheckpointIncomplete =>
      'The file operation finished, but its checkpoint is incomplete. Do not rely on it for recovery.';

  @override
  String agentModelSwitched(String from, String reason, String to) {
    return 'Model $from failed ($reason); switching to $to';
  }

  @override
  String get agentGoalHistory =>
      'Invalid goal history; corrupted snapshots were skipped.';

  @override
  String get agentTodoHistory =>
      'Invalid todo history; corrupted snapshots were skipped.';

  @override
  String agentGoalRounds(String count) {
    return 'Goal paused: used all $count continuation rounds.';
  }

  @override
  String get agentGoalStopped =>
      'Goal paused: the last run was interrupted or failed.';

  @override
  String get agentGoalComplete => 'Goal complete.';

  @override
  String agentGoalBlocked(String reason) {
    return 'Goal blocked: $reason';
  }

  @override
  String agentSkillSkipped(String problem) {
    return 'Skill skipped: $problem';
  }

  @override
  String agentPreferences(String detail) {
    return 'Your USER preferences could not be refreshed: $detail; old cached preferences are withheld.';
  }

  @override
  String get agentRecapRunning => 'A recap is already running.';

  @override
  String get agentRecapCancelled =>
      'Recap cancelled or timed out; no partial report was saved.';

  @override
  String get agentRecapFailed => 'Recap failed; no partial report was saved.';

  @override
  String get agentRecapDays => 'Recap days must be an integer from 1 to 90.';

  @override
  String get agentRecapFocus => 'Recap focus must be at most 2000 characters.';

  @override
  String agentBackgroundTask(String summary) {
    return 'Background task: $summary';
  }

  @override
  String get modelOverloaded => 'Model provider is overloaded.';

  @override
  String get modelRefused =>
      'The model provider refused or filtered this answer.';

  @override
  String get modelNoBalance =>
      'Model provider request failed (HTTP 402): no balance left.';

  @override
  String get modelNotFound =>
      'Model provider request failed (HTTP 404): the model was not found.';

  @override
  String modelFailedStatus(String status) {
    return 'Model provider request failed (HTTP $status).';
  }

  @override
  String get modelFailed => 'Model provider request failed.';

  @override
  String get modelFailedCheck =>
      'Model request failed; check backend configuration or sign in again.';

  @override
  String get modelRateLimit => 'Model provider rate limit reached.';

  @override
  String get modelTimedOut => 'Model request timed out.';

  @override
  String get modelNetwork => 'Model network request failed.';

  @override
  String get modelContextFull => 'Model context window exceeded.';

  @override
  String get modelNotAStream =>
      'The provider\'s answer was not an event stream.';

  @override
  String modelChatgptLimit(String url) {
    return 'Your ChatGPT plan\'s usage limit is reached. Open Manage usage to check it: $url';
  }

  @override
  String get modelChatgptEnded =>
      'Your ChatGPT sign-in ended. Sign in again in Settings, under model providers.';

  @override
  String get modelChatgptRenewal =>
      'The ChatGPT sign-in could not be renewed (network or service problem). Try again shortly.';

  @override
  String modelProviderSaid(String words, String detail) {
    return '$words Provider said: $detail';
  }

  @override
  String get questionInputPlaceholder => 'Enter your answer';

  @override
  String get questionWithdrawn => 'Withdrawn';

  @override
  String get questionStale => 'Ended when the session restarted';

  @override
  String questionEnded(String title) {
    return '$title · ended';
  }

  @override
  String get questionExpired => 'Expired';

  @override
  String expiresAt(String time) {
    return 'Expires at $time';
  }

  @override
  String get no => 'No';

  @override
  String get yes => 'Yes';

  @override
  String get questionSkipped => 'Skipped';

  @override
  String get skip => 'Skip';

  @override
  String get approvalReadOnly => 'Read only';

  @override
  String get approvalAuto => 'Auto';

  @override
  String get approvalFullAccess => 'Full access';

  @override
  String get approvalMode => 'Approval mode';

  @override
  String get approvalFullAccessWarning =>
      'The agent may run any command and change any file without asking. Use this only for work you trust.';

  @override
  String get approvalFullAccessConfirm => 'Allow full access';

  @override
  String get sendWhileWorkingSetting => 'Send while it is working';

  @override
  String get sendWhileWorkingNote =>
      'Hold Send to choose for one message. Claude Code and Antigravity conversations always queue.';

  @override
  String get approvalShieldSetting => 'Approval mode in the message box';

  @override
  String get approvalShieldFullAccess => 'Only with full access';

  @override
  String get approvalShieldAlways => 'Always';

  @override
  String get approvalShieldNever => 'Never';

  @override
  String get approvalShieldNote =>
      'The mode can always be changed in Work settings.';

  @override
  String get workSettings => 'Work settings';

  @override
  String get workSettingsLocked =>
      'The mode can be changed while this device has control of the conversation.';

  @override
  String get approvalReadOnlyDetail =>
      'Only reading runs by itself; anything else asks first.';

  @override
  String get approvalAskDetail =>
      'Asks before changing files or running commands.';

  @override
  String get approvalAutoDetail =>
      'Runs by itself and asks only when an action looks dangerous.';

  @override
  String get approvalFullAccessDetail =>
      'Runs without asking. Only for work you trust.';

  @override
  String get notSentByYou => 'Not sent by you';

  @override
  String potCoordinates(String name) {
    return '$name coordinates this work. Answer or stop; take over to send.';
  }

  @override
  String get potUnknownName => 'Unknown pot';

  @override
  String get takeOver => 'Take over';

  @override
  String potBarOpen(String name) {
    return 'open the conversation with $name';
  }

  @override
  String takenOver(String name) {
    return '$name sends no more instructions here.';
  }

  @override
  String get resultGenerating => 'Generating…';

  @override
  String get resultFailed => 'Failed';

  @override
  String get resultReadSoFar => 'Read what is ready';

  @override
  String get resultOpen => 'Open';

  @override
  String get copy => 'Copy';

  @override
  String get copied => 'Copied';

  @override
  String get copyFailed => 'Could not copy';

  @override
  String get share => 'Share';

  @override
  String get close => 'Close';

  @override
  String get resultMissing => 'This result is no longer in the conversation.';

  @override
  String get resultVersions => 'Versions';

  @override
  String resultNewer(int version) {
    return 'Version $version is ready.';
  }

  @override
  String resultSwitch(int version) {
    return 'Switch to v$version';
  }

  @override
  String resultFailedShowingLast(int version) {
    return 'Version $version failed. The last good version is shown.';
  }

  @override
  String get resultNoColumns => 'This table has no columns.';

  @override
  String get resultUnsupported =>
      'This kind of result is shown as its summary.';

  @override
  String get contentHoldsScripts =>
      'This content holds scripts. They do not run.';

  @override
  String get accessNeeded => 'Approval needed';

  @override
  String get accessOpenInBrowser =>
      'Open this address in a browser where you are signed in, and approve:';

  @override
  String accessRequestExpires(String time) {
    return 'The request expires at $time.';
  }

  @override
  String get accessDenied => 'The request was denied.';

  @override
  String get accessExpired => 'The request or the access expired.';

  @override
  String get accessRequestOver =>
      'The request is no longer valid. Ask for access again.';

  @override
  String get accessDeniedAgain =>
      'The request was denied. Ask again if you meant to allow it.';

  @override
  String get accessLapsed => 'The access has expired. Ask for access again.';

  @override
  String get accessRefused =>
      'The Gateway no longer accepts this access, so the last request was not carried out. Ask for access again.';

  @override
  String get accessTooMany =>
      'Too many requests from this device. Wait up to 5 minutes, then ask again.';

  @override
  String get accessUnreachable =>
      'The Gateway can\'t be reached, so nothing was requested. Check the connection, then ask again.';

  @override
  String get accessRequestFailed => 'The request for access failed. Ask again.';

  @override
  String get accessRetrying =>
      'Approved. The app has not received the access yet and is trying again.';

  @override
  String get accessLost =>
      'The request was approved, but the access did not reach the app. Ask for access again.';

  @override
  String get accessAsk => 'Ask for access';

  @override
  String get settingsDevices => 'Devices and hosts';

  @override
  String get chatNodeTitle => 'Chat node';

  @override
  String get chatNodeOnline => 'Online';

  @override
  String get chatNodeOffline => 'Offline';

  @override
  String get chatNodeRelease => 'Release';

  @override
  String get chatNodeReleaseInBrowser => 'Release it from pirc in a browser.';

  @override
  String chatNodeReleaseTitle(String id) {
    return 'Release $id?';
  }

  @override
  String get chatNodeReleaseBody =>
      'Another chat node can then host your pots. Stop this one first: while it runs, it takes its place back.';

  @override
  String get chatNodeReleaseFailed =>
      'The chat node was not released. Check it and try again.';

  @override
  String get chatNodeReleaseUnknown =>
      'Not sure the release reached the Gateway. Check the status.';

  @override
  String get accessDevicesReason =>
      'Listing and removing paired devices needs a short approval from a browser.';

  @override
  String deviceLastUsed(String time) {
    return 'Last used $time';
  }

  @override
  String devicePendingRevocation(String name, String node, String time) {
    return 'Removed device \"$name\": node $node has not ended its terminals yet (since $time)';
  }

  @override
  String devicePendingRevocationUnnamed(String node, String time) {
    return 'A removed device: node $node has not ended its terminals yet (since $time)';
  }

  @override
  String get devicesProxyHidesAddress =>
      'Your reverse proxy does not pass on each device\'s address, so many open pairing requests can briefly block new ones. The reverse proxy guide shows the setting.';

  @override
  String get devicePendingRevocationHint =>
      'The Gateway keeps asking until the node answers. The device itself is already refused.';

  @override
  String get deviceRevoke => 'Remove';

  @override
  String get deviceRevokeNeedsAccess =>
      'Removing a device needs access to remove devices.';

  @override
  String deviceRevokeTitle(String name) {
    return 'Remove $name?';
  }

  @override
  String get deviceRevokeBody =>
      'It can no longer reach this Gateway until it is paired again.';

  @override
  String get done => 'Done';

  @override
  String get deviceName => 'Device name';

  @override
  String get capabilityProviders =>
      'Change model providers and their credentials';

  @override
  String get capabilityDevicesRead => 'See the list of paired devices';

  @override
  String get capabilityDevicesRevoke => 'Remove paired devices';

  @override
  String get capabilityUpdatesApply => 'Apply the update described below';

  @override
  String get capabilityExportsCreate => 'Create the export described below';

  @override
  String get approvalBoundUpdatePlan => 'One update plan';

  @override
  String get approvalBoundExportSelection => 'One export selection';

  @override
  String approvalBoundDigest(String digest) {
    return 'Fingerprint: $digest';
  }

  @override
  String get approvalBoundOnce =>
      'This approval works once, and only for exactly what is described here.';

  @override
  String get approvalBoundUnreadable =>
      'This request is for something this version of the app cannot show, so it cannot be approved here. Update the app and ask again.';

  @override
  String approvalTitle(String device) {
    return '$device asks for access';
  }

  @override
  String approvalPairingLifetime(int idle, int max) {
    return 'Each new device works for $idle days without use and at most $max days.';
  }

  @override
  String get approvalGrantLifetime =>
      'The access lasts 15 minutes and only on that device.';

  @override
  String get approvalApproved => 'Approved. Go back to the app.';

  @override
  String get approvalDenied => 'Denied.';

  @override
  String get approvalNotPending => 'This request is no longer waiting.';

  @override
  String get approvalAccessNotPending =>
      'This request is no longer waiting. If the app still needs access, ask for it again there.';

  @override
  String get approvalAccessMissing =>
      'This request does not exist or has expired. Ask for access again in the app.';

  @override
  String get approvalDeny => 'Deny';

  @override
  String get approvalApprove => 'Approve';

  @override
  String get approvalMissing => 'This request does not exist or has expired.';

  @override
  String get panelsTitle => 'Panels';

  @override
  String get panelMore => 'More';

  @override
  String get panelFiles => 'Files';

  @override
  String get panelGit => 'Git';

  @override
  String get panelTerminal => 'Terminal';

  @override
  String get panelTasks => 'Tasks';

  @override
  String get panelBrowser => 'Browser';

  @override
  String get panelContext => 'Context';

  @override
  String get panelCheckpoints => 'Checkpoints';

  @override
  String get panelOffline =>
      'Offline. This panel loads when the Gateway is reachable.';

  @override
  String get panelHostOffline => 'The host is offline.';

  @override
  String get panelFailed => 'This panel could not be loaded.';

  @override
  String get panelReadOnly => 'Read only: another device controls this work.';

  @override
  String get panelDisconnected => 'Disconnected. Reconnecting…';

  @override
  String get panelsOpen => 'Panels';

  @override
  String get filesRoot => 'Root';

  @override
  String get refresh => 'Refresh';

  @override
  String get filesEmpty => 'This folder is empty.';

  @override
  String get filesImageTooLarge => 'This image is too large to show.';

  @override
  String get filesBinary => 'This file is not text.';

  @override
  String get filesShowSource => 'Show source';

  @override
  String get filesShowPicture => 'Show picture';

  @override
  String get panelTruncated => 'Only the first part is shown.';

  @override
  String panelStale(String time) {
    return 'Could not refresh, showing $time.';
  }

  @override
  String gitNoSandbox(String message) {
    return 'Git cannot run because the sandbox is not available on this host. Install what the host asks for, then try again. The host says: $message';
  }

  @override
  String gitRefused(String message) {
    return 'Git would not work with this repository. Do what it asks on the host, then try again. Git says: $message';
  }

  @override
  String get filesUnreadableHere =>
      'The host may not read this. Give the user that runs pirc read permission (chmod u+r, or u+rx for a folder).';

  @override
  String get filesNameNotUtf8 =>
      'This file name is not valid UTF-8, so it cannot be opened here. Rename it on the host.';

  @override
  String get filesTextTruncated =>
      'This file is over 1 MiB: only the first part is shown. Open it in the terminal for the rest.';

  @override
  String get gitDiffTruncated =>
      'This difference is over 1 MiB: only the first part is shown. Run git diff in the terminal for the rest.';

  @override
  String get gitStatusTruncated =>
      'There are too many changes to list them all. Run git status in the terminal.';

  @override
  String gitOlderCommits(int count) {
    return 'Only the newest $count commits are shown. Run git log in the terminal for older ones.';
  }

  @override
  String get gitStaged => 'Staged';

  @override
  String get gitNotStaged => 'Not staged';

  @override
  String get gitNoDiff => 'No changes.';

  @override
  String get gitChanges => 'Changes';

  @override
  String get gitHistory => 'History';

  @override
  String get gitNoCommits => 'No commits yet.';

  @override
  String get gitClean => 'No changes.';

  @override
  String get gitNotRepo => 'This folder is not a Git repository.';

  @override
  String get gitDetached => 'No branch';

  @override
  String gitAheadBehind(String upstream, int ahead, int behind) {
    return '$upstream · $ahead ahead · $behind behind';
  }

  @override
  String get tasksEmpty => 'No background tasks or teammates.';

  @override
  String get tasksBackground => 'Background tasks';

  @override
  String get tasksTeam => 'Teammates';

  @override
  String get tasksStop => 'Stop';

  @override
  String get tasksNoOutput => 'No output yet.';

  @override
  String get contextEmpty => 'Send a message first to see its context.';

  @override
  String contextUsage(int used, int window) {
    return 'About $used of $window tokens';
  }

  @override
  String contextTokens(int count) {
    return 'About $count tokens';
  }

  @override
  String contextTools(int count) {
    return '$count tools';
  }

  @override
  String get terminalStarting => 'Starting…';

  @override
  String get terminalNew => 'New terminal';

  @override
  String get terminalsEmpty => 'No terminals.';

  @override
  String terminalExited(String code) {
    return 'Exited ($code)';
  }

  @override
  String get terminalClose => 'Close terminal';

  @override
  String get terminalReadOnly => 'Read only: take control to type here.';

  @override
  String get terminalGone => 'This terminal is no longer running on the host.';

  @override
  String get terminalRefused => 'The host refused to open this terminal.';

  @override
  String get terminalRequestLost =>
      'The host never received the request, so no terminal was started.';

  @override
  String get terminalIsolatedUnavailable =>
      'This Node cannot start an isolated work terminal. No command was started.';

  @override
  String terminalNotStarted(String reason) {
    return 'The terminal did not start ($reason).';
  }

  @override
  String get browserUnavailable => 'The browser is not available on this host.';

  @override
  String get browserEmpty => 'No browser is open for this work.';

  @override
  String get browserReturn => 'Return control';

  @override
  String get browserTake => 'Take control';

  @override
  String get browserStopRecording => 'Stop recording';

  @override
  String get browserRecord => 'Record';

  @override
  String get browserAgentWaiting => 'The agent waits for you.';

  @override
  String get browserNoFrame => 'Waiting for the page…';

  @override
  String get browserType => 'Type into the page';

  @override
  String get browserEnter => 'Press Enter';

  @override
  String get checkpointsEmpty => 'No checkpoints yet.';

  @override
  String get checkpointsOff => 'Checkpoints are off for this project.';

  @override
  String checkpointsFiles(int count) {
    return '$count files';
  }

  @override
  String get checkpointsCoverage =>
      'Only changes by the file tools are recorded, not by commands or other programs.';

  @override
  String get checkpointsPreview => 'Preview';

  @override
  String checkpointsPreviewBody(int bytes, int excluded) {
    return '$bytes bytes copied · $excluded left out';
  }

  @override
  String checkpointsJob(String state) {
    return 'Recovery: $state';
  }

  @override
  String get checkpointsPreviewAction => 'Preview';

  @override
  String get checkpointsRecover => 'Recover';

  @override
  String get checkpointsContinue => 'Continue in a new conversation';

  @override
  String get checkpointsUndoNote =>
      'The ticked changes are undone in a copy. Your files stay as they are.';

  @override
  String get checkpointsNotCopied =>
      'Access lists and other file attributes are not copied.';

  @override
  String checkpointsOnlyFirst(int count) {
    return 'Only the first $count changes of this run are listed.';
  }

  @override
  String get checkpointsCopies => 'Prepared copies';

  @override
  String checkpointsLeftOut(int count) {
    return 'Files left out of the copy: $count';
  }

  @override
  String get checkpointsKeep =>
      'Keep the files which are not undone as they are now';

  @override
  String get checkpointsRelease => 'Delete copy';

  @override
  String get checkpointsOpen => 'Open the conversation';

  @override
  String get checkpointPathUndone => 'Undone in the copy';

  @override
  String get checkpointPathConflict => 'Kept as now: changed again since';

  @override
  String get checkpointPathExcluded => 'Kept as now: cannot be undone';

  @override
  String get checkpointPathNotReviewed => 'Kept as now: not reviewed';

  @override
  String get checkpointWhyUntracked => 'What it changes is not recorded';

  @override
  String get checkpointWhyUnfinished => 'Cannot be undone: not finished';

  @override
  String get checkpointWhyFailed => 'Cannot be undone: the write failed';

  @override
  String get checkpointWhyStoreFull =>
      'Cannot be undone: the checkpoint store was full';

  @override
  String get checkpointWhyUnreadable =>
      'Cannot be undone: the file could not be read';

  @override
  String get checkpointWhyTooLarge => 'Cannot be undone: the file is too large';

  @override
  String get checkpointWhyRepository =>
      'Cannot be undone: it is in another repository';

  @override
  String get checkpointWhyIgnored => 'Cannot be undone: Git ignores it';

  @override
  String get checkpointWhyNotRecorded => 'Cannot be undone: not recorded';

  @override
  String get checkpointWhySamePath =>
      'Another change of this file: one at a time';

  @override
  String get settingsGeneral => 'General';

  @override
  String get textSize => 'Text size';

  @override
  String get textSmall => 'Small';

  @override
  String get textDefault => 'Default';

  @override
  String get textLarge => 'Large';

  @override
  String get textLarger => 'Larger';

  @override
  String get startTab => 'When the app opens';

  @override
  String get tabsSetting => 'Tabs';

  @override
  String get keepTabs => 'Keep each tab where I left it';

  @override
  String get keepTabsDetail =>
      'When off, a tab on a phone opens with its own list. Drafts stay.';

  @override
  String get swipeTabs => 'Swipe between tabs';

  @override
  String get swipeTabsDetail =>
      'On a phone, swipe sideways on a tab\'s list to go to the next one.';

  @override
  String get motionEffects => 'Motion effects';

  @override
  String get motionEffectsSystem => 'Follow the system';

  @override
  String get motionEffectsFull => 'Full';

  @override
  String get motionEffectsReduced => 'Reduced';

  @override
  String get motionEffectsOff => 'Off';

  @override
  String get refreshRate => 'Refresh rate';

  @override
  String get refreshRateSystem => 'System';

  @override
  String get refreshRateSixty => '60 Hz';

  @override
  String get refreshRateHighest => 'Highest';

  @override
  String get refreshRateNote =>
      'pirc asks Android for this rate. Android may show another, for example to save power. A high rate uses more battery.';

  @override
  String get interaction => 'Interaction';

  @override
  String get avatarMovement => 'Avatar movement';

  @override
  String get avatarMovementDetail =>
      'Fly the avatar when opening a conversation.';

  @override
  String get characterReveal => 'Show replies character by character';

  @override
  String get characterRevealDetail =>
      'Shows received text a few characters at a time.';

  @override
  String get idleMotion => 'Natural idle motion';

  @override
  String get idleMotionDetail => 'Idle blinking and small actions.';

  @override
  String get hapticFeedback => 'Haptic feedback';

  @override
  String get hapticFeedbackDetail => 'Light feedback for actions.';

  @override
  String get potExpressions => 'Pot expressions';

  @override
  String get proactiveExpressions => 'Allow pots to express proactively';

  @override
  String get proactiveExpressionsDetail =>
      'Adds a short expression to new replies.';

  @override
  String get settingsThisDevice => 'This device';

  @override
  String get thisDeviceWebHint =>
      'Leave empty to let the Gateway name it from the browser.';

  @override
  String get thisDeviceNameRule => 'A name must be 1 to 60 characters.';

  @override
  String get thisDeviceSaved => 'Device name saved.';

  @override
  String get settingsAccount => 'Account and this device';

  @override
  String get accountName => 'Account';

  @override
  String get accountGateway => 'Gateway';

  @override
  String get unpair => 'Unpair this device…';

  @override
  String get unpairTitle => 'Unpair this device?';

  @override
  String get unpairBody =>
      'The device token and the drafts on this device are removed. Pairing again needs a new link.';

  @override
  String get unpairConfirm => 'Unpair';

  @override
  String get settingsAbout => 'About and updates';

  @override
  String get aboutApp => 'App version';

  @override
  String get aboutGateway => 'Gateway version';

  @override
  String get aboutLicences => 'Licences';

  @override
  String get aboutStartupTitle => 'Startup timings';

  @override
  String get aboutStartupChatList => 'First chat list';

  @override
  String get aboutStartupThread => 'First conversation';

  @override
  String get aboutStartupWorkList => 'First work list';

  @override
  String aboutStartupCold(String cached, String fresh) {
    return 'Cold start · saved $cached · from the Gateway $fresh';
  }

  @override
  String aboutStartupWarm(String cached, String fresh) {
    return 'Warm start · saved $cached · from the Gateway $fresh';
  }

  @override
  String aboutStartupMs(int ms) {
    return '$ms ms';
  }

  @override
  String get aboutStartupNone => 'not yet';

  @override
  String get settingsAi => 'AI';

  @override
  String get settingsProviders => 'Model providers and default model';

  @override
  String get settingsMemory => 'Memory';

  @override
  String get settingsModes => 'Modes';

  @override
  String get settingsNotificationsAndAccess => 'Notifications and access';

  @override
  String get settingsNotifications => 'Notifications';

  @override
  String get settingsCalendar => 'Calendar and agent access';

  @override
  String get accessProvidersReason =>
      'Changing model providers needs a short approval from a browser.';

  @override
  String get providersDefaultModel => 'Default model';

  @override
  String get providersList => 'Providers';

  @override
  String get providerChatGptPlan => 'OpenAI (ChatGPT subscription)';

  @override
  String providersRow(String api, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count models',
      one: '1 model',
    );
    return '$api · $_temp0';
  }

  @override
  String get providersReplaceKey => 'Replace the API key';

  @override
  String get providersRemove => 'Remove';

  @override
  String providersRemoveTitle(String name, String id) {
    return 'Remove $name ($id)?';
  }

  @override
  String get providersRemoveBody =>
      'Its saved API key and models are removed from this Gateway.';

  @override
  String get providersAdd => 'Add a provider';

  @override
  String get providersAccounts => 'Accounts';

  @override
  String get providersConnected => 'Signed in';

  @override
  String get providersNotConnected => 'Not signed in';

  @override
  String get providersSignOut => 'Sign out';

  @override
  String get providersSignIn => 'Sign in';

  @override
  String get providersApiKey => 'API key';

  @override
  String get providersPreset => 'Provider';

  @override
  String get providersId => 'Name on this Gateway';

  @override
  String get providersBaseUrl => 'Base URL';

  @override
  String get providersBaseUrlHint =>
      'Change it only to go through a proxy. The API key is sent to this address.';

  @override
  String get providersBaseUrlLocalHint =>
      'As seen from the Gateway: localhost is the Gateway\'s own computer or container.';

  @override
  String get providersBaseUrlInvalid =>
      'Enter an address that starts with http:// or https://, without a user name, password, ? or #.';

  @override
  String get providersChangeConnection => 'Change';

  @override
  String get providersIdInvalid =>
      'Use up to 80 letters, digits, dots, underscores or hyphens, starting with a letter or digit.';

  @override
  String get providersIdTaken => 'Another provider already has this name.';

  @override
  String providersModelsChosen(int chosen, int total) {
    return '$chosen of $total models chosen';
  }

  @override
  String get providersModelSearch => 'Search models';

  @override
  String get providersSelectAll => 'Select all';

  @override
  String get providersClearAll => 'Clear all';

  @override
  String get providersSelectShown => 'Select shown';

  @override
  String get providersClearShown => 'Clear shown';

  @override
  String providersModelsUpTo(int max) {
    return 'You can add up to $max models.';
  }

  @override
  String providersModelsAtLimit(int max) {
    return 'That is the most you can add: $max models. Clear one to choose another.';
  }

  @override
  String get providersModelChooseOne => 'Choose at least one model.';

  @override
  String get providersNoModelMatch => 'No models match your search.';

  @override
  String get providersPrice => 'Price';

  @override
  String providersPriceSet(String model) {
    return 'Set price of $model';
  }

  @override
  String get providersPriceHint =>
      'US dollars for a million tokens. Leave every field empty for no price.';

  @override
  String get providersPriceInput => 'Input';

  @override
  String get providersPriceOutput => 'Output';

  @override
  String get providersPriceCacheRead => 'Cache read (optional)';

  @override
  String get providersPriceCacheWrite => 'Cache write (optional)';

  @override
  String get providersPriceInvalid => 'Enter a number, zero or more.';

  @override
  String providersPriceNote(String input, String output) {
    return 'US\$$input in, US\$$output out';
  }

  @override
  String get providersNoEndEvent => 'Server sends no end signal';

  @override
  String get providersNoEndEventDetail =>
      'Turn this on only for a server whose replies always show as interrupted. A reply that is cut off then looks complete.';

  @override
  String providersMoreModels(int count) {
    return 'This address has more models than the $count listed. Add others in models.json.';
  }

  @override
  String get providersNoModels => 'This address listed no models.';

  @override
  String providersNotSaved(String reason) {
    return 'Not saved: $reason';
  }

  @override
  String get providersAddUnknown => 'Not sure the Gateway saved this provider.';

  @override
  String get providersAddNotSaved =>
      'The provider was not saved. You can try again.';

  @override
  String get providersFindModels => 'Find models';

  @override
  String get providersEditModels => 'Edit models';

  @override
  String get providersListingModels => 'Asking the address for its models…';

  @override
  String providersListFailed(String reason) {
    return 'Could not list the models. $reason\nYou can still remove saved models.';
  }

  @override
  String get providersModelNotListed => 'Not listed by the address now';

  @override
  String get providersChangedElsewhere =>
      'This provider was changed somewhere else. Your choices are kept on top of what is saved now. Check them and save again.';

  @override
  String get providersGoneElsewhere =>
      'This provider was removed, or can no longer be changed here. Nothing was saved.';

  @override
  String get providersEditUnknown => 'Not sure the Gateway saved the change.';

  @override
  String get providersEditNotSaved =>
      'The change was not saved. You can try again.';

  @override
  String get providersRemoveUsedTitle => 'Remove a model that is in use?';

  @override
  String get providersRemoveUsedAfter => 'After you save:';

  @override
  String get providersKeyUnknown =>
      'Not sure the Gateway saved the key. You can save it again.';

  @override
  String get providersSignInNote =>
      'Sign in on the provider\'s own page. What to open and type is shown here.';

  @override
  String get providersCopyAddress => 'Copy address';

  @override
  String get providersCopyCode => 'Copy code';

  @override
  String providersSignInCode(String code) {
    return 'Code: $code';
  }

  @override
  String get providersSignInWaiting => 'Waiting for the sign-in';

  @override
  String get providersSignInExpired => 'The sign-in expired. Start it again.';

  @override
  String get providersSignInGone =>
      'This sign-in no longer exists, for example because the Gateway restarted. Start it again.';

  @override
  String get providersSignInCancelled =>
      'This sign-in was cancelled. A newer one may have replaced it. Start it again to go on.';

  @override
  String get providersSignInAccessEnded =>
      'The access from the browser ended, so this sign-in stopped. Ask for access, then sign in again.';

  @override
  String get providersSignInUnreachable =>
      'The Gateway can\'t be reached. Trying again.';

  @override
  String get providersSignInStartAgain => 'Start again';

  @override
  String get providersSignInFailed => 'The sign-in did not succeed.';

  @override
  String providersSignInTo(String name) {
    return 'Sign in to $name';
  }

  @override
  String get providersConsent =>
      'I accept this provider\'s terms for use through pirc.';

  @override
  String get providersOpenAddress => 'Open this address and sign in:';

  @override
  String get providersSignedIn => 'Signed in.';

  @override
  String get providersContinueChatGpt => 'Continue with ChatGPT';

  @override
  String get providersChatGptPlanNote =>
      'Not signed in. Uses the usage included in your ChatGPT plan.';

  @override
  String get providersChatGptConnected => 'Signed in. Uses your ChatGPT plan.';

  @override
  String get providersChatGptEnded =>
      'Your ChatGPT sign-in ended. Sign in again.';

  @override
  String get providersChatGptUpgrade =>
      'Sign in again to use OpenAI\'s official sign-in';

  @override
  String get providersChatGptSignInNote =>
      'This uses the usage included in your ChatGPT plan. You sign in on OpenAI\'s own page; the address to open is shown here.';

  @override
  String get providersChatGptOtherAccount =>
      'Use a different account or workspace';

  @override
  String get providersChatGptPaste =>
      'If the browser is on another device, the page at 127.0.0.1 does not load there. Copy its whole address and paste it here.';

  @override
  String get providersChatGptDeclined =>
      'The ChatGPT sign-in was not approved.';

  @override
  String get providersChatGptPlanNotGranted =>
      'ChatGPT did not grant use of your plan, so you are not signed in. Try again and allow it.';

  @override
  String get providersChatGptAccountMismatch =>
      'That is another ChatGPT account or workspace than the one kept here. To switch, choose “Use a different account or workspace”.';

  @override
  String get providersChatGptUnverified =>
      'The sign-in response could not be verified. Try again.';

  @override
  String get providersChatGptRevocationUnconfirmed =>
      'Signed out here, but OpenAI did not confirm it. To be sure, disconnect pirc in your ChatGPT settings.';

  @override
  String get providersManageUsage => 'Manage usage';

  @override
  String get providersManageUsageNote => 'Opens your ChatGPT usage page';

  @override
  String get chatGptPlanUsing => 'Using ChatGPT plan';

  @override
  String get chatGptPlanIntroTitle => 'You\'re using your ChatGPT plan';

  @override
  String get chatGptPlanIntro =>
      'Requests to this account\'s models use the usage included in your ChatGPT plan. pirc does not charge for them. You can see and manage your usage in the ChatGPT settings.';

  @override
  String get chatGptPlanGotIt => 'Got it';

  @override
  String get providersReplyDetail => 'Reply detail';

  @override
  String get providersReplyDetailNote =>
      'ChatGPT account replies. Applies from the next request.';

  @override
  String get providersReplyDetailLow => 'Low';

  @override
  String get providersReplyDetailMedium => 'Medium';

  @override
  String get providersReplyDetailHigh => 'High';

  @override
  String get memoryRestore => 'Restore';

  @override
  String get memoryForget => 'Forget';

  @override
  String get memoryProposals => 'Waiting for your answer';

  @override
  String get memoryReject => 'Reject';

  @override
  String get memoryApprove => 'Approve';

  @override
  String get memoryProposalAdd => 'Add to memory';

  @override
  String get memoryProposalReplace => 'Change an entry';

  @override
  String get memoryProposalRemove => 'Remove an entry';

  @override
  String get memoryProposalNow => 'Now';

  @override
  String get memoryProposalNew => 'Proposed';

  @override
  String get memoryProposalWords => 'Your words';

  @override
  String memoryProposalWordsIn(String chat) {
    return 'Your words in \"$chat\"';
  }

  @override
  String get memoryAboutYou => 'About you';

  @override
  String get memoryNone => 'Nothing yet.';

  @override
  String get memoryNotes => 'Notes';

  @override
  String get memoryRemoved => 'Removed';

  @override
  String get projectNotes => 'Project notes';

  @override
  String projectNotesCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count notes',
      one: '1 note',
      zero: 'No notes',
    );
    return '$_temp0';
  }

  @override
  String get projectNotesOffline => 'Node offline';

  @override
  String get projectNotesGatewayCopy =>
      'The Node is offline. These are the Gateway\'s copies; you can forget notes when the Node is back.';

  @override
  String get projectNotesNodeUpdate =>
      'Update the Node to forget notes here. These are the Gateway\'s copies.';

  @override
  String get projectNotesNotStarted =>
      'Notes can be forgotten once a conversation in this repository has run.';

  @override
  String get projectNotesRolledBack =>
      'The Node\'s notes are older than the Gateway\'s copy, as after restoring a backup. Conversations get no notes until you choose where to start.';

  @override
  String get projectNotesFromNode => 'Start from the Node\'s copy';

  @override
  String get projectNotesFromNodeLoses =>
      'Notes learned after the backup are lost. Notes you forgot one by one stay forgotten. Notes you forgot all at once after the backup come back.';

  @override
  String get projectNotesFromGateway => 'Start from the Gateway\'s copy';

  @override
  String get projectNotesFromGatewayLoses =>
      'The link from each restored note to the messages it was learned from is lost, and so is anything on the Node that the Gateway no longer has.';

  @override
  String get projectNotesShared =>
      'Other people also have notes in this repository.';

  @override
  String get projectNotesStart => 'Start';

  @override
  String get projectNotesReplaced => 'Replaced by a newer note';

  @override
  String get projectNotesRemoveAll => 'Forget all notes';

  @override
  String get projectNotesRemoveAllMessage =>
      'Every note of yours for this repository is forgotten. This cannot be undone.';

  @override
  String projectNotesOmitted(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count notes are left out of each request for size; the newest and most relevant go first.',
      one:
          '1 note is left out of each request for size; the newest and most relevant go first.',
    );
    return '$_temp0';
  }

  @override
  String get projectNotesNone => 'No notes.';

  @override
  String get projectNotesSkipped => 'Not learned from';

  @override
  String get projectNotesSkippedInvalid => 'The model gave no usable answer';

  @override
  String get projectNotesSkippedCutOff => 'The model\'s answer was cut off';

  @override
  String get projectNotesSkippedTooLarge => 'The exchange is too large';

  @override
  String get pushTargets => 'Where notifications go';

  @override
  String get pushNone => 'No device receives notifications yet.';

  @override
  String get pushFailing => 'Delivery is failing';

  @override
  String get pushSendTest => 'Send a test';

  @override
  String pushSent(int count) {
    return 'Sent to $count targets.';
  }

  @override
  String get notificationChecking =>
      'Reconnecting and checking the latest state';

  @override
  String get notificationHandled => 'This was already handled';

  @override
  String get notificationExpired => 'This question expired';

  @override
  String get notificationExpiredDetail => 'It can no longer be answered.';

  @override
  String get notificationOffline => 'Could not check the latest state';

  @override
  String notificationChoiceKept(String choice) {
    return 'Your choice is kept: $choice';
  }

  @override
  String get notificationOpenConversation => 'Open conversation';

  @override
  String get answerSheetTitle => 'Confirm your answer';

  @override
  String answerSheetCheckedHere(String time) {
    return 'From the notification · checked at $time: the question is still open, control on this device';
  }

  @override
  String answerSheetChecked(String time) {
    return 'From the notification · checked at $time: the question is still open';
  }

  @override
  String answerSheetControlledBy(String name) {
    return 'Controlled by $name. Take control to send.';
  }

  @override
  String get answerSheetTakeControl => 'Take control';

  @override
  String get answerSheetSend => 'Send answer';

  @override
  String get pushThisPhoneOn => 'This phone gets notifications';

  @override
  String get pushThisPhoneOff => 'This phone gets no notifications';

  @override
  String get pushConnecting => 'Connecting to the distributor…';

  @override
  String get pushSetupFailed => 'Push could not be set up';

  @override
  String pushLastDelivered(String time) {
    return 'last delivered $time';
  }

  @override
  String get pushThisDevice => 'This phone';

  @override
  String get pushOn => 'Push notifications';

  @override
  String get pushDistributor => 'Distributor';

  @override
  String get pushChooseDistributor => 'Choose';

  @override
  String get pushNoDistributor =>
      'No UnifiedPush distributor is installed. Install one, such as ntfy, then come back to turn push on.';

  @override
  String get pushConflict =>
      'These settings were changed elsewhere. The current values are shown; make your change again.';

  @override
  String get pushTargetGone =>
      'The Gateway no longer has this phone. Turn push off and on again.';

  @override
  String get pushCategories => 'Categories';

  @override
  String get pushCategoryNeedsYou => 'Needs you';

  @override
  String get pushCategoryNeedsYouNote =>
      'Questions, missed runs, model approvals, budget requests, handovers';

  @override
  String get pushCategoryDone => 'Done';

  @override
  String get pushCategoryDoneNote =>
      'Finished schedules, pot replies, what pots noticed';

  @override
  String get pushCategoryProgress => 'Progress';

  @override
  String get pushCategoryProgressNote => 'A pot opening work';

  @override
  String get pushCategoryCalendar => 'Calendar reminders';

  @override
  String get pushCategoryCalendarNote => 'Reminders of your events';

  @override
  String get pushLevelImmediate => 'At once';

  @override
  String get pushLevelDigest => 'Summary';

  @override
  String get pushLevelOff => 'Off';

  @override
  String get pushDigestAt => 'Summary time';

  @override
  String get pushDigestAtNote =>
      'Items set to Summary arrive together once a day.';

  @override
  String get pushQuietHours => 'Quiet hours';

  @override
  String get pushQuietHoursNote =>
      'Needs-you items arrive silently; done and progress wait for the summary when quiet hours end.';

  @override
  String get pushQuietStart => 'Starts';

  @override
  String get pushQuietEnd => 'Ends';

  @override
  String get pushLockScreen => 'Lock screen';

  @override
  String get pushLockScreenShows => 'Show';

  @override
  String get pushLockHidden => 'No content';

  @override
  String get pushLockTitle => 'Title only';

  @override
  String get pushLockFull => 'Everything';

  @override
  String get pushLockScreenNote =>
      'Android shows only the title when its lock screen setting hides sensitive notification content (Settings → Notifications → Notifications on lock screen). With that setting off, Android shows the whole notification; \"No content\" always hides it.';

  @override
  String pushTimeZone(String zone) {
    return 'Times are in $zone.';
  }

  @override
  String get pushThisBrowser => 'This browser';

  @override
  String get pushWebOn => 'This browser gets notifications';

  @override
  String get pushWebOff => 'This browser gets no notifications';

  @override
  String get pushWebAsking => 'Waiting for your answer to the browser…';

  @override
  String get pushWebTurningOn => 'Turning on…';

  @override
  String get pushWebTurningOff => 'Turning off…';

  @override
  String get pushWebShared =>
      'Off on a shared computer: notifications show names and message text, and arrive after the tab is closed. To use them, turn off \"This is a shared computer\" in Settings → Account and this device.';

  @override
  String get pushWebInsecure =>
      'Notifications need https. Open pirc at its https address.';

  @override
  String get pushWebHomeScreen =>
      'On iPhone and iPad, notifications work only in pirc added to the Home Screen (iOS 16.4 or later). Add it from the Share menu, then open it from the Home Screen.';

  @override
  String get pushWebUnsupported =>
      'This browser does not support Web Push. A private window can also turn it off.';

  @override
  String get pushWebBlocked =>
      'The browser blocks notifications from this site. Only the site settings of the browser can allow them again.';

  @override
  String get pushWebDismissed =>
      'Notifications were not allowed. Try again and choose to allow them.';

  @override
  String get pushWebUnanswered =>
      'The browser did not answer. Look for its permission question near the address bar, then try again.';

  @override
  String get pushWebNoWorker =>
      'pirc\'s background service is not running in this browser. Reload the page, then try again.';

  @override
  String get pushWebSubscribeFailed =>
      'The browser could not register with its push service. Check the network and try again. Some browsers block push services in their privacy settings.';

  @override
  String get pushWebGatewayRefused =>
      'The Gateway did not accept this browser. Try again.';

  @override
  String get pushWebGatewayUnknown =>
      'Not sure the Gateway got this browser\'s subscription. Try again.';

  @override
  String get pushWebTurnOffFailed =>
      'The browser could not turn notifications off. Try again, or block notifications from this site in the browser\'s settings.';

  @override
  String get pushWebStillListed =>
      'This browser gets no more notifications, but the Gateway could not be told and may still list it. The Gateway drops it when a notification cannot be delivered, or you can remove it under \"Where notifications go\".';

  @override
  String get pushWebDropped =>
      'The browser dropped this subscription. Turn notifications on again.';

  @override
  String get pushWebKeyChanged =>
      'The Gateway\'s push key changed, so this subscription no longer works. Turn notifications on again.';

  @override
  String get pushWebGone =>
      'The Gateway no longer has this browser. Turn notifications on again.';

  @override
  String get pushWebUnconfirmed =>
      'The Gateway has not confirmed this browser yet. Try again.';

  @override
  String get pushWebTurnOnAgain => 'Turn on again';

  @override
  String get pushWebTestUnknown =>
      'Not sure the test notification was sent. Check this browser\'s notifications.';

  @override
  String get pushPermissionTitle => 'Permission';

  @override
  String get pushPermissionGranted => 'pirc may show notifications';

  @override
  String get pushPermissionDenied =>
      'Android does not let pirc show notifications';

  @override
  String get pushPermissionAsk => 'Allow';

  @override
  String get pushChannelsNote =>
      'Sound, vibration and pop-ups are set per category in Android\'s notification settings.';

  @override
  String get pushOpenSystemSettings => 'Open system notification settings';

  @override
  String get pushStyle => 'Style';

  @override
  String get quickReplyOverlay => 'Quick reply over other apps';

  @override
  String get quickReplyOverlayNote =>
      'Shows the question and its choices over other apps, and checks the latest state before you can send. Needs \"Display over other apps\"; without it a normal notification is shown.';

  @override
  String get quickReplyOverlayWaiting =>
      'Off until \"Display over other apps\" is allowed.';

  @override
  String get calendarAllowRead => 'Agents may read the calendar';

  @override
  String get calendarAllowPropose => 'Agents may propose changes';

  @override
  String get calendarAllowProposeNote =>
      'Each change waits for your answer in the conversation.';

  @override
  String get modesNoWarnings =>
      'The Gateway does not report mode files or their warnings yet; see its log.';

  @override
  String get transitionTitle => 'Switching hosts';

  @override
  String get transitionCancelled =>
      'The switch was cancelled; the work stays where it was.';

  @override
  String get transitionStopping => 'Stopping work on the current host';

  @override
  String get transitionRevoking => 'Confirming its access is removed';

  @override
  String get transitionPreparing => 'Preparing the new host';

  @override
  String get transitionSwitched => 'Switched';

  @override
  String get transitionSourceOffline =>
      'The current host is offline. Nothing starts on the new host before it confirms.';

  @override
  String get transitionNeedsAck => 'Some access could not be proven removed.';

  @override
  String get transitionNeedsAuthority =>
      'The permission to switch expired. Renew it to continue.';

  @override
  String get transitionUncertain =>
      'Not sure the last step arrived. Waiting for the host.';

  @override
  String get transitionBlocked =>
      'Something from the old environment is still running. The switch cannot continue until it stops.';

  @override
  String get transitionReviewRequired =>
      'The switch did not start because what you reviewed has changed. Cancel it, then preview again.';

  @override
  String transitionCancelling(String host) {
    return 'Cancelling, waiting for $host.';
  }

  @override
  String get transitionNothingStarted => 'Nothing has started there yet.';

  @override
  String get transitionAccessUnproven =>
      'Old access could not be proven removed.';

  @override
  String transitionAckAll(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Continuing confirms all $count items:',
      one: 'Continuing confirms this item:',
    );
    return '$_temp0';
  }

  @override
  String transitionItem(String what, int count) {
    return '$what: $count';
  }

  @override
  String transitionItemWhy(String what, int count, String why) {
    return '$what: $count, $why';
  }

  @override
  String get transitionItemBrowser => 'Browser';

  @override
  String get transitionItemHostCommand => 'Approved command on the host';

  @override
  String get transitionItemHostTerminal => 'Terminal on the host';

  @override
  String get transitionItemTerminal => 'Terminal';

  @override
  String get transitionItemSandbox => 'Sandboxed process';

  @override
  String get transitionItemProxy => 'Network access';

  @override
  String get transitionItemContainment => 'Processes this host cannot contain';

  @override
  String get transitionItemLegacy => 'Work from before it was recorded';

  @override
  String get transitionItemUnattributed =>
      'Work that cannot be matched to a folder';

  @override
  String get transitionWhyUnwatched => 'no longer watched';

  @override
  String get transitionWhyUnconfirmed => 'not confirmed stopped';

  @override
  String get transitionWhyRunning => 'still running';

  @override
  String get transitionWhyEffects => 'its effects may remain';

  @override
  String get transitionErrorControl => 'Another device has control.';

  @override
  String get transitionErrorChangedList =>
      'The list to confirm has changed. Review it again.';

  @override
  String get transitionErrorUnproven =>
      'Old access is not confirmed removed yet.';

  @override
  String get transitionErrorFinished => 'The switch had already finished.';

  @override
  String get transitionErrorCancelled =>
      'The switch had already been cancelled.';

  @override
  String get transitionErrorStopping =>
      'Work is still stopping. Try again shortly.';

  @override
  String get transitionErrorOther =>
      'That step did not complete. The switch is unchanged.';

  @override
  String get transitionPlanChanged =>
      'The plan changed. Preview the switch again.';

  @override
  String get transitionAcknowledge => 'Continue anyway';

  @override
  String get transitionReauthorize => 'Renew permission';

  @override
  String get transitionCancel => 'Cancel the switch';

  @override
  String get composerTransitioning => 'Switching hosts. Your draft is kept.';

  @override
  String get envFolders => 'Folders and their rights';

  @override
  String get envRead => 'Read only';

  @override
  String get envReadAroundWorkspace =>
      'Read only. The workspace inside stays writable.';

  @override
  String get envWrite => 'May write';

  @override
  String get envDeny => 'No access';

  @override
  String get envRevoke => 'Remove';

  @override
  String get envAddFolder => 'Add a folder';

  @override
  String get envFolderNext =>
      'Applies from the next message. What is running keeps the access it had.';

  @override
  String get envFolderNextWaiting =>
      'The changes apply from the next message. What is running now, in the background too, and open terminals keep the access they had.';

  @override
  String get envFolderDenyStops =>
      'Stops what is running in this conversation.';

  @override
  String get envFolderPath => 'Folder path on the host';

  @override
  String get envSwitch => 'Switch host…';

  @override
  String get envSwitchTo => 'Switch to';

  @override
  String envPreviewTitle(String target) {
    return 'Switch to $target?';
  }

  @override
  String get envPreviewStops =>
      'Running work, terminals and the browser stop on the current host.';

  @override
  String get envPreviewStays =>
      'The conversation, its tasks and your drafts stay. Files are not copied.';

  @override
  String get envConfirm => 'Switch';

  @override
  String get envBlockedCrossNode =>
      'Moving to another host is not available yet.';

  @override
  String get envBlockedPendingWork => 'Work is still running here.';

  @override
  String get envBlockedNode => 'The host is offline or cannot do this.';

  @override
  String get envBlockedUnchanged => 'This is the current environment.';

  @override
  String get envBlockedResource =>
      'A folder or resource is missing on the target.';

  @override
  String get envBlockedUnderWay => 'A switch is already under way.';

  @override
  String get envBlockedOverlap => 'The folder overlaps one that needs review.';

  @override
  String get envBlockedPolicy => 'The new folder has different host rules.';

  @override
  String get envBlockedMode =>
      'The new folder does not offer this conversation\'s mode.';

  @override
  String get envBlockedTarget => 'The host cannot set up the new folder.';

  @override
  String get envBlockedOther => 'This switch is not possible right now.';

  @override
  String envPreviewUnobserved(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count items from before cannot be proven stopped. You will be asked to confirm them.',
      one:
          '1 item from before cannot be proven stopped. You will be asked to confirm it.',
    );
    return '$_temp0';
  }

  @override
  String get scopeOccurrence => 'This one';

  @override
  String get scopeFollowing => 'This and later ones';

  @override
  String get scopeSeries => 'The whole series';

  @override
  String get eventNew => 'New event';

  @override
  String get eventEdit => 'Edit';

  @override
  String get eventTitle => 'Title';

  @override
  String get eventAllDay => 'All day';

  @override
  String eventAllDaySpan(String first, String last) {
    return 'All day, $first – $last';
  }

  @override
  String get eventStart => 'Starts (YYYY-MM-DD)';

  @override
  String get eventTime => 'Time (HH:mm)';

  @override
  String get eventEnd => 'Ends (YYYY-MM-DD)';

  @override
  String get eventRepeat => 'Repeat';

  @override
  String get repeatNone => 'Does not repeat';

  @override
  String get repeatDaily => 'Every day';

  @override
  String get repeatWeekly => 'Every week';

  @override
  String get repeatMonthly => 'Every month';

  @override
  String get repeatYearly => 'Every year';

  @override
  String get eventLocation => 'Place';

  @override
  String get eventNotes => 'Notes';

  @override
  String timeZoneUse(String zone) {
    return 'Use $zone';
  }

  @override
  String timeZoneUseNote(String offset) {
    return 'Instead of the fixed $offset. The times on the clock stay and follow clock changes.';
  }

  @override
  String eventZone(String zone) {
    return 'Time zone of this event: $zone';
  }

  @override
  String eventTimesInZone(String zone) {
    return 'The times are in $zone.';
  }

  @override
  String eventSavedInCalendarZone(String zone, String time) {
    return 'Saved time in your calendar ($zone): $time';
  }

  @override
  String get eventReminder => 'Reminder';

  @override
  String get reminderNone => 'None';

  @override
  String get reminderAtStart => 'At the start';

  @override
  String get reminder10Minutes => '10 minutes before';

  @override
  String get reminder1Hour => '1 hour before';

  @override
  String get reminder1Day => '1 day before';

  @override
  String get reminderCustom => 'Another time';

  @override
  String get reminderMinutesLabel => 'Minutes before';

  @override
  String get reminderAdd => 'Add reminder';

  @override
  String get reminderInvalid =>
      'Enter a whole number of minutes from 0 to 43200.';

  @override
  String get taskNew => 'New agent task';

  @override
  String get taskEdit => 'Edit task';

  @override
  String get taskPrompt => 'What the agent does';

  @override
  String get taskPickTarget => 'Choose a project';

  @override
  String get taskRepeats => 'Repeats';

  @override
  String get taskCron => 'When (cron)';

  @override
  String get taskCronHelp => 'minute hour day month weekday, e.g. 0 9 * * 1-5';

  @override
  String get taskAt => 'When';

  @override
  String get calendarNew => 'New';

  @override
  String get calendarPrevious => 'Previous';

  @override
  String get calendarNext => 'Next';

  @override
  String get viewMonth => 'Month';

  @override
  String get viewWeek => 'Week';

  @override
  String get viewDay => 'Day';

  @override
  String get viewList => 'List';

  @override
  String get calendarToday => 'Today';

  @override
  String get runGatewayStoppedStarting =>
      'The Gateway stopped while it was starting the run';

  @override
  String get runGatewayStoppedBefore =>
      'The Gateway stopped before the task reached the agent';

  @override
  String get runAgentStoppedBefore =>
      'The agent stopped before it took the task';

  @override
  String get runNoAnswer => 'The run ended without a final answer';

  @override
  String runNotStarted(String reason) {
    return 'Could not start the run: $reason';
  }

  @override
  String get taskMissed => 'Missed';

  @override
  String get taskMark => 'Agent task';

  @override
  String get taskPlanned => 'Planned';

  @override
  String get taskDone => 'Done';

  @override
  String get calendarItemGone =>
      'This item is not in the shown range any more.';

  @override
  String get eventDeleteTitle => 'Delete this event?';

  @override
  String get eventRepeats => 'Repeats';

  @override
  String get taskAllowRun => 'Run it now';

  @override
  String get taskDismiss => 'Dismiss';

  @override
  String get taskSkipAsk => 'Skip this missed run?';

  @override
  String get taskSkipAskNote =>
      'It will not run. The task runs again at its next time.';

  @override
  String get taskTargetGone =>
      'Paused: its project is gone. Edit it and pick a new one.';

  @override
  String get taskPaused => 'Paused';

  @override
  String get taskRunNow => 'Run now';

  @override
  String get taskResume => 'Resume';

  @override
  String get taskPause => 'Pause';

  @override
  String get legendEvent => 'Event';

  @override
  String calendarDayCount(String day, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count items',
      one: '1 item',
    );
    return '$day · $_temp0';
  }

  @override
  String get calendarWeekEmpty => 'Nothing scheduled this week';

  @override
  String get calendarChooseMonth => 'Choose month';

  @override
  String get calendarYearLabel => 'Year';

  @override
  String get calendarMonthLabel => 'Month';

  @override
  String get projectRemove => 'Remove project…';

  @override
  String get projectStillLoading => 'Waiting for the project to load.';

  @override
  String projectRemoveTitle(String name) {
    return 'Remove $name?';
  }

  @override
  String get projectRemoveBody =>
      'It leaves your lists and its agent tasks pause. Its folder, files and history stay on the host; adding the same folder again brings it back.';

  @override
  String get projectRemoveFreesBody =>
      'It leaves your lists, its agent tasks pause, and it no longer takes one of the host\'s places for projects. Its folder, files and conversations stay on the host; adding the same folder again brings it back.';

  @override
  String get projectRemoveWaiting =>
      'Removed. Waiting for the host to free its place.';

  @override
  String get projectRemoveConfirm => 'Remove';

  @override
  String get projectRemoveOffline =>
      'The host is offline. Connect it so it can confirm the project is idle, then try again.';

  @override
  String get projectRemoveSwitchTarget =>
      'A conversation is switching to this project. Finish or cancel that switch first.';

  @override
  String get projectConversations => 'Conversations';

  @override
  String get projectResources => 'Resources';

  @override
  String get projectRules => 'Rules';

  @override
  String get capMemorySearch => 'Search memory';

  @override
  String get capRemoteRecall => 'Recall from other conversations';

  @override
  String get capSchedules => 'Create agent tasks';

  @override
  String get capWebSearch => 'Search the web';

  @override
  String get projectConfigChanged =>
      'The project config changed. Review it again before trusting it.';

  @override
  String get projectConfigInvalid => 'The project config is not valid.';

  @override
  String configUnreadable(String file, String detail) {
    return 'Cannot read $file: $detail';
  }

  @override
  String configJson(String file, int line, int column, String detail) {
    return '$file is not valid JSON (line $line, column $column): $detail';
  }

  @override
  String configRequired(String expected) {
    return 'required ($expected)';
  }

  @override
  String configType(String expected, String received) {
    return 'expected $expected, received $received';
  }

  @override
  String get configInteger => 'expected an integer';

  @override
  String configOption(String options, String received) {
    return 'expected one of $options, received ’$received’';
  }

  @override
  String configAtMost(String value) {
    return 'must be at most $value';
  }

  @override
  String configUnder(String value) {
    return 'must be less than $value';
  }

  @override
  String configCharactersAtLeast(String value) {
    return 'at least $value characters';
  }

  @override
  String configCharactersOver(String value) {
    return 'more than $value characters';
  }

  @override
  String configCharactersAtMost(String value) {
    return 'at most $value characters';
  }

  @override
  String configCharactersUnder(String value) {
    return 'fewer than $value characters';
  }

  @override
  String configUnknownKeys(String keys) {
    return 'unknown keys: $keys';
  }

  @override
  String errorProjectConfig(String detail) {
    return 'The project config is invalid: $detail';
  }

  @override
  String get projectConfigEmpty => 'This project has no config to trust.';

  @override
  String get projectTrusted => 'Trusted: its hooks and settings run.';

  @override
  String get projectNotTrusted =>
      'Not trusted: its hooks and settings do not run.';

  @override
  String get projectUntrust => 'Withdraw trust';

  @override
  String get projectTrust => 'Trust';

  @override
  String projectCreated(String name) {
    return '$name was added.';
  }

  @override
  String get projectNew => 'New project';

  @override
  String get workStandalone => 'Standalone';

  @override
  String get workOwnFolder => 'Only its own folder';

  @override
  String workOwnFolderAnd(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Its own folder and $count more',
      one: 'Its own folder and 1 more',
    );
    return '$_temp0';
  }

  @override
  String get workOwnFolderNote =>
      'It reads and changes files only in a folder of its own. Add a folder here when it needs more.';

  @override
  String get workStandaloneEmpty =>
      'No project needed. It gets a folder of its own with the first message.';

  @override
  String workFolderMissing(String path) {
    return 'The folder of this conversation is no longer on its host: $path. Nothing runs until it is there again.';
  }

  @override
  String get workFolderRestore => 'Make it again, empty';

  @override
  String get workPlaceTitle => 'Folders of standalone Work';

  @override
  String get workPlaceNote =>
      'Each standalone Work gets a folder of its own in here. A change is for new ones; folders that exist stay where they are.';

  @override
  String get workPlaceMissing =>
      'This folder is not there. New standalone Work starts again when it is back or another one is chosen.';

  @override
  String workPlaceFolder(String host) {
    return 'Folder on $host';
  }

  @override
  String workPlaceUsual(String path) {
    return 'Back to $path';
  }

  @override
  String get workPlaceOffline => 'Shown when the host is online';

  @override
  String get projectHost => 'Host';

  @override
  String get projectName => 'Name';

  @override
  String get projectPath => 'Folder on the host';

  @override
  String get hostFolderBrowse => 'Browse';

  @override
  String get hostFolderTitle => 'Choose a folder';

  @override
  String get hostFolderChoose => 'Choose';

  @override
  String get hostFolderUp => 'Up one folder';

  @override
  String get hostFolderSearch => 'Search in this folder';

  @override
  String get hostFolderNew => 'New folder';

  @override
  String get hostFolderNewName => 'Folder name';

  @override
  String get hostFolderCreate => 'Create';

  @override
  String get hostFolderHidden => 'Show hidden folders';

  @override
  String get hostFolderEmpty => 'No folders in here.';

  @override
  String get hostFolderNoMatch => 'No folder matches.';

  @override
  String get hostFolderCut =>
      'This folder has too many entries to show all. Search for the name, or type the path.';

  @override
  String get hostFolderNoProject =>
      'This folder itself cannot be chosen. Open a folder in it or make a new one.';

  @override
  String get projectFolderMade => 'Let pirc create it';

  @override
  String get projectFolderMadeBody =>
      'A new folder in ~/pirc/projects on the host';

  @override
  String get projectFolderOwn => 'Choose a folder';

  @override
  String get projectFolderOwnBody => 'One that is already on the host';

  @override
  String get projectNoHost =>
      'No host that takes projects is connected. Chat runs on a node of its own. To add a host, set up a pirc node on the computer your code is on: the install guide has the steps.';

  @override
  String projectOnHost(String host) {
    return 'On $host';
  }

  @override
  String get projectCreate => 'Add';

  @override
  String get browserRecordings => 'Recordings';

  @override
  String get browserRecordingLoad => 'Load';

  @override
  String browserRecordingEnded(String time) {
    return 'Recording ended at $time and was saved.';
  }

  @override
  String browserRecordingEndedEmpty(String time) {
    return 'Recording ended at $time. Nothing was saved.';
  }

  @override
  String get browserRecordingFailed => 'The recording could not be loaded.';

  @override
  String get browserRecordingOpen => 'Open in another app';

  @override
  String browserRecordingSize(String megabytes) {
    return '$megabytes MB';
  }

  @override
  String get browserRecordingPlay => 'Play in the app';

  @override
  String get recordingPlay => 'Play';

  @override
  String get recordingPause => 'Pause';

  @override
  String recordingPosition(String position, String duration) {
    return '$position of $duration';
  }

  @override
  String get recordingSpeed => 'Playback speed';

  @override
  String get recordingSave => 'Save to Downloads';

  @override
  String get recordingClose => 'Close the player';

  @override
  String recordingSaved(String name) {
    return 'Saved to Downloads as $name.';
  }

  @override
  String get recordingSaveFailed => 'The recording could not be saved.';

  @override
  String get recordingPlaybackFailed => 'The recording could not be played.';

  @override
  String get imageLabel => 'Image';

  @override
  String get imageViewerRemove => 'Remove';

  @override
  String get pictureEdit => 'Edit';

  @override
  String get pictureRestore => 'Restore original';

  @override
  String get pictureEditTitle => 'Edit picture';

  @override
  String get pictureEditFailed => 'The picture could not be saved. Try again.';

  @override
  String get pictureCrop => 'Crop';

  @override
  String get pictureDraw => 'Draw';

  @override
  String get pictureRedo => 'Redo';

  @override
  String get pictureRotate => 'Rotate right';

  @override
  String get pictureShapeFree => 'Free';

  @override
  String get pictureLineThin => 'Thin line';

  @override
  String get pictureLineMedium => 'Medium line';

  @override
  String get pictureLineThick => 'Thick line';

  @override
  String get pictureColorRed => 'Red';

  @override
  String get pictureColorYellow => 'Yellow';

  @override
  String get pictureColorGreen => 'Green';

  @override
  String get pictureColorBlue => 'Blue';

  @override
  String get pictureColorBlack => 'Black';

  @override
  String get pictureColorWhite => 'White';

  @override
  String get imageUnreadable => 'This image cannot be shown.';

  @override
  String get statusCompleted => 'Completed';

  @override
  String get statusStopped => 'Stopped';

  @override
  String get statusTimedOut => 'Timed out';

  @override
  String get statusPending => 'Waiting';

  @override
  String get statusStarting => 'Starting…';

  @override
  String get statusInProgress => 'In progress';

  @override
  String get jobPreparing => 'Preparing';

  @override
  String get jobReady => 'Ready';

  @override
  String get jobOpened => 'Opened';

  @override
  String get jobStale => 'Out of date';

  @override
  String get jobInterrupted => 'Interrupted';

  @override
  String get operationRecorded => 'Recorded';

  @override
  String get resultKindMarkdown => 'Document';

  @override
  String get resultKindCode => 'Code';

  @override
  String get resultKindTable => 'Table';

  @override
  String get timeZone => 'Time zone';

  @override
  String timeZoneDevice(String offset) {
    return 'This device\'s (UTC$offset)';
  }

  @override
  String timeZoneUtc(String offset) {
    return 'UTC$offset';
  }

  @override
  String get timeZoneNote =>
      'The calendar shows times and creates events and tasks in this time zone.';

  @override
  String get newPotTitle => 'New pot';

  @override
  String newPotStep(int step, String title) {
    return '$step / 4 · $title';
  }

  @override
  String get newPotStepLook => 'Look and personality';

  @override
  String get newPotStepWork => 'Work';

  @override
  String get newPotStepReach => 'What it can do';

  @override
  String get newPotStepModels => 'Models';

  @override
  String get newPotNext => 'Next';

  @override
  String newPotCreate(String name) {
    return 'Create $name';
  }

  @override
  String get newPotCreatePlain => 'Create';

  @override
  String get potThisPot => 'this pot';

  @override
  String get potAvatarColors => 'Avatar colour';

  @override
  String potAvatarColor(int n) {
    return 'Colour $n';
  }

  @override
  String get potAvatarUpload => 'Upload a picture';

  @override
  String get potAvatarNote => 'Choose a color or upload an image.';

  @override
  String get potAvatarChoose => 'Choose another picture';

  @override
  String get potAvatarRemove => 'Remove the picture';

  @override
  String get potAvatarUploading => 'Uploading the picture…';

  @override
  String get potGroupBasic => 'Basic';

  @override
  String get potName => 'Name';

  @override
  String get potNameHint => 'What to call it';

  @override
  String get potGroupPersonality => 'Personality (soul)';

  @override
  String get potTemplateRigorous => 'Rigorous';

  @override
  String get potTemplateConcise => 'Concise';

  @override
  String get potTemplateFriendly => 'Friendly';

  @override
  String get potTemplateCustom => 'Custom';

  @override
  String get potTemplateRigorousText =>
      'Precise and careful. Checks facts before answering, says when unsure, and prefers correctness over speed.';

  @override
  String get potTemplateConciseText =>
      'Brief and direct. Answers in as few words as possible and skips pleasantries.';

  @override
  String get potTemplateFriendlyText =>
      'Warm and encouraging. Explains things plainly and checks that the user is comfortable with the next step.';

  @override
  String get potPersonalityHint => 'How it talks';

  @override
  String get potPersonalityNote =>
      'Personality only changes how it talks; it gives no permissions.';

  @override
  String get potGroupAnswers => 'Answers';

  @override
  String get potAnswersShort => 'Short';

  @override
  String get potAnswersNormal => 'Normal';

  @override
  String get potAnswersDetailed => 'Detailed';

  @override
  String get potAnswersShortNote =>
      'A few sentences. Long material comes as a file.';

  @override
  String get potAnswersNormalNote =>
      'One or two paragraphs with the reasons that matter.';

  @override
  String get potAnswersDetailedNote =>
      'The result, then reasons, alternatives and what to watch for.';

  @override
  String get potGroupPreview => 'Speech preview';

  @override
  String get potPreviewRigorous =>
      'Found it: with the iPad\'s floating keyboard, viewInsets reports 0. Source: the Flutter MediaQuery docs.';

  @override
  String get potPreviewConcise => 'Floating keyboard: viewInsets is 0.';

  @override
  String get potPreviewFriendly =>
      'Good news, I found it! With the floating keyboard, viewInsets is 0. Shall I show you where that is in the docs?';

  @override
  String get potPreviewCustom =>
      'Here is what I found about viewInsets with the floating keyboard.';

  @override
  String get potPreviewNote => 'Preview, not a real reply';

  @override
  String get potGroupIntro => 'Intro';

  @override
  String get potIntroHint => 'One line about what it does';

  @override
  String get potIntroNote =>
      'Shown in the chat list and the @ menu, so you and other pots know whom to ask.';

  @override
  String get potGroupDescription => 'Work description';

  @override
  String get potDescriptionHint => 'How it should work';

  @override
  String get potDescriptionNote =>
      'Tells it how to work. Like the personality, nothing here gives it permissions.';

  @override
  String get potGroupResponsibilities => 'Responsibilities';

  @override
  String get potAddResponsibility => 'Add a responsibility';

  @override
  String get potResponsibilityNew => 'New responsibility';

  @override
  String get potResponsibilityEdit => 'Responsibility';

  @override
  String get potResponsibilityTitle => 'Title';

  @override
  String get potResponsibilityDetail => 'Detail (optional)';

  @override
  String get potMoveUp => 'Move up';

  @override
  String get potMoveDown => 'Move down';

  @override
  String get potRemove => 'Remove';

  @override
  String potTooLong(int max) {
    return 'At most $max characters';
  }

  @override
  String get potNameMissing => 'Give it a name';

  @override
  String get potGroupReach => 'How far it can go';

  @override
  String get potReachAnswer => 'Only answer you';

  @override
  String get potReachAnswerDetail =>
      'Doesn\'t watch anything and can\'t start work';

  @override
  String get potReachObserve => 'Watch and suggest';

  @override
  String get potReachObserveDetail =>
      'Watches only what you allow; you decide on its suggestions';

  @override
  String get potReachWork => 'Can start work';

  @override
  String potReachWorkDetail(String name) {
    return 'Opens work where you allow; each work is marked From $name and uses its budget';
  }

  @override
  String get potGroupObserve => 'What it can see';

  @override
  String get potObserveCalendar => 'Calendar';

  @override
  String get potObserveCalendarDetail => 'Your calendar\'s events';

  @override
  String get potObserveSchedules => 'Schedules';

  @override
  String get potObserveSchedulesDetail => 'Scheduled runs and their results';

  @override
  String get potObserveWorkspace => 'Project';

  @override
  String get potObserveProject => 'Chat project';

  @override
  String get potObserveSession => 'Work';

  @override
  String get potSourceDeleted => 'Deleted';

  @override
  String get potObserveWorkspaces => 'Projects';

  @override
  String get potObserveProjects => 'Chat projects';

  @override
  String get potObserveSessions => 'Works';

  @override
  String get potObserveAdd => 'Add a project or work';

  @override
  String get potObserveNothing => 'Nothing more to add.';

  @override
  String get potObserveOff =>
      'Only answering, it watches nothing. Choose “Watch and suggest” to let it see more.';

  @override
  String get potGroupDmSend => 'Message other pots';

  @override
  String get potGroupDmReceive => 'Messages from other pots';

  @override
  String get potDmAll => 'All pots';

  @override
  String get potDmSelected => 'Selected';

  @override
  String get potDmOff => 'Off';

  @override
  String get potDmNoPots => 'There are no other pots yet.';

  @override
  String potDmNote(String name) {
    return 'Messages are kept in Activity, where you can read them all. When off, $name and other pots talk only in groups.';
  }

  @override
  String potDmOffNote(String name) {
    return '$name won\'t message other pots; group conversations are not affected.';
  }

  @override
  String get potGroupWork => 'Work';

  @override
  String get potWorkLocationAdd => 'Add a place to open work';

  @override
  String get potWorkLocationsNone => 'No project to add.';

  @override
  String get potAccessRead => 'Read only';

  @override
  String get potAccessWrite => 'Read and write';

  @override
  String potAccessLabel(String access) {
    return 'Access: $access';
  }

  @override
  String potRemoveNamed(String name) {
    return 'Remove $name';
  }

  @override
  String get potMaxWorks => 'Works at the same time';

  @override
  String potMaxWorksValue(int count) {
    return 'At most $count';
  }

  @override
  String get potFewer => 'Fewer';

  @override
  String get potMore => 'More';

  @override
  String potWorkNote(String name) {
    return 'Each work it opens is marked “From $name”; you can take it over at any time.';
  }

  @override
  String get potGroupBudget => 'Budget';

  @override
  String get potBudgetMoney => 'Money per month';

  @override
  String get potBudgetTokens => 'Tokens per day';

  @override
  String get potBudgetDollars => 'US\$';

  @override
  String get potBudgetTokenUnit => 'tokens';

  @override
  String get potBudgetInvalid => 'Enter a number above 0';

  @override
  String get potBudgetNote =>
      'It and the work it opens all count. When a limit is used up it stops opening work and tells you. Subscription use counts toward a token limit, and toward a money limit only when “Show API-equivalent price” is on.';

  @override
  String get potBudgetNoneNote =>
      'Both limits are off: no limit of its own stops its spending. The total limits for all pots, if you set any, still apply.';

  @override
  String get potNoBudget => 'No budget limit';

  @override
  String get potNoLimitsTitle => 'Turn off both limits?';

  @override
  String potNoLimitsBody(String name) {
    return '$name wakes by itself. With both limits off, no limit of its own stops its spending. Only the total limits for all pots, if you set any, stop it, or you pausing it. Pausing does not stop work it already opened; stop that in the work.';
  }

  @override
  String get potNoLimitsConfirm => 'Turn off both';

  @override
  String potNoLimitsApproveNote(String name) {
    return '$name has no budget limit now, so there is no limit for an approval to raise.';
  }

  @override
  String potLimitOffApproveNote(String name) {
    return 'This limit of $name is off now, so there is nothing to raise.';
  }

  @override
  String get potGroupReview => 'Reviews its own work';

  @override
  String get potReviewOff => 'Off';

  @override
  String get potReviewDay => '1 day';

  @override
  String get potReviewTwoDays => '2 days';

  @override
  String get potReviewWeek => '1 week';

  @override
  String get potReviewNote =>
      'How often it looks back over its responsibilities and work by itself.';

  @override
  String potReachNote(String name) {
    return 'You can change all of this later in $name\'s settings. Smaller permissions apply at once; running work is checked again against them.';
  }

  @override
  String potGroupOwnModels(String name) {
    return 'Models $name uses';
  }

  @override
  String get potMainModel => 'Main model';

  @override
  String potFallback(int n) {
    return 'Fallback $n';
  }

  @override
  String get potAddFallback => 'Add a fallback';

  @override
  String get potRemoveFallback => 'Remove this fallback';

  @override
  String get potModelsNote =>
      'When the main model can\'t be used (budget used up, service down, host offline), the fallbacks are used in order; each switch is logged in Activity, and it switches back when the main model returns.';

  @override
  String get potNoModels => 'The Gateway serves no models yet.';

  @override
  String get potModelsLoading => 'Loading the models…';

  @override
  String get potPickModel => 'Choose a model';

  @override
  String get potGroupThinking => 'Thinking';

  @override
  String get potThinkingNone => 'This model has no thinking levels';

  @override
  String get potThinkingAuto => 'Adjust by itself';

  @override
  String get potThinkingAutoDetail =>
      'Uses the level above, raising or lowering it when needed';

  @override
  String potThinkingAutoOn(String level) {
    return 'Usually “$level”. It raises or lowers it by itself when needed, without asking you; each change is logged in Activity with the reason.';
  }

  @override
  String potThinkingAutoOff(String level) {
    return 'Always “$level”; it doesn\'t change it by itself.';
  }

  @override
  String get potGroupWorkModels => 'Models for work';

  @override
  String get potModeDirect => 'Direct';

  @override
  String get potModeAsk => 'Ask you';

  @override
  String potModeLabel(String mode) {
    return 'Use: $mode';
  }

  @override
  String potWorkModelsNote(String name) {
    return 'To use a stronger model, $name opens a work, picks the model and talks to it; that work is marked From $name. Models set to “Ask you” wait for your approval before the work opens.';
  }

  @override
  String potWorkModelsOffSettings(String reach, String section, String name) {
    return '“$reach” is chosen under “$section”, so $name can\'t open work and can\'t use other models. To let it use a stronger model, choose “Can start work” there.';
  }

  @override
  String potWorkModelsOff(String reach, String name) {
    return 'In the last step you chose “$reach”, so $name can\'t open work and can\'t use other models. To let it use a stronger model, go back and choose “Can start work”.';
  }

  @override
  String get potHeaderAnswer => 'Only answers you';

  @override
  String get potHeaderObserve => 'Observing';

  @override
  String get potHeaderWork => 'Can open work';

  @override
  String potBudgetMonthUsed(String used, String limit) {
    return 'This month $used / $limit';
  }

  @override
  String potBudgetDayUsed(String used, String limit) {
    return 'Today $used / $limit tokens';
  }

  @override
  String potProfileOf(String name) {
    return '$name\'s profile';
  }

  @override
  String threadDayToday(String time) {
    return 'Today $time';
  }

  @override
  String threadDayYesterday(String time) {
    return 'Yesterday $time';
  }

  @override
  String threadComposerHint(String name) {
    return 'Message $name…';
  }

  @override
  String threadReadOnlyDeleted(String name) {
    return '$name was deleted. This conversation is read-only.';
  }

  @override
  String threadReadOnlyArchived(String name) {
    return '$name is archived. This conversation is read-only.';
  }

  @override
  String threadRefused(String name, String reason) {
    return '$name was not woken: $reason';
  }

  @override
  String get threadFailed => 'The conversation could not be loaded.';

  @override
  String get cardReview => 'Review';

  @override
  String get cardFailed => 'This item could not be loaded.';

  @override
  String cardUnknown(String kind) {
    return 'This version of the app can\'t show this item ($kind).';
  }

  @override
  String cardWorkCoordinatedBy(String name) {
    return 'Coordinated by $name';
  }

  @override
  String get cardWorkTakenOver => 'You took it over';

  @override
  String get cardWorkMissing => 'This work is no longer available';

  @override
  String get cardWorkRunFinished => 'Run finished';

  @override
  String get cardWorkRunFailed => 'Run failed';

  @override
  String get cardWorkResultUnknown => 'Result unknown';

  @override
  String get cardWorkCheckAgain => 'Check again';

  @override
  String get chatChecksVerified => 'Checks passed';

  @override
  String get chatChecksFailed => 'Checks failed';

  @override
  String get chatChecksChecking => 'Running checks';

  @override
  String get chatChecksUnknown => 'Checks unknown';

  @override
  String get chatChecksUnavailable => 'Checks unavailable on this host';

  @override
  String get chatChecksReasonNodeOffline => 'The host is offline';

  @override
  String get chatChecksReasonRefused => 'The host refused the checks';

  @override
  String get chatChecksReasonNotRun => 'The host could not run the checks';

  @override
  String get chatChecksReasonNodeLost => 'The connection to the host was lost';

  @override
  String get chatChecksReasonGatewayRestarted => 'The Gateway restarted';

  @override
  String get chatChecksReasonNoAnswer => 'The host did not answer in time';

  @override
  String get chatChecksReasonSuperseded => 'Stopped when a new run started';

  @override
  String get chatChecksReasonStopped => 'Stopped with the session';

  @override
  String get chatChecksReasonWorkspaceChanged =>
      'Files changed while the checks ran';

  @override
  String get chatChecksReasonNotChecked => 'Checks have not run';

  @override
  String get chatChecksReasonOther => 'The check result could not be confirmed';

  @override
  String workResultPassed(int count) {
    return '$count passed';
  }

  @override
  String workResultFailed(int count) {
    return '$count failed';
  }

  @override
  String workResultSkipped(int count) {
    return '$count skipped';
  }

  @override
  String get runChecksUnverified => 'Run finished';

  @override
  String get runChecksVerified => 'Checks passed';

  @override
  String get runChecksFailed => 'Checks failed';

  @override
  String get runChecksChecking => 'Checking…';

  @override
  String get runChecksUnknown => 'Checks unknown';

  @override
  String get runChecksCheckAgain => 'Check again';

  @override
  String runChecksPassed(int count) {
    return '$count passed';
  }

  @override
  String runChecksCountFailed(int count) {
    return '$count failed';
  }

  @override
  String runChecksSkipped(int count) {
    return '$count skipped';
  }

  @override
  String get runChecksDetails => 'Details';

  @override
  String get runChecksHideDetails => 'Hide details';

  @override
  String get runChecksLoadingDetails => 'Loading check output…';

  @override
  String get runChecksDetailsFailed => 'Check details could not be loaded.';

  @override
  String get runChecksDetailsUnavailable =>
      'Check details are no longer available.';

  @override
  String get runChecksDetailsOffline => 'Check output loads when connected.';

  @override
  String get runChecksOffline => 'Offline. Check again when connected.';

  @override
  String runChecksCheckAgainFailed(String message) {
    return 'Check again failed: $message';
  }

  @override
  String get runChecksRefusedNoChecks =>
      'No checks are set up for this project.';

  @override
  String get runChecksRefusedRunChanged =>
      'This run is no longer the latest. The result was refreshed.';

  @override
  String get runChecksRefusedUnavailable =>
      'Checks are unavailable on this host.';

  @override
  String get runChecksRefusedRunning => 'A check round is already running.';

  @override
  String get runChecksCheckStatus => 'Check status';

  @override
  String get runChecksActionUnknown =>
      'Not sure whether the check started. Check the status before trying again.';

  @override
  String get runChecksReasonNodeOffline => 'The node was offline.';

  @override
  String get runChecksUnavailableOnHost => 'checks unavailable on this host';

  @override
  String get runChecksReasonRefused => 'The node refused the check.';

  @override
  String get runChecksReasonNotRun => 'The checks could not be run.';

  @override
  String get runChecksReasonNodeLost => 'The connection to the node was lost.';

  @override
  String get runChecksReasonGatewayRestarted =>
      'The Gateway restarted while checking.';

  @override
  String get runChecksReasonNoAnswer =>
      'No check result arrived before the deadline.';

  @override
  String get runChecksReasonSuperseded => 'Stopped because a new run started.';

  @override
  String get runChecksReasonStopped => 'Stopped with the session.';

  @override
  String get runChecksReasonWorkspaceChanged =>
      'Files in the workspace changed while checking.';

  @override
  String get runChecksReasonNotChecked => 'Checks have not run for this run.';

  @override
  String get runChecksReasonOther => 'The check result is unknown.';

  @override
  String get runChecksCheckPassed => 'Passed';

  @override
  String get runChecksCheckFailed => 'Failed';

  @override
  String get runChecksCheckTimedOut => 'Timed out';

  @override
  String get runChecksCheckError => 'Could not run';

  @override
  String get runChecksCheckFallback => 'Check';

  @override
  String runChecksExitCode(int code) {
    return 'exit $code';
  }

  @override
  String get runChecksOutputTruncated => 'Earlier output was cut off.';

  @override
  String get runChecksNoResults => 'No check results were recorded.';

  @override
  String runChecksDurationSeconds(String seconds) {
    return '$seconds s';
  }

  @override
  String runChecksDurationMinutes(int minutes, int seconds) {
    return '$minutes min $seconds s';
  }

  @override
  String runChecksDurationHours(int hours, int minutes) {
    return '$hours h $minutes min';
  }

  @override
  String cardHandoverTitle(String pot) {
    return '$pot proposes a handover';
  }

  @override
  String cardHandoverTo(String to) {
    return 'To $to';
  }

  @override
  String get cardHandoverApplied => 'Handover confirmed';

  @override
  String get cardHandoverRejected => 'Handover rejected';

  @override
  String get cardLoopTitle => 'Chain paused';

  @override
  String cardLoopBody(String pot, int wakes, int messages) {
    return '$pot started it. Since the last progress: $wakes wakes and $messages messages.';
  }

  @override
  String cardLoopLastProgress(String time) {
    return 'Last progress $time';
  }

  @override
  String get cardLoopResume => 'Resume';

  @override
  String get cardLoopStop => 'Stop the chain';

  @override
  String get cardLoopPause => 'Pause the pots involved';

  @override
  String get cardLoopStopConfirm =>
      'Stop this chain? Its waiting messages are dropped, and it can\'t be resumed.';

  @override
  String get cardLoopResumed => 'Resumed';

  @override
  String get cardLoopStopped => 'Chain stopped';

  @override
  String get cardLoopPotsPaused => 'The pots involved are paused';

  @override
  String get potActionMessage => 'Message';

  @override
  String get potActionPause => 'Pause';

  @override
  String get potActionResume => 'Resume';

  @override
  String get potActionHandOver => 'Hand over';

  @override
  String get potActionActivity => 'Activity';

  @override
  String potHostsGroups(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Hosts $count groups',
      one: 'Hosts 1 group',
    );
    return '$_temp0';
  }

  @override
  String get potPausedBannerTitle => 'Paused.';

  @override
  String get potPausedBannerText =>
      'It does not observe, suggest or start new work; its responsibilities and follow-ups stay.';

  @override
  String get potProfileNoResponsibilities => 'No responsibilities yet.';

  @override
  String get potProfileMayDo => 'What it may do';

  @override
  String get potProfileObserveNothing => 'Nothing yet';

  @override
  String get potProfileWorkPlaces => 'Where it opens work';

  @override
  String get potProfileNoPlaces => 'Nowhere yet';

  @override
  String potProfilePlace(String name, String access) {
    return '$name ($access)';
  }

  @override
  String potProfileMoneyMonth(String amount) {
    return '$amount a month';
  }

  @override
  String potProfileTokensDay(String count) {
    return '$count tokens a day';
  }

  @override
  String potProfileReviewDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Every $count days',
      one: 'Every day',
    );
    return '$_temp0';
  }

  @override
  String potProfileReviewHours(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Every $count hours',
      one: 'Every hour',
    );
    return '$_temp0';
  }

  @override
  String potProfileReviewMinutes(int count) {
    return 'Every $count minutes';
  }

  @override
  String get potProfileReviewWeekly => 'Every week';

  @override
  String get potListSeparator => ', ';

  @override
  String get potProfileActivity => 'Recent activity';

  @override
  String get potProfileSeeAll => 'See all';

  @override
  String get potProfileNoActivity => 'Nothing yet.';

  @override
  String get potProfileMemory => 'Memory';

  @override
  String get potProfileForget => 'Forget';

  @override
  String get potProfileNoMemory => 'No notes yet.';

  @override
  String potProfileMemoryNote(String name, String used, String budget) {
    return 'Notes $name keeps for itself; other pots never see them. $used of $budget characters used.';
  }

  @override
  String potProfileMemoryPrompt(String name) {
    return 'Only confirmed notes are given to $name at the start of each run; it finds the others by searching.';
  }

  @override
  String get potNoteOriginUser => 'Written in a run you started';

  @override
  String get potNoteOriginPot => 'Written in a pot run';

  @override
  String get potNoteOriginEvent => 'Written in an event run';

  @override
  String get potNoteOriginSelf => 'Written in a self-started run';

  @override
  String get potNoteOriginSystem => 'Written in a system run';

  @override
  String get potNoteOriginUnknown => 'Origin unknown';

  @override
  String get potNoteTooLong => 'A note is at most 2,000 characters.';

  @override
  String get potNoteTrustClean => 'Had not read outside content';

  @override
  String get potNoteTrustExternal => 'Had read outside content';

  @override
  String get potNoteConfirmed => 'Confirmed';

  @override
  String get potNotePromote => 'Promote';

  @override
  String get potNoteUnpromote => 'Unpromote';

  @override
  String get potNoteEdit => 'Edit';

  @override
  String get potNoteEditTitle => 'Edit note';

  @override
  String get potNotePromoteTitle => 'Promote this note?';

  @override
  String potNotePromoteExternal(String name) {
    return '$name wrote this note after it had read outside content. If you promote it, it is confirmed: $name gets it at the start of each run, and its context then counts as having read outside content.';
  }

  @override
  String get potNoteConflict =>
      'This note changed elsewhere and was read again. Try again.';

  @override
  String get activityToYou => 'You';

  @override
  String potPauseTitle(String name) {
    return 'Pause $name?';
  }

  @override
  String get potPauseWhile => 'While paused';

  @override
  String get potPauseNoDelivery => 'No new messages or events reach it';

  @override
  String get potPauseNoDeliveryDetail =>
      'Messages wait for you to resume it; events then arrive as one summary';

  @override
  String get potPauseWait => 'Its reviews and reminders wait';

  @override
  String get potPauseNoWork => 'It starts no work';

  @override
  String get potPauseGoesOn => 'Goes on';

  @override
  String get potPauseWorks => 'Works it already opened keep running';

  @override
  String get potPauseWorksDetail =>
      'Each follows its own controls; to stop one, stop it in that work';

  @override
  String get potPauseThreads => 'Its conversations stay readable';

  @override
  String get potPauseNothingMoves => 'Nothing is handed over';

  @override
  String get potPauseNothingMovesDetail =>
      'Its responsibilities, permissions and memory stay; to give them away, hand over or archive';

  @override
  String potSettingsTitle(String name) {
    return '$name\'s settings';
  }

  @override
  String get potSettingsSubtitle => 'Saved section by section';

  @override
  String get potSettingsSave => 'Save';

  @override
  String get potSettingsSaved => 'Saved';

  @override
  String potSettingsConflict(String name) {
    return '$name was changed elsewhere and is read again. Your edit is kept; save again to use it.';
  }

  @override
  String get potSettingsOther => 'Other';

  @override
  String get potSettingsPause => 'Pause…';

  @override
  String get potSettingsResume => 'Resume';

  @override
  String get potSettingsHandOver => 'Hand over…';

  @override
  String get potSettingsRetire => 'Archive or delete…';

  @override
  String get activityKindDm => 'Message';

  @override
  String get activityKindGroupMessage => 'Group';

  @override
  String get activityKindAssign => 'Handed over';

  @override
  String get activityKindWorkOpened => 'Opened work';

  @override
  String get activityKindWorkInstruction => 'Instruction';

  @override
  String get activityKindFileRead => 'Read';

  @override
  String get activityKindThinkingAdjust => 'Auto-adjusted';

  @override
  String get activityKindFallback => 'Fallback';

  @override
  String get activityKindAwaitingConfirm => 'Needs your OK';

  @override
  String get activityKindAwaitingApproval => 'Needs approval';

  @override
  String get activityKindApprovalAnswered => 'Approval answered';

  @override
  String get activityKindForwardedToUser => 'To you';

  @override
  String get activityKindBudgetRequest => 'Budget request';

  @override
  String get activityKindBudgetExhausted => 'Out of budget';

  @override
  String get activityKindLoopGuard => 'Chain paused';

  @override
  String get activityKindHandoverProposed => 'Proposed handover';

  @override
  String get activityKindReview => 'Review';

  @override
  String get activityKindReminderSet => 'Reminder';

  @override
  String get activityKindAutonomyChanged => 'Autonomy';

  @override
  String get activityKindRefused => 'Refused';

  @override
  String get activityKindEffectApproval => 'Action approval';

  @override
  String get activityKindTrustReset => 'Trust reset';

  @override
  String get activityKindContextExternal => 'Outside content';

  @override
  String get activityKindStatus => 'Status';

  @override
  String get activityKindUpdate => 'Update';

  @override
  String activitySayPircUpdated(String version, String from) {
    return 'pirc now runs $version, updated from $from';
  }

  @override
  String activitySayPircReturned(String version, String from) {
    return 'pirc now runs $version, gone back from $from';
  }

  @override
  String activitySayUpdateUndone(String version, String to) {
    return 'The update to $to was undone; pirc runs $version';
  }

  @override
  String activitySayCreated(String name) {
    return '$name was created';
  }

  @override
  String activitySayUpdated(String sections) {
    return 'You changed: $sections';
  }

  @override
  String activitySayPaused(String name) {
    return 'You paused $name';
  }

  @override
  String activitySayResumed(String name) {
    return 'You resumed $name';
  }

  @override
  String activitySayRestored(String name) {
    return 'You restored $name; it stays paused until resumed';
  }

  @override
  String activitySayArchived(String name) {
    return 'You archived $name';
  }

  @override
  String activitySayDeleted(String name) {
    return 'You deleted $name';
  }

  @override
  String get activitySaySectionProfile => 'Look and personality';

  @override
  String get activitySaySectionWork => 'Job';

  @override
  String get activitySaySectionPermissions => 'What it may do';

  @override
  String get activitySaySectionModels => 'Models';

  @override
  String get activitySaySectionAutonomy => 'Reviews';

  @override
  String get activitySaySectionTrust => 'Trust level';

  @override
  String activitySayModelRequested(String model, String title) {
    return 'Asks to use $model for “$title”';
  }

  @override
  String activitySayModelAllowed(String model, String title) {
    return 'You allowed $model once for “$title”';
  }

  @override
  String activitySayModelDenied(String model, String title) {
    return 'You denied $model for “$title”';
  }

  @override
  String activitySayDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count days',
      one: '1 day',
    );
    return '$_temp0';
  }

  @override
  String activitySayHours(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count hours',
      one: '1 hour',
    );
    return '$_temp0';
  }

  @override
  String activitySayMinutes(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count minutes',
      one: '1 minute',
    );
    return '$_temp0';
  }

  @override
  String activitySayWithReason(String text, String reason) {
    return '$text: $reason';
  }

  @override
  String activitySayReviewsEvery(String name, String interval) {
    return '$name set its reviews to every $interval';
  }

  @override
  String activitySayReviewsOff(String name) {
    return '$name turned its reviews off';
  }

  @override
  String activitySayThinkingSet(String name, String level) {
    return '$name set its thinking level to $level';
  }

  @override
  String activitySayReminderSet(String name, String time, String note) {
    return '$name set a reminder for $time: $note';
  }

  @override
  String activitySayReminderMissed(String note) {
    return 'Missed a reminder more than a day late: $note';
  }

  @override
  String activitySayModelFallback(String name, String from, String to) {
    return '$name moved from $from to $to';
  }

  @override
  String get activitySayReviewStarted => 'Started a review';

  @override
  String get activitySayBudgetPotMoney =>
      'Its money budget for this month is used up';

  @override
  String get activitySayBudgetPotTokens =>
      'Its token budget for today is used up';

  @override
  String get activitySayBudgetOwnerMoney =>
      'The account’s money budget for this month is used up';

  @override
  String get activitySayBudgetOwnerTokens =>
      'The account’s token budget for today is used up';

  @override
  String activitySayBudgetAskedMoney(String amount) {
    return 'Asked you for $amount more this month';
  }

  @override
  String activitySayBudgetAskedTokens(String count) {
    return 'Asked you for $count more tokens today';
  }

  @override
  String get activitySayBudgetDenied => 'You denied the budget request';

  @override
  String activitySayBudgetGrantedMoney(String amount) {
    return 'You approved $amount more this month';
  }

  @override
  String activitySayBudgetGrantedTokens(String count) {
    return 'You approved $count more tokens today';
  }

  @override
  String get activitySayBudgetGrantedNothing => 'You approved no increase';

  @override
  String activitySayRootSuspended(String why) {
    return 'Paused a message chain: $why';
  }

  @override
  String get activitySayRootCeiling => 'it stayed over the rate limits';

  @override
  String activitySayRootWakes(int count, int limit) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count wakes',
      one: '1 wake',
    );
    return '$_temp0 without progress (limit $limit)';
  }

  @override
  String activitySayRootMessages(int count, int limit) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count messages',
      one: '1 message',
    );
    return '$_temp0 without progress (limit $limit)';
  }

  @override
  String activitySayRootRepeat(int count, String action, String target) {
    return 'the same step repeated $count times without progress: $action $target';
  }

  @override
  String activitySayRootPair(String pots, int wakes, int messages) {
    return '$pots exchanged $wakes wakes and $messages messages without progress';
  }

  @override
  String get activitySayRootResumed => 'You resumed a paused message chain';

  @override
  String activitySayRootStopped(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count queued wakes',
      one: '1 queued wake',
    );
    return 'You stopped a message chain; $_temp0 will not run';
  }

  @override
  String activitySayToldUser(String preview) {
    return 'Told you: $preview';
  }

  @override
  String activitySayHandoverProposed(int count, String name) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count items',
      one: '1 item',
    );
    return 'Proposed handing $_temp0 to $name';
  }

  @override
  String activitySayHandoverProposedYou(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count items',
      one: '1 item',
    );
    return 'Proposed handing $_temp0 to you';
  }

  @override
  String activitySayHandedOver(int count, String name) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count items',
      one: '1 item',
    );
    return 'Handed $_temp0 over to $name';
  }

  @override
  String activitySayHandedOverYou(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count items',
      one: '1 item',
    );
    return 'Handed $_temp0 over to you';
  }

  @override
  String activitySayMessageToPot(String name, String preview) {
    return 'Message to $name: $preview';
  }

  @override
  String activitySayMessageInGroup(String group, String preview) {
    return 'In $group: $preview';
  }

  @override
  String activitySayMessageToUser(String preview) {
    return 'To you: $preview';
  }

  @override
  String get activitySayReplyNotPosted =>
      'Reply not posted: it is no longer a member of that group';

  @override
  String activitySayWorkOpened(String title, String model) {
    return 'Opened “$title” with $model';
  }

  @override
  String activitySayWorkInstruction(String title, String preview) {
    return 'To “$title”: $preview';
  }

  @override
  String activitySayEffectAsks(String op, String target, String kind) {
    return 'Asks before $op toward $target ($kind)';
  }

  @override
  String activitySayEffectInSession(String text, String session) {
    return '$text, in its work session $session';
  }

  @override
  String activitySayEffectBecause(String text, String reason) {
    return '$text. Its reason: $reason';
  }

  @override
  String activitySayEffectAllowedOnce(String op, String target) {
    return 'You allowed $op toward $target once';
  }

  @override
  String activitySayEffectAllowedFor(String op, String target, int minutes) {
    String _temp0 = intl.Intl.pluralLogic(
      minutes,
      locale: localeName,
      other: '$minutes minutes',
      one: '1 minute',
    );
    return 'You allowed $op toward $target for $_temp0';
  }

  @override
  String activitySayEffectDenied(String op, String target) {
    return 'You denied $op toward $target';
  }

  @override
  String activitySayAllowedByGrant(String op, String target) {
    return '$op toward $target: allowed by a time-limited grant';
  }

  @override
  String activitySayAllowedByApproval(String op, String target) {
    return '$op toward $target: allowed by your approval';
  }

  @override
  String get activitySayTrustReset =>
      'You reset trust: a fresh context, the conversation is not remembered';

  @override
  String activitySayOutside(String why) {
    return 'Read outside content: $why';
  }

  @override
  String get activitySayWakeUser => 'a message of yours';

  @override
  String get activitySayWakeGroup => 'a group message';

  @override
  String get activitySayWakeDm => 'a message from a pot';

  @override
  String get activitySayWakeApproval => 'an approval’s answer';

  @override
  String get activitySayWakeHandover => 'a handover';

  @override
  String get activitySayWakeReminder => 'a reminder';

  @override
  String get activitySayWakeReview => 'a review';

  @override
  String get activitySayWakeBudget => 'a budget answer';

  @override
  String get activitySayWakeEvent => 'an event';

  @override
  String activitySayOutsideWake(String source) {
    return 'woken by $source';
  }

  @override
  String activitySayOutsideTool(String tool) {
    return 'used $tool';
  }

  @override
  String activitySayOutsideUnanswered(String tool) {
    return '$tool ran without the permission check’s answer';
  }

  @override
  String activitySayOutsideWorkResult(String title) {
    return 'the result of the work “$title”';
  }

  @override
  String get activitySayOutsideConfirmedNote =>
      'a note you confirmed, written after reading outside content';

  @override
  String get activitySayOutsideNote =>
      'a note written after reading outside content';

  @override
  String get activitySayOutsideEvent => 'an observed event';

  @override
  String get activitySayOutsideLinkDropped =>
      'its Node’s link dropped during a run';

  @override
  String get activitySayOutsideRestart =>
      'the Gateway restarted while it may have been running';

  @override
  String get activitySayOutsideReconnect =>
      'it was running while its Node was not connected';

  @override
  String activitySayInstructionNotRun(String title, String why) {
    return 'Instruction to “$title” was not run: $why';
  }

  @override
  String activitySayToolRefused(String tool, String why) {
    return '$tool refused: $why';
  }

  @override
  String activitySayToolUnansweredWork(String tool) {
    return '$tool ran without the permission check’s answer; the work now counts as having read outside content';
  }

  @override
  String activitySayToolUnansweredPot(String tool) {
    return '$tool ran without the permission check’s answer; the pot now counts as having read outside content';
  }

  @override
  String activitySayOpenWorkRefused(String workspace, String why) {
    return 'Opening work in $workspace refused: $why';
  }

  @override
  String activitySayInstructionRefused(String title, String why) {
    return 'Instruction to “$title” refused: $why';
  }

  @override
  String activitySayMessageRefused(String why) {
    return 'Message refused: $why';
  }

  @override
  String activitySayMessageToPotRefused(String name, String why) {
    return 'Message to $name refused: $why';
  }

  @override
  String activitySayPotNotWoken(String name, String why) {
    return 'Did not wake $name: $why';
  }

  @override
  String activitySayMentionNotDelivered(String name, String why) {
    return 'Mention of $name not delivered: $why';
  }

  @override
  String activitySayMessageNotDelivered(String name, String why) {
    return 'Message to $name not delivered: $why';
  }

  @override
  String activitySayHandoverRefused(String why) {
    return 'Handover refused: $why';
  }

  @override
  String activitySayTakeWorkRefused(String workspace, String why) {
    return 'Could not take over work in $workspace: $why';
  }

  @override
  String activitySayActionRefused(String what, String why) {
    return 'Could not $what: $why';
  }

  @override
  String activitySayToolUseRefused(String tool, String why) {
    return 'Could not use $tool: $why';
  }

  @override
  String activitySayEventReadRefused(String why) {
    return 'Could not read an observed event: $why';
  }

  @override
  String activitySayEventNoteRefused(String why) {
    return 'Could not note an observation: $why';
  }

  @override
  String activitySayBudgetRequestRefused(String why) {
    return 'Budget request refused: $why';
  }

  @override
  String get activitySayWhatReviewInterval => 'set its review interval';

  @override
  String get activitySayWhatReminder => 'set a reminder';

  @override
  String get activitySayWhatThinking => 'set its thinking level';

  @override
  String get activitySayWhatNote => 'write a note';

  @override
  String get activitySayWhatSchedule => 'propose a schedule';

  @override
  String get activitySayWhatScheduleChange => 'propose a schedule change';

  @override
  String get activitySayWhatEventCreate => 'propose a new calendar event';

  @override
  String get activitySayWhatEventUpdate => 'propose a calendar change';

  @override
  String get activitySayWhatEventDelete => 'propose a calendar deletion';

  @override
  String get activitySayWhySenderPaused => 'the sender is paused';

  @override
  String get activitySayWhySenderArchived => 'the sender is archived';

  @override
  String get activitySayWhyReceiverArchived => 'the receiver is archived';

  @override
  String get activitySayWhySenderRules =>
      'the sender’s message rules do not allow it';

  @override
  String get activitySayWhyReceiverRules =>
      'the receiver’s message rules do not allow it';

  @override
  String get activitySayWhyReceiverLeft =>
      'the receiver is no longer in the group';

  @override
  String get activitySayWhyClaimed => 'it was claimed already';

  @override
  String get activitySayWhyRefused => 'it was refused already';

  @override
  String get activitySayWhyNoRevision => 'it carries no revision of the pot';

  @override
  String get activitySayWhyNoSender =>
      'it carries no record of the pot that sent it';

  @override
  String get activitySayWhyWorkMoved => 'the work is no longer that pot’s';

  @override
  String get activitySayWhyPotGone => 'the pot is gone';

  @override
  String get activitySayWhySettingsChanged =>
      'the pot’s settings changed after it was admitted';

  @override
  String get activitySayWhyModelNotDirect =>
      'its model is no longer one the pot starts directly';

  @override
  String get potProfileArchived => 'Archived';

  @override
  String get handoverKindResponsibility => 'Duty';

  @override
  String get handoverKindReminder => 'Follow-up';

  @override
  String get handoverKindWork => 'Work';

  @override
  String get handoverKindGroupHost => 'Host';

  @override
  String get handoverToLabel => 'To';

  @override
  String get handoverMeAvatar => 'Me';

  @override
  String get handoverNoOne => 'No one';

  @override
  String get handoverFitOk => 'Enough permissions';

  @override
  String get handoverFitOkYou =>
      'You manage it yourself, as when you take work over';

  @override
  String handoverNeedsReach(String reach, String name) {
    return 'Needs: “$reach”, as $name has';
  }

  @override
  String handoverWillDo(String text) {
    return 'Will do: $text';
  }

  @override
  String get handoverNeedsNothing => 'Needs: nothing more';

  @override
  String get handoverReminderDoes => 'Will do: remind at the time that was set';

  @override
  String get handoverNeedsWork => 'Needs: may open work where this work runs';

  @override
  String handoverWorkDoes(String name) {
    return 'Will do: coordinate this work; its record still says From $name';
  }

  @override
  String get handoverNeedsMember => 'Needs: to be in the group';

  @override
  String get handoverHostDoes =>
      'Will do: answer messages without an @ and decide who takes them';

  @override
  String handoverGroupPots(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count people',
      one: '1 person',
    );
    return '$_temp0';
  }

  @override
  String handoverAdjust(String name) {
    return 'Adjust $name\'s permissions…';
  }

  @override
  String get handoverCheckLabel => 'Hand over this item';

  @override
  String get handoverTitle => 'Hand over';

  @override
  String handoverRoute(String from, String to) {
    return '$from → $to';
  }

  @override
  String get handoverWho => 'To whom';

  @override
  String get handoverItems => 'What to hand over';

  @override
  String handoverNote(String name) {
    return 'After the handover $name no longer does these; you can hand them back later. Both conversations and the activity record it. A pot\'s own proposal also needs your OK.';
  }

  @override
  String handoverProposedTitle(String name) {
    return '$name proposes a handover.';
  }

  @override
  String handoverProposedText(String items, String to) {
    return 'It wants to give $items to $to; nothing changes until you confirm.';
  }

  @override
  String handoverQuoted(String text) {
    return '“$text”';
  }

  @override
  String get handoverNext => 'Next';

  @override
  String handoverConfirm(int count, String name) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count items',
      one: '1 item',
    );
    return 'Hand over $_temp0 to $name';
  }

  @override
  String get handoverReject => 'Reject';

  @override
  String handoverNothingFits(String name) {
    return 'None of these can go to $name; reject it or choose again.';
  }

  @override
  String get handoverApplied => 'Handed over.';

  @override
  String get handoverRejected => 'Rejected; nothing was handed over.';

  @override
  String handoverTokensLeft(String tokens) {
    return '$tokens tokens left today';
  }

  @override
  String get handoverYouSub => 'Works come to you; other items stop';

  @override
  String handoverEmpty(String name) {
    return '$name holds nothing to hand over.';
  }

  @override
  String retireTitle(String name) {
    return 'Remove $name';
  }

  @override
  String get retireSubtitle => 'First choose who takes what';

  @override
  String get retireArchive => 'Archive';

  @override
  String get retireDelete => 'Delete';

  @override
  String get retireArchiveNote =>
      'Archive: it stops and keeps its personality and memory; you can restore it later.';

  @override
  String get retireDeleteNote =>
      'Delete: its personality, memory and settings are removed; this can\'t be undone.';

  @override
  String retireItems(int count) {
    return 'Can hand over · $count';
  }

  @override
  String get retireItemsNote =>
      'Tap an item for details. A handover moves items, not permissions.';

  @override
  String get retireGiveAll => 'Give everything to…';

  @override
  String get retireResponsibilityStays => 'stays with the archived pot';

  @override
  String get retireResponsibilityRemoved => 'is removed';

  @override
  String get retireReminderCancelled => 'is cancelled';

  @override
  String get retireWorkGoesOn => 'goes on without a pot; you take it over';

  @override
  String get retireGroupNoHost => 'the group has no host';

  @override
  String get retireNeedsHost => 'Choose a new host for the group first';

  @override
  String get fitUserNoResponsibilities =>
      'The user does not hold a pot\'s responsibilities';

  @override
  String get fitReminderEnds => 'The reminder ends';

  @override
  String get fitGroupNeedsPot => 'A group is hosted by a pot';

  @override
  String fitMayDoLess(String name) {
    return '$name may do less';
  }

  @override
  String fitMayNotWork(String name) {
    return '$name may not work there';
  }

  @override
  String fitNotInGroup(String name) {
    return '$name is not in the group';
  }

  @override
  String fitHadRecently(String name) {
    return '$name had this recently; only the user can hand it back';
  }

  @override
  String get fitChanged => 'It changed or is gone';

  @override
  String retireDropsWaiting(String count) {
    return '$count waiting messages and events are dropped';
  }

  @override
  String retireTakesNoWakes(String name) {
    return '$name takes no wakes and does nothing until restored';
  }

  @override
  String get retireDeletesAll =>
      'Its session, memory, personality and settings are deleted';

  @override
  String get retireKeepsActivity =>
      'Its activity and its messages in threads, with its name and look, until your retention removes them';

  @override
  String get retireKeepsSettings =>
      'Its personality, settings and memory; restoring does not take handed-over items back';

  @override
  String get retireBlocked =>
      'These can\'t be handed over yet. Pick another receiver, or end them:';

  @override
  String retireBlockedItem(String item, String reason) {
    return '$item: $reason';
  }

  @override
  String get retireStops => 'Will stop';

  @override
  String get retireKept => 'Kept';

  @override
  String get consentsEnd => 'Permissions that end';

  @override
  String get consentsEndNote =>
      'They are not passed on: whoever takes over asks you again.';

  @override
  String get consentStartWork => 'Start work';

  @override
  String consentLine(String pot, String what, String target) {
    return '$pot: $what · $target';
  }

  @override
  String retireArchiveButton(String name) {
    return 'Hand over and archive $name';
  }

  @override
  String retireDeleteButton(String name) {
    return 'Hand over and delete $name';
  }

  @override
  String retirePickTitle(String item) {
    return 'Who takes $item?';
  }

  @override
  String get retirePickSub =>
      'The receiver uses only its own permissions; when they aren\'t enough the item narrows. No permission is added.';

  @override
  String get retirePickAllTitle => 'Give everything to whom?';

  @override
  String get retirePickAllSub =>
      'Every item goes to the same one; you can still change each item after.';

  @override
  String get retirePickAllFits => 'Every item fits';

  @override
  String retirePickAllMisfits(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count items don\'t fully fit',
      one: '1 item doesn\'t fully fit',
    );
    return '$_temp0';
  }

  @override
  String retireDeleteTitle(String name) {
    return 'Delete $name?';
  }

  @override
  String retireDeleteBody(String name) {
    return 'Its personality, memory and settings are removed for good; its conversations stay, read-only. Type $name to confirm.';
  }

  @override
  String get retireDeleteField => 'Pot name';

  @override
  String groupNewCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count pots selected',
      one: '1 pot selected',
      zero: 'No pots selected',
    );
    return '$_temp0';
  }

  @override
  String get groupAvatarFaces => 'Members\' faces';

  @override
  String get groupAvatarNote =>
      'Members\' faces by default; you can also pick a colour or upload a picture';

  @override
  String get groupName => 'Name';

  @override
  String get groupNameHint => 'Group name';

  @override
  String get groupMembers => 'Members';

  @override
  String get groupHost => 'Host';

  @override
  String get groupHostNote =>
      'Without an @, the host answers and decides who to hand things to. The host gets no other member\'s permissions.';

  @override
  String get groupHostPickFirst =>
      'Tick the members first, then choose the host.';

  @override
  String get groupCreate => 'Create';

  @override
  String get groupNameMissing => 'Give the group a name';

  @override
  String get groupMemberRule => 'A group has 2 to 16 pots';

  @override
  String get groupHostMissing => 'Choose a host among the members';

  @override
  String get groupHostTag => 'Host';

  @override
  String groupMemberHost(String name) {
    return '$name (host)';
  }

  @override
  String groupComposerHint(String host) {
    return 'Without @, $host answers…';
  }

  @override
  String get groupComposerHintNoHost => 'Message the group…';

  @override
  String groupComposerTo(String names) {
    return 'To $names…';
  }

  @override
  String get groupTargetTo => 'To';

  @override
  String groupTargetRemove(String name) {
    return 'Don\'t send to $name';
  }

  @override
  String get groupMention => '@ a member';

  @override
  String get groupMentionLabel => 'Choose who to @';

  @override
  String get groupMentionHeader =>
      'Who is it for? Each uses only its own permissions and budget';

  @override
  String get groupMentionAll => 'Everyone';

  @override
  String get groupMentionAllWarning =>
      'Every member will be woken and reply, each on its own budget';

  @override
  String get groupInfo => 'Group info';

  @override
  String get groupEditLook => 'Change name and avatar';

  @override
  String groupMembersCount(int count) {
    return 'Members · $count';
  }

  @override
  String get groupYouDetail => 'Creator · can change the members and the host';

  @override
  String get groupEditMembers => 'Add or remove members';

  @override
  String get groupPermissionsNote =>
      'Permissions don\'t merge in a group. When the host hands something to another member, that member uses only its own permissions.';

  @override
  String get groupNoHost => 'No host';

  @override
  String get groupHostStays =>
      'The host stays a member; choose another host first';

  @override
  String get groupDelete => 'Delete group…';

  @override
  String get groupDeleteNote =>
      'Deleting the group deletes neither its members nor the works they opened.';

  @override
  String groupDeleteTitle(String name) {
    return 'Delete $name?';
  }

  @override
  String get groupDeleteBody =>
      'Its messages are deleted for good. The member pots and their works stay.';

  @override
  String get createUnansweredAgain =>
      'No answer came back. Press Create again; nothing is made twice.';

  @override
  String get createUnansweredLook =>
      'No answer came back. Look in the list before you press Create again.';

  @override
  String get groupConflict =>
      'The group changed on another device. Your edit is kept; check it and save again.';

  @override
  String groupChangedName(String name) {
    return 'Name is now $name';
  }

  @override
  String get groupChangedAvatar => 'The avatar changed';

  @override
  String groupChangedMembers(String names) {
    return 'Members are now $names';
  }

  @override
  String groupChangedHost(String name) {
    return 'Host is now $name';
  }

  @override
  String get groupGone => 'This group was deleted.';

  @override
  String get settingsPots => 'Pots';

  @override
  String settingsPotsCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count pots',
      one: '1 pot',
    );
    return '$_temp0';
  }

  @override
  String settingsPotsMonth(String used, String cap) {
    return 'this month $used / $cap';
  }

  @override
  String settingsPotsMonthNoCap(String used) {
    return 'this month $used';
  }

  @override
  String get potsPageSubtitle => 'Tap one to open its settings';

  @override
  String get potsTotals => 'All pots together';

  @override
  String get potsTotalMonth => 'This month';

  @override
  String get potsTotalToday => 'Tokens today';

  @override
  String potsTotalNoCap(String used) {
    return '$used · no limit';
  }

  @override
  String get potsCaps => 'Total limits';

  @override
  String potsCapsBoth(String money, String tokens) {
    return '$money/month · $tokens/day';
  }

  @override
  String potsCapsMoney(String money) {
    return '$money/month';
  }

  @override
  String potsCapsTokens(String tokens) {
    return '$tokens tokens/day';
  }

  @override
  String get potsNoLimit => 'No limit';

  @override
  String get potsCapsMonth => 'A month';

  @override
  String get potsCapsDay => 'A day';

  @override
  String get potsCapsUsd => 'USD';

  @override
  String get potsCapsTokensUnit => 'tokens';

  @override
  String get potsCapsSheetNote =>
      '0 means no total limit. Subscription use counts toward money only when \"Show API-equivalent price\" is on.';

  @override
  String get potsCapsMoneyInvalid =>
      'Enter an amount of 0 or more, such as 50 or 12.5.';

  @override
  String get potsCapsTokensInvalid =>
      'Enter a whole number of tokens, 0 or more.';

  @override
  String get potsExhausted => 'When used up';

  @override
  String get potsExhaustedAsk => 'Stop and tell you';

  @override
  String get potsExhaustedAskDetail =>
      'A pot\'s next model request is refused, and you are told.';

  @override
  String get potsExhaustedPause => 'Pause all pots';

  @override
  String get potsExhaustedPauseDetail =>
      'Messages and events wait until the limit starts over.';

  @override
  String get potsRetention => 'Activity kept';

  @override
  String potsRetentionDays(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days days',
      one: '1 day',
    );
    return '$_temp0';
  }

  @override
  String get potsRetentionUnit => 'days';

  @override
  String get potsRetentionNote =>
      '1 to 3650 days. Older activity, and the names of deleted pots, are removed.';

  @override
  String get potsRetentionInvalid => 'Enter a number of days from 1 to 3650.';

  @override
  String get potsApiEquivalent => 'Show API-equivalent price';

  @override
  String get potsApiEquivalentDetail =>
      'Subscription use counts toward money limits at API prices, marked as an estimate.';

  @override
  String get potsCapsNote =>
      'Each pot also has its own limits; whichever is reached first applies.';

  @override
  String get potsCapsNoteNone =>
      'A pot\'s own limits apply too; whichever is reached first applies. A pot with no limit of its own is stopped only by these total limits.';

  @override
  String get potsSettingsConflict =>
      'The settings changed on another device and are read again. Your edit is kept; save again to use it.';

  @override
  String get potsNone => 'No pots yet.';

  @override
  String get potsReaderGroup => 'Reading web pages';

  @override
  String get potsReaderModel => 'Reader model';

  @override
  String potsReaderModelDefault(String model) {
    return 'Default ($model)';
  }

  @override
  String get potsReaderModelNone => 'No model available';

  @override
  String get potsReaderModelFailed => 'Could not be read';

  @override
  String get potsReaderModelNote =>
      'Pots read web pages through a short digest that this model writes, not through the page itself. One model is used for all pots.';

  @override
  String get potsReaderModelUseDefault => 'Use default';

  @override
  String get potsReaderModelUseDefaultDetail =>
      'The lowest-priced model that is set up.';

  @override
  String get potsReaderModelConflict =>
      'The reader model was changed on another device. This is the current one.';

  @override
  String potsThinkingAuto(String level) {
    return '$level (auto)';
  }

  @override
  String get potsArchived => 'Archived';

  @override
  String potsArchivedOn(String date) {
    return 'Archived $date';
  }

  @override
  String get potsRestore => 'Restore…';

  @override
  String potsRestoreTitle(String name) {
    return 'Restore $name?';
  }

  @override
  String potsRestoreBody(String name) {
    return '$name comes back paused, with its settings and conversation. Resume it from its profile.';
  }

  @override
  String get potsRestoreConfirm => 'Restore';

  @override
  String potsRestoreConflict(String name) {
    return '$name changed elsewhere and was read again. Try again.';
  }

  @override
  String get meEdit => 'Edit';

  @override
  String get meOverview => 'Overview';

  @override
  String get meStatTotal => 'Tokens in total';

  @override
  String get meStatTopDay => 'Most tokens in a day';

  @override
  String get meStatSpent => 'Spent this month';

  @override
  String get meStatRequests => 'Requests this month';

  @override
  String get meStatLongestStreak => 'Longest streak';

  @override
  String get meStatStreak => 'Current streak';

  @override
  String meDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count days',
      one: '1 day',
    );
    return '$_temp0';
  }

  @override
  String get meStatsNote =>
      'Includes you and all pots; costs follow each provider\'s prices.';

  @override
  String meEstimate(String amount) {
    return 'Subscription use this month at API prices: about $amount. This is an estimate, not money spent.';
  }

  @override
  String get meActivity => 'Token activity';

  @override
  String get meDaily => 'Each day';

  @override
  String get meWeekly => 'Each week';

  @override
  String get meCumulative => 'Running total';

  @override
  String get meTabDay => 'Day';

  @override
  String get meTabWeek => 'Week';

  @override
  String get meTabTotal => 'Total';

  @override
  String get meLess => 'Less';

  @override
  String get meMore => 'More';

  @override
  String meHeatmapLabel(int weeks) {
    return 'Tokens per day, last $weeks weeks';
  }

  @override
  String get meWeeksLabel => 'Tokens per week, last 12 weeks';

  @override
  String get meTotalLabel => 'Running total of tokens';

  @override
  String get meTwelveWeeksAgo => '12 weeks ago';

  @override
  String meThisWeek(String value) {
    return 'This week $value';
  }

  @override
  String meNow(String value) {
    return 'Now $value';
  }

  @override
  String meDayTip(String date, String tokens) {
    return '$date · $tokens tokens';
  }

  @override
  String meDayTipNone(String date) {
    return '$date · no use';
  }

  @override
  String get meByWho => 'Who used how much this month';

  @override
  String meNoPriceKnown(String models) {
    return 'No price known for $models. Those requests are not in the money totals.';
  }

  @override
  String get meEstimatedCounts =>
      'Some providers report no usage; their counts are estimates.';

  @override
  String get meByModel => 'Models used this month';

  @override
  String meYou(String name) {
    return '$name (you)';
  }

  @override
  String get meDeletedPot => 'Deleted pot';

  @override
  String get meNothingThisMonth => 'Nothing used this month yet.';

  @override
  String get meOnlyYou => 'Only you can see this.';

  @override
  String meDrawerMonth(String amount) {
    return 'This month $amount';
  }

  @override
  String meDrawerStreak(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count-day streak',
      one: '1-day streak',
    );
    return '$_temp0';
  }

  @override
  String get meOpen => 'You and usage';

  @override
  String get meEditTitle => 'Edit profile';

  @override
  String get meName => 'Name';

  @override
  String get meNameHint => 'Your name';

  @override
  String get meNameNote =>
      'Pots call you by this name; groups and Activity show it too.';

  @override
  String get meNameInvalid => 'A name is 1 to 60 characters.';

  @override
  String get meConflict =>
      'Your profile changed on another device and is read again. Your edit is kept; save again to use it.';

  @override
  String get activitySubtitle => 'What pots are doing';

  @override
  String get activityFilterKind => 'Filter by type';

  @override
  String get activityFilterPots => 'Filter by pot';

  @override
  String get activityAllKinds => 'All types';

  @override
  String activitySeePov(String name) {
    return 'See $name\'s point of view';
  }

  @override
  String get activitySeePovDetail =>
      'Browse its record through the chat list it sees · read only';

  @override
  String get activityFootnote =>
      'Messages between pots, instructions sent to work and files read are all recorded here; there is no channel you can\'t see.';

  @override
  String get activityEmptyFilter => 'Nothing matches this filter.';

  @override
  String get activityNoticed => 'Noticed';

  @override
  String get activityMarkRead => 'Mark read';

  @override
  String get activityNoticeOpen => 'New';

  @override
  String get activityNoticeSeen => 'Seen';

  @override
  String activityNoteBy(String pot, String note) {
    return '$pot: $note';
  }

  @override
  String get activityNotesAll => 'Show full note';

  @override
  String get activityNotesLess => 'Show less';

  @override
  String activityNoticedMerged(int count) {
    return '$count pots';
  }

  @override
  String get activityConditionRunFinished => 'A work finished its run';

  @override
  String get activityConditionWaitingInput => 'A work is waiting for you';

  @override
  String get activityConditionStartingSoon => 'Starting soon';

  @override
  String get activityConditionRunFailed => 'A work\'s run failed';

  @override
  String get activityConditionTaskCompleted => 'An agent task finished';

  @override
  String get activityConditionTaskMissed => 'An agent task was missed';

  @override
  String get activityConditionTaskFailed => 'An agent task failed';

  @override
  String povTitle(String name) {
    return '$name\'s point of view';
  }

  @override
  String get povSubtitle => 'Read only · the chat list it sees';

  @override
  String povNote(String name) {
    return 'This is what $name sees, including the messages it sends into work. You can\'t send messages as it here.';
  }

  @override
  String povThreadNote(String name) {
    return 'As $name · on the right is what it sent';
  }

  @override
  String get povWorks => 'Works I coordinate';

  @override
  String get povSent => 'Messages it sent';

  @override
  String get povShowOlder => 'Show older';

  @override
  String get povNoThreads => 'It is in no conversation yet.';

  @override
  String get povYou => 'You (user)';

  @override
  String get povAuthorMe => 'Me';

  @override
  String povMe(String name) {
    return 'Me ($name)';
  }

  @override
  String get povWorkLabel => 'Work';

  @override
  String povReadOnly(String name) {
    return 'Read only: $name\'s record';
  }

  @override
  String get povGoToWork => 'Go to work';

  @override
  String get povBackToActivity => 'Back to activity';

  @override
  String get povDmSubtitle =>
      'Message · you can see every message between pots';

  @override
  String get povDirectSubtitle => 'Its conversation with you';

  @override
  String get povNoInstructions =>
      'It has sent no instructions into this work yet.';

  @override
  String get povDelivered => 'Delivered';

  @override
  String get povRefused => 'Refused';

  @override
  String get povUncertain => 'Not confirmed';

  @override
  String get pairScan => 'Scan QR code';

  @override
  String get pairScanFailed =>
      'The scanner could not be opened. Try again, or type it in instead.';

  @override
  String get pairScanDownloading =>
      'The scanner is still being installed. Try again in a moment.';

  @override
  String get pairScanUnsupported =>
      'This device cannot scan QR codes. Type it in instead.';

  @override
  String get pairNotACodeV2 => 'This QR code is not a Gateway address.';

  @override
  String get pairUnreadable =>
      'This device can no longer read its saved sign-in. Pair again; your settings are kept.';

  @override
  String get pairExpired => 'Pairing expired; your settings are kept.';

  @override
  String get pairV2Body =>
      'Give the Gateway address, typed or from a QR code. You approve this device in a browser that is signed in to the Gateway.';

  @override
  String get pairV2AddressLabel => 'Gateway address';

  @override
  String get pairV2DefaultName => 'Android phone';

  @override
  String get pairV2DefaultNameMac => 'Mac';

  @override
  String get pairV2Start => 'Continue';

  @override
  String get pairV2Creating => 'Asking the Gateway…';

  @override
  String get pairV2NotAnAddress =>
      'This is not a Gateway address, such as https://pirc.example.';

  @override
  String get pairV2BadName => 'Give a device name of 1 to 100 characters.';

  @override
  String pairV2Device(String name) {
    return 'This device: $name';
  }

  @override
  String get pairV2OpenInBrowser => 'Open in a browser to approve';

  @override
  String get pairV2OpenBrowser => 'Open the browser';

  @override
  String get pairV2BrowserFailed =>
      'The browser could not be opened. Open this address yourself:';

  @override
  String pairV2Expires(String time) {
    return 'The request ends at $time.';
  }

  @override
  String get pairV2Waiting => 'Waiting for the approval in the browser…';

  @override
  String get pairV2Approved =>
      'Approved. Type the 6-digit code that the browser shows.';

  @override
  String get pairV2CodeLabel => '6-digit code';

  @override
  String get pairV2Claim => 'Pair';

  @override
  String get pairV2Claiming => 'Checking…';

  @override
  String pairV2WrongCode(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Wrong code. $count tries left.',
      one: 'Wrong code. 1 try left.',
    );
    return '$_temp0';
  }

  @override
  String get pairV2TooManyCodes =>
      'Too many wrong codes ended this request. Start again to make a new one.';

  @override
  String get pairV2Denied =>
      'The request was denied in the browser. Start again to make a new one.';

  @override
  String get pairV2Expired =>
      'The request expired. Start again to make a new one.';

  @override
  String get pairV2TooManyRequests =>
      'Too many pairing requests are open on the Gateway. Try again in a few minutes.';

  @override
  String get pairV2TooManyPhones =>
      'This account already has 10 paired devices. Remove one in a browser, then send the code again.';

  @override
  String get pairV2NotSaved =>
      'This device could not save the pairing, so it was not kept. Start again. If it keeps failing, restart the device.';

  @override
  String get pairV2Failed => 'Pairing failed. Start again.';

  @override
  String get pairV2StartAgain => 'Start again';

  @override
  String get pairV2Paired => 'Paired. Connecting…';

  @override
  String pairApprovalTitle(String device) {
    return 'Pair $device?';
  }

  @override
  String pairApprovalPlatform(String platform) {
    return 'Platform: $platform';
  }

  @override
  String get pairApprovalNote =>
      'Approve only a request you just started yourself. Once paired, the device can do everything you can on this Gateway.';

  @override
  String get pairApprovalCodeTitle => 'Type this code in the app';

  @override
  String pairApprovalCodeNote(String time) {
    return 'The code works until $time. Do not share it.';
  }

  @override
  String get pairApprovalDenied => 'Denied. The device was not paired.';

  @override
  String get pairApprovalDecided => 'This request was already decided.';

  @override
  String get pairApprovalExpired =>
      'This request expired. Start again in the app.';

  @override
  String get pairApprovalNameNote => 'The asking device chose this name';

  @override
  String get pairApprovalAskedNow => 'Asked just now';

  @override
  String pairApprovalAskedMinutes(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Asked $count minutes ago',
      one: 'Asked 1 minute ago',
    );
    return '$_temp0';
  }

  @override
  String pairApprovalAskedAt(String time) {
    return 'At $time';
  }

  @override
  String pairApprovalSource(String address) {
    return 'From $address';
  }

  @override
  String get pairApprovalSourceUnknown => 'Source address unknown';

  @override
  String get pairApprovalSourceUnknownNote =>
      'The Gateway was not told where this request came from.';

  @override
  String get pairApprovalReplaced =>
      'A newer request took this one\'s place. Start again in the app.';

  @override
  String get pairV2Replaced =>
      'A newer pairing request took this one\'s place on the Gateway. Start again to make a new one.';

  @override
  String pairingEndsWarning(String date) {
    return 'Pairing ends on $date. Open pirc on this phone before then, or pair again.';
  }

  @override
  String pairingEndsWarningMac(String date) {
    return 'Pairing ends on $date. Open pirc on this Mac before then, or pair again.';
  }

  @override
  String get filePickerFailed => 'The file picker could not open.';

  @override
  String get fileDeleted => 'File deleted';

  @override
  String filesTooLarge(String names) {
    return 'Not added, too large: $names.';
  }

  @override
  String filesNoSpace(String names) {
    return 'Not added, this device has no room for it: $names.';
  }

  @override
  String saveNamed(String name) {
    return 'Save $name';
  }

  @override
  String saveCancel(String name) {
    return 'Cancel saving $name';
  }

  @override
  String get saveToDownloads => 'Save to Downloads';

  @override
  String get saveToPlace => 'Save to…';

  @override
  String saveDone(String name) {
    return 'Saved as $name';
  }

  @override
  String saveFailed(String name, String reason) {
    return 'Could not save $name: $reason';
  }

  @override
  String saveFailedHere(String name) {
    return 'Could not save $name. This device may have no room for it.';
  }

  @override
  String filesUnreadable(String names) {
    return 'Not added, could not be read: $names.';
  }

  @override
  String filesTooMany(String names) {
    return 'Not added, too many at once (16 files at most): $names.';
  }

  @override
  String get pictureNotRead => 'This picture could not be read.';

  @override
  String get shareFailed => 'This could not be shared.';

  @override
  String get messageMediaTap => 'Tap to load the media';

  @override
  String messageMediaFrom(String host) {
    return 'From $host';
  }

  @override
  String get messageMediaFailed => 'The media could not be loaded.';

  @override
  String get messageMediaUnsupported => 'This media cannot be played here.';

  @override
  String get trustExternalLabel => 'Has read outside content';

  @override
  String trustExternalSince(String time) {
    return 'Has read outside content since $time';
  }

  @override
  String get trustExternalNote =>
      'This came from a context that has read outside content.';

  @override
  String get trustCleanLabel => 'Has not read outside content';

  @override
  String get activityOriginUser => 'You asked';

  @override
  String get activityOriginPot => 'From a pot';

  @override
  String get activityOriginEvent => 'From an event';

  @override
  String get activityOriginSelf => 'Its own reminder or review';

  @override
  String get activityOriginSystem => 'From pirc';

  @override
  String get activityTrustExternal => 'Had read outside content';

  @override
  String get potGroupTrust => 'When it has read outside content';

  @override
  String get potTrustStrict => 'Strict';

  @override
  String get potTrustStrictDetail =>
      'Asks you before changes it can undo, and before anything it cannot undo or that leaves pirc';

  @override
  String get potTrustStandard => 'Standard (default)';

  @override
  String get potTrustStandardDetail =>
      'Makes changes it can undo within its permissions; asks you before anything it cannot undo or that leaves pirc';

  @override
  String get potTrustTrusted => 'Trusted';

  @override
  String get potTrustTrustedDetail =>
      'Asks you only before it reads a web page itself; its permissions still apply';

  @override
  String potTrustNote(String name) {
    return 'A pot that reads the web or hears from other pots has read outside content most of the time. This is normal. With any choice, $name asks before it reads a web page itself, and its permissions still apply.';
  }

  @override
  String get potGroupOutbound => 'Addresses it may read';

  @override
  String potOutboundNote(String name) {
    return 'After it has read outside content, $name reads web addresses that start with one of these without asking. Empty by default.';
  }

  @override
  String get potOutboundAdd => 'Add an address';

  @override
  String get potOutboundHint => 'https://docs.example.com/';

  @override
  String get potOutboundInvalid =>
      'Use an https:// address with a host and no spaces, # part or user name.';

  @override
  String potOutboundTooMany(int max) {
    return 'At most $max addresses';
  }

  @override
  String potOutboundRemove(String address) {
    return 'Remove $address';
  }

  @override
  String get potOutboundEmpty => 'No addresses';

  @override
  String get potGroupBrowser => 'Browser sign-ins';

  @override
  String get potBrowserKeep => 'Keep browser logins';

  @override
  String get potBrowserKeepDetail => 'Stay signed in between runs';

  @override
  String potBrowserNote(String name) {
    return 'Unless this is on, $name\'s browser starts signed out each time: what it signed in to is forgotten when the browser closes. When it is on, the logins stay in one profile for this pot until you turn this off or delete the pot.';
  }

  @override
  String get potSettingsResetTrust => 'Reset trust…';

  @override
  String potResetTrustTitle(String name) {
    return 'Reset $name\'s trust?';
  }

  @override
  String potResetTrustBody(String name) {
    return '$name starts a fresh conversation and will not remember this one: nothing from before stays in its context, and no summary is kept. You can still read the conversation. Its notes and reminders keep their own trust level.';
  }

  @override
  String get potResetTrustConfirm => 'Reset trust';

  @override
  String potResetTrustFailed(String reason) {
    return 'Could not reset trust: $reason';
  }

  @override
  String effectSheetTitle(String pot) {
    return '$pot asks before an action';
  }

  @override
  String get effectRowAction => 'Action';

  @override
  String get effectRowTarget => 'Target';

  @override
  String get effectRowKind => 'Kind';

  @override
  String get effectRowFrom => 'From';

  @override
  String get effectRowArgs => 'Arguments';

  @override
  String get effectClassRead => 'Reads something';

  @override
  String get effectClassInternal => 'Changes its own notes or settings';

  @override
  String get effectClassReversible => 'A change that can be undone';

  @override
  String get effectClassIrreversible => 'Cannot be undone, or leaves pirc';

  @override
  String get effectClassRawPage => 'Reads a web page itself';

  @override
  String get effectFromPot => 'Its own conversation';

  @override
  String effectFromWork(String title) {
    return 'Work: $title';
  }

  @override
  String get effectFromWorkSession => 'A work session it opened';

  @override
  String get effectBrowserProfileKept =>
      'Uses the pot\'s kept browser profile and any sites logged in there.';

  @override
  String get effectBrowserProfileTemporary =>
      'Uses a temporary browser profile with no logins, deleted afterwards.';

  @override
  String get effectUserAsked =>
      'You asked for this in this message. What the pot has read may still have changed the action.';

  @override
  String get effectExpandArgs =>
      'Open the arguments to review them before you allow this.';

  @override
  String effectAllowFor(String duration) {
    return 'Allow for $duration';
  }

  @override
  String effectMinutes(int count) {
    return '$count minutes';
  }

  @override
  String effectHours(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count hours',
      one: '1 hour',
    );
    return '$_temp0';
  }

  @override
  String effectGrantScope(String target, String scope) {
    return '“Allow for” also allows calls of the same kind toward $target from $scope until the time is up or the pot\'s settings change.';
  }

  @override
  String get effectOnceOnly => 'This can be allowed once only.';

  @override
  String effectAllowedUntil(String time) {
    return 'Allowed until $time';
  }

  @override
  String effectGrantLine(String scope, String target, String time) {
    return 'Calls of the same kind toward $target from $scope are allowed until $time, unless the pot\'s settings change.';
  }

  @override
  String effectGroupTitle(int count) {
    return '$count actions from one request';
  }

  @override
  String get effectGroupNote => 'Each action is answered on its own.';

  @override
  String effectAllowAll(int count) {
    return 'Allow all $count shown, once each';
  }

  @override
  String get effectAllowAllReview =>
      'Open the arguments of every action to allow them all.';

  @override
  String effectAllowAllFailed(int count) {
    return '$count could not be answered; they show their current state.';
  }

  @override
  String effectWaiting(String action) {
    return 'Waiting for you · $action';
  }

  @override
  String get effectReviewRequired =>
      'Read the action again before allowing it.';

  @override
  String get workApprovalTag => 'From pirc';

  @override
  String get workApprovalAllowed => 'You allowed this session\'s call';

  @override
  String get workApprovalDenied => 'You denied this session\'s call';

  @override
  String get workApprovalAnswered => 'You answered this session\'s call';

  @override
  String get effectScopePot => 'its own conversation';

  @override
  String effectScopeWork(String title) {
    return 'the work “$title”';
  }

  @override
  String get effectScopeWorkSession => 'a work session it opened';

  @override
  String get effectDigestMismatch =>
      'The action shown does not match the one pirc recorded, so it cannot be allowed. Close this and open it again, or deny it.';

  @override
  String get combinationTitle => 'This pot holds a risky combination';

  @override
  String get combinationBody =>
      'This pot reads outside content, can reach your private data, can act or send outside, and acts on its own. A misled run could combine these. Confirming changes nothing else: it still asks you first where its trust setting says so.';

  @override
  String get combinationConfirm => 'I understand';

  @override
  String aboutNode(String id) {
    return 'Node $id';
  }

  @override
  String aboutChatNode(String id) {
    return 'Chat node $id';
  }

  @override
  String aboutNodeManualUpdate(String id) {
    return 'Node $id is updated by hand';
  }

  @override
  String get aboutNodeManualUpdateHint =>
      'No updater on its host takes part in updates. Update it from the release.';

  @override
  String get aboutVersionUnknown => 'Version unknown';

  @override
  String aboutNodeChromium(String id) {
    return 'Chromium on $id';
  }

  @override
  String aboutChromiumTooOld(String minimum) {
    return 'Older than $minimum, the oldest this release starts. The browser tools and page reads (web_read) on this node are off; everything else works.';
  }

  @override
  String aboutChromiumUnknown(String minimum) {
    return 'The version could not be read, and this release starts only $minimum or newer. The browser tools and page reads (web_read) on this node are off; everything else works.';
  }

  @override
  String get aboutInstallation => 'This installation';

  @override
  String get updatesTitle => 'Updates';

  @override
  String get updatesChecking => 'Reading the update information…';

  @override
  String get updatesUnavailable => 'This Gateway does not report updates.';

  @override
  String get updatesReadFailed => 'Could not read the update information.';

  @override
  String get updatesNotChecked =>
      'The Gateway has not checked for updates yet.';

  @override
  String updatesCouldNotCheck(String time) {
    return 'Could not check for updates. Last good check: $time.';
  }

  @override
  String get updatesCouldNotCheckNever =>
      'Could not check for updates. No check has worked yet.';

  @override
  String updatesStale(String time) {
    return 'Last good check: $time. This information may be out of date.';
  }

  @override
  String updatesUpToDate(String time) {
    return 'Up to date. Checked $time.';
  }

  @override
  String updatesChecked(String time) {
    return 'Checked $time.';
  }

  @override
  String get updatesOff => 'Automatic update checks are off.';

  @override
  String updatesNewest(String version) {
    return 'pirc $version is available';
  }

  @override
  String updatesPublished(String time) {
    return 'Published $time';
  }

  @override
  String updatesWaiting(String time) {
    return 'Waiting period until $time';
  }

  @override
  String get updatesPrerelease => 'Pre-release';

  @override
  String get updatesSecurityFix => 'Security fix';

  @override
  String get updatesNeedsNewApp =>
      'After this update, this app needs updating too.';

  @override
  String get updatesHowTo => 'How to update';

  @override
  String updatesHowArchive(String platform) {
    return 'Download the archive for $platform from the release page, stop pirc, replace the files and start it again.';
  }

  @override
  String get updatesHowNix =>
      'Update the pirc flake input to the release tag, rebuild and restart the services.';

  @override
  String get updatesHowDocker =>
      'Pull the release\'s images, then recreate the containers.';

  @override
  String get updatesHowSource =>
      'Check out the release tag, build it and restart the services.';

  @override
  String get updatesHowTogether =>
      'Update the Gateway and every node together.';

  @override
  String get updatesNeedsNewer =>
      'Some update information needs a newer version of pirc.';

  @override
  String get updatesViewRelease => 'View release';

  @override
  String get updatesReload => 'Reload';

  @override
  String get newVersionReady => 'A new version is ready';

  @override
  String get reloadWorking => 'Getting the new version…';

  @override
  String get reloadOffline =>
      'No internet connection. Connect, then try again.';

  @override
  String get reloadDownloadFailed =>
      'The new version did not download. Try again.';

  @override
  String get reloadTimedOut =>
      'The new version has not finished downloading. Try again to keep waiting.';

  @override
  String get reloadTakeOverFailed =>
      'The new version could not start. Close every tab of this app, then open it again.';

  @override
  String get updatesOpenAddress => 'Open this address in a browser:';

  @override
  String get updatesCheckSetting => 'Check automatically';

  @override
  String get updatesCheckSettingNote =>
      'The Gateway asks GitHub at start and every 12 hours. Check now still asks once when pressed, even when this is off.';

  @override
  String get updatesPrereleaseSetting => 'Also offer pre-releases';

  @override
  String get updatesCheckNow => 'Check now';

  @override
  String get updatesTooSoon => 'Updates were checked less than a minute ago.';

  @override
  String get updatesSettingsChanged =>
      'The settings changed meanwhile. Try again.';

  @override
  String get advisoriesTitle => 'Known problems';

  @override
  String advisoryAffects(String hosts) {
    return 'Affects $hosts.';
  }

  @override
  String get advisoryThisApp => 'this app';

  @override
  String get advisoryGateway => 'the Gateway';

  @override
  String get advisoryWebApp => 'the Web app';

  @override
  String advisoryNode(String id) {
    return 'node $id';
  }

  @override
  String advisoryFixedIn(String version) {
    return 'Fixed in $version.';
  }

  @override
  String get advisoryUpdateNow => 'Update as soon as possible.';

  @override
  String get advisoryUpdate => 'Update when you can.';

  @override
  String advisoryWorkaround(String text) {
    return 'What to do: $text';
  }

  @override
  String get advisoryHide => 'Hide';

  @override
  String get advisorySecurity => 'Security';

  @override
  String get advisorySecuritySemantics => 'Security advisory';

  @override
  String upgradeServerNamed(String version) {
    return 'Your Gateway runs pirc $version. Install the app from that release to continue.';
  }

  @override
  String upgradeServerOlder(String version, String appVersion) {
    return 'Your Gateway runs pirc $version, which is older than this app. Update the Gateway to pirc $appVersion.';
  }

  @override
  String get upgradeWebBody =>
      'This page does not match your Gateway. Reload it to get the version your Gateway serves.';

  @override
  String updatesLastGood(String time) {
    return 'Last good check: $time.';
  }

  @override
  String updatesNoUpgradePath(String version) {
    return 'pirc $version cannot be installed over this installation: it has no upgrade path from its database. Its release notes say which version to install first.';
  }

  @override
  String get updatesMixedVersions =>
      'Not every part runs the same version. Update the Gateway, every node and the apps together.';

  @override
  String get updatePlanTitle => 'Install an update';

  @override
  String get updatePlanUnavailable =>
      'The updater cannot be reached. Updates are manual until it answers.';

  @override
  String updatePlanPreparing(String version) {
    return 'Downloading and checking pirc $version…';
  }

  @override
  String updatePlanReady(String version, String time) {
    return 'The update to $version is ready to approve until $time.';
  }

  @override
  String get updatePlanConsented => 'The update is approved and starts soon.';

  @override
  String updatePlanWaitingIdle(String time) {
    return 'The update starts when nothing is running, at the latest by $time.';
  }

  @override
  String updatePlanDraining(String time) {
    return 'Waiting for runs to finish (at the latest $time). New messages wait.';
  }

  @override
  String updatePlanApplying(String version) {
    return 'Updating to $version. pirc restarts. Open the app again when the update is done.';
  }

  @override
  String get updatePlanRollingBack => 'The update failed and is being undone.';

  @override
  String get updatePlanRecovery =>
      'The update needs attention on the Gateway host.';

  @override
  String updatePlanDone(String version) {
    return 'Updated to $version.';
  }

  @override
  String updatePlanAborted(String version) {
    return 'The update to $version was cancelled; nothing changed.';
  }

  @override
  String updatePlanExpired(String version) {
    return 'The update to $version expired before it started; nothing changed.';
  }

  @override
  String updatePlanRolledBack(String version) {
    return 'The update to $version failed and was undone.';
  }

  @override
  String get updatePlanReview => 'Review and approve';

  @override
  String updatePlanHostUpdating(String node) {
    return '$node: updating.';
  }

  @override
  String updatePlanHostUpdated(String node) {
    return '$node: updated.';
  }

  @override
  String updatePlanHostRolledBack(String node) {
    return '$node: rolled back.';
  }

  @override
  String updatePlanHostRestoring(String node) {
    return '$node: restoring its backup. It takes no work until then.';
  }

  @override
  String updatePlanHostAway(String node) {
    return '$node: not connected, so the rollback is not confirmed. It takes no work until it is.';
  }

  @override
  String updatePlanHostWaiting(String node) {
    return '$node: has not confirmed the rollback. It takes no work until it does.';
  }

  @override
  String updatePlanHostFailed(String node) {
    return '$node: could not be rolled back. It takes no work until it is.';
  }

  @override
  String updatePlanWaitingFor(String nodes) {
    return 'The update waits to start until these are connected: $nodes.';
  }

  @override
  String updatePlanNotBackedUp(String services) {
    return 'Not backed up, so a rollback does not restore them: $services.';
  }

  @override
  String get updatePlanCancel => 'Cancel the update';

  @override
  String updatePlanPrepare(String version) {
    return 'Prepare the update to $version';
  }

  @override
  String get updatePlanNone => 'No update is being prepared.';

  @override
  String updateSheetTitle(String version) {
    return 'Update to $version';
  }

  @override
  String get updateSheetApproves => 'What you approve';

  @override
  String updateSheetDigest(String digest) {
    return 'Plan digest $digest…';
  }

  @override
  String updateSheetWaitingPeriod(int hours, int wait) {
    String _temp0 = intl.Intl.pluralLogic(
      hours,
      locale: localeName,
      other: '$hours hours',
      one: '1 hour',
    );
    return 'This release was published $_temp0 ago. Its waiting period is $wait hours, so that a mistaken release can be withdrawn.';
  }

  @override
  String get updateSheetStops =>
      'pirc stops for a short time. Runs waiting for your answer, side-panel terminals, background tasks and browsers end when it restarts. Conversations are kept.';

  @override
  String get updateSheetWhen => 'When';

  @override
  String get updateSheetNow => 'Update now';

  @override
  String get updateSheetWhenIdle => 'Update when idle';

  @override
  String get updateSheetWhenIdleLater => 'Possible after the waiting period.';

  @override
  String get updateSheetDeadline => 'Give up after';

  @override
  String updateSheetHours(int hours) {
    return '$hours hours';
  }

  @override
  String get updateSheetOverrun =>
      'If runs take longer than 10 minutes to finish';

  @override
  String get updateSheetOverrunCancel => 'Cancel the update';

  @override
  String get updateSheetOverrunWait => 'Wait longer';

  @override
  String get updateSheetOverrunStop => 'Stop them at the next tool step';

  @override
  String get updateSheetExtra => 'Wait at most';

  @override
  String updateSheetMinutes(int minutes) {
    return '$minutes minutes';
  }

  @override
  String get updateSheetApprove => 'Approve in a browser';

  @override
  String get updateSheetNotNow => 'Not now';

  @override
  String get updateSheetConfirmTitle => 'Update during the waiting period?';

  @override
  String updateSheetConfirmBody(int hours, int wait) {
    String _temp0 = intl.Intl.pluralLogic(
      hours,
      locale: localeName,
      other: '$hours hours',
      one: '1 hour',
    );
    return 'This release was published $_temp0 ago. Its waiting period is $wait hours, so that a mistaken release can be withdrawn. Update now anyway?';
  }

  @override
  String get updateSheetPlanChanged => 'The plan changed. Review it again.';

  @override
  String get updateSheetWebOnly =>
      'If you have no paired device, you approve here, in this browser. If you have one, approve on it.';

  @override
  String get updateSheetApproveHere => 'Approve';

  @override
  String updateSheetWebConfirmTitle(String version) {
    return 'Update pirc to $version?';
  }

  @override
  String get updateSheetWebConfirmBody =>
      'You approve this plan as the owner of this pirc. What stops is listed in the plan.';

  @override
  String get updateDrainingBanner =>
      'pirc is updating. New messages and runs wait until it is done.';

  @override
  String get composerHeldForUpdate => 'Will be sent after the update';

  @override
  String get composerUpdateDraining =>
      'pirc is updating, so this message was not sent. It stays here: send it again when the update is done.';

  @override
  String updatePlanRenew(String version) {
    return 'Approve the update to $version again';
  }

  @override
  String updateSheetFixes(String titles) {
    return 'Fixes: $titles';
  }

  @override
  String get updateSheetHostsCompose =>
      'Updates the Gateway and the chat node.';

  @override
  String get updateSheetHostsGateway => 'Updates the Gateway.';

  @override
  String updateSheetNotUpdated(String nodes) {
    return 'Not updated by this plan: $nodes. Update them yourself.';
  }

  @override
  String get updateSheetDowntime =>
      'Estimated downtime: about 1 to 2 minutes while the services restart, after the runs in progress finish.';

  @override
  String get appUpdateAction => 'Update the app';

  @override
  String appUpdateDetail(String version, String size) {
    return 'pirc $version · $size';
  }

  @override
  String get appUpdateCheckFirst =>
      'The last check is more than a day old. Check now, then update the app.';

  @override
  String get appUpdateConfirmTitle =>
      'Update the app during the waiting period?';

  @override
  String appUpdateDownloading(String version) {
    return 'Downloading pirc $version…';
  }

  @override
  String appUpdatePercent(int percent) {
    return '$percent%';
  }

  @override
  String get appUpdateAllowTitle => 'Allow pirc to install apps';

  @override
  String get appUpdateAllowBody =>
      'Android keeps this off until you allow it. Open the setting, turn it on for pirc and come back: the update goes on by itself.';

  @override
  String get appUpdateOpenSettings => 'Open settings';

  @override
  String get appUpdateInstalling => 'Installing…';

  @override
  String get appUpdateInstallingBody =>
      'Confirm in the Android dialog. pirc restarts when the update is installed.';

  @override
  String get appUpdateTryAgain => 'Try again';

  @override
  String get appUpdateProblemNetwork =>
      'The download stopped. Check the connection and try again.';

  @override
  String get appUpdateProblemHttp =>
      'GitHub did not provide the file. Try again later.';

  @override
  String get appUpdateProblemTooLarge =>
      'The download was larger than the release says, so it was stopped and deleted.';

  @override
  String get appUpdateProblemMismatch =>
      'The download does not match what the release lists, so it was deleted and not installed.';

  @override
  String get appUpdateProblemForeignHost =>
      'GitHub sent the download to an address pirc does not trust, so it was stopped.';

  @override
  String get appUpdateProblemStorage =>
      'There is not enough room on the phone to download or install the update.';

  @override
  String get appUpdateProblemInvalid =>
      'This release\'s file is not one pirc can install.';

  @override
  String get appUpdateProblemSignature =>
      'Android refused it: this version is signed with a different key than the installed app. Uninstall pirc, install the new version and pair this phone again.';

  @override
  String get appUpdateProblemIncompatible =>
      'This phone cannot install this version. It needs a 64-bit ARM phone with Android 10 or later.';

  @override
  String get appUpdateProblemFailed => 'Android could not install the update.';

  @override
  String appDownloadTitle(String version) {
    return 'pirc $version for this Mac';
  }

  @override
  String get appDownloadBody =>
      'Download it from the release page and replace the app in Applications.';

  @override
  String get welcomeTitle => 'Welcome to pirc';

  @override
  String get welcomeSubtitle => 'Chat with your pots and track their work.';

  @override
  String get welcomeStart => 'Get started';

  @override
  String get welcomePreferences => 'Language & appearance';

  @override
  String get pairingHelp => 'Help';

  @override
  String get pairingHelpIntro =>
      'In a browser signed in to the Gateway, open Settings → Devices → Pair a phone: it shows the Gateway address as a QR code and as text. This device needs to reach that address on your private network.';

  @override
  String get pairingHelpDeviceTokens => 'Device tokens and the reverse proxy';

  @override
  String get pairingHelpTroubleshooting => 'Troubleshooting';

  @override
  String get pairingHelpQuickstart => 'Quick start: pairing and first pot';

  @override
  String get pairingAddressManual => 'Enter the address manually';

  @override
  String get pairingSuccess => 'Paired and connected';

  @override
  String get firstPotTitle => 'Your first pot';

  @override
  String get firstPotSubtitle =>
      'Give your pot a name and choose what it can do.';

  @override
  String get firstPotCreate => 'Create first pot';

  @override
  String get potReceived => 'Message received';

  @override
  String get potThinking => 'Thinking';

  @override
  String get potReplying => 'Replying';

  @override
  String get replyingTitle => 'Replying now';

  @override
  String replyingNames(String names) {
    return 'Replying now: $names';
  }

  @override
  String get stopThisReply => 'Stop this reply';

  @override
  String get messageCut => 'Only the first part of this answer is shown here.';

  @override
  String get messageOpenFull => 'Open full text';

  @override
  String get messageFullTitle => 'Full answer';

  @override
  String get showFullMessage => 'Show full message';

  @override
  String get collapseMessage => 'Collapse';

  @override
  String get copyWholeMessage => 'Copy whole message';

  @override
  String get selectText => 'Select text';

  @override
  String get copyCode => 'Copy code';

  @override
  String jumpToNewest(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count new messages, go to the newest',
      one: '1 new message, go to it',
      zero: 'Go to the newest message',
    );
    return '$_temp0';
  }

  @override
  String get searchMessages => 'Search messages';

  @override
  String get searchHistoryFailed => 'Could not search all messages.';

  @override
  String get searchNoMatches => 'No matches';

  @override
  String get previousMatch => 'Previous match';

  @override
  String get nextMatch => 'Next match';

  @override
  String get searchHistoryLoading => 'Searching older messages…';

  @override
  String searchMatchCount(int current, int total) {
    return '$current of $total';
  }

  @override
  String get replyStopping => 'Stopping reply…';

  @override
  String get threadWaitingHost => 'Waiting for the chat host';

  @override
  String get threadJoined => 'Added to the running reply';

  @override
  String threadWaitingBusy(String names) {
    return 'Waiting: $names is working on something else';
  }

  @override
  String threadWaitingPaused(String names) {
    return 'Waiting: $names is paused';
  }

  @override
  String get threadTakeBack => 'Take back';

  @override
  String get threadWaitingBudget => 'Waiting for more allowance';

  @override
  String limitPotMoney(String left) {
    return 'This pot\'s monthly money limit has $left left, too little for the next request.';
  }

  @override
  String limitAccountMoney(String left) {
    return 'Your monthly money limit for all pots has $left left, too little for the next request.';
  }

  @override
  String limitPotTokens(String left) {
    return 'This pot\'s daily token limit has $left tokens left, too little for the next request.';
  }

  @override
  String limitAccountTokens(String left) {
    return 'Your daily token limit for all pots has $left tokens left, too little for the next request.';
  }

  @override
  String limitPotMoneyNearly(String left) {
    return 'This pot\'s monthly money limit is nearly used up: $left left.';
  }

  @override
  String limitPotTokensNearly(String left) {
    return 'This pot\'s daily token limit is nearly used up: $left tokens left.';
  }

  @override
  String limitUnpriced(String tokens) {
    return 'No price is known for this model, so the money limit cannot count it. A daily limit of $tokens tokens was set; change it in this pot\'s settings.';
  }

  @override
  String noticeYouStopped(String name) {
    return 'You stopped $name\'s reply.';
  }

  @override
  String noticeUserStopped(String name) {
    return 'The user stopped $name\'s reply.';
  }

  @override
  String noticeReplyFailed(String name, String reason) {
    return '$name could not answer this message: $reason';
  }

  @override
  String get noticeNotAllWoken => 'Not everything here was woken.';

  @override
  String noticeNotWoken(String name, String reason) {
    return '$name was not woken: $reason';
  }

  @override
  String noticeWakeDepth(String limit) {
    return 'The message chain reached its depth limit ($limit)';
  }

  @override
  String noticeWakeFanout(String limit) {
    return 'The message chain reached its limit of pots woken at once ($limit)';
  }

  @override
  String get noticeRootStopped => 'This message chain was stopped';

  @override
  String get noticePotArchived => 'The pot is archived';

  @override
  String get reasonNotMember => 'You are no longer a member of that group';

  @override
  String get reasonUnconfirmed => 'Delivery could not be confirmed';

  @override
  String get reasonPotArchived => 'The pot was archived';

  @override
  String get reasonPotStopped => 'The pot stopped before it took the message';

  @override
  String pushErrorAnswered(String status) {
    return 'The gateway answered $status';
  }

  @override
  String get pushErrorNoKey => 'The gateway gave no push key';

  @override
  String get pushErrorNoSubscription => 'The gateway gave no subscription';

  @override
  String get pushErrorUnpaired => 'This device is not paired';

  @override
  String get pushErrorNoDistributor => 'The distributor is not installed';

  @override
  String get pushErrorDistributor => 'Could not register with the distributor';

  @override
  String get pushErrorNoKeys =>
      'The distributor gave no Web Push keys; it needs UnifiedPush 3';

  @override
  String get pushErrorEndpoint => 'Could not register this endpoint';

  @override
  String get modeWork => 'Work';

  @override
  String get modeWorkDescription => 'Coding sessions in a repository.';

  @override
  String get modePot => 'Pot';

  @override
  String get modePotDescription => 'A named pot\'s own persistent session.';

  @override
  String get noticeSessionRestarted =>
      'The pot\'s earlier session is gone, so a new one was started. It does not remember what was said before.';

  @override
  String get noticeBudgetDismissed => 'Budget request dismissed.';

  @override
  String get noticeBudgetDenied => 'Budget request denied.';

  @override
  String get noticeBudgetApproved => 'Budget request approved.';

  @override
  String noticeBudgetApprovedMoney(String amount) {
    return 'Budget request approved: $amount more this month.';
  }

  @override
  String noticeBudgetApprovedTokens(String tokens) {
    return 'Budget request approved: $tokens more tokens today.';
  }

  @override
  String noticeModelDenied(String title, String reason) {
    return 'Model approval denied for the work “$title”: $reason';
  }

  @override
  String noticeEffectDenied(String op, String target, String reason) {
    return 'Denied $op on $target: $reason';
  }

  @override
  String noticeWorkOpened(String title, String workspace) {
    return 'Opened “$title” in $workspace.';
  }

  @override
  String noticeHandover(String count) {
    return 'Proposes handing over $count items.';
  }

  @override
  String noticeAsksModel(String model, String title) {
    return 'Asks to use $model for “$title”.';
  }

  @override
  String noticeAsksMoney(String amount) {
    return 'Budget request: $amount more this month.';
  }

  @override
  String noticeAsksTokens(String tokens) {
    return 'Budget request: $tokens more tokens today.';
  }

  @override
  String noticeReason(String reason) {
    return 'Reason: $reason';
  }

  @override
  String get noticeLoopGuard => 'Loop guard: this message chain was suspended.';

  @override
  String get limitMessagesWait =>
      ' Messages wait meanwhile: raise the limit, choose another model, or take them back.';

  @override
  String get threadChecking => 'Checking that the message arrived…';

  @override
  String get threadTakeBackFailed => 'The message could not be taken back.';

  @override
  String replyFailed(String name) {
    return '$name could not reply';
  }

  @override
  String get potWaiting => 'Waiting for you';

  @override
  String get potIdle => 'Idle';

  @override
  String get potDone => 'Completed';

  @override
  String get potLookTitle => 'Appearance';

  @override
  String potLookPreview(String name) {
    return 'Preview of $name';
  }

  @override
  String get potLookCancel => 'Cancel';

  @override
  String get potLookDone => 'Done';

  @override
  String get potLookModeSection => 'Source';

  @override
  String get potLookModeCreature => 'Creature';

  @override
  String get potLookModeColor => 'Solid color';

  @override
  String get potLookModeImage => 'Custom image';

  @override
  String get customColor => 'Custom color';

  @override
  String get customColorArea => 'Saturation and brightness';

  @override
  String customColorAreaValue(int saturation, int brightness) {
    return 'Saturation $saturation%, brightness $brightness%';
  }

  @override
  String get customColorHue => 'Hue';

  @override
  String get customColorCode => 'Color code';

  @override
  String get customColorCodeError =>
      'Enter a code of six digits or letters from A to F, for example #5D7FDB.';

  @override
  String get potLookColorSection => 'Color';

  @override
  String potLookColorSwatch(int color) {
    return 'Color $color';
  }

  @override
  String get potLookColor1 => 'Mist blue';

  @override
  String get potLookColor2 => 'Sage';

  @override
  String get potLookColor3 => 'Clay';

  @override
  String get potLookColor4 => 'Lilac';

  @override
  String get potLookColor5 => 'Sand';

  @override
  String get potLookColor6 => 'Stone';

  @override
  String get potLookColor7 => 'Apricot';

  @override
  String get potLookColor8 => 'Ink';

  @override
  String get potLookSolidColor1 => 'Slate blue';

  @override
  String get potLookSolidColor2 => 'Teal';

  @override
  String get potLookSolidColor3 => 'Terracotta';

  @override
  String get potLookSolidColor4 => 'Plum';

  @override
  String get potLookSolidColor5 => 'Olive';

  @override
  String get potLookShapeSection => 'Shape';

  @override
  String get potLookMoreShapes => 'More shapes';

  @override
  String get potLookShapesTitle => 'Shapes';

  @override
  String get potLookShapeBasic => 'Basic';

  @override
  String get potLookShapeSpecial => 'Special';

  @override
  String get potLookShapeRandom => 'Random';

  @override
  String get potLookShapeRandomHint =>
      'A random shape stays the same for this pot on every device.';

  @override
  String get potLookShuffle => 'Shuffle';

  @override
  String get potLookShuffleHint => 'New random shape';

  @override
  String get potLookRandomize => 'Randomize';

  @override
  String get potLookRandomizeHint => 'Randomize color and shape';

  @override
  String get potLookRandomizeNote => 'Randomize changes only color and shape.';

  @override
  String get potLookUndo => 'Undo';

  @override
  String get potLookUndoRandom => 'Undo randomize';

  @override
  String get potLookSolidNote =>
      'Solid color shows the first letter of the pot\'s name.';

  @override
  String get potLookImageNote =>
      'Choose a picture, then adjust its position, zoom and brightness. The picture is clipped to the shape.';

  @override
  String get potLookImageChoose => 'Choose image';

  @override
  String get potLookImageChange => 'Adjust or replace image';

  @override
  String get potLookImageRemove => 'Remove image';

  @override
  String get potLookImageEmpty => 'No image yet';

  @override
  String get potLookImageEmptyHint =>
      'Choose a picture to use it as this pot\'s appearance.';

  @override
  String get potLookImageFailed => 'Could not open the image editor.';

  @override
  String get potLookCreatureNote =>
      'Pick only a color and shape. The creature\'s eyes and motion follow its state.';

  @override
  String get potLookShapeBlob => 'Soft';

  @override
  String get potLookShapeCircle => 'Circle';

  @override
  String get potLookShapeRound => 'Rounded square';

  @override
  String get potLookShapePill => 'Capsule';

  @override
  String get potLookShapeCloud => 'Cloud';

  @override
  String get potLookShapeFlower => 'Flower';

  @override
  String get potLookShapeScallop => 'Cookie';

  @override
  String get potLookShapeStar4 => 'Four-point star';

  @override
  String get potLookShapeHexagon => 'Hexagon';

  @override
  String get potLookShapeTriangle => 'Triangle';

  @override
  String get potLookShapeDrop => 'Drop';

  @override
  String get potLookShapeTilt => 'Rhombus';

  @override
  String get potLookShapePot => 'Flower pot';

  @override
  String get potLookShapePudding => 'Pudding';

  @override
  String get potLookShapeSlime => 'Slime';

  @override
  String get potLookShapeGhost => 'Ghost';

  @override
  String get potLookShapeSprout => 'Sprout';

  @override
  String get potLookShapeApple => 'Apple';

  @override
  String get potLookShapeGummy => 'Gummy';

  @override
  String get potLookShapeCat => 'Cat ears';

  @override
  String get potLookImageSection => 'Image';

  @override
  String get potLookShapeRandomTitle => 'Random shape';

  @override
  String get potLookRandomPairingTitle => 'Random pairing';

  @override
  String get activityMarkReadUnknown =>
      'Not sure this was marked read. Check the notifications; it was not marked again.';

  @override
  String get groupDeleteUnknown =>
      'Not sure the group was deleted. Check the current groups; it was not deleted again.';

  @override
  String get potNoteUpdateUnknown =>
      'Not sure the note change reached the Gateway. The notes were read again.';

  @override
  String get potResetTrustUnknown =>
      'Not sure trust was reset. The pot was read again; check its current trust.';

  @override
  String get potResumeUnknown =>
      'Not sure the pot resumed. Check its current state; it was not resumed again.';

  @override
  String get calendarChanged =>
      'The calendar changed elsewhere. The latest calendar is shown; try again.';

  @override
  String get calendarActionUnknown =>
      'Not sure the change reached the Gateway. Check the calendar; it was not sent again.';

  @override
  String get needsGateway =>
      'Not connected to the Gateway. This needs a connection.';

  @override
  String get calendarStillLoading => 'Waiting for the calendar to load.';

  @override
  String get calendarAlreadySaved =>
      'What you saved first is already in the calendar. Close this form and edit the event.';

  @override
  String get memoryEntryChanged =>
      'The entry changed or was removed since it was shown. Check it and decide again.';

  @override
  String get memoryChangeFailed =>
      'The memory change did not go through. The current entries are shown; check them and try again.';

  @override
  String get memoryChangeUnknown =>
      'Not sure the memory change reached the Gateway. The current entries were read again.';

  @override
  String get settingChangeUnknown =>
      'Not sure the setting change reached the Gateway. The current values were read again.';

  @override
  String get calendarAccessFailed =>
      'The calendar access setting did not change. Check it and try again.';

  @override
  String get providersChanged =>
      'The providers changed elsewhere. The current list is shown; try again.';

  @override
  String get providersActionFailed =>
      'The provider change did not go through. Check the current providers and try again.';

  @override
  String get providersOutcomeUnknown =>
      'Not sure the provider change reached the Gateway. The current providers were read again.';

  @override
  String get pushTestFailed =>
      'The test notification could not be sent. Try again.';

  @override
  String get pushTestUnknown =>
      'Not sure the test notification was sent. Check this phone\'s notifications.';

  @override
  String get pushTestUnknownMac =>
      'Not sure the test notification was sent. Check the notifications on your phone or browser; this Mac receives no push.';

  @override
  String get pushSettingFailed =>
      'The notification setting did not change. The current values are shown.';

  @override
  String get pushSettingUnknown =>
      'Not sure the notification setting reached the Gateway. The current values were read again.';

  @override
  String get pushTargetRemoveFailed =>
      'The notification target could not be removed. The current targets are shown.';

  @override
  String get pushTargetRemoveUnknown =>
      'Not sure the notification target was removed. The current targets were read again.';

  @override
  String get deviceRevokeFailed =>
      'The device could not be removed. The current devices are shown.';

  @override
  String get deviceRevokeUnknown =>
      'Not sure the device was removed. The current devices were read again.';

  @override
  String get updatesActionFailed =>
      'The update action did not go through. Check the update state and try again.';

  @override
  String get updatesOutcomeUnknown =>
      'Not sure this reached the Gateway. The update state was read again.';

  @override
  String get takeOverUnknown =>
      'Not sure the take-over reached the Gateway. Check the work\'s current state; it was not taken over again.';

  @override
  String get workActionUnknown =>
      'Not sure this change reached the Gateway. Check the work list; it was not sent again.';

  @override
  String get projectRemoveUnknown =>
      'Not sure the project was removed. Check the list; it was not removed again.';

  @override
  String get projectResourceUnknown =>
      'Not sure this resource setting reached the Gateway. The current values were read again.';

  @override
  String get projectTrustUnknown =>
      'Not sure the project trust change reached the Gateway. The rules were read again.';

  @override
  String get taskStopUnknown =>
      'Not sure the stop reached the host. Check the task\'s current state; it was not stopped again.';

  @override
  String get terminalStartUnknown =>
      'Not sure the terminal started. Check its status; no new terminal was requested.';

  @override
  String get terminalStillStarting =>
      'The terminal is still starting. Check again to see whether it is ready.';

  @override
  String get potPauseUnknown =>
      'Not sure the pot paused. Check its current state; it was not paused again.';

  @override
  String get projectChecksTab => 'Checks';

  @override
  String get projectChecksListGroup => 'Checks after a run';

  @override
  String get projectChecksListNote =>
      'When a run ends successfully, its host runs these commands in the project in this order. A run is verified only when every check exits 0.';

  @override
  String get projectChecksEmpty =>
      'No checks yet. Runs are not marked verified until you add one.';

  @override
  String get projectChecksAdd => 'Add check';

  @override
  String get projectChecksAddTitle => 'Add check';

  @override
  String get projectChecksEditTitle => 'Edit check';

  @override
  String get projectChecksName => 'Name';

  @override
  String get projectChecksCommand => 'Command';

  @override
  String get projectChecksCommandHint =>
      'Run with bash -c in the project folder.';

  @override
  String projectChecksNameInvalid(int max) {
    return 'Enter a name of 1 to $max characters on one line.';
  }

  @override
  String projectChecksCommandInvalid(int max) {
    return 'Enter a command of 1 to $max characters.';
  }

  @override
  String get projectChecksTestNote =>
      'Test counts show when the runner\'s full summary can be read: cargo test, flutter test, dart test, pytest, go test with -v or -json, and jest.';

  @override
  String get projectChecksMoveUp => 'Move up';

  @override
  String get projectChecksMoveDown => 'Move down';

  @override
  String get projectChecksRemove => 'Remove';

  @override
  String get projectChecksClear => 'Clear all checks';

  @override
  String projectChecksMaxNote(int max) {
    return 'Up to $max checks, run in this order.';
  }

  @override
  String get projectChecksTimeoutGroup => 'Timeout';

  @override
  String get projectChecksTimeoutLabel => 'Timeout for each check (seconds)';

  @override
  String get projectChecksSeconds => 'seconds';

  @override
  String projectChecksTimeoutHint(int min, int max, int defaultSeconds) {
    return '$min to $max seconds. Default: $defaultSeconds seconds.';
  }

  @override
  String projectChecksTimeoutInvalid(int min, int max) {
    return 'Enter a whole number from $min to $max seconds.';
  }

  @override
  String get projectChecksSave => 'Save';

  @override
  String get projectChecksSaved => 'Saved';

  @override
  String get projectChecksSavedToast => 'Checks saved.';

  @override
  String get projectChecksConflict =>
      'The checks changed on another device and are read again. Your edit is kept; save again to use it.';

  @override
  String get projectChecksConflictReadFailed =>
      'The checks changed on another device, but the latest copy could not be read. Try again.';

  @override
  String get projectChecksSaveUnknown =>
      'Not sure the checks reached the Gateway. Check status to read the current checks again; they were not saved twice.';

  @override
  String get projectChecksSaveFailed =>
      'The checks did not save. Your edit is kept; try again.';

  @override
  String get projectChecksLoadFailed => 'The checks could not be loaded.';

  @override
  String get projectChecksNoAccess =>
      'You don\'t have access to this project\'s checks.';

  @override
  String get projectChecksSaveNoAccess =>
      'You can\'t change this project\'s checks.';

  @override
  String get projectChecksOffline =>
      'Checks can be changed when the Gateway is reachable.';

  @override
  String get documentFrameLabel => 'Document';

  @override
  String get documentFrameLoading => 'Loading document…';

  @override
  String get documentFrameRefused =>
      'The document is not shown here: this browser and server cannot keep it off the network.';

  @override
  String get documentFrameUnavailable =>
      'The document could not be loaded. If this keeps happening, the server that serves pirc may need an update.';

  @override
  String get potDomainsGroup => 'Network';

  @override
  String get potDomainsTitle => 'Domains commands may reach';

  @override
  String get potDomainsSubtitle => 'Shell commands of all pots and their work';

  @override
  String get potDomainsRowNone => 'None added';

  @override
  String potDomainsRowCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count added',
      one: '1 added',
    );
    return '$_temp0';
  }

  @override
  String get potDomainsBuiltIn => 'Built in for pot work';

  @override
  String potDomainsBuiltInCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count domains',
      one: '1 domain',
    );
    return '$_temp0';
  }

  @override
  String get potDomainsBuiltInNote =>
      'Commands in a pot\'s work reach these. A pot\'s own commands reach none of them, only the domains you add, so add one below if they need it.';

  @override
  String get potDomainsAdded => 'Added by you';

  @override
  String get potDomainsEmpty => 'No domains added';

  @override
  String get potDomainsHint => 'example.com or *.example.com';

  @override
  String get potDomainsAdd => 'Add domain';

  @override
  String potDomainsRemove(String domain) {
    return 'Remove $domain';
  }

  @override
  String get potDomainsSendNote =>
      'A pot can also send data to a domain added here.';

  @override
  String get potDomainsWhenNote =>
      'Removing takes effect at once, also for running agents, and closes their open connections. Adding takes effect the next time an agent starts.';

  @override
  String get potDomainsFormNote =>
      'Port 443 only. *.example.com covers the names under example.com, not example.com itself.';

  @override
  String get potDomainsMachineNote =>
      'A machine\'s own configuration can allow or block more. This page does not show that.';

  @override
  String get potDomainsReadNote =>
      'This is not “Addresses it may read” in a pot\'s settings, which is for reading web pages.';

  @override
  String get potDomainsUrl =>
      'Enter the domain name only, without https:// or a path.';

  @override
  String potDomainsUseHost(String host) {
    return 'Use $host';
  }

  @override
  String get potDomainsPort =>
      'Leave out the port. Domains are reached on port 443.';

  @override
  String get potDomainsAddress => 'An IP address cannot be added.';

  @override
  String get potDomainsLocal =>
      'localhost and local network names cannot be added.';

  @override
  String get potDomainsSingleLabel =>
      'Enter a full domain name, such as example.com.';

  @override
  String get potDomainsWildcard =>
      '*. goes only in front of a domain such as example.com.';

  @override
  String get potDomainsInvalid => 'That is not a domain name.';

  @override
  String get potDomainsDuplicate => 'That domain is already in the list.';

  @override
  String potDomainsFull(int count) {
    return 'The list holds $count domains at most. Remove one to add another.';
  }

  @override
  String get potDomainsConflict =>
      'The list was changed on another device. This is the current list.';

  @override
  String get potDomainsSaving => 'Saving';

  @override
  String get potDomainsOffline =>
      'Offline. This is the list as last read, and it cannot be changed.';

  @override
  String potDomainsNodeOffline(String host) {
    return '$host is offline. It takes the list when it reconnects, and keeps the one it has until then.';
  }

  @override
  String potDomainsNodeOutdated(String host) {
    return '$host runs a version that does not use this list. Update it.';
  }

  @override
  String potDomainsNodeUnconfirmed(String host) {
    return '$host has not confirmed the list.';
  }

  @override
  String get devicePhoneTitle => 'Pair a phone';

  @override
  String devicePhoneStepOpen(String start) {
    return 'Open pirc on the phone. On a new install, tap “$start”.';
  }

  @override
  String devicePhoneStepScan(String scan, String next) {
    return 'Tap “$scan”, scan this code, then tap “$next”.';
  }

  @override
  String devicePhoneStepApprove(String approve, String pair) {
    return 'In the browser that opens, tap “$approve”. Type the 6-digit code into the app, then tap “$pair”.';
  }

  @override
  String devicePhoneQr(String address) {
    return 'QR code of the Gateway address $address';
  }

  @override
  String devicePhoneUnreachable(String host) {
    return 'A phone cannot reach $host: it names the computer you are on. Open this page at the address your phone uses, then scan.';
  }

  @override
  String get devicePhoneNotHttps =>
      'The phone app needs HTTPS, and this page’s address is HTTP. Open the Gateway at its HTTPS address, then scan.';

  @override
  String get claudeCodeRun => 'Run Claude Code';

  @override
  String get claudeCodeRunNote =>
      'pirc starts the Claude Code you installed and signed in to on a node.';

  @override
  String get claudeCodeTerms => 'Anthropic Commercial Terms';

  @override
  String get claudeCodeSwitchLoadFailed => 'The switch could not be read.';

  @override
  String get claudeCodeSaveFailed => 'The change could not be saved.';

  @override
  String get switchSaveNoAccess =>
      'Not saved: the Gateway did not accept this device\'s access. Ask for access again, then try again.';

  @override
  String get switchSaveNoticeChanged =>
      'Not saved: the notice has changed. Update the app, then switch it on again.';

  @override
  String get switchSaveDisk =>
      'Not saved: the Gateway could not write the setting to its disk. Check its free space and permissions, then try again.';

  @override
  String get claudeCodeSaveUnknown =>
      'Not sure the change arrived. The switch shows what the Gateway has now.';

  @override
  String get claudeCodeCheckAgain => 'Check again';

  @override
  String get claudeCodeChecking => 'Checking…';

  @override
  String get claudeCodeNodeTooOld => 'Update this node';

  @override
  String get claudeCodeNodeUnsupported => 'Not supported on this node';

  @override
  String get claudeCodeNotInstalled => 'Install Claude Code on this node';

  @override
  String get claudeCodeTooOld => 'Update Claude Code on this node';

  @override
  String get claudeCodeNotSignedIn =>
      'Open a terminal on this node and sign in there';

  @override
  String get claudeCodeReady => 'Ready on this node';

  @override
  String get claudeCodeStateUnknown =>
      'Update the app to see this node\'s state';

  @override
  String get claudeCodeNodeOffline => 'This node is offline';

  @override
  String get claudeCodeCheckFailed => 'This node could not be checked';

  @override
  String get claudeCodeOwnModel => 'Its own default model';

  @override
  String claudeCodeRunsOn(String node) {
    return 'Runs on $node';
  }

  @override
  String get claudeCodeSwitchedOff => 'Run Claude Code is switched off';

  @override
  String get claudeCodeWorkOnly => 'Claude Code runs Work conversations only';

  @override
  String get approvalAsk => 'Ask';

  @override
  String claudeCodeNotice(String node) {
    return 'This conversation runs your own Claude Code on $node. Some pirc tools are not available in it.';
  }

  @override
  String get claudeCodeAllowTitle => 'Allow this action?';

  @override
  String get claudeCodeAllowDangerTitle =>
      'Allow a potentially dangerous action?';

  @override
  String get approvalLabelFileRead => 'File read';

  @override
  String get claudeCodeRunReason => 'Claude Code asks to run a command';

  @override
  String claudeCodeChangeReason(String path) {
    return 'Claude Code asks to change $path';
  }

  @override
  String claudeCodeReadReason(String path) {
    return 'Claude Code asks to read $path';
  }

  @override
  String get claudeCodeNewSessionTitle => 'Start a new Claude Code session?';

  @override
  String get claudeCodeNewSessionMessage =>
      'Claude Code no longer has the transcript of this conversation, so it cannot continue where it left off. The history in pirc stays, but a new session will not remember it.';

  @override
  String get claudeCodeNoNewSession =>
      'Claude Code no longer has the transcript of this conversation, and no new session was started.';

  @override
  String claudeCodeKeyUsed(String source) {
    return 'This run uses an API key ($source), and is billed to it rather than to a Claude subscription.';
  }

  @override
  String get claudeCodeSignedOut =>
      'Claude Code is not signed in on this node, or its sign-in expired. Open a terminal on the node and sign in there.';

  @override
  String get claudeCodeBilling =>
      'Claude Code\'s request was refused for billing.';

  @override
  String get claudeCodeNoAnswer =>
      'Anthropic\'s service did not answer Claude Code.';

  @override
  String get claudeCodeRequestFailed => 'Claude Code\'s request failed.';

  @override
  String get claudeCodeLimitReached => 'Claude Code\'s usage limit is reached.';

  @override
  String get claudeCodeLimitClose => 'Claude Code is close to its usage limit.';

  @override
  String claudeCodeLimitResets(String time) {
    return 'It resets at $time.';
  }

  @override
  String claudeCodeUsage(String input, String cached, String output) {
    return 'Claude Code: $input input tokens ($cached from its cache), $output output tokens.';
  }

  @override
  String claudeCodeUsageCost(String cost) {
    return 'Its own estimate of the cost so far: $cost, not a bill.';
  }

  @override
  String localQuestionTitle(String name) {
    return '$name is waiting for you';
  }

  @override
  String get localQuestionBody => 'It needs your answer to go on.';

  @override
  String localApprovalTitle(String pot) {
    return '$pot asks to use a model';
  }

  @override
  String get localApprovalBody =>
      'Open it to review the model and the work it asks for.';

  @override
  String localEffectApprovalTitle(String pot) {
    return '$pot needs your approval';
  }

  @override
  String get localEffectApprovalBody =>
      'Review the exact action it wants to take.';

  @override
  String localBudgetTitle(String pot) {
    return '$pot asks for more budget';
  }

  @override
  String get localBudgetBody => 'Open it to approve or deny.';

  @override
  String localHandoverTitle(String pot) {
    return '$pot proposes a handover';
  }

  @override
  String get localHandoverBody => 'Open the thread to review it.';

  @override
  String localMissedRunTitle(String schedule) {
    return '$schedule was missed';
  }

  @override
  String get localMissedRunBody => 'Allow it to run it now, or dismiss it.';

  @override
  String get localNotificationsNotAsked =>
      'pirc may not show notifications yet';

  @override
  String get localNotificationsDenied =>
      'macOS does not allow pirc to show notifications';

  @override
  String get localNotificationsDeniedNote =>
      'To allow them, open System Settings, choose Notifications, then pirc.';

  @override
  String get localCategoryNeedsYouNote =>
      'Questions, approvals, budget requests and handovers';

  @override
  String get localCategoryMissedRuns => 'Missed schedule runs';

  @override
  String get localCategoryMissedRunsNote =>
      'A scheduled run that waits for you to run or dismiss it';

  @override
  String get localNotificationsNote =>
      'pirc notifies you here while it is open and its window is not in front. These choices stay on this Mac.';

  @override
  String get pushTargetsElsewhere => 'Push to phones and browsers';

  @override
  String get pushNoneElsewhere =>
      'No phone or browser receives push notifications.';

  @override
  String get diagnosticsTitle => 'Diagnostics';

  @override
  String get diagnosticsExport => 'Export diagnostics';

  @override
  String get diagnosticsClear => 'Clear';

  @override
  String get diagnosticsClearTitle => 'Clear diagnostics?';

  @override
  String get diagnosticsClearBody =>
      'The events recorded on this device are deleted. Nothing else changes.';

  @override
  String get diagnosticsNote =>
      'The last 7 days of connections, failed or slow requests, commands and app errors, with times, IDs, codes and versions. No messages, drafts, file names or contents, addresses, account names or passwords. It stays on this device, and nothing is sent.';

  @override
  String get diagnosticsEmpty => 'Nothing recorded yet.';

  @override
  String get diagnosticsExportFailed => 'Could not save the file.';

  @override
  String diagnosticsSaved(String name) {
    return 'Saved $name';
  }

  @override
  String errorWithSentence(String words, String sentence) {
    return '$words ($sentence)';
  }

  @override
  String errorByCode(String code, String message) {
    String _temp0 = intl.Intl.selectLogic(code, {
      'budget_unlimited':
          'This limit is off now, so there is nothing to raise. Deny the request to close it.',
      'other': '$message',
    });
    return '$_temp0';
  }

  @override
  String errorPictureSize(String value) {
    return 'A picture is at most $value px on either side';
  }

  @override
  String errorPromptLong(String value) {
    return 'A prompt holds at most $value characters';
  }

  @override
  String errorEndpointKey(String value) {
    return 'The endpoint rejected the API key (HTTP $value)';
  }

  @override
  String errorEndpointStatus(String value) {
    return 'The endpoint returned HTTP $value when listing models.';
  }

  @override
  String errorDevicesMax(String value) {
    return 'At most $value devices can be paired; revoke one first';
  }

  @override
  String errorSchedulesMax(String value) {
    return 'At most $value schedules';
  }

  @override
  String errorMemoryProposals(String value) {
    return '$value proposals are already waiting';
  }

  @override
  String errorWorksMax(String value) {
    return 'You already run $value works at once';
  }

  @override
  String errorMemoryBudget(String value) {
    return 'The pot\'s memory would be over its budget of $value characters';
  }

  @override
  String errorScheduleProposals(String value) {
    return '$value schedule proposals already wait for the user\'s approval';
  }

  @override
  String errorByReason(String reason, String message) {
    String _temp0 = intl.Intl.selectLogic(reason, {'other': '$message'});
    return '$_temp0';
  }

  @override
  String requestIdLabel(String id) {
    return 'ID $id';
  }

  @override
  String get antigravityRun => 'Run Antigravity';

  @override
  String get antigravityRunNote =>
      'pirc starts the Antigravity CLI you installed and signed in to on a node.';

  @override
  String get antigravityTerms => 'Antigravity Additional Terms';

  @override
  String get antigravityRiskTitle => 'Before you turn this on';

  @override
  String get antigravityRisk =>
      'Google’s terms permit this use, but some users report that their Antigravity access was suspended, possibly by mistake. Google’s forum support cannot see the reason or speed up an appeal. Under the terms, a suspension affects Antigravity only, not your Google account.';

  @override
  String get antigravityAccept => 'I understand and accept this risk';

  @override
  String get antigravityTurnOn => 'Turn on';

  @override
  String get antigravityUpdateApp => 'Update the app to switch this on.';

  @override
  String get antigravityNotInstalled =>
      'Install the Antigravity CLI on this node';

  @override
  String get antigravityTooOld => 'Update the Antigravity CLI on this node';

  @override
  String get antigravityNotSignedIn => 'Not signed in on this node';

  @override
  String get antigravityCouldNotCheck =>
      'The sign-in could not be checked. Try again later.';

  @override
  String antigravitySignInOn(String node) {
    return 'To sign in, run this in a terminal on $node. If the node runs in a container, run it inside the container.';
  }

  @override
  String errorProjectsMax(String value) {
    return 'This host has the most projects it can have, $value. Remove one that you no longer use first';
  }

  @override
  String antigravitySignInAs(String node, String account) {
    return 'To sign in, run this in a terminal on $node as the account $account. If the node runs in a container, run it inside the container.';
  }

  @override
  String get antigravitySwitchedOff => 'Run Antigravity is switched off';

  @override
  String get antigravityWorkOnly => 'Antigravity runs Work conversations only';

  @override
  String antigravityConversationNotice(String node) {
    return 'This conversation runs your own Antigravity CLI on $node. Some pirc tools are not available in it.';
  }

  @override
  String get approvalLabelWebSearch => 'Web search';

  @override
  String get approvalLabelTask => 'Background task';

  @override
  String get approvalLabelPlan => 'Plan';

  @override
  String get antigravityRunReason => 'Antigravity asks to run a command';

  @override
  String antigravityChangeReason(String path) {
    return 'Antigravity asks to change $path';
  }

  @override
  String get antigravityChangeFileReason => 'Antigravity asks to change a file';

  @override
  String get antigravityReadReason => 'Antigravity asks to read a file';

  @override
  String get antigravitySearchReason => 'Antigravity asks to search the web';

  @override
  String get antigravityTaskReason =>
      'Antigravity asks to control a command it started';

  @override
  String get antigravityPlanReason => 'Antigravity asks to update its plan';

  @override
  String get antigravityNewSessionTitle => 'Start a new Antigravity session?';

  @override
  String get antigravityNewSessionMessage =>
      'Antigravity no longer has the transcript of this conversation, so it cannot continue where it left off. The history in pirc stays, but a new session will not remember it.';

  @override
  String get antigravityNoNewSession =>
      'Antigravity no longer has the transcript of this conversation, and no new session was started.';

  @override
  String antigravitySignedOut(String command) {
    return 'Antigravity is not signed in on this node, or its sign-in expired. Sign in in a terminal on the node: $command';
  }

  @override
  String get antigravityEndedCommand =>
      'pirc ended a command Antigravity left running: it keeps none between messages.';

  @override
  String get antigravityCutOff =>
      'Antigravity’s answer was cut off at its limit.';

  @override
  String antigravityRefused(String name, String why) {
    return 'pirc refused Antigravity’s $name: $why.';
  }

  @override
  String get antigravityRefusedSettings =>
      'it would change settings Antigravity loads without asking';

  @override
  String get antigravityRefusedUnoffered =>
      'Antigravity conversations do not offer it';

  @override
  String get antigravityRefusedMode =>
      'this workspace’s mode does not allow it';

  @override
  String antigravityUsage(String input, String cached, String output) {
    return 'Antigravity: $input input tokens ($cached from its cache), $output output tokens.';
  }

  @override
  String get linkOpenTitle => 'Open this link?';

  @override
  String get linkOpen => 'Open';

  @override
  String get linkCopy => 'Copy address';

  @override
  String get linkRefusedTitle => 'This link cannot be opened here';

  @override
  String get linkLookalike =>
      'This address has letters that can look like others. Open it only if you know the site.';

  @override
  String get linkFailed =>
      'The browser did not open. You can copy the address.';

  @override
  String get settingsData => 'Data';

  @override
  String get trashTitle => 'Trash';

  @override
  String trashNote(int days) {
    return 'What you delete stays here for $days days and does nothing meanwhile. After that it is removed for good.';
  }

  @override
  String get trashNothing => 'The trash is empty';

  @override
  String trashNothingNote(int days) {
    return 'Work, pots and groups that you delete can be brought back from here for $days days.';
  }

  @override
  String get trashKindWork => 'Work';

  @override
  String get trashKindPot => 'Pot';

  @override
  String get trashKindGroup => 'Group';

  @override
  String trashGoes(String date) {
    return 'removed on $date';
  }

  @override
  String trashWaiting(String host) {
    return 'Being removed. Waiting for the host $host';
  }

  @override
  String get trashWaitingHost => 'Being removed. Waiting for the host';

  @override
  String get trashRemoving => 'Being removed';

  @override
  String get trashFolderKept => 'Its host could not delete the folder';

  @override
  String get trashProblem =>
      'Its host could not remove it yet; pirc tries again';

  @override
  String get trashKeepFolder => 'Keep the folder';

  @override
  String get trashRestore => 'Restore';

  @override
  String trashRestoreNamed(String name) {
    return 'Restore $name';
  }

  @override
  String trashDeleteNamed(String name) {
    return 'Delete $name now';
  }

  @override
  String get trashDelete => 'Delete now';

  @override
  String trashDeleteTitle(String name) {
    return 'Delete $name for good?';
  }

  @override
  String get trashDeleteWorkBody =>
      'Its conversation is removed for good. This cannot be undone.';

  @override
  String get trashDeletePotBody =>
      'Its conversation, memory, personality and settings are removed for good. This cannot be undone.';

  @override
  String get trashDeleteGroupBody =>
      'Its messages are removed for good. This cannot be undone.';

  @override
  String get trashEmpty => 'Empty the trash';

  @override
  String get trashEmptyTitle => 'Empty the trash?';

  @override
  String trashEmptyBody(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count items are',
      one: '1 item is',
    );
    return '$_temp0 removed for good. This cannot be undone.';
  }

  @override
  String trashEmptyFolders(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'The folders of $count works go',
      one: 'The folder of 1 work goes',
    );
    return '$_temp0 too, as you chose.';
  }

  @override
  String get trashEmptyAction => 'Empty';

  @override
  String trashMoved(String name) {
    return '$name is in the trash';
  }

  @override
  String trashRestored(String name) {
    return '$name is back';
  }

  @override
  String trashRestoredPot(String name) {
    return '$name is back and paused';
  }

  @override
  String get trashUnknown =>
      'Not sure this reached the Gateway. Check the trash; it was not sent again.';

  @override
  String get trashFolderToo => 'Delete its folder too';

  @override
  String get trashFolderNote =>
      'The folder goes when the work is removed for good. Otherwise it stays.';

  @override
  String get deleteWorkTrashBody =>
      'It stops at once. You can bring it back from the trash for 30 days.';

  @override
  String get deleteWorkTrashRunBody =>
      'It stops at once, with the scheduled run in it. The task goes on. You can bring it back from the trash for 30 days.';

  @override
  String get groupDeleteTrashBody =>
      'Its replies and waiting messages stop at once. You can bring it back with its messages from the trash for 30 days. The member pots and their works stay.';

  @override
  String get retireDeleteTrashNote =>
      'Delete: it stops at once and stays in the trash for 30 days, with its personality, memory and settings.';

  @override
  String retireDeleteTrashBody(String name) {
    return 'It stops at once. You can bring it back from the trash for 30 days; what you hand over stays with its new owner. Type $name to confirm.';
  }

  @override
  String get retireItemToTrash => 'goes to the trash with it';

  @override
  String retireStopsToTrash(String name) {
    return '$name stops at once and goes to the trash';
  }

  @override
  String retireKeptInTrash(String days) {
    return 'Its conversation, memory, personality and settings, for $days days in the trash';
  }

  @override
  String get retireKeepsGroupMessages =>
      'Its activity and its messages in groups, with its name and look, until your retention removes them';

  @override
  String get activityKindDeletion => 'Deletion';

  @override
  String activityOnDevice(String device) {
    return 'On $device';
  }

  @override
  String activitySayMovedToTrash(String what, String name) {
    String _temp0 = intl.Intl.selectLogic(what, {
      'work': 'Moved the work “$name” to the trash',
      'pot': 'Moved the pot “$name” to the trash',
      'group': 'Moved the group “$name” to the trash',
      'other': 'Moved “$name” to the trash',
    });
    return '$_temp0';
  }

  @override
  String activitySayBroughtBack(String what, String name) {
    String _temp0 = intl.Intl.selectLogic(what, {
      'work': 'Brought back the work “$name”',
      'pot': 'Brought back the pot “$name”',
      'group': 'Brought back the group “$name”',
      'other': 'Brought back “$name”',
    });
    return '$_temp0';
  }

  @override
  String activitySayRemovedForGood(String what) {
    String _temp0 = intl.Intl.selectLogic(what, {
      'work': 'Removed a work from the trash for good',
      'pot': 'Removed a pot from the trash for good',
      'group': 'Removed a group from the trash for good',
      'other': 'Removed something from the trash for good',
    });
    return '$_temp0';
  }

  @override
  String activitySayRemovedByTime(String what) {
    String _temp0 = intl.Intl.selectLogic(what, {
      'work': 'Removed a work whose time in the trash was over',
      'pot': 'Removed a pot whose time in the trash was over',
      'group': 'Removed a group whose time in the trash was over',
      'other': 'Removed something whose time in the trash was over',
    });
    return '$_temp0';
  }

  @override
  String get filesPageTitle => 'Files';

  @override
  String get filesShowAll => 'Show files';

  @override
  String get filesSpace => 'Space for files in Chat';

  @override
  String filesSpaceUsed(String used, String max) {
    return '$used of $max used';
  }

  @override
  String filesSpaceTrash(String size) {
    return '$size of it is in the trash';
  }

  @override
  String get filesSpaceMax => 'At most';

  @override
  String filesSpaceLevel(int percent) {
    return 'More than $percent% of the space for files in Chat is used';
  }

  @override
  String get filesSpaceNothingRemoved =>
      'Nothing is removed by itself. When the space is used up, new files are refused.';

  @override
  String get filesSpaceFull =>
      'The space is used up, so new files are refused. Delete files you no longer need, or allow more.';

  @override
  String get filesSearch => 'Search by name';

  @override
  String get filesPlace => 'Where';

  @override
  String get filesAllChats => 'All chats';

  @override
  String get filesOneChat => 'One chat';

  @override
  String filesInChat(int count, String size) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count files',
      one: '1 file',
    );
    return '$_temp0 · $size';
  }

  @override
  String filesWorkOn(String host) {
    return 'Work on $host';
  }

  @override
  String get filesWorkNote =>
      'Files of Work stay on their host and are deleted with their conversation.';

  @override
  String get filesKind => 'Kind';

  @override
  String get filesKindAll => 'All kinds';

  @override
  String get filesKindImage => 'Pictures';

  @override
  String get filesKindVideo => 'Videos';

  @override
  String get filesKindAudio => 'Audio';

  @override
  String get filesKindOther => 'Documents and others';

  @override
  String get filesOrder => 'Order';

  @override
  String get filesOrderNewest => 'Newest first';

  @override
  String get filesOrderLargest => 'Largest first';

  @override
  String get filesMore => 'Show more';

  @override
  String get filesNone => 'No files yet';

  @override
  String get filesNoneFound => 'No file matches';

  @override
  String fileMenu(String name) {
    return 'More for $name';
  }

  @override
  String get fileShowMessage => 'Go to message';

  @override
  String get fileShowWork => 'Open conversation';

  @override
  String fileDeleteTitle(String name) {
    return 'Delete $name?';
  }

  @override
  String get fileDeleteBody =>
      'Its content is removed and cannot be brought back. The message keeps its name. A copy that a pot was given stays in that pot\'s folder.';

  @override
  String fileDeletedNamed(String name) {
    return '$name was deleted';
  }

  @override
  String get messageNotFound => 'That message is no longer here';
}
