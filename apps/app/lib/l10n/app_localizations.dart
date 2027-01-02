import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_zh.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations)!;
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('zh'),
  ];

  /// No description provided for @appTitle.
  ///
  /// In en, this message translates to:
  /// **'pirc'**
  String get appTitle;

  /// No description provided for @tabChat.
  ///
  /// In en, this message translates to:
  /// **'Chat'**
  String get tabChat;

  /// No description provided for @tabWork.
  ///
  /// In en, this message translates to:
  /// **'Work'**
  String get tabWork;

  /// No description provided for @tabActivity.
  ///
  /// In en, this message translates to:
  /// **'Activity'**
  String get tabActivity;

  /// No description provided for @tabCalendar.
  ///
  /// In en, this message translates to:
  /// **'Calendar'**
  String get tabCalendar;

  /// No description provided for @settings.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get settings;

  /// No description provided for @back.
  ///
  /// In en, this message translates to:
  /// **'Back'**
  String get back;

  /// No description provided for @potCropTitle.
  ///
  /// In en, this message translates to:
  /// **'Adjust image'**
  String get potCropTitle;

  /// No description provided for @potCropHint.
  ///
  /// In en, this message translates to:
  /// **'Drag to move · Pinch or scroll to zoom'**
  String get potCropHint;

  /// No description provided for @potCropHintDragging.
  ///
  /// In en, this message translates to:
  /// **'Release to place'**
  String get potCropHintDragging;

  /// No description provided for @potCropCanvasLabel.
  ///
  /// In en, this message translates to:
  /// **'Drag to move; pinch, scroll or use the slider to zoom'**
  String get potCropCanvasLabel;

  /// No description provided for @potCropZoom.
  ///
  /// In en, this message translates to:
  /// **'Zoom'**
  String get potCropZoom;

  /// No description provided for @potCropBrightness.
  ///
  /// In en, this message translates to:
  /// **'Brightness'**
  String get potCropBrightness;

  /// No description provided for @potCropPreview.
  ///
  /// In en, this message translates to:
  /// **'Preview'**
  String get potCropPreview;

  /// No description provided for @potCropPreviewList.
  ///
  /// In en, this message translates to:
  /// **'48 · List'**
  String get potCropPreviewList;

  /// No description provided for @potCropPreviewDark.
  ///
  /// In en, this message translates to:
  /// **'Dark'**
  String get potCropPreviewDark;

  /// No description provided for @potCropReset.
  ///
  /// In en, this message translates to:
  /// **'Reset'**
  String get potCropReset;

  /// No description provided for @potCropChange.
  ///
  /// In en, this message translates to:
  /// **'Change image'**
  String get potCropChange;

  /// No description provided for @potCropErrorTitle.
  ///
  /// In en, this message translates to:
  /// **'Could not use this picture'**
  String get potCropErrorTitle;

  /// No description provided for @potCropPickFailed.
  ///
  /// In en, this message translates to:
  /// **'The file picker could not open.'**
  String get potCropPickFailed;

  /// No description provided for @potCropPictureNotRead.
  ///
  /// In en, this message translates to:
  /// **'This picture could not be read.'**
  String get potCropPictureNotRead;

  /// No description provided for @potCropPictureTooLarge.
  ///
  /// In en, this message translates to:
  /// **'This picture is too large.'**
  String get potCropPictureTooLarge;

  /// No description provided for @potCropPictureUnsupported.
  ///
  /// In en, this message translates to:
  /// **'Choose a PNG, JPEG or WebP picture.'**
  String get potCropPictureUnsupported;

  /// No description provided for @emptyChat.
  ///
  /// In en, this message translates to:
  /// **'No pots or groups yet'**
  String get emptyChat;

  /// No description provided for @chatOnline.
  ///
  /// In en, this message translates to:
  /// **'Connected'**
  String get chatOnline;

  /// No description provided for @chatNewTooltip.
  ///
  /// In en, this message translates to:
  /// **'New pot or group'**
  String get chatNewTooltip;

  /// No description provided for @searchChat.
  ///
  /// In en, this message translates to:
  /// **'Search pots, groups and messages'**
  String get searchChat;

  /// No description provided for @searchClear.
  ///
  /// In en, this message translates to:
  /// **'Clear search'**
  String get searchClear;

  /// No description provided for @chatFilterUnread.
  ///
  /// In en, this message translates to:
  /// **'Unread'**
  String get chatFilterUnread;

  /// No description provided for @chatFilterPots.
  ///
  /// In en, this message translates to:
  /// **'Pots'**
  String get chatFilterPots;

  /// No description provided for @chatFilterGroups.
  ///
  /// In en, this message translates to:
  /// **'Groups'**
  String get chatFilterGroups;

  /// No description provided for @chatEmptyFilter.
  ///
  /// In en, this message translates to:
  /// **'No chats here.'**
  String get chatEmptyFilter;

  /// No description provided for @chatNoMessages.
  ///
  /// In en, this message translates to:
  /// **'No messages yet'**
  String get chatNoMessages;

  /// No description provided for @chatAuthorYou.
  ///
  /// In en, this message translates to:
  /// **'You'**
  String get chatAuthorYou;

  /// No description provided for @chatPreviewBy.
  ///
  /// In en, this message translates to:
  /// **'{name}: {message}'**
  String chatPreviewBy(String name, String message);

  /// No description provided for @groupMemberCount.
  ///
  /// In en, this message translates to:
  /// **'{count} people'**
  String groupMemberCount(int count);

  /// No description provided for @potPaused.
  ///
  /// In en, this message translates to:
  /// **'Paused'**
  String get potPaused;

  /// No description provided for @potWorking.
  ///
  /// In en, this message translates to:
  /// **'Working'**
  String get potWorking;

  /// No description provided for @potUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Unavailable'**
  String get potUnavailable;

  /// No description provided for @chatDeletedPot.
  ///
  /// In en, this message translates to:
  /// **'Deleted'**
  String get chatDeletedPot;

  /// No description provided for @chatCleanupPending.
  ///
  /// In en, this message translates to:
  /// **'Waiting for the host to clean up'**
  String get chatCleanupPending;

  /// No description provided for @chatNewPot.
  ///
  /// In en, this message translates to:
  /// **'New pot'**
  String get chatNewPot;

  /// No description provided for @chatNewGroup.
  ///
  /// In en, this message translates to:
  /// **'Create group'**
  String get chatNewGroup;

  /// No description provided for @newSheetTitle.
  ///
  /// In en, this message translates to:
  /// **'New'**
  String get newSheetTitle;

  /// No description provided for @newSheetNote.
  ///
  /// In en, this message translates to:
  /// **'New conversations (work) start from the top right of the Work tab.'**
  String get newSheetNote;

  /// No description provided for @newPotDetail.
  ///
  /// In en, this message translates to:
  /// **'Set its name, avatar, personality and what it looks after'**
  String get newPotDetail;

  /// No description provided for @newGroupDetail.
  ///
  /// In en, this message translates to:
  /// **'Bring a few pots together to talk, with one as host'**
  String get newGroupDetail;

  /// No description provided for @newGroupNeedsTwo.
  ///
  /// In en, this message translates to:
  /// **'Create at least two pots first'**
  String get newGroupNeedsTwo;

  /// No description provided for @approvalSheetTitle.
  ///
  /// In en, this message translates to:
  /// **'{pot} wants to use {model}'**
  String approvalSheetTitle(String pot, String model);

  /// No description provided for @approvalRowWork.
  ///
  /// In en, this message translates to:
  /// **'Work'**
  String get approvalRowWork;

  /// No description provided for @approvalRowModel.
  ///
  /// In en, this message translates to:
  /// **'Model'**
  String get approvalRowModel;

  /// No description provided for @approvalRowInstruction.
  ///
  /// In en, this message translates to:
  /// **'Work instruction'**
  String get approvalRowInstruction;

  /// No description provided for @approvalExpandInstruction.
  ///
  /// In en, this message translates to:
  /// **'Expand the instruction before allowing work.'**
  String get approvalExpandInstruction;

  /// No description provided for @approvalInstructionUnavailable.
  ///
  /// In en, this message translates to:
  /// **'The instruction is unavailable. Ask for a new approval before allowing work.'**
  String get approvalInstructionUnavailable;

  /// No description provided for @approvalExpired.
  ///
  /// In en, this message translates to:
  /// **'Approval expired'**
  String get approvalExpired;

  /// No description provided for @approvalRowWhy.
  ///
  /// In en, this message translates to:
  /// **'Why'**
  String get approvalRowWhy;

  /// No description provided for @approvalRowBudget.
  ///
  /// In en, this message translates to:
  /// **'Budget'**
  String get approvalRowBudget;

  /// No description provided for @approvalNotStarted.
  ///
  /// In en, this message translates to:
  /// **'Not started'**
  String get approvalNotStarted;

  /// No description provided for @approvalEstimate.
  ///
  /// In en, this message translates to:
  /// **'Estimated {cost} · {pot} has {left} left this month'**
  String approvalEstimate(String cost, String pot, String left);

  /// No description provided for @approvalEstimateNoLimit.
  ///
  /// In en, this message translates to:
  /// **'Estimated {cost} · no money limit'**
  String approvalEstimateNoLimit(String cost);

  /// No description provided for @approvalNote.
  ///
  /// In en, this message translates to:
  /// **'You set {model} to “Ask you”. Allowing works for this time only; to stop being asked, change it to “Direct” in {pot}\'s settings.'**
  String approvalNote(String model, String pot);

  /// No description provided for @deny.
  ///
  /// In en, this message translates to:
  /// **'Deny'**
  String get deny;

  /// No description provided for @denyWithReason.
  ///
  /// In en, this message translates to:
  /// **'Deny with a reason'**
  String get denyWithReason;

  /// No description provided for @allowOnce.
  ///
  /// In en, this message translates to:
  /// **'Allow once'**
  String get allowOnce;

  /// No description provided for @denyReasonHint.
  ///
  /// In en, this message translates to:
  /// **'Tell {pot} why, for example “Compare once more with Sonnet and list what differs”'**
  String denyReasonHint(String pot);

  /// No description provided for @denyAndSend.
  ///
  /// In en, this message translates to:
  /// **'Deny and send the reason'**
  String get denyAndSend;

  /// No description provided for @answered.
  ///
  /// In en, this message translates to:
  /// **'Answered'**
  String get answered;

  /// No description provided for @answeredAllowedOnce.
  ///
  /// In en, this message translates to:
  /// **'Allowed once'**
  String get answeredAllowedOnce;

  /// No description provided for @answeredUsed.
  ///
  /// In en, this message translates to:
  /// **'Allowed once (used)'**
  String get answeredUsed;

  /// No description provided for @answeredDenied.
  ///
  /// In en, this message translates to:
  /// **'Denied'**
  String get answeredDenied;

  /// No description provided for @answeredDismissed.
  ///
  /// In en, this message translates to:
  /// **'Dismissed'**
  String get answeredDismissed;

  /// No description provided for @answeredDeniedWithReason.
  ///
  /// In en, this message translates to:
  /// **'Denied: {reason}'**
  String answeredDeniedWithReason(String reason);

  /// No description provided for @budgetSheetTitle.
  ///
  /// In en, this message translates to:
  /// **'{pot} asks for more budget'**
  String budgetSheetTitle(String pot);

  /// No description provided for @budgetRowAsk.
  ///
  /// In en, this message translates to:
  /// **'Asks for'**
  String get budgetRowAsk;

  /// No description provided for @budgetMoreMoney.
  ///
  /// In en, this message translates to:
  /// **'{amount} more this month'**
  String budgetMoreMoney(String amount);

  /// No description provided for @budgetMoreTokens.
  ///
  /// In en, this message translates to:
  /// **'{tokens} more tokens today'**
  String budgetMoreTokens(String tokens);

  /// No description provided for @budgetLeftMoney.
  ///
  /// In en, this message translates to:
  /// **'{amount} left this month'**
  String budgetLeftMoney(String amount);

  /// No description provided for @budgetLeftTokens.
  ///
  /// In en, this message translates to:
  /// **'{tokens} tokens left today'**
  String budgetLeftTokens(String tokens);

  /// No description provided for @budgetDismiss.
  ///
  /// In en, this message translates to:
  /// **'Dismiss request'**
  String get budgetDismiss;

  /// No description provided for @budgetNote.
  ///
  /// In en, this message translates to:
  /// **'Approving raises {pot}\'s limit for the current period only.'**
  String budgetNote(String pot);

  /// No description provided for @approve.
  ///
  /// In en, this message translates to:
  /// **'Approve'**
  String get approve;

  /// No description provided for @approveOtherAmount.
  ///
  /// In en, this message translates to:
  /// **'Approve another amount'**
  String get approveOtherAmount;

  /// No description provided for @approveThisAmount.
  ///
  /// In en, this message translates to:
  /// **'Approve this amount'**
  String get approveThisAmount;

  /// No description provided for @budgetAmountMoneyHint.
  ///
  /// In en, this message translates to:
  /// **'Amount in US dollars'**
  String get budgetAmountMoneyHint;

  /// No description provided for @budgetAmountTokensHint.
  ///
  /// In en, this message translates to:
  /// **'Number of tokens'**
  String get budgetAmountTokensHint;

  /// No description provided for @answeredApproved.
  ///
  /// In en, this message translates to:
  /// **'Approved'**
  String get answeredApproved;

  /// No description provided for @answeredApprovedAmount.
  ///
  /// In en, this message translates to:
  /// **'Approved {amount}'**
  String answeredApprovedAmount(String amount);

  /// No description provided for @emptyWork.
  ///
  /// In en, this message translates to:
  /// **'No sessions yet'**
  String get emptyWork;

  /// No description provided for @emptyActivity.
  ///
  /// In en, this message translates to:
  /// **'No activity yet'**
  String get emptyActivity;

  /// No description provided for @emptyCalendar.
  ///
  /// In en, this message translates to:
  /// **'Nothing scheduled'**
  String get emptyCalendar;

  /// No description provided for @nothingOpen.
  ///
  /// In en, this message translates to:
  /// **'Select an item to open it'**
  String get nothingOpen;

  /// No description provided for @language.
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get language;

  /// No description provided for @languageSystem.
  ///
  /// In en, this message translates to:
  /// **'Follow the system'**
  String get languageSystem;

  /// No description provided for @languageEnglish.
  ///
  /// In en, this message translates to:
  /// **'English'**
  String get languageEnglish;

  /// No description provided for @languageTraditionalChinese.
  ///
  /// In en, this message translates to:
  /// **'繁體中文'**
  String get languageTraditionalChinese;

  /// No description provided for @languageLoading.
  ///
  /// In en, this message translates to:
  /// **'Loading Chinese text…'**
  String get languageLoading;

  /// No description provided for @replyLanguageGroup.
  ///
  /// In en, this message translates to:
  /// **'Replies'**
  String get replyLanguageGroup;

  /// No description provided for @replyLanguage.
  ///
  /// In en, this message translates to:
  /// **'Reply language'**
  String get replyLanguage;

  /// No description provided for @replyLanguageRow.
  ///
  /// In en, this message translates to:
  /// **'Write to me in'**
  String get replyLanguageRow;

  /// No description provided for @replyLanguageNote.
  ///
  /// In en, this message translates to:
  /// **'The language pots and agents write to you in, on every device. Pots use it from their next reply, Work from when its agent next starts. Write in another language, or ask for one, and they use that.'**
  String get replyLanguageNote;

  /// No description provided for @replyLanguageElsewhere.
  ///
  /// In en, this message translates to:
  /// **'The app was last set to {language}, on another device. To use the language of this one, choose “Same as the app” again.'**
  String replyLanguageElsewhere(String language);

  /// No description provided for @replyLanguageApp.
  ///
  /// In en, this message translates to:
  /// **'Same as the app'**
  String get replyLanguageApp;

  /// No description provided for @replyLanguageTraditionalChinese.
  ///
  /// In en, this message translates to:
  /// **'Traditional Chinese'**
  String get replyLanguageTraditionalChinese;

  /// No description provided for @replyLanguageEnglish.
  ///
  /// In en, this message translates to:
  /// **'English'**
  String get replyLanguageEnglish;

  /// No description provided for @replyLanguageLoading.
  ///
  /// In en, this message translates to:
  /// **'Loading the setting'**
  String get replyLanguageLoading;

  /// No description provided for @replyLanguageSaving.
  ///
  /// In en, this message translates to:
  /// **'Saving'**
  String get replyLanguageSaving;

  /// No description provided for @replyLanguageLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'This setting could not be read.'**
  String get replyLanguageLoadFailed;

  /// No description provided for @replyLanguageOffline.
  ///
  /// In en, this message translates to:
  /// **'Can be changed when the Gateway is reachable.'**
  String get replyLanguageOffline;

  /// No description provided for @replyLanguageSaveFailed.
  ///
  /// In en, this message translates to:
  /// **'The change was not saved.'**
  String get replyLanguageSaveFailed;

  /// No description provided for @replyLanguageUnknown.
  ///
  /// In en, this message translates to:
  /// **'Not sure the change reached the Gateway. The current setting was read again.'**
  String get replyLanguageUnknown;

  /// No description provided for @compactionGroup.
  ///
  /// In en, this message translates to:
  /// **'Compaction'**
  String get compactionGroup;

  /// No description provided for @compactionPercent.
  ///
  /// In en, this message translates to:
  /// **'Compact automatically at'**
  String get compactionPercent;

  /// No description provided for @compactionPercentValue.
  ///
  /// In en, this message translates to:
  /// **'{percent}%'**
  String compactionPercentValue(int percent);

  /// No description provided for @compactionPercentAutomatic.
  ///
  /// In en, this message translates to:
  /// **'Automatic · {percent}%'**
  String compactionPercentAutomatic(int percent);

  /// No description provided for @compactionPercentAutomaticUnknown.
  ///
  /// In en, this message translates to:
  /// **'Automatic'**
  String get compactionPercentAutomaticUnknown;

  /// No description provided for @compactionPercentUseAutomatic.
  ///
  /// In en, this message translates to:
  /// **'Use automatic'**
  String get compactionPercentUseAutomatic;

  /// No description provided for @compactionPercentTokens.
  ///
  /// In en, this message translates to:
  /// **'Compacts at about {tokens} tokens with {model} ({window} in all).'**
  String compactionPercentTokens(int tokens, String model, int window);

  /// No description provided for @compactionPercentNoModel.
  ///
  /// In en, this message translates to:
  /// **'The number of tokens depends on each conversation\'s model.'**
  String get compactionPercentNoModel;

  /// No description provided for @compactionPercentNote.
  ///
  /// In en, this message translates to:
  /// **'Share of the context window, for every model. Automatic is 80%, or 400,000 tokens when that comes first: models lose track of details in a very long context. Lower costs less, but compacts more often and forgets details; higher remembers more, but every request costs more. Applies when an agent next starts.'**
  String get compactionPercentNote;

  /// No description provided for @compactionPercentLoading.
  ///
  /// In en, this message translates to:
  /// **'Loading the setting'**
  String get compactionPercentLoading;

  /// No description provided for @compactionPercentSaving.
  ///
  /// In en, this message translates to:
  /// **'Saving'**
  String get compactionPercentSaving;

  /// No description provided for @compactionPercentLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'This setting could not be read.'**
  String get compactionPercentLoadFailed;

  /// No description provided for @compactionPercentOffline.
  ///
  /// In en, this message translates to:
  /// **'Can be changed when the Gateway is reachable.'**
  String get compactionPercentOffline;

  /// No description provided for @compactionPercentSaveFailed.
  ///
  /// In en, this message translates to:
  /// **'The change was not saved.'**
  String get compactionPercentSaveFailed;

  /// No description provided for @compactionPercentUnknown.
  ///
  /// In en, this message translates to:
  /// **'Not sure the change reached the Gateway. The current setting was read again.'**
  String get compactionPercentUnknown;

  /// No description provided for @appearance.
  ///
  /// In en, this message translates to:
  /// **'Appearance'**
  String get appearance;

  /// No description provided for @appearanceSystem.
  ///
  /// In en, this message translates to:
  /// **'Follow the system'**
  String get appearanceSystem;

  /// No description provided for @appearanceLight.
  ///
  /// In en, this message translates to:
  /// **'Light'**
  String get appearanceLight;

  /// No description provided for @appearanceDark.
  ///
  /// In en, this message translates to:
  /// **'Dark'**
  String get appearanceDark;

  /// No description provided for @appIcon.
  ///
  /// In en, this message translates to:
  /// **'App icon'**
  String get appIcon;

  /// No description provided for @appIconFollow.
  ///
  /// In en, this message translates to:
  /// **'Follow light and dark'**
  String get appIconFollow;

  /// No description provided for @appIconFollowDetail.
  ///
  /// In en, this message translates to:
  /// **'Show the light icon while the app looks light and the dark icon otherwise. The icon changes when you leave the app.'**
  String get appIconFollowDetail;

  /// No description provided for @appIconFollowDetailAndroid.
  ///
  /// In en, this message translates to:
  /// **'Show the light icon while the app looks light and the dark icon otherwise. The icon changes when you leave the app. Some home screens can lose or move the icon when it changes.'**
  String get appIconFollowDetailAndroid;

  /// No description provided for @appIconDark.
  ///
  /// In en, this message translates to:
  /// **'Dark'**
  String get appIconDark;

  /// No description provided for @appIconLight.
  ///
  /// In en, this message translates to:
  /// **'Light'**
  String get appIconLight;

  /// No description provided for @pairTitle.
  ///
  /// In en, this message translates to:
  /// **'Pair this device'**
  String get pairTitle;

  /// No description provided for @pairChecking.
  ///
  /// In en, this message translates to:
  /// **'Checking…'**
  String get pairChecking;

  /// No description provided for @pairPaired.
  ///
  /// In en, this message translates to:
  /// **'Paired'**
  String get pairPaired;

  /// No description provided for @pairAppTooOld.
  ///
  /// In en, this message translates to:
  /// **'This app is too old for the Gateway. Update the app.'**
  String get pairAppTooOld;

  /// No description provided for @pairUnreachable.
  ///
  /// In en, this message translates to:
  /// **'The Gateway could not be reached.'**
  String get pairUnreachable;

  /// No description provided for @offlineBanner.
  ///
  /// In en, this message translates to:
  /// **'Offline. What you see may be out of date.'**
  String get offlineBanner;

  /// No description provided for @reconnecting.
  ///
  /// In en, this message translates to:
  /// **'Reconnecting…'**
  String get reconnecting;

  /// No description provided for @connNoInternet.
  ///
  /// In en, this message translates to:
  /// **'No internet connection'**
  String get connNoInternet;

  /// No description provided for @connGatewayUnreachable.
  ///
  /// In en, this message translates to:
  /// **'Not connected to the Gateway'**
  String get connGatewayUnreachable;

  /// No description provided for @offlineBannerReason.
  ///
  /// In en, this message translates to:
  /// **'{reason}. What you see may be out of date.'**
  String offlineBannerReason(String reason);

  /// No description provided for @offlineSavedBanner.
  ///
  /// In en, this message translates to:
  /// **'{reason} · showing {time}'**
  String offlineSavedBanner(String reason, String time);

  /// No description provided for @cacheUpdating.
  ///
  /// In en, this message translates to:
  /// **'Updating…'**
  String get cacheUpdating;

  /// No description provided for @sendNotSent.
  ///
  /// In en, this message translates to:
  /// **'Not sent'**
  String get sendNotSent;

  /// No description provided for @sendNotSentReason.
  ///
  /// In en, this message translates to:
  /// **'Not sent · {reason}'**
  String sendNotSentReason(String reason);

  /// No description provided for @sendUncertainDetail.
  ///
  /// In en, this message translates to:
  /// **'Check the conversation before sending again; the draft is kept.'**
  String get sendUncertainDetail;

  /// No description provided for @savedStateWaiting.
  ///
  /// In en, this message translates to:
  /// **'Waiting for the latest state'**
  String get savedStateWaiting;

  /// No description provided for @sharedComputerTitle.
  ///
  /// In en, this message translates to:
  /// **'This is a shared computer, do not keep data on this device'**
  String get sharedComputerTitle;

  /// No description provided for @sharedComputerNote.
  ///
  /// In en, this message translates to:
  /// **'Lists and conversations are kept in memory only and are gone when you close the tab.'**
  String get sharedComputerNote;

  /// No description provided for @listLoading.
  ///
  /// In en, this message translates to:
  /// **'Loading'**
  String get listLoading;

  /// No description provided for @loadingTitle.
  ///
  /// In en, this message translates to:
  /// **'Reconnecting and fetching the latest state…'**
  String get loadingTitle;

  /// No description provided for @loadingNote.
  ///
  /// In en, this message translates to:
  /// **'No buttons are shown until the state is known.'**
  String get loadingNote;

  /// No description provided for @upgradeTitle.
  ///
  /// In en, this message translates to:
  /// **'Update the app'**
  String get upgradeTitle;

  /// No description provided for @upgradeBody.
  ///
  /// In en, this message translates to:
  /// **'This version of the app is too old for your Gateway. Update it to continue.'**
  String get upgradeBody;

  /// No description provided for @signedOutTitle.
  ///
  /// In en, this message translates to:
  /// **'Sign in again'**
  String get signedOutTitle;

  /// No description provided for @signedOutBody.
  ///
  /// In en, this message translates to:
  /// **'Your sign-in has ended. Reload the page to sign in again.'**
  String get signedOutBody;

  /// No description provided for @tokenUnreadableTitle.
  ///
  /// In en, this message translates to:
  /// **'pirc could not read its sign-in'**
  String get tokenUnreadableTitle;

  /// No description provided for @tokenUnreadableBody.
  ///
  /// In en, this message translates to:
  /// **'The sign-in is kept in this device\'s secure storage, which did not give it back. Try again. If it keeps failing, restart the device. Your pairing is kept.'**
  String get tokenUnreadableBody;

  /// No description provided for @tokenUnreadableBodyMac.
  ///
  /// In en, this message translates to:
  /// **'The sign-in is kept in your Mac\'s login keychain, and pirc was not allowed to read it or could not. Try again. If macOS asks for your password, enter it and choose Always Allow. Your pairing is kept.'**
  String get tokenUnreadableBodyMac;

  /// No description provided for @tokenUnreadableAgain.
  ///
  /// In en, this message translates to:
  /// **'It still could not be read.'**
  String get tokenUnreadableAgain;

  /// No description provided for @openDrawer.
  ///
  /// In en, this message translates to:
  /// **'Open the menu'**
  String get openDrawer;

  /// No description provided for @closeDrawer.
  ///
  /// In en, this message translates to:
  /// **'Close the menu'**
  String get closeDrawer;

  /// No description provided for @gatewayConnected.
  ///
  /// In en, this message translates to:
  /// **'Gateway connected'**
  String get gatewayConnected;

  /// No description provided for @hosts.
  ///
  /// In en, this message translates to:
  /// **'Hosts'**
  String get hosts;

  /// No description provided for @hostsFailed.
  ///
  /// In en, this message translates to:
  /// **'The hosts could not be loaded.'**
  String get hostsFailed;

  /// No description provided for @noHosts.
  ///
  /// In en, this message translates to:
  /// **'No host is connected.'**
  String get noHosts;

  /// No description provided for @hostIdle.
  ///
  /// In en, this message translates to:
  /// **'No work running'**
  String get hostIdle;

  /// No description provided for @hostRowTitle.
  ///
  /// In en, this message translates to:
  /// **'pirc · {name}'**
  String hostRowTitle(String name);

  /// No description provided for @hostWorkOffline.
  ///
  /// In en, this message translates to:
  /// **'This machine\'s Work is offline'**
  String get hostWorkOffline;

  /// No description provided for @hostRowOffline.
  ///
  /// In en, this message translates to:
  /// **'Offline'**
  String get hostRowOffline;

  /// No description provided for @hostRemovalsWaiting.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, one{Waiting for the host to put away 1 removed project} other{Waiting for the host to put away {count} removed projects}}'**
  String hostRemovalsWaiting(int count);

  /// No description provided for @hostDuplicate.
  ///
  /// In en, this message translates to:
  /// **'A second machine with this identity was refused. Stop the one you no longer use.'**
  String get hostDuplicate;

  /// No description provided for @potsCannotReply.
  ///
  /// In en, this message translates to:
  /// **'Pots cannot reply right now'**
  String get potsCannotReply;

  /// No description provided for @hostRunning.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 session running} other{{count} sessions running}}'**
  String hostRunning(int count);

  /// No description provided for @switchToLight.
  ///
  /// In en, this message translates to:
  /// **'Switch to light'**
  String get switchToLight;

  /// No description provided for @switchToDark.
  ///
  /// In en, this message translates to:
  /// **'Switch to dark'**
  String get switchToDark;

  /// No description provided for @workSubtitle.
  ///
  /// In en, this message translates to:
  /// **'By project'**
  String get workSubtitle;

  /// No description provided for @searchWork.
  ///
  /// In en, this message translates to:
  /// **'Search work and projects'**
  String get searchWork;

  /// No description provided for @filterAll.
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get filterAll;

  /// No description provided for @filterNeedsYou.
  ///
  /// In en, this message translates to:
  /// **'Needs you'**
  String get filterNeedsYou;

  /// No description provided for @filterRunning.
  ///
  /// In en, this message translates to:
  /// **'Running'**
  String get filterRunning;

  /// No description provided for @filterMine.
  ///
  /// In en, this message translates to:
  /// **'Mine'**
  String get filterMine;

  /// No description provided for @filterPots.
  ///
  /// In en, this message translates to:
  /// **'Opened by pots'**
  String get filterPots;

  /// No description provided for @noteNeedsYou.
  ///
  /// In en, this message translates to:
  /// **'Work that needs your answer, approval or review. Reading it is not handling it: a row leaves only when it is handled.'**
  String get noteNeedsYou;

  /// No description provided for @notePots.
  ///
  /// In en, this message translates to:
  /// **'A pot coordinates the work it opens. You can answer, stop or take it over.'**
  String get notePots;

  /// No description provided for @noteMine.
  ///
  /// In en, this message translates to:
  /// **'Only the work you opened.'**
  String get noteMine;

  /// No description provided for @groupCount.
  ///
  /// In en, this message translates to:
  /// **'{count}'**
  String groupCount(int count);

  /// No description provided for @noProject.
  ///
  /// In en, this message translates to:
  /// **'No project'**
  String get noProject;

  /// No description provided for @fromPot.
  ///
  /// In en, this message translates to:
  /// **'From {name}'**
  String fromPot(String name);

  /// No description provided for @fromYou.
  ///
  /// In en, this message translates to:
  /// **'You'**
  String get fromYou;

  /// No description provided for @stateWaiting.
  ///
  /// In en, this message translates to:
  /// **'Waiting for your answer'**
  String get stateWaiting;

  /// No description provided for @stateRunning.
  ///
  /// In en, this message translates to:
  /// **'Running'**
  String get stateRunning;

  /// No description provided for @stateQueued.
  ///
  /// In en, this message translates to:
  /// **'Queued'**
  String get stateQueued;

  /// No description provided for @stateStopping.
  ///
  /// In en, this message translates to:
  /// **'Stopping…'**
  String get stateStopping;

  /// No description provided for @stateIdle.
  ///
  /// In en, this message translates to:
  /// **'Idle'**
  String get stateIdle;

  /// No description provided for @stateSettled.
  ///
  /// In en, this message translates to:
  /// **'Settled'**
  String get stateSettled;

  /// No description provided for @approvalWaiting.
  ///
  /// In en, this message translates to:
  /// **'Not started · waiting for you to approve {model}'**
  String approvalWaiting(String model);

  /// No description provided for @needsYouPill.
  ///
  /// In en, this message translates to:
  /// **'Needs you'**
  String get needsYouPill;

  /// No description provided for @yesterday.
  ///
  /// In en, this message translates to:
  /// **'Yesterday'**
  String get yesterday;

  /// No description provided for @pinned.
  ///
  /// In en, this message translates to:
  /// **'Pinned'**
  String get pinned;

  /// No description provided for @moreActions.
  ///
  /// In en, this message translates to:
  /// **'More actions'**
  String get moreActions;

  /// No description provided for @actionRename.
  ///
  /// In en, this message translates to:
  /// **'Rename'**
  String get actionRename;

  /// No description provided for @actionPin.
  ///
  /// In en, this message translates to:
  /// **'Pin'**
  String get actionPin;

  /// No description provided for @actionUnpin.
  ///
  /// In en, this message translates to:
  /// **'Unpin'**
  String get actionUnpin;

  /// No description provided for @actionSettle.
  ///
  /// In en, this message translates to:
  /// **'Settle'**
  String get actionSettle;

  /// No description provided for @actionUnsettle.
  ///
  /// In en, this message translates to:
  /// **'Reopen'**
  String get actionUnsettle;

  /// No description provided for @actionDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete…'**
  String get actionDelete;

  /// No description provided for @deleteWorkTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete this work?'**
  String get deleteWorkTitle;

  /// No description provided for @deleteWorkBody.
  ///
  /// In en, this message translates to:
  /// **'Its conversation is deleted. This cannot be undone.'**
  String get deleteWorkBody;

  /// No description provided for @deleteWorkRunBody.
  ///
  /// In en, this message translates to:
  /// **'Its conversation is deleted and the scheduled run in it stops. The task goes on. This cannot be undone.'**
  String get deleteWorkRunBody;

  /// No description provided for @delete.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get delete;

  /// No description provided for @cancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get cancel;

  /// No description provided for @save.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get save;

  /// No description provided for @leaveTitle.
  ///
  /// In en, this message translates to:
  /// **'Save your changes?'**
  String get leaveTitle;

  /// No description provided for @leaveDiscardTitle.
  ///
  /// In en, this message translates to:
  /// **'Discard your changes?'**
  String get leaveDiscardTitle;

  /// No description provided for @leaveBody.
  ///
  /// In en, this message translates to:
  /// **'What you changed here is not saved.'**
  String get leaveBody;

  /// No description provided for @leaveDiscard.
  ///
  /// In en, this message translates to:
  /// **'Discard'**
  String get leaveDiscard;

  /// No description provided for @leaveKeep.
  ///
  /// In en, this message translates to:
  /// **'Keep editing'**
  String get leaveKeep;

  /// No description provided for @actionFailed.
  ///
  /// In en, this message translates to:
  /// **'That did not work: {message}'**
  String actionFailed(String message);

  /// No description provided for @emptyFilter.
  ///
  /// In en, this message translates to:
  /// **'Nothing here.'**
  String get emptyFilter;

  /// No description provided for @listFailed.
  ///
  /// In en, this message translates to:
  /// **'The list could not be loaded.'**
  String get listFailed;

  /// No description provided for @retry.
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get retry;

  /// No description provided for @newConversation.
  ///
  /// In en, this message translates to:
  /// **'New conversation'**
  String get newConversation;

  /// No description provided for @questionWaits.
  ///
  /// In en, this message translates to:
  /// **'A question waits for you'**
  String get questionWaits;

  /// No description provided for @newContent.
  ///
  /// In en, this message translates to:
  /// **'New content'**
  String get newContent;

  /// No description provided for @turnFailed.
  ///
  /// In en, this message translates to:
  /// **'This turn failed.'**
  String get turnFailed;

  /// No description provided for @turnInterrupted.
  ///
  /// In en, this message translates to:
  /// **'Interrupted.'**
  String get turnInterrupted;

  /// No description provided for @turnStopped.
  ///
  /// In en, this message translates to:
  /// **'Stopped.'**
  String get turnStopped;

  /// No description provided for @toolSteps.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 tool step} other{{count} tool steps}}'**
  String toolSteps(int count);

  /// No description provided for @toolFailures.
  ///
  /// In en, this message translates to:
  /// **'{count} failed'**
  String toolFailures(int count);

  /// No description provided for @stepFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed'**
  String get stepFailed;

  /// No description provided for @stepDone.
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get stepDone;

  /// No description provided for @sessionDeleted.
  ///
  /// In en, this message translates to:
  /// **'This work was deleted.'**
  String get sessionDeleted;

  /// No description provided for @sessionFailed.
  ///
  /// In en, this message translates to:
  /// **'This work could not be loaded.'**
  String get sessionFailed;

  /// No description provided for @conversationStale.
  ///
  /// In en, this message translates to:
  /// **'Not up to date. Trying again.'**
  String get conversationStale;

  /// No description provided for @partialOutputLost.
  ///
  /// In en, this message translates to:
  /// **'Some output was lost while reconnecting.'**
  String get partialOutputLost;

  /// No description provided for @transcriptMissing.
  ///
  /// In en, this message translates to:
  /// **'The transcript of this conversation is missing: {path}. Nothing is written until you continue.'**
  String transcriptMissing(String path);

  /// No description provided for @transcriptContinue.
  ///
  /// In en, this message translates to:
  /// **'Continue without the history'**
  String get transcriptContinue;

  /// No description provided for @transcriptContinueFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not continue. Try again.'**
  String get transcriptContinueFailed;

  /// No description provided for @controlledElsewhere.
  ///
  /// In en, this message translates to:
  /// **'Controlled by another device'**
  String get controlledElsewhere;

  /// No description provided for @controlledByName.
  ///
  /// In en, this message translates to:
  /// **'Controlled by {name}'**
  String controlledByName(String name);

  /// No description provided for @continuedOn.
  ///
  /// In en, this message translates to:
  /// **'Continued on {name}'**
  String continuedOn(String name);

  /// No description provided for @takeoverConfirm.
  ///
  /// In en, this message translates to:
  /// **'{name} was just working here. Send anyway?'**
  String takeoverConfirm(String name);

  /// No description provided for @anotherDevice.
  ///
  /// In en, this message translates to:
  /// **'Another device'**
  String get anotherDevice;

  /// No description provided for @takeControl.
  ///
  /// In en, this message translates to:
  /// **'Take control'**
  String get takeControl;

  /// No description provided for @dockGoal.
  ///
  /// In en, this message translates to:
  /// **'Goal'**
  String get dockGoal;

  /// No description provided for @dockTodo.
  ///
  /// In en, this message translates to:
  /// **'Tasks'**
  String get dockTodo;

  /// No description provided for @dockQueue.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 queued message} other{{count} queued messages}}'**
  String dockQueue(int count);

  /// No description provided for @queueSendNow.
  ///
  /// In en, this message translates to:
  /// **'Send now'**
  String get queueSendNow;

  /// No description provided for @queueRemove.
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get queueRemove;

  /// No description provided for @queueClear.
  ///
  /// In en, this message translates to:
  /// **'Clear queue'**
  String get queueClear;

  /// No description provided for @dockNotSent.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 message not sent} other{{count} messages not sent}}'**
  String dockNotSent(int count);

  /// No description provided for @notSentPutBack.
  ///
  /// In en, this message translates to:
  /// **'Put back'**
  String get notSentPutBack;

  /// No description provided for @whenSteer.
  ///
  /// In en, this message translates to:
  /// **'Steer'**
  String get whenSteer;

  /// No description provided for @whenQueue.
  ///
  /// In en, this message translates to:
  /// **'Queue'**
  String get whenQueue;

  /// No description provided for @sendSteerAction.
  ///
  /// In en, this message translates to:
  /// **'Send as steer'**
  String get sendSteerAction;

  /// No description provided for @sendQueueAction.
  ///
  /// In en, this message translates to:
  /// **'Send to queue'**
  String get sendQueueAction;

  /// No description provided for @sendChoiceHint.
  ///
  /// In en, this message translates to:
  /// **'Drag up to Steer or Queue, then release. Shift+F10 opens the choices.'**
  String get sendChoiceHint;

  /// No description provided for @thinkingOff.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get thinkingOff;

  /// No description provided for @thinkingMinimal.
  ///
  /// In en, this message translates to:
  /// **'Minimal'**
  String get thinkingMinimal;

  /// No description provided for @thinkingLow.
  ///
  /// In en, this message translates to:
  /// **'Low'**
  String get thinkingLow;

  /// No description provided for @thinkingMedium.
  ///
  /// In en, this message translates to:
  /// **'Medium'**
  String get thinkingMedium;

  /// No description provided for @thinkingHigh.
  ///
  /// In en, this message translates to:
  /// **'High'**
  String get thinkingHigh;

  /// No description provided for @thinkingXhigh.
  ///
  /// In en, this message translates to:
  /// **'Extra high'**
  String get thinkingXhigh;

  /// No description provided for @thinkingMax.
  ///
  /// In en, this message translates to:
  /// **'Max'**
  String get thinkingMax;

  /// No description provided for @thinkingDefault.
  ///
  /// In en, this message translates to:
  /// **'Default thinking'**
  String get thinkingDefault;

  /// No description provided for @modelRow.
  ///
  /// In en, this message translates to:
  /// **'Model'**
  String get modelRow;

  /// No description provided for @thinkingRow.
  ///
  /// In en, this message translates to:
  /// **'Thinking'**
  String get thinkingRow;

  /// No description provided for @modelDefault.
  ///
  /// In en, this message translates to:
  /// **'Default model'**
  String get modelDefault;

  /// No description provided for @modelSignInRemoved.
  ///
  /// In en, this message translates to:
  /// **'Claude subscription sign-in was removed from pirc, so you can no longer use {models}. Choose another model.'**
  String modelSignInRemoved(String models);

  /// No description provided for @modelNoLongerAvailable.
  ///
  /// In en, this message translates to:
  /// **'Unavailable: {model}'**
  String modelNoLongerAvailable(String model);

  /// No description provided for @modelNotConnected.
  ///
  /// In en, this message translates to:
  /// **'Not connected: {model}'**
  String modelNotConnected(String model);

  /// No description provided for @modelDropped.
  ///
  /// In en, this message translates to:
  /// **'The Gateway no longer serves {models}. Choose another model.'**
  String modelDropped(String models);

  /// No description provided for @modelProviderOff.
  ///
  /// In en, this message translates to:
  /// **'{provider} is signed out or no longer set up, so you cannot use {models}. Sign in or set it up again in Settings, or choose another model.'**
  String modelProviderOff(String provider, String models);

  /// No description provided for @thinkingUnsupported.
  ///
  /// In en, this message translates to:
  /// **'This model has no thinking levels'**
  String get thinkingUnsupported;

  /// No description provided for @composerLocked.
  ///
  /// In en, this message translates to:
  /// **'Take over to send messages'**
  String get composerLocked;

  /// No description provided for @composerChecking.
  ///
  /// In en, this message translates to:
  /// **'Reading the latest state…'**
  String get composerChecking;

  /// No description provided for @composerReadOnly.
  ///
  /// In en, this message translates to:
  /// **'Another device controls this work'**
  String get composerReadOnly;

  /// No description provided for @composerOffline.
  ///
  /// In en, this message translates to:
  /// **'Offline. Your draft is kept.'**
  String get composerOffline;

  /// No description provided for @composerHint.
  ///
  /// In en, this message translates to:
  /// **'Message…'**
  String get composerHint;

  /// No description provided for @expandDraft.
  ///
  /// In en, this message translates to:
  /// **'Expand draft'**
  String get expandDraft;

  /// No description provided for @commandRejected.
  ///
  /// In en, this message translates to:
  /// **'The work refused this message.'**
  String get commandRejected;

  /// No description provided for @refusedBecause.
  ///
  /// In en, this message translates to:
  /// **'The work refused this message: {reason}'**
  String refusedBecause(String reason);

  /// No description provided for @refusedHostOffline.
  ///
  /// In en, this message translates to:
  /// **'The host is offline, so the message was not sent.'**
  String get refusedHostOffline;

  /// No description provided for @refusedAuthority.
  ///
  /// In en, this message translates to:
  /// **'pirc could not confirm this device\'s control, so the agent did not get the message.'**
  String get refusedAuthority;

  /// No description provided for @refusedSettings.
  ///
  /// In en, this message translates to:
  /// **'The model settings were refused, so the message was not sent.'**
  String get refusedSettings;

  /// No description provided for @refusedGatewayRestart.
  ///
  /// In en, this message translates to:
  /// **'The Gateway restarted before it could pass the message on.'**
  String get refusedGatewayRestart;

  /// No description provided for @refusedControlMoved.
  ///
  /// In en, this message translates to:
  /// **'Another device took control, so the message was not sent.'**
  String get refusedControlMoved;

  /// No description provided for @refusedModel.
  ///
  /// In en, this message translates to:
  /// **'The selected model is unavailable.'**
  String get refusedModel;

  /// No description provided for @refusedFirstPending.
  ///
  /// In en, this message translates to:
  /// **'The first message of this conversation has not been sent. Send it again or discard it first.'**
  String get refusedFirstPending;

  /// No description provided for @staleEnvironment.
  ///
  /// In en, this message translates to:
  /// **'The work\'s environment changed. Your draft is kept.'**
  String get staleEnvironment;

  /// No description provided for @attach.
  ///
  /// In en, this message translates to:
  /// **'Attach files'**
  String get attach;

  /// No description provided for @stopWork.
  ///
  /// In en, this message translates to:
  /// **'Stop this work'**
  String get stopWork;

  /// No description provided for @send.
  ///
  /// In en, this message translates to:
  /// **'Send'**
  String get send;

  /// No description provided for @notSureArrived.
  ///
  /// In en, this message translates to:
  /// **'Not sure it arrived'**
  String get notSureArrived;

  /// No description provided for @checkStatus.
  ///
  /// In en, this message translates to:
  /// **'Check status'**
  String get checkStatus;

  /// No description provided for @removeAttachment.
  ///
  /// In en, this message translates to:
  /// **'Remove {name}'**
  String removeAttachment(String name);

  /// No description provided for @composerRestoreBlocked.
  ///
  /// In en, this message translates to:
  /// **'Clear the draft and attachments to restore this message.'**
  String get composerRestoreBlocked;

  /// No description provided for @pickWorkspace.
  ///
  /// In en, this message translates to:
  /// **'Choose a project'**
  String get pickWorkspace;

  /// No description provided for @firstSending.
  ///
  /// In en, this message translates to:
  /// **'Sending…'**
  String get firstSending;

  /// No description provided for @firstRefused.
  ///
  /// In en, this message translates to:
  /// **'The first message was refused.'**
  String get firstRefused;

  /// No description provided for @sendAgain.
  ///
  /// In en, this message translates to:
  /// **'Send again'**
  String get sendAgain;

  /// No description provided for @firstNotSent.
  ///
  /// In en, this message translates to:
  /// **'Not sent.'**
  String get firstNotSent;

  /// No description provided for @uploadingProgress.
  ///
  /// In en, this message translates to:
  /// **'Uploading {name}: {percent}%'**
  String uploadingProgress(String name, int percent);

  /// No description provided for @rowNotSent.
  ///
  /// In en, this message translates to:
  /// **'Not sent'**
  String get rowNotSent;

  /// No description provided for @takingControl.
  ///
  /// In en, this message translates to:
  /// **'Taking control…'**
  String get takingControl;

  /// No description provided for @noControlNotSent.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t take control of this conversation. Your message was not sent.'**
  String get noControlNotSent;

  /// No description provided for @heldNotSent.
  ///
  /// In en, this message translates to:
  /// **'{name} controls this conversation. Your message was not sent.'**
  String heldNotSent(String name);

  /// No description provided for @firstEarlierHeld.
  ///
  /// In en, this message translates to:
  /// **'The Gateway may still hold the earlier message, so the changed one was not sent.'**
  String get firstEarlierHeld;

  /// No description provided for @firstStartAnother.
  ///
  /// In en, this message translates to:
  /// **'Start another conversation'**
  String get firstStartAnother;

  /// No description provided for @firstEdit.
  ///
  /// In en, this message translates to:
  /// **'Edit message'**
  String get firstEdit;

  /// No description provided for @firstDiscard.
  ///
  /// In en, this message translates to:
  /// **'Discard'**
  String get firstDiscard;

  /// No description provided for @firstDiscardTitle.
  ///
  /// In en, this message translates to:
  /// **'Discard this message?'**
  String get firstDiscardTitle;

  /// No description provided for @firstDiscardBody.
  ///
  /// In en, this message translates to:
  /// **'The message was not sent. Its conversation is deleted.'**
  String get firstDiscardBody;

  /// No description provided for @newConversationEmpty.
  ///
  /// In en, this message translates to:
  /// **'Choose a project and write the first message.'**
  String get newConversationEmpty;

  /// No description provided for @noWorkspaces.
  ///
  /// In en, this message translates to:
  /// **'No projects yet.'**
  String get noWorkspaces;

  /// No description provided for @hostOffline.
  ///
  /// In en, this message translates to:
  /// **'{host} · offline'**
  String hostOffline(String host);

  /// No description provided for @workspaceHostOffline.
  ///
  /// In en, this message translates to:
  /// **'Its host is offline'**
  String get workspaceHostOffline;

  /// No description provided for @workspaceUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Its mode is not available on this Gateway'**
  String get workspaceUnavailable;

  /// No description provided for @handledElsewhere.
  ///
  /// In en, this message translates to:
  /// **'{title} · handled on another device'**
  String handledElsewhere(String title);

  /// No description provided for @answeredOn.
  ///
  /// In en, this message translates to:
  /// **'Answered on {name} · {time}'**
  String answeredOn(String name, String time);

  /// No description provided for @answeredOnName.
  ///
  /// In en, this message translates to:
  /// **'Answered on {name}'**
  String answeredOnName(String name);

  /// No description provided for @approvedOn.
  ///
  /// In en, this message translates to:
  /// **'Approved on {name}'**
  String approvedOn(String name);

  /// No description provided for @declinedOn.
  ///
  /// In en, this message translates to:
  /// **'Declined on {name}'**
  String declinedOn(String name);

  /// No description provided for @questionAnswered.
  ///
  /// In en, this message translates to:
  /// **'Answered'**
  String get questionAnswered;

  /// No description provided for @questionOther.
  ///
  /// In en, this message translates to:
  /// **'Other (type your own answer)'**
  String get questionOther;

  /// No description provided for @sessionUntitled.
  ///
  /// In en, this message translates to:
  /// **'New session'**
  String get sessionUntitled;

  /// No description provided for @approvalAutoModeTitle.
  ///
  /// In en, this message translates to:
  /// **'Auto mode: allow a potentially dangerous action?'**
  String get approvalAutoModeTitle;

  /// No description provided for @approvalReadOnlyTitle.
  ///
  /// In en, this message translates to:
  /// **'Read-only mode: allow this action?'**
  String get approvalReadOnlyTitle;

  /// No description provided for @approvalMessage.
  ///
  /// In en, this message translates to:
  /// **'{label} ({tool}, in {place}):\n\n{text}\n\nReason: {reason}'**
  String approvalMessage(
    String label,
    String tool,
    String place,
    String text,
    String reason,
  );

  /// No description provided for @approvalLabelFileChange.
  ///
  /// In en, this message translates to:
  /// **'File change'**
  String get approvalLabelFileChange;

  /// No description provided for @approvalLabelInput.
  ///
  /// In en, this message translates to:
  /// **'Input'**
  String get approvalLabelInput;

  /// No description provided for @approvalLabelScript.
  ///
  /// In en, this message translates to:
  /// **'Script'**
  String get approvalLabelScript;

  /// No description provided for @approvalLabelCommand.
  ///
  /// In en, this message translates to:
  /// **'Command'**
  String get approvalLabelCommand;

  /// No description provided for @confirmMemoryAdd.
  ///
  /// In en, this message translates to:
  /// **'Add USER memory?'**
  String get confirmMemoryAdd;

  /// No description provided for @confirmMemoryReplace.
  ///
  /// In en, this message translates to:
  /// **'Replace USER memory?'**
  String get confirmMemoryReplace;

  /// No description provided for @confirmMemoryRemove.
  ///
  /// In en, this message translates to:
  /// **'Remove USER memory?'**
  String get confirmMemoryRemove;

  /// No description provided for @confirmMemoryChange.
  ///
  /// In en, this message translates to:
  /// **'Change USER memory?'**
  String get confirmMemoryChange;

  /// No description provided for @confirmScheduleCreate.
  ///
  /// In en, this message translates to:
  /// **'Schedule this task?'**
  String get confirmScheduleCreate;

  /// No description provided for @confirmScheduleChange.
  ///
  /// In en, this message translates to:
  /// **'Change the schedule “{title}”?'**
  String confirmScheduleChange(String title);

  /// No description provided for @confirmScheduleDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete the schedule “{title}”?'**
  String confirmScheduleDelete(String title);

  /// No description provided for @confirmScheduleButton.
  ///
  /// In en, this message translates to:
  /// **'Schedule'**
  String get confirmScheduleButton;

  /// No description provided for @confirmKeepButton.
  ///
  /// In en, this message translates to:
  /// **'Keep it'**
  String get confirmKeepButton;

  /// No description provided for @confirmDeclineButton.
  ///
  /// In en, this message translates to:
  /// **'Don\'t'**
  String get confirmDeclineButton;

  /// No description provided for @confirmEventCreate.
  ///
  /// In en, this message translates to:
  /// **'Create this event?'**
  String get confirmEventCreate;

  /// No description provided for @confirmEventUpdate.
  ///
  /// In en, this message translates to:
  /// **'Save these event changes?'**
  String get confirmEventUpdate;

  /// No description provided for @confirmEventDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete this event?'**
  String get confirmEventDelete;

  /// No description provided for @confirmEventReview.
  ///
  /// In en, this message translates to:
  /// **'Review this calendar change?'**
  String get confirmEventReview;

  /// No description provided for @confirmGoalReplace.
  ///
  /// In en, this message translates to:
  /// **'Replace goal'**
  String get confirmGoalReplace;

  /// No description provided for @confirmGoalReplaceMessage.
  ///
  /// In en, this message translates to:
  /// **'Replace the goal \"{goal}\"?'**
  String confirmGoalReplaceMessage(String goal);

  /// No description provided for @confirmGoalClear.
  ///
  /// In en, this message translates to:
  /// **'Clear goal'**
  String get confirmGoalClear;

  /// No description provided for @confirmGoalClearMessage.
  ///
  /// In en, this message translates to:
  /// **'Remove the session goal?'**
  String get confirmGoalClearMessage;

  /// No description provided for @confirmTodosClear.
  ///
  /// In en, this message translates to:
  /// **'Clear todos'**
  String get confirmTodosClear;

  /// No description provided for @confirmFolderAdd.
  ///
  /// In en, this message translates to:
  /// **'Add this folder to the conversation?'**
  String get confirmFolderAdd;

  /// No description provided for @confirmFolderAddRead.
  ///
  /// In en, this message translates to:
  /// **'The agent asks to read the files in {folder}'**
  String confirmFolderAddRead(String folder);

  /// No description provided for @confirmFolderAddWrite.
  ///
  /// In en, this message translates to:
  /// **'The agent asks to read and change the files in {folder}'**
  String confirmFolderAddWrite(String folder);

  /// No description provided for @confirmFolderAddReason.
  ///
  /// In en, this message translates to:
  /// **'Reason: {reason}'**
  String confirmFolderAddReason(String reason);

  /// No description provided for @confirmFolderAddNote.
  ///
  /// In en, this message translates to:
  /// **'It opens with your next message. You can remove it in the conversation at any time.'**
  String get confirmFolderAddNote;

  /// No description provided for @confirmTodosClearMessage.
  ///
  /// In en, this message translates to:
  /// **'Delete all current todo items?'**
  String get confirmTodosClearMessage;

  /// No description provided for @confirmBrowserTakeOver.
  ///
  /// In en, this message translates to:
  /// **'Take over the browser'**
  String get confirmBrowserTakeOver;

  /// No description provided for @confirmBrowserTakeOverMessage.
  ///
  /// In en, this message translates to:
  /// **'Open the Browser tab in the side panel and press \"Take over\". When finished, press \"Return control\" there, or confirm here.'**
  String get confirmBrowserTakeOverMessage;

  /// No description provided for @cardMemoryCurrent.
  ///
  /// In en, this message translates to:
  /// **'Current memory ({id}):'**
  String cardMemoryCurrent(String id);

  /// No description provided for @cardMemoryForgotten.
  ///
  /// In en, this message translates to:
  /// **'(forgotten)'**
  String get cardMemoryForgotten;

  /// No description provided for @cardMemoryProposed.
  ///
  /// In en, this message translates to:
  /// **'Proposed memory:'**
  String get cardMemoryProposed;

  /// No description provided for @cardMemoryQuote.
  ///
  /// In en, this message translates to:
  /// **'Your words:'**
  String get cardMemoryQuote;

  /// No description provided for @cardMemoryNote.
  ///
  /// In en, this message translates to:
  /// **'Your decision is saved immediately. The assistant will see it on its next turn. USER applies to new chats and coding sessions on every node.'**
  String get cardMemoryNote;

  /// No description provided for @cardEventProposed.
  ///
  /// In en, this message translates to:
  /// **'Proposed event: {title}'**
  String cardEventProposed(String title);

  /// No description provided for @cardEventCurrent.
  ///
  /// In en, this message translates to:
  /// **'Current event:'**
  String get cardEventCurrent;

  /// No description provided for @cardEventAfter.
  ///
  /// In en, this message translates to:
  /// **'After approval:'**
  String get cardEventAfter;

  /// No description provided for @cardEventWhen.
  ///
  /// In en, this message translates to:
  /// **'When: {start} → {end} ({zone})'**
  String cardEventWhen(String start, String end, String zone);

  /// No description provided for @cardEventWhenAllDay.
  ///
  /// In en, this message translates to:
  /// **'When: {start} → {end} ({zone}), all day'**
  String cardEventWhenAllDay(String start, String end, String zone);

  /// No description provided for @cardEventRepeats.
  ///
  /// In en, this message translates to:
  /// **'Repeats: {rule}'**
  String cardEventRepeats(String rule);

  /// No description provided for @cardEveryDays.
  ///
  /// In en, this message translates to:
  /// **'Every {count} days'**
  String cardEveryDays(int count);

  /// No description provided for @cardEveryWeeks.
  ///
  /// In en, this message translates to:
  /// **'Every {count} weeks'**
  String cardEveryWeeks(int count);

  /// No description provided for @cardEveryMonths.
  ///
  /// In en, this message translates to:
  /// **'Every {count} months'**
  String cardEveryMonths(int count);

  /// No description provided for @cardEveryYears.
  ///
  /// In en, this message translates to:
  /// **'Every {count} years'**
  String cardEveryYears(int count);

  /// No description provided for @cardRepeatOn.
  ///
  /// In en, this message translates to:
  /// **'on {days}'**
  String cardRepeatOn(String days);

  /// No description provided for @cardRepeatUntil.
  ///
  /// In en, this message translates to:
  /// **'until {date}'**
  String cardRepeatUntil(String date);

  /// No description provided for @cardRepeatCount.
  ///
  /// In en, this message translates to:
  /// **'{count} times'**
  String cardRepeatCount(int count);

  /// No description provided for @cardListSeparator.
  ///
  /// In en, this message translates to:
  /// **', '**
  String get cardListSeparator;

  /// No description provided for @cardClauseSeparator.
  ///
  /// In en, this message translates to:
  /// **', '**
  String get cardClauseSeparator;

  /// No description provided for @cardEventReminders.
  ///
  /// In en, this message translates to:
  /// **'Reminders: {minutes} minutes before'**
  String cardEventReminders(String minutes);

  /// No description provided for @cardEventLocation.
  ///
  /// In en, this message translates to:
  /// **'Location: {location}'**
  String cardEventLocation(String location);

  /// No description provided for @cardEventDescription.
  ///
  /// In en, this message translates to:
  /// **'Description: {description}'**
  String cardEventDescription(String description);

  /// No description provided for @cardEditScope.
  ///
  /// In en, this message translates to:
  /// **'Edit scope: {scope}'**
  String cardEditScope(String scope);

  /// No description provided for @cardDeleteScope.
  ///
  /// In en, this message translates to:
  /// **'Delete scope: {scope}'**
  String cardDeleteScope(String scope);

  /// No description provided for @cardScopeOccurrence.
  ///
  /// In en, this message translates to:
  /// **'this occurrence only'**
  String get cardScopeOccurrence;

  /// No description provided for @cardScopeFollowing.
  ///
  /// In en, this message translates to:
  /// **'this and following occurrences'**
  String get cardScopeFollowing;

  /// No description provided for @cardScopeSeries.
  ///
  /// In en, this message translates to:
  /// **'the whole series'**
  String get cardScopeSeries;

  /// No description provided for @cardScheduleWorkspace.
  ///
  /// In en, this message translates to:
  /// **'{name} on {host}'**
  String cardScheduleWorkspace(String name, String host);

  /// No description provided for @cardScheduleWhere.
  ///
  /// In en, this message translates to:
  /// **'Where: {place}'**
  String cardScheduleWhere(String place);

  /// No description provided for @cardScheduleWhereNew.
  ///
  /// In en, this message translates to:
  /// **'Where: {place} (a new session each run)'**
  String cardScheduleWhereNew(String place);

  /// No description provided for @cardScheduleCron.
  ///
  /// In en, this message translates to:
  /// **'cron \"{expression}\" ({zone})'**
  String cardScheduleCron(String expression, String zone);

  /// No description provided for @cardScheduleOnce.
  ///
  /// In en, this message translates to:
  /// **'once at {time} ({zone})'**
  String cardScheduleOnce(String time, String zone);

  /// No description provided for @cardScheduleWhen.
  ///
  /// In en, this message translates to:
  /// **'When: {when}'**
  String cardScheduleWhen(String when);

  /// No description provided for @cardScheduleNext.
  ///
  /// In en, this message translates to:
  /// **'When: {when}; next {time} ({zone})'**
  String cardScheduleNext(String when, String time, String zone);

  /// No description provided for @cardScheduleModel.
  ///
  /// In en, this message translates to:
  /// **'Model: {model}'**
  String cardScheduleModel(String model);

  /// No description provided for @cardScheduleModelThinking.
  ///
  /// In en, this message translates to:
  /// **'Model: {model}, thinking {thinking}'**
  String cardScheduleModelThinking(String model, String thinking);

  /// No description provided for @cardScheduleModelDefault.
  ///
  /// In en, this message translates to:
  /// **'default'**
  String get cardScheduleModelDefault;

  /// No description provided for @cardScheduleNotifyNone.
  ///
  /// In en, this message translates to:
  /// **'Notifications: none'**
  String get cardScheduleNotifyNone;

  /// No description provided for @cardScheduleNotifyNeedsYou.
  ///
  /// In en, this message translates to:
  /// **'Notifications: only when it needs you'**
  String get cardScheduleNotifyNeedsYou;

  /// No description provided for @cardScheduleDeletes.
  ///
  /// In en, this message translates to:
  /// **'The schedule and its run history are deleted; run sessions stay.'**
  String get cardScheduleDeletes;

  /// No description provided for @agentProjectUntrusted.
  ///
  /// In en, this message translates to:
  /// **'This workspace\'s .pirc/config.json sets hooks, env, allowedPaths or defaultModel; they were ignored because the workspace is not trusted (or they changed since it was trusted). Review and trust them in the workspace\'s Settings.'**
  String get agentProjectUntrusted;

  /// No description provided for @agentIgnoredModel.
  ///
  /// In en, this message translates to:
  /// **' The ignored defaultModel is {model}.'**
  String agentIgnoredModel(String model);

  /// No description provided for @agentAutoModeRetired.
  ///
  /// In en, this message translates to:
  /// **'features.autoMode.enabled is retired: set features.autoMode.mode to \"read-only\", \"auto\" or \"full-access\" instead. Until then enabled: false means full-access (no approval checks) and enabled: true means auto.'**
  String get agentAutoModeRetired;

  /// No description provided for @agentNotFeature.
  ///
  /// In en, this message translates to:
  /// **'features.{name} is not a feature and is ignored.'**
  String agentNotFeature(String name);

  /// No description provided for @agentNotSetting.
  ///
  /// In en, this message translates to:
  /// **'features.autoMode.{name} is not a setting and is ignored.'**
  String agentNotSetting(String name);

  /// No description provided for @agentSettingInvalid.
  ///
  /// In en, this message translates to:
  /// **'features.autoMode.{name} is not valid; {used}.'**
  String agentSettingInvalid(String name, String used);

  /// No description provided for @agentUsesReadOnly.
  ///
  /// In en, this message translates to:
  /// **'read-only is used'**
  String get agentUsesReadOnly;

  /// No description provided for @agentUsesFalse.
  ///
  /// In en, this message translates to:
  /// **'false is used'**
  String get agentUsesFalse;

  /// No description provided for @agentUsesDefault.
  ///
  /// In en, this message translates to:
  /// **'the default is used'**
  String get agentUsesDefault;

  /// No description provided for @agentUsesText.
  ///
  /// In en, this message translates to:
  /// **'entries that are not text are ignored'**
  String get agentUsesText;

  /// No description provided for @agentAutoModeObject.
  ///
  /// In en, this message translates to:
  /// **'features.autoMode must be an object; until it is corrected the approval mode is read-only.'**
  String get agentAutoModeObject;

  /// No description provided for @agentFeatureBool.
  ///
  /// In en, this message translates to:
  /// **'features.{name}.enabled must be true or false; {name} is off until it is corrected.'**
  String agentFeatureBool(String name);

  /// No description provided for @agentFeatureObject.
  ///
  /// In en, this message translates to:
  /// **'features.{name} must be an object; {name} is off until it is corrected.'**
  String agentFeatureObject(String name);

  /// No description provided for @agentMemoryConfig.
  ///
  /// In en, this message translates to:
  /// **'Workspace memory configuration: {summary} {fields} Fix features.workspaceMemory in the node config.json and restart the agent.'**
  String agentMemoryConfig(String summary, String fields);

  /// No description provided for @agentMemoryUnknown.
  ///
  /// In en, this message translates to:
  /// **'unknown fields were ignored; valid settings remain in effect.'**
  String get agentMemoryUnknown;

  /// No description provided for @agentMemoryInvalid.
  ///
  /// In en, this message translates to:
  /// **'invalid fields use defaults or fail closed; valid settings remain in effect.'**
  String get agentMemoryInvalid;

  /// No description provided for @agentField.
  ///
  /// In en, this message translates to:
  /// **'{field}: {problem}'**
  String agentField(String field, String problem);

  /// No description provided for @agentFieldUnknown.
  ///
  /// In en, this message translates to:
  /// **'unknown field (ignored)'**
  String get agentFieldUnknown;

  /// No description provided for @agentFieldOption.
  ///
  /// In en, this message translates to:
  /// **'expected a supported option'**
  String get agentFieldOption;

  /// No description provided for @agentFieldType.
  ///
  /// In en, this message translates to:
  /// **'expected {type}'**
  String agentFieldType(String type);

  /// No description provided for @agentFieldAtLeast.
  ///
  /// In en, this message translates to:
  /// **'must be at least {value}'**
  String agentFieldAtLeast(String value);

  /// No description provided for @agentFieldOver.
  ///
  /// In en, this message translates to:
  /// **'must be greater than {value}'**
  String agentFieldOver(String value);

  /// No description provided for @agentHookPattern.
  ///
  /// In en, this message translates to:
  /// **'Hook matcher \"{matcher}\" is not a valid pattern; the hook runs for every tool until it is corrected: {command}'**
  String agentHookPattern(String matcher, String command);

  /// No description provided for @agentHookRetired.
  ///
  /// In en, this message translates to:
  /// **'Hook matcher \"{matcher}\" names the retired code tool; it now applies to ptc. Match \"ptc\" instead.'**
  String agentHookRetired(String matcher);

  /// No description provided for @agentHookTimeout.
  ///
  /// In en, this message translates to:
  /// **'Hook {name} timed out: {command}'**
  String agentHookTimeout(String name, String command);

  /// No description provided for @agentHookExited.
  ///
  /// In en, this message translates to:
  /// **'Hook {name} exited {code}: {detail}'**
  String agentHookExited(String name, String code, String detail);

  /// No description provided for @agentHookStart.
  ///
  /// In en, this message translates to:
  /// **'Hook {name} failed to start: {detail}'**
  String agentHookStart(String name, String detail);

  /// No description provided for @agentHandoffRefresh.
  ///
  /// In en, this message translates to:
  /// **'Handoff committed; a panel refresh failed'**
  String get agentHandoffRefresh;

  /// No description provided for @agentWarmUpFailed.
  ///
  /// In en, this message translates to:
  /// **'Compaction succeeded, but cache warm-up failed; the next turn will continue normally.'**
  String get agentWarmUpFailed;

  /// No description provided for @agentToolsIgnored.
  ///
  /// In en, this message translates to:
  /// **'Tool list: {names} ignored; ptc and ptc_docs come with any capability'**
  String agentToolsIgnored(String names);

  /// No description provided for @agentToolsUnknown.
  ///
  /// In en, this message translates to:
  /// **'Tool list: unknown or unavailable capabilities {names} grant nothing'**
  String agentToolsUnknown(String names);

  /// No description provided for @agentRunStart.
  ///
  /// In en, this message translates to:
  /// **'Failed to start run: {detail}'**
  String agentRunStart(String detail);

  /// No description provided for @agentCrashed.
  ///
  /// In en, this message translates to:
  /// **'Agent loop crashed: {detail}'**
  String agentCrashed(String detail);

  /// No description provided for @agentBackgroundResult.
  ///
  /// In en, this message translates to:
  /// **'A background result could not be recorded: {detail}'**
  String agentBackgroundResult(String detail);

  /// No description provided for @agentInstructionNotRun.
  ///
  /// In en, this message translates to:
  /// **'A pot\'s instruction was not run: {reason}.'**
  String agentInstructionNotRun(String reason);

  /// No description provided for @agentContextNotSaved.
  ///
  /// In en, this message translates to:
  /// **'Unable to persist the context snapshot; the live inspector is still available.'**
  String get agentContextNotSaved;

  /// No description provided for @agentImagesOmitted.
  ///
  /// In en, this message translates to:
  /// **'Omitted {count} older images from this model request to fit the {limit} MiB inference limit. Saved history is unchanged; use /compact to reduce the conversation.'**
  String agentImagesOmitted(String count, String limit);

  /// No description provided for @agentTurnLimit.
  ///
  /// In en, this message translates to:
  /// **'Stopped after {count} turns'**
  String agentTurnLimit(String count);

  /// No description provided for @agentTurnLimitTeam.
  ///
  /// In en, this message translates to:
  /// **'Stopped after {count} turns; team work may still be pending.'**
  String agentTurnLimitTeam(String count);

  /// No description provided for @agentCheckpointOutside.
  ///
  /// In en, this message translates to:
  /// **'This allowed file operation is outside the checkpoint workspace and will not be captured.'**
  String get agentCheckpointOutside;

  /// No description provided for @agentCheckpointFull.
  ///
  /// In en, this message translates to:
  /// **'The checkpoint store is full: this change cannot be undone.'**
  String get agentCheckpointFull;

  /// No description provided for @agentCheckpointIncomplete.
  ///
  /// In en, this message translates to:
  /// **'The file operation finished, but its checkpoint is incomplete. Do not rely on it for recovery.'**
  String get agentCheckpointIncomplete;

  /// No description provided for @agentModelSwitched.
  ///
  /// In en, this message translates to:
  /// **'Model {from} failed ({reason}); switching to {to}'**
  String agentModelSwitched(String from, String reason, String to);

  /// No description provided for @agentGoalHistory.
  ///
  /// In en, this message translates to:
  /// **'Invalid goal history; corrupted snapshots were skipped.'**
  String get agentGoalHistory;

  /// No description provided for @agentTodoHistory.
  ///
  /// In en, this message translates to:
  /// **'Invalid todo history; corrupted snapshots were skipped.'**
  String get agentTodoHistory;

  /// No description provided for @agentGoalRounds.
  ///
  /// In en, this message translates to:
  /// **'Goal paused: used all {count} continuation rounds.'**
  String agentGoalRounds(String count);

  /// No description provided for @agentGoalStopped.
  ///
  /// In en, this message translates to:
  /// **'Goal paused: the last run was interrupted or failed.'**
  String get agentGoalStopped;

  /// No description provided for @agentGoalComplete.
  ///
  /// In en, this message translates to:
  /// **'Goal complete.'**
  String get agentGoalComplete;

  /// No description provided for @agentGoalBlocked.
  ///
  /// In en, this message translates to:
  /// **'Goal blocked: {reason}'**
  String agentGoalBlocked(String reason);

  /// No description provided for @agentSkillSkipped.
  ///
  /// In en, this message translates to:
  /// **'Skill skipped: {problem}'**
  String agentSkillSkipped(String problem);

  /// No description provided for @agentPreferences.
  ///
  /// In en, this message translates to:
  /// **'Your USER preferences could not be refreshed: {detail}; old cached preferences are withheld.'**
  String agentPreferences(String detail);

  /// No description provided for @agentRecapRunning.
  ///
  /// In en, this message translates to:
  /// **'A recap is already running.'**
  String get agentRecapRunning;

  /// No description provided for @agentRecapCancelled.
  ///
  /// In en, this message translates to:
  /// **'Recap cancelled or timed out; no partial report was saved.'**
  String get agentRecapCancelled;

  /// No description provided for @agentRecapFailed.
  ///
  /// In en, this message translates to:
  /// **'Recap failed; no partial report was saved.'**
  String get agentRecapFailed;

  /// No description provided for @agentRecapDays.
  ///
  /// In en, this message translates to:
  /// **'Recap days must be an integer from 1 to 90.'**
  String get agentRecapDays;

  /// No description provided for @agentRecapFocus.
  ///
  /// In en, this message translates to:
  /// **'Recap focus must be at most 2000 characters.'**
  String get agentRecapFocus;

  /// No description provided for @agentBackgroundTask.
  ///
  /// In en, this message translates to:
  /// **'Background task: {summary}'**
  String agentBackgroundTask(String summary);

  /// No description provided for @modelOverloaded.
  ///
  /// In en, this message translates to:
  /// **'Model provider is overloaded.'**
  String get modelOverloaded;

  /// No description provided for @modelRefused.
  ///
  /// In en, this message translates to:
  /// **'The model provider refused or filtered this answer.'**
  String get modelRefused;

  /// No description provided for @modelNoBalance.
  ///
  /// In en, this message translates to:
  /// **'Model provider request failed (HTTP 402): no balance left.'**
  String get modelNoBalance;

  /// No description provided for @modelNotFound.
  ///
  /// In en, this message translates to:
  /// **'Model provider request failed (HTTP 404): the model was not found.'**
  String get modelNotFound;

  /// No description provided for @modelFailedStatus.
  ///
  /// In en, this message translates to:
  /// **'Model provider request failed (HTTP {status}).'**
  String modelFailedStatus(String status);

  /// No description provided for @modelFailed.
  ///
  /// In en, this message translates to:
  /// **'Model provider request failed.'**
  String get modelFailed;

  /// No description provided for @modelFailedCheck.
  ///
  /// In en, this message translates to:
  /// **'Model request failed; check backend configuration or sign in again.'**
  String get modelFailedCheck;

  /// No description provided for @modelRateLimit.
  ///
  /// In en, this message translates to:
  /// **'Model provider rate limit reached.'**
  String get modelRateLimit;

  /// No description provided for @modelTimedOut.
  ///
  /// In en, this message translates to:
  /// **'Model request timed out.'**
  String get modelTimedOut;

  /// No description provided for @modelNetwork.
  ///
  /// In en, this message translates to:
  /// **'Model network request failed.'**
  String get modelNetwork;

  /// No description provided for @modelContextFull.
  ///
  /// In en, this message translates to:
  /// **'Model context window exceeded.'**
  String get modelContextFull;

  /// No description provided for @modelNotAStream.
  ///
  /// In en, this message translates to:
  /// **'The provider\'s answer was not an event stream.'**
  String get modelNotAStream;

  /// No description provided for @modelChatgptLimit.
  ///
  /// In en, this message translates to:
  /// **'Your ChatGPT plan\'s usage limit is reached. Open Manage usage to check it: {url}'**
  String modelChatgptLimit(String url);

  /// No description provided for @modelChatgptEnded.
  ///
  /// In en, this message translates to:
  /// **'Your ChatGPT sign-in ended. Sign in again in Settings, under model providers.'**
  String get modelChatgptEnded;

  /// No description provided for @modelChatgptRenewal.
  ///
  /// In en, this message translates to:
  /// **'The ChatGPT sign-in could not be renewed (network or service problem). Try again shortly.'**
  String get modelChatgptRenewal;

  /// No description provided for @modelProviderSaid.
  ///
  /// In en, this message translates to:
  /// **'{words} Provider said: {detail}'**
  String modelProviderSaid(String words, String detail);

  /// No description provided for @questionInputPlaceholder.
  ///
  /// In en, this message translates to:
  /// **'Enter your answer'**
  String get questionInputPlaceholder;

  /// No description provided for @questionWithdrawn.
  ///
  /// In en, this message translates to:
  /// **'Withdrawn'**
  String get questionWithdrawn;

  /// No description provided for @questionStale.
  ///
  /// In en, this message translates to:
  /// **'Ended when the session restarted'**
  String get questionStale;

  /// No description provided for @questionEnded.
  ///
  /// In en, this message translates to:
  /// **'{title} · ended'**
  String questionEnded(String title);

  /// No description provided for @questionExpired.
  ///
  /// In en, this message translates to:
  /// **'Expired'**
  String get questionExpired;

  /// No description provided for @expiresAt.
  ///
  /// In en, this message translates to:
  /// **'Expires at {time}'**
  String expiresAt(String time);

  /// No description provided for @no.
  ///
  /// In en, this message translates to:
  /// **'No'**
  String get no;

  /// No description provided for @yes.
  ///
  /// In en, this message translates to:
  /// **'Yes'**
  String get yes;

  /// No description provided for @questionSkipped.
  ///
  /// In en, this message translates to:
  /// **'Skipped'**
  String get questionSkipped;

  /// No description provided for @skip.
  ///
  /// In en, this message translates to:
  /// **'Skip'**
  String get skip;

  /// No description provided for @approvalReadOnly.
  ///
  /// In en, this message translates to:
  /// **'Read only'**
  String get approvalReadOnly;

  /// No description provided for @approvalAuto.
  ///
  /// In en, this message translates to:
  /// **'Auto'**
  String get approvalAuto;

  /// No description provided for @approvalFullAccess.
  ///
  /// In en, this message translates to:
  /// **'Full access'**
  String get approvalFullAccess;

  /// No description provided for @approvalMode.
  ///
  /// In en, this message translates to:
  /// **'Approval mode'**
  String get approvalMode;

  /// No description provided for @approvalFullAccessWarning.
  ///
  /// In en, this message translates to:
  /// **'The agent may run any command and change any file without asking. Use this only for work you trust.'**
  String get approvalFullAccessWarning;

  /// No description provided for @approvalFullAccessConfirm.
  ///
  /// In en, this message translates to:
  /// **'Allow full access'**
  String get approvalFullAccessConfirm;

  /// No description provided for @sendWhileWorkingSetting.
  ///
  /// In en, this message translates to:
  /// **'Send while it is working'**
  String get sendWhileWorkingSetting;

  /// No description provided for @sendWhileWorkingNote.
  ///
  /// In en, this message translates to:
  /// **'Hold Send to choose for one message. Claude Code and Antigravity conversations always queue.'**
  String get sendWhileWorkingNote;

  /// No description provided for @approvalShieldSetting.
  ///
  /// In en, this message translates to:
  /// **'Approval mode in the message box'**
  String get approvalShieldSetting;

  /// No description provided for @approvalShieldFullAccess.
  ///
  /// In en, this message translates to:
  /// **'Only with full access'**
  String get approvalShieldFullAccess;

  /// No description provided for @approvalShieldAlways.
  ///
  /// In en, this message translates to:
  /// **'Always'**
  String get approvalShieldAlways;

  /// No description provided for @approvalShieldNever.
  ///
  /// In en, this message translates to:
  /// **'Never'**
  String get approvalShieldNever;

  /// No description provided for @approvalShieldNote.
  ///
  /// In en, this message translates to:
  /// **'The mode can always be changed in Work settings.'**
  String get approvalShieldNote;

  /// No description provided for @workSettings.
  ///
  /// In en, this message translates to:
  /// **'Work settings'**
  String get workSettings;

  /// No description provided for @workSettingsLocked.
  ///
  /// In en, this message translates to:
  /// **'The mode can be changed while this device has control of the conversation.'**
  String get workSettingsLocked;

  /// No description provided for @approvalReadOnlyDetail.
  ///
  /// In en, this message translates to:
  /// **'Only reading runs by itself; anything else asks first.'**
  String get approvalReadOnlyDetail;

  /// No description provided for @approvalAskDetail.
  ///
  /// In en, this message translates to:
  /// **'Asks before changing files or running commands.'**
  String get approvalAskDetail;

  /// No description provided for @approvalAutoDetail.
  ///
  /// In en, this message translates to:
  /// **'Runs by itself and asks only when an action looks dangerous.'**
  String get approvalAutoDetail;

  /// No description provided for @approvalFullAccessDetail.
  ///
  /// In en, this message translates to:
  /// **'Runs without asking. Only for work you trust.'**
  String get approvalFullAccessDetail;

  /// No description provided for @notSentByYou.
  ///
  /// In en, this message translates to:
  /// **'Not sent by you'**
  String get notSentByYou;

  /// No description provided for @potCoordinates.
  ///
  /// In en, this message translates to:
  /// **'{name} coordinates this work. Answer or stop; take over to send.'**
  String potCoordinates(String name);

  /// No description provided for @potUnknownName.
  ///
  /// In en, this message translates to:
  /// **'Unknown pot'**
  String get potUnknownName;

  /// No description provided for @takeOver.
  ///
  /// In en, this message translates to:
  /// **'Take over'**
  String get takeOver;

  /// No description provided for @potBarOpen.
  ///
  /// In en, this message translates to:
  /// **'open the conversation with {name}'**
  String potBarOpen(String name);

  /// No description provided for @takenOver.
  ///
  /// In en, this message translates to:
  /// **'{name} sends no more instructions here.'**
  String takenOver(String name);

  /// No description provided for @resultGenerating.
  ///
  /// In en, this message translates to:
  /// **'Generating…'**
  String get resultGenerating;

  /// No description provided for @resultFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed'**
  String get resultFailed;

  /// No description provided for @resultReadSoFar.
  ///
  /// In en, this message translates to:
  /// **'Read what is ready'**
  String get resultReadSoFar;

  /// No description provided for @resultOpen.
  ///
  /// In en, this message translates to:
  /// **'Open'**
  String get resultOpen;

  /// No description provided for @copy.
  ///
  /// In en, this message translates to:
  /// **'Copy'**
  String get copy;

  /// No description provided for @copied.
  ///
  /// In en, this message translates to:
  /// **'Copied'**
  String get copied;

  /// No description provided for @copyFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not copy'**
  String get copyFailed;

  /// No description provided for @share.
  ///
  /// In en, this message translates to:
  /// **'Share'**
  String get share;

  /// No description provided for @close.
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get close;

  /// No description provided for @resultMissing.
  ///
  /// In en, this message translates to:
  /// **'This result is no longer in the conversation.'**
  String get resultMissing;

  /// No description provided for @resultVersions.
  ///
  /// In en, this message translates to:
  /// **'Versions'**
  String get resultVersions;

  /// No description provided for @resultNewer.
  ///
  /// In en, this message translates to:
  /// **'Version {version} is ready.'**
  String resultNewer(int version);

  /// No description provided for @resultSwitch.
  ///
  /// In en, this message translates to:
  /// **'Switch to v{version}'**
  String resultSwitch(int version);

  /// No description provided for @resultFailedShowingLast.
  ///
  /// In en, this message translates to:
  /// **'Version {version} failed. The last good version is shown.'**
  String resultFailedShowingLast(int version);

  /// No description provided for @resultNoColumns.
  ///
  /// In en, this message translates to:
  /// **'This table has no columns.'**
  String get resultNoColumns;

  /// No description provided for @resultUnsupported.
  ///
  /// In en, this message translates to:
  /// **'This kind of result is shown as its summary.'**
  String get resultUnsupported;

  /// Note above a message or result whose HTML has script elements or inline event handlers; it is shown statically.
  ///
  /// In en, this message translates to:
  /// **'This content holds scripts. They do not run.'**
  String get contentHoldsScripts;

  /// No description provided for @accessNeeded.
  ///
  /// In en, this message translates to:
  /// **'Approval needed'**
  String get accessNeeded;

  /// No description provided for @accessOpenInBrowser.
  ///
  /// In en, this message translates to:
  /// **'Open this address in a browser where you are signed in, and approve:'**
  String get accessOpenInBrowser;

  /// No description provided for @accessRequestExpires.
  ///
  /// In en, this message translates to:
  /// **'The request expires at {time}.'**
  String accessRequestExpires(String time);

  /// No description provided for @accessDenied.
  ///
  /// In en, this message translates to:
  /// **'The request was denied.'**
  String get accessDenied;

  /// No description provided for @accessExpired.
  ///
  /// In en, this message translates to:
  /// **'The request or the access expired.'**
  String get accessExpired;

  /// No description provided for @accessRequestOver.
  ///
  /// In en, this message translates to:
  /// **'The request is no longer valid. Ask for access again.'**
  String get accessRequestOver;

  /// No description provided for @accessDeniedAgain.
  ///
  /// In en, this message translates to:
  /// **'The request was denied. Ask again if you meant to allow it.'**
  String get accessDeniedAgain;

  /// No description provided for @accessLapsed.
  ///
  /// In en, this message translates to:
  /// **'The access has expired. Ask for access again.'**
  String get accessLapsed;

  /// No description provided for @accessRefused.
  ///
  /// In en, this message translates to:
  /// **'The Gateway no longer accepts this access, so the last request was not carried out. Ask for access again.'**
  String get accessRefused;

  /// No description provided for @accessTooMany.
  ///
  /// In en, this message translates to:
  /// **'Too many requests from this device. Wait up to 5 minutes, then ask again.'**
  String get accessTooMany;

  /// No description provided for @accessUnreachable.
  ///
  /// In en, this message translates to:
  /// **'The Gateway can\'t be reached, so nothing was requested. Check the connection, then ask again.'**
  String get accessUnreachable;

  /// No description provided for @accessRequestFailed.
  ///
  /// In en, this message translates to:
  /// **'The request for access failed. Ask again.'**
  String get accessRequestFailed;

  /// No description provided for @accessRetrying.
  ///
  /// In en, this message translates to:
  /// **'Approved. The app has not received the access yet and is trying again.'**
  String get accessRetrying;

  /// No description provided for @accessLost.
  ///
  /// In en, this message translates to:
  /// **'The request was approved, but the access did not reach the app. Ask for access again.'**
  String get accessLost;

  /// No description provided for @accessAsk.
  ///
  /// In en, this message translates to:
  /// **'Ask for access'**
  String get accessAsk;

  /// No description provided for @settingsDevices.
  ///
  /// In en, this message translates to:
  /// **'Devices and hosts'**
  String get settingsDevices;

  /// No description provided for @chatNodeTitle.
  ///
  /// In en, this message translates to:
  /// **'Chat node'**
  String get chatNodeTitle;

  /// No description provided for @chatNodeOnline.
  ///
  /// In en, this message translates to:
  /// **'Online'**
  String get chatNodeOnline;

  /// No description provided for @chatNodeOffline.
  ///
  /// In en, this message translates to:
  /// **'Offline'**
  String get chatNodeOffline;

  /// No description provided for @chatNodeRelease.
  ///
  /// In en, this message translates to:
  /// **'Release'**
  String get chatNodeRelease;

  /// No description provided for @chatNodeReleaseInBrowser.
  ///
  /// In en, this message translates to:
  /// **'Release it from pirc in a browser.'**
  String get chatNodeReleaseInBrowser;

  /// No description provided for @chatNodeReleaseTitle.
  ///
  /// In en, this message translates to:
  /// **'Release {id}?'**
  String chatNodeReleaseTitle(String id);

  /// No description provided for @chatNodeReleaseBody.
  ///
  /// In en, this message translates to:
  /// **'Another chat node can then host your pots. Stop this one first: while it runs, it takes its place back.'**
  String get chatNodeReleaseBody;

  /// No description provided for @chatNodeReleaseFailed.
  ///
  /// In en, this message translates to:
  /// **'The chat node was not released. Check it and try again.'**
  String get chatNodeReleaseFailed;

  /// No description provided for @chatNodeReleaseUnknown.
  ///
  /// In en, this message translates to:
  /// **'Not sure the release reached the Gateway. Check the status.'**
  String get chatNodeReleaseUnknown;

  /// No description provided for @accessDevicesReason.
  ///
  /// In en, this message translates to:
  /// **'Listing and removing paired devices needs a short approval from a browser.'**
  String get accessDevicesReason;

  /// No description provided for @deviceLastUsed.
  ///
  /// In en, this message translates to:
  /// **'Last used {time}'**
  String deviceLastUsed(String time);

  /// No description provided for @devicePendingRevocation.
  ///
  /// In en, this message translates to:
  /// **'Removed device \"{name}\": node {node} has not ended its terminals yet (since {time})'**
  String devicePendingRevocation(String name, String node, String time);

  /// No description provided for @devicePendingRevocationUnnamed.
  ///
  /// In en, this message translates to:
  /// **'A removed device: node {node} has not ended its terminals yet (since {time})'**
  String devicePendingRevocationUnnamed(String node, String time);

  /// No description provided for @devicesProxyHidesAddress.
  ///
  /// In en, this message translates to:
  /// **'Your reverse proxy does not pass on each device\'s address, so many open pairing requests can briefly block new ones. The reverse proxy guide shows the setting.'**
  String get devicesProxyHidesAddress;

  /// No description provided for @devicePendingRevocationHint.
  ///
  /// In en, this message translates to:
  /// **'The Gateway keeps asking until the node answers. The device itself is already refused.'**
  String get devicePendingRevocationHint;

  /// No description provided for @deviceRevoke.
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get deviceRevoke;

  /// No description provided for @deviceRevokeNeedsAccess.
  ///
  /// In en, this message translates to:
  /// **'Removing a device needs access to remove devices.'**
  String get deviceRevokeNeedsAccess;

  /// No description provided for @deviceRevokeTitle.
  ///
  /// In en, this message translates to:
  /// **'Remove {name}?'**
  String deviceRevokeTitle(String name);

  /// No description provided for @deviceRevokeBody.
  ///
  /// In en, this message translates to:
  /// **'It can no longer reach this Gateway until it is paired again.'**
  String get deviceRevokeBody;

  /// No description provided for @done.
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get done;

  /// No description provided for @deviceName.
  ///
  /// In en, this message translates to:
  /// **'Device name'**
  String get deviceName;

  /// No description provided for @capabilityProviders.
  ///
  /// In en, this message translates to:
  /// **'Change model providers and their credentials'**
  String get capabilityProviders;

  /// No description provided for @capabilityDevicesRead.
  ///
  /// In en, this message translates to:
  /// **'See the list of paired devices'**
  String get capabilityDevicesRead;

  /// No description provided for @capabilityDevicesRevoke.
  ///
  /// In en, this message translates to:
  /// **'Remove paired devices'**
  String get capabilityDevicesRevoke;

  /// No description provided for @capabilityUpdatesApply.
  ///
  /// In en, this message translates to:
  /// **'Apply the update described below'**
  String get capabilityUpdatesApply;

  /// No description provided for @capabilityExportsCreate.
  ///
  /// In en, this message translates to:
  /// **'Create the export described below'**
  String get capabilityExportsCreate;

  /// No description provided for @approvalBoundUpdatePlan.
  ///
  /// In en, this message translates to:
  /// **'One update plan'**
  String get approvalBoundUpdatePlan;

  /// No description provided for @approvalBoundExportSelection.
  ///
  /// In en, this message translates to:
  /// **'One export selection'**
  String get approvalBoundExportSelection;

  /// No description provided for @approvalBoundDigest.
  ///
  /// In en, this message translates to:
  /// **'Fingerprint: {digest}'**
  String approvalBoundDigest(String digest);

  /// No description provided for @approvalBoundOnce.
  ///
  /// In en, this message translates to:
  /// **'This approval works once, and only for exactly what is described here.'**
  String get approvalBoundOnce;

  /// No description provided for @approvalBoundUnreadable.
  ///
  /// In en, this message translates to:
  /// **'This request is for something this version of the app cannot show, so it cannot be approved here. Update the app and ask again.'**
  String get approvalBoundUnreadable;

  /// No description provided for @approvalTitle.
  ///
  /// In en, this message translates to:
  /// **'{device} asks for access'**
  String approvalTitle(String device);

  /// No description provided for @approvalPairingLifetime.
  ///
  /// In en, this message translates to:
  /// **'Each new device works for {idle} days without use and at most {max} days.'**
  String approvalPairingLifetime(int idle, int max);

  /// No description provided for @approvalGrantLifetime.
  ///
  /// In en, this message translates to:
  /// **'The access lasts 15 minutes and only on that device.'**
  String get approvalGrantLifetime;

  /// No description provided for @approvalApproved.
  ///
  /// In en, this message translates to:
  /// **'Approved. Go back to the app.'**
  String get approvalApproved;

  /// No description provided for @approvalDenied.
  ///
  /// In en, this message translates to:
  /// **'Denied.'**
  String get approvalDenied;

  /// No description provided for @approvalNotPending.
  ///
  /// In en, this message translates to:
  /// **'This request is no longer waiting.'**
  String get approvalNotPending;

  /// No description provided for @approvalAccessNotPending.
  ///
  /// In en, this message translates to:
  /// **'This request is no longer waiting. If the app still needs access, ask for it again there.'**
  String get approvalAccessNotPending;

  /// No description provided for @approvalAccessMissing.
  ///
  /// In en, this message translates to:
  /// **'This request does not exist or has expired. Ask for access again in the app.'**
  String get approvalAccessMissing;

  /// No description provided for @approvalDeny.
  ///
  /// In en, this message translates to:
  /// **'Deny'**
  String get approvalDeny;

  /// No description provided for @approvalApprove.
  ///
  /// In en, this message translates to:
  /// **'Approve'**
  String get approvalApprove;

  /// No description provided for @approvalMissing.
  ///
  /// In en, this message translates to:
  /// **'This request does not exist or has expired.'**
  String get approvalMissing;

  /// No description provided for @panelsTitle.
  ///
  /// In en, this message translates to:
  /// **'Panels'**
  String get panelsTitle;

  /// No description provided for @panelMore.
  ///
  /// In en, this message translates to:
  /// **'More'**
  String get panelMore;

  /// No description provided for @panelFiles.
  ///
  /// In en, this message translates to:
  /// **'Files'**
  String get panelFiles;

  /// No description provided for @panelGit.
  ///
  /// In en, this message translates to:
  /// **'Git'**
  String get panelGit;

  /// No description provided for @panelTerminal.
  ///
  /// In en, this message translates to:
  /// **'Terminal'**
  String get panelTerminal;

  /// No description provided for @panelTasks.
  ///
  /// In en, this message translates to:
  /// **'Tasks'**
  String get panelTasks;

  /// No description provided for @panelBrowser.
  ///
  /// In en, this message translates to:
  /// **'Browser'**
  String get panelBrowser;

  /// No description provided for @panelContext.
  ///
  /// In en, this message translates to:
  /// **'Context'**
  String get panelContext;

  /// No description provided for @panelCheckpoints.
  ///
  /// In en, this message translates to:
  /// **'Checkpoints'**
  String get panelCheckpoints;

  /// No description provided for @panelOffline.
  ///
  /// In en, this message translates to:
  /// **'Offline. This panel loads when the Gateway is reachable.'**
  String get panelOffline;

  /// No description provided for @panelHostOffline.
  ///
  /// In en, this message translates to:
  /// **'The host is offline.'**
  String get panelHostOffline;

  /// No description provided for @panelFailed.
  ///
  /// In en, this message translates to:
  /// **'This panel could not be loaded.'**
  String get panelFailed;

  /// No description provided for @panelReadOnly.
  ///
  /// In en, this message translates to:
  /// **'Read only: another device controls this work.'**
  String get panelReadOnly;

  /// No description provided for @panelDisconnected.
  ///
  /// In en, this message translates to:
  /// **'Disconnected. Reconnecting…'**
  String get panelDisconnected;

  /// No description provided for @panelsOpen.
  ///
  /// In en, this message translates to:
  /// **'Panels'**
  String get panelsOpen;

  /// No description provided for @filesRoot.
  ///
  /// In en, this message translates to:
  /// **'Root'**
  String get filesRoot;

  /// No description provided for @refresh.
  ///
  /// In en, this message translates to:
  /// **'Refresh'**
  String get refresh;

  /// No description provided for @filesEmpty.
  ///
  /// In en, this message translates to:
  /// **'This folder is empty.'**
  String get filesEmpty;

  /// No description provided for @filesImageTooLarge.
  ///
  /// In en, this message translates to:
  /// **'This image is too large to show.'**
  String get filesImageTooLarge;

  /// No description provided for @filesBinary.
  ///
  /// In en, this message translates to:
  /// **'This file is not text.'**
  String get filesBinary;

  /// No description provided for @filesShowSource.
  ///
  /// In en, this message translates to:
  /// **'Show source'**
  String get filesShowSource;

  /// No description provided for @filesShowPicture.
  ///
  /// In en, this message translates to:
  /// **'Show picture'**
  String get filesShowPicture;

  /// No description provided for @panelTruncated.
  ///
  /// In en, this message translates to:
  /// **'Only the first part is shown.'**
  String get panelTruncated;

  /// No description provided for @panelStale.
  ///
  /// In en, this message translates to:
  /// **'Could not refresh, showing {time}.'**
  String panelStale(String time);

  /// No description provided for @gitNoSandbox.
  ///
  /// In en, this message translates to:
  /// **'Git cannot run because the sandbox is not available on this host. Install what the host asks for, then try again. The host says: {message}'**
  String gitNoSandbox(String message);

  /// No description provided for @gitRefused.
  ///
  /// In en, this message translates to:
  /// **'Git would not work with this repository. Do what it asks on the host, then try again. Git says: {message}'**
  String gitRefused(String message);

  /// No description provided for @filesUnreadableHere.
  ///
  /// In en, this message translates to:
  /// **'The host may not read this. Give the user that runs pirc read permission (chmod u+r, or u+rx for a folder).'**
  String get filesUnreadableHere;

  /// No description provided for @filesNameNotUtf8.
  ///
  /// In en, this message translates to:
  /// **'This file name is not valid UTF-8, so it cannot be opened here. Rename it on the host.'**
  String get filesNameNotUtf8;

  /// No description provided for @filesTextTruncated.
  ///
  /// In en, this message translates to:
  /// **'This file is over 1 MiB: only the first part is shown. Open it in the terminal for the rest.'**
  String get filesTextTruncated;

  /// No description provided for @gitDiffTruncated.
  ///
  /// In en, this message translates to:
  /// **'This difference is over 1 MiB: only the first part is shown. Run git diff in the terminal for the rest.'**
  String get gitDiffTruncated;

  /// No description provided for @gitStatusTruncated.
  ///
  /// In en, this message translates to:
  /// **'There are too many changes to list them all. Run git status in the terminal.'**
  String get gitStatusTruncated;

  /// No description provided for @gitOlderCommits.
  ///
  /// In en, this message translates to:
  /// **'Only the newest {count} commits are shown. Run git log in the terminal for older ones.'**
  String gitOlderCommits(int count);

  /// No description provided for @gitStaged.
  ///
  /// In en, this message translates to:
  /// **'Staged'**
  String get gitStaged;

  /// No description provided for @gitNotStaged.
  ///
  /// In en, this message translates to:
  /// **'Not staged'**
  String get gitNotStaged;

  /// No description provided for @gitNoDiff.
  ///
  /// In en, this message translates to:
  /// **'No changes.'**
  String get gitNoDiff;

  /// No description provided for @gitChanges.
  ///
  /// In en, this message translates to:
  /// **'Changes'**
  String get gitChanges;

  /// No description provided for @gitHistory.
  ///
  /// In en, this message translates to:
  /// **'History'**
  String get gitHistory;

  /// No description provided for @gitNoCommits.
  ///
  /// In en, this message translates to:
  /// **'No commits yet.'**
  String get gitNoCommits;

  /// No description provided for @gitClean.
  ///
  /// In en, this message translates to:
  /// **'No changes.'**
  String get gitClean;

  /// No description provided for @gitNotRepo.
  ///
  /// In en, this message translates to:
  /// **'This folder is not a Git repository.'**
  String get gitNotRepo;

  /// No description provided for @gitDetached.
  ///
  /// In en, this message translates to:
  /// **'No branch'**
  String get gitDetached;

  /// No description provided for @gitAheadBehind.
  ///
  /// In en, this message translates to:
  /// **'{upstream} · {ahead} ahead · {behind} behind'**
  String gitAheadBehind(String upstream, int ahead, int behind);

  /// No description provided for @tasksEmpty.
  ///
  /// In en, this message translates to:
  /// **'No background tasks or teammates.'**
  String get tasksEmpty;

  /// No description provided for @tasksBackground.
  ///
  /// In en, this message translates to:
  /// **'Background tasks'**
  String get tasksBackground;

  /// No description provided for @tasksTeam.
  ///
  /// In en, this message translates to:
  /// **'Teammates'**
  String get tasksTeam;

  /// No description provided for @tasksStop.
  ///
  /// In en, this message translates to:
  /// **'Stop'**
  String get tasksStop;

  /// No description provided for @tasksNoOutput.
  ///
  /// In en, this message translates to:
  /// **'No output yet.'**
  String get tasksNoOutput;

  /// No description provided for @contextEmpty.
  ///
  /// In en, this message translates to:
  /// **'Send a message first to see its context.'**
  String get contextEmpty;

  /// No description provided for @contextUsage.
  ///
  /// In en, this message translates to:
  /// **'About {used} of {window} tokens'**
  String contextUsage(int used, int window);

  /// No description provided for @contextTokens.
  ///
  /// In en, this message translates to:
  /// **'About {count} tokens'**
  String contextTokens(int count);

  /// No description provided for @contextTools.
  ///
  /// In en, this message translates to:
  /// **'{count} tools'**
  String contextTools(int count);

  /// No description provided for @terminalStarting.
  ///
  /// In en, this message translates to:
  /// **'Starting…'**
  String get terminalStarting;

  /// No description provided for @terminalNew.
  ///
  /// In en, this message translates to:
  /// **'New terminal'**
  String get terminalNew;

  /// No description provided for @terminalsEmpty.
  ///
  /// In en, this message translates to:
  /// **'No terminals.'**
  String get terminalsEmpty;

  /// No description provided for @terminalExited.
  ///
  /// In en, this message translates to:
  /// **'Exited ({code})'**
  String terminalExited(String code);

  /// No description provided for @terminalClose.
  ///
  /// In en, this message translates to:
  /// **'Close terminal'**
  String get terminalClose;

  /// No description provided for @terminalReadOnly.
  ///
  /// In en, this message translates to:
  /// **'Read only: take control to type here.'**
  String get terminalReadOnly;

  /// No description provided for @terminalGone.
  ///
  /// In en, this message translates to:
  /// **'This terminal is no longer running on the host.'**
  String get terminalGone;

  /// No description provided for @terminalRefused.
  ///
  /// In en, this message translates to:
  /// **'The host refused to open this terminal.'**
  String get terminalRefused;

  /// No description provided for @terminalRequestLost.
  ///
  /// In en, this message translates to:
  /// **'The host never received the request, so no terminal was started.'**
  String get terminalRequestLost;

  /// No description provided for @terminalIsolatedUnavailable.
  ///
  /// In en, this message translates to:
  /// **'This Node cannot start an isolated work terminal. No command was started.'**
  String get terminalIsolatedUnavailable;

  /// No description provided for @terminalNotStarted.
  ///
  /// In en, this message translates to:
  /// **'The terminal did not start ({reason}).'**
  String terminalNotStarted(String reason);

  /// No description provided for @browserUnavailable.
  ///
  /// In en, this message translates to:
  /// **'The browser is not available on this host.'**
  String get browserUnavailable;

  /// No description provided for @browserEmpty.
  ///
  /// In en, this message translates to:
  /// **'No browser is open for this work.'**
  String get browserEmpty;

  /// No description provided for @browserReturn.
  ///
  /// In en, this message translates to:
  /// **'Return control'**
  String get browserReturn;

  /// No description provided for @browserTake.
  ///
  /// In en, this message translates to:
  /// **'Take control'**
  String get browserTake;

  /// No description provided for @browserStopRecording.
  ///
  /// In en, this message translates to:
  /// **'Stop recording'**
  String get browserStopRecording;

  /// No description provided for @browserRecord.
  ///
  /// In en, this message translates to:
  /// **'Record'**
  String get browserRecord;

  /// No description provided for @browserAgentWaiting.
  ///
  /// In en, this message translates to:
  /// **'The agent waits for you.'**
  String get browserAgentWaiting;

  /// No description provided for @browserNoFrame.
  ///
  /// In en, this message translates to:
  /// **'Waiting for the page…'**
  String get browserNoFrame;

  /// No description provided for @browserType.
  ///
  /// In en, this message translates to:
  /// **'Type into the page'**
  String get browserType;

  /// No description provided for @browserEnter.
  ///
  /// In en, this message translates to:
  /// **'Press Enter'**
  String get browserEnter;

  /// No description provided for @checkpointsEmpty.
  ///
  /// In en, this message translates to:
  /// **'No checkpoints yet.'**
  String get checkpointsEmpty;

  /// No description provided for @checkpointsOff.
  ///
  /// In en, this message translates to:
  /// **'Checkpoints are off for this project.'**
  String get checkpointsOff;

  /// No description provided for @checkpointsFiles.
  ///
  /// In en, this message translates to:
  /// **'{count} files'**
  String checkpointsFiles(int count);

  /// No description provided for @checkpointsCoverage.
  ///
  /// In en, this message translates to:
  /// **'Only changes by the file tools are recorded, not by commands or other programs.'**
  String get checkpointsCoverage;

  /// No description provided for @checkpointsPreview.
  ///
  /// In en, this message translates to:
  /// **'Preview'**
  String get checkpointsPreview;

  /// No description provided for @checkpointsPreviewBody.
  ///
  /// In en, this message translates to:
  /// **'{bytes} bytes copied · {excluded} left out'**
  String checkpointsPreviewBody(int bytes, int excluded);

  /// No description provided for @checkpointsJob.
  ///
  /// In en, this message translates to:
  /// **'Recovery: {state}'**
  String checkpointsJob(String state);

  /// No description provided for @checkpointsPreviewAction.
  ///
  /// In en, this message translates to:
  /// **'Preview'**
  String get checkpointsPreviewAction;

  /// No description provided for @checkpointsRecover.
  ///
  /// In en, this message translates to:
  /// **'Recover'**
  String get checkpointsRecover;

  /// No description provided for @checkpointsContinue.
  ///
  /// In en, this message translates to:
  /// **'Continue in a new conversation'**
  String get checkpointsContinue;

  /// No description provided for @checkpointsUndoNote.
  ///
  /// In en, this message translates to:
  /// **'The ticked changes are undone in a copy. Your files stay as they are.'**
  String get checkpointsUndoNote;

  /// No description provided for @checkpointsNotCopied.
  ///
  /// In en, this message translates to:
  /// **'Access lists and other file attributes are not copied.'**
  String get checkpointsNotCopied;

  /// No description provided for @checkpointsOnlyFirst.
  ///
  /// In en, this message translates to:
  /// **'Only the first {count} changes of this run are listed.'**
  String checkpointsOnlyFirst(int count);

  /// No description provided for @checkpointsCopies.
  ///
  /// In en, this message translates to:
  /// **'Prepared copies'**
  String get checkpointsCopies;

  /// No description provided for @checkpointsLeftOut.
  ///
  /// In en, this message translates to:
  /// **'Files left out of the copy: {count}'**
  String checkpointsLeftOut(int count);

  /// No description provided for @checkpointsKeep.
  ///
  /// In en, this message translates to:
  /// **'Keep the files which are not undone as they are now'**
  String get checkpointsKeep;

  /// No description provided for @checkpointsRelease.
  ///
  /// In en, this message translates to:
  /// **'Delete copy'**
  String get checkpointsRelease;

  /// No description provided for @checkpointsOpen.
  ///
  /// In en, this message translates to:
  /// **'Open the conversation'**
  String get checkpointsOpen;

  /// No description provided for @checkpointPathUndone.
  ///
  /// In en, this message translates to:
  /// **'Undone in the copy'**
  String get checkpointPathUndone;

  /// No description provided for @checkpointPathConflict.
  ///
  /// In en, this message translates to:
  /// **'Kept as now: changed again since'**
  String get checkpointPathConflict;

  /// No description provided for @checkpointPathExcluded.
  ///
  /// In en, this message translates to:
  /// **'Kept as now: cannot be undone'**
  String get checkpointPathExcluded;

  /// No description provided for @checkpointPathNotReviewed.
  ///
  /// In en, this message translates to:
  /// **'Kept as now: not reviewed'**
  String get checkpointPathNotReviewed;

  /// No description provided for @checkpointWhyUntracked.
  ///
  /// In en, this message translates to:
  /// **'What it changes is not recorded'**
  String get checkpointWhyUntracked;

  /// No description provided for @checkpointWhyUnfinished.
  ///
  /// In en, this message translates to:
  /// **'Cannot be undone: not finished'**
  String get checkpointWhyUnfinished;

  /// No description provided for @checkpointWhyFailed.
  ///
  /// In en, this message translates to:
  /// **'Cannot be undone: the write failed'**
  String get checkpointWhyFailed;

  /// No description provided for @checkpointWhyStoreFull.
  ///
  /// In en, this message translates to:
  /// **'Cannot be undone: the checkpoint store was full'**
  String get checkpointWhyStoreFull;

  /// No description provided for @checkpointWhyUnreadable.
  ///
  /// In en, this message translates to:
  /// **'Cannot be undone: the file could not be read'**
  String get checkpointWhyUnreadable;

  /// No description provided for @checkpointWhyTooLarge.
  ///
  /// In en, this message translates to:
  /// **'Cannot be undone: the file is too large'**
  String get checkpointWhyTooLarge;

  /// No description provided for @checkpointWhyRepository.
  ///
  /// In en, this message translates to:
  /// **'Cannot be undone: it is in another repository'**
  String get checkpointWhyRepository;

  /// No description provided for @checkpointWhyIgnored.
  ///
  /// In en, this message translates to:
  /// **'Cannot be undone: Git ignores it'**
  String get checkpointWhyIgnored;

  /// No description provided for @checkpointWhyNotRecorded.
  ///
  /// In en, this message translates to:
  /// **'Cannot be undone: not recorded'**
  String get checkpointWhyNotRecorded;

  /// No description provided for @checkpointWhySamePath.
  ///
  /// In en, this message translates to:
  /// **'Another change of this file: one at a time'**
  String get checkpointWhySamePath;

  /// No description provided for @settingsGeneral.
  ///
  /// In en, this message translates to:
  /// **'General'**
  String get settingsGeneral;

  /// No description provided for @textSize.
  ///
  /// In en, this message translates to:
  /// **'Text size'**
  String get textSize;

  /// No description provided for @textSmall.
  ///
  /// In en, this message translates to:
  /// **'Small'**
  String get textSmall;

  /// No description provided for @textDefault.
  ///
  /// In en, this message translates to:
  /// **'Default'**
  String get textDefault;

  /// No description provided for @textLarge.
  ///
  /// In en, this message translates to:
  /// **'Large'**
  String get textLarge;

  /// No description provided for @textLarger.
  ///
  /// In en, this message translates to:
  /// **'Larger'**
  String get textLarger;

  /// No description provided for @startTab.
  ///
  /// In en, this message translates to:
  /// **'When the app opens'**
  String get startTab;

  /// No description provided for @tabsSetting.
  ///
  /// In en, this message translates to:
  /// **'Tabs'**
  String get tabsSetting;

  /// No description provided for @keepTabs.
  ///
  /// In en, this message translates to:
  /// **'Keep each tab where I left it'**
  String get keepTabs;

  /// No description provided for @keepTabsDetail.
  ///
  /// In en, this message translates to:
  /// **'When off, a tab on a phone opens with its own list. Drafts stay.'**
  String get keepTabsDetail;

  /// No description provided for @swipeTabs.
  ///
  /// In en, this message translates to:
  /// **'Swipe between tabs'**
  String get swipeTabs;

  /// No description provided for @swipeTabsDetail.
  ///
  /// In en, this message translates to:
  /// **'On a phone, swipe sideways on a tab\'s list to go to the next one.'**
  String get swipeTabsDetail;

  /// No description provided for @motionEffects.
  ///
  /// In en, this message translates to:
  /// **'Motion effects'**
  String get motionEffects;

  /// No description provided for @motionEffectsSystem.
  ///
  /// In en, this message translates to:
  /// **'Follow the system'**
  String get motionEffectsSystem;

  /// No description provided for @motionEffectsFull.
  ///
  /// In en, this message translates to:
  /// **'Full'**
  String get motionEffectsFull;

  /// No description provided for @motionEffectsReduced.
  ///
  /// In en, this message translates to:
  /// **'Reduced'**
  String get motionEffectsReduced;

  /// No description provided for @motionEffectsOff.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get motionEffectsOff;

  /// No description provided for @refreshRate.
  ///
  /// In en, this message translates to:
  /// **'Refresh rate'**
  String get refreshRate;

  /// No description provided for @refreshRateSystem.
  ///
  /// In en, this message translates to:
  /// **'System'**
  String get refreshRateSystem;

  /// No description provided for @refreshRateSixty.
  ///
  /// In en, this message translates to:
  /// **'60 Hz'**
  String get refreshRateSixty;

  /// No description provided for @refreshRateHighest.
  ///
  /// In en, this message translates to:
  /// **'Highest'**
  String get refreshRateHighest;

  /// No description provided for @refreshRateNote.
  ///
  /// In en, this message translates to:
  /// **'pirc asks Android for this rate. Android may show another, for example to save power. A high rate uses more battery.'**
  String get refreshRateNote;

  /// No description provided for @interaction.
  ///
  /// In en, this message translates to:
  /// **'Interaction'**
  String get interaction;

  /// No description provided for @avatarMovement.
  ///
  /// In en, this message translates to:
  /// **'Avatar movement'**
  String get avatarMovement;

  /// No description provided for @avatarMovementDetail.
  ///
  /// In en, this message translates to:
  /// **'Fly the avatar when opening a conversation.'**
  String get avatarMovementDetail;

  /// No description provided for @characterReveal.
  ///
  /// In en, this message translates to:
  /// **'Show replies character by character'**
  String get characterReveal;

  /// No description provided for @characterRevealDetail.
  ///
  /// In en, this message translates to:
  /// **'Shows received text a few characters at a time.'**
  String get characterRevealDetail;

  /// No description provided for @idleMotion.
  ///
  /// In en, this message translates to:
  /// **'Natural idle motion'**
  String get idleMotion;

  /// No description provided for @idleMotionDetail.
  ///
  /// In en, this message translates to:
  /// **'Idle blinking and small actions.'**
  String get idleMotionDetail;

  /// No description provided for @hapticFeedback.
  ///
  /// In en, this message translates to:
  /// **'Haptic feedback'**
  String get hapticFeedback;

  /// No description provided for @hapticFeedbackDetail.
  ///
  /// In en, this message translates to:
  /// **'Light feedback for actions.'**
  String get hapticFeedbackDetail;

  /// No description provided for @potExpressions.
  ///
  /// In en, this message translates to:
  /// **'Pot expressions'**
  String get potExpressions;

  /// No description provided for @proactiveExpressions.
  ///
  /// In en, this message translates to:
  /// **'Allow pots to express proactively'**
  String get proactiveExpressions;

  /// No description provided for @proactiveExpressionsDetail.
  ///
  /// In en, this message translates to:
  /// **'Adds a short expression to new replies.'**
  String get proactiveExpressionsDetail;

  /// No description provided for @settingsThisDevice.
  ///
  /// In en, this message translates to:
  /// **'This device'**
  String get settingsThisDevice;

  /// No description provided for @thisDeviceWebHint.
  ///
  /// In en, this message translates to:
  /// **'Leave empty to let the Gateway name it from the browser.'**
  String get thisDeviceWebHint;

  /// No description provided for @thisDeviceNameRule.
  ///
  /// In en, this message translates to:
  /// **'A name must be 1 to 60 characters.'**
  String get thisDeviceNameRule;

  /// No description provided for @thisDeviceSaved.
  ///
  /// In en, this message translates to:
  /// **'Device name saved.'**
  String get thisDeviceSaved;

  /// No description provided for @settingsAccount.
  ///
  /// In en, this message translates to:
  /// **'Account and this device'**
  String get settingsAccount;

  /// No description provided for @accountName.
  ///
  /// In en, this message translates to:
  /// **'Account'**
  String get accountName;

  /// No description provided for @accountGateway.
  ///
  /// In en, this message translates to:
  /// **'Gateway'**
  String get accountGateway;

  /// No description provided for @unpair.
  ///
  /// In en, this message translates to:
  /// **'Unpair this device…'**
  String get unpair;

  /// No description provided for @unpairTitle.
  ///
  /// In en, this message translates to:
  /// **'Unpair this device?'**
  String get unpairTitle;

  /// No description provided for @unpairBody.
  ///
  /// In en, this message translates to:
  /// **'The device token and the drafts on this device are removed. Pairing again needs a new link.'**
  String get unpairBody;

  /// No description provided for @unpairConfirm.
  ///
  /// In en, this message translates to:
  /// **'Unpair'**
  String get unpairConfirm;

  /// No description provided for @settingsAbout.
  ///
  /// In en, this message translates to:
  /// **'About and updates'**
  String get settingsAbout;

  /// No description provided for @aboutApp.
  ///
  /// In en, this message translates to:
  /// **'App version'**
  String get aboutApp;

  /// No description provided for @aboutGateway.
  ///
  /// In en, this message translates to:
  /// **'Gateway version'**
  String get aboutGateway;

  /// No description provided for @aboutLicences.
  ///
  /// In en, this message translates to:
  /// **'Licences'**
  String get aboutLicences;

  /// No description provided for @aboutStartupTitle.
  ///
  /// In en, this message translates to:
  /// **'Startup timings'**
  String get aboutStartupTitle;

  /// No description provided for @aboutStartupChatList.
  ///
  /// In en, this message translates to:
  /// **'First chat list'**
  String get aboutStartupChatList;

  /// No description provided for @aboutStartupThread.
  ///
  /// In en, this message translates to:
  /// **'First conversation'**
  String get aboutStartupThread;

  /// No description provided for @aboutStartupWorkList.
  ///
  /// In en, this message translates to:
  /// **'First work list'**
  String get aboutStartupWorkList;

  /// No description provided for @aboutStartupCold.
  ///
  /// In en, this message translates to:
  /// **'Cold start · saved {cached} · from the Gateway {fresh}'**
  String aboutStartupCold(String cached, String fresh);

  /// No description provided for @aboutStartupWarm.
  ///
  /// In en, this message translates to:
  /// **'Warm start · saved {cached} · from the Gateway {fresh}'**
  String aboutStartupWarm(String cached, String fresh);

  /// No description provided for @aboutStartupMs.
  ///
  /// In en, this message translates to:
  /// **'{ms} ms'**
  String aboutStartupMs(int ms);

  /// No description provided for @aboutStartupNone.
  ///
  /// In en, this message translates to:
  /// **'not yet'**
  String get aboutStartupNone;

  /// No description provided for @settingsAi.
  ///
  /// In en, this message translates to:
  /// **'AI'**
  String get settingsAi;

  /// No description provided for @settingsProviders.
  ///
  /// In en, this message translates to:
  /// **'Model providers and default model'**
  String get settingsProviders;

  /// No description provided for @settingsMemory.
  ///
  /// In en, this message translates to:
  /// **'Memory'**
  String get settingsMemory;

  /// No description provided for @settingsModes.
  ///
  /// In en, this message translates to:
  /// **'Modes'**
  String get settingsModes;

  /// No description provided for @settingsNotificationsAndAccess.
  ///
  /// In en, this message translates to:
  /// **'Notifications and access'**
  String get settingsNotificationsAndAccess;

  /// No description provided for @settingsNotifications.
  ///
  /// In en, this message translates to:
  /// **'Notifications'**
  String get settingsNotifications;

  /// No description provided for @settingsCalendar.
  ///
  /// In en, this message translates to:
  /// **'Calendar and agent access'**
  String get settingsCalendar;

  /// No description provided for @accessProvidersReason.
  ///
  /// In en, this message translates to:
  /// **'Changing model providers needs a short approval from a browser.'**
  String get accessProvidersReason;

  /// No description provided for @providersDefaultModel.
  ///
  /// In en, this message translates to:
  /// **'Default model'**
  String get providersDefaultModel;

  /// No description provided for @providersList.
  ///
  /// In en, this message translates to:
  /// **'Providers'**
  String get providersList;

  /// No description provided for @providerChatGptPlan.
  ///
  /// In en, this message translates to:
  /// **'OpenAI (ChatGPT subscription)'**
  String get providerChatGptPlan;

  /// No description provided for @providersRow.
  ///
  /// In en, this message translates to:
  /// **'{api} · {count, plural, =1{1 model} other{{count} models}}'**
  String providersRow(String api, int count);

  /// No description provided for @providersReplaceKey.
  ///
  /// In en, this message translates to:
  /// **'Replace the API key'**
  String get providersReplaceKey;

  /// No description provided for @providersRemove.
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get providersRemove;

  /// No description provided for @providersRemoveTitle.
  ///
  /// In en, this message translates to:
  /// **'Remove {name} ({id})?'**
  String providersRemoveTitle(String name, String id);

  /// No description provided for @providersRemoveBody.
  ///
  /// In en, this message translates to:
  /// **'Its saved API key and models are removed from this Gateway.'**
  String get providersRemoveBody;

  /// No description provided for @providersAdd.
  ///
  /// In en, this message translates to:
  /// **'Add a provider'**
  String get providersAdd;

  /// No description provided for @providersAccounts.
  ///
  /// In en, this message translates to:
  /// **'Accounts'**
  String get providersAccounts;

  /// No description provided for @providersConnected.
  ///
  /// In en, this message translates to:
  /// **'Signed in'**
  String get providersConnected;

  /// No description provided for @providersNotConnected.
  ///
  /// In en, this message translates to:
  /// **'Not signed in'**
  String get providersNotConnected;

  /// No description provided for @providersSignOut.
  ///
  /// In en, this message translates to:
  /// **'Sign out'**
  String get providersSignOut;

  /// No description provided for @providersSignIn.
  ///
  /// In en, this message translates to:
  /// **'Sign in'**
  String get providersSignIn;

  /// No description provided for @providersApiKey.
  ///
  /// In en, this message translates to:
  /// **'API key'**
  String get providersApiKey;

  /// No description provided for @providersPreset.
  ///
  /// In en, this message translates to:
  /// **'Provider'**
  String get providersPreset;

  /// No description provided for @providersId.
  ///
  /// In en, this message translates to:
  /// **'Name on this Gateway'**
  String get providersId;

  /// No description provided for @providersBaseUrl.
  ///
  /// In en, this message translates to:
  /// **'Base URL'**
  String get providersBaseUrl;

  /// No description provided for @providersBaseUrlHint.
  ///
  /// In en, this message translates to:
  /// **'Change it only to go through a proxy. The API key is sent to this address.'**
  String get providersBaseUrlHint;

  /// No description provided for @providersBaseUrlLocalHint.
  ///
  /// In en, this message translates to:
  /// **'As seen from the Gateway: localhost is the Gateway\'s own computer or container.'**
  String get providersBaseUrlLocalHint;

  /// No description provided for @providersBaseUrlInvalid.
  ///
  /// In en, this message translates to:
  /// **'Enter an address that starts with http:// or https://, without a user name, password, ? or #.'**
  String get providersBaseUrlInvalid;

  /// No description provided for @providersChangeConnection.
  ///
  /// In en, this message translates to:
  /// **'Change'**
  String get providersChangeConnection;

  /// No description provided for @providersIdInvalid.
  ///
  /// In en, this message translates to:
  /// **'Use up to 80 letters, digits, dots, underscores or hyphens, starting with a letter or digit.'**
  String get providersIdInvalid;

  /// No description provided for @providersIdTaken.
  ///
  /// In en, this message translates to:
  /// **'Another provider already has this name.'**
  String get providersIdTaken;

  /// No description provided for @providersModelsChosen.
  ///
  /// In en, this message translates to:
  /// **'{chosen} of {total} models chosen'**
  String providersModelsChosen(int chosen, int total);

  /// No description provided for @providersModelSearch.
  ///
  /// In en, this message translates to:
  /// **'Search models'**
  String get providersModelSearch;

  /// No description provided for @providersSelectAll.
  ///
  /// In en, this message translates to:
  /// **'Select all'**
  String get providersSelectAll;

  /// No description provided for @providersClearAll.
  ///
  /// In en, this message translates to:
  /// **'Clear all'**
  String get providersClearAll;

  /// No description provided for @providersSelectShown.
  ///
  /// In en, this message translates to:
  /// **'Select shown'**
  String get providersSelectShown;

  /// No description provided for @providersClearShown.
  ///
  /// In en, this message translates to:
  /// **'Clear shown'**
  String get providersClearShown;

  /// No description provided for @providersModelsUpTo.
  ///
  /// In en, this message translates to:
  /// **'You can add up to {max} models.'**
  String providersModelsUpTo(int max);

  /// No description provided for @providersModelsAtLimit.
  ///
  /// In en, this message translates to:
  /// **'That is the most you can add: {max} models. Clear one to choose another.'**
  String providersModelsAtLimit(int max);

  /// No description provided for @providersModelChooseOne.
  ///
  /// In en, this message translates to:
  /// **'Choose at least one model.'**
  String get providersModelChooseOne;

  /// No description provided for @providersNoModelMatch.
  ///
  /// In en, this message translates to:
  /// **'No models match your search.'**
  String get providersNoModelMatch;

  /// No description provided for @providersPrice.
  ///
  /// In en, this message translates to:
  /// **'Price'**
  String get providersPrice;

  /// No description provided for @providersPriceSet.
  ///
  /// In en, this message translates to:
  /// **'Set price of {model}'**
  String providersPriceSet(String model);

  /// No description provided for @providersPriceHint.
  ///
  /// In en, this message translates to:
  /// **'US dollars for a million tokens. Leave every field empty for no price.'**
  String get providersPriceHint;

  /// No description provided for @providersPriceInput.
  ///
  /// In en, this message translates to:
  /// **'Input'**
  String get providersPriceInput;

  /// No description provided for @providersPriceOutput.
  ///
  /// In en, this message translates to:
  /// **'Output'**
  String get providersPriceOutput;

  /// No description provided for @providersPriceCacheRead.
  ///
  /// In en, this message translates to:
  /// **'Cache read (optional)'**
  String get providersPriceCacheRead;

  /// No description provided for @providersPriceCacheWrite.
  ///
  /// In en, this message translates to:
  /// **'Cache write (optional)'**
  String get providersPriceCacheWrite;

  /// No description provided for @providersPriceInvalid.
  ///
  /// In en, this message translates to:
  /// **'Enter a number, zero or more.'**
  String get providersPriceInvalid;

  /// No description provided for @providersPriceNote.
  ///
  /// In en, this message translates to:
  /// **'US\${input} in, US\${output} out'**
  String providersPriceNote(String input, String output);

  /// No description provided for @providersNoEndEvent.
  ///
  /// In en, this message translates to:
  /// **'Server sends no end signal'**
  String get providersNoEndEvent;

  /// No description provided for @providersNoEndEventDetail.
  ///
  /// In en, this message translates to:
  /// **'Turn this on only for a server whose replies always show as interrupted. A reply that is cut off then looks complete.'**
  String get providersNoEndEventDetail;

  /// No description provided for @providersMoreModels.
  ///
  /// In en, this message translates to:
  /// **'This address has more models than the {count} listed. Add others in models.json.'**
  String providersMoreModels(int count);

  /// No description provided for @providersNoModels.
  ///
  /// In en, this message translates to:
  /// **'This address listed no models.'**
  String get providersNoModels;

  /// No description provided for @providersNotSaved.
  ///
  /// In en, this message translates to:
  /// **'Not saved: {reason}'**
  String providersNotSaved(String reason);

  /// No description provided for @providersAddUnknown.
  ///
  /// In en, this message translates to:
  /// **'Not sure the Gateway saved this provider.'**
  String get providersAddUnknown;

  /// No description provided for @providersAddNotSaved.
  ///
  /// In en, this message translates to:
  /// **'The provider was not saved. You can try again.'**
  String get providersAddNotSaved;

  /// No description provided for @providersFindModels.
  ///
  /// In en, this message translates to:
  /// **'Find models'**
  String get providersFindModels;

  /// No description provided for @providersEditModels.
  ///
  /// In en, this message translates to:
  /// **'Edit models'**
  String get providersEditModels;

  /// No description provided for @providersListingModels.
  ///
  /// In en, this message translates to:
  /// **'Asking the address for its models…'**
  String get providersListingModels;

  /// No description provided for @providersListFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not list the models. {reason}\nYou can still remove saved models.'**
  String providersListFailed(String reason);

  /// No description provided for @providersModelNotListed.
  ///
  /// In en, this message translates to:
  /// **'Not listed by the address now'**
  String get providersModelNotListed;

  /// No description provided for @providersChangedElsewhere.
  ///
  /// In en, this message translates to:
  /// **'This provider was changed somewhere else. Your choices are kept on top of what is saved now. Check them and save again.'**
  String get providersChangedElsewhere;

  /// No description provided for @providersGoneElsewhere.
  ///
  /// In en, this message translates to:
  /// **'This provider was removed, or can no longer be changed here. Nothing was saved.'**
  String get providersGoneElsewhere;

  /// No description provided for @providersEditUnknown.
  ///
  /// In en, this message translates to:
  /// **'Not sure the Gateway saved the change.'**
  String get providersEditUnknown;

  /// No description provided for @providersEditNotSaved.
  ///
  /// In en, this message translates to:
  /// **'The change was not saved. You can try again.'**
  String get providersEditNotSaved;

  /// No description provided for @providersRemoveUsedTitle.
  ///
  /// In en, this message translates to:
  /// **'Remove a model that is in use?'**
  String get providersRemoveUsedTitle;

  /// No description provided for @providersRemoveUsedAfter.
  ///
  /// In en, this message translates to:
  /// **'After you save:'**
  String get providersRemoveUsedAfter;

  /// No description provided for @providersKeyUnknown.
  ///
  /// In en, this message translates to:
  /// **'Not sure the Gateway saved the key. You can save it again.'**
  String get providersKeyUnknown;

  /// No description provided for @providersSignInNote.
  ///
  /// In en, this message translates to:
  /// **'Sign in on the provider\'s own page. What to open and type is shown here.'**
  String get providersSignInNote;

  /// No description provided for @providersCopyAddress.
  ///
  /// In en, this message translates to:
  /// **'Copy address'**
  String get providersCopyAddress;

  /// No description provided for @providersCopyCode.
  ///
  /// In en, this message translates to:
  /// **'Copy code'**
  String get providersCopyCode;

  /// No description provided for @providersSignInCode.
  ///
  /// In en, this message translates to:
  /// **'Code: {code}'**
  String providersSignInCode(String code);

  /// No description provided for @providersSignInWaiting.
  ///
  /// In en, this message translates to:
  /// **'Waiting for the sign-in'**
  String get providersSignInWaiting;

  /// No description provided for @providersSignInExpired.
  ///
  /// In en, this message translates to:
  /// **'The sign-in expired. Start it again.'**
  String get providersSignInExpired;

  /// No description provided for @providersSignInGone.
  ///
  /// In en, this message translates to:
  /// **'This sign-in no longer exists, for example because the Gateway restarted. Start it again.'**
  String get providersSignInGone;

  /// No description provided for @providersSignInCancelled.
  ///
  /// In en, this message translates to:
  /// **'This sign-in was cancelled. A newer one may have replaced it. Start it again to go on.'**
  String get providersSignInCancelled;

  /// No description provided for @providersSignInAccessEnded.
  ///
  /// In en, this message translates to:
  /// **'The access from the browser ended, so this sign-in stopped. Ask for access, then sign in again.'**
  String get providersSignInAccessEnded;

  /// No description provided for @providersSignInUnreachable.
  ///
  /// In en, this message translates to:
  /// **'The Gateway can\'t be reached. Trying again.'**
  String get providersSignInUnreachable;

  /// No description provided for @providersSignInStartAgain.
  ///
  /// In en, this message translates to:
  /// **'Start again'**
  String get providersSignInStartAgain;

  /// No description provided for @providersSignInFailed.
  ///
  /// In en, this message translates to:
  /// **'The sign-in did not succeed.'**
  String get providersSignInFailed;

  /// No description provided for @providersSignInTo.
  ///
  /// In en, this message translates to:
  /// **'Sign in to {name}'**
  String providersSignInTo(String name);

  /// No description provided for @providersConsent.
  ///
  /// In en, this message translates to:
  /// **'I accept this provider\'s terms for use through pirc.'**
  String get providersConsent;

  /// No description provided for @providersOpenAddress.
  ///
  /// In en, this message translates to:
  /// **'Open this address and sign in:'**
  String get providersOpenAddress;

  /// No description provided for @providersSignedIn.
  ///
  /// In en, this message translates to:
  /// **'Signed in.'**
  String get providersSignedIn;

  /// No description provided for @providersContinueChatGpt.
  ///
  /// In en, this message translates to:
  /// **'Continue with ChatGPT'**
  String get providersContinueChatGpt;

  /// No description provided for @providersChatGptPlanNote.
  ///
  /// In en, this message translates to:
  /// **'Not signed in. Uses the usage included in your ChatGPT plan.'**
  String get providersChatGptPlanNote;

  /// No description provided for @providersChatGptConnected.
  ///
  /// In en, this message translates to:
  /// **'Signed in. Uses your ChatGPT plan.'**
  String get providersChatGptConnected;

  /// No description provided for @providersChatGptEnded.
  ///
  /// In en, this message translates to:
  /// **'Your ChatGPT sign-in ended. Sign in again.'**
  String get providersChatGptEnded;

  /// No description provided for @providersChatGptUpgrade.
  ///
  /// In en, this message translates to:
  /// **'Sign in again to use OpenAI\'s official sign-in'**
  String get providersChatGptUpgrade;

  /// No description provided for @providersChatGptSignInNote.
  ///
  /// In en, this message translates to:
  /// **'This uses the usage included in your ChatGPT plan. You sign in on OpenAI\'s own page; the address to open is shown here.'**
  String get providersChatGptSignInNote;

  /// No description provided for @providersChatGptOtherAccount.
  ///
  /// In en, this message translates to:
  /// **'Use a different account or workspace'**
  String get providersChatGptOtherAccount;

  /// No description provided for @providersChatGptPaste.
  ///
  /// In en, this message translates to:
  /// **'If the browser is on another device, the page at 127.0.0.1 does not load there. Copy its whole address and paste it here.'**
  String get providersChatGptPaste;

  /// No description provided for @providersChatGptDeclined.
  ///
  /// In en, this message translates to:
  /// **'The ChatGPT sign-in was not approved.'**
  String get providersChatGptDeclined;

  /// No description provided for @providersChatGptPlanNotGranted.
  ///
  /// In en, this message translates to:
  /// **'ChatGPT did not grant use of your plan, so you are not signed in. Try again and allow it.'**
  String get providersChatGptPlanNotGranted;

  /// No description provided for @providersChatGptAccountMismatch.
  ///
  /// In en, this message translates to:
  /// **'That is another ChatGPT account or workspace than the one kept here. To switch, choose “Use a different account or workspace”.'**
  String get providersChatGptAccountMismatch;

  /// No description provided for @providersChatGptUnverified.
  ///
  /// In en, this message translates to:
  /// **'The sign-in response could not be verified. Try again.'**
  String get providersChatGptUnverified;

  /// No description provided for @providersChatGptRevocationUnconfirmed.
  ///
  /// In en, this message translates to:
  /// **'Signed out here, but OpenAI did not confirm it. To be sure, disconnect pirc in your ChatGPT settings.'**
  String get providersChatGptRevocationUnconfirmed;

  /// No description provided for @providersManageUsage.
  ///
  /// In en, this message translates to:
  /// **'Manage usage'**
  String get providersManageUsage;

  /// No description provided for @providersManageUsageNote.
  ///
  /// In en, this message translates to:
  /// **'Opens your ChatGPT usage page'**
  String get providersManageUsageNote;

  /// No description provided for @chatGptPlanUsing.
  ///
  /// In en, this message translates to:
  /// **'Using ChatGPT plan'**
  String get chatGptPlanUsing;

  /// No description provided for @chatGptPlanIntroTitle.
  ///
  /// In en, this message translates to:
  /// **'You\'re using your ChatGPT plan'**
  String get chatGptPlanIntroTitle;

  /// No description provided for @chatGptPlanIntro.
  ///
  /// In en, this message translates to:
  /// **'Requests to this account\'s models use the usage included in your ChatGPT plan. pirc does not charge for them. You can see and manage your usage in the ChatGPT settings.'**
  String get chatGptPlanIntro;

  /// No description provided for @chatGptPlanGotIt.
  ///
  /// In en, this message translates to:
  /// **'Got it'**
  String get chatGptPlanGotIt;

  /// No description provided for @providersReplyDetail.
  ///
  /// In en, this message translates to:
  /// **'Reply detail'**
  String get providersReplyDetail;

  /// No description provided for @providersReplyDetailNote.
  ///
  /// In en, this message translates to:
  /// **'ChatGPT account replies. Applies from the next request.'**
  String get providersReplyDetailNote;

  /// No description provided for @providersReplyDetailLow.
  ///
  /// In en, this message translates to:
  /// **'Low'**
  String get providersReplyDetailLow;

  /// No description provided for @providersReplyDetailMedium.
  ///
  /// In en, this message translates to:
  /// **'Medium'**
  String get providersReplyDetailMedium;

  /// No description provided for @providersReplyDetailHigh.
  ///
  /// In en, this message translates to:
  /// **'High'**
  String get providersReplyDetailHigh;

  /// No description provided for @memoryRestore.
  ///
  /// In en, this message translates to:
  /// **'Restore'**
  String get memoryRestore;

  /// No description provided for @memoryForget.
  ///
  /// In en, this message translates to:
  /// **'Forget'**
  String get memoryForget;

  /// No description provided for @memoryProposals.
  ///
  /// In en, this message translates to:
  /// **'Waiting for your answer'**
  String get memoryProposals;

  /// No description provided for @memoryReject.
  ///
  /// In en, this message translates to:
  /// **'Reject'**
  String get memoryReject;

  /// No description provided for @memoryApprove.
  ///
  /// In en, this message translates to:
  /// **'Approve'**
  String get memoryApprove;

  /// No description provided for @memoryProposalAdd.
  ///
  /// In en, this message translates to:
  /// **'Add to memory'**
  String get memoryProposalAdd;

  /// No description provided for @memoryProposalReplace.
  ///
  /// In en, this message translates to:
  /// **'Change an entry'**
  String get memoryProposalReplace;

  /// No description provided for @memoryProposalRemove.
  ///
  /// In en, this message translates to:
  /// **'Remove an entry'**
  String get memoryProposalRemove;

  /// No description provided for @memoryProposalNow.
  ///
  /// In en, this message translates to:
  /// **'Now'**
  String get memoryProposalNow;

  /// No description provided for @memoryProposalNew.
  ///
  /// In en, this message translates to:
  /// **'Proposed'**
  String get memoryProposalNew;

  /// No description provided for @memoryProposalWords.
  ///
  /// In en, this message translates to:
  /// **'Your words'**
  String get memoryProposalWords;

  /// No description provided for @memoryProposalWordsIn.
  ///
  /// In en, this message translates to:
  /// **'Your words in \"{chat}\"'**
  String memoryProposalWordsIn(String chat);

  /// No description provided for @memoryAboutYou.
  ///
  /// In en, this message translates to:
  /// **'About you'**
  String get memoryAboutYou;

  /// No description provided for @memoryNone.
  ///
  /// In en, this message translates to:
  /// **'Nothing yet.'**
  String get memoryNone;

  /// No description provided for @memoryNotes.
  ///
  /// In en, this message translates to:
  /// **'Notes'**
  String get memoryNotes;

  /// No description provided for @memoryRemoved.
  ///
  /// In en, this message translates to:
  /// **'Removed'**
  String get memoryRemoved;

  /// No description provided for @projectNotes.
  ///
  /// In en, this message translates to:
  /// **'Project notes'**
  String get projectNotes;

  /// No description provided for @projectNotesCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =0{No notes} =1{1 note} other{{count} notes}}'**
  String projectNotesCount(int count);

  /// No description provided for @projectNotesOffline.
  ///
  /// In en, this message translates to:
  /// **'Node offline'**
  String get projectNotesOffline;

  /// No description provided for @projectNotesGatewayCopy.
  ///
  /// In en, this message translates to:
  /// **'The Node is offline. These are the Gateway\'s copies; you can forget notes when the Node is back.'**
  String get projectNotesGatewayCopy;

  /// No description provided for @projectNotesNodeUpdate.
  ///
  /// In en, this message translates to:
  /// **'Update the Node to forget notes here. These are the Gateway\'s copies.'**
  String get projectNotesNodeUpdate;

  /// No description provided for @projectNotesNotStarted.
  ///
  /// In en, this message translates to:
  /// **'Notes can be forgotten once a conversation in this repository has run.'**
  String get projectNotesNotStarted;

  /// No description provided for @projectNotesRolledBack.
  ///
  /// In en, this message translates to:
  /// **'The Node\'s notes are older than the Gateway\'s copy, as after restoring a backup. Conversations get no notes until you choose where to start.'**
  String get projectNotesRolledBack;

  /// No description provided for @projectNotesFromNode.
  ///
  /// In en, this message translates to:
  /// **'Start from the Node\'s copy'**
  String get projectNotesFromNode;

  /// No description provided for @projectNotesFromNodeLoses.
  ///
  /// In en, this message translates to:
  /// **'Notes learned after the backup are lost. Notes you forgot one by one stay forgotten. Notes you forgot all at once after the backup come back.'**
  String get projectNotesFromNodeLoses;

  /// No description provided for @projectNotesFromGateway.
  ///
  /// In en, this message translates to:
  /// **'Start from the Gateway\'s copy'**
  String get projectNotesFromGateway;

  /// No description provided for @projectNotesFromGatewayLoses.
  ///
  /// In en, this message translates to:
  /// **'The link from each restored note to the messages it was learned from is lost, and so is anything on the Node that the Gateway no longer has.'**
  String get projectNotesFromGatewayLoses;

  /// No description provided for @projectNotesShared.
  ///
  /// In en, this message translates to:
  /// **'Other people also have notes in this repository.'**
  String get projectNotesShared;

  /// No description provided for @projectNotesStart.
  ///
  /// In en, this message translates to:
  /// **'Start'**
  String get projectNotesStart;

  /// No description provided for @projectNotesReplaced.
  ///
  /// In en, this message translates to:
  /// **'Replaced by a newer note'**
  String get projectNotesReplaced;

  /// No description provided for @projectNotesRemoveAll.
  ///
  /// In en, this message translates to:
  /// **'Forget all notes'**
  String get projectNotesRemoveAll;

  /// No description provided for @projectNotesRemoveAllMessage.
  ///
  /// In en, this message translates to:
  /// **'Every note of yours for this repository is forgotten. This cannot be undone.'**
  String get projectNotesRemoveAllMessage;

  /// No description provided for @projectNotesOmitted.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 note is left out of each request for size; the newest and most relevant go first.} other{{count} notes are left out of each request for size; the newest and most relevant go first.}}'**
  String projectNotesOmitted(int count);

  /// No description provided for @projectNotesNone.
  ///
  /// In en, this message translates to:
  /// **'No notes.'**
  String get projectNotesNone;

  /// No description provided for @projectNotesSkipped.
  ///
  /// In en, this message translates to:
  /// **'Not learned from'**
  String get projectNotesSkipped;

  /// No description provided for @projectNotesSkippedInvalid.
  ///
  /// In en, this message translates to:
  /// **'The model gave no usable answer'**
  String get projectNotesSkippedInvalid;

  /// No description provided for @projectNotesSkippedCutOff.
  ///
  /// In en, this message translates to:
  /// **'The model\'s answer was cut off'**
  String get projectNotesSkippedCutOff;

  /// No description provided for @projectNotesSkippedTooLarge.
  ///
  /// In en, this message translates to:
  /// **'The exchange is too large'**
  String get projectNotesSkippedTooLarge;

  /// No description provided for @pushTargets.
  ///
  /// In en, this message translates to:
  /// **'Where notifications go'**
  String get pushTargets;

  /// No description provided for @pushNone.
  ///
  /// In en, this message translates to:
  /// **'No device receives notifications yet.'**
  String get pushNone;

  /// No description provided for @pushFailing.
  ///
  /// In en, this message translates to:
  /// **'Delivery is failing'**
  String get pushFailing;

  /// No description provided for @pushSendTest.
  ///
  /// In en, this message translates to:
  /// **'Send a test'**
  String get pushSendTest;

  /// No description provided for @pushSent.
  ///
  /// In en, this message translates to:
  /// **'Sent to {count} targets.'**
  String pushSent(int count);

  /// No description provided for @notificationChecking.
  ///
  /// In en, this message translates to:
  /// **'Reconnecting and checking the latest state'**
  String get notificationChecking;

  /// No description provided for @notificationHandled.
  ///
  /// In en, this message translates to:
  /// **'This was already handled'**
  String get notificationHandled;

  /// No description provided for @notificationExpired.
  ///
  /// In en, this message translates to:
  /// **'This question expired'**
  String get notificationExpired;

  /// No description provided for @notificationExpiredDetail.
  ///
  /// In en, this message translates to:
  /// **'It can no longer be answered.'**
  String get notificationExpiredDetail;

  /// No description provided for @notificationOffline.
  ///
  /// In en, this message translates to:
  /// **'Could not check the latest state'**
  String get notificationOffline;

  /// No description provided for @notificationChoiceKept.
  ///
  /// In en, this message translates to:
  /// **'Your choice is kept: {choice}'**
  String notificationChoiceKept(String choice);

  /// No description provided for @notificationOpenConversation.
  ///
  /// In en, this message translates to:
  /// **'Open conversation'**
  String get notificationOpenConversation;

  /// No description provided for @answerSheetTitle.
  ///
  /// In en, this message translates to:
  /// **'Confirm your answer'**
  String get answerSheetTitle;

  /// No description provided for @answerSheetCheckedHere.
  ///
  /// In en, this message translates to:
  /// **'From the notification · checked at {time}: the question is still open, control on this device'**
  String answerSheetCheckedHere(String time);

  /// No description provided for @answerSheetChecked.
  ///
  /// In en, this message translates to:
  /// **'From the notification · checked at {time}: the question is still open'**
  String answerSheetChecked(String time);

  /// No description provided for @answerSheetControlledBy.
  ///
  /// In en, this message translates to:
  /// **'Controlled by {name}. Take control to send.'**
  String answerSheetControlledBy(String name);

  /// No description provided for @answerSheetTakeControl.
  ///
  /// In en, this message translates to:
  /// **'Take control'**
  String get answerSheetTakeControl;

  /// No description provided for @answerSheetSend.
  ///
  /// In en, this message translates to:
  /// **'Send answer'**
  String get answerSheetSend;

  /// No description provided for @pushThisPhoneOn.
  ///
  /// In en, this message translates to:
  /// **'This phone gets notifications'**
  String get pushThisPhoneOn;

  /// No description provided for @pushThisPhoneOff.
  ///
  /// In en, this message translates to:
  /// **'This phone gets no notifications'**
  String get pushThisPhoneOff;

  /// No description provided for @pushConnecting.
  ///
  /// In en, this message translates to:
  /// **'Connecting to the distributor…'**
  String get pushConnecting;

  /// No description provided for @pushSetupFailed.
  ///
  /// In en, this message translates to:
  /// **'Push could not be set up'**
  String get pushSetupFailed;

  /// No description provided for @pushLastDelivered.
  ///
  /// In en, this message translates to:
  /// **'last delivered {time}'**
  String pushLastDelivered(String time);

  /// No description provided for @pushThisDevice.
  ///
  /// In en, this message translates to:
  /// **'This phone'**
  String get pushThisDevice;

  /// No description provided for @pushOn.
  ///
  /// In en, this message translates to:
  /// **'Push notifications'**
  String get pushOn;

  /// No description provided for @pushDistributor.
  ///
  /// In en, this message translates to:
  /// **'Distributor'**
  String get pushDistributor;

  /// No description provided for @pushChooseDistributor.
  ///
  /// In en, this message translates to:
  /// **'Choose'**
  String get pushChooseDistributor;

  /// No description provided for @pushNoDistributor.
  ///
  /// In en, this message translates to:
  /// **'No UnifiedPush distributor is installed. Install one, such as ntfy, then come back to turn push on.'**
  String get pushNoDistributor;

  /// No description provided for @pushConflict.
  ///
  /// In en, this message translates to:
  /// **'These settings were changed elsewhere. The current values are shown; make your change again.'**
  String get pushConflict;

  /// No description provided for @pushTargetGone.
  ///
  /// In en, this message translates to:
  /// **'The Gateway no longer has this phone. Turn push off and on again.'**
  String get pushTargetGone;

  /// No description provided for @pushCategories.
  ///
  /// In en, this message translates to:
  /// **'Categories'**
  String get pushCategories;

  /// No description provided for @pushCategoryNeedsYou.
  ///
  /// In en, this message translates to:
  /// **'Needs you'**
  String get pushCategoryNeedsYou;

  /// No description provided for @pushCategoryNeedsYouNote.
  ///
  /// In en, this message translates to:
  /// **'Questions, missed runs, model approvals, budget requests, handovers'**
  String get pushCategoryNeedsYouNote;

  /// No description provided for @pushCategoryDone.
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get pushCategoryDone;

  /// No description provided for @pushCategoryDoneNote.
  ///
  /// In en, this message translates to:
  /// **'Finished schedules, pot replies, what pots noticed'**
  String get pushCategoryDoneNote;

  /// No description provided for @pushCategoryProgress.
  ///
  /// In en, this message translates to:
  /// **'Progress'**
  String get pushCategoryProgress;

  /// No description provided for @pushCategoryProgressNote.
  ///
  /// In en, this message translates to:
  /// **'A pot opening work'**
  String get pushCategoryProgressNote;

  /// No description provided for @pushCategoryCalendar.
  ///
  /// In en, this message translates to:
  /// **'Calendar reminders'**
  String get pushCategoryCalendar;

  /// No description provided for @pushCategoryCalendarNote.
  ///
  /// In en, this message translates to:
  /// **'Reminders of your events'**
  String get pushCategoryCalendarNote;

  /// No description provided for @pushLevelImmediate.
  ///
  /// In en, this message translates to:
  /// **'At once'**
  String get pushLevelImmediate;

  /// No description provided for @pushLevelDigest.
  ///
  /// In en, this message translates to:
  /// **'Summary'**
  String get pushLevelDigest;

  /// No description provided for @pushLevelOff.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get pushLevelOff;

  /// No description provided for @pushDigestAt.
  ///
  /// In en, this message translates to:
  /// **'Summary time'**
  String get pushDigestAt;

  /// No description provided for @pushDigestAtNote.
  ///
  /// In en, this message translates to:
  /// **'Items set to Summary arrive together once a day.'**
  String get pushDigestAtNote;

  /// No description provided for @pushQuietHours.
  ///
  /// In en, this message translates to:
  /// **'Quiet hours'**
  String get pushQuietHours;

  /// No description provided for @pushQuietHoursNote.
  ///
  /// In en, this message translates to:
  /// **'Needs-you items arrive silently; done and progress wait for the summary when quiet hours end.'**
  String get pushQuietHoursNote;

  /// No description provided for @pushQuietStart.
  ///
  /// In en, this message translates to:
  /// **'Starts'**
  String get pushQuietStart;

  /// No description provided for @pushQuietEnd.
  ///
  /// In en, this message translates to:
  /// **'Ends'**
  String get pushQuietEnd;

  /// No description provided for @pushLockScreen.
  ///
  /// In en, this message translates to:
  /// **'Lock screen'**
  String get pushLockScreen;

  /// No description provided for @pushLockScreenShows.
  ///
  /// In en, this message translates to:
  /// **'Show'**
  String get pushLockScreenShows;

  /// No description provided for @pushLockHidden.
  ///
  /// In en, this message translates to:
  /// **'No content'**
  String get pushLockHidden;

  /// No description provided for @pushLockTitle.
  ///
  /// In en, this message translates to:
  /// **'Title only'**
  String get pushLockTitle;

  /// No description provided for @pushLockFull.
  ///
  /// In en, this message translates to:
  /// **'Everything'**
  String get pushLockFull;

  /// No description provided for @pushLockScreenNote.
  ///
  /// In en, this message translates to:
  /// **'Android shows only the title when its lock screen setting hides sensitive notification content (Settings → Notifications → Notifications on lock screen). With that setting off, Android shows the whole notification; \"No content\" always hides it.'**
  String get pushLockScreenNote;

  /// No description provided for @pushTimeZone.
  ///
  /// In en, this message translates to:
  /// **'Times are in {zone}.'**
  String pushTimeZone(String zone);

  /// No description provided for @pushThisBrowser.
  ///
  /// In en, this message translates to:
  /// **'This browser'**
  String get pushThisBrowser;

  /// No description provided for @pushWebOn.
  ///
  /// In en, this message translates to:
  /// **'This browser gets notifications'**
  String get pushWebOn;

  /// No description provided for @pushWebOff.
  ///
  /// In en, this message translates to:
  /// **'This browser gets no notifications'**
  String get pushWebOff;

  /// No description provided for @pushWebAsking.
  ///
  /// In en, this message translates to:
  /// **'Waiting for your answer to the browser…'**
  String get pushWebAsking;

  /// No description provided for @pushWebTurningOn.
  ///
  /// In en, this message translates to:
  /// **'Turning on…'**
  String get pushWebTurningOn;

  /// No description provided for @pushWebTurningOff.
  ///
  /// In en, this message translates to:
  /// **'Turning off…'**
  String get pushWebTurningOff;

  /// No description provided for @pushWebShared.
  ///
  /// In en, this message translates to:
  /// **'Off on a shared computer: notifications show names and message text, and arrive after the tab is closed. To use them, turn off \"This is a shared computer\" in Settings → Account and this device.'**
  String get pushWebShared;

  /// No description provided for @pushWebInsecure.
  ///
  /// In en, this message translates to:
  /// **'Notifications need https. Open pirc at its https address.'**
  String get pushWebInsecure;

  /// No description provided for @pushWebHomeScreen.
  ///
  /// In en, this message translates to:
  /// **'On iPhone and iPad, notifications work only in pirc added to the Home Screen (iOS 16.4 or later). Add it from the Share menu, then open it from the Home Screen.'**
  String get pushWebHomeScreen;

  /// No description provided for @pushWebUnsupported.
  ///
  /// In en, this message translates to:
  /// **'This browser does not support Web Push. A private window can also turn it off.'**
  String get pushWebUnsupported;

  /// No description provided for @pushWebBlocked.
  ///
  /// In en, this message translates to:
  /// **'The browser blocks notifications from this site. Only the site settings of the browser can allow them again.'**
  String get pushWebBlocked;

  /// No description provided for @pushWebDismissed.
  ///
  /// In en, this message translates to:
  /// **'Notifications were not allowed. Try again and choose to allow them.'**
  String get pushWebDismissed;

  /// No description provided for @pushWebUnanswered.
  ///
  /// In en, this message translates to:
  /// **'The browser did not answer. Look for its permission question near the address bar, then try again.'**
  String get pushWebUnanswered;

  /// No description provided for @pushWebNoWorker.
  ///
  /// In en, this message translates to:
  /// **'pirc\'s background service is not running in this browser. Reload the page, then try again.'**
  String get pushWebNoWorker;

  /// No description provided for @pushWebSubscribeFailed.
  ///
  /// In en, this message translates to:
  /// **'The browser could not register with its push service. Check the network and try again. Some browsers block push services in their privacy settings.'**
  String get pushWebSubscribeFailed;

  /// No description provided for @pushWebGatewayRefused.
  ///
  /// In en, this message translates to:
  /// **'The Gateway did not accept this browser. Try again.'**
  String get pushWebGatewayRefused;

  /// No description provided for @pushWebGatewayUnknown.
  ///
  /// In en, this message translates to:
  /// **'Not sure the Gateway got this browser\'s subscription. Try again.'**
  String get pushWebGatewayUnknown;

  /// No description provided for @pushWebTurnOffFailed.
  ///
  /// In en, this message translates to:
  /// **'The browser could not turn notifications off. Try again, or block notifications from this site in the browser\'s settings.'**
  String get pushWebTurnOffFailed;

  /// No description provided for @pushWebStillListed.
  ///
  /// In en, this message translates to:
  /// **'This browser gets no more notifications, but the Gateway could not be told and may still list it. The Gateway drops it when a notification cannot be delivered, or you can remove it under \"Where notifications go\".'**
  String get pushWebStillListed;

  /// No description provided for @pushWebDropped.
  ///
  /// In en, this message translates to:
  /// **'The browser dropped this subscription. Turn notifications on again.'**
  String get pushWebDropped;

  /// No description provided for @pushWebKeyChanged.
  ///
  /// In en, this message translates to:
  /// **'The Gateway\'s push key changed, so this subscription no longer works. Turn notifications on again.'**
  String get pushWebKeyChanged;

  /// No description provided for @pushWebGone.
  ///
  /// In en, this message translates to:
  /// **'The Gateway no longer has this browser. Turn notifications on again.'**
  String get pushWebGone;

  /// No description provided for @pushWebUnconfirmed.
  ///
  /// In en, this message translates to:
  /// **'The Gateway has not confirmed this browser yet. Try again.'**
  String get pushWebUnconfirmed;

  /// No description provided for @pushWebTurnOnAgain.
  ///
  /// In en, this message translates to:
  /// **'Turn on again'**
  String get pushWebTurnOnAgain;

  /// No description provided for @pushWebTestUnknown.
  ///
  /// In en, this message translates to:
  /// **'Not sure the test notification was sent. Check this browser\'s notifications.'**
  String get pushWebTestUnknown;

  /// No description provided for @pushPermissionTitle.
  ///
  /// In en, this message translates to:
  /// **'Permission'**
  String get pushPermissionTitle;

  /// No description provided for @pushPermissionGranted.
  ///
  /// In en, this message translates to:
  /// **'pirc may show notifications'**
  String get pushPermissionGranted;

  /// No description provided for @pushPermissionDenied.
  ///
  /// In en, this message translates to:
  /// **'Android does not let pirc show notifications'**
  String get pushPermissionDenied;

  /// No description provided for @pushPermissionAsk.
  ///
  /// In en, this message translates to:
  /// **'Allow'**
  String get pushPermissionAsk;

  /// No description provided for @pushChannelsNote.
  ///
  /// In en, this message translates to:
  /// **'Sound, vibration and pop-ups are set per category in Android\'s notification settings.'**
  String get pushChannelsNote;

  /// No description provided for @pushOpenSystemSettings.
  ///
  /// In en, this message translates to:
  /// **'Open system notification settings'**
  String get pushOpenSystemSettings;

  /// No description provided for @pushStyle.
  ///
  /// In en, this message translates to:
  /// **'Style'**
  String get pushStyle;

  /// No description provided for @quickReplyOverlay.
  ///
  /// In en, this message translates to:
  /// **'Quick reply over other apps'**
  String get quickReplyOverlay;

  /// No description provided for @quickReplyOverlayNote.
  ///
  /// In en, this message translates to:
  /// **'Shows the question and its choices over other apps, and checks the latest state before you can send. Needs \"Display over other apps\"; without it a normal notification is shown.'**
  String get quickReplyOverlayNote;

  /// No description provided for @quickReplyOverlayWaiting.
  ///
  /// In en, this message translates to:
  /// **'Off until \"Display over other apps\" is allowed.'**
  String get quickReplyOverlayWaiting;

  /// No description provided for @calendarAllowRead.
  ///
  /// In en, this message translates to:
  /// **'Agents may read the calendar'**
  String get calendarAllowRead;

  /// No description provided for @calendarAllowPropose.
  ///
  /// In en, this message translates to:
  /// **'Agents may propose changes'**
  String get calendarAllowPropose;

  /// No description provided for @calendarAllowProposeNote.
  ///
  /// In en, this message translates to:
  /// **'Each change waits for your answer in the conversation.'**
  String get calendarAllowProposeNote;

  /// No description provided for @modesNoWarnings.
  ///
  /// In en, this message translates to:
  /// **'The Gateway does not report mode files or their warnings yet; see its log.'**
  String get modesNoWarnings;

  /// No description provided for @transitionTitle.
  ///
  /// In en, this message translates to:
  /// **'Switching hosts'**
  String get transitionTitle;

  /// No description provided for @transitionCancelled.
  ///
  /// In en, this message translates to:
  /// **'The switch was cancelled; the work stays where it was.'**
  String get transitionCancelled;

  /// No description provided for @transitionStopping.
  ///
  /// In en, this message translates to:
  /// **'Stopping work on the current host'**
  String get transitionStopping;

  /// No description provided for @transitionRevoking.
  ///
  /// In en, this message translates to:
  /// **'Confirming its access is removed'**
  String get transitionRevoking;

  /// No description provided for @transitionPreparing.
  ///
  /// In en, this message translates to:
  /// **'Preparing the new host'**
  String get transitionPreparing;

  /// No description provided for @transitionSwitched.
  ///
  /// In en, this message translates to:
  /// **'Switched'**
  String get transitionSwitched;

  /// No description provided for @transitionSourceOffline.
  ///
  /// In en, this message translates to:
  /// **'The current host is offline. Nothing starts on the new host before it confirms.'**
  String get transitionSourceOffline;

  /// No description provided for @transitionNeedsAck.
  ///
  /// In en, this message translates to:
  /// **'Some access could not be proven removed.'**
  String get transitionNeedsAck;

  /// No description provided for @transitionNeedsAuthority.
  ///
  /// In en, this message translates to:
  /// **'The permission to switch expired. Renew it to continue.'**
  String get transitionNeedsAuthority;

  /// No description provided for @transitionUncertain.
  ///
  /// In en, this message translates to:
  /// **'Not sure the last step arrived. Waiting for the host.'**
  String get transitionUncertain;

  /// No description provided for @transitionBlocked.
  ///
  /// In en, this message translates to:
  /// **'Something from the old environment is still running. The switch cannot continue until it stops.'**
  String get transitionBlocked;

  /// No description provided for @transitionReviewRequired.
  ///
  /// In en, this message translates to:
  /// **'The switch did not start because what you reviewed has changed. Cancel it, then preview again.'**
  String get transitionReviewRequired;

  /// No description provided for @transitionCancelling.
  ///
  /// In en, this message translates to:
  /// **'Cancelling, waiting for {host}.'**
  String transitionCancelling(String host);

  /// No description provided for @transitionNothingStarted.
  ///
  /// In en, this message translates to:
  /// **'Nothing has started there yet.'**
  String get transitionNothingStarted;

  /// No description provided for @transitionAccessUnproven.
  ///
  /// In en, this message translates to:
  /// **'Old access could not be proven removed.'**
  String get transitionAccessUnproven;

  /// No description provided for @transitionAckAll.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, one{Continuing confirms this item:} other{Continuing confirms all {count} items:}}'**
  String transitionAckAll(int count);

  /// No description provided for @transitionItem.
  ///
  /// In en, this message translates to:
  /// **'{what}: {count}'**
  String transitionItem(String what, int count);

  /// No description provided for @transitionItemWhy.
  ///
  /// In en, this message translates to:
  /// **'{what}: {count}, {why}'**
  String transitionItemWhy(String what, int count, String why);

  /// No description provided for @transitionItemBrowser.
  ///
  /// In en, this message translates to:
  /// **'Browser'**
  String get transitionItemBrowser;

  /// No description provided for @transitionItemHostCommand.
  ///
  /// In en, this message translates to:
  /// **'Approved command on the host'**
  String get transitionItemHostCommand;

  /// No description provided for @transitionItemHostTerminal.
  ///
  /// In en, this message translates to:
  /// **'Terminal on the host'**
  String get transitionItemHostTerminal;

  /// No description provided for @transitionItemTerminal.
  ///
  /// In en, this message translates to:
  /// **'Terminal'**
  String get transitionItemTerminal;

  /// No description provided for @transitionItemSandbox.
  ///
  /// In en, this message translates to:
  /// **'Sandboxed process'**
  String get transitionItemSandbox;

  /// No description provided for @transitionItemProxy.
  ///
  /// In en, this message translates to:
  /// **'Network access'**
  String get transitionItemProxy;

  /// No description provided for @transitionItemContainment.
  ///
  /// In en, this message translates to:
  /// **'Processes this host cannot contain'**
  String get transitionItemContainment;

  /// No description provided for @transitionItemLegacy.
  ///
  /// In en, this message translates to:
  /// **'Work from before it was recorded'**
  String get transitionItemLegacy;

  /// No description provided for @transitionItemUnattributed.
  ///
  /// In en, this message translates to:
  /// **'Work that cannot be matched to a folder'**
  String get transitionItemUnattributed;

  /// No description provided for @transitionWhyUnwatched.
  ///
  /// In en, this message translates to:
  /// **'no longer watched'**
  String get transitionWhyUnwatched;

  /// No description provided for @transitionWhyUnconfirmed.
  ///
  /// In en, this message translates to:
  /// **'not confirmed stopped'**
  String get transitionWhyUnconfirmed;

  /// No description provided for @transitionWhyRunning.
  ///
  /// In en, this message translates to:
  /// **'still running'**
  String get transitionWhyRunning;

  /// No description provided for @transitionWhyEffects.
  ///
  /// In en, this message translates to:
  /// **'its effects may remain'**
  String get transitionWhyEffects;

  /// No description provided for @transitionErrorControl.
  ///
  /// In en, this message translates to:
  /// **'Another device has control.'**
  String get transitionErrorControl;

  /// No description provided for @transitionErrorChangedList.
  ///
  /// In en, this message translates to:
  /// **'The list to confirm has changed. Review it again.'**
  String get transitionErrorChangedList;

  /// No description provided for @transitionErrorUnproven.
  ///
  /// In en, this message translates to:
  /// **'Old access is not confirmed removed yet.'**
  String get transitionErrorUnproven;

  /// No description provided for @transitionErrorFinished.
  ///
  /// In en, this message translates to:
  /// **'The switch had already finished.'**
  String get transitionErrorFinished;

  /// No description provided for @transitionErrorCancelled.
  ///
  /// In en, this message translates to:
  /// **'The switch had already been cancelled.'**
  String get transitionErrorCancelled;

  /// No description provided for @transitionErrorStopping.
  ///
  /// In en, this message translates to:
  /// **'Work is still stopping. Try again shortly.'**
  String get transitionErrorStopping;

  /// No description provided for @transitionErrorOther.
  ///
  /// In en, this message translates to:
  /// **'That step did not complete. The switch is unchanged.'**
  String get transitionErrorOther;

  /// No description provided for @transitionPlanChanged.
  ///
  /// In en, this message translates to:
  /// **'The plan changed. Preview the switch again.'**
  String get transitionPlanChanged;

  /// No description provided for @transitionAcknowledge.
  ///
  /// In en, this message translates to:
  /// **'Continue anyway'**
  String get transitionAcknowledge;

  /// No description provided for @transitionReauthorize.
  ///
  /// In en, this message translates to:
  /// **'Renew permission'**
  String get transitionReauthorize;

  /// No description provided for @transitionCancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel the switch'**
  String get transitionCancel;

  /// No description provided for @composerTransitioning.
  ///
  /// In en, this message translates to:
  /// **'Switching hosts. Your draft is kept.'**
  String get composerTransitioning;

  /// No description provided for @envFolders.
  ///
  /// In en, this message translates to:
  /// **'Folders and their rights'**
  String get envFolders;

  /// No description provided for @envRead.
  ///
  /// In en, this message translates to:
  /// **'Read only'**
  String get envRead;

  /// No description provided for @envReadAroundWorkspace.
  ///
  /// In en, this message translates to:
  /// **'Read only. The workspace inside stays writable.'**
  String get envReadAroundWorkspace;

  /// No description provided for @envWrite.
  ///
  /// In en, this message translates to:
  /// **'May write'**
  String get envWrite;

  /// No description provided for @envDeny.
  ///
  /// In en, this message translates to:
  /// **'No access'**
  String get envDeny;

  /// No description provided for @envRevoke.
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get envRevoke;

  /// No description provided for @envAddFolder.
  ///
  /// In en, this message translates to:
  /// **'Add a folder'**
  String get envAddFolder;

  /// No description provided for @envFolderNext.
  ///
  /// In en, this message translates to:
  /// **'Applies from the next message. What is running keeps the access it had.'**
  String get envFolderNext;

  /// No description provided for @envFolderNextWaiting.
  ///
  /// In en, this message translates to:
  /// **'The changes apply from the next message. What is running now, in the background too, and open terminals keep the access they had.'**
  String get envFolderNextWaiting;

  /// No description provided for @envFolderDenyStops.
  ///
  /// In en, this message translates to:
  /// **'Stops what is running in this conversation.'**
  String get envFolderDenyStops;

  /// No description provided for @envFolderPath.
  ///
  /// In en, this message translates to:
  /// **'Folder path on the host'**
  String get envFolderPath;

  /// No description provided for @envSwitch.
  ///
  /// In en, this message translates to:
  /// **'Switch host…'**
  String get envSwitch;

  /// No description provided for @envSwitchTo.
  ///
  /// In en, this message translates to:
  /// **'Switch to'**
  String get envSwitchTo;

  /// No description provided for @envPreviewTitle.
  ///
  /// In en, this message translates to:
  /// **'Switch to {target}?'**
  String envPreviewTitle(String target);

  /// No description provided for @envPreviewStops.
  ///
  /// In en, this message translates to:
  /// **'Running work, terminals and the browser stop on the current host.'**
  String get envPreviewStops;

  /// No description provided for @envPreviewStays.
  ///
  /// In en, this message translates to:
  /// **'The conversation, its tasks and your drafts stay. Files are not copied.'**
  String get envPreviewStays;

  /// No description provided for @envConfirm.
  ///
  /// In en, this message translates to:
  /// **'Switch'**
  String get envConfirm;

  /// No description provided for @envBlockedCrossNode.
  ///
  /// In en, this message translates to:
  /// **'Moving to another host is not available yet.'**
  String get envBlockedCrossNode;

  /// No description provided for @envBlockedPendingWork.
  ///
  /// In en, this message translates to:
  /// **'Work is still running here.'**
  String get envBlockedPendingWork;

  /// No description provided for @envBlockedNode.
  ///
  /// In en, this message translates to:
  /// **'The host is offline or cannot do this.'**
  String get envBlockedNode;

  /// No description provided for @envBlockedUnchanged.
  ///
  /// In en, this message translates to:
  /// **'This is the current environment.'**
  String get envBlockedUnchanged;

  /// No description provided for @envBlockedResource.
  ///
  /// In en, this message translates to:
  /// **'A folder or resource is missing on the target.'**
  String get envBlockedResource;

  /// No description provided for @envBlockedUnderWay.
  ///
  /// In en, this message translates to:
  /// **'A switch is already under way.'**
  String get envBlockedUnderWay;

  /// No description provided for @envBlockedOverlap.
  ///
  /// In en, this message translates to:
  /// **'The folder overlaps one that needs review.'**
  String get envBlockedOverlap;

  /// No description provided for @envBlockedPolicy.
  ///
  /// In en, this message translates to:
  /// **'The new folder has different host rules.'**
  String get envBlockedPolicy;

  /// No description provided for @envBlockedMode.
  ///
  /// In en, this message translates to:
  /// **'The new folder does not offer this conversation\'s mode.'**
  String get envBlockedMode;

  /// No description provided for @envBlockedTarget.
  ///
  /// In en, this message translates to:
  /// **'The host cannot set up the new folder.'**
  String get envBlockedTarget;

  /// No description provided for @envBlockedOther.
  ///
  /// In en, this message translates to:
  /// **'This switch is not possible right now.'**
  String get envBlockedOther;

  /// No description provided for @envPreviewUnobserved.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, one{1 item from before cannot be proven stopped. You will be asked to confirm it.} other{{count} items from before cannot be proven stopped. You will be asked to confirm them.}}'**
  String envPreviewUnobserved(int count);

  /// No description provided for @scopeOccurrence.
  ///
  /// In en, this message translates to:
  /// **'This one'**
  String get scopeOccurrence;

  /// No description provided for @scopeFollowing.
  ///
  /// In en, this message translates to:
  /// **'This and later ones'**
  String get scopeFollowing;

  /// No description provided for @scopeSeries.
  ///
  /// In en, this message translates to:
  /// **'The whole series'**
  String get scopeSeries;

  /// No description provided for @eventNew.
  ///
  /// In en, this message translates to:
  /// **'New event'**
  String get eventNew;

  /// No description provided for @eventEdit.
  ///
  /// In en, this message translates to:
  /// **'Edit'**
  String get eventEdit;

  /// No description provided for @eventTitle.
  ///
  /// In en, this message translates to:
  /// **'Title'**
  String get eventTitle;

  /// No description provided for @eventAllDay.
  ///
  /// In en, this message translates to:
  /// **'All day'**
  String get eventAllDay;

  /// No description provided for @eventAllDaySpan.
  ///
  /// In en, this message translates to:
  /// **'All day, {first} – {last}'**
  String eventAllDaySpan(String first, String last);

  /// No description provided for @eventStart.
  ///
  /// In en, this message translates to:
  /// **'Starts (YYYY-MM-DD)'**
  String get eventStart;

  /// No description provided for @eventTime.
  ///
  /// In en, this message translates to:
  /// **'Time (HH:mm)'**
  String get eventTime;

  /// No description provided for @eventEnd.
  ///
  /// In en, this message translates to:
  /// **'Ends (YYYY-MM-DD)'**
  String get eventEnd;

  /// No description provided for @eventRepeat.
  ///
  /// In en, this message translates to:
  /// **'Repeat'**
  String get eventRepeat;

  /// No description provided for @repeatNone.
  ///
  /// In en, this message translates to:
  /// **'Does not repeat'**
  String get repeatNone;

  /// No description provided for @repeatDaily.
  ///
  /// In en, this message translates to:
  /// **'Every day'**
  String get repeatDaily;

  /// No description provided for @repeatWeekly.
  ///
  /// In en, this message translates to:
  /// **'Every week'**
  String get repeatWeekly;

  /// No description provided for @repeatMonthly.
  ///
  /// In en, this message translates to:
  /// **'Every month'**
  String get repeatMonthly;

  /// No description provided for @repeatYearly.
  ///
  /// In en, this message translates to:
  /// **'Every year'**
  String get repeatYearly;

  /// No description provided for @eventLocation.
  ///
  /// In en, this message translates to:
  /// **'Place'**
  String get eventLocation;

  /// No description provided for @eventNotes.
  ///
  /// In en, this message translates to:
  /// **'Notes'**
  String get eventNotes;

  /// No description provided for @timeZoneUse.
  ///
  /// In en, this message translates to:
  /// **'Use {zone}'**
  String timeZoneUse(String zone);

  /// No description provided for @timeZoneUseNote.
  ///
  /// In en, this message translates to:
  /// **'Instead of the fixed {offset}. The times on the clock stay and follow clock changes.'**
  String timeZoneUseNote(String offset);

  /// No description provided for @eventZone.
  ///
  /// In en, this message translates to:
  /// **'Time zone of this event: {zone}'**
  String eventZone(String zone);

  /// No description provided for @eventTimesInZone.
  ///
  /// In en, this message translates to:
  /// **'The times are in {zone}.'**
  String eventTimesInZone(String zone);

  /// No description provided for @eventSavedInCalendarZone.
  ///
  /// In en, this message translates to:
  /// **'Saved time in your calendar ({zone}): {time}'**
  String eventSavedInCalendarZone(String zone, String time);

  /// No description provided for @eventReminder.
  ///
  /// In en, this message translates to:
  /// **'Reminder'**
  String get eventReminder;

  /// No description provided for @reminderNone.
  ///
  /// In en, this message translates to:
  /// **'None'**
  String get reminderNone;

  /// No description provided for @reminderAtStart.
  ///
  /// In en, this message translates to:
  /// **'At the start'**
  String get reminderAtStart;

  /// No description provided for @reminder10Minutes.
  ///
  /// In en, this message translates to:
  /// **'10 minutes before'**
  String get reminder10Minutes;

  /// No description provided for @reminder1Hour.
  ///
  /// In en, this message translates to:
  /// **'1 hour before'**
  String get reminder1Hour;

  /// No description provided for @reminder1Day.
  ///
  /// In en, this message translates to:
  /// **'1 day before'**
  String get reminder1Day;

  /// No description provided for @reminderCustom.
  ///
  /// In en, this message translates to:
  /// **'Another time'**
  String get reminderCustom;

  /// No description provided for @reminderMinutesLabel.
  ///
  /// In en, this message translates to:
  /// **'Minutes before'**
  String get reminderMinutesLabel;

  /// No description provided for @reminderAdd.
  ///
  /// In en, this message translates to:
  /// **'Add reminder'**
  String get reminderAdd;

  /// No description provided for @reminderInvalid.
  ///
  /// In en, this message translates to:
  /// **'Enter a whole number of minutes from 0 to 43200.'**
  String get reminderInvalid;

  /// No description provided for @taskNew.
  ///
  /// In en, this message translates to:
  /// **'New agent task'**
  String get taskNew;

  /// No description provided for @taskEdit.
  ///
  /// In en, this message translates to:
  /// **'Edit task'**
  String get taskEdit;

  /// No description provided for @taskPrompt.
  ///
  /// In en, this message translates to:
  /// **'What the agent does'**
  String get taskPrompt;

  /// No description provided for @taskPickTarget.
  ///
  /// In en, this message translates to:
  /// **'Choose a project'**
  String get taskPickTarget;

  /// No description provided for @taskRepeats.
  ///
  /// In en, this message translates to:
  /// **'Repeats'**
  String get taskRepeats;

  /// No description provided for @taskCron.
  ///
  /// In en, this message translates to:
  /// **'When (cron)'**
  String get taskCron;

  /// No description provided for @taskCronHelp.
  ///
  /// In en, this message translates to:
  /// **'minute hour day month weekday, e.g. 0 9 * * 1-5'**
  String get taskCronHelp;

  /// No description provided for @taskAt.
  ///
  /// In en, this message translates to:
  /// **'When'**
  String get taskAt;

  /// No description provided for @calendarNew.
  ///
  /// In en, this message translates to:
  /// **'New'**
  String get calendarNew;

  /// No description provided for @calendarPrevious.
  ///
  /// In en, this message translates to:
  /// **'Previous'**
  String get calendarPrevious;

  /// No description provided for @calendarNext.
  ///
  /// In en, this message translates to:
  /// **'Next'**
  String get calendarNext;

  /// No description provided for @viewMonth.
  ///
  /// In en, this message translates to:
  /// **'Month'**
  String get viewMonth;

  /// No description provided for @viewWeek.
  ///
  /// In en, this message translates to:
  /// **'Week'**
  String get viewWeek;

  /// No description provided for @viewDay.
  ///
  /// In en, this message translates to:
  /// **'Day'**
  String get viewDay;

  /// No description provided for @viewList.
  ///
  /// In en, this message translates to:
  /// **'List'**
  String get viewList;

  /// No description provided for @calendarToday.
  ///
  /// In en, this message translates to:
  /// **'Today'**
  String get calendarToday;

  /// No description provided for @runGatewayStoppedStarting.
  ///
  /// In en, this message translates to:
  /// **'The Gateway stopped while it was starting the run'**
  String get runGatewayStoppedStarting;

  /// No description provided for @runGatewayStoppedBefore.
  ///
  /// In en, this message translates to:
  /// **'The Gateway stopped before the task reached the agent'**
  String get runGatewayStoppedBefore;

  /// No description provided for @runAgentStoppedBefore.
  ///
  /// In en, this message translates to:
  /// **'The agent stopped before it took the task'**
  String get runAgentStoppedBefore;

  /// No description provided for @runNoAnswer.
  ///
  /// In en, this message translates to:
  /// **'The run ended without a final answer'**
  String get runNoAnswer;

  /// No description provided for @runNotStarted.
  ///
  /// In en, this message translates to:
  /// **'Could not start the run: {reason}'**
  String runNotStarted(String reason);

  /// No description provided for @taskMissed.
  ///
  /// In en, this message translates to:
  /// **'Missed'**
  String get taskMissed;

  /// No description provided for @taskMark.
  ///
  /// In en, this message translates to:
  /// **'Agent task'**
  String get taskMark;

  /// No description provided for @taskPlanned.
  ///
  /// In en, this message translates to:
  /// **'Planned'**
  String get taskPlanned;

  /// No description provided for @taskDone.
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get taskDone;

  /// No description provided for @calendarItemGone.
  ///
  /// In en, this message translates to:
  /// **'This item is not in the shown range any more.'**
  String get calendarItemGone;

  /// No description provided for @eventDeleteTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete this event?'**
  String get eventDeleteTitle;

  /// No description provided for @eventRepeats.
  ///
  /// In en, this message translates to:
  /// **'Repeats'**
  String get eventRepeats;

  /// No description provided for @taskAllowRun.
  ///
  /// In en, this message translates to:
  /// **'Run it now'**
  String get taskAllowRun;

  /// No description provided for @taskDismiss.
  ///
  /// In en, this message translates to:
  /// **'Dismiss'**
  String get taskDismiss;

  /// No description provided for @taskSkipAsk.
  ///
  /// In en, this message translates to:
  /// **'Skip this missed run?'**
  String get taskSkipAsk;

  /// No description provided for @taskSkipAskNote.
  ///
  /// In en, this message translates to:
  /// **'It will not run. The task runs again at its next time.'**
  String get taskSkipAskNote;

  /// No description provided for @taskTargetGone.
  ///
  /// In en, this message translates to:
  /// **'Paused: its project is gone. Edit it and pick a new one.'**
  String get taskTargetGone;

  /// No description provided for @taskPaused.
  ///
  /// In en, this message translates to:
  /// **'Paused'**
  String get taskPaused;

  /// No description provided for @taskRunNow.
  ///
  /// In en, this message translates to:
  /// **'Run now'**
  String get taskRunNow;

  /// No description provided for @taskResume.
  ///
  /// In en, this message translates to:
  /// **'Resume'**
  String get taskResume;

  /// No description provided for @taskPause.
  ///
  /// In en, this message translates to:
  /// **'Pause'**
  String get taskPause;

  /// No description provided for @legendEvent.
  ///
  /// In en, this message translates to:
  /// **'Event'**
  String get legendEvent;

  /// No description provided for @calendarDayCount.
  ///
  /// In en, this message translates to:
  /// **'{day} · {count, plural, =1{1 item} other{{count} items}}'**
  String calendarDayCount(String day, int count);

  /// No description provided for @calendarWeekEmpty.
  ///
  /// In en, this message translates to:
  /// **'Nothing scheduled this week'**
  String get calendarWeekEmpty;

  /// No description provided for @calendarChooseMonth.
  ///
  /// In en, this message translates to:
  /// **'Choose month'**
  String get calendarChooseMonth;

  /// No description provided for @calendarYearLabel.
  ///
  /// In en, this message translates to:
  /// **'Year'**
  String get calendarYearLabel;

  /// No description provided for @calendarMonthLabel.
  ///
  /// In en, this message translates to:
  /// **'Month'**
  String get calendarMonthLabel;

  /// No description provided for @projectRemove.
  ///
  /// In en, this message translates to:
  /// **'Remove project…'**
  String get projectRemove;

  /// No description provided for @projectStillLoading.
  ///
  /// In en, this message translates to:
  /// **'Waiting for the project to load.'**
  String get projectStillLoading;

  /// No description provided for @projectRemoveTitle.
  ///
  /// In en, this message translates to:
  /// **'Remove {name}?'**
  String projectRemoveTitle(String name);

  /// No description provided for @projectRemoveBody.
  ///
  /// In en, this message translates to:
  /// **'It leaves your lists and its agent tasks pause. Its folder, files and history stay on the host; adding the same folder again brings it back.'**
  String get projectRemoveBody;

  /// No description provided for @projectRemoveFreesBody.
  ///
  /// In en, this message translates to:
  /// **'It leaves your lists, its agent tasks pause, and it no longer takes one of the host\'s places for projects. Its folder, files and conversations stay on the host; adding the same folder again brings it back.'**
  String get projectRemoveFreesBody;

  /// No description provided for @projectRemoveWaiting.
  ///
  /// In en, this message translates to:
  /// **'Removed. Waiting for the host to free its place.'**
  String get projectRemoveWaiting;

  /// No description provided for @projectRemoveConfirm.
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get projectRemoveConfirm;

  /// No description provided for @projectRemoveOffline.
  ///
  /// In en, this message translates to:
  /// **'The host is offline. Connect it so it can confirm the project is idle, then try again.'**
  String get projectRemoveOffline;

  /// No description provided for @projectRemoveSwitchTarget.
  ///
  /// In en, this message translates to:
  /// **'A conversation is switching to this project. Finish or cancel that switch first.'**
  String get projectRemoveSwitchTarget;

  /// No description provided for @projectConversations.
  ///
  /// In en, this message translates to:
  /// **'Conversations'**
  String get projectConversations;

  /// No description provided for @projectResources.
  ///
  /// In en, this message translates to:
  /// **'Resources'**
  String get projectResources;

  /// No description provided for @projectRules.
  ///
  /// In en, this message translates to:
  /// **'Rules'**
  String get projectRules;

  /// No description provided for @capMemorySearch.
  ///
  /// In en, this message translates to:
  /// **'Search memory'**
  String get capMemorySearch;

  /// No description provided for @capRemoteRecall.
  ///
  /// In en, this message translates to:
  /// **'Recall from other conversations'**
  String get capRemoteRecall;

  /// No description provided for @capSchedules.
  ///
  /// In en, this message translates to:
  /// **'Create agent tasks'**
  String get capSchedules;

  /// No description provided for @capWebSearch.
  ///
  /// In en, this message translates to:
  /// **'Search the web'**
  String get capWebSearch;

  /// No description provided for @projectConfigChanged.
  ///
  /// In en, this message translates to:
  /// **'The project config changed. Review it again before trusting it.'**
  String get projectConfigChanged;

  /// No description provided for @projectConfigInvalid.
  ///
  /// In en, this message translates to:
  /// **'The project config is not valid.'**
  String get projectConfigInvalid;

  /// No description provided for @configUnreadable.
  ///
  /// In en, this message translates to:
  /// **'Cannot read {file}: {detail}'**
  String configUnreadable(String file, String detail);

  /// No description provided for @configJson.
  ///
  /// In en, this message translates to:
  /// **'{file} is not valid JSON (line {line}, column {column}): {detail}'**
  String configJson(String file, int line, int column, String detail);

  /// No description provided for @configRequired.
  ///
  /// In en, this message translates to:
  /// **'required ({expected})'**
  String configRequired(String expected);

  /// No description provided for @configType.
  ///
  /// In en, this message translates to:
  /// **'expected {expected}, received {received}'**
  String configType(String expected, String received);

  /// No description provided for @configInteger.
  ///
  /// In en, this message translates to:
  /// **'expected an integer'**
  String get configInteger;

  /// No description provided for @configOption.
  ///
  /// In en, this message translates to:
  /// **'expected one of {options}, received ’{received}’'**
  String configOption(String options, String received);

  /// No description provided for @configAtMost.
  ///
  /// In en, this message translates to:
  /// **'must be at most {value}'**
  String configAtMost(String value);

  /// No description provided for @configUnder.
  ///
  /// In en, this message translates to:
  /// **'must be less than {value}'**
  String configUnder(String value);

  /// No description provided for @configCharactersAtLeast.
  ///
  /// In en, this message translates to:
  /// **'at least {value} characters'**
  String configCharactersAtLeast(String value);

  /// No description provided for @configCharactersOver.
  ///
  /// In en, this message translates to:
  /// **'more than {value} characters'**
  String configCharactersOver(String value);

  /// No description provided for @configCharactersAtMost.
  ///
  /// In en, this message translates to:
  /// **'at most {value} characters'**
  String configCharactersAtMost(String value);

  /// No description provided for @configCharactersUnder.
  ///
  /// In en, this message translates to:
  /// **'fewer than {value} characters'**
  String configCharactersUnder(String value);

  /// No description provided for @configUnknownKeys.
  ///
  /// In en, this message translates to:
  /// **'unknown keys: {keys}'**
  String configUnknownKeys(String keys);

  /// No description provided for @errorProjectConfig.
  ///
  /// In en, this message translates to:
  /// **'The project config is invalid: {detail}'**
  String errorProjectConfig(String detail);

  /// No description provided for @projectConfigEmpty.
  ///
  /// In en, this message translates to:
  /// **'This project has no config to trust.'**
  String get projectConfigEmpty;

  /// No description provided for @projectTrusted.
  ///
  /// In en, this message translates to:
  /// **'Trusted: its hooks and settings run.'**
  String get projectTrusted;

  /// No description provided for @projectNotTrusted.
  ///
  /// In en, this message translates to:
  /// **'Not trusted: its hooks and settings do not run.'**
  String get projectNotTrusted;

  /// No description provided for @projectUntrust.
  ///
  /// In en, this message translates to:
  /// **'Withdraw trust'**
  String get projectUntrust;

  /// No description provided for @projectTrust.
  ///
  /// In en, this message translates to:
  /// **'Trust'**
  String get projectTrust;

  /// No description provided for @projectCreated.
  ///
  /// In en, this message translates to:
  /// **'{name} was added.'**
  String projectCreated(String name);

  /// No description provided for @projectNew.
  ///
  /// In en, this message translates to:
  /// **'New project'**
  String get projectNew;

  /// No description provided for @workStandalone.
  ///
  /// In en, this message translates to:
  /// **'Standalone'**
  String get workStandalone;

  /// No description provided for @workOwnFolder.
  ///
  /// In en, this message translates to:
  /// **'Only its own folder'**
  String get workOwnFolder;

  /// No description provided for @workOwnFolderAnd.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, one{Its own folder and 1 more} other{Its own folder and {count} more}}'**
  String workOwnFolderAnd(int count);

  /// No description provided for @workOwnFolderNote.
  ///
  /// In en, this message translates to:
  /// **'It reads and changes files only in a folder of its own. Add a folder here when it needs more.'**
  String get workOwnFolderNote;

  /// No description provided for @workStandaloneEmpty.
  ///
  /// In en, this message translates to:
  /// **'No project needed. It gets a folder of its own with the first message.'**
  String get workStandaloneEmpty;

  /// No description provided for @workFolderMissing.
  ///
  /// In en, this message translates to:
  /// **'The folder of this conversation is no longer on its host: {path}. Nothing runs until it is there again.'**
  String workFolderMissing(String path);

  /// No description provided for @workFolderRestore.
  ///
  /// In en, this message translates to:
  /// **'Make it again, empty'**
  String get workFolderRestore;

  /// No description provided for @workPlaceTitle.
  ///
  /// In en, this message translates to:
  /// **'Folders of standalone Work'**
  String get workPlaceTitle;

  /// No description provided for @workPlaceNote.
  ///
  /// In en, this message translates to:
  /// **'Each standalone Work gets a folder of its own in here. A change is for new ones; folders that exist stay where they are.'**
  String get workPlaceNote;

  /// No description provided for @workPlaceMissing.
  ///
  /// In en, this message translates to:
  /// **'This folder is not there. New standalone Work starts again when it is back or another one is chosen.'**
  String get workPlaceMissing;

  /// No description provided for @workPlaceFolder.
  ///
  /// In en, this message translates to:
  /// **'Folder on {host}'**
  String workPlaceFolder(String host);

  /// No description provided for @workPlaceUsual.
  ///
  /// In en, this message translates to:
  /// **'Back to {path}'**
  String workPlaceUsual(String path);

  /// No description provided for @workPlaceOffline.
  ///
  /// In en, this message translates to:
  /// **'Shown when the host is online'**
  String get workPlaceOffline;

  /// No description provided for @projectHost.
  ///
  /// In en, this message translates to:
  /// **'Host'**
  String get projectHost;

  /// No description provided for @projectName.
  ///
  /// In en, this message translates to:
  /// **'Name'**
  String get projectName;

  /// No description provided for @projectPath.
  ///
  /// In en, this message translates to:
  /// **'Folder on the host'**
  String get projectPath;

  /// No description provided for @hostFolderBrowse.
  ///
  /// In en, this message translates to:
  /// **'Browse'**
  String get hostFolderBrowse;

  /// No description provided for @hostFolderTitle.
  ///
  /// In en, this message translates to:
  /// **'Choose a folder'**
  String get hostFolderTitle;

  /// No description provided for @hostFolderChoose.
  ///
  /// In en, this message translates to:
  /// **'Choose'**
  String get hostFolderChoose;

  /// No description provided for @hostFolderUp.
  ///
  /// In en, this message translates to:
  /// **'Up one folder'**
  String get hostFolderUp;

  /// No description provided for @hostFolderSearch.
  ///
  /// In en, this message translates to:
  /// **'Search in this folder'**
  String get hostFolderSearch;

  /// No description provided for @hostFolderNew.
  ///
  /// In en, this message translates to:
  /// **'New folder'**
  String get hostFolderNew;

  /// No description provided for @hostFolderNewName.
  ///
  /// In en, this message translates to:
  /// **'Folder name'**
  String get hostFolderNewName;

  /// No description provided for @hostFolderCreate.
  ///
  /// In en, this message translates to:
  /// **'Create'**
  String get hostFolderCreate;

  /// No description provided for @hostFolderHidden.
  ///
  /// In en, this message translates to:
  /// **'Show hidden folders'**
  String get hostFolderHidden;

  /// No description provided for @hostFolderEmpty.
  ///
  /// In en, this message translates to:
  /// **'No folders in here.'**
  String get hostFolderEmpty;

  /// No description provided for @hostFolderNoMatch.
  ///
  /// In en, this message translates to:
  /// **'No folder matches.'**
  String get hostFolderNoMatch;

  /// No description provided for @hostFolderCut.
  ///
  /// In en, this message translates to:
  /// **'This folder has too many entries to show all. Search for the name, or type the path.'**
  String get hostFolderCut;

  /// No description provided for @hostFolderNoProject.
  ///
  /// In en, this message translates to:
  /// **'This folder itself cannot be chosen. Open a folder in it or make a new one.'**
  String get hostFolderNoProject;

  /// No description provided for @projectFolderMade.
  ///
  /// In en, this message translates to:
  /// **'Let pirc create it'**
  String get projectFolderMade;

  /// No description provided for @projectFolderMadeBody.
  ///
  /// In en, this message translates to:
  /// **'A new folder in ~/pirc/projects on the host'**
  String get projectFolderMadeBody;

  /// No description provided for @projectFolderOwn.
  ///
  /// In en, this message translates to:
  /// **'Choose a folder'**
  String get projectFolderOwn;

  /// No description provided for @projectFolderOwnBody.
  ///
  /// In en, this message translates to:
  /// **'One that is already on the host'**
  String get projectFolderOwnBody;

  /// No description provided for @projectNoHost.
  ///
  /// In en, this message translates to:
  /// **'No host that takes projects is connected. Chat runs on a node of its own. To add a host, set up a pirc node on the computer your code is on: the install guide has the steps.'**
  String get projectNoHost;

  /// No description provided for @projectOnHost.
  ///
  /// In en, this message translates to:
  /// **'On {host}'**
  String projectOnHost(String host);

  /// No description provided for @projectCreate.
  ///
  /// In en, this message translates to:
  /// **'Add'**
  String get projectCreate;

  /// No description provided for @browserRecordings.
  ///
  /// In en, this message translates to:
  /// **'Recordings'**
  String get browserRecordings;

  /// No description provided for @browserRecordingLoad.
  ///
  /// In en, this message translates to:
  /// **'Load'**
  String get browserRecordingLoad;

  /// No description provided for @browserRecordingEnded.
  ///
  /// In en, this message translates to:
  /// **'Recording ended at {time} and was saved.'**
  String browserRecordingEnded(String time);

  /// No description provided for @browserRecordingEndedEmpty.
  ///
  /// In en, this message translates to:
  /// **'Recording ended at {time}. Nothing was saved.'**
  String browserRecordingEndedEmpty(String time);

  /// No description provided for @browserRecordingFailed.
  ///
  /// In en, this message translates to:
  /// **'The recording could not be loaded.'**
  String get browserRecordingFailed;

  /// No description provided for @browserRecordingOpen.
  ///
  /// In en, this message translates to:
  /// **'Open in another app'**
  String get browserRecordingOpen;

  /// No description provided for @browserRecordingSize.
  ///
  /// In en, this message translates to:
  /// **'{megabytes} MB'**
  String browserRecordingSize(String megabytes);

  /// No description provided for @browserRecordingPlay.
  ///
  /// In en, this message translates to:
  /// **'Play in the app'**
  String get browserRecordingPlay;

  /// No description provided for @recordingPlay.
  ///
  /// In en, this message translates to:
  /// **'Play'**
  String get recordingPlay;

  /// No description provided for @recordingPause.
  ///
  /// In en, this message translates to:
  /// **'Pause'**
  String get recordingPause;

  /// No description provided for @recordingPosition.
  ///
  /// In en, this message translates to:
  /// **'{position} of {duration}'**
  String recordingPosition(String position, String duration);

  /// No description provided for @recordingSpeed.
  ///
  /// In en, this message translates to:
  /// **'Playback speed'**
  String get recordingSpeed;

  /// No description provided for @recordingSave.
  ///
  /// In en, this message translates to:
  /// **'Save to Downloads'**
  String get recordingSave;

  /// No description provided for @recordingClose.
  ///
  /// In en, this message translates to:
  /// **'Close the player'**
  String get recordingClose;

  /// No description provided for @recordingSaved.
  ///
  /// In en, this message translates to:
  /// **'Saved to Downloads as {name}.'**
  String recordingSaved(String name);

  /// No description provided for @recordingSaveFailed.
  ///
  /// In en, this message translates to:
  /// **'The recording could not be saved.'**
  String get recordingSaveFailed;

  /// No description provided for @recordingPlaybackFailed.
  ///
  /// In en, this message translates to:
  /// **'The recording could not be played.'**
  String get recordingPlaybackFailed;

  /// No description provided for @imageLabel.
  ///
  /// In en, this message translates to:
  /// **'Image'**
  String get imageLabel;

  /// No description provided for @imageViewerRemove.
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get imageViewerRemove;

  /// No description provided for @pictureEdit.
  ///
  /// In en, this message translates to:
  /// **'Edit'**
  String get pictureEdit;

  /// No description provided for @pictureRestore.
  ///
  /// In en, this message translates to:
  /// **'Restore original'**
  String get pictureRestore;

  /// No description provided for @pictureEditTitle.
  ///
  /// In en, this message translates to:
  /// **'Edit picture'**
  String get pictureEditTitle;

  /// No description provided for @pictureEditFailed.
  ///
  /// In en, this message translates to:
  /// **'The picture could not be saved. Try again.'**
  String get pictureEditFailed;

  /// No description provided for @pictureCrop.
  ///
  /// In en, this message translates to:
  /// **'Crop'**
  String get pictureCrop;

  /// No description provided for @pictureDraw.
  ///
  /// In en, this message translates to:
  /// **'Draw'**
  String get pictureDraw;

  /// No description provided for @pictureRedo.
  ///
  /// In en, this message translates to:
  /// **'Redo'**
  String get pictureRedo;

  /// No description provided for @pictureRotate.
  ///
  /// In en, this message translates to:
  /// **'Rotate right'**
  String get pictureRotate;

  /// No description provided for @pictureShapeFree.
  ///
  /// In en, this message translates to:
  /// **'Free'**
  String get pictureShapeFree;

  /// No description provided for @pictureLineThin.
  ///
  /// In en, this message translates to:
  /// **'Thin line'**
  String get pictureLineThin;

  /// No description provided for @pictureLineMedium.
  ///
  /// In en, this message translates to:
  /// **'Medium line'**
  String get pictureLineMedium;

  /// No description provided for @pictureLineThick.
  ///
  /// In en, this message translates to:
  /// **'Thick line'**
  String get pictureLineThick;

  /// No description provided for @pictureColorRed.
  ///
  /// In en, this message translates to:
  /// **'Red'**
  String get pictureColorRed;

  /// No description provided for @pictureColorYellow.
  ///
  /// In en, this message translates to:
  /// **'Yellow'**
  String get pictureColorYellow;

  /// No description provided for @pictureColorGreen.
  ///
  /// In en, this message translates to:
  /// **'Green'**
  String get pictureColorGreen;

  /// No description provided for @pictureColorBlue.
  ///
  /// In en, this message translates to:
  /// **'Blue'**
  String get pictureColorBlue;

  /// No description provided for @pictureColorBlack.
  ///
  /// In en, this message translates to:
  /// **'Black'**
  String get pictureColorBlack;

  /// No description provided for @pictureColorWhite.
  ///
  /// In en, this message translates to:
  /// **'White'**
  String get pictureColorWhite;

  /// No description provided for @imageUnreadable.
  ///
  /// In en, this message translates to:
  /// **'This image cannot be shown.'**
  String get imageUnreadable;

  /// No description provided for @statusCompleted.
  ///
  /// In en, this message translates to:
  /// **'Completed'**
  String get statusCompleted;

  /// No description provided for @statusStopped.
  ///
  /// In en, this message translates to:
  /// **'Stopped'**
  String get statusStopped;

  /// No description provided for @statusTimedOut.
  ///
  /// In en, this message translates to:
  /// **'Timed out'**
  String get statusTimedOut;

  /// No description provided for @statusPending.
  ///
  /// In en, this message translates to:
  /// **'Waiting'**
  String get statusPending;

  /// No description provided for @statusStarting.
  ///
  /// In en, this message translates to:
  /// **'Starting…'**
  String get statusStarting;

  /// No description provided for @statusInProgress.
  ///
  /// In en, this message translates to:
  /// **'In progress'**
  String get statusInProgress;

  /// No description provided for @jobPreparing.
  ///
  /// In en, this message translates to:
  /// **'Preparing'**
  String get jobPreparing;

  /// No description provided for @jobReady.
  ///
  /// In en, this message translates to:
  /// **'Ready'**
  String get jobReady;

  /// No description provided for @jobOpened.
  ///
  /// In en, this message translates to:
  /// **'Opened'**
  String get jobOpened;

  /// No description provided for @jobStale.
  ///
  /// In en, this message translates to:
  /// **'Out of date'**
  String get jobStale;

  /// No description provided for @jobInterrupted.
  ///
  /// In en, this message translates to:
  /// **'Interrupted'**
  String get jobInterrupted;

  /// No description provided for @operationRecorded.
  ///
  /// In en, this message translates to:
  /// **'Recorded'**
  String get operationRecorded;

  /// No description provided for @resultKindMarkdown.
  ///
  /// In en, this message translates to:
  /// **'Document'**
  String get resultKindMarkdown;

  /// No description provided for @resultKindCode.
  ///
  /// In en, this message translates to:
  /// **'Code'**
  String get resultKindCode;

  /// No description provided for @resultKindTable.
  ///
  /// In en, this message translates to:
  /// **'Table'**
  String get resultKindTable;

  /// No description provided for @timeZone.
  ///
  /// In en, this message translates to:
  /// **'Time zone'**
  String get timeZone;

  /// No description provided for @timeZoneDevice.
  ///
  /// In en, this message translates to:
  /// **'This device\'s (UTC{offset})'**
  String timeZoneDevice(String offset);

  /// No description provided for @timeZoneUtc.
  ///
  /// In en, this message translates to:
  /// **'UTC{offset}'**
  String timeZoneUtc(String offset);

  /// No description provided for @timeZoneNote.
  ///
  /// In en, this message translates to:
  /// **'The calendar shows times and creates events and tasks in this time zone.'**
  String get timeZoneNote;

  /// No description provided for @newPotTitle.
  ///
  /// In en, this message translates to:
  /// **'New pot'**
  String get newPotTitle;

  /// No description provided for @newPotStep.
  ///
  /// In en, this message translates to:
  /// **'{step} / 4 · {title}'**
  String newPotStep(int step, String title);

  /// No description provided for @newPotStepLook.
  ///
  /// In en, this message translates to:
  /// **'Look and personality'**
  String get newPotStepLook;

  /// No description provided for @newPotStepWork.
  ///
  /// In en, this message translates to:
  /// **'Work'**
  String get newPotStepWork;

  /// No description provided for @newPotStepReach.
  ///
  /// In en, this message translates to:
  /// **'What it can do'**
  String get newPotStepReach;

  /// No description provided for @newPotStepModels.
  ///
  /// In en, this message translates to:
  /// **'Models'**
  String get newPotStepModels;

  /// No description provided for @newPotNext.
  ///
  /// In en, this message translates to:
  /// **'Next'**
  String get newPotNext;

  /// No description provided for @newPotCreate.
  ///
  /// In en, this message translates to:
  /// **'Create {name}'**
  String newPotCreate(String name);

  /// No description provided for @newPotCreatePlain.
  ///
  /// In en, this message translates to:
  /// **'Create'**
  String get newPotCreatePlain;

  /// No description provided for @potThisPot.
  ///
  /// In en, this message translates to:
  /// **'this pot'**
  String get potThisPot;

  /// No description provided for @potAvatarColors.
  ///
  /// In en, this message translates to:
  /// **'Avatar colour'**
  String get potAvatarColors;

  /// No description provided for @potAvatarColor.
  ///
  /// In en, this message translates to:
  /// **'Colour {n}'**
  String potAvatarColor(int n);

  /// No description provided for @potAvatarUpload.
  ///
  /// In en, this message translates to:
  /// **'Upload a picture'**
  String get potAvatarUpload;

  /// No description provided for @potAvatarNote.
  ///
  /// In en, this message translates to:
  /// **'Choose a color or upload an image.'**
  String get potAvatarNote;

  /// No description provided for @potAvatarChoose.
  ///
  /// In en, this message translates to:
  /// **'Choose another picture'**
  String get potAvatarChoose;

  /// No description provided for @potAvatarRemove.
  ///
  /// In en, this message translates to:
  /// **'Remove the picture'**
  String get potAvatarRemove;

  /// No description provided for @potAvatarUploading.
  ///
  /// In en, this message translates to:
  /// **'Uploading the picture…'**
  String get potAvatarUploading;

  /// No description provided for @potGroupBasic.
  ///
  /// In en, this message translates to:
  /// **'Basic'**
  String get potGroupBasic;

  /// No description provided for @potName.
  ///
  /// In en, this message translates to:
  /// **'Name'**
  String get potName;

  /// No description provided for @potNameHint.
  ///
  /// In en, this message translates to:
  /// **'What to call it'**
  String get potNameHint;

  /// No description provided for @potGroupPersonality.
  ///
  /// In en, this message translates to:
  /// **'Personality (soul)'**
  String get potGroupPersonality;

  /// No description provided for @potTemplateRigorous.
  ///
  /// In en, this message translates to:
  /// **'Rigorous'**
  String get potTemplateRigorous;

  /// No description provided for @potTemplateConcise.
  ///
  /// In en, this message translates to:
  /// **'Concise'**
  String get potTemplateConcise;

  /// No description provided for @potTemplateFriendly.
  ///
  /// In en, this message translates to:
  /// **'Friendly'**
  String get potTemplateFriendly;

  /// No description provided for @potTemplateCustom.
  ///
  /// In en, this message translates to:
  /// **'Custom'**
  String get potTemplateCustom;

  /// No description provided for @potTemplateRigorousText.
  ///
  /// In en, this message translates to:
  /// **'Precise and careful. Checks facts before answering, says when unsure, and prefers correctness over speed.'**
  String get potTemplateRigorousText;

  /// No description provided for @potTemplateConciseText.
  ///
  /// In en, this message translates to:
  /// **'Brief and direct. Answers in as few words as possible and skips pleasantries.'**
  String get potTemplateConciseText;

  /// No description provided for @potTemplateFriendlyText.
  ///
  /// In en, this message translates to:
  /// **'Warm and encouraging. Explains things plainly and checks that the user is comfortable with the next step.'**
  String get potTemplateFriendlyText;

  /// No description provided for @potPersonalityHint.
  ///
  /// In en, this message translates to:
  /// **'How it talks'**
  String get potPersonalityHint;

  /// No description provided for @potPersonalityNote.
  ///
  /// In en, this message translates to:
  /// **'Personality only changes how it talks; it gives no permissions.'**
  String get potPersonalityNote;

  /// No description provided for @potGroupAnswers.
  ///
  /// In en, this message translates to:
  /// **'Answers'**
  String get potGroupAnswers;

  /// No description provided for @potAnswersShort.
  ///
  /// In en, this message translates to:
  /// **'Short'**
  String get potAnswersShort;

  /// No description provided for @potAnswersNormal.
  ///
  /// In en, this message translates to:
  /// **'Normal'**
  String get potAnswersNormal;

  /// No description provided for @potAnswersDetailed.
  ///
  /// In en, this message translates to:
  /// **'Detailed'**
  String get potAnswersDetailed;

  /// No description provided for @potAnswersShortNote.
  ///
  /// In en, this message translates to:
  /// **'A few sentences. Long material comes as a file.'**
  String get potAnswersShortNote;

  /// No description provided for @potAnswersNormalNote.
  ///
  /// In en, this message translates to:
  /// **'One or two paragraphs with the reasons that matter.'**
  String get potAnswersNormalNote;

  /// No description provided for @potAnswersDetailedNote.
  ///
  /// In en, this message translates to:
  /// **'The result, then reasons, alternatives and what to watch for.'**
  String get potAnswersDetailedNote;

  /// No description provided for @potGroupPreview.
  ///
  /// In en, this message translates to:
  /// **'Speech preview'**
  String get potGroupPreview;

  /// No description provided for @potPreviewRigorous.
  ///
  /// In en, this message translates to:
  /// **'Found it: with the iPad\'s floating keyboard, viewInsets reports 0. Source: the Flutter MediaQuery docs.'**
  String get potPreviewRigorous;

  /// No description provided for @potPreviewConcise.
  ///
  /// In en, this message translates to:
  /// **'Floating keyboard: viewInsets is 0.'**
  String get potPreviewConcise;

  /// No description provided for @potPreviewFriendly.
  ///
  /// In en, this message translates to:
  /// **'Good news, I found it! With the floating keyboard, viewInsets is 0. Shall I show you where that is in the docs?'**
  String get potPreviewFriendly;

  /// No description provided for @potPreviewCustom.
  ///
  /// In en, this message translates to:
  /// **'Here is what I found about viewInsets with the floating keyboard.'**
  String get potPreviewCustom;

  /// No description provided for @potPreviewNote.
  ///
  /// In en, this message translates to:
  /// **'Preview, not a real reply'**
  String get potPreviewNote;

  /// No description provided for @potGroupIntro.
  ///
  /// In en, this message translates to:
  /// **'Intro'**
  String get potGroupIntro;

  /// No description provided for @potIntroHint.
  ///
  /// In en, this message translates to:
  /// **'One line about what it does'**
  String get potIntroHint;

  /// No description provided for @potIntroNote.
  ///
  /// In en, this message translates to:
  /// **'Shown in the chat list and the @ menu, so you and other pots know whom to ask.'**
  String get potIntroNote;

  /// No description provided for @potGroupDescription.
  ///
  /// In en, this message translates to:
  /// **'Work description'**
  String get potGroupDescription;

  /// No description provided for @potDescriptionHint.
  ///
  /// In en, this message translates to:
  /// **'How it should work'**
  String get potDescriptionHint;

  /// No description provided for @potDescriptionNote.
  ///
  /// In en, this message translates to:
  /// **'Tells it how to work. Like the personality, nothing here gives it permissions.'**
  String get potDescriptionNote;

  /// No description provided for @potGroupResponsibilities.
  ///
  /// In en, this message translates to:
  /// **'Responsibilities'**
  String get potGroupResponsibilities;

  /// No description provided for @potAddResponsibility.
  ///
  /// In en, this message translates to:
  /// **'Add a responsibility'**
  String get potAddResponsibility;

  /// No description provided for @potResponsibilityNew.
  ///
  /// In en, this message translates to:
  /// **'New responsibility'**
  String get potResponsibilityNew;

  /// No description provided for @potResponsibilityEdit.
  ///
  /// In en, this message translates to:
  /// **'Responsibility'**
  String get potResponsibilityEdit;

  /// No description provided for @potResponsibilityTitle.
  ///
  /// In en, this message translates to:
  /// **'Title'**
  String get potResponsibilityTitle;

  /// No description provided for @potResponsibilityDetail.
  ///
  /// In en, this message translates to:
  /// **'Detail (optional)'**
  String get potResponsibilityDetail;

  /// No description provided for @potMoveUp.
  ///
  /// In en, this message translates to:
  /// **'Move up'**
  String get potMoveUp;

  /// No description provided for @potMoveDown.
  ///
  /// In en, this message translates to:
  /// **'Move down'**
  String get potMoveDown;

  /// No description provided for @potRemove.
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get potRemove;

  /// No description provided for @potTooLong.
  ///
  /// In en, this message translates to:
  /// **'At most {max} characters'**
  String potTooLong(int max);

  /// No description provided for @potNameMissing.
  ///
  /// In en, this message translates to:
  /// **'Give it a name'**
  String get potNameMissing;

  /// No description provided for @potGroupReach.
  ///
  /// In en, this message translates to:
  /// **'How far it can go'**
  String get potGroupReach;

  /// No description provided for @potReachAnswer.
  ///
  /// In en, this message translates to:
  /// **'Only answer you'**
  String get potReachAnswer;

  /// No description provided for @potReachAnswerDetail.
  ///
  /// In en, this message translates to:
  /// **'Doesn\'t watch anything and can\'t start work'**
  String get potReachAnswerDetail;

  /// No description provided for @potReachObserve.
  ///
  /// In en, this message translates to:
  /// **'Watch and suggest'**
  String get potReachObserve;

  /// No description provided for @potReachObserveDetail.
  ///
  /// In en, this message translates to:
  /// **'Watches only what you allow; you decide on its suggestions'**
  String get potReachObserveDetail;

  /// No description provided for @potReachWork.
  ///
  /// In en, this message translates to:
  /// **'Can start work'**
  String get potReachWork;

  /// No description provided for @potReachWorkDetail.
  ///
  /// In en, this message translates to:
  /// **'Opens work where you allow; each work is marked From {name} and uses its budget'**
  String potReachWorkDetail(String name);

  /// No description provided for @potGroupObserve.
  ///
  /// In en, this message translates to:
  /// **'What it can see'**
  String get potGroupObserve;

  /// No description provided for @potObserveCalendar.
  ///
  /// In en, this message translates to:
  /// **'Calendar'**
  String get potObserveCalendar;

  /// No description provided for @potObserveCalendarDetail.
  ///
  /// In en, this message translates to:
  /// **'Your calendar\'s events'**
  String get potObserveCalendarDetail;

  /// No description provided for @potObserveSchedules.
  ///
  /// In en, this message translates to:
  /// **'Schedules'**
  String get potObserveSchedules;

  /// No description provided for @potObserveSchedulesDetail.
  ///
  /// In en, this message translates to:
  /// **'Scheduled runs and their results'**
  String get potObserveSchedulesDetail;

  /// No description provided for @potObserveWorkspace.
  ///
  /// In en, this message translates to:
  /// **'Project'**
  String get potObserveWorkspace;

  /// No description provided for @potObserveProject.
  ///
  /// In en, this message translates to:
  /// **'Chat project'**
  String get potObserveProject;

  /// No description provided for @potObserveSession.
  ///
  /// In en, this message translates to:
  /// **'Work'**
  String get potObserveSession;

  /// No description provided for @potSourceDeleted.
  ///
  /// In en, this message translates to:
  /// **'Deleted'**
  String get potSourceDeleted;

  /// No description provided for @potObserveWorkspaces.
  ///
  /// In en, this message translates to:
  /// **'Projects'**
  String get potObserveWorkspaces;

  /// No description provided for @potObserveProjects.
  ///
  /// In en, this message translates to:
  /// **'Chat projects'**
  String get potObserveProjects;

  /// No description provided for @potObserveSessions.
  ///
  /// In en, this message translates to:
  /// **'Works'**
  String get potObserveSessions;

  /// No description provided for @potObserveAdd.
  ///
  /// In en, this message translates to:
  /// **'Add a project or work'**
  String get potObserveAdd;

  /// No description provided for @potObserveNothing.
  ///
  /// In en, this message translates to:
  /// **'Nothing more to add.'**
  String get potObserveNothing;

  /// No description provided for @potObserveOff.
  ///
  /// In en, this message translates to:
  /// **'Only answering, it watches nothing. Choose “Watch and suggest” to let it see more.'**
  String get potObserveOff;

  /// No description provided for @potGroupDmSend.
  ///
  /// In en, this message translates to:
  /// **'Message other pots'**
  String get potGroupDmSend;

  /// No description provided for @potGroupDmReceive.
  ///
  /// In en, this message translates to:
  /// **'Messages from other pots'**
  String get potGroupDmReceive;

  /// No description provided for @potDmAll.
  ///
  /// In en, this message translates to:
  /// **'All pots'**
  String get potDmAll;

  /// No description provided for @potDmSelected.
  ///
  /// In en, this message translates to:
  /// **'Selected'**
  String get potDmSelected;

  /// No description provided for @potDmOff.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get potDmOff;

  /// No description provided for @potDmNoPots.
  ///
  /// In en, this message translates to:
  /// **'There are no other pots yet.'**
  String get potDmNoPots;

  /// No description provided for @potDmNote.
  ///
  /// In en, this message translates to:
  /// **'Messages are kept in Activity, where you can read them all. When off, {name} and other pots talk only in groups.'**
  String potDmNote(String name);

  /// No description provided for @potDmOffNote.
  ///
  /// In en, this message translates to:
  /// **'{name} won\'t message other pots; group conversations are not affected.'**
  String potDmOffNote(String name);

  /// No description provided for @potGroupWork.
  ///
  /// In en, this message translates to:
  /// **'Work'**
  String get potGroupWork;

  /// No description provided for @potWorkLocationAdd.
  ///
  /// In en, this message translates to:
  /// **'Add a place to open work'**
  String get potWorkLocationAdd;

  /// No description provided for @potWorkLocationsNone.
  ///
  /// In en, this message translates to:
  /// **'No project to add.'**
  String get potWorkLocationsNone;

  /// No description provided for @potAccessRead.
  ///
  /// In en, this message translates to:
  /// **'Read only'**
  String get potAccessRead;

  /// No description provided for @potAccessWrite.
  ///
  /// In en, this message translates to:
  /// **'Read and write'**
  String get potAccessWrite;

  /// No description provided for @potAccessLabel.
  ///
  /// In en, this message translates to:
  /// **'Access: {access}'**
  String potAccessLabel(String access);

  /// No description provided for @potRemoveNamed.
  ///
  /// In en, this message translates to:
  /// **'Remove {name}'**
  String potRemoveNamed(String name);

  /// No description provided for @potMaxWorks.
  ///
  /// In en, this message translates to:
  /// **'Works at the same time'**
  String get potMaxWorks;

  /// No description provided for @potMaxWorksValue.
  ///
  /// In en, this message translates to:
  /// **'At most {count}'**
  String potMaxWorksValue(int count);

  /// No description provided for @potFewer.
  ///
  /// In en, this message translates to:
  /// **'Fewer'**
  String get potFewer;

  /// No description provided for @potMore.
  ///
  /// In en, this message translates to:
  /// **'More'**
  String get potMore;

  /// No description provided for @potWorkNote.
  ///
  /// In en, this message translates to:
  /// **'Each work it opens is marked “From {name}”; you can take it over at any time.'**
  String potWorkNote(String name);

  /// No description provided for @potGroupBudget.
  ///
  /// In en, this message translates to:
  /// **'Budget'**
  String get potGroupBudget;

  /// No description provided for @potBudgetMoney.
  ///
  /// In en, this message translates to:
  /// **'Money per month'**
  String get potBudgetMoney;

  /// No description provided for @potBudgetTokens.
  ///
  /// In en, this message translates to:
  /// **'Tokens per day'**
  String get potBudgetTokens;

  /// No description provided for @potBudgetDollars.
  ///
  /// In en, this message translates to:
  /// **'US\$'**
  String get potBudgetDollars;

  /// No description provided for @potBudgetTokenUnit.
  ///
  /// In en, this message translates to:
  /// **'tokens'**
  String get potBudgetTokenUnit;

  /// No description provided for @potBudgetInvalid.
  ///
  /// In en, this message translates to:
  /// **'Enter a number above 0'**
  String get potBudgetInvalid;

  /// No description provided for @potBudgetNote.
  ///
  /// In en, this message translates to:
  /// **'It and the work it opens all count. When a limit is used up it stops opening work and tells you. Subscription use counts toward a token limit, and toward a money limit only when “Show API-equivalent price” is on.'**
  String get potBudgetNote;

  /// No description provided for @potBudgetNoneNote.
  ///
  /// In en, this message translates to:
  /// **'Both limits are off: no limit of its own stops its spending. The total limits for all pots, if you set any, still apply.'**
  String get potBudgetNoneNote;

  /// No description provided for @potNoBudget.
  ///
  /// In en, this message translates to:
  /// **'No budget limit'**
  String get potNoBudget;

  /// No description provided for @potNoLimitsTitle.
  ///
  /// In en, this message translates to:
  /// **'Turn off both limits?'**
  String get potNoLimitsTitle;

  /// No description provided for @potNoLimitsBody.
  ///
  /// In en, this message translates to:
  /// **'{name} wakes by itself. With both limits off, no limit of its own stops its spending. Only the total limits for all pots, if you set any, stop it, or you pausing it. Pausing does not stop work it already opened; stop that in the work.'**
  String potNoLimitsBody(String name);

  /// No description provided for @potNoLimitsConfirm.
  ///
  /// In en, this message translates to:
  /// **'Turn off both'**
  String get potNoLimitsConfirm;

  /// No description provided for @potNoLimitsApproveNote.
  ///
  /// In en, this message translates to:
  /// **'{name} has no budget limit now, so there is no limit for an approval to raise.'**
  String potNoLimitsApproveNote(String name);

  /// No description provided for @potLimitOffApproveNote.
  ///
  /// In en, this message translates to:
  /// **'This limit of {name} is off now, so there is nothing to raise.'**
  String potLimitOffApproveNote(String name);

  /// No description provided for @potGroupReview.
  ///
  /// In en, this message translates to:
  /// **'Reviews its own work'**
  String get potGroupReview;

  /// No description provided for @potReviewOff.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get potReviewOff;

  /// No description provided for @potReviewDay.
  ///
  /// In en, this message translates to:
  /// **'1 day'**
  String get potReviewDay;

  /// No description provided for @potReviewTwoDays.
  ///
  /// In en, this message translates to:
  /// **'2 days'**
  String get potReviewTwoDays;

  /// No description provided for @potReviewWeek.
  ///
  /// In en, this message translates to:
  /// **'1 week'**
  String get potReviewWeek;

  /// No description provided for @potReviewNote.
  ///
  /// In en, this message translates to:
  /// **'How often it looks back over its responsibilities and work by itself.'**
  String get potReviewNote;

  /// No description provided for @potReachNote.
  ///
  /// In en, this message translates to:
  /// **'You can change all of this later in {name}\'s settings. Smaller permissions apply at once; running work is checked again against them.'**
  String potReachNote(String name);

  /// No description provided for @potGroupOwnModels.
  ///
  /// In en, this message translates to:
  /// **'Models {name} uses'**
  String potGroupOwnModels(String name);

  /// No description provided for @potMainModel.
  ///
  /// In en, this message translates to:
  /// **'Main model'**
  String get potMainModel;

  /// No description provided for @potFallback.
  ///
  /// In en, this message translates to:
  /// **'Fallback {n}'**
  String potFallback(int n);

  /// No description provided for @potAddFallback.
  ///
  /// In en, this message translates to:
  /// **'Add a fallback'**
  String get potAddFallback;

  /// No description provided for @potRemoveFallback.
  ///
  /// In en, this message translates to:
  /// **'Remove this fallback'**
  String get potRemoveFallback;

  /// No description provided for @potModelsNote.
  ///
  /// In en, this message translates to:
  /// **'When the main model can\'t be used (budget used up, service down, host offline), the fallbacks are used in order; each switch is logged in Activity, and it switches back when the main model returns.'**
  String get potModelsNote;

  /// No description provided for @potNoModels.
  ///
  /// In en, this message translates to:
  /// **'The Gateway serves no models yet.'**
  String get potNoModels;

  /// No description provided for @potModelsLoading.
  ///
  /// In en, this message translates to:
  /// **'Loading the models…'**
  String get potModelsLoading;

  /// No description provided for @potPickModel.
  ///
  /// In en, this message translates to:
  /// **'Choose a model'**
  String get potPickModel;

  /// No description provided for @potGroupThinking.
  ///
  /// In en, this message translates to:
  /// **'Thinking'**
  String get potGroupThinking;

  /// No description provided for @potThinkingNone.
  ///
  /// In en, this message translates to:
  /// **'This model has no thinking levels'**
  String get potThinkingNone;

  /// No description provided for @potThinkingAuto.
  ///
  /// In en, this message translates to:
  /// **'Adjust by itself'**
  String get potThinkingAuto;

  /// No description provided for @potThinkingAutoDetail.
  ///
  /// In en, this message translates to:
  /// **'Uses the level above, raising or lowering it when needed'**
  String get potThinkingAutoDetail;

  /// No description provided for @potThinkingAutoOn.
  ///
  /// In en, this message translates to:
  /// **'Usually “{level}”. It raises or lowers it by itself when needed, without asking you; each change is logged in Activity with the reason.'**
  String potThinkingAutoOn(String level);

  /// No description provided for @potThinkingAutoOff.
  ///
  /// In en, this message translates to:
  /// **'Always “{level}”; it doesn\'t change it by itself.'**
  String potThinkingAutoOff(String level);

  /// No description provided for @potGroupWorkModels.
  ///
  /// In en, this message translates to:
  /// **'Models for work'**
  String get potGroupWorkModels;

  /// No description provided for @potModeDirect.
  ///
  /// In en, this message translates to:
  /// **'Direct'**
  String get potModeDirect;

  /// No description provided for @potModeAsk.
  ///
  /// In en, this message translates to:
  /// **'Ask you'**
  String get potModeAsk;

  /// No description provided for @potModeLabel.
  ///
  /// In en, this message translates to:
  /// **'Use: {mode}'**
  String potModeLabel(String mode);

  /// No description provided for @potWorkModelsNote.
  ///
  /// In en, this message translates to:
  /// **'To use a stronger model, {name} opens a work, picks the model and talks to it; that work is marked From {name}. Models set to “Ask you” wait for your approval before the work opens.'**
  String potWorkModelsNote(String name);

  /// No description provided for @potWorkModelsOffSettings.
  ///
  /// In en, this message translates to:
  /// **'“{reach}” is chosen under “{section}”, so {name} can\'t open work and can\'t use other models. To let it use a stronger model, choose “Can start work” there.'**
  String potWorkModelsOffSettings(String reach, String section, String name);

  /// No description provided for @potWorkModelsOff.
  ///
  /// In en, this message translates to:
  /// **'In the last step you chose “{reach}”, so {name} can\'t open work and can\'t use other models. To let it use a stronger model, go back and choose “Can start work”.'**
  String potWorkModelsOff(String reach, String name);

  /// No description provided for @potHeaderAnswer.
  ///
  /// In en, this message translates to:
  /// **'Only answers you'**
  String get potHeaderAnswer;

  /// No description provided for @potHeaderObserve.
  ///
  /// In en, this message translates to:
  /// **'Observing'**
  String get potHeaderObserve;

  /// No description provided for @potHeaderWork.
  ///
  /// In en, this message translates to:
  /// **'Can open work'**
  String get potHeaderWork;

  /// No description provided for @potBudgetMonthUsed.
  ///
  /// In en, this message translates to:
  /// **'This month {used} / {limit}'**
  String potBudgetMonthUsed(String used, String limit);

  /// No description provided for @potBudgetDayUsed.
  ///
  /// In en, this message translates to:
  /// **'Today {used} / {limit} tokens'**
  String potBudgetDayUsed(String used, String limit);

  /// No description provided for @potProfileOf.
  ///
  /// In en, this message translates to:
  /// **'{name}\'s profile'**
  String potProfileOf(String name);

  /// No description provided for @threadDayToday.
  ///
  /// In en, this message translates to:
  /// **'Today {time}'**
  String threadDayToday(String time);

  /// No description provided for @threadDayYesterday.
  ///
  /// In en, this message translates to:
  /// **'Yesterday {time}'**
  String threadDayYesterday(String time);

  /// No description provided for @threadComposerHint.
  ///
  /// In en, this message translates to:
  /// **'Message {name}…'**
  String threadComposerHint(String name);

  /// No description provided for @threadReadOnlyDeleted.
  ///
  /// In en, this message translates to:
  /// **'{name} was deleted. This conversation is read-only.'**
  String threadReadOnlyDeleted(String name);

  /// No description provided for @threadReadOnlyArchived.
  ///
  /// In en, this message translates to:
  /// **'{name} is archived. This conversation is read-only.'**
  String threadReadOnlyArchived(String name);

  /// No description provided for @threadRefused.
  ///
  /// In en, this message translates to:
  /// **'{name} was not woken: {reason}'**
  String threadRefused(String name, String reason);

  /// No description provided for @threadFailed.
  ///
  /// In en, this message translates to:
  /// **'The conversation could not be loaded.'**
  String get threadFailed;

  /// No description provided for @cardReview.
  ///
  /// In en, this message translates to:
  /// **'Review'**
  String get cardReview;

  /// No description provided for @cardFailed.
  ///
  /// In en, this message translates to:
  /// **'This item could not be loaded.'**
  String get cardFailed;

  /// No description provided for @cardUnknown.
  ///
  /// In en, this message translates to:
  /// **'This version of the app can\'t show this item ({kind}).'**
  String cardUnknown(String kind);

  /// No description provided for @cardWorkCoordinatedBy.
  ///
  /// In en, this message translates to:
  /// **'Coordinated by {name}'**
  String cardWorkCoordinatedBy(String name);

  /// No description provided for @cardWorkTakenOver.
  ///
  /// In en, this message translates to:
  /// **'You took it over'**
  String get cardWorkTakenOver;

  /// No description provided for @cardWorkMissing.
  ///
  /// In en, this message translates to:
  /// **'This work is no longer available'**
  String get cardWorkMissing;

  /// No description provided for @cardWorkRunFinished.
  ///
  /// In en, this message translates to:
  /// **'Run finished'**
  String get cardWorkRunFinished;

  /// No description provided for @cardWorkRunFailed.
  ///
  /// In en, this message translates to:
  /// **'Run failed'**
  String get cardWorkRunFailed;

  /// No description provided for @cardWorkResultUnknown.
  ///
  /// In en, this message translates to:
  /// **'Result unknown'**
  String get cardWorkResultUnknown;

  /// No description provided for @cardWorkCheckAgain.
  ///
  /// In en, this message translates to:
  /// **'Check again'**
  String get cardWorkCheckAgain;

  /// No description provided for @chatChecksVerified.
  ///
  /// In en, this message translates to:
  /// **'Checks passed'**
  String get chatChecksVerified;

  /// No description provided for @chatChecksFailed.
  ///
  /// In en, this message translates to:
  /// **'Checks failed'**
  String get chatChecksFailed;

  /// No description provided for @chatChecksChecking.
  ///
  /// In en, this message translates to:
  /// **'Running checks'**
  String get chatChecksChecking;

  /// No description provided for @chatChecksUnknown.
  ///
  /// In en, this message translates to:
  /// **'Checks unknown'**
  String get chatChecksUnknown;

  /// No description provided for @chatChecksUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Checks unavailable on this host'**
  String get chatChecksUnavailable;

  /// No description provided for @chatChecksReasonNodeOffline.
  ///
  /// In en, this message translates to:
  /// **'The host is offline'**
  String get chatChecksReasonNodeOffline;

  /// No description provided for @chatChecksReasonRefused.
  ///
  /// In en, this message translates to:
  /// **'The host refused the checks'**
  String get chatChecksReasonRefused;

  /// No description provided for @chatChecksReasonNotRun.
  ///
  /// In en, this message translates to:
  /// **'The host could not run the checks'**
  String get chatChecksReasonNotRun;

  /// No description provided for @chatChecksReasonNodeLost.
  ///
  /// In en, this message translates to:
  /// **'The connection to the host was lost'**
  String get chatChecksReasonNodeLost;

  /// No description provided for @chatChecksReasonGatewayRestarted.
  ///
  /// In en, this message translates to:
  /// **'The Gateway restarted'**
  String get chatChecksReasonGatewayRestarted;

  /// No description provided for @chatChecksReasonNoAnswer.
  ///
  /// In en, this message translates to:
  /// **'The host did not answer in time'**
  String get chatChecksReasonNoAnswer;

  /// No description provided for @chatChecksReasonSuperseded.
  ///
  /// In en, this message translates to:
  /// **'Stopped when a new run started'**
  String get chatChecksReasonSuperseded;

  /// No description provided for @chatChecksReasonStopped.
  ///
  /// In en, this message translates to:
  /// **'Stopped with the session'**
  String get chatChecksReasonStopped;

  /// No description provided for @chatChecksReasonWorkspaceChanged.
  ///
  /// In en, this message translates to:
  /// **'Files changed while the checks ran'**
  String get chatChecksReasonWorkspaceChanged;

  /// No description provided for @chatChecksReasonNotChecked.
  ///
  /// In en, this message translates to:
  /// **'Checks have not run'**
  String get chatChecksReasonNotChecked;

  /// No description provided for @chatChecksReasonOther.
  ///
  /// In en, this message translates to:
  /// **'The check result could not be confirmed'**
  String get chatChecksReasonOther;

  /// No description provided for @workResultPassed.
  ///
  /// In en, this message translates to:
  /// **'{count} passed'**
  String workResultPassed(int count);

  /// No description provided for @workResultFailed.
  ///
  /// In en, this message translates to:
  /// **'{count} failed'**
  String workResultFailed(int count);

  /// No description provided for @workResultSkipped.
  ///
  /// In en, this message translates to:
  /// **'{count} skipped'**
  String workResultSkipped(int count);

  /// No description provided for @runChecksUnverified.
  ///
  /// In en, this message translates to:
  /// **'Run finished'**
  String get runChecksUnverified;

  /// No description provided for @runChecksVerified.
  ///
  /// In en, this message translates to:
  /// **'Checks passed'**
  String get runChecksVerified;

  /// No description provided for @runChecksFailed.
  ///
  /// In en, this message translates to:
  /// **'Checks failed'**
  String get runChecksFailed;

  /// No description provided for @runChecksChecking.
  ///
  /// In en, this message translates to:
  /// **'Checking…'**
  String get runChecksChecking;

  /// No description provided for @runChecksUnknown.
  ///
  /// In en, this message translates to:
  /// **'Checks unknown'**
  String get runChecksUnknown;

  /// No description provided for @runChecksCheckAgain.
  ///
  /// In en, this message translates to:
  /// **'Check again'**
  String get runChecksCheckAgain;

  /// No description provided for @runChecksPassed.
  ///
  /// In en, this message translates to:
  /// **'{count} passed'**
  String runChecksPassed(int count);

  /// No description provided for @runChecksCountFailed.
  ///
  /// In en, this message translates to:
  /// **'{count} failed'**
  String runChecksCountFailed(int count);

  /// No description provided for @runChecksSkipped.
  ///
  /// In en, this message translates to:
  /// **'{count} skipped'**
  String runChecksSkipped(int count);

  /// No description provided for @runChecksDetails.
  ///
  /// In en, this message translates to:
  /// **'Details'**
  String get runChecksDetails;

  /// No description provided for @runChecksHideDetails.
  ///
  /// In en, this message translates to:
  /// **'Hide details'**
  String get runChecksHideDetails;

  /// No description provided for @runChecksLoadingDetails.
  ///
  /// In en, this message translates to:
  /// **'Loading check output…'**
  String get runChecksLoadingDetails;

  /// No description provided for @runChecksDetailsFailed.
  ///
  /// In en, this message translates to:
  /// **'Check details could not be loaded.'**
  String get runChecksDetailsFailed;

  /// No description provided for @runChecksDetailsUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Check details are no longer available.'**
  String get runChecksDetailsUnavailable;

  /// No description provided for @runChecksDetailsOffline.
  ///
  /// In en, this message translates to:
  /// **'Check output loads when connected.'**
  String get runChecksDetailsOffline;

  /// No description provided for @runChecksOffline.
  ///
  /// In en, this message translates to:
  /// **'Offline. Check again when connected.'**
  String get runChecksOffline;

  /// No description provided for @runChecksCheckAgainFailed.
  ///
  /// In en, this message translates to:
  /// **'Check again failed: {message}'**
  String runChecksCheckAgainFailed(String message);

  /// No description provided for @runChecksRefusedNoChecks.
  ///
  /// In en, this message translates to:
  /// **'No checks are set up for this project.'**
  String get runChecksRefusedNoChecks;

  /// No description provided for @runChecksRefusedRunChanged.
  ///
  /// In en, this message translates to:
  /// **'This run is no longer the latest. The result was refreshed.'**
  String get runChecksRefusedRunChanged;

  /// No description provided for @runChecksRefusedUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Checks are unavailable on this host.'**
  String get runChecksRefusedUnavailable;

  /// No description provided for @runChecksRefusedRunning.
  ///
  /// In en, this message translates to:
  /// **'A check round is already running.'**
  String get runChecksRefusedRunning;

  /// No description provided for @runChecksCheckStatus.
  ///
  /// In en, this message translates to:
  /// **'Check status'**
  String get runChecksCheckStatus;

  /// No description provided for @runChecksActionUnknown.
  ///
  /// In en, this message translates to:
  /// **'Not sure whether the check started. Check the status before trying again.'**
  String get runChecksActionUnknown;

  /// No description provided for @runChecksReasonNodeOffline.
  ///
  /// In en, this message translates to:
  /// **'The node was offline.'**
  String get runChecksReasonNodeOffline;

  /// No description provided for @runChecksUnavailableOnHost.
  ///
  /// In en, this message translates to:
  /// **'checks unavailable on this host'**
  String get runChecksUnavailableOnHost;

  /// No description provided for @runChecksReasonRefused.
  ///
  /// In en, this message translates to:
  /// **'The node refused the check.'**
  String get runChecksReasonRefused;

  /// No description provided for @runChecksReasonNotRun.
  ///
  /// In en, this message translates to:
  /// **'The checks could not be run.'**
  String get runChecksReasonNotRun;

  /// No description provided for @runChecksReasonNodeLost.
  ///
  /// In en, this message translates to:
  /// **'The connection to the node was lost.'**
  String get runChecksReasonNodeLost;

  /// No description provided for @runChecksReasonGatewayRestarted.
  ///
  /// In en, this message translates to:
  /// **'The Gateway restarted while checking.'**
  String get runChecksReasonGatewayRestarted;

  /// No description provided for @runChecksReasonNoAnswer.
  ///
  /// In en, this message translates to:
  /// **'No check result arrived before the deadline.'**
  String get runChecksReasonNoAnswer;

  /// No description provided for @runChecksReasonSuperseded.
  ///
  /// In en, this message translates to:
  /// **'Stopped because a new run started.'**
  String get runChecksReasonSuperseded;

  /// No description provided for @runChecksReasonStopped.
  ///
  /// In en, this message translates to:
  /// **'Stopped with the session.'**
  String get runChecksReasonStopped;

  /// No description provided for @runChecksReasonWorkspaceChanged.
  ///
  /// In en, this message translates to:
  /// **'Files in the workspace changed while checking.'**
  String get runChecksReasonWorkspaceChanged;

  /// No description provided for @runChecksReasonNotChecked.
  ///
  /// In en, this message translates to:
  /// **'Checks have not run for this run.'**
  String get runChecksReasonNotChecked;

  /// No description provided for @runChecksReasonOther.
  ///
  /// In en, this message translates to:
  /// **'The check result is unknown.'**
  String get runChecksReasonOther;

  /// No description provided for @runChecksCheckPassed.
  ///
  /// In en, this message translates to:
  /// **'Passed'**
  String get runChecksCheckPassed;

  /// No description provided for @runChecksCheckFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed'**
  String get runChecksCheckFailed;

  /// No description provided for @runChecksCheckTimedOut.
  ///
  /// In en, this message translates to:
  /// **'Timed out'**
  String get runChecksCheckTimedOut;

  /// No description provided for @runChecksCheckError.
  ///
  /// In en, this message translates to:
  /// **'Could not run'**
  String get runChecksCheckError;

  /// No description provided for @runChecksCheckFallback.
  ///
  /// In en, this message translates to:
  /// **'Check'**
  String get runChecksCheckFallback;

  /// No description provided for @runChecksExitCode.
  ///
  /// In en, this message translates to:
  /// **'exit {code}'**
  String runChecksExitCode(int code);

  /// No description provided for @runChecksOutputTruncated.
  ///
  /// In en, this message translates to:
  /// **'Earlier output was cut off.'**
  String get runChecksOutputTruncated;

  /// No description provided for @runChecksNoResults.
  ///
  /// In en, this message translates to:
  /// **'No check results were recorded.'**
  String get runChecksNoResults;

  /// No description provided for @runChecksDurationSeconds.
  ///
  /// In en, this message translates to:
  /// **'{seconds} s'**
  String runChecksDurationSeconds(String seconds);

  /// No description provided for @runChecksDurationMinutes.
  ///
  /// In en, this message translates to:
  /// **'{minutes} min {seconds} s'**
  String runChecksDurationMinutes(int minutes, int seconds);

  /// No description provided for @runChecksDurationHours.
  ///
  /// In en, this message translates to:
  /// **'{hours} h {minutes} min'**
  String runChecksDurationHours(int hours, int minutes);

  /// No description provided for @cardHandoverTitle.
  ///
  /// In en, this message translates to:
  /// **'{pot} proposes a handover'**
  String cardHandoverTitle(String pot);

  /// No description provided for @cardHandoverTo.
  ///
  /// In en, this message translates to:
  /// **'To {to}'**
  String cardHandoverTo(String to);

  /// No description provided for @cardHandoverApplied.
  ///
  /// In en, this message translates to:
  /// **'Handover confirmed'**
  String get cardHandoverApplied;

  /// No description provided for @cardHandoverRejected.
  ///
  /// In en, this message translates to:
  /// **'Handover rejected'**
  String get cardHandoverRejected;

  /// No description provided for @cardLoopTitle.
  ///
  /// In en, this message translates to:
  /// **'Chain paused'**
  String get cardLoopTitle;

  /// No description provided for @cardLoopBody.
  ///
  /// In en, this message translates to:
  /// **'{pot} started it. Since the last progress: {wakes} wakes and {messages} messages.'**
  String cardLoopBody(String pot, int wakes, int messages);

  /// No description provided for @cardLoopLastProgress.
  ///
  /// In en, this message translates to:
  /// **'Last progress {time}'**
  String cardLoopLastProgress(String time);

  /// No description provided for @cardLoopResume.
  ///
  /// In en, this message translates to:
  /// **'Resume'**
  String get cardLoopResume;

  /// No description provided for @cardLoopStop.
  ///
  /// In en, this message translates to:
  /// **'Stop the chain'**
  String get cardLoopStop;

  /// No description provided for @cardLoopPause.
  ///
  /// In en, this message translates to:
  /// **'Pause the pots involved'**
  String get cardLoopPause;

  /// No description provided for @cardLoopStopConfirm.
  ///
  /// In en, this message translates to:
  /// **'Stop this chain? Its waiting messages are dropped, and it can\'t be resumed.'**
  String get cardLoopStopConfirm;

  /// No description provided for @cardLoopResumed.
  ///
  /// In en, this message translates to:
  /// **'Resumed'**
  String get cardLoopResumed;

  /// No description provided for @cardLoopStopped.
  ///
  /// In en, this message translates to:
  /// **'Chain stopped'**
  String get cardLoopStopped;

  /// No description provided for @cardLoopPotsPaused.
  ///
  /// In en, this message translates to:
  /// **'The pots involved are paused'**
  String get cardLoopPotsPaused;

  /// No description provided for @potActionMessage.
  ///
  /// In en, this message translates to:
  /// **'Message'**
  String get potActionMessage;

  /// No description provided for @potActionPause.
  ///
  /// In en, this message translates to:
  /// **'Pause'**
  String get potActionPause;

  /// No description provided for @potActionResume.
  ///
  /// In en, this message translates to:
  /// **'Resume'**
  String get potActionResume;

  /// No description provided for @potActionHandOver.
  ///
  /// In en, this message translates to:
  /// **'Hand over'**
  String get potActionHandOver;

  /// No description provided for @potActionActivity.
  ///
  /// In en, this message translates to:
  /// **'Activity'**
  String get potActionActivity;

  /// No description provided for @potHostsGroups.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Hosts 1 group} other{Hosts {count} groups}}'**
  String potHostsGroups(int count);

  /// No description provided for @potPausedBannerTitle.
  ///
  /// In en, this message translates to:
  /// **'Paused.'**
  String get potPausedBannerTitle;

  /// No description provided for @potPausedBannerText.
  ///
  /// In en, this message translates to:
  /// **'It does not observe, suggest or start new work; its responsibilities and follow-ups stay.'**
  String get potPausedBannerText;

  /// No description provided for @potProfileNoResponsibilities.
  ///
  /// In en, this message translates to:
  /// **'No responsibilities yet.'**
  String get potProfileNoResponsibilities;

  /// No description provided for @potProfileMayDo.
  ///
  /// In en, this message translates to:
  /// **'What it may do'**
  String get potProfileMayDo;

  /// No description provided for @potProfileObserveNothing.
  ///
  /// In en, this message translates to:
  /// **'Nothing yet'**
  String get potProfileObserveNothing;

  /// No description provided for @potProfileWorkPlaces.
  ///
  /// In en, this message translates to:
  /// **'Where it opens work'**
  String get potProfileWorkPlaces;

  /// No description provided for @potProfileNoPlaces.
  ///
  /// In en, this message translates to:
  /// **'Nowhere yet'**
  String get potProfileNoPlaces;

  /// No description provided for @potProfilePlace.
  ///
  /// In en, this message translates to:
  /// **'{name} ({access})'**
  String potProfilePlace(String name, String access);

  /// No description provided for @potProfileMoneyMonth.
  ///
  /// In en, this message translates to:
  /// **'{amount} a month'**
  String potProfileMoneyMonth(String amount);

  /// No description provided for @potProfileTokensDay.
  ///
  /// In en, this message translates to:
  /// **'{count} tokens a day'**
  String potProfileTokensDay(String count);

  /// No description provided for @potProfileReviewDays.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Every day} other{Every {count} days}}'**
  String potProfileReviewDays(int count);

  /// No description provided for @potProfileReviewHours.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Every hour} other{Every {count} hours}}'**
  String potProfileReviewHours(int count);

  /// No description provided for @potProfileReviewMinutes.
  ///
  /// In en, this message translates to:
  /// **'Every {count} minutes'**
  String potProfileReviewMinutes(int count);

  /// No description provided for @potProfileReviewWeekly.
  ///
  /// In en, this message translates to:
  /// **'Every week'**
  String get potProfileReviewWeekly;

  /// No description provided for @potListSeparator.
  ///
  /// In en, this message translates to:
  /// **', '**
  String get potListSeparator;

  /// No description provided for @potProfileActivity.
  ///
  /// In en, this message translates to:
  /// **'Recent activity'**
  String get potProfileActivity;

  /// No description provided for @potProfileSeeAll.
  ///
  /// In en, this message translates to:
  /// **'See all'**
  String get potProfileSeeAll;

  /// No description provided for @potProfileNoActivity.
  ///
  /// In en, this message translates to:
  /// **'Nothing yet.'**
  String get potProfileNoActivity;

  /// No description provided for @potProfileMemory.
  ///
  /// In en, this message translates to:
  /// **'Memory'**
  String get potProfileMemory;

  /// No description provided for @potProfileForget.
  ///
  /// In en, this message translates to:
  /// **'Forget'**
  String get potProfileForget;

  /// No description provided for @potProfileNoMemory.
  ///
  /// In en, this message translates to:
  /// **'No notes yet.'**
  String get potProfileNoMemory;

  /// No description provided for @potProfileMemoryNote.
  ///
  /// In en, this message translates to:
  /// **'Notes {name} keeps for itself; other pots never see them. {used} of {budget} characters used.'**
  String potProfileMemoryNote(String name, String used, String budget);

  /// No description provided for @potProfileMemoryPrompt.
  ///
  /// In en, this message translates to:
  /// **'Only confirmed notes are given to {name} at the start of each run; it finds the others by searching.'**
  String potProfileMemoryPrompt(String name);

  /// No description provided for @potNoteOriginUser.
  ///
  /// In en, this message translates to:
  /// **'Written in a run you started'**
  String get potNoteOriginUser;

  /// No description provided for @potNoteOriginPot.
  ///
  /// In en, this message translates to:
  /// **'Written in a pot run'**
  String get potNoteOriginPot;

  /// No description provided for @potNoteOriginEvent.
  ///
  /// In en, this message translates to:
  /// **'Written in an event run'**
  String get potNoteOriginEvent;

  /// No description provided for @potNoteOriginSelf.
  ///
  /// In en, this message translates to:
  /// **'Written in a self-started run'**
  String get potNoteOriginSelf;

  /// No description provided for @potNoteOriginSystem.
  ///
  /// In en, this message translates to:
  /// **'Written in a system run'**
  String get potNoteOriginSystem;

  /// No description provided for @potNoteOriginUnknown.
  ///
  /// In en, this message translates to:
  /// **'Origin unknown'**
  String get potNoteOriginUnknown;

  /// No description provided for @potNoteTooLong.
  ///
  /// In en, this message translates to:
  /// **'A note is at most 2,000 characters.'**
  String get potNoteTooLong;

  /// No description provided for @potNoteTrustClean.
  ///
  /// In en, this message translates to:
  /// **'Had not read outside content'**
  String get potNoteTrustClean;

  /// No description provided for @potNoteTrustExternal.
  ///
  /// In en, this message translates to:
  /// **'Had read outside content'**
  String get potNoteTrustExternal;

  /// No description provided for @potNoteConfirmed.
  ///
  /// In en, this message translates to:
  /// **'Confirmed'**
  String get potNoteConfirmed;

  /// No description provided for @potNotePromote.
  ///
  /// In en, this message translates to:
  /// **'Promote'**
  String get potNotePromote;

  /// No description provided for @potNoteUnpromote.
  ///
  /// In en, this message translates to:
  /// **'Unpromote'**
  String get potNoteUnpromote;

  /// No description provided for @potNoteEdit.
  ///
  /// In en, this message translates to:
  /// **'Edit'**
  String get potNoteEdit;

  /// No description provided for @potNoteEditTitle.
  ///
  /// In en, this message translates to:
  /// **'Edit note'**
  String get potNoteEditTitle;

  /// No description provided for @potNotePromoteTitle.
  ///
  /// In en, this message translates to:
  /// **'Promote this note?'**
  String get potNotePromoteTitle;

  /// No description provided for @potNotePromoteExternal.
  ///
  /// In en, this message translates to:
  /// **'{name} wrote this note after it had read outside content. If you promote it, it is confirmed: {name} gets it at the start of each run, and its context then counts as having read outside content.'**
  String potNotePromoteExternal(String name);

  /// No description provided for @potNoteConflict.
  ///
  /// In en, this message translates to:
  /// **'This note changed elsewhere and was read again. Try again.'**
  String get potNoteConflict;

  /// No description provided for @activityToYou.
  ///
  /// In en, this message translates to:
  /// **'You'**
  String get activityToYou;

  /// No description provided for @potPauseTitle.
  ///
  /// In en, this message translates to:
  /// **'Pause {name}?'**
  String potPauseTitle(String name);

  /// No description provided for @potPauseWhile.
  ///
  /// In en, this message translates to:
  /// **'While paused'**
  String get potPauseWhile;

  /// No description provided for @potPauseNoDelivery.
  ///
  /// In en, this message translates to:
  /// **'No new messages or events reach it'**
  String get potPauseNoDelivery;

  /// No description provided for @potPauseNoDeliveryDetail.
  ///
  /// In en, this message translates to:
  /// **'Messages wait for you to resume it; events then arrive as one summary'**
  String get potPauseNoDeliveryDetail;

  /// No description provided for @potPauseWait.
  ///
  /// In en, this message translates to:
  /// **'Its reviews and reminders wait'**
  String get potPauseWait;

  /// No description provided for @potPauseNoWork.
  ///
  /// In en, this message translates to:
  /// **'It starts no work'**
  String get potPauseNoWork;

  /// No description provided for @potPauseGoesOn.
  ///
  /// In en, this message translates to:
  /// **'Goes on'**
  String get potPauseGoesOn;

  /// No description provided for @potPauseWorks.
  ///
  /// In en, this message translates to:
  /// **'Works it already opened keep running'**
  String get potPauseWorks;

  /// No description provided for @potPauseWorksDetail.
  ///
  /// In en, this message translates to:
  /// **'Each follows its own controls; to stop one, stop it in that work'**
  String get potPauseWorksDetail;

  /// No description provided for @potPauseThreads.
  ///
  /// In en, this message translates to:
  /// **'Its conversations stay readable'**
  String get potPauseThreads;

  /// No description provided for @potPauseNothingMoves.
  ///
  /// In en, this message translates to:
  /// **'Nothing is handed over'**
  String get potPauseNothingMoves;

  /// No description provided for @potPauseNothingMovesDetail.
  ///
  /// In en, this message translates to:
  /// **'Its responsibilities, permissions and memory stay; to give them away, hand over or archive'**
  String get potPauseNothingMovesDetail;

  /// No description provided for @potSettingsTitle.
  ///
  /// In en, this message translates to:
  /// **'{name}\'s settings'**
  String potSettingsTitle(String name);

  /// No description provided for @potSettingsSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Saved section by section'**
  String get potSettingsSubtitle;

  /// No description provided for @potSettingsSave.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get potSettingsSave;

  /// No description provided for @potSettingsSaved.
  ///
  /// In en, this message translates to:
  /// **'Saved'**
  String get potSettingsSaved;

  /// No description provided for @potSettingsConflict.
  ///
  /// In en, this message translates to:
  /// **'{name} was changed elsewhere and is read again. Your edit is kept; save again to use it.'**
  String potSettingsConflict(String name);

  /// No description provided for @potSettingsOther.
  ///
  /// In en, this message translates to:
  /// **'Other'**
  String get potSettingsOther;

  /// No description provided for @potSettingsPause.
  ///
  /// In en, this message translates to:
  /// **'Pause…'**
  String get potSettingsPause;

  /// No description provided for @potSettingsResume.
  ///
  /// In en, this message translates to:
  /// **'Resume'**
  String get potSettingsResume;

  /// No description provided for @potSettingsHandOver.
  ///
  /// In en, this message translates to:
  /// **'Hand over…'**
  String get potSettingsHandOver;

  /// No description provided for @potSettingsRetire.
  ///
  /// In en, this message translates to:
  /// **'Archive or delete…'**
  String get potSettingsRetire;

  /// No description provided for @activityKindDm.
  ///
  /// In en, this message translates to:
  /// **'Message'**
  String get activityKindDm;

  /// No description provided for @activityKindGroupMessage.
  ///
  /// In en, this message translates to:
  /// **'Group'**
  String get activityKindGroupMessage;

  /// No description provided for @activityKindAssign.
  ///
  /// In en, this message translates to:
  /// **'Handed over'**
  String get activityKindAssign;

  /// No description provided for @activityKindWorkOpened.
  ///
  /// In en, this message translates to:
  /// **'Opened work'**
  String get activityKindWorkOpened;

  /// No description provided for @activityKindWorkInstruction.
  ///
  /// In en, this message translates to:
  /// **'Instruction'**
  String get activityKindWorkInstruction;

  /// No description provided for @activityKindFileRead.
  ///
  /// In en, this message translates to:
  /// **'Read'**
  String get activityKindFileRead;

  /// No description provided for @activityKindThinkingAdjust.
  ///
  /// In en, this message translates to:
  /// **'Auto-adjusted'**
  String get activityKindThinkingAdjust;

  /// No description provided for @activityKindFallback.
  ///
  /// In en, this message translates to:
  /// **'Fallback'**
  String get activityKindFallback;

  /// No description provided for @activityKindAwaitingConfirm.
  ///
  /// In en, this message translates to:
  /// **'Needs your OK'**
  String get activityKindAwaitingConfirm;

  /// No description provided for @activityKindAwaitingApproval.
  ///
  /// In en, this message translates to:
  /// **'Needs approval'**
  String get activityKindAwaitingApproval;

  /// No description provided for @activityKindApprovalAnswered.
  ///
  /// In en, this message translates to:
  /// **'Approval answered'**
  String get activityKindApprovalAnswered;

  /// No description provided for @activityKindForwardedToUser.
  ///
  /// In en, this message translates to:
  /// **'To you'**
  String get activityKindForwardedToUser;

  /// No description provided for @activityKindBudgetRequest.
  ///
  /// In en, this message translates to:
  /// **'Budget request'**
  String get activityKindBudgetRequest;

  /// No description provided for @activityKindBudgetExhausted.
  ///
  /// In en, this message translates to:
  /// **'Out of budget'**
  String get activityKindBudgetExhausted;

  /// No description provided for @activityKindLoopGuard.
  ///
  /// In en, this message translates to:
  /// **'Chain paused'**
  String get activityKindLoopGuard;

  /// No description provided for @activityKindHandoverProposed.
  ///
  /// In en, this message translates to:
  /// **'Proposed handover'**
  String get activityKindHandoverProposed;

  /// No description provided for @activityKindReview.
  ///
  /// In en, this message translates to:
  /// **'Review'**
  String get activityKindReview;

  /// No description provided for @activityKindReminderSet.
  ///
  /// In en, this message translates to:
  /// **'Reminder'**
  String get activityKindReminderSet;

  /// No description provided for @activityKindAutonomyChanged.
  ///
  /// In en, this message translates to:
  /// **'Autonomy'**
  String get activityKindAutonomyChanged;

  /// No description provided for @activityKindRefused.
  ///
  /// In en, this message translates to:
  /// **'Refused'**
  String get activityKindRefused;

  /// No description provided for @activityKindEffectApproval.
  ///
  /// In en, this message translates to:
  /// **'Action approval'**
  String get activityKindEffectApproval;

  /// No description provided for @activityKindTrustReset.
  ///
  /// In en, this message translates to:
  /// **'Trust reset'**
  String get activityKindTrustReset;

  /// No description provided for @activityKindContextExternal.
  ///
  /// In en, this message translates to:
  /// **'Outside content'**
  String get activityKindContextExternal;

  /// No description provided for @activityKindStatus.
  ///
  /// In en, this message translates to:
  /// **'Status'**
  String get activityKindStatus;

  /// No description provided for @activityKindUpdate.
  ///
  /// In en, this message translates to:
  /// **'Update'**
  String get activityKindUpdate;

  /// No description provided for @activitySayPircUpdated.
  ///
  /// In en, this message translates to:
  /// **'pirc now runs {version}, updated from {from}'**
  String activitySayPircUpdated(String version, String from);

  /// No description provided for @activitySayPircReturned.
  ///
  /// In en, this message translates to:
  /// **'pirc now runs {version}, gone back from {from}'**
  String activitySayPircReturned(String version, String from);

  /// No description provided for @activitySayUpdateUndone.
  ///
  /// In en, this message translates to:
  /// **'The update to {to} was undone; pirc runs {version}'**
  String activitySayUpdateUndone(String version, String to);

  /// No description provided for @activitySayCreated.
  ///
  /// In en, this message translates to:
  /// **'{name} was created'**
  String activitySayCreated(String name);

  /// No description provided for @activitySayUpdated.
  ///
  /// In en, this message translates to:
  /// **'You changed: {sections}'**
  String activitySayUpdated(String sections);

  /// No description provided for @activitySayPaused.
  ///
  /// In en, this message translates to:
  /// **'You paused {name}'**
  String activitySayPaused(String name);

  /// No description provided for @activitySayResumed.
  ///
  /// In en, this message translates to:
  /// **'You resumed {name}'**
  String activitySayResumed(String name);

  /// No description provided for @activitySayRestored.
  ///
  /// In en, this message translates to:
  /// **'You restored {name}; it stays paused until resumed'**
  String activitySayRestored(String name);

  /// No description provided for @activitySayArchived.
  ///
  /// In en, this message translates to:
  /// **'You archived {name}'**
  String activitySayArchived(String name);

  /// No description provided for @activitySayDeleted.
  ///
  /// In en, this message translates to:
  /// **'You deleted {name}'**
  String activitySayDeleted(String name);

  /// No description provided for @activitySaySectionProfile.
  ///
  /// In en, this message translates to:
  /// **'Look and personality'**
  String get activitySaySectionProfile;

  /// No description provided for @activitySaySectionWork.
  ///
  /// In en, this message translates to:
  /// **'Job'**
  String get activitySaySectionWork;

  /// No description provided for @activitySaySectionPermissions.
  ///
  /// In en, this message translates to:
  /// **'What it may do'**
  String get activitySaySectionPermissions;

  /// No description provided for @activitySaySectionModels.
  ///
  /// In en, this message translates to:
  /// **'Models'**
  String get activitySaySectionModels;

  /// No description provided for @activitySaySectionAutonomy.
  ///
  /// In en, this message translates to:
  /// **'Reviews'**
  String get activitySaySectionAutonomy;

  /// No description provided for @activitySaySectionTrust.
  ///
  /// In en, this message translates to:
  /// **'Trust level'**
  String get activitySaySectionTrust;

  /// No description provided for @activitySayModelRequested.
  ///
  /// In en, this message translates to:
  /// **'Asks to use {model} for “{title}”'**
  String activitySayModelRequested(String model, String title);

  /// No description provided for @activitySayModelAllowed.
  ///
  /// In en, this message translates to:
  /// **'You allowed {model} once for “{title}”'**
  String activitySayModelAllowed(String model, String title);

  /// No description provided for @activitySayModelDenied.
  ///
  /// In en, this message translates to:
  /// **'You denied {model} for “{title}”'**
  String activitySayModelDenied(String model, String title);

  /// No description provided for @activitySayDays.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 day} other{{count} days}}'**
  String activitySayDays(int count);

  /// No description provided for @activitySayHours.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 hour} other{{count} hours}}'**
  String activitySayHours(int count);

  /// No description provided for @activitySayMinutes.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 minute} other{{count} minutes}}'**
  String activitySayMinutes(int count);

  /// No description provided for @activitySayWithReason.
  ///
  /// In en, this message translates to:
  /// **'{text}: {reason}'**
  String activitySayWithReason(String text, String reason);

  /// No description provided for @activitySayReviewsEvery.
  ///
  /// In en, this message translates to:
  /// **'{name} set its reviews to every {interval}'**
  String activitySayReviewsEvery(String name, String interval);

  /// No description provided for @activitySayReviewsOff.
  ///
  /// In en, this message translates to:
  /// **'{name} turned its reviews off'**
  String activitySayReviewsOff(String name);

  /// No description provided for @activitySayThinkingSet.
  ///
  /// In en, this message translates to:
  /// **'{name} set its thinking level to {level}'**
  String activitySayThinkingSet(String name, String level);

  /// No description provided for @activitySayReminderSet.
  ///
  /// In en, this message translates to:
  /// **'{name} set a reminder for {time}: {note}'**
  String activitySayReminderSet(String name, String time, String note);

  /// No description provided for @activitySayReminderMissed.
  ///
  /// In en, this message translates to:
  /// **'Missed a reminder more than a day late: {note}'**
  String activitySayReminderMissed(String note);

  /// No description provided for @activitySayModelFallback.
  ///
  /// In en, this message translates to:
  /// **'{name} moved from {from} to {to}'**
  String activitySayModelFallback(String name, String from, String to);

  /// No description provided for @activitySayReviewStarted.
  ///
  /// In en, this message translates to:
  /// **'Started a review'**
  String get activitySayReviewStarted;

  /// No description provided for @activitySayBudgetPotMoney.
  ///
  /// In en, this message translates to:
  /// **'Its money budget for this month is used up'**
  String get activitySayBudgetPotMoney;

  /// No description provided for @activitySayBudgetPotTokens.
  ///
  /// In en, this message translates to:
  /// **'Its token budget for today is used up'**
  String get activitySayBudgetPotTokens;

  /// No description provided for @activitySayBudgetOwnerMoney.
  ///
  /// In en, this message translates to:
  /// **'The account’s money budget for this month is used up'**
  String get activitySayBudgetOwnerMoney;

  /// No description provided for @activitySayBudgetOwnerTokens.
  ///
  /// In en, this message translates to:
  /// **'The account’s token budget for today is used up'**
  String get activitySayBudgetOwnerTokens;

  /// No description provided for @activitySayBudgetAskedMoney.
  ///
  /// In en, this message translates to:
  /// **'Asked you for {amount} more this month'**
  String activitySayBudgetAskedMoney(String amount);

  /// No description provided for @activitySayBudgetAskedTokens.
  ///
  /// In en, this message translates to:
  /// **'Asked you for {count} more tokens today'**
  String activitySayBudgetAskedTokens(String count);

  /// No description provided for @activitySayBudgetDenied.
  ///
  /// In en, this message translates to:
  /// **'You denied the budget request'**
  String get activitySayBudgetDenied;

  /// No description provided for @activitySayBudgetGrantedMoney.
  ///
  /// In en, this message translates to:
  /// **'You approved {amount} more this month'**
  String activitySayBudgetGrantedMoney(String amount);

  /// No description provided for @activitySayBudgetGrantedTokens.
  ///
  /// In en, this message translates to:
  /// **'You approved {count} more tokens today'**
  String activitySayBudgetGrantedTokens(String count);

  /// No description provided for @activitySayBudgetGrantedNothing.
  ///
  /// In en, this message translates to:
  /// **'You approved no increase'**
  String get activitySayBudgetGrantedNothing;

  /// No description provided for @activitySayRootSuspended.
  ///
  /// In en, this message translates to:
  /// **'Paused a message chain: {why}'**
  String activitySayRootSuspended(String why);

  /// No description provided for @activitySayRootCeiling.
  ///
  /// In en, this message translates to:
  /// **'it stayed over the rate limits'**
  String get activitySayRootCeiling;

  /// No description provided for @activitySayRootWakes.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 wake} other{{count} wakes}} without progress (limit {limit})'**
  String activitySayRootWakes(int count, int limit);

  /// No description provided for @activitySayRootMessages.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 message} other{{count} messages}} without progress (limit {limit})'**
  String activitySayRootMessages(int count, int limit);

  /// No description provided for @activitySayRootRepeat.
  ///
  /// In en, this message translates to:
  /// **'the same step repeated {count} times without progress: {action} {target}'**
  String activitySayRootRepeat(int count, String action, String target);

  /// No description provided for @activitySayRootPair.
  ///
  /// In en, this message translates to:
  /// **'{pots} exchanged {wakes} wakes and {messages} messages without progress'**
  String activitySayRootPair(String pots, int wakes, int messages);

  /// No description provided for @activitySayRootResumed.
  ///
  /// In en, this message translates to:
  /// **'You resumed a paused message chain'**
  String get activitySayRootResumed;

  /// No description provided for @activitySayRootStopped.
  ///
  /// In en, this message translates to:
  /// **'You stopped a message chain; {count, plural, =1{1 queued wake} other{{count} queued wakes}} will not run'**
  String activitySayRootStopped(int count);

  /// No description provided for @activitySayToldUser.
  ///
  /// In en, this message translates to:
  /// **'Told you: {preview}'**
  String activitySayToldUser(String preview);

  /// No description provided for @activitySayHandoverProposed.
  ///
  /// In en, this message translates to:
  /// **'Proposed handing {count, plural, =1{1 item} other{{count} items}} to {name}'**
  String activitySayHandoverProposed(int count, String name);

  /// No description provided for @activitySayHandoverProposedYou.
  ///
  /// In en, this message translates to:
  /// **'Proposed handing {count, plural, =1{1 item} other{{count} items}} to you'**
  String activitySayHandoverProposedYou(int count);

  /// No description provided for @activitySayHandedOver.
  ///
  /// In en, this message translates to:
  /// **'Handed {count, plural, =1{1 item} other{{count} items}} over to {name}'**
  String activitySayHandedOver(int count, String name);

  /// No description provided for @activitySayHandedOverYou.
  ///
  /// In en, this message translates to:
  /// **'Handed {count, plural, =1{1 item} other{{count} items}} over to you'**
  String activitySayHandedOverYou(int count);

  /// No description provided for @activitySayMessageToPot.
  ///
  /// In en, this message translates to:
  /// **'Message to {name}: {preview}'**
  String activitySayMessageToPot(String name, String preview);

  /// No description provided for @activitySayMessageInGroup.
  ///
  /// In en, this message translates to:
  /// **'In {group}: {preview}'**
  String activitySayMessageInGroup(String group, String preview);

  /// No description provided for @activitySayMessageToUser.
  ///
  /// In en, this message translates to:
  /// **'To you: {preview}'**
  String activitySayMessageToUser(String preview);

  /// No description provided for @activitySayReplyNotPosted.
  ///
  /// In en, this message translates to:
  /// **'Reply not posted: it is no longer a member of that group'**
  String get activitySayReplyNotPosted;

  /// No description provided for @activitySayWorkOpened.
  ///
  /// In en, this message translates to:
  /// **'Opened “{title}” with {model}'**
  String activitySayWorkOpened(String title, String model);

  /// No description provided for @activitySayWorkInstruction.
  ///
  /// In en, this message translates to:
  /// **'To “{title}”: {preview}'**
  String activitySayWorkInstruction(String title, String preview);

  /// No description provided for @activitySayEffectAsks.
  ///
  /// In en, this message translates to:
  /// **'Asks before {op} toward {target} ({kind})'**
  String activitySayEffectAsks(String op, String target, String kind);

  /// No description provided for @activitySayEffectInSession.
  ///
  /// In en, this message translates to:
  /// **'{text}, in its work session {session}'**
  String activitySayEffectInSession(String text, String session);

  /// No description provided for @activitySayEffectBecause.
  ///
  /// In en, this message translates to:
  /// **'{text}. Its reason: {reason}'**
  String activitySayEffectBecause(String text, String reason);

  /// No description provided for @activitySayEffectAllowedOnce.
  ///
  /// In en, this message translates to:
  /// **'You allowed {op} toward {target} once'**
  String activitySayEffectAllowedOnce(String op, String target);

  /// No description provided for @activitySayEffectAllowedFor.
  ///
  /// In en, this message translates to:
  /// **'You allowed {op} toward {target} for {minutes, plural, =1{1 minute} other{{minutes} minutes}}'**
  String activitySayEffectAllowedFor(String op, String target, int minutes);

  /// No description provided for @activitySayEffectDenied.
  ///
  /// In en, this message translates to:
  /// **'You denied {op} toward {target}'**
  String activitySayEffectDenied(String op, String target);

  /// No description provided for @activitySayAllowedByGrant.
  ///
  /// In en, this message translates to:
  /// **'{op} toward {target}: allowed by a time-limited grant'**
  String activitySayAllowedByGrant(String op, String target);

  /// No description provided for @activitySayAllowedByApproval.
  ///
  /// In en, this message translates to:
  /// **'{op} toward {target}: allowed by your approval'**
  String activitySayAllowedByApproval(String op, String target);

  /// No description provided for @activitySayTrustReset.
  ///
  /// In en, this message translates to:
  /// **'You reset trust: a fresh context, the conversation is not remembered'**
  String get activitySayTrustReset;

  /// No description provided for @activitySayOutside.
  ///
  /// In en, this message translates to:
  /// **'Read outside content: {why}'**
  String activitySayOutside(String why);

  /// No description provided for @activitySayWakeUser.
  ///
  /// In en, this message translates to:
  /// **'a message of yours'**
  String get activitySayWakeUser;

  /// No description provided for @activitySayWakeGroup.
  ///
  /// In en, this message translates to:
  /// **'a group message'**
  String get activitySayWakeGroup;

  /// No description provided for @activitySayWakeDm.
  ///
  /// In en, this message translates to:
  /// **'a message from a pot'**
  String get activitySayWakeDm;

  /// No description provided for @activitySayWakeApproval.
  ///
  /// In en, this message translates to:
  /// **'an approval’s answer'**
  String get activitySayWakeApproval;

  /// No description provided for @activitySayWakeHandover.
  ///
  /// In en, this message translates to:
  /// **'a handover'**
  String get activitySayWakeHandover;

  /// No description provided for @activitySayWakeReminder.
  ///
  /// In en, this message translates to:
  /// **'a reminder'**
  String get activitySayWakeReminder;

  /// No description provided for @activitySayWakeReview.
  ///
  /// In en, this message translates to:
  /// **'a review'**
  String get activitySayWakeReview;

  /// No description provided for @activitySayWakeBudget.
  ///
  /// In en, this message translates to:
  /// **'a budget answer'**
  String get activitySayWakeBudget;

  /// No description provided for @activitySayWakeEvent.
  ///
  /// In en, this message translates to:
  /// **'an event'**
  String get activitySayWakeEvent;

  /// No description provided for @activitySayOutsideWake.
  ///
  /// In en, this message translates to:
  /// **'woken by {source}'**
  String activitySayOutsideWake(String source);

  /// No description provided for @activitySayOutsideTool.
  ///
  /// In en, this message translates to:
  /// **'used {tool}'**
  String activitySayOutsideTool(String tool);

  /// No description provided for @activitySayOutsideUnanswered.
  ///
  /// In en, this message translates to:
  /// **'{tool} ran without the permission check’s answer'**
  String activitySayOutsideUnanswered(String tool);

  /// No description provided for @activitySayOutsideWorkResult.
  ///
  /// In en, this message translates to:
  /// **'the result of the work “{title}”'**
  String activitySayOutsideWorkResult(String title);

  /// No description provided for @activitySayOutsideConfirmedNote.
  ///
  /// In en, this message translates to:
  /// **'a note you confirmed, written after reading outside content'**
  String get activitySayOutsideConfirmedNote;

  /// No description provided for @activitySayOutsideNote.
  ///
  /// In en, this message translates to:
  /// **'a note written after reading outside content'**
  String get activitySayOutsideNote;

  /// No description provided for @activitySayOutsideEvent.
  ///
  /// In en, this message translates to:
  /// **'an observed event'**
  String get activitySayOutsideEvent;

  /// No description provided for @activitySayOutsideLinkDropped.
  ///
  /// In en, this message translates to:
  /// **'its Node’s link dropped during a run'**
  String get activitySayOutsideLinkDropped;

  /// No description provided for @activitySayOutsideRestart.
  ///
  /// In en, this message translates to:
  /// **'the Gateway restarted while it may have been running'**
  String get activitySayOutsideRestart;

  /// No description provided for @activitySayOutsideReconnect.
  ///
  /// In en, this message translates to:
  /// **'it was running while its Node was not connected'**
  String get activitySayOutsideReconnect;

  /// No description provided for @activitySayInstructionNotRun.
  ///
  /// In en, this message translates to:
  /// **'Instruction to “{title}” was not run: {why}'**
  String activitySayInstructionNotRun(String title, String why);

  /// No description provided for @activitySayToolRefused.
  ///
  /// In en, this message translates to:
  /// **'{tool} refused: {why}'**
  String activitySayToolRefused(String tool, String why);

  /// No description provided for @activitySayToolUnansweredWork.
  ///
  /// In en, this message translates to:
  /// **'{tool} ran without the permission check’s answer; the work now counts as having read outside content'**
  String activitySayToolUnansweredWork(String tool);

  /// No description provided for @activitySayToolUnansweredPot.
  ///
  /// In en, this message translates to:
  /// **'{tool} ran without the permission check’s answer; the pot now counts as having read outside content'**
  String activitySayToolUnansweredPot(String tool);

  /// No description provided for @activitySayOpenWorkRefused.
  ///
  /// In en, this message translates to:
  /// **'Opening work in {workspace} refused: {why}'**
  String activitySayOpenWorkRefused(String workspace, String why);

  /// No description provided for @activitySayInstructionRefused.
  ///
  /// In en, this message translates to:
  /// **'Instruction to “{title}” refused: {why}'**
  String activitySayInstructionRefused(String title, String why);

  /// No description provided for @activitySayMessageRefused.
  ///
  /// In en, this message translates to:
  /// **'Message refused: {why}'**
  String activitySayMessageRefused(String why);

  /// No description provided for @activitySayMessageToPotRefused.
  ///
  /// In en, this message translates to:
  /// **'Message to {name} refused: {why}'**
  String activitySayMessageToPotRefused(String name, String why);

  /// No description provided for @activitySayPotNotWoken.
  ///
  /// In en, this message translates to:
  /// **'Did not wake {name}: {why}'**
  String activitySayPotNotWoken(String name, String why);

  /// No description provided for @activitySayMentionNotDelivered.
  ///
  /// In en, this message translates to:
  /// **'Mention of {name} not delivered: {why}'**
  String activitySayMentionNotDelivered(String name, String why);

  /// No description provided for @activitySayMessageNotDelivered.
  ///
  /// In en, this message translates to:
  /// **'Message to {name} not delivered: {why}'**
  String activitySayMessageNotDelivered(String name, String why);

  /// No description provided for @activitySayHandoverRefused.
  ///
  /// In en, this message translates to:
  /// **'Handover refused: {why}'**
  String activitySayHandoverRefused(String why);

  /// No description provided for @activitySayTakeWorkRefused.
  ///
  /// In en, this message translates to:
  /// **'Could not take over work in {workspace}: {why}'**
  String activitySayTakeWorkRefused(String workspace, String why);

  /// No description provided for @activitySayActionRefused.
  ///
  /// In en, this message translates to:
  /// **'Could not {what}: {why}'**
  String activitySayActionRefused(String what, String why);

  /// No description provided for @activitySayToolUseRefused.
  ///
  /// In en, this message translates to:
  /// **'Could not use {tool}: {why}'**
  String activitySayToolUseRefused(String tool, String why);

  /// No description provided for @activitySayEventReadRefused.
  ///
  /// In en, this message translates to:
  /// **'Could not read an observed event: {why}'**
  String activitySayEventReadRefused(String why);

  /// No description provided for @activitySayEventNoteRefused.
  ///
  /// In en, this message translates to:
  /// **'Could not note an observation: {why}'**
  String activitySayEventNoteRefused(String why);

  /// No description provided for @activitySayBudgetRequestRefused.
  ///
  /// In en, this message translates to:
  /// **'Budget request refused: {why}'**
  String activitySayBudgetRequestRefused(String why);

  /// No description provided for @activitySayWhatReviewInterval.
  ///
  /// In en, this message translates to:
  /// **'set its review interval'**
  String get activitySayWhatReviewInterval;

  /// No description provided for @activitySayWhatReminder.
  ///
  /// In en, this message translates to:
  /// **'set a reminder'**
  String get activitySayWhatReminder;

  /// No description provided for @activitySayWhatThinking.
  ///
  /// In en, this message translates to:
  /// **'set its thinking level'**
  String get activitySayWhatThinking;

  /// No description provided for @activitySayWhatNote.
  ///
  /// In en, this message translates to:
  /// **'write a note'**
  String get activitySayWhatNote;

  /// No description provided for @activitySayWhatSchedule.
  ///
  /// In en, this message translates to:
  /// **'propose a schedule'**
  String get activitySayWhatSchedule;

  /// No description provided for @activitySayWhatScheduleChange.
  ///
  /// In en, this message translates to:
  /// **'propose a schedule change'**
  String get activitySayWhatScheduleChange;

  /// No description provided for @activitySayWhatEventCreate.
  ///
  /// In en, this message translates to:
  /// **'propose a new calendar event'**
  String get activitySayWhatEventCreate;

  /// No description provided for @activitySayWhatEventUpdate.
  ///
  /// In en, this message translates to:
  /// **'propose a calendar change'**
  String get activitySayWhatEventUpdate;

  /// No description provided for @activitySayWhatEventDelete.
  ///
  /// In en, this message translates to:
  /// **'propose a calendar deletion'**
  String get activitySayWhatEventDelete;

  /// No description provided for @activitySayWhySenderPaused.
  ///
  /// In en, this message translates to:
  /// **'the sender is paused'**
  String get activitySayWhySenderPaused;

  /// No description provided for @activitySayWhySenderArchived.
  ///
  /// In en, this message translates to:
  /// **'the sender is archived'**
  String get activitySayWhySenderArchived;

  /// No description provided for @activitySayWhyReceiverArchived.
  ///
  /// In en, this message translates to:
  /// **'the receiver is archived'**
  String get activitySayWhyReceiverArchived;

  /// No description provided for @activitySayWhySenderRules.
  ///
  /// In en, this message translates to:
  /// **'the sender’s message rules do not allow it'**
  String get activitySayWhySenderRules;

  /// No description provided for @activitySayWhyReceiverRules.
  ///
  /// In en, this message translates to:
  /// **'the receiver’s message rules do not allow it'**
  String get activitySayWhyReceiverRules;

  /// No description provided for @activitySayWhyReceiverLeft.
  ///
  /// In en, this message translates to:
  /// **'the receiver is no longer in the group'**
  String get activitySayWhyReceiverLeft;

  /// No description provided for @activitySayWhyClaimed.
  ///
  /// In en, this message translates to:
  /// **'it was claimed already'**
  String get activitySayWhyClaimed;

  /// No description provided for @activitySayWhyRefused.
  ///
  /// In en, this message translates to:
  /// **'it was refused already'**
  String get activitySayWhyRefused;

  /// No description provided for @activitySayWhyNoRevision.
  ///
  /// In en, this message translates to:
  /// **'it carries no revision of the pot'**
  String get activitySayWhyNoRevision;

  /// No description provided for @activitySayWhyNoSender.
  ///
  /// In en, this message translates to:
  /// **'it carries no record of the pot that sent it'**
  String get activitySayWhyNoSender;

  /// No description provided for @activitySayWhyWorkMoved.
  ///
  /// In en, this message translates to:
  /// **'the work is no longer that pot’s'**
  String get activitySayWhyWorkMoved;

  /// No description provided for @activitySayWhyPotGone.
  ///
  /// In en, this message translates to:
  /// **'the pot is gone'**
  String get activitySayWhyPotGone;

  /// No description provided for @activitySayWhySettingsChanged.
  ///
  /// In en, this message translates to:
  /// **'the pot’s settings changed after it was admitted'**
  String get activitySayWhySettingsChanged;

  /// No description provided for @activitySayWhyModelNotDirect.
  ///
  /// In en, this message translates to:
  /// **'its model is no longer one the pot starts directly'**
  String get activitySayWhyModelNotDirect;

  /// No description provided for @potProfileArchived.
  ///
  /// In en, this message translates to:
  /// **'Archived'**
  String get potProfileArchived;

  /// No description provided for @handoverKindResponsibility.
  ///
  /// In en, this message translates to:
  /// **'Duty'**
  String get handoverKindResponsibility;

  /// No description provided for @handoverKindReminder.
  ///
  /// In en, this message translates to:
  /// **'Follow-up'**
  String get handoverKindReminder;

  /// No description provided for @handoverKindWork.
  ///
  /// In en, this message translates to:
  /// **'Work'**
  String get handoverKindWork;

  /// No description provided for @handoverKindGroupHost.
  ///
  /// In en, this message translates to:
  /// **'Host'**
  String get handoverKindGroupHost;

  /// No description provided for @handoverToLabel.
  ///
  /// In en, this message translates to:
  /// **'To'**
  String get handoverToLabel;

  /// No description provided for @handoverMeAvatar.
  ///
  /// In en, this message translates to:
  /// **'Me'**
  String get handoverMeAvatar;

  /// No description provided for @handoverNoOne.
  ///
  /// In en, this message translates to:
  /// **'No one'**
  String get handoverNoOne;

  /// No description provided for @handoverFitOk.
  ///
  /// In en, this message translates to:
  /// **'Enough permissions'**
  String get handoverFitOk;

  /// No description provided for @handoverFitOkYou.
  ///
  /// In en, this message translates to:
  /// **'You manage it yourself, as when you take work over'**
  String get handoverFitOkYou;

  /// No description provided for @handoverNeedsReach.
  ///
  /// In en, this message translates to:
  /// **'Needs: “{reach}”, as {name} has'**
  String handoverNeedsReach(String reach, String name);

  /// No description provided for @handoverWillDo.
  ///
  /// In en, this message translates to:
  /// **'Will do: {text}'**
  String handoverWillDo(String text);

  /// No description provided for @handoverNeedsNothing.
  ///
  /// In en, this message translates to:
  /// **'Needs: nothing more'**
  String get handoverNeedsNothing;

  /// No description provided for @handoverReminderDoes.
  ///
  /// In en, this message translates to:
  /// **'Will do: remind at the time that was set'**
  String get handoverReminderDoes;

  /// No description provided for @handoverNeedsWork.
  ///
  /// In en, this message translates to:
  /// **'Needs: may open work where this work runs'**
  String get handoverNeedsWork;

  /// No description provided for @handoverWorkDoes.
  ///
  /// In en, this message translates to:
  /// **'Will do: coordinate this work; its record still says From {name}'**
  String handoverWorkDoes(String name);

  /// No description provided for @handoverNeedsMember.
  ///
  /// In en, this message translates to:
  /// **'Needs: to be in the group'**
  String get handoverNeedsMember;

  /// No description provided for @handoverHostDoes.
  ///
  /// In en, this message translates to:
  /// **'Will do: answer messages without an @ and decide who takes them'**
  String get handoverHostDoes;

  /// No description provided for @handoverGroupPots.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 person} other{{count} people}}'**
  String handoverGroupPots(int count);

  /// No description provided for @handoverAdjust.
  ///
  /// In en, this message translates to:
  /// **'Adjust {name}\'s permissions…'**
  String handoverAdjust(String name);

  /// No description provided for @handoverCheckLabel.
  ///
  /// In en, this message translates to:
  /// **'Hand over this item'**
  String get handoverCheckLabel;

  /// No description provided for @handoverTitle.
  ///
  /// In en, this message translates to:
  /// **'Hand over'**
  String get handoverTitle;

  /// No description provided for @handoverRoute.
  ///
  /// In en, this message translates to:
  /// **'{from} → {to}'**
  String handoverRoute(String from, String to);

  /// No description provided for @handoverWho.
  ///
  /// In en, this message translates to:
  /// **'To whom'**
  String get handoverWho;

  /// No description provided for @handoverItems.
  ///
  /// In en, this message translates to:
  /// **'What to hand over'**
  String get handoverItems;

  /// No description provided for @handoverNote.
  ///
  /// In en, this message translates to:
  /// **'After the handover {name} no longer does these; you can hand them back later. Both conversations and the activity record it. A pot\'s own proposal also needs your OK.'**
  String handoverNote(String name);

  /// No description provided for @handoverProposedTitle.
  ///
  /// In en, this message translates to:
  /// **'{name} proposes a handover.'**
  String handoverProposedTitle(String name);

  /// No description provided for @handoverProposedText.
  ///
  /// In en, this message translates to:
  /// **'It wants to give {items} to {to}; nothing changes until you confirm.'**
  String handoverProposedText(String items, String to);

  /// No description provided for @handoverQuoted.
  ///
  /// In en, this message translates to:
  /// **'“{text}”'**
  String handoverQuoted(String text);

  /// No description provided for @handoverNext.
  ///
  /// In en, this message translates to:
  /// **'Next'**
  String get handoverNext;

  /// No description provided for @handoverConfirm.
  ///
  /// In en, this message translates to:
  /// **'Hand over {count, plural, =1{1 item} other{{count} items}} to {name}'**
  String handoverConfirm(int count, String name);

  /// No description provided for @handoverReject.
  ///
  /// In en, this message translates to:
  /// **'Reject'**
  String get handoverReject;

  /// No description provided for @handoverNothingFits.
  ///
  /// In en, this message translates to:
  /// **'None of these can go to {name}; reject it or choose again.'**
  String handoverNothingFits(String name);

  /// No description provided for @handoverApplied.
  ///
  /// In en, this message translates to:
  /// **'Handed over.'**
  String get handoverApplied;

  /// No description provided for @handoverRejected.
  ///
  /// In en, this message translates to:
  /// **'Rejected; nothing was handed over.'**
  String get handoverRejected;

  /// No description provided for @handoverTokensLeft.
  ///
  /// In en, this message translates to:
  /// **'{tokens} tokens left today'**
  String handoverTokensLeft(String tokens);

  /// No description provided for @handoverYouSub.
  ///
  /// In en, this message translates to:
  /// **'Works come to you; other items stop'**
  String get handoverYouSub;

  /// No description provided for @handoverEmpty.
  ///
  /// In en, this message translates to:
  /// **'{name} holds nothing to hand over.'**
  String handoverEmpty(String name);

  /// No description provided for @retireTitle.
  ///
  /// In en, this message translates to:
  /// **'Remove {name}'**
  String retireTitle(String name);

  /// No description provided for @retireSubtitle.
  ///
  /// In en, this message translates to:
  /// **'First choose who takes what'**
  String get retireSubtitle;

  /// No description provided for @retireArchive.
  ///
  /// In en, this message translates to:
  /// **'Archive'**
  String get retireArchive;

  /// No description provided for @retireDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get retireDelete;

  /// No description provided for @retireArchiveNote.
  ///
  /// In en, this message translates to:
  /// **'Archive: it stops and keeps its personality and memory; you can restore it later.'**
  String get retireArchiveNote;

  /// No description provided for @retireDeleteNote.
  ///
  /// In en, this message translates to:
  /// **'Delete: its personality, memory and settings are removed; this can\'t be undone.'**
  String get retireDeleteNote;

  /// No description provided for @retireItems.
  ///
  /// In en, this message translates to:
  /// **'Can hand over · {count}'**
  String retireItems(int count);

  /// No description provided for @retireItemsNote.
  ///
  /// In en, this message translates to:
  /// **'Tap an item for details. A handover moves items, not permissions.'**
  String get retireItemsNote;

  /// No description provided for @retireGiveAll.
  ///
  /// In en, this message translates to:
  /// **'Give everything to…'**
  String get retireGiveAll;

  /// No description provided for @retireResponsibilityStays.
  ///
  /// In en, this message translates to:
  /// **'stays with the archived pot'**
  String get retireResponsibilityStays;

  /// No description provided for @retireResponsibilityRemoved.
  ///
  /// In en, this message translates to:
  /// **'is removed'**
  String get retireResponsibilityRemoved;

  /// No description provided for @retireReminderCancelled.
  ///
  /// In en, this message translates to:
  /// **'is cancelled'**
  String get retireReminderCancelled;

  /// No description provided for @retireWorkGoesOn.
  ///
  /// In en, this message translates to:
  /// **'goes on without a pot; you take it over'**
  String get retireWorkGoesOn;

  /// No description provided for @retireGroupNoHost.
  ///
  /// In en, this message translates to:
  /// **'the group has no host'**
  String get retireGroupNoHost;

  /// No description provided for @retireNeedsHost.
  ///
  /// In en, this message translates to:
  /// **'Choose a new host for the group first'**
  String get retireNeedsHost;

  /// No description provided for @fitUserNoResponsibilities.
  ///
  /// In en, this message translates to:
  /// **'The user does not hold a pot\'s responsibilities'**
  String get fitUserNoResponsibilities;

  /// No description provided for @fitReminderEnds.
  ///
  /// In en, this message translates to:
  /// **'The reminder ends'**
  String get fitReminderEnds;

  /// No description provided for @fitGroupNeedsPot.
  ///
  /// In en, this message translates to:
  /// **'A group is hosted by a pot'**
  String get fitGroupNeedsPot;

  /// No description provided for @fitMayDoLess.
  ///
  /// In en, this message translates to:
  /// **'{name} may do less'**
  String fitMayDoLess(String name);

  /// No description provided for @fitMayNotWork.
  ///
  /// In en, this message translates to:
  /// **'{name} may not work there'**
  String fitMayNotWork(String name);

  /// No description provided for @fitNotInGroup.
  ///
  /// In en, this message translates to:
  /// **'{name} is not in the group'**
  String fitNotInGroup(String name);

  /// No description provided for @fitHadRecently.
  ///
  /// In en, this message translates to:
  /// **'{name} had this recently; only the user can hand it back'**
  String fitHadRecently(String name);

  /// No description provided for @fitChanged.
  ///
  /// In en, this message translates to:
  /// **'It changed or is gone'**
  String get fitChanged;

  /// No description provided for @retireDropsWaiting.
  ///
  /// In en, this message translates to:
  /// **'{count} waiting messages and events are dropped'**
  String retireDropsWaiting(String count);

  /// No description provided for @retireTakesNoWakes.
  ///
  /// In en, this message translates to:
  /// **'{name} takes no wakes and does nothing until restored'**
  String retireTakesNoWakes(String name);

  /// No description provided for @retireDeletesAll.
  ///
  /// In en, this message translates to:
  /// **'Its session, memory, personality and settings are deleted'**
  String get retireDeletesAll;

  /// No description provided for @retireKeepsActivity.
  ///
  /// In en, this message translates to:
  /// **'Its activity and its messages in threads, with its name and look, until your retention removes them'**
  String get retireKeepsActivity;

  /// No description provided for @retireKeepsSettings.
  ///
  /// In en, this message translates to:
  /// **'Its personality, settings and memory; restoring does not take handed-over items back'**
  String get retireKeepsSettings;

  /// No description provided for @retireBlocked.
  ///
  /// In en, this message translates to:
  /// **'These can\'t be handed over yet. Pick another receiver, or end them:'**
  String get retireBlocked;

  /// No description provided for @retireBlockedItem.
  ///
  /// In en, this message translates to:
  /// **'{item}: {reason}'**
  String retireBlockedItem(String item, String reason);

  /// No description provided for @retireStops.
  ///
  /// In en, this message translates to:
  /// **'Will stop'**
  String get retireStops;

  /// No description provided for @retireKept.
  ///
  /// In en, this message translates to:
  /// **'Kept'**
  String get retireKept;

  /// No description provided for @consentsEnd.
  ///
  /// In en, this message translates to:
  /// **'Permissions that end'**
  String get consentsEnd;

  /// No description provided for @consentsEndNote.
  ///
  /// In en, this message translates to:
  /// **'They are not passed on: whoever takes over asks you again.'**
  String get consentsEndNote;

  /// No description provided for @consentStartWork.
  ///
  /// In en, this message translates to:
  /// **'Start work'**
  String get consentStartWork;

  /// No description provided for @consentLine.
  ///
  /// In en, this message translates to:
  /// **'{pot}: {what} · {target}'**
  String consentLine(String pot, String what, String target);

  /// No description provided for @retireArchiveButton.
  ///
  /// In en, this message translates to:
  /// **'Hand over and archive {name}'**
  String retireArchiveButton(String name);

  /// No description provided for @retireDeleteButton.
  ///
  /// In en, this message translates to:
  /// **'Hand over and delete {name}'**
  String retireDeleteButton(String name);

  /// No description provided for @retirePickTitle.
  ///
  /// In en, this message translates to:
  /// **'Who takes {item}?'**
  String retirePickTitle(String item);

  /// No description provided for @retirePickSub.
  ///
  /// In en, this message translates to:
  /// **'The receiver uses only its own permissions; when they aren\'t enough the item narrows. No permission is added.'**
  String get retirePickSub;

  /// No description provided for @retirePickAllTitle.
  ///
  /// In en, this message translates to:
  /// **'Give everything to whom?'**
  String get retirePickAllTitle;

  /// No description provided for @retirePickAllSub.
  ///
  /// In en, this message translates to:
  /// **'Every item goes to the same one; you can still change each item after.'**
  String get retirePickAllSub;

  /// No description provided for @retirePickAllFits.
  ///
  /// In en, this message translates to:
  /// **'Every item fits'**
  String get retirePickAllFits;

  /// No description provided for @retirePickAllMisfits.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 item doesn\'t fully fit} other{{count} items don\'t fully fit}}'**
  String retirePickAllMisfits(int count);

  /// No description provided for @retireDeleteTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete {name}?'**
  String retireDeleteTitle(String name);

  /// No description provided for @retireDeleteBody.
  ///
  /// In en, this message translates to:
  /// **'Its personality, memory and settings are removed for good; its conversations stay, read-only. Type {name} to confirm.'**
  String retireDeleteBody(String name);

  /// No description provided for @retireDeleteField.
  ///
  /// In en, this message translates to:
  /// **'Pot name'**
  String get retireDeleteField;

  /// No description provided for @groupNewCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =0{No pots selected} =1{1 pot selected} other{{count} pots selected}}'**
  String groupNewCount(int count);

  /// No description provided for @groupAvatarFaces.
  ///
  /// In en, this message translates to:
  /// **'Members\' faces'**
  String get groupAvatarFaces;

  /// No description provided for @groupAvatarNote.
  ///
  /// In en, this message translates to:
  /// **'Members\' faces by default; you can also pick a colour or upload a picture'**
  String get groupAvatarNote;

  /// No description provided for @groupName.
  ///
  /// In en, this message translates to:
  /// **'Name'**
  String get groupName;

  /// No description provided for @groupNameHint.
  ///
  /// In en, this message translates to:
  /// **'Group name'**
  String get groupNameHint;

  /// No description provided for @groupMembers.
  ///
  /// In en, this message translates to:
  /// **'Members'**
  String get groupMembers;

  /// No description provided for @groupHost.
  ///
  /// In en, this message translates to:
  /// **'Host'**
  String get groupHost;

  /// No description provided for @groupHostNote.
  ///
  /// In en, this message translates to:
  /// **'Without an @, the host answers and decides who to hand things to. The host gets no other member\'s permissions.'**
  String get groupHostNote;

  /// No description provided for @groupHostPickFirst.
  ///
  /// In en, this message translates to:
  /// **'Tick the members first, then choose the host.'**
  String get groupHostPickFirst;

  /// No description provided for @groupCreate.
  ///
  /// In en, this message translates to:
  /// **'Create'**
  String get groupCreate;

  /// No description provided for @groupNameMissing.
  ///
  /// In en, this message translates to:
  /// **'Give the group a name'**
  String get groupNameMissing;

  /// No description provided for @groupMemberRule.
  ///
  /// In en, this message translates to:
  /// **'A group has 2 to 16 pots'**
  String get groupMemberRule;

  /// No description provided for @groupHostMissing.
  ///
  /// In en, this message translates to:
  /// **'Choose a host among the members'**
  String get groupHostMissing;

  /// No description provided for @groupHostTag.
  ///
  /// In en, this message translates to:
  /// **'Host'**
  String get groupHostTag;

  /// No description provided for @groupMemberHost.
  ///
  /// In en, this message translates to:
  /// **'{name} (host)'**
  String groupMemberHost(String name);

  /// No description provided for @groupComposerHint.
  ///
  /// In en, this message translates to:
  /// **'Without @, {host} answers…'**
  String groupComposerHint(String host);

  /// No description provided for @groupComposerHintNoHost.
  ///
  /// In en, this message translates to:
  /// **'Message the group…'**
  String get groupComposerHintNoHost;

  /// No description provided for @groupComposerTo.
  ///
  /// In en, this message translates to:
  /// **'To {names}…'**
  String groupComposerTo(String names);

  /// No description provided for @groupTargetTo.
  ///
  /// In en, this message translates to:
  /// **'To'**
  String get groupTargetTo;

  /// No description provided for @groupTargetRemove.
  ///
  /// In en, this message translates to:
  /// **'Don\'t send to {name}'**
  String groupTargetRemove(String name);

  /// No description provided for @groupMention.
  ///
  /// In en, this message translates to:
  /// **'@ a member'**
  String get groupMention;

  /// No description provided for @groupMentionLabel.
  ///
  /// In en, this message translates to:
  /// **'Choose who to @'**
  String get groupMentionLabel;

  /// No description provided for @groupMentionHeader.
  ///
  /// In en, this message translates to:
  /// **'Who is it for? Each uses only its own permissions and budget'**
  String get groupMentionHeader;

  /// No description provided for @groupMentionAll.
  ///
  /// In en, this message translates to:
  /// **'Everyone'**
  String get groupMentionAll;

  /// No description provided for @groupMentionAllWarning.
  ///
  /// In en, this message translates to:
  /// **'Every member will be woken and reply, each on its own budget'**
  String get groupMentionAllWarning;

  /// No description provided for @groupInfo.
  ///
  /// In en, this message translates to:
  /// **'Group info'**
  String get groupInfo;

  /// No description provided for @groupEditLook.
  ///
  /// In en, this message translates to:
  /// **'Change name and avatar'**
  String get groupEditLook;

  /// No description provided for @groupMembersCount.
  ///
  /// In en, this message translates to:
  /// **'Members · {count}'**
  String groupMembersCount(int count);

  /// No description provided for @groupYouDetail.
  ///
  /// In en, this message translates to:
  /// **'Creator · can change the members and the host'**
  String get groupYouDetail;

  /// No description provided for @groupEditMembers.
  ///
  /// In en, this message translates to:
  /// **'Add or remove members'**
  String get groupEditMembers;

  /// No description provided for @groupPermissionsNote.
  ///
  /// In en, this message translates to:
  /// **'Permissions don\'t merge in a group. When the host hands something to another member, that member uses only its own permissions.'**
  String get groupPermissionsNote;

  /// No description provided for @groupNoHost.
  ///
  /// In en, this message translates to:
  /// **'No host'**
  String get groupNoHost;

  /// No description provided for @groupHostStays.
  ///
  /// In en, this message translates to:
  /// **'The host stays a member; choose another host first'**
  String get groupHostStays;

  /// No description provided for @groupDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete group…'**
  String get groupDelete;

  /// No description provided for @groupDeleteNote.
  ///
  /// In en, this message translates to:
  /// **'Deleting the group deletes neither its members nor the works they opened.'**
  String get groupDeleteNote;

  /// No description provided for @groupDeleteTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete {name}?'**
  String groupDeleteTitle(String name);

  /// No description provided for @groupDeleteBody.
  ///
  /// In en, this message translates to:
  /// **'Its messages are deleted for good. The member pots and their works stay.'**
  String get groupDeleteBody;

  /// No description provided for @createUnansweredAgain.
  ///
  /// In en, this message translates to:
  /// **'No answer came back. Press Create again; nothing is made twice.'**
  String get createUnansweredAgain;

  /// No description provided for @createUnansweredLook.
  ///
  /// In en, this message translates to:
  /// **'No answer came back. Look in the list before you press Create again.'**
  String get createUnansweredLook;

  /// No description provided for @groupConflict.
  ///
  /// In en, this message translates to:
  /// **'The group changed on another device. Your edit is kept; check it and save again.'**
  String get groupConflict;

  /// No description provided for @groupChangedName.
  ///
  /// In en, this message translates to:
  /// **'Name is now {name}'**
  String groupChangedName(String name);

  /// No description provided for @groupChangedAvatar.
  ///
  /// In en, this message translates to:
  /// **'The avatar changed'**
  String get groupChangedAvatar;

  /// No description provided for @groupChangedMembers.
  ///
  /// In en, this message translates to:
  /// **'Members are now {names}'**
  String groupChangedMembers(String names);

  /// No description provided for @groupChangedHost.
  ///
  /// In en, this message translates to:
  /// **'Host is now {name}'**
  String groupChangedHost(String name);

  /// No description provided for @groupGone.
  ///
  /// In en, this message translates to:
  /// **'This group was deleted.'**
  String get groupGone;

  /// No description provided for @settingsPots.
  ///
  /// In en, this message translates to:
  /// **'Pots'**
  String get settingsPots;

  /// No description provided for @settingsPotsCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 pot} other{{count} pots}}'**
  String settingsPotsCount(int count);

  /// No description provided for @settingsPotsMonth.
  ///
  /// In en, this message translates to:
  /// **'this month {used} / {cap}'**
  String settingsPotsMonth(String used, String cap);

  /// No description provided for @settingsPotsMonthNoCap.
  ///
  /// In en, this message translates to:
  /// **'this month {used}'**
  String settingsPotsMonthNoCap(String used);

  /// No description provided for @potsPageSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Tap one to open its settings'**
  String get potsPageSubtitle;

  /// No description provided for @potsTotals.
  ///
  /// In en, this message translates to:
  /// **'All pots together'**
  String get potsTotals;

  /// No description provided for @potsTotalMonth.
  ///
  /// In en, this message translates to:
  /// **'This month'**
  String get potsTotalMonth;

  /// No description provided for @potsTotalToday.
  ///
  /// In en, this message translates to:
  /// **'Tokens today'**
  String get potsTotalToday;

  /// No description provided for @potsTotalNoCap.
  ///
  /// In en, this message translates to:
  /// **'{used} · no limit'**
  String potsTotalNoCap(String used);

  /// No description provided for @potsCaps.
  ///
  /// In en, this message translates to:
  /// **'Total limits'**
  String get potsCaps;

  /// No description provided for @potsCapsBoth.
  ///
  /// In en, this message translates to:
  /// **'{money}/month · {tokens}/day'**
  String potsCapsBoth(String money, String tokens);

  /// No description provided for @potsCapsMoney.
  ///
  /// In en, this message translates to:
  /// **'{money}/month'**
  String potsCapsMoney(String money);

  /// No description provided for @potsCapsTokens.
  ///
  /// In en, this message translates to:
  /// **'{tokens} tokens/day'**
  String potsCapsTokens(String tokens);

  /// No description provided for @potsNoLimit.
  ///
  /// In en, this message translates to:
  /// **'No limit'**
  String get potsNoLimit;

  /// No description provided for @potsCapsMonth.
  ///
  /// In en, this message translates to:
  /// **'A month'**
  String get potsCapsMonth;

  /// No description provided for @potsCapsDay.
  ///
  /// In en, this message translates to:
  /// **'A day'**
  String get potsCapsDay;

  /// No description provided for @potsCapsUsd.
  ///
  /// In en, this message translates to:
  /// **'USD'**
  String get potsCapsUsd;

  /// No description provided for @potsCapsTokensUnit.
  ///
  /// In en, this message translates to:
  /// **'tokens'**
  String get potsCapsTokensUnit;

  /// No description provided for @potsCapsSheetNote.
  ///
  /// In en, this message translates to:
  /// **'0 means no total limit. Subscription use counts toward money only when \"Show API-equivalent price\" is on.'**
  String get potsCapsSheetNote;

  /// No description provided for @potsCapsMoneyInvalid.
  ///
  /// In en, this message translates to:
  /// **'Enter an amount of 0 or more, such as 50 or 12.5.'**
  String get potsCapsMoneyInvalid;

  /// No description provided for @potsCapsTokensInvalid.
  ///
  /// In en, this message translates to:
  /// **'Enter a whole number of tokens, 0 or more.'**
  String get potsCapsTokensInvalid;

  /// No description provided for @potsExhausted.
  ///
  /// In en, this message translates to:
  /// **'When used up'**
  String get potsExhausted;

  /// No description provided for @potsExhaustedAsk.
  ///
  /// In en, this message translates to:
  /// **'Stop and tell you'**
  String get potsExhaustedAsk;

  /// No description provided for @potsExhaustedAskDetail.
  ///
  /// In en, this message translates to:
  /// **'A pot\'s next model request is refused, and you are told.'**
  String get potsExhaustedAskDetail;

  /// No description provided for @potsExhaustedPause.
  ///
  /// In en, this message translates to:
  /// **'Pause all pots'**
  String get potsExhaustedPause;

  /// No description provided for @potsExhaustedPauseDetail.
  ///
  /// In en, this message translates to:
  /// **'Messages and events wait until the limit starts over.'**
  String get potsExhaustedPauseDetail;

  /// No description provided for @potsRetention.
  ///
  /// In en, this message translates to:
  /// **'Activity kept'**
  String get potsRetention;

  /// No description provided for @potsRetentionDays.
  ///
  /// In en, this message translates to:
  /// **'{days, plural, =1{1 day} other{{days} days}}'**
  String potsRetentionDays(int days);

  /// No description provided for @potsRetentionUnit.
  ///
  /// In en, this message translates to:
  /// **'days'**
  String get potsRetentionUnit;

  /// No description provided for @potsRetentionNote.
  ///
  /// In en, this message translates to:
  /// **'1 to 3650 days. Older activity, and the names of deleted pots, are removed.'**
  String get potsRetentionNote;

  /// No description provided for @potsRetentionInvalid.
  ///
  /// In en, this message translates to:
  /// **'Enter a number of days from 1 to 3650.'**
  String get potsRetentionInvalid;

  /// No description provided for @potsApiEquivalent.
  ///
  /// In en, this message translates to:
  /// **'Show API-equivalent price'**
  String get potsApiEquivalent;

  /// No description provided for @potsApiEquivalentDetail.
  ///
  /// In en, this message translates to:
  /// **'Subscription use counts toward money limits at API prices, marked as an estimate.'**
  String get potsApiEquivalentDetail;

  /// No description provided for @potsCapsNote.
  ///
  /// In en, this message translates to:
  /// **'Each pot also has its own limits; whichever is reached first applies.'**
  String get potsCapsNote;

  /// No description provided for @potsCapsNoteNone.
  ///
  /// In en, this message translates to:
  /// **'A pot\'s own limits apply too; whichever is reached first applies. A pot with no limit of its own is stopped only by these total limits.'**
  String get potsCapsNoteNone;

  /// No description provided for @potsSettingsConflict.
  ///
  /// In en, this message translates to:
  /// **'The settings changed on another device and are read again. Your edit is kept; save again to use it.'**
  String get potsSettingsConflict;

  /// No description provided for @potsNone.
  ///
  /// In en, this message translates to:
  /// **'No pots yet.'**
  String get potsNone;

  /// No description provided for @potsReaderGroup.
  ///
  /// In en, this message translates to:
  /// **'Reading web pages'**
  String get potsReaderGroup;

  /// No description provided for @potsReaderModel.
  ///
  /// In en, this message translates to:
  /// **'Reader model'**
  String get potsReaderModel;

  /// No description provided for @potsReaderModelDefault.
  ///
  /// In en, this message translates to:
  /// **'Default ({model})'**
  String potsReaderModelDefault(String model);

  /// No description provided for @potsReaderModelNone.
  ///
  /// In en, this message translates to:
  /// **'No model available'**
  String get potsReaderModelNone;

  /// No description provided for @potsReaderModelFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not be read'**
  String get potsReaderModelFailed;

  /// No description provided for @potsReaderModelNote.
  ///
  /// In en, this message translates to:
  /// **'Pots read web pages through a short digest that this model writes, not through the page itself. One model is used for all pots.'**
  String get potsReaderModelNote;

  /// No description provided for @potsReaderModelUseDefault.
  ///
  /// In en, this message translates to:
  /// **'Use default'**
  String get potsReaderModelUseDefault;

  /// No description provided for @potsReaderModelUseDefaultDetail.
  ///
  /// In en, this message translates to:
  /// **'The lowest-priced model that is set up.'**
  String get potsReaderModelUseDefaultDetail;

  /// No description provided for @potsReaderModelConflict.
  ///
  /// In en, this message translates to:
  /// **'The reader model was changed on another device. This is the current one.'**
  String get potsReaderModelConflict;

  /// No description provided for @potsThinkingAuto.
  ///
  /// In en, this message translates to:
  /// **'{level} (auto)'**
  String potsThinkingAuto(String level);

  /// No description provided for @potsArchived.
  ///
  /// In en, this message translates to:
  /// **'Archived'**
  String get potsArchived;

  /// No description provided for @potsArchivedOn.
  ///
  /// In en, this message translates to:
  /// **'Archived {date}'**
  String potsArchivedOn(String date);

  /// No description provided for @potsRestore.
  ///
  /// In en, this message translates to:
  /// **'Restore…'**
  String get potsRestore;

  /// No description provided for @potsRestoreTitle.
  ///
  /// In en, this message translates to:
  /// **'Restore {name}?'**
  String potsRestoreTitle(String name);

  /// No description provided for @potsRestoreBody.
  ///
  /// In en, this message translates to:
  /// **'{name} comes back paused, with its settings and conversation. Resume it from its profile.'**
  String potsRestoreBody(String name);

  /// No description provided for @potsRestoreConfirm.
  ///
  /// In en, this message translates to:
  /// **'Restore'**
  String get potsRestoreConfirm;

  /// No description provided for @potsRestoreConflict.
  ///
  /// In en, this message translates to:
  /// **'{name} changed elsewhere and was read again. Try again.'**
  String potsRestoreConflict(String name);

  /// No description provided for @meEdit.
  ///
  /// In en, this message translates to:
  /// **'Edit'**
  String get meEdit;

  /// No description provided for @meOverview.
  ///
  /// In en, this message translates to:
  /// **'Overview'**
  String get meOverview;

  /// No description provided for @meStatTotal.
  ///
  /// In en, this message translates to:
  /// **'Tokens in total'**
  String get meStatTotal;

  /// No description provided for @meStatTopDay.
  ///
  /// In en, this message translates to:
  /// **'Most tokens in a day'**
  String get meStatTopDay;

  /// No description provided for @meStatSpent.
  ///
  /// In en, this message translates to:
  /// **'Spent this month'**
  String get meStatSpent;

  /// No description provided for @meStatRequests.
  ///
  /// In en, this message translates to:
  /// **'Requests this month'**
  String get meStatRequests;

  /// No description provided for @meStatLongestStreak.
  ///
  /// In en, this message translates to:
  /// **'Longest streak'**
  String get meStatLongestStreak;

  /// No description provided for @meStatStreak.
  ///
  /// In en, this message translates to:
  /// **'Current streak'**
  String get meStatStreak;

  /// No description provided for @meDays.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 day} other{{count} days}}'**
  String meDays(int count);

  /// No description provided for @meStatsNote.
  ///
  /// In en, this message translates to:
  /// **'Includes you and all pots; costs follow each provider\'s prices.'**
  String get meStatsNote;

  /// No description provided for @meEstimate.
  ///
  /// In en, this message translates to:
  /// **'Subscription use this month at API prices: about {amount}. This is an estimate, not money spent.'**
  String meEstimate(String amount);

  /// No description provided for @meActivity.
  ///
  /// In en, this message translates to:
  /// **'Token activity'**
  String get meActivity;

  /// No description provided for @meDaily.
  ///
  /// In en, this message translates to:
  /// **'Each day'**
  String get meDaily;

  /// No description provided for @meWeekly.
  ///
  /// In en, this message translates to:
  /// **'Each week'**
  String get meWeekly;

  /// No description provided for @meCumulative.
  ///
  /// In en, this message translates to:
  /// **'Running total'**
  String get meCumulative;

  /// No description provided for @meTabDay.
  ///
  /// In en, this message translates to:
  /// **'Day'**
  String get meTabDay;

  /// No description provided for @meTabWeek.
  ///
  /// In en, this message translates to:
  /// **'Week'**
  String get meTabWeek;

  /// No description provided for @meTabTotal.
  ///
  /// In en, this message translates to:
  /// **'Total'**
  String get meTabTotal;

  /// No description provided for @meLess.
  ///
  /// In en, this message translates to:
  /// **'Less'**
  String get meLess;

  /// No description provided for @meMore.
  ///
  /// In en, this message translates to:
  /// **'More'**
  String get meMore;

  /// No description provided for @meHeatmapLabel.
  ///
  /// In en, this message translates to:
  /// **'Tokens per day, last {weeks} weeks'**
  String meHeatmapLabel(int weeks);

  /// No description provided for @meWeeksLabel.
  ///
  /// In en, this message translates to:
  /// **'Tokens per week, last 12 weeks'**
  String get meWeeksLabel;

  /// No description provided for @meTotalLabel.
  ///
  /// In en, this message translates to:
  /// **'Running total of tokens'**
  String get meTotalLabel;

  /// No description provided for @meTwelveWeeksAgo.
  ///
  /// In en, this message translates to:
  /// **'12 weeks ago'**
  String get meTwelveWeeksAgo;

  /// No description provided for @meThisWeek.
  ///
  /// In en, this message translates to:
  /// **'This week {value}'**
  String meThisWeek(String value);

  /// No description provided for @meNow.
  ///
  /// In en, this message translates to:
  /// **'Now {value}'**
  String meNow(String value);

  /// No description provided for @meDayTip.
  ///
  /// In en, this message translates to:
  /// **'{date} · {tokens} tokens'**
  String meDayTip(String date, String tokens);

  /// No description provided for @meDayTipNone.
  ///
  /// In en, this message translates to:
  /// **'{date} · no use'**
  String meDayTipNone(String date);

  /// No description provided for @meByWho.
  ///
  /// In en, this message translates to:
  /// **'Who used how much this month'**
  String get meByWho;

  /// No description provided for @meNoPriceKnown.
  ///
  /// In en, this message translates to:
  /// **'No price known for {models}. Those requests are not in the money totals.'**
  String meNoPriceKnown(String models);

  /// No description provided for @meEstimatedCounts.
  ///
  /// In en, this message translates to:
  /// **'Some providers report no usage; their counts are estimates.'**
  String get meEstimatedCounts;

  /// No description provided for @meByModel.
  ///
  /// In en, this message translates to:
  /// **'Models used this month'**
  String get meByModel;

  /// No description provided for @meYou.
  ///
  /// In en, this message translates to:
  /// **'{name} (you)'**
  String meYou(String name);

  /// No description provided for @meDeletedPot.
  ///
  /// In en, this message translates to:
  /// **'Deleted pot'**
  String get meDeletedPot;

  /// No description provided for @meNothingThisMonth.
  ///
  /// In en, this message translates to:
  /// **'Nothing used this month yet.'**
  String get meNothingThisMonth;

  /// No description provided for @meOnlyYou.
  ///
  /// In en, this message translates to:
  /// **'Only you can see this.'**
  String get meOnlyYou;

  /// No description provided for @meDrawerMonth.
  ///
  /// In en, this message translates to:
  /// **'This month {amount}'**
  String meDrawerMonth(String amount);

  /// No description provided for @meDrawerStreak.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1-day streak} other{{count}-day streak}}'**
  String meDrawerStreak(int count);

  /// No description provided for @meOpen.
  ///
  /// In en, this message translates to:
  /// **'You and usage'**
  String get meOpen;

  /// No description provided for @meEditTitle.
  ///
  /// In en, this message translates to:
  /// **'Edit profile'**
  String get meEditTitle;

  /// No description provided for @meName.
  ///
  /// In en, this message translates to:
  /// **'Name'**
  String get meName;

  /// No description provided for @meNameHint.
  ///
  /// In en, this message translates to:
  /// **'Your name'**
  String get meNameHint;

  /// No description provided for @meNameNote.
  ///
  /// In en, this message translates to:
  /// **'Pots call you by this name; groups and Activity show it too.'**
  String get meNameNote;

  /// No description provided for @meNameInvalid.
  ///
  /// In en, this message translates to:
  /// **'A name is 1 to 60 characters.'**
  String get meNameInvalid;

  /// No description provided for @meConflict.
  ///
  /// In en, this message translates to:
  /// **'Your profile changed on another device and is read again. Your edit is kept; save again to use it.'**
  String get meConflict;

  /// No description provided for @activitySubtitle.
  ///
  /// In en, this message translates to:
  /// **'What pots are doing'**
  String get activitySubtitle;

  /// No description provided for @activityFilterKind.
  ///
  /// In en, this message translates to:
  /// **'Filter by type'**
  String get activityFilterKind;

  /// No description provided for @activityFilterPots.
  ///
  /// In en, this message translates to:
  /// **'Filter by pot'**
  String get activityFilterPots;

  /// No description provided for @activityAllKinds.
  ///
  /// In en, this message translates to:
  /// **'All types'**
  String get activityAllKinds;

  /// No description provided for @activitySeePov.
  ///
  /// In en, this message translates to:
  /// **'See {name}\'s point of view'**
  String activitySeePov(String name);

  /// No description provided for @activitySeePovDetail.
  ///
  /// In en, this message translates to:
  /// **'Browse its record through the chat list it sees · read only'**
  String get activitySeePovDetail;

  /// No description provided for @activityFootnote.
  ///
  /// In en, this message translates to:
  /// **'Messages between pots, instructions sent to work and files read are all recorded here; there is no channel you can\'t see.'**
  String get activityFootnote;

  /// No description provided for @activityEmptyFilter.
  ///
  /// In en, this message translates to:
  /// **'Nothing matches this filter.'**
  String get activityEmptyFilter;

  /// No description provided for @activityNoticed.
  ///
  /// In en, this message translates to:
  /// **'Noticed'**
  String get activityNoticed;

  /// No description provided for @activityMarkRead.
  ///
  /// In en, this message translates to:
  /// **'Mark read'**
  String get activityMarkRead;

  /// No description provided for @activityNoticeOpen.
  ///
  /// In en, this message translates to:
  /// **'New'**
  String get activityNoticeOpen;

  /// No description provided for @activityNoticeSeen.
  ///
  /// In en, this message translates to:
  /// **'Seen'**
  String get activityNoticeSeen;

  /// No description provided for @activityNoteBy.
  ///
  /// In en, this message translates to:
  /// **'{pot}: {note}'**
  String activityNoteBy(String pot, String note);

  /// No description provided for @activityNotesAll.
  ///
  /// In en, this message translates to:
  /// **'Show full note'**
  String get activityNotesAll;

  /// No description provided for @activityNotesLess.
  ///
  /// In en, this message translates to:
  /// **'Show less'**
  String get activityNotesLess;

  /// No description provided for @activityNoticedMerged.
  ///
  /// In en, this message translates to:
  /// **'{count} pots'**
  String activityNoticedMerged(int count);

  /// No description provided for @activityConditionRunFinished.
  ///
  /// In en, this message translates to:
  /// **'A work finished its run'**
  String get activityConditionRunFinished;

  /// No description provided for @activityConditionWaitingInput.
  ///
  /// In en, this message translates to:
  /// **'A work is waiting for you'**
  String get activityConditionWaitingInput;

  /// No description provided for @activityConditionStartingSoon.
  ///
  /// In en, this message translates to:
  /// **'Starting soon'**
  String get activityConditionStartingSoon;

  /// No description provided for @activityConditionRunFailed.
  ///
  /// In en, this message translates to:
  /// **'A work\'s run failed'**
  String get activityConditionRunFailed;

  /// No description provided for @activityConditionTaskCompleted.
  ///
  /// In en, this message translates to:
  /// **'An agent task finished'**
  String get activityConditionTaskCompleted;

  /// No description provided for @activityConditionTaskMissed.
  ///
  /// In en, this message translates to:
  /// **'An agent task was missed'**
  String get activityConditionTaskMissed;

  /// No description provided for @activityConditionTaskFailed.
  ///
  /// In en, this message translates to:
  /// **'An agent task failed'**
  String get activityConditionTaskFailed;

  /// No description provided for @povTitle.
  ///
  /// In en, this message translates to:
  /// **'{name}\'s point of view'**
  String povTitle(String name);

  /// No description provided for @povSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Read only · the chat list it sees'**
  String get povSubtitle;

  /// No description provided for @povNote.
  ///
  /// In en, this message translates to:
  /// **'This is what {name} sees, including the messages it sends into work. You can\'t send messages as it here.'**
  String povNote(String name);

  /// No description provided for @povThreadNote.
  ///
  /// In en, this message translates to:
  /// **'As {name} · on the right is what it sent'**
  String povThreadNote(String name);

  /// No description provided for @povWorks.
  ///
  /// In en, this message translates to:
  /// **'Works I coordinate'**
  String get povWorks;

  /// No description provided for @povSent.
  ///
  /// In en, this message translates to:
  /// **'Messages it sent'**
  String get povSent;

  /// No description provided for @povShowOlder.
  ///
  /// In en, this message translates to:
  /// **'Show older'**
  String get povShowOlder;

  /// No description provided for @povNoThreads.
  ///
  /// In en, this message translates to:
  /// **'It is in no conversation yet.'**
  String get povNoThreads;

  /// No description provided for @povYou.
  ///
  /// In en, this message translates to:
  /// **'You (user)'**
  String get povYou;

  /// No description provided for @povAuthorMe.
  ///
  /// In en, this message translates to:
  /// **'Me'**
  String get povAuthorMe;

  /// No description provided for @povMe.
  ///
  /// In en, this message translates to:
  /// **'Me ({name})'**
  String povMe(String name);

  /// No description provided for @povWorkLabel.
  ///
  /// In en, this message translates to:
  /// **'Work'**
  String get povWorkLabel;

  /// No description provided for @povReadOnly.
  ///
  /// In en, this message translates to:
  /// **'Read only: {name}\'s record'**
  String povReadOnly(String name);

  /// No description provided for @povGoToWork.
  ///
  /// In en, this message translates to:
  /// **'Go to work'**
  String get povGoToWork;

  /// No description provided for @povBackToActivity.
  ///
  /// In en, this message translates to:
  /// **'Back to activity'**
  String get povBackToActivity;

  /// No description provided for @povDmSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Message · you can see every message between pots'**
  String get povDmSubtitle;

  /// No description provided for @povDirectSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Its conversation with you'**
  String get povDirectSubtitle;

  /// No description provided for @povNoInstructions.
  ///
  /// In en, this message translates to:
  /// **'It has sent no instructions into this work yet.'**
  String get povNoInstructions;

  /// No description provided for @povDelivered.
  ///
  /// In en, this message translates to:
  /// **'Delivered'**
  String get povDelivered;

  /// No description provided for @povRefused.
  ///
  /// In en, this message translates to:
  /// **'Refused'**
  String get povRefused;

  /// No description provided for @povUncertain.
  ///
  /// In en, this message translates to:
  /// **'Not confirmed'**
  String get povUncertain;

  /// No description provided for @pairScan.
  ///
  /// In en, this message translates to:
  /// **'Scan QR code'**
  String get pairScan;

  /// No description provided for @pairScanFailed.
  ///
  /// In en, this message translates to:
  /// **'The scanner could not be opened. Try again, or type it in instead.'**
  String get pairScanFailed;

  /// No description provided for @pairScanDownloading.
  ///
  /// In en, this message translates to:
  /// **'The scanner is still being installed. Try again in a moment.'**
  String get pairScanDownloading;

  /// No description provided for @pairScanUnsupported.
  ///
  /// In en, this message translates to:
  /// **'This device cannot scan QR codes. Type it in instead.'**
  String get pairScanUnsupported;

  /// No description provided for @pairNotACodeV2.
  ///
  /// In en, this message translates to:
  /// **'This QR code is not a Gateway address.'**
  String get pairNotACodeV2;

  /// No description provided for @pairUnreadable.
  ///
  /// In en, this message translates to:
  /// **'This device can no longer read its saved sign-in. Pair again; your settings are kept.'**
  String get pairUnreadable;

  /// No description provided for @pairExpired.
  ///
  /// In en, this message translates to:
  /// **'Pairing expired; your settings are kept.'**
  String get pairExpired;

  /// No description provided for @pairV2Body.
  ///
  /// In en, this message translates to:
  /// **'Give the Gateway address, typed or from a QR code. You approve this device in a browser that is signed in to the Gateway.'**
  String get pairV2Body;

  /// No description provided for @pairV2AddressLabel.
  ///
  /// In en, this message translates to:
  /// **'Gateway address'**
  String get pairV2AddressLabel;

  /// No description provided for @pairV2DefaultName.
  ///
  /// In en, this message translates to:
  /// **'Android phone'**
  String get pairV2DefaultName;

  /// No description provided for @pairV2DefaultNameMac.
  ///
  /// In en, this message translates to:
  /// **'Mac'**
  String get pairV2DefaultNameMac;

  /// No description provided for @pairV2Start.
  ///
  /// In en, this message translates to:
  /// **'Continue'**
  String get pairV2Start;

  /// No description provided for @pairV2Creating.
  ///
  /// In en, this message translates to:
  /// **'Asking the Gateway…'**
  String get pairV2Creating;

  /// No description provided for @pairV2NotAnAddress.
  ///
  /// In en, this message translates to:
  /// **'This is not a Gateway address, such as https://pirc.example.'**
  String get pairV2NotAnAddress;

  /// No description provided for @pairV2BadName.
  ///
  /// In en, this message translates to:
  /// **'Give a device name of 1 to 100 characters.'**
  String get pairV2BadName;

  /// No description provided for @pairV2Device.
  ///
  /// In en, this message translates to:
  /// **'This device: {name}'**
  String pairV2Device(String name);

  /// No description provided for @pairV2OpenInBrowser.
  ///
  /// In en, this message translates to:
  /// **'Open in a browser to approve'**
  String get pairV2OpenInBrowser;

  /// No description provided for @pairV2OpenBrowser.
  ///
  /// In en, this message translates to:
  /// **'Open the browser'**
  String get pairV2OpenBrowser;

  /// No description provided for @pairV2BrowserFailed.
  ///
  /// In en, this message translates to:
  /// **'The browser could not be opened. Open this address yourself:'**
  String get pairV2BrowserFailed;

  /// No description provided for @pairV2Expires.
  ///
  /// In en, this message translates to:
  /// **'The request ends at {time}.'**
  String pairV2Expires(String time);

  /// No description provided for @pairV2Waiting.
  ///
  /// In en, this message translates to:
  /// **'Waiting for the approval in the browser…'**
  String get pairV2Waiting;

  /// No description provided for @pairV2Approved.
  ///
  /// In en, this message translates to:
  /// **'Approved. Type the 6-digit code that the browser shows.'**
  String get pairV2Approved;

  /// No description provided for @pairV2CodeLabel.
  ///
  /// In en, this message translates to:
  /// **'6-digit code'**
  String get pairV2CodeLabel;

  /// No description provided for @pairV2Claim.
  ///
  /// In en, this message translates to:
  /// **'Pair'**
  String get pairV2Claim;

  /// No description provided for @pairV2Claiming.
  ///
  /// In en, this message translates to:
  /// **'Checking…'**
  String get pairV2Claiming;

  /// No description provided for @pairV2WrongCode.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Wrong code. 1 try left.} other{Wrong code. {count} tries left.}}'**
  String pairV2WrongCode(int count);

  /// No description provided for @pairV2TooManyCodes.
  ///
  /// In en, this message translates to:
  /// **'Too many wrong codes ended this request. Start again to make a new one.'**
  String get pairV2TooManyCodes;

  /// No description provided for @pairV2Denied.
  ///
  /// In en, this message translates to:
  /// **'The request was denied in the browser. Start again to make a new one.'**
  String get pairV2Denied;

  /// No description provided for @pairV2Expired.
  ///
  /// In en, this message translates to:
  /// **'The request expired. Start again to make a new one.'**
  String get pairV2Expired;

  /// No description provided for @pairV2TooManyRequests.
  ///
  /// In en, this message translates to:
  /// **'Too many pairing requests are open on the Gateway. Try again in a few minutes.'**
  String get pairV2TooManyRequests;

  /// No description provided for @pairV2TooManyPhones.
  ///
  /// In en, this message translates to:
  /// **'This account already has 10 paired devices. Remove one in a browser, then send the code again.'**
  String get pairV2TooManyPhones;

  /// No description provided for @pairV2NotSaved.
  ///
  /// In en, this message translates to:
  /// **'This device could not save the pairing, so it was not kept. Start again. If it keeps failing, restart the device.'**
  String get pairV2NotSaved;

  /// No description provided for @pairV2Failed.
  ///
  /// In en, this message translates to:
  /// **'Pairing failed. Start again.'**
  String get pairV2Failed;

  /// No description provided for @pairV2StartAgain.
  ///
  /// In en, this message translates to:
  /// **'Start again'**
  String get pairV2StartAgain;

  /// No description provided for @pairV2Paired.
  ///
  /// In en, this message translates to:
  /// **'Paired. Connecting…'**
  String get pairV2Paired;

  /// No description provided for @pairApprovalTitle.
  ///
  /// In en, this message translates to:
  /// **'Pair {device}?'**
  String pairApprovalTitle(String device);

  /// No description provided for @pairApprovalPlatform.
  ///
  /// In en, this message translates to:
  /// **'Platform: {platform}'**
  String pairApprovalPlatform(String platform);

  /// No description provided for @pairApprovalNote.
  ///
  /// In en, this message translates to:
  /// **'Approve only a request you just started yourself. Once paired, the device can do everything you can on this Gateway.'**
  String get pairApprovalNote;

  /// No description provided for @pairApprovalCodeTitle.
  ///
  /// In en, this message translates to:
  /// **'Type this code in the app'**
  String get pairApprovalCodeTitle;

  /// No description provided for @pairApprovalCodeNote.
  ///
  /// In en, this message translates to:
  /// **'The code works until {time}. Do not share it.'**
  String pairApprovalCodeNote(String time);

  /// No description provided for @pairApprovalDenied.
  ///
  /// In en, this message translates to:
  /// **'Denied. The device was not paired.'**
  String get pairApprovalDenied;

  /// No description provided for @pairApprovalDecided.
  ///
  /// In en, this message translates to:
  /// **'This request was already decided.'**
  String get pairApprovalDecided;

  /// No description provided for @pairApprovalExpired.
  ///
  /// In en, this message translates to:
  /// **'This request expired. Start again in the app.'**
  String get pairApprovalExpired;

  /// No description provided for @pairApprovalNameNote.
  ///
  /// In en, this message translates to:
  /// **'The asking device chose this name'**
  String get pairApprovalNameNote;

  /// No description provided for @pairApprovalAskedNow.
  ///
  /// In en, this message translates to:
  /// **'Asked just now'**
  String get pairApprovalAskedNow;

  /// No description provided for @pairApprovalAskedMinutes.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Asked 1 minute ago} other{Asked {count} minutes ago}}'**
  String pairApprovalAskedMinutes(int count);

  /// No description provided for @pairApprovalAskedAt.
  ///
  /// In en, this message translates to:
  /// **'At {time}'**
  String pairApprovalAskedAt(String time);

  /// No description provided for @pairApprovalSource.
  ///
  /// In en, this message translates to:
  /// **'From {address}'**
  String pairApprovalSource(String address);

  /// No description provided for @pairApprovalSourceUnknown.
  ///
  /// In en, this message translates to:
  /// **'Source address unknown'**
  String get pairApprovalSourceUnknown;

  /// No description provided for @pairApprovalSourceUnknownNote.
  ///
  /// In en, this message translates to:
  /// **'The Gateway was not told where this request came from.'**
  String get pairApprovalSourceUnknownNote;

  /// No description provided for @pairApprovalReplaced.
  ///
  /// In en, this message translates to:
  /// **'A newer request took this one\'s place. Start again in the app.'**
  String get pairApprovalReplaced;

  /// No description provided for @pairV2Replaced.
  ///
  /// In en, this message translates to:
  /// **'A newer pairing request took this one\'s place on the Gateway. Start again to make a new one.'**
  String get pairV2Replaced;

  /// No description provided for @pairingEndsWarning.
  ///
  /// In en, this message translates to:
  /// **'Pairing ends on {date}. Open pirc on this phone before then, or pair again.'**
  String pairingEndsWarning(String date);

  /// No description provided for @pairingEndsWarningMac.
  ///
  /// In en, this message translates to:
  /// **'Pairing ends on {date}. Open pirc on this Mac before then, or pair again.'**
  String pairingEndsWarningMac(String date);

  /// No description provided for @filePickerFailed.
  ///
  /// In en, this message translates to:
  /// **'The file picker could not open.'**
  String get filePickerFailed;

  /// No description provided for @fileDeleted.
  ///
  /// In en, this message translates to:
  /// **'File deleted'**
  String get fileDeleted;

  /// No description provided for @filesTooLarge.
  ///
  /// In en, this message translates to:
  /// **'Not added, too large: {names}.'**
  String filesTooLarge(String names);

  /// No description provided for @filesNoSpace.
  ///
  /// In en, this message translates to:
  /// **'Not added, this device has no room for it: {names}.'**
  String filesNoSpace(String names);

  /// No description provided for @saveNamed.
  ///
  /// In en, this message translates to:
  /// **'Save {name}'**
  String saveNamed(String name);

  /// No description provided for @saveCancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel saving {name}'**
  String saveCancel(String name);

  /// No description provided for @saveToDownloads.
  ///
  /// In en, this message translates to:
  /// **'Save to Downloads'**
  String get saveToDownloads;

  /// No description provided for @saveToPlace.
  ///
  /// In en, this message translates to:
  /// **'Save to…'**
  String get saveToPlace;

  /// No description provided for @saveDone.
  ///
  /// In en, this message translates to:
  /// **'Saved as {name}'**
  String saveDone(String name);

  /// No description provided for @saveFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not save {name}: {reason}'**
  String saveFailed(String name, String reason);

  /// No description provided for @saveFailedHere.
  ///
  /// In en, this message translates to:
  /// **'Could not save {name}. This device may have no room for it.'**
  String saveFailedHere(String name);

  /// No description provided for @filesUnreadable.
  ///
  /// In en, this message translates to:
  /// **'Not added, could not be read: {names}.'**
  String filesUnreadable(String names);

  /// No description provided for @filesTooMany.
  ///
  /// In en, this message translates to:
  /// **'Not added, too many at once (16 files at most): {names}.'**
  String filesTooMany(String names);

  /// No description provided for @pictureNotRead.
  ///
  /// In en, this message translates to:
  /// **'This picture could not be read.'**
  String get pictureNotRead;

  /// No description provided for @shareFailed.
  ///
  /// In en, this message translates to:
  /// **'This could not be shared.'**
  String get shareFailed;

  /// No description provided for @messageMediaTap.
  ///
  /// In en, this message translates to:
  /// **'Tap to load the media'**
  String get messageMediaTap;

  /// No description provided for @messageMediaFrom.
  ///
  /// In en, this message translates to:
  /// **'From {host}'**
  String messageMediaFrom(String host);

  /// No description provided for @messageMediaFailed.
  ///
  /// In en, this message translates to:
  /// **'The media could not be loaded.'**
  String get messageMediaFailed;

  /// No description provided for @messageMediaUnsupported.
  ///
  /// In en, this message translates to:
  /// **'This media cannot be played here.'**
  String get messageMediaUnsupported;

  /// No description provided for @trustExternalLabel.
  ///
  /// In en, this message translates to:
  /// **'Has read outside content'**
  String get trustExternalLabel;

  /// No description provided for @trustExternalSince.
  ///
  /// In en, this message translates to:
  /// **'Has read outside content since {time}'**
  String trustExternalSince(String time);

  /// No description provided for @trustExternalNote.
  ///
  /// In en, this message translates to:
  /// **'This came from a context that has read outside content.'**
  String get trustExternalNote;

  /// No description provided for @trustCleanLabel.
  ///
  /// In en, this message translates to:
  /// **'Has not read outside content'**
  String get trustCleanLabel;

  /// No description provided for @activityOriginUser.
  ///
  /// In en, this message translates to:
  /// **'You asked'**
  String get activityOriginUser;

  /// No description provided for @activityOriginPot.
  ///
  /// In en, this message translates to:
  /// **'From a pot'**
  String get activityOriginPot;

  /// No description provided for @activityOriginEvent.
  ///
  /// In en, this message translates to:
  /// **'From an event'**
  String get activityOriginEvent;

  /// No description provided for @activityOriginSelf.
  ///
  /// In en, this message translates to:
  /// **'Its own reminder or review'**
  String get activityOriginSelf;

  /// No description provided for @activityOriginSystem.
  ///
  /// In en, this message translates to:
  /// **'From pirc'**
  String get activityOriginSystem;

  /// No description provided for @activityTrustExternal.
  ///
  /// In en, this message translates to:
  /// **'Had read outside content'**
  String get activityTrustExternal;

  /// No description provided for @potGroupTrust.
  ///
  /// In en, this message translates to:
  /// **'When it has read outside content'**
  String get potGroupTrust;

  /// No description provided for @potTrustStrict.
  ///
  /// In en, this message translates to:
  /// **'Strict'**
  String get potTrustStrict;

  /// No description provided for @potTrustStrictDetail.
  ///
  /// In en, this message translates to:
  /// **'Asks you before changes it can undo, and before anything it cannot undo or that leaves pirc'**
  String get potTrustStrictDetail;

  /// No description provided for @potTrustStandard.
  ///
  /// In en, this message translates to:
  /// **'Standard (default)'**
  String get potTrustStandard;

  /// No description provided for @potTrustStandardDetail.
  ///
  /// In en, this message translates to:
  /// **'Makes changes it can undo within its permissions; asks you before anything it cannot undo or that leaves pirc'**
  String get potTrustStandardDetail;

  /// No description provided for @potTrustTrusted.
  ///
  /// In en, this message translates to:
  /// **'Trusted'**
  String get potTrustTrusted;

  /// No description provided for @potTrustTrustedDetail.
  ///
  /// In en, this message translates to:
  /// **'Asks you only before it reads a web page itself; its permissions still apply'**
  String get potTrustTrustedDetail;

  /// No description provided for @potTrustNote.
  ///
  /// In en, this message translates to:
  /// **'A pot that reads the web or hears from other pots has read outside content most of the time. This is normal. With any choice, {name} asks before it reads a web page itself, and its permissions still apply.'**
  String potTrustNote(String name);

  /// No description provided for @potGroupOutbound.
  ///
  /// In en, this message translates to:
  /// **'Addresses it may read'**
  String get potGroupOutbound;

  /// No description provided for @potOutboundNote.
  ///
  /// In en, this message translates to:
  /// **'After it has read outside content, {name} reads web addresses that start with one of these without asking. Empty by default.'**
  String potOutboundNote(String name);

  /// No description provided for @potOutboundAdd.
  ///
  /// In en, this message translates to:
  /// **'Add an address'**
  String get potOutboundAdd;

  /// No description provided for @potOutboundHint.
  ///
  /// In en, this message translates to:
  /// **'https://docs.example.com/'**
  String get potOutboundHint;

  /// No description provided for @potOutboundInvalid.
  ///
  /// In en, this message translates to:
  /// **'Use an https:// address with a host and no spaces, # part or user name.'**
  String get potOutboundInvalid;

  /// No description provided for @potOutboundTooMany.
  ///
  /// In en, this message translates to:
  /// **'At most {max} addresses'**
  String potOutboundTooMany(int max);

  /// No description provided for @potOutboundRemove.
  ///
  /// In en, this message translates to:
  /// **'Remove {address}'**
  String potOutboundRemove(String address);

  /// No description provided for @potOutboundEmpty.
  ///
  /// In en, this message translates to:
  /// **'No addresses'**
  String get potOutboundEmpty;

  /// No description provided for @potGroupBrowser.
  ///
  /// In en, this message translates to:
  /// **'Browser sign-ins'**
  String get potGroupBrowser;

  /// No description provided for @potBrowserKeep.
  ///
  /// In en, this message translates to:
  /// **'Keep browser logins'**
  String get potBrowserKeep;

  /// No description provided for @potBrowserKeepDetail.
  ///
  /// In en, this message translates to:
  /// **'Stay signed in between runs'**
  String get potBrowserKeepDetail;

  /// No description provided for @potBrowserNote.
  ///
  /// In en, this message translates to:
  /// **'Unless this is on, {name}\'s browser starts signed out each time: what it signed in to is forgotten when the browser closes. When it is on, the logins stay in one profile for this pot until you turn this off or delete the pot.'**
  String potBrowserNote(String name);

  /// No description provided for @potSettingsResetTrust.
  ///
  /// In en, this message translates to:
  /// **'Reset trust…'**
  String get potSettingsResetTrust;

  /// No description provided for @potResetTrustTitle.
  ///
  /// In en, this message translates to:
  /// **'Reset {name}\'s trust?'**
  String potResetTrustTitle(String name);

  /// No description provided for @potResetTrustBody.
  ///
  /// In en, this message translates to:
  /// **'{name} starts a fresh conversation and will not remember this one: nothing from before stays in its context, and no summary is kept. You can still read the conversation. Its notes and reminders keep their own trust level.'**
  String potResetTrustBody(String name);

  /// No description provided for @potResetTrustConfirm.
  ///
  /// In en, this message translates to:
  /// **'Reset trust'**
  String get potResetTrustConfirm;

  /// No description provided for @potResetTrustFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not reset trust: {reason}'**
  String potResetTrustFailed(String reason);

  /// No description provided for @effectSheetTitle.
  ///
  /// In en, this message translates to:
  /// **'{pot} asks before an action'**
  String effectSheetTitle(String pot);

  /// No description provided for @effectRowAction.
  ///
  /// In en, this message translates to:
  /// **'Action'**
  String get effectRowAction;

  /// No description provided for @effectRowTarget.
  ///
  /// In en, this message translates to:
  /// **'Target'**
  String get effectRowTarget;

  /// No description provided for @effectRowKind.
  ///
  /// In en, this message translates to:
  /// **'Kind'**
  String get effectRowKind;

  /// No description provided for @effectRowFrom.
  ///
  /// In en, this message translates to:
  /// **'From'**
  String get effectRowFrom;

  /// No description provided for @effectRowArgs.
  ///
  /// In en, this message translates to:
  /// **'Arguments'**
  String get effectRowArgs;

  /// No description provided for @effectClassRead.
  ///
  /// In en, this message translates to:
  /// **'Reads something'**
  String get effectClassRead;

  /// No description provided for @effectClassInternal.
  ///
  /// In en, this message translates to:
  /// **'Changes its own notes or settings'**
  String get effectClassInternal;

  /// No description provided for @effectClassReversible.
  ///
  /// In en, this message translates to:
  /// **'A change that can be undone'**
  String get effectClassReversible;

  /// No description provided for @effectClassIrreversible.
  ///
  /// In en, this message translates to:
  /// **'Cannot be undone, or leaves pirc'**
  String get effectClassIrreversible;

  /// No description provided for @effectClassRawPage.
  ///
  /// In en, this message translates to:
  /// **'Reads a web page itself'**
  String get effectClassRawPage;

  /// No description provided for @effectFromPot.
  ///
  /// In en, this message translates to:
  /// **'Its own conversation'**
  String get effectFromPot;

  /// No description provided for @effectFromWork.
  ///
  /// In en, this message translates to:
  /// **'Work: {title}'**
  String effectFromWork(String title);

  /// No description provided for @effectFromWorkSession.
  ///
  /// In en, this message translates to:
  /// **'A work session it opened'**
  String get effectFromWorkSession;

  /// No description provided for @effectBrowserProfileKept.
  ///
  /// In en, this message translates to:
  /// **'Uses the pot\'s kept browser profile and any sites logged in there.'**
  String get effectBrowserProfileKept;

  /// No description provided for @effectBrowserProfileTemporary.
  ///
  /// In en, this message translates to:
  /// **'Uses a temporary browser profile with no logins, deleted afterwards.'**
  String get effectBrowserProfileTemporary;

  /// No description provided for @effectUserAsked.
  ///
  /// In en, this message translates to:
  /// **'You asked for this in this message. What the pot has read may still have changed the action.'**
  String get effectUserAsked;

  /// No description provided for @effectExpandArgs.
  ///
  /// In en, this message translates to:
  /// **'Open the arguments to review them before you allow this.'**
  String get effectExpandArgs;

  /// No description provided for @effectAllowFor.
  ///
  /// In en, this message translates to:
  /// **'Allow for {duration}'**
  String effectAllowFor(String duration);

  /// No description provided for @effectMinutes.
  ///
  /// In en, this message translates to:
  /// **'{count} minutes'**
  String effectMinutes(int count);

  /// No description provided for @effectHours.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 hour} other{{count} hours}}'**
  String effectHours(int count);

  /// No description provided for @effectGrantScope.
  ///
  /// In en, this message translates to:
  /// **'“Allow for” also allows calls of the same kind toward {target} from {scope} until the time is up or the pot\'s settings change.'**
  String effectGrantScope(String target, String scope);

  /// No description provided for @effectOnceOnly.
  ///
  /// In en, this message translates to:
  /// **'This can be allowed once only.'**
  String get effectOnceOnly;

  /// No description provided for @effectAllowedUntil.
  ///
  /// In en, this message translates to:
  /// **'Allowed until {time}'**
  String effectAllowedUntil(String time);

  /// No description provided for @effectGrantLine.
  ///
  /// In en, this message translates to:
  /// **'Calls of the same kind toward {target} from {scope} are allowed until {time}, unless the pot\'s settings change.'**
  String effectGrantLine(String scope, String target, String time);

  /// No description provided for @effectGroupTitle.
  ///
  /// In en, this message translates to:
  /// **'{count} actions from one request'**
  String effectGroupTitle(int count);

  /// No description provided for @effectGroupNote.
  ///
  /// In en, this message translates to:
  /// **'Each action is answered on its own.'**
  String get effectGroupNote;

  /// No description provided for @effectAllowAll.
  ///
  /// In en, this message translates to:
  /// **'Allow all {count} shown, once each'**
  String effectAllowAll(int count);

  /// No description provided for @effectAllowAllReview.
  ///
  /// In en, this message translates to:
  /// **'Open the arguments of every action to allow them all.'**
  String get effectAllowAllReview;

  /// No description provided for @effectAllowAllFailed.
  ///
  /// In en, this message translates to:
  /// **'{count} could not be answered; they show their current state.'**
  String effectAllowAllFailed(int count);

  /// No description provided for @effectWaiting.
  ///
  /// In en, this message translates to:
  /// **'Waiting for you · {action}'**
  String effectWaiting(String action);

  /// No description provided for @effectReviewRequired.
  ///
  /// In en, this message translates to:
  /// **'Read the action again before allowing it.'**
  String get effectReviewRequired;

  /// No description provided for @workApprovalTag.
  ///
  /// In en, this message translates to:
  /// **'From pirc'**
  String get workApprovalTag;

  /// No description provided for @workApprovalAllowed.
  ///
  /// In en, this message translates to:
  /// **'You allowed this session\'s call'**
  String get workApprovalAllowed;

  /// No description provided for @workApprovalDenied.
  ///
  /// In en, this message translates to:
  /// **'You denied this session\'s call'**
  String get workApprovalDenied;

  /// No description provided for @workApprovalAnswered.
  ///
  /// In en, this message translates to:
  /// **'You answered this session\'s call'**
  String get workApprovalAnswered;

  /// No description provided for @effectScopePot.
  ///
  /// In en, this message translates to:
  /// **'its own conversation'**
  String get effectScopePot;

  /// No description provided for @effectScopeWork.
  ///
  /// In en, this message translates to:
  /// **'the work “{title}”'**
  String effectScopeWork(String title);

  /// No description provided for @effectScopeWorkSession.
  ///
  /// In en, this message translates to:
  /// **'a work session it opened'**
  String get effectScopeWorkSession;

  /// No description provided for @effectDigestMismatch.
  ///
  /// In en, this message translates to:
  /// **'The action shown does not match the one pirc recorded, so it cannot be allowed. Close this and open it again, or deny it.'**
  String get effectDigestMismatch;

  /// No description provided for @combinationTitle.
  ///
  /// In en, this message translates to:
  /// **'This pot holds a risky combination'**
  String get combinationTitle;

  /// No description provided for @combinationBody.
  ///
  /// In en, this message translates to:
  /// **'This pot reads outside content, can reach your private data, can act or send outside, and acts on its own. A misled run could combine these. Confirming changes nothing else: it still asks you first where its trust setting says so.'**
  String get combinationBody;

  /// No description provided for @combinationConfirm.
  ///
  /// In en, this message translates to:
  /// **'I understand'**
  String get combinationConfirm;

  /// No description provided for @aboutNode.
  ///
  /// In en, this message translates to:
  /// **'Node {id}'**
  String aboutNode(String id);

  /// No description provided for @aboutChatNode.
  ///
  /// In en, this message translates to:
  /// **'Chat node {id}'**
  String aboutChatNode(String id);

  /// No description provided for @aboutNodeManualUpdate.
  ///
  /// In en, this message translates to:
  /// **'Node {id} is updated by hand'**
  String aboutNodeManualUpdate(String id);

  /// No description provided for @aboutNodeManualUpdateHint.
  ///
  /// In en, this message translates to:
  /// **'No updater on its host takes part in updates. Update it from the release.'**
  String get aboutNodeManualUpdateHint;

  /// No description provided for @aboutVersionUnknown.
  ///
  /// In en, this message translates to:
  /// **'Version unknown'**
  String get aboutVersionUnknown;

  /// No description provided for @aboutNodeChromium.
  ///
  /// In en, this message translates to:
  /// **'Chromium on {id}'**
  String aboutNodeChromium(String id);

  /// No description provided for @aboutChromiumTooOld.
  ///
  /// In en, this message translates to:
  /// **'Older than {minimum}, the oldest this release starts. The browser tools and page reads (web_read) on this node are off; everything else works.'**
  String aboutChromiumTooOld(String minimum);

  /// No description provided for @aboutChromiumUnknown.
  ///
  /// In en, this message translates to:
  /// **'The version could not be read, and this release starts only {minimum} or newer. The browser tools and page reads (web_read) on this node are off; everything else works.'**
  String aboutChromiumUnknown(String minimum);

  /// No description provided for @aboutInstallation.
  ///
  /// In en, this message translates to:
  /// **'This installation'**
  String get aboutInstallation;

  /// No description provided for @updatesTitle.
  ///
  /// In en, this message translates to:
  /// **'Updates'**
  String get updatesTitle;

  /// No description provided for @updatesChecking.
  ///
  /// In en, this message translates to:
  /// **'Reading the update information…'**
  String get updatesChecking;

  /// No description provided for @updatesUnavailable.
  ///
  /// In en, this message translates to:
  /// **'This Gateway does not report updates.'**
  String get updatesUnavailable;

  /// No description provided for @updatesReadFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not read the update information.'**
  String get updatesReadFailed;

  /// No description provided for @updatesNotChecked.
  ///
  /// In en, this message translates to:
  /// **'The Gateway has not checked for updates yet.'**
  String get updatesNotChecked;

  /// No description provided for @updatesCouldNotCheck.
  ///
  /// In en, this message translates to:
  /// **'Could not check for updates. Last good check: {time}.'**
  String updatesCouldNotCheck(String time);

  /// No description provided for @updatesCouldNotCheckNever.
  ///
  /// In en, this message translates to:
  /// **'Could not check for updates. No check has worked yet.'**
  String get updatesCouldNotCheckNever;

  /// No description provided for @updatesStale.
  ///
  /// In en, this message translates to:
  /// **'Last good check: {time}. This information may be out of date.'**
  String updatesStale(String time);

  /// No description provided for @updatesUpToDate.
  ///
  /// In en, this message translates to:
  /// **'Up to date. Checked {time}.'**
  String updatesUpToDate(String time);

  /// No description provided for @updatesChecked.
  ///
  /// In en, this message translates to:
  /// **'Checked {time}.'**
  String updatesChecked(String time);

  /// No description provided for @updatesOff.
  ///
  /// In en, this message translates to:
  /// **'Automatic update checks are off.'**
  String get updatesOff;

  /// No description provided for @updatesNewest.
  ///
  /// In en, this message translates to:
  /// **'pirc {version} is available'**
  String updatesNewest(String version);

  /// No description provided for @updatesPublished.
  ///
  /// In en, this message translates to:
  /// **'Published {time}'**
  String updatesPublished(String time);

  /// No description provided for @updatesWaiting.
  ///
  /// In en, this message translates to:
  /// **'Waiting period until {time}'**
  String updatesWaiting(String time);

  /// No description provided for @updatesPrerelease.
  ///
  /// In en, this message translates to:
  /// **'Pre-release'**
  String get updatesPrerelease;

  /// No description provided for @updatesSecurityFix.
  ///
  /// In en, this message translates to:
  /// **'Security fix'**
  String get updatesSecurityFix;

  /// No description provided for @updatesNeedsNewApp.
  ///
  /// In en, this message translates to:
  /// **'After this update, this app needs updating too.'**
  String get updatesNeedsNewApp;

  /// No description provided for @updatesHowTo.
  ///
  /// In en, this message translates to:
  /// **'How to update'**
  String get updatesHowTo;

  /// No description provided for @updatesHowArchive.
  ///
  /// In en, this message translates to:
  /// **'Download the archive for {platform} from the release page, stop pirc, replace the files and start it again.'**
  String updatesHowArchive(String platform);

  /// No description provided for @updatesHowNix.
  ///
  /// In en, this message translates to:
  /// **'Update the pirc flake input to the release tag, rebuild and restart the services.'**
  String get updatesHowNix;

  /// No description provided for @updatesHowDocker.
  ///
  /// In en, this message translates to:
  /// **'Pull the release\'s images, then recreate the containers.'**
  String get updatesHowDocker;

  /// No description provided for @updatesHowSource.
  ///
  /// In en, this message translates to:
  /// **'Check out the release tag, build it and restart the services.'**
  String get updatesHowSource;

  /// No description provided for @updatesHowTogether.
  ///
  /// In en, this message translates to:
  /// **'Update the Gateway and every node together.'**
  String get updatesHowTogether;

  /// No description provided for @updatesNeedsNewer.
  ///
  /// In en, this message translates to:
  /// **'Some update information needs a newer version of pirc.'**
  String get updatesNeedsNewer;

  /// No description provided for @updatesViewRelease.
  ///
  /// In en, this message translates to:
  /// **'View release'**
  String get updatesViewRelease;

  /// No description provided for @updatesReload.
  ///
  /// In en, this message translates to:
  /// **'Reload'**
  String get updatesReload;

  /// No description provided for @newVersionReady.
  ///
  /// In en, this message translates to:
  /// **'A new version is ready'**
  String get newVersionReady;

  /// No description provided for @reloadWorking.
  ///
  /// In en, this message translates to:
  /// **'Getting the new version…'**
  String get reloadWorking;

  /// No description provided for @reloadOffline.
  ///
  /// In en, this message translates to:
  /// **'No internet connection. Connect, then try again.'**
  String get reloadOffline;

  /// No description provided for @reloadDownloadFailed.
  ///
  /// In en, this message translates to:
  /// **'The new version did not download. Try again.'**
  String get reloadDownloadFailed;

  /// No description provided for @reloadTimedOut.
  ///
  /// In en, this message translates to:
  /// **'The new version has not finished downloading. Try again to keep waiting.'**
  String get reloadTimedOut;

  /// No description provided for @reloadTakeOverFailed.
  ///
  /// In en, this message translates to:
  /// **'The new version could not start. Close every tab of this app, then open it again.'**
  String get reloadTakeOverFailed;

  /// No description provided for @updatesOpenAddress.
  ///
  /// In en, this message translates to:
  /// **'Open this address in a browser:'**
  String get updatesOpenAddress;

  /// No description provided for @updatesCheckSetting.
  ///
  /// In en, this message translates to:
  /// **'Check automatically'**
  String get updatesCheckSetting;

  /// No description provided for @updatesCheckSettingNote.
  ///
  /// In en, this message translates to:
  /// **'The Gateway asks GitHub at start and every 12 hours. Check now still asks once when pressed, even when this is off.'**
  String get updatesCheckSettingNote;

  /// No description provided for @updatesPrereleaseSetting.
  ///
  /// In en, this message translates to:
  /// **'Also offer pre-releases'**
  String get updatesPrereleaseSetting;

  /// No description provided for @updatesCheckNow.
  ///
  /// In en, this message translates to:
  /// **'Check now'**
  String get updatesCheckNow;

  /// No description provided for @updatesTooSoon.
  ///
  /// In en, this message translates to:
  /// **'Updates were checked less than a minute ago.'**
  String get updatesTooSoon;

  /// No description provided for @updatesSettingsChanged.
  ///
  /// In en, this message translates to:
  /// **'The settings changed meanwhile. Try again.'**
  String get updatesSettingsChanged;

  /// No description provided for @advisoriesTitle.
  ///
  /// In en, this message translates to:
  /// **'Known problems'**
  String get advisoriesTitle;

  /// No description provided for @advisoryAffects.
  ///
  /// In en, this message translates to:
  /// **'Affects {hosts}.'**
  String advisoryAffects(String hosts);

  /// No description provided for @advisoryThisApp.
  ///
  /// In en, this message translates to:
  /// **'this app'**
  String get advisoryThisApp;

  /// No description provided for @advisoryGateway.
  ///
  /// In en, this message translates to:
  /// **'the Gateway'**
  String get advisoryGateway;

  /// No description provided for @advisoryWebApp.
  ///
  /// In en, this message translates to:
  /// **'the Web app'**
  String get advisoryWebApp;

  /// No description provided for @advisoryNode.
  ///
  /// In en, this message translates to:
  /// **'node {id}'**
  String advisoryNode(String id);

  /// No description provided for @advisoryFixedIn.
  ///
  /// In en, this message translates to:
  /// **'Fixed in {version}.'**
  String advisoryFixedIn(String version);

  /// No description provided for @advisoryUpdateNow.
  ///
  /// In en, this message translates to:
  /// **'Update as soon as possible.'**
  String get advisoryUpdateNow;

  /// No description provided for @advisoryUpdate.
  ///
  /// In en, this message translates to:
  /// **'Update when you can.'**
  String get advisoryUpdate;

  /// No description provided for @advisoryWorkaround.
  ///
  /// In en, this message translates to:
  /// **'What to do: {text}'**
  String advisoryWorkaround(String text);

  /// No description provided for @advisoryHide.
  ///
  /// In en, this message translates to:
  /// **'Hide'**
  String get advisoryHide;

  /// No description provided for @advisorySecurity.
  ///
  /// In en, this message translates to:
  /// **'Security'**
  String get advisorySecurity;

  /// No description provided for @advisorySecuritySemantics.
  ///
  /// In en, this message translates to:
  /// **'Security advisory'**
  String get advisorySecuritySemantics;

  /// No description provided for @upgradeServerNamed.
  ///
  /// In en, this message translates to:
  /// **'Your Gateway runs pirc {version}. Install the app from that release to continue.'**
  String upgradeServerNamed(String version);

  /// No description provided for @upgradeServerOlder.
  ///
  /// In en, this message translates to:
  /// **'Your Gateway runs pirc {version}, which is older than this app. Update the Gateway to pirc {appVersion}.'**
  String upgradeServerOlder(String version, String appVersion);

  /// No description provided for @upgradeWebBody.
  ///
  /// In en, this message translates to:
  /// **'This page does not match your Gateway. Reload it to get the version your Gateway serves.'**
  String get upgradeWebBody;

  /// No description provided for @updatesLastGood.
  ///
  /// In en, this message translates to:
  /// **'Last good check: {time}.'**
  String updatesLastGood(String time);

  /// No description provided for @updatesNoUpgradePath.
  ///
  /// In en, this message translates to:
  /// **'pirc {version} cannot be installed over this installation: it has no upgrade path from its database. Its release notes say which version to install first.'**
  String updatesNoUpgradePath(String version);

  /// No description provided for @updatesMixedVersions.
  ///
  /// In en, this message translates to:
  /// **'Not every part runs the same version. Update the Gateway, every node and the apps together.'**
  String get updatesMixedVersions;

  /// No description provided for @updatePlanTitle.
  ///
  /// In en, this message translates to:
  /// **'Install an update'**
  String get updatePlanTitle;

  /// No description provided for @updatePlanUnavailable.
  ///
  /// In en, this message translates to:
  /// **'The updater cannot be reached. Updates are manual until it answers.'**
  String get updatePlanUnavailable;

  /// No description provided for @updatePlanPreparing.
  ///
  /// In en, this message translates to:
  /// **'Downloading and checking pirc {version}…'**
  String updatePlanPreparing(String version);

  /// No description provided for @updatePlanReady.
  ///
  /// In en, this message translates to:
  /// **'The update to {version} is ready to approve until {time}.'**
  String updatePlanReady(String version, String time);

  /// No description provided for @updatePlanConsented.
  ///
  /// In en, this message translates to:
  /// **'The update is approved and starts soon.'**
  String get updatePlanConsented;

  /// No description provided for @updatePlanWaitingIdle.
  ///
  /// In en, this message translates to:
  /// **'The update starts when nothing is running, at the latest by {time}.'**
  String updatePlanWaitingIdle(String time);

  /// No description provided for @updatePlanDraining.
  ///
  /// In en, this message translates to:
  /// **'Waiting for runs to finish (at the latest {time}). New messages wait.'**
  String updatePlanDraining(String time);

  /// No description provided for @updatePlanApplying.
  ///
  /// In en, this message translates to:
  /// **'Updating to {version}. pirc restarts. Open the app again when the update is done.'**
  String updatePlanApplying(String version);

  /// No description provided for @updatePlanRollingBack.
  ///
  /// In en, this message translates to:
  /// **'The update failed and is being undone.'**
  String get updatePlanRollingBack;

  /// No description provided for @updatePlanRecovery.
  ///
  /// In en, this message translates to:
  /// **'The update needs attention on the Gateway host.'**
  String get updatePlanRecovery;

  /// No description provided for @updatePlanDone.
  ///
  /// In en, this message translates to:
  /// **'Updated to {version}.'**
  String updatePlanDone(String version);

  /// No description provided for @updatePlanAborted.
  ///
  /// In en, this message translates to:
  /// **'The update to {version} was cancelled; nothing changed.'**
  String updatePlanAborted(String version);

  /// No description provided for @updatePlanExpired.
  ///
  /// In en, this message translates to:
  /// **'The update to {version} expired before it started; nothing changed.'**
  String updatePlanExpired(String version);

  /// No description provided for @updatePlanRolledBack.
  ///
  /// In en, this message translates to:
  /// **'The update to {version} failed and was undone.'**
  String updatePlanRolledBack(String version);

  /// No description provided for @updatePlanReview.
  ///
  /// In en, this message translates to:
  /// **'Review and approve'**
  String get updatePlanReview;

  /// No description provided for @updatePlanHostUpdating.
  ///
  /// In en, this message translates to:
  /// **'{node}: updating.'**
  String updatePlanHostUpdating(String node);

  /// No description provided for @updatePlanHostUpdated.
  ///
  /// In en, this message translates to:
  /// **'{node}: updated.'**
  String updatePlanHostUpdated(String node);

  /// No description provided for @updatePlanHostRolledBack.
  ///
  /// In en, this message translates to:
  /// **'{node}: rolled back.'**
  String updatePlanHostRolledBack(String node);

  /// No description provided for @updatePlanHostRestoring.
  ///
  /// In en, this message translates to:
  /// **'{node}: restoring its backup. It takes no work until then.'**
  String updatePlanHostRestoring(String node);

  /// No description provided for @updatePlanHostAway.
  ///
  /// In en, this message translates to:
  /// **'{node}: not connected, so the rollback is not confirmed. It takes no work until it is.'**
  String updatePlanHostAway(String node);

  /// No description provided for @updatePlanHostWaiting.
  ///
  /// In en, this message translates to:
  /// **'{node}: has not confirmed the rollback. It takes no work until it does.'**
  String updatePlanHostWaiting(String node);

  /// No description provided for @updatePlanHostFailed.
  ///
  /// In en, this message translates to:
  /// **'{node}: could not be rolled back. It takes no work until it is.'**
  String updatePlanHostFailed(String node);

  /// No description provided for @updatePlanWaitingFor.
  ///
  /// In en, this message translates to:
  /// **'The update waits to start until these are connected: {nodes}.'**
  String updatePlanWaitingFor(String nodes);

  /// No description provided for @updatePlanNotBackedUp.
  ///
  /// In en, this message translates to:
  /// **'Not backed up, so a rollback does not restore them: {services}.'**
  String updatePlanNotBackedUp(String services);

  /// No description provided for @updatePlanCancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel the update'**
  String get updatePlanCancel;

  /// No description provided for @updatePlanPrepare.
  ///
  /// In en, this message translates to:
  /// **'Prepare the update to {version}'**
  String updatePlanPrepare(String version);

  /// No description provided for @updatePlanNone.
  ///
  /// In en, this message translates to:
  /// **'No update is being prepared.'**
  String get updatePlanNone;

  /// No description provided for @updateSheetTitle.
  ///
  /// In en, this message translates to:
  /// **'Update to {version}'**
  String updateSheetTitle(String version);

  /// No description provided for @updateSheetApproves.
  ///
  /// In en, this message translates to:
  /// **'What you approve'**
  String get updateSheetApproves;

  /// No description provided for @updateSheetDigest.
  ///
  /// In en, this message translates to:
  /// **'Plan digest {digest}…'**
  String updateSheetDigest(String digest);

  /// No description provided for @updateSheetWaitingPeriod.
  ///
  /// In en, this message translates to:
  /// **'This release was published {hours, plural, =1{1 hour} other{{hours} hours}} ago. Its waiting period is {wait} hours, so that a mistaken release can be withdrawn.'**
  String updateSheetWaitingPeriod(int hours, int wait);

  /// No description provided for @updateSheetStops.
  ///
  /// In en, this message translates to:
  /// **'pirc stops for a short time. Runs waiting for your answer, side-panel terminals, background tasks and browsers end when it restarts. Conversations are kept.'**
  String get updateSheetStops;

  /// No description provided for @updateSheetWhen.
  ///
  /// In en, this message translates to:
  /// **'When'**
  String get updateSheetWhen;

  /// No description provided for @updateSheetNow.
  ///
  /// In en, this message translates to:
  /// **'Update now'**
  String get updateSheetNow;

  /// No description provided for @updateSheetWhenIdle.
  ///
  /// In en, this message translates to:
  /// **'Update when idle'**
  String get updateSheetWhenIdle;

  /// No description provided for @updateSheetWhenIdleLater.
  ///
  /// In en, this message translates to:
  /// **'Possible after the waiting period.'**
  String get updateSheetWhenIdleLater;

  /// No description provided for @updateSheetDeadline.
  ///
  /// In en, this message translates to:
  /// **'Give up after'**
  String get updateSheetDeadline;

  /// No description provided for @updateSheetHours.
  ///
  /// In en, this message translates to:
  /// **'{hours} hours'**
  String updateSheetHours(int hours);

  /// No description provided for @updateSheetOverrun.
  ///
  /// In en, this message translates to:
  /// **'If runs take longer than 10 minutes to finish'**
  String get updateSheetOverrun;

  /// No description provided for @updateSheetOverrunCancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel the update'**
  String get updateSheetOverrunCancel;

  /// No description provided for @updateSheetOverrunWait.
  ///
  /// In en, this message translates to:
  /// **'Wait longer'**
  String get updateSheetOverrunWait;

  /// No description provided for @updateSheetOverrunStop.
  ///
  /// In en, this message translates to:
  /// **'Stop them at the next tool step'**
  String get updateSheetOverrunStop;

  /// No description provided for @updateSheetExtra.
  ///
  /// In en, this message translates to:
  /// **'Wait at most'**
  String get updateSheetExtra;

  /// No description provided for @updateSheetMinutes.
  ///
  /// In en, this message translates to:
  /// **'{minutes} minutes'**
  String updateSheetMinutes(int minutes);

  /// No description provided for @updateSheetApprove.
  ///
  /// In en, this message translates to:
  /// **'Approve in a browser'**
  String get updateSheetApprove;

  /// No description provided for @updateSheetNotNow.
  ///
  /// In en, this message translates to:
  /// **'Not now'**
  String get updateSheetNotNow;

  /// No description provided for @updateSheetConfirmTitle.
  ///
  /// In en, this message translates to:
  /// **'Update during the waiting period?'**
  String get updateSheetConfirmTitle;

  /// No description provided for @updateSheetConfirmBody.
  ///
  /// In en, this message translates to:
  /// **'This release was published {hours, plural, =1{1 hour} other{{hours} hours}} ago. Its waiting period is {wait} hours, so that a mistaken release can be withdrawn. Update now anyway?'**
  String updateSheetConfirmBody(int hours, int wait);

  /// No description provided for @updateSheetPlanChanged.
  ///
  /// In en, this message translates to:
  /// **'The plan changed. Review it again.'**
  String get updateSheetPlanChanged;

  /// No description provided for @updateSheetWebOnly.
  ///
  /// In en, this message translates to:
  /// **'If you have no paired device, you approve here, in this browser. If you have one, approve on it.'**
  String get updateSheetWebOnly;

  /// No description provided for @updateSheetApproveHere.
  ///
  /// In en, this message translates to:
  /// **'Approve'**
  String get updateSheetApproveHere;

  /// No description provided for @updateSheetWebConfirmTitle.
  ///
  /// In en, this message translates to:
  /// **'Update pirc to {version}?'**
  String updateSheetWebConfirmTitle(String version);

  /// No description provided for @updateSheetWebConfirmBody.
  ///
  /// In en, this message translates to:
  /// **'You approve this plan as the owner of this pirc. What stops is listed in the plan.'**
  String get updateSheetWebConfirmBody;

  /// No description provided for @updateDrainingBanner.
  ///
  /// In en, this message translates to:
  /// **'pirc is updating. New messages and runs wait until it is done.'**
  String get updateDrainingBanner;

  /// No description provided for @composerHeldForUpdate.
  ///
  /// In en, this message translates to:
  /// **'Will be sent after the update'**
  String get composerHeldForUpdate;

  /// No description provided for @composerUpdateDraining.
  ///
  /// In en, this message translates to:
  /// **'pirc is updating, so this message was not sent. It stays here: send it again when the update is done.'**
  String get composerUpdateDraining;

  /// No description provided for @updatePlanRenew.
  ///
  /// In en, this message translates to:
  /// **'Approve the update to {version} again'**
  String updatePlanRenew(String version);

  /// No description provided for @updateSheetFixes.
  ///
  /// In en, this message translates to:
  /// **'Fixes: {titles}'**
  String updateSheetFixes(String titles);

  /// No description provided for @updateSheetHostsCompose.
  ///
  /// In en, this message translates to:
  /// **'Updates the Gateway and the chat node.'**
  String get updateSheetHostsCompose;

  /// No description provided for @updateSheetHostsGateway.
  ///
  /// In en, this message translates to:
  /// **'Updates the Gateway.'**
  String get updateSheetHostsGateway;

  /// No description provided for @updateSheetNotUpdated.
  ///
  /// In en, this message translates to:
  /// **'Not updated by this plan: {nodes}. Update them yourself.'**
  String updateSheetNotUpdated(String nodes);

  /// No description provided for @updateSheetDowntime.
  ///
  /// In en, this message translates to:
  /// **'Estimated downtime: about 1 to 2 minutes while the services restart, after the runs in progress finish.'**
  String get updateSheetDowntime;

  /// No description provided for @appUpdateAction.
  ///
  /// In en, this message translates to:
  /// **'Update the app'**
  String get appUpdateAction;

  /// No description provided for @appUpdateDetail.
  ///
  /// In en, this message translates to:
  /// **'pirc {version} · {size}'**
  String appUpdateDetail(String version, String size);

  /// No description provided for @appUpdateCheckFirst.
  ///
  /// In en, this message translates to:
  /// **'The last check is more than a day old. Check now, then update the app.'**
  String get appUpdateCheckFirst;

  /// No description provided for @appUpdateConfirmTitle.
  ///
  /// In en, this message translates to:
  /// **'Update the app during the waiting period?'**
  String get appUpdateConfirmTitle;

  /// No description provided for @appUpdateDownloading.
  ///
  /// In en, this message translates to:
  /// **'Downloading pirc {version}…'**
  String appUpdateDownloading(String version);

  /// No description provided for @appUpdatePercent.
  ///
  /// In en, this message translates to:
  /// **'{percent}%'**
  String appUpdatePercent(int percent);

  /// No description provided for @appUpdateAllowTitle.
  ///
  /// In en, this message translates to:
  /// **'Allow pirc to install apps'**
  String get appUpdateAllowTitle;

  /// No description provided for @appUpdateAllowBody.
  ///
  /// In en, this message translates to:
  /// **'Android keeps this off until you allow it. Open the setting, turn it on for pirc and come back: the update goes on by itself.'**
  String get appUpdateAllowBody;

  /// No description provided for @appUpdateOpenSettings.
  ///
  /// In en, this message translates to:
  /// **'Open settings'**
  String get appUpdateOpenSettings;

  /// No description provided for @appUpdateInstalling.
  ///
  /// In en, this message translates to:
  /// **'Installing…'**
  String get appUpdateInstalling;

  /// No description provided for @appUpdateInstallingBody.
  ///
  /// In en, this message translates to:
  /// **'Confirm in the Android dialog. pirc restarts when the update is installed.'**
  String get appUpdateInstallingBody;

  /// No description provided for @appUpdateTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get appUpdateTryAgain;

  /// No description provided for @appUpdateProblemNetwork.
  ///
  /// In en, this message translates to:
  /// **'The download stopped. Check the connection and try again.'**
  String get appUpdateProblemNetwork;

  /// No description provided for @appUpdateProblemHttp.
  ///
  /// In en, this message translates to:
  /// **'GitHub did not provide the file. Try again later.'**
  String get appUpdateProblemHttp;

  /// No description provided for @appUpdateProblemTooLarge.
  ///
  /// In en, this message translates to:
  /// **'The download was larger than the release says, so it was stopped and deleted.'**
  String get appUpdateProblemTooLarge;

  /// No description provided for @appUpdateProblemMismatch.
  ///
  /// In en, this message translates to:
  /// **'The download does not match what the release lists, so it was deleted and not installed.'**
  String get appUpdateProblemMismatch;

  /// No description provided for @appUpdateProblemForeignHost.
  ///
  /// In en, this message translates to:
  /// **'GitHub sent the download to an address pirc does not trust, so it was stopped.'**
  String get appUpdateProblemForeignHost;

  /// No description provided for @appUpdateProblemStorage.
  ///
  /// In en, this message translates to:
  /// **'There is not enough room on the phone to download or install the update.'**
  String get appUpdateProblemStorage;

  /// No description provided for @appUpdateProblemInvalid.
  ///
  /// In en, this message translates to:
  /// **'This release\'s file is not one pirc can install.'**
  String get appUpdateProblemInvalid;

  /// No description provided for @appUpdateProblemSignature.
  ///
  /// In en, this message translates to:
  /// **'Android refused it: this version is signed with a different key than the installed app. Uninstall pirc, install the new version and pair this phone again.'**
  String get appUpdateProblemSignature;

  /// No description provided for @appUpdateProblemIncompatible.
  ///
  /// In en, this message translates to:
  /// **'This phone cannot install this version. It needs a 64-bit ARM phone with Android 10 or later.'**
  String get appUpdateProblemIncompatible;

  /// No description provided for @appUpdateProblemFailed.
  ///
  /// In en, this message translates to:
  /// **'Android could not install the update.'**
  String get appUpdateProblemFailed;

  /// No description provided for @appDownloadTitle.
  ///
  /// In en, this message translates to:
  /// **'pirc {version} for this Mac'**
  String appDownloadTitle(String version);

  /// No description provided for @appDownloadBody.
  ///
  /// In en, this message translates to:
  /// **'Download it from the release page and replace the app in Applications.'**
  String get appDownloadBody;

  /// No description provided for @welcomeTitle.
  ///
  /// In en, this message translates to:
  /// **'Welcome to pirc'**
  String get welcomeTitle;

  /// No description provided for @welcomeSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Chat with your pots and track their work.'**
  String get welcomeSubtitle;

  /// No description provided for @welcomeStart.
  ///
  /// In en, this message translates to:
  /// **'Get started'**
  String get welcomeStart;

  /// No description provided for @welcomePreferences.
  ///
  /// In en, this message translates to:
  /// **'Language & appearance'**
  String get welcomePreferences;

  /// No description provided for @pairingHelp.
  ///
  /// In en, this message translates to:
  /// **'Help'**
  String get pairingHelp;

  /// No description provided for @pairingHelpIntro.
  ///
  /// In en, this message translates to:
  /// **'In a browser signed in to the Gateway, open Settings → Devices → Pair a phone: it shows the Gateway address as a QR code and as text. This device needs to reach that address on your private network.'**
  String get pairingHelpIntro;

  /// No description provided for @pairingHelpDeviceTokens.
  ///
  /// In en, this message translates to:
  /// **'Device tokens and the reverse proxy'**
  String get pairingHelpDeviceTokens;

  /// No description provided for @pairingHelpTroubleshooting.
  ///
  /// In en, this message translates to:
  /// **'Troubleshooting'**
  String get pairingHelpTroubleshooting;

  /// No description provided for @pairingHelpQuickstart.
  ///
  /// In en, this message translates to:
  /// **'Quick start: pairing and first pot'**
  String get pairingHelpQuickstart;

  /// No description provided for @pairingAddressManual.
  ///
  /// In en, this message translates to:
  /// **'Enter the address manually'**
  String get pairingAddressManual;

  /// No description provided for @pairingSuccess.
  ///
  /// In en, this message translates to:
  /// **'Paired and connected'**
  String get pairingSuccess;

  /// No description provided for @firstPotTitle.
  ///
  /// In en, this message translates to:
  /// **'Your first pot'**
  String get firstPotTitle;

  /// No description provided for @firstPotSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Give your pot a name and choose what it can do.'**
  String get firstPotSubtitle;

  /// No description provided for @firstPotCreate.
  ///
  /// In en, this message translates to:
  /// **'Create first pot'**
  String get firstPotCreate;

  /// No description provided for @potReceived.
  ///
  /// In en, this message translates to:
  /// **'Message received'**
  String get potReceived;

  /// No description provided for @potThinking.
  ///
  /// In en, this message translates to:
  /// **'Thinking'**
  String get potThinking;

  /// No description provided for @potReplying.
  ///
  /// In en, this message translates to:
  /// **'Replying'**
  String get potReplying;

  /// No description provided for @replyingTitle.
  ///
  /// In en, this message translates to:
  /// **'Replying now'**
  String get replyingTitle;

  /// No description provided for @replyingNames.
  ///
  /// In en, this message translates to:
  /// **'Replying now: {names}'**
  String replyingNames(String names);

  /// No description provided for @stopThisReply.
  ///
  /// In en, this message translates to:
  /// **'Stop this reply'**
  String get stopThisReply;

  /// No description provided for @messageCut.
  ///
  /// In en, this message translates to:
  /// **'Only the first part of this answer is shown here.'**
  String get messageCut;

  /// No description provided for @messageOpenFull.
  ///
  /// In en, this message translates to:
  /// **'Open full text'**
  String get messageOpenFull;

  /// No description provided for @messageFullTitle.
  ///
  /// In en, this message translates to:
  /// **'Full answer'**
  String get messageFullTitle;

  /// No description provided for @showFullMessage.
  ///
  /// In en, this message translates to:
  /// **'Show full message'**
  String get showFullMessage;

  /// No description provided for @collapseMessage.
  ///
  /// In en, this message translates to:
  /// **'Collapse'**
  String get collapseMessage;

  /// No description provided for @copyWholeMessage.
  ///
  /// In en, this message translates to:
  /// **'Copy whole message'**
  String get copyWholeMessage;

  /// No description provided for @selectText.
  ///
  /// In en, this message translates to:
  /// **'Select text'**
  String get selectText;

  /// No description provided for @copyCode.
  ///
  /// In en, this message translates to:
  /// **'Copy code'**
  String get copyCode;

  /// No description provided for @jumpToNewest.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =0{Go to the newest message} =1{1 new message, go to it} other{{count} new messages, go to the newest}}'**
  String jumpToNewest(int count);

  /// No description provided for @searchMessages.
  ///
  /// In en, this message translates to:
  /// **'Search messages'**
  String get searchMessages;

  /// No description provided for @searchHistoryFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not search all messages.'**
  String get searchHistoryFailed;

  /// No description provided for @searchNoMatches.
  ///
  /// In en, this message translates to:
  /// **'No matches'**
  String get searchNoMatches;

  /// No description provided for @previousMatch.
  ///
  /// In en, this message translates to:
  /// **'Previous match'**
  String get previousMatch;

  /// No description provided for @nextMatch.
  ///
  /// In en, this message translates to:
  /// **'Next match'**
  String get nextMatch;

  /// No description provided for @searchHistoryLoading.
  ///
  /// In en, this message translates to:
  /// **'Searching older messages…'**
  String get searchHistoryLoading;

  /// No description provided for @searchMatchCount.
  ///
  /// In en, this message translates to:
  /// **'{current} of {total}'**
  String searchMatchCount(int current, int total);

  /// No description provided for @replyStopping.
  ///
  /// In en, this message translates to:
  /// **'Stopping reply…'**
  String get replyStopping;

  /// No description provided for @threadWaitingHost.
  ///
  /// In en, this message translates to:
  /// **'Waiting for the chat host'**
  String get threadWaitingHost;

  /// No description provided for @threadJoined.
  ///
  /// In en, this message translates to:
  /// **'Added to the running reply'**
  String get threadJoined;

  /// No description provided for @threadWaitingBusy.
  ///
  /// In en, this message translates to:
  /// **'Waiting: {names} is working on something else'**
  String threadWaitingBusy(String names);

  /// No description provided for @threadWaitingPaused.
  ///
  /// In en, this message translates to:
  /// **'Waiting: {names} is paused'**
  String threadWaitingPaused(String names);

  /// No description provided for @threadTakeBack.
  ///
  /// In en, this message translates to:
  /// **'Take back'**
  String get threadTakeBack;

  /// No description provided for @threadWaitingBudget.
  ///
  /// In en, this message translates to:
  /// **'Waiting for more allowance'**
  String get threadWaitingBudget;

  /// No description provided for @limitPotMoney.
  ///
  /// In en, this message translates to:
  /// **'This pot\'s monthly money limit has {left} left, too little for the next request.'**
  String limitPotMoney(String left);

  /// No description provided for @limitAccountMoney.
  ///
  /// In en, this message translates to:
  /// **'Your monthly money limit for all pots has {left} left, too little for the next request.'**
  String limitAccountMoney(String left);

  /// No description provided for @limitPotTokens.
  ///
  /// In en, this message translates to:
  /// **'This pot\'s daily token limit has {left} tokens left, too little for the next request.'**
  String limitPotTokens(String left);

  /// No description provided for @limitAccountTokens.
  ///
  /// In en, this message translates to:
  /// **'Your daily token limit for all pots has {left} tokens left, too little for the next request.'**
  String limitAccountTokens(String left);

  /// No description provided for @limitPotMoneyNearly.
  ///
  /// In en, this message translates to:
  /// **'This pot\'s monthly money limit is nearly used up: {left} left.'**
  String limitPotMoneyNearly(String left);

  /// No description provided for @limitPotTokensNearly.
  ///
  /// In en, this message translates to:
  /// **'This pot\'s daily token limit is nearly used up: {left} tokens left.'**
  String limitPotTokensNearly(String left);

  /// No description provided for @limitUnpriced.
  ///
  /// In en, this message translates to:
  /// **'No price is known for this model, so the money limit cannot count it. A daily limit of {tokens} tokens was set; change it in this pot\'s settings.'**
  String limitUnpriced(String tokens);

  /// No description provided for @noticeYouStopped.
  ///
  /// In en, this message translates to:
  /// **'You stopped {name}\'s reply.'**
  String noticeYouStopped(String name);

  /// No description provided for @noticeUserStopped.
  ///
  /// In en, this message translates to:
  /// **'The user stopped {name}\'s reply.'**
  String noticeUserStopped(String name);

  /// No description provided for @noticeReplyFailed.
  ///
  /// In en, this message translates to:
  /// **'{name} could not answer this message: {reason}'**
  String noticeReplyFailed(String name, String reason);

  /// No description provided for @noticeNotAllWoken.
  ///
  /// In en, this message translates to:
  /// **'Not everything here was woken.'**
  String get noticeNotAllWoken;

  /// No description provided for @noticeNotWoken.
  ///
  /// In en, this message translates to:
  /// **'{name} was not woken: {reason}'**
  String noticeNotWoken(String name, String reason);

  /// No description provided for @noticeWakeDepth.
  ///
  /// In en, this message translates to:
  /// **'The message chain reached its depth limit ({limit})'**
  String noticeWakeDepth(String limit);

  /// No description provided for @noticeWakeFanout.
  ///
  /// In en, this message translates to:
  /// **'The message chain reached its limit of pots woken at once ({limit})'**
  String noticeWakeFanout(String limit);

  /// No description provided for @noticeRootStopped.
  ///
  /// In en, this message translates to:
  /// **'This message chain was stopped'**
  String get noticeRootStopped;

  /// No description provided for @noticePotArchived.
  ///
  /// In en, this message translates to:
  /// **'The pot is archived'**
  String get noticePotArchived;

  /// No description provided for @reasonNotMember.
  ///
  /// In en, this message translates to:
  /// **'You are no longer a member of that group'**
  String get reasonNotMember;

  /// No description provided for @reasonUnconfirmed.
  ///
  /// In en, this message translates to:
  /// **'Delivery could not be confirmed'**
  String get reasonUnconfirmed;

  /// No description provided for @reasonPotArchived.
  ///
  /// In en, this message translates to:
  /// **'The pot was archived'**
  String get reasonPotArchived;

  /// No description provided for @reasonPotStopped.
  ///
  /// In en, this message translates to:
  /// **'The pot stopped before it took the message'**
  String get reasonPotStopped;

  /// No description provided for @pushErrorAnswered.
  ///
  /// In en, this message translates to:
  /// **'The gateway answered {status}'**
  String pushErrorAnswered(String status);

  /// No description provided for @pushErrorNoKey.
  ///
  /// In en, this message translates to:
  /// **'The gateway gave no push key'**
  String get pushErrorNoKey;

  /// No description provided for @pushErrorNoSubscription.
  ///
  /// In en, this message translates to:
  /// **'The gateway gave no subscription'**
  String get pushErrorNoSubscription;

  /// No description provided for @pushErrorUnpaired.
  ///
  /// In en, this message translates to:
  /// **'This device is not paired'**
  String get pushErrorUnpaired;

  /// No description provided for @pushErrorNoDistributor.
  ///
  /// In en, this message translates to:
  /// **'The distributor is not installed'**
  String get pushErrorNoDistributor;

  /// No description provided for @pushErrorDistributor.
  ///
  /// In en, this message translates to:
  /// **'Could not register with the distributor'**
  String get pushErrorDistributor;

  /// No description provided for @pushErrorNoKeys.
  ///
  /// In en, this message translates to:
  /// **'The distributor gave no Web Push keys; it needs UnifiedPush 3'**
  String get pushErrorNoKeys;

  /// No description provided for @pushErrorEndpoint.
  ///
  /// In en, this message translates to:
  /// **'Could not register this endpoint'**
  String get pushErrorEndpoint;

  /// No description provided for @modeWork.
  ///
  /// In en, this message translates to:
  /// **'Work'**
  String get modeWork;

  /// No description provided for @modeWorkDescription.
  ///
  /// In en, this message translates to:
  /// **'Coding sessions in a repository.'**
  String get modeWorkDescription;

  /// No description provided for @modePot.
  ///
  /// In en, this message translates to:
  /// **'Pot'**
  String get modePot;

  /// No description provided for @modePotDescription.
  ///
  /// In en, this message translates to:
  /// **'A named pot\'s own persistent session.'**
  String get modePotDescription;

  /// No description provided for @noticeSessionRestarted.
  ///
  /// In en, this message translates to:
  /// **'The pot\'s earlier session is gone, so a new one was started. It does not remember what was said before.'**
  String get noticeSessionRestarted;

  /// No description provided for @noticeBudgetDismissed.
  ///
  /// In en, this message translates to:
  /// **'Budget request dismissed.'**
  String get noticeBudgetDismissed;

  /// No description provided for @noticeBudgetDenied.
  ///
  /// In en, this message translates to:
  /// **'Budget request denied.'**
  String get noticeBudgetDenied;

  /// No description provided for @noticeBudgetApproved.
  ///
  /// In en, this message translates to:
  /// **'Budget request approved.'**
  String get noticeBudgetApproved;

  /// No description provided for @noticeBudgetApprovedMoney.
  ///
  /// In en, this message translates to:
  /// **'Budget request approved: {amount} more this month.'**
  String noticeBudgetApprovedMoney(String amount);

  /// No description provided for @noticeBudgetApprovedTokens.
  ///
  /// In en, this message translates to:
  /// **'Budget request approved: {tokens} more tokens today.'**
  String noticeBudgetApprovedTokens(String tokens);

  /// No description provided for @noticeModelDenied.
  ///
  /// In en, this message translates to:
  /// **'Model approval denied for the work “{title}”: {reason}'**
  String noticeModelDenied(String title, String reason);

  /// No description provided for @noticeEffectDenied.
  ///
  /// In en, this message translates to:
  /// **'Denied {op} on {target}: {reason}'**
  String noticeEffectDenied(String op, String target, String reason);

  /// No description provided for @noticeWorkOpened.
  ///
  /// In en, this message translates to:
  /// **'Opened “{title}” in {workspace}.'**
  String noticeWorkOpened(String title, String workspace);

  /// No description provided for @noticeHandover.
  ///
  /// In en, this message translates to:
  /// **'Proposes handing over {count} items.'**
  String noticeHandover(String count);

  /// No description provided for @noticeAsksModel.
  ///
  /// In en, this message translates to:
  /// **'Asks to use {model} for “{title}”.'**
  String noticeAsksModel(String model, String title);

  /// No description provided for @noticeAsksMoney.
  ///
  /// In en, this message translates to:
  /// **'Budget request: {amount} more this month.'**
  String noticeAsksMoney(String amount);

  /// No description provided for @noticeAsksTokens.
  ///
  /// In en, this message translates to:
  /// **'Budget request: {tokens} more tokens today.'**
  String noticeAsksTokens(String tokens);

  /// No description provided for @noticeReason.
  ///
  /// In en, this message translates to:
  /// **'Reason: {reason}'**
  String noticeReason(String reason);

  /// No description provided for @noticeLoopGuard.
  ///
  /// In en, this message translates to:
  /// **'Loop guard: this message chain was suspended.'**
  String get noticeLoopGuard;

  /// No description provided for @limitMessagesWait.
  ///
  /// In en, this message translates to:
  /// **' Messages wait meanwhile: raise the limit, choose another model, or take them back.'**
  String get limitMessagesWait;

  /// No description provided for @threadChecking.
  ///
  /// In en, this message translates to:
  /// **'Checking that the message arrived…'**
  String get threadChecking;

  /// No description provided for @threadTakeBackFailed.
  ///
  /// In en, this message translates to:
  /// **'The message could not be taken back.'**
  String get threadTakeBackFailed;

  /// No description provided for @replyFailed.
  ///
  /// In en, this message translates to:
  /// **'{name} could not reply'**
  String replyFailed(String name);

  /// No description provided for @potWaiting.
  ///
  /// In en, this message translates to:
  /// **'Waiting for you'**
  String get potWaiting;

  /// No description provided for @potIdle.
  ///
  /// In en, this message translates to:
  /// **'Idle'**
  String get potIdle;

  /// No description provided for @potDone.
  ///
  /// In en, this message translates to:
  /// **'Completed'**
  String get potDone;

  /// No description provided for @potLookTitle.
  ///
  /// In en, this message translates to:
  /// **'Appearance'**
  String get potLookTitle;

  /// No description provided for @potLookPreview.
  ///
  /// In en, this message translates to:
  /// **'Preview of {name}'**
  String potLookPreview(String name);

  /// No description provided for @potLookCancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get potLookCancel;

  /// No description provided for @potLookDone.
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get potLookDone;

  /// No description provided for @potLookModeSection.
  ///
  /// In en, this message translates to:
  /// **'Source'**
  String get potLookModeSection;

  /// No description provided for @potLookModeCreature.
  ///
  /// In en, this message translates to:
  /// **'Creature'**
  String get potLookModeCreature;

  /// No description provided for @potLookModeColor.
  ///
  /// In en, this message translates to:
  /// **'Solid color'**
  String get potLookModeColor;

  /// No description provided for @potLookModeImage.
  ///
  /// In en, this message translates to:
  /// **'Custom image'**
  String get potLookModeImage;

  /// No description provided for @customColor.
  ///
  /// In en, this message translates to:
  /// **'Custom color'**
  String get customColor;

  /// No description provided for @customColorArea.
  ///
  /// In en, this message translates to:
  /// **'Saturation and brightness'**
  String get customColorArea;

  /// No description provided for @customColorAreaValue.
  ///
  /// In en, this message translates to:
  /// **'Saturation {saturation}%, brightness {brightness}%'**
  String customColorAreaValue(int saturation, int brightness);

  /// No description provided for @customColorHue.
  ///
  /// In en, this message translates to:
  /// **'Hue'**
  String get customColorHue;

  /// No description provided for @customColorCode.
  ///
  /// In en, this message translates to:
  /// **'Color code'**
  String get customColorCode;

  /// No description provided for @customColorCodeError.
  ///
  /// In en, this message translates to:
  /// **'Enter a code of six digits or letters from A to F, for example #5D7FDB.'**
  String get customColorCodeError;

  /// No description provided for @potLookColorSection.
  ///
  /// In en, this message translates to:
  /// **'Color'**
  String get potLookColorSection;

  /// No description provided for @potLookColorSwatch.
  ///
  /// In en, this message translates to:
  /// **'Color {color}'**
  String potLookColorSwatch(int color);

  /// No description provided for @potLookColor1.
  ///
  /// In en, this message translates to:
  /// **'Mist blue'**
  String get potLookColor1;

  /// No description provided for @potLookColor2.
  ///
  /// In en, this message translates to:
  /// **'Sage'**
  String get potLookColor2;

  /// No description provided for @potLookColor3.
  ///
  /// In en, this message translates to:
  /// **'Clay'**
  String get potLookColor3;

  /// No description provided for @potLookColor4.
  ///
  /// In en, this message translates to:
  /// **'Lilac'**
  String get potLookColor4;

  /// No description provided for @potLookColor5.
  ///
  /// In en, this message translates to:
  /// **'Sand'**
  String get potLookColor5;

  /// No description provided for @potLookColor6.
  ///
  /// In en, this message translates to:
  /// **'Stone'**
  String get potLookColor6;

  /// No description provided for @potLookColor7.
  ///
  /// In en, this message translates to:
  /// **'Apricot'**
  String get potLookColor7;

  /// No description provided for @potLookColor8.
  ///
  /// In en, this message translates to:
  /// **'Ink'**
  String get potLookColor8;

  /// No description provided for @potLookSolidColor1.
  ///
  /// In en, this message translates to:
  /// **'Slate blue'**
  String get potLookSolidColor1;

  /// No description provided for @potLookSolidColor2.
  ///
  /// In en, this message translates to:
  /// **'Teal'**
  String get potLookSolidColor2;

  /// No description provided for @potLookSolidColor3.
  ///
  /// In en, this message translates to:
  /// **'Terracotta'**
  String get potLookSolidColor3;

  /// No description provided for @potLookSolidColor4.
  ///
  /// In en, this message translates to:
  /// **'Plum'**
  String get potLookSolidColor4;

  /// No description provided for @potLookSolidColor5.
  ///
  /// In en, this message translates to:
  /// **'Olive'**
  String get potLookSolidColor5;

  /// No description provided for @potLookShapeSection.
  ///
  /// In en, this message translates to:
  /// **'Shape'**
  String get potLookShapeSection;

  /// No description provided for @potLookMoreShapes.
  ///
  /// In en, this message translates to:
  /// **'More shapes'**
  String get potLookMoreShapes;

  /// No description provided for @potLookShapesTitle.
  ///
  /// In en, this message translates to:
  /// **'Shapes'**
  String get potLookShapesTitle;

  /// No description provided for @potLookShapeBasic.
  ///
  /// In en, this message translates to:
  /// **'Basic'**
  String get potLookShapeBasic;

  /// No description provided for @potLookShapeSpecial.
  ///
  /// In en, this message translates to:
  /// **'Special'**
  String get potLookShapeSpecial;

  /// No description provided for @potLookShapeRandom.
  ///
  /// In en, this message translates to:
  /// **'Random'**
  String get potLookShapeRandom;

  /// No description provided for @potLookShapeRandomHint.
  ///
  /// In en, this message translates to:
  /// **'A random shape stays the same for this pot on every device.'**
  String get potLookShapeRandomHint;

  /// No description provided for @potLookShuffle.
  ///
  /// In en, this message translates to:
  /// **'Shuffle'**
  String get potLookShuffle;

  /// No description provided for @potLookShuffleHint.
  ///
  /// In en, this message translates to:
  /// **'New random shape'**
  String get potLookShuffleHint;

  /// No description provided for @potLookRandomize.
  ///
  /// In en, this message translates to:
  /// **'Randomize'**
  String get potLookRandomize;

  /// No description provided for @potLookRandomizeHint.
  ///
  /// In en, this message translates to:
  /// **'Randomize color and shape'**
  String get potLookRandomizeHint;

  /// No description provided for @potLookRandomizeNote.
  ///
  /// In en, this message translates to:
  /// **'Randomize changes only color and shape.'**
  String get potLookRandomizeNote;

  /// No description provided for @potLookUndo.
  ///
  /// In en, this message translates to:
  /// **'Undo'**
  String get potLookUndo;

  /// No description provided for @potLookUndoRandom.
  ///
  /// In en, this message translates to:
  /// **'Undo randomize'**
  String get potLookUndoRandom;

  /// No description provided for @potLookSolidNote.
  ///
  /// In en, this message translates to:
  /// **'Solid color shows the first letter of the pot\'s name.'**
  String get potLookSolidNote;

  /// No description provided for @potLookImageNote.
  ///
  /// In en, this message translates to:
  /// **'Choose a picture, then adjust its position, zoom and brightness. The picture is clipped to the shape.'**
  String get potLookImageNote;

  /// No description provided for @potLookImageChoose.
  ///
  /// In en, this message translates to:
  /// **'Choose image'**
  String get potLookImageChoose;

  /// No description provided for @potLookImageChange.
  ///
  /// In en, this message translates to:
  /// **'Adjust or replace image'**
  String get potLookImageChange;

  /// No description provided for @potLookImageRemove.
  ///
  /// In en, this message translates to:
  /// **'Remove image'**
  String get potLookImageRemove;

  /// No description provided for @potLookImageEmpty.
  ///
  /// In en, this message translates to:
  /// **'No image yet'**
  String get potLookImageEmpty;

  /// No description provided for @potLookImageEmptyHint.
  ///
  /// In en, this message translates to:
  /// **'Choose a picture to use it as this pot\'s appearance.'**
  String get potLookImageEmptyHint;

  /// No description provided for @potLookImageFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not open the image editor.'**
  String get potLookImageFailed;

  /// No description provided for @potLookCreatureNote.
  ///
  /// In en, this message translates to:
  /// **'Pick only a color and shape. The creature\'s eyes and motion follow its state.'**
  String get potLookCreatureNote;

  /// No description provided for @potLookShapeBlob.
  ///
  /// In en, this message translates to:
  /// **'Soft'**
  String get potLookShapeBlob;

  /// No description provided for @potLookShapeCircle.
  ///
  /// In en, this message translates to:
  /// **'Circle'**
  String get potLookShapeCircle;

  /// No description provided for @potLookShapeRound.
  ///
  /// In en, this message translates to:
  /// **'Rounded square'**
  String get potLookShapeRound;

  /// No description provided for @potLookShapePill.
  ///
  /// In en, this message translates to:
  /// **'Capsule'**
  String get potLookShapePill;

  /// No description provided for @potLookShapeCloud.
  ///
  /// In en, this message translates to:
  /// **'Cloud'**
  String get potLookShapeCloud;

  /// No description provided for @potLookShapeFlower.
  ///
  /// In en, this message translates to:
  /// **'Flower'**
  String get potLookShapeFlower;

  /// No description provided for @potLookShapeScallop.
  ///
  /// In en, this message translates to:
  /// **'Cookie'**
  String get potLookShapeScallop;

  /// No description provided for @potLookShapeStar4.
  ///
  /// In en, this message translates to:
  /// **'Four-point star'**
  String get potLookShapeStar4;

  /// No description provided for @potLookShapeHexagon.
  ///
  /// In en, this message translates to:
  /// **'Hexagon'**
  String get potLookShapeHexagon;

  /// No description provided for @potLookShapeTriangle.
  ///
  /// In en, this message translates to:
  /// **'Triangle'**
  String get potLookShapeTriangle;

  /// No description provided for @potLookShapeDrop.
  ///
  /// In en, this message translates to:
  /// **'Drop'**
  String get potLookShapeDrop;

  /// No description provided for @potLookShapeTilt.
  ///
  /// In en, this message translates to:
  /// **'Rhombus'**
  String get potLookShapeTilt;

  /// No description provided for @potLookShapePot.
  ///
  /// In en, this message translates to:
  /// **'Flower pot'**
  String get potLookShapePot;

  /// No description provided for @potLookShapePudding.
  ///
  /// In en, this message translates to:
  /// **'Pudding'**
  String get potLookShapePudding;

  /// No description provided for @potLookShapeSlime.
  ///
  /// In en, this message translates to:
  /// **'Slime'**
  String get potLookShapeSlime;

  /// No description provided for @potLookShapeGhost.
  ///
  /// In en, this message translates to:
  /// **'Ghost'**
  String get potLookShapeGhost;

  /// No description provided for @potLookShapeSprout.
  ///
  /// In en, this message translates to:
  /// **'Sprout'**
  String get potLookShapeSprout;

  /// No description provided for @potLookShapeApple.
  ///
  /// In en, this message translates to:
  /// **'Apple'**
  String get potLookShapeApple;

  /// No description provided for @potLookShapeGummy.
  ///
  /// In en, this message translates to:
  /// **'Gummy'**
  String get potLookShapeGummy;

  /// No description provided for @potLookShapeCat.
  ///
  /// In en, this message translates to:
  /// **'Cat ears'**
  String get potLookShapeCat;

  /// No description provided for @potLookImageSection.
  ///
  /// In en, this message translates to:
  /// **'Image'**
  String get potLookImageSection;

  /// No description provided for @potLookShapeRandomTitle.
  ///
  /// In en, this message translates to:
  /// **'Random shape'**
  String get potLookShapeRandomTitle;

  /// No description provided for @potLookRandomPairingTitle.
  ///
  /// In en, this message translates to:
  /// **'Random pairing'**
  String get potLookRandomPairingTitle;

  /// No description provided for @activityMarkReadUnknown.
  ///
  /// In en, this message translates to:
  /// **'Not sure this was marked read. Check the notifications; it was not marked again.'**
  String get activityMarkReadUnknown;

  /// No description provided for @groupDeleteUnknown.
  ///
  /// In en, this message translates to:
  /// **'Not sure the group was deleted. Check the current groups; it was not deleted again.'**
  String get groupDeleteUnknown;

  /// No description provided for @potNoteUpdateUnknown.
  ///
  /// In en, this message translates to:
  /// **'Not sure the note change reached the Gateway. The notes were read again.'**
  String get potNoteUpdateUnknown;

  /// No description provided for @potResetTrustUnknown.
  ///
  /// In en, this message translates to:
  /// **'Not sure trust was reset. The pot was read again; check its current trust.'**
  String get potResetTrustUnknown;

  /// No description provided for @potResumeUnknown.
  ///
  /// In en, this message translates to:
  /// **'Not sure the pot resumed. Check its current state; it was not resumed again.'**
  String get potResumeUnknown;

  /// No description provided for @calendarChanged.
  ///
  /// In en, this message translates to:
  /// **'The calendar changed elsewhere. The latest calendar is shown; try again.'**
  String get calendarChanged;

  /// No description provided for @calendarActionUnknown.
  ///
  /// In en, this message translates to:
  /// **'Not sure the change reached the Gateway. Check the calendar; it was not sent again.'**
  String get calendarActionUnknown;

  /// No description provided for @needsGateway.
  ///
  /// In en, this message translates to:
  /// **'Not connected to the Gateway. This needs a connection.'**
  String get needsGateway;

  /// No description provided for @calendarStillLoading.
  ///
  /// In en, this message translates to:
  /// **'Waiting for the calendar to load.'**
  String get calendarStillLoading;

  /// No description provided for @calendarAlreadySaved.
  ///
  /// In en, this message translates to:
  /// **'What you saved first is already in the calendar. Close this form and edit the event.'**
  String get calendarAlreadySaved;

  /// No description provided for @memoryEntryChanged.
  ///
  /// In en, this message translates to:
  /// **'The entry changed or was removed since it was shown. Check it and decide again.'**
  String get memoryEntryChanged;

  /// No description provided for @memoryChangeFailed.
  ///
  /// In en, this message translates to:
  /// **'The memory change did not go through. The current entries are shown; check them and try again.'**
  String get memoryChangeFailed;

  /// No description provided for @memoryChangeUnknown.
  ///
  /// In en, this message translates to:
  /// **'Not sure the memory change reached the Gateway. The current entries were read again.'**
  String get memoryChangeUnknown;

  /// No description provided for @settingChangeUnknown.
  ///
  /// In en, this message translates to:
  /// **'Not sure the setting change reached the Gateway. The current values were read again.'**
  String get settingChangeUnknown;

  /// No description provided for @calendarAccessFailed.
  ///
  /// In en, this message translates to:
  /// **'The calendar access setting did not change. Check it and try again.'**
  String get calendarAccessFailed;

  /// No description provided for @providersChanged.
  ///
  /// In en, this message translates to:
  /// **'The providers changed elsewhere. The current list is shown; try again.'**
  String get providersChanged;

  /// No description provided for @providersActionFailed.
  ///
  /// In en, this message translates to:
  /// **'The provider change did not go through. Check the current providers and try again.'**
  String get providersActionFailed;

  /// No description provided for @providersOutcomeUnknown.
  ///
  /// In en, this message translates to:
  /// **'Not sure the provider change reached the Gateway. The current providers were read again.'**
  String get providersOutcomeUnknown;

  /// No description provided for @pushTestFailed.
  ///
  /// In en, this message translates to:
  /// **'The test notification could not be sent. Try again.'**
  String get pushTestFailed;

  /// No description provided for @pushTestUnknown.
  ///
  /// In en, this message translates to:
  /// **'Not sure the test notification was sent. Check this phone\'s notifications.'**
  String get pushTestUnknown;

  /// No description provided for @pushTestUnknownMac.
  ///
  /// In en, this message translates to:
  /// **'Not sure the test notification was sent. Check the notifications on your phone or browser; this Mac receives no push.'**
  String get pushTestUnknownMac;

  /// No description provided for @pushSettingFailed.
  ///
  /// In en, this message translates to:
  /// **'The notification setting did not change. The current values are shown.'**
  String get pushSettingFailed;

  /// No description provided for @pushSettingUnknown.
  ///
  /// In en, this message translates to:
  /// **'Not sure the notification setting reached the Gateway. The current values were read again.'**
  String get pushSettingUnknown;

  /// No description provided for @pushTargetRemoveFailed.
  ///
  /// In en, this message translates to:
  /// **'The notification target could not be removed. The current targets are shown.'**
  String get pushTargetRemoveFailed;

  /// No description provided for @pushTargetRemoveUnknown.
  ///
  /// In en, this message translates to:
  /// **'Not sure the notification target was removed. The current targets were read again.'**
  String get pushTargetRemoveUnknown;

  /// No description provided for @deviceRevokeFailed.
  ///
  /// In en, this message translates to:
  /// **'The device could not be removed. The current devices are shown.'**
  String get deviceRevokeFailed;

  /// No description provided for @deviceRevokeUnknown.
  ///
  /// In en, this message translates to:
  /// **'Not sure the device was removed. The current devices were read again.'**
  String get deviceRevokeUnknown;

  /// No description provided for @updatesActionFailed.
  ///
  /// In en, this message translates to:
  /// **'The update action did not go through. Check the update state and try again.'**
  String get updatesActionFailed;

  /// No description provided for @updatesOutcomeUnknown.
  ///
  /// In en, this message translates to:
  /// **'Not sure this reached the Gateway. The update state was read again.'**
  String get updatesOutcomeUnknown;

  /// No description provided for @takeOverUnknown.
  ///
  /// In en, this message translates to:
  /// **'Not sure the take-over reached the Gateway. Check the work\'s current state; it was not taken over again.'**
  String get takeOverUnknown;

  /// No description provided for @workActionUnknown.
  ///
  /// In en, this message translates to:
  /// **'Not sure this change reached the Gateway. Check the work list; it was not sent again.'**
  String get workActionUnknown;

  /// No description provided for @projectRemoveUnknown.
  ///
  /// In en, this message translates to:
  /// **'Not sure the project was removed. Check the list; it was not removed again.'**
  String get projectRemoveUnknown;

  /// No description provided for @projectResourceUnknown.
  ///
  /// In en, this message translates to:
  /// **'Not sure this resource setting reached the Gateway. The current values were read again.'**
  String get projectResourceUnknown;

  /// No description provided for @projectTrustUnknown.
  ///
  /// In en, this message translates to:
  /// **'Not sure the project trust change reached the Gateway. The rules were read again.'**
  String get projectTrustUnknown;

  /// No description provided for @taskStopUnknown.
  ///
  /// In en, this message translates to:
  /// **'Not sure the stop reached the host. Check the task\'s current state; it was not stopped again.'**
  String get taskStopUnknown;

  /// No description provided for @terminalStartUnknown.
  ///
  /// In en, this message translates to:
  /// **'Not sure the terminal started. Check its status; no new terminal was requested.'**
  String get terminalStartUnknown;

  /// No description provided for @terminalStillStarting.
  ///
  /// In en, this message translates to:
  /// **'The terminal is still starting. Check again to see whether it is ready.'**
  String get terminalStillStarting;

  /// No description provided for @potPauseUnknown.
  ///
  /// In en, this message translates to:
  /// **'Not sure the pot paused. Check its current state; it was not paused again.'**
  String get potPauseUnknown;

  /// No description provided for @projectChecksTab.
  ///
  /// In en, this message translates to:
  /// **'Checks'**
  String get projectChecksTab;

  /// No description provided for @projectChecksListGroup.
  ///
  /// In en, this message translates to:
  /// **'Checks after a run'**
  String get projectChecksListGroup;

  /// No description provided for @projectChecksListNote.
  ///
  /// In en, this message translates to:
  /// **'When a run ends successfully, its host runs these commands in the project in this order. A run is verified only when every check exits 0.'**
  String get projectChecksListNote;

  /// No description provided for @projectChecksEmpty.
  ///
  /// In en, this message translates to:
  /// **'No checks yet. Runs are not marked verified until you add one.'**
  String get projectChecksEmpty;

  /// No description provided for @projectChecksAdd.
  ///
  /// In en, this message translates to:
  /// **'Add check'**
  String get projectChecksAdd;

  /// No description provided for @projectChecksAddTitle.
  ///
  /// In en, this message translates to:
  /// **'Add check'**
  String get projectChecksAddTitle;

  /// No description provided for @projectChecksEditTitle.
  ///
  /// In en, this message translates to:
  /// **'Edit check'**
  String get projectChecksEditTitle;

  /// No description provided for @projectChecksName.
  ///
  /// In en, this message translates to:
  /// **'Name'**
  String get projectChecksName;

  /// No description provided for @projectChecksCommand.
  ///
  /// In en, this message translates to:
  /// **'Command'**
  String get projectChecksCommand;

  /// No description provided for @projectChecksCommandHint.
  ///
  /// In en, this message translates to:
  /// **'Run with bash -c in the project folder.'**
  String get projectChecksCommandHint;

  /// No description provided for @projectChecksNameInvalid.
  ///
  /// In en, this message translates to:
  /// **'Enter a name of 1 to {max} characters on one line.'**
  String projectChecksNameInvalid(int max);

  /// No description provided for @projectChecksCommandInvalid.
  ///
  /// In en, this message translates to:
  /// **'Enter a command of 1 to {max} characters.'**
  String projectChecksCommandInvalid(int max);

  /// No description provided for @projectChecksTestNote.
  ///
  /// In en, this message translates to:
  /// **'Test counts show when the runner\'s full summary can be read: cargo test, flutter test, dart test, pytest, go test with -v or -json, and jest.'**
  String get projectChecksTestNote;

  /// No description provided for @projectChecksMoveUp.
  ///
  /// In en, this message translates to:
  /// **'Move up'**
  String get projectChecksMoveUp;

  /// No description provided for @projectChecksMoveDown.
  ///
  /// In en, this message translates to:
  /// **'Move down'**
  String get projectChecksMoveDown;

  /// No description provided for @projectChecksRemove.
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get projectChecksRemove;

  /// No description provided for @projectChecksClear.
  ///
  /// In en, this message translates to:
  /// **'Clear all checks'**
  String get projectChecksClear;

  /// No description provided for @projectChecksMaxNote.
  ///
  /// In en, this message translates to:
  /// **'Up to {max} checks, run in this order.'**
  String projectChecksMaxNote(int max);

  /// No description provided for @projectChecksTimeoutGroup.
  ///
  /// In en, this message translates to:
  /// **'Timeout'**
  String get projectChecksTimeoutGroup;

  /// No description provided for @projectChecksTimeoutLabel.
  ///
  /// In en, this message translates to:
  /// **'Timeout for each check (seconds)'**
  String get projectChecksTimeoutLabel;

  /// No description provided for @projectChecksSeconds.
  ///
  /// In en, this message translates to:
  /// **'seconds'**
  String get projectChecksSeconds;

  /// No description provided for @projectChecksTimeoutHint.
  ///
  /// In en, this message translates to:
  /// **'{min} to {max} seconds. Default: {defaultSeconds} seconds.'**
  String projectChecksTimeoutHint(int min, int max, int defaultSeconds);

  /// No description provided for @projectChecksTimeoutInvalid.
  ///
  /// In en, this message translates to:
  /// **'Enter a whole number from {min} to {max} seconds.'**
  String projectChecksTimeoutInvalid(int min, int max);

  /// No description provided for @projectChecksSave.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get projectChecksSave;

  /// No description provided for @projectChecksSaved.
  ///
  /// In en, this message translates to:
  /// **'Saved'**
  String get projectChecksSaved;

  /// No description provided for @projectChecksSavedToast.
  ///
  /// In en, this message translates to:
  /// **'Checks saved.'**
  String get projectChecksSavedToast;

  /// No description provided for @projectChecksConflict.
  ///
  /// In en, this message translates to:
  /// **'The checks changed on another device and are read again. Your edit is kept; save again to use it.'**
  String get projectChecksConflict;

  /// No description provided for @projectChecksConflictReadFailed.
  ///
  /// In en, this message translates to:
  /// **'The checks changed on another device, but the latest copy could not be read. Try again.'**
  String get projectChecksConflictReadFailed;

  /// No description provided for @projectChecksSaveUnknown.
  ///
  /// In en, this message translates to:
  /// **'Not sure the checks reached the Gateway. Check status to read the current checks again; they were not saved twice.'**
  String get projectChecksSaveUnknown;

  /// No description provided for @projectChecksSaveFailed.
  ///
  /// In en, this message translates to:
  /// **'The checks did not save. Your edit is kept; try again.'**
  String get projectChecksSaveFailed;

  /// No description provided for @projectChecksLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'The checks could not be loaded.'**
  String get projectChecksLoadFailed;

  /// No description provided for @projectChecksNoAccess.
  ///
  /// In en, this message translates to:
  /// **'You don\'t have access to this project\'s checks.'**
  String get projectChecksNoAccess;

  /// No description provided for @projectChecksSaveNoAccess.
  ///
  /// In en, this message translates to:
  /// **'You can\'t change this project\'s checks.'**
  String get projectChecksSaveNoAccess;

  /// No description provided for @projectChecksOffline.
  ///
  /// In en, this message translates to:
  /// **'Checks can be changed when the Gateway is reachable.'**
  String get projectChecksOffline;

  /// No description provided for @documentFrameLabel.
  ///
  /// In en, this message translates to:
  /// **'Document'**
  String get documentFrameLabel;

  /// No description provided for @documentFrameLoading.
  ///
  /// In en, this message translates to:
  /// **'Loading document…'**
  String get documentFrameLoading;

  /// No description provided for @documentFrameRefused.
  ///
  /// In en, this message translates to:
  /// **'The document is not shown here: this browser and server cannot keep it off the network.'**
  String get documentFrameRefused;

  /// No description provided for @documentFrameUnavailable.
  ///
  /// In en, this message translates to:
  /// **'The document could not be loaded. If this keeps happening, the server that serves pirc may need an update.'**
  String get documentFrameUnavailable;

  /// No description provided for @potDomainsGroup.
  ///
  /// In en, this message translates to:
  /// **'Network'**
  String get potDomainsGroup;

  /// No description provided for @potDomainsTitle.
  ///
  /// In en, this message translates to:
  /// **'Domains commands may reach'**
  String get potDomainsTitle;

  /// No description provided for @potDomainsSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Shell commands of all pots and their work'**
  String get potDomainsSubtitle;

  /// No description provided for @potDomainsRowNone.
  ///
  /// In en, this message translates to:
  /// **'None added'**
  String get potDomainsRowNone;

  /// No description provided for @potDomainsRowCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 added} other{{count} added}}'**
  String potDomainsRowCount(int count);

  /// No description provided for @potDomainsBuiltIn.
  ///
  /// In en, this message translates to:
  /// **'Built in for pot work'**
  String get potDomainsBuiltIn;

  /// No description provided for @potDomainsBuiltInCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 domain} other{{count} domains}}'**
  String potDomainsBuiltInCount(int count);

  /// No description provided for @potDomainsBuiltInNote.
  ///
  /// In en, this message translates to:
  /// **'Commands in a pot\'s work reach these. A pot\'s own commands reach none of them, only the domains you add, so add one below if they need it.'**
  String get potDomainsBuiltInNote;

  /// No description provided for @potDomainsAdded.
  ///
  /// In en, this message translates to:
  /// **'Added by you'**
  String get potDomainsAdded;

  /// No description provided for @potDomainsEmpty.
  ///
  /// In en, this message translates to:
  /// **'No domains added'**
  String get potDomainsEmpty;

  /// No description provided for @potDomainsHint.
  ///
  /// In en, this message translates to:
  /// **'example.com or *.example.com'**
  String get potDomainsHint;

  /// No description provided for @potDomainsAdd.
  ///
  /// In en, this message translates to:
  /// **'Add domain'**
  String get potDomainsAdd;

  /// No description provided for @potDomainsRemove.
  ///
  /// In en, this message translates to:
  /// **'Remove {domain}'**
  String potDomainsRemove(String domain);

  /// No description provided for @potDomainsSendNote.
  ///
  /// In en, this message translates to:
  /// **'A pot can also send data to a domain added here.'**
  String get potDomainsSendNote;

  /// No description provided for @potDomainsWhenNote.
  ///
  /// In en, this message translates to:
  /// **'Removing takes effect at once, also for running agents, and closes their open connections. Adding takes effect the next time an agent starts.'**
  String get potDomainsWhenNote;

  /// No description provided for @potDomainsFormNote.
  ///
  /// In en, this message translates to:
  /// **'Port 443 only. *.example.com covers the names under example.com, not example.com itself.'**
  String get potDomainsFormNote;

  /// No description provided for @potDomainsMachineNote.
  ///
  /// In en, this message translates to:
  /// **'A machine\'s own configuration can allow or block more. This page does not show that.'**
  String get potDomainsMachineNote;

  /// No description provided for @potDomainsReadNote.
  ///
  /// In en, this message translates to:
  /// **'This is not “Addresses it may read” in a pot\'s settings, which is for reading web pages.'**
  String get potDomainsReadNote;

  /// No description provided for @potDomainsUrl.
  ///
  /// In en, this message translates to:
  /// **'Enter the domain name only, without https:// or a path.'**
  String get potDomainsUrl;

  /// No description provided for @potDomainsUseHost.
  ///
  /// In en, this message translates to:
  /// **'Use {host}'**
  String potDomainsUseHost(String host);

  /// No description provided for @potDomainsPort.
  ///
  /// In en, this message translates to:
  /// **'Leave out the port. Domains are reached on port 443.'**
  String get potDomainsPort;

  /// No description provided for @potDomainsAddress.
  ///
  /// In en, this message translates to:
  /// **'An IP address cannot be added.'**
  String get potDomainsAddress;

  /// No description provided for @potDomainsLocal.
  ///
  /// In en, this message translates to:
  /// **'localhost and local network names cannot be added.'**
  String get potDomainsLocal;

  /// No description provided for @potDomainsSingleLabel.
  ///
  /// In en, this message translates to:
  /// **'Enter a full domain name, such as example.com.'**
  String get potDomainsSingleLabel;

  /// No description provided for @potDomainsWildcard.
  ///
  /// In en, this message translates to:
  /// **'*. goes only in front of a domain such as example.com.'**
  String get potDomainsWildcard;

  /// No description provided for @potDomainsInvalid.
  ///
  /// In en, this message translates to:
  /// **'That is not a domain name.'**
  String get potDomainsInvalid;

  /// No description provided for @potDomainsDuplicate.
  ///
  /// In en, this message translates to:
  /// **'That domain is already in the list.'**
  String get potDomainsDuplicate;

  /// No description provided for @potDomainsFull.
  ///
  /// In en, this message translates to:
  /// **'The list holds {count} domains at most. Remove one to add another.'**
  String potDomainsFull(int count);

  /// No description provided for @potDomainsConflict.
  ///
  /// In en, this message translates to:
  /// **'The list was changed on another device. This is the current list.'**
  String get potDomainsConflict;

  /// No description provided for @potDomainsSaving.
  ///
  /// In en, this message translates to:
  /// **'Saving'**
  String get potDomainsSaving;

  /// No description provided for @potDomainsOffline.
  ///
  /// In en, this message translates to:
  /// **'Offline. This is the list as last read, and it cannot be changed.'**
  String get potDomainsOffline;

  /// No description provided for @potDomainsNodeOffline.
  ///
  /// In en, this message translates to:
  /// **'{host} is offline. It takes the list when it reconnects, and keeps the one it has until then.'**
  String potDomainsNodeOffline(String host);

  /// No description provided for @potDomainsNodeOutdated.
  ///
  /// In en, this message translates to:
  /// **'{host} runs a version that does not use this list. Update it.'**
  String potDomainsNodeOutdated(String host);

  /// No description provided for @potDomainsNodeUnconfirmed.
  ///
  /// In en, this message translates to:
  /// **'{host} has not confirmed the list.'**
  String potDomainsNodeUnconfirmed(String host);

  /// No description provided for @devicePhoneTitle.
  ///
  /// In en, this message translates to:
  /// **'Pair a phone'**
  String get devicePhoneTitle;

  /// No description provided for @devicePhoneStepOpen.
  ///
  /// In en, this message translates to:
  /// **'Open pirc on the phone. On a new install, tap “{start}”.'**
  String devicePhoneStepOpen(String start);

  /// No description provided for @devicePhoneStepScan.
  ///
  /// In en, this message translates to:
  /// **'Tap “{scan}”, scan this code, then tap “{next}”.'**
  String devicePhoneStepScan(String scan, String next);

  /// No description provided for @devicePhoneStepApprove.
  ///
  /// In en, this message translates to:
  /// **'In the browser that opens, tap “{approve}”. Type the 6-digit code into the app, then tap “{pair}”.'**
  String devicePhoneStepApprove(String approve, String pair);

  /// No description provided for @devicePhoneQr.
  ///
  /// In en, this message translates to:
  /// **'QR code of the Gateway address {address}'**
  String devicePhoneQr(String address);

  /// No description provided for @devicePhoneUnreachable.
  ///
  /// In en, this message translates to:
  /// **'A phone cannot reach {host}: it names the computer you are on. Open this page at the address your phone uses, then scan.'**
  String devicePhoneUnreachable(String host);

  /// No description provided for @devicePhoneNotHttps.
  ///
  /// In en, this message translates to:
  /// **'The phone app needs HTTPS, and this page’s address is HTTP. Open the Gateway at its HTTPS address, then scan.'**
  String get devicePhoneNotHttps;

  /// No description provided for @claudeCodeRun.
  ///
  /// In en, this message translates to:
  /// **'Run Claude Code'**
  String get claudeCodeRun;

  /// No description provided for @claudeCodeRunNote.
  ///
  /// In en, this message translates to:
  /// **'pirc starts the Claude Code you installed and signed in to on a node.'**
  String get claudeCodeRunNote;

  /// No description provided for @claudeCodeTerms.
  ///
  /// In en, this message translates to:
  /// **'Anthropic Commercial Terms'**
  String get claudeCodeTerms;

  /// No description provided for @claudeCodeSwitchLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'The switch could not be read.'**
  String get claudeCodeSwitchLoadFailed;

  /// No description provided for @claudeCodeSaveFailed.
  ///
  /// In en, this message translates to:
  /// **'The change could not be saved.'**
  String get claudeCodeSaveFailed;

  /// No description provided for @switchSaveNoAccess.
  ///
  /// In en, this message translates to:
  /// **'Not saved: the Gateway did not accept this device\'s access. Ask for access again, then try again.'**
  String get switchSaveNoAccess;

  /// No description provided for @switchSaveNoticeChanged.
  ///
  /// In en, this message translates to:
  /// **'Not saved: the notice has changed. Update the app, then switch it on again.'**
  String get switchSaveNoticeChanged;

  /// No description provided for @switchSaveDisk.
  ///
  /// In en, this message translates to:
  /// **'Not saved: the Gateway could not write the setting to its disk. Check its free space and permissions, then try again.'**
  String get switchSaveDisk;

  /// No description provided for @claudeCodeSaveUnknown.
  ///
  /// In en, this message translates to:
  /// **'Not sure the change arrived. The switch shows what the Gateway has now.'**
  String get claudeCodeSaveUnknown;

  /// No description provided for @claudeCodeCheckAgain.
  ///
  /// In en, this message translates to:
  /// **'Check again'**
  String get claudeCodeCheckAgain;

  /// No description provided for @claudeCodeChecking.
  ///
  /// In en, this message translates to:
  /// **'Checking…'**
  String get claudeCodeChecking;

  /// No description provided for @claudeCodeNodeTooOld.
  ///
  /// In en, this message translates to:
  /// **'Update this node'**
  String get claudeCodeNodeTooOld;

  /// No description provided for @claudeCodeNodeUnsupported.
  ///
  /// In en, this message translates to:
  /// **'Not supported on this node'**
  String get claudeCodeNodeUnsupported;

  /// No description provided for @claudeCodeNotInstalled.
  ///
  /// In en, this message translates to:
  /// **'Install Claude Code on this node'**
  String get claudeCodeNotInstalled;

  /// No description provided for @claudeCodeTooOld.
  ///
  /// In en, this message translates to:
  /// **'Update Claude Code on this node'**
  String get claudeCodeTooOld;

  /// No description provided for @claudeCodeNotSignedIn.
  ///
  /// In en, this message translates to:
  /// **'Open a terminal on this node and sign in there'**
  String get claudeCodeNotSignedIn;

  /// No description provided for @claudeCodeReady.
  ///
  /// In en, this message translates to:
  /// **'Ready on this node'**
  String get claudeCodeReady;

  /// No description provided for @claudeCodeStateUnknown.
  ///
  /// In en, this message translates to:
  /// **'Update the app to see this node\'s state'**
  String get claudeCodeStateUnknown;

  /// No description provided for @claudeCodeNodeOffline.
  ///
  /// In en, this message translates to:
  /// **'This node is offline'**
  String get claudeCodeNodeOffline;

  /// No description provided for @claudeCodeCheckFailed.
  ///
  /// In en, this message translates to:
  /// **'This node could not be checked'**
  String get claudeCodeCheckFailed;

  /// No description provided for @claudeCodeOwnModel.
  ///
  /// In en, this message translates to:
  /// **'Its own default model'**
  String get claudeCodeOwnModel;

  /// No description provided for @claudeCodeRunsOn.
  ///
  /// In en, this message translates to:
  /// **'Runs on {node}'**
  String claudeCodeRunsOn(String node);

  /// No description provided for @claudeCodeSwitchedOff.
  ///
  /// In en, this message translates to:
  /// **'Run Claude Code is switched off'**
  String get claudeCodeSwitchedOff;

  /// No description provided for @claudeCodeWorkOnly.
  ///
  /// In en, this message translates to:
  /// **'Claude Code runs Work conversations only'**
  String get claudeCodeWorkOnly;

  /// No description provided for @approvalAsk.
  ///
  /// In en, this message translates to:
  /// **'Ask'**
  String get approvalAsk;

  /// No description provided for @claudeCodeNotice.
  ///
  /// In en, this message translates to:
  /// **'This conversation runs your own Claude Code on {node}. Some pirc tools are not available in it.'**
  String claudeCodeNotice(String node);

  /// No description provided for @claudeCodeAllowTitle.
  ///
  /// In en, this message translates to:
  /// **'Allow this action?'**
  String get claudeCodeAllowTitle;

  /// No description provided for @claudeCodeAllowDangerTitle.
  ///
  /// In en, this message translates to:
  /// **'Allow a potentially dangerous action?'**
  String get claudeCodeAllowDangerTitle;

  /// No description provided for @approvalLabelFileRead.
  ///
  /// In en, this message translates to:
  /// **'File read'**
  String get approvalLabelFileRead;

  /// No description provided for @claudeCodeRunReason.
  ///
  /// In en, this message translates to:
  /// **'Claude Code asks to run a command'**
  String get claudeCodeRunReason;

  /// No description provided for @claudeCodeChangeReason.
  ///
  /// In en, this message translates to:
  /// **'Claude Code asks to change {path}'**
  String claudeCodeChangeReason(String path);

  /// No description provided for @claudeCodeReadReason.
  ///
  /// In en, this message translates to:
  /// **'Claude Code asks to read {path}'**
  String claudeCodeReadReason(String path);

  /// No description provided for @claudeCodeNewSessionTitle.
  ///
  /// In en, this message translates to:
  /// **'Start a new Claude Code session?'**
  String get claudeCodeNewSessionTitle;

  /// No description provided for @claudeCodeNewSessionMessage.
  ///
  /// In en, this message translates to:
  /// **'Claude Code no longer has the transcript of this conversation, so it cannot continue where it left off. The history in pirc stays, but a new session will not remember it.'**
  String get claudeCodeNewSessionMessage;

  /// No description provided for @claudeCodeNoNewSession.
  ///
  /// In en, this message translates to:
  /// **'Claude Code no longer has the transcript of this conversation, and no new session was started.'**
  String get claudeCodeNoNewSession;

  /// No description provided for @claudeCodeKeyUsed.
  ///
  /// In en, this message translates to:
  /// **'This run uses an API key ({source}), and is billed to it rather than to a Claude subscription.'**
  String claudeCodeKeyUsed(String source);

  /// No description provided for @claudeCodeSignedOut.
  ///
  /// In en, this message translates to:
  /// **'Claude Code is not signed in on this node, or its sign-in expired. Open a terminal on the node and sign in there.'**
  String get claudeCodeSignedOut;

  /// No description provided for @claudeCodeBilling.
  ///
  /// In en, this message translates to:
  /// **'Claude Code\'s request was refused for billing.'**
  String get claudeCodeBilling;

  /// No description provided for @claudeCodeNoAnswer.
  ///
  /// In en, this message translates to:
  /// **'Anthropic\'s service did not answer Claude Code.'**
  String get claudeCodeNoAnswer;

  /// No description provided for @claudeCodeRequestFailed.
  ///
  /// In en, this message translates to:
  /// **'Claude Code\'s request failed.'**
  String get claudeCodeRequestFailed;

  /// No description provided for @claudeCodeLimitReached.
  ///
  /// In en, this message translates to:
  /// **'Claude Code\'s usage limit is reached.'**
  String get claudeCodeLimitReached;

  /// No description provided for @claudeCodeLimitClose.
  ///
  /// In en, this message translates to:
  /// **'Claude Code is close to its usage limit.'**
  String get claudeCodeLimitClose;

  /// No description provided for @claudeCodeLimitResets.
  ///
  /// In en, this message translates to:
  /// **'It resets at {time}.'**
  String claudeCodeLimitResets(String time);

  /// No description provided for @claudeCodeUsage.
  ///
  /// In en, this message translates to:
  /// **'Claude Code: {input} input tokens ({cached} from its cache), {output} output tokens.'**
  String claudeCodeUsage(String input, String cached, String output);

  /// No description provided for @claudeCodeUsageCost.
  ///
  /// In en, this message translates to:
  /// **'Its own estimate of the cost so far: {cost}, not a bill.'**
  String claudeCodeUsageCost(String cost);

  /// No description provided for @localQuestionTitle.
  ///
  /// In en, this message translates to:
  /// **'{name} is waiting for you'**
  String localQuestionTitle(String name);

  /// No description provided for @localQuestionBody.
  ///
  /// In en, this message translates to:
  /// **'It needs your answer to go on.'**
  String get localQuestionBody;

  /// No description provided for @localApprovalTitle.
  ///
  /// In en, this message translates to:
  /// **'{pot} asks to use a model'**
  String localApprovalTitle(String pot);

  /// No description provided for @localApprovalBody.
  ///
  /// In en, this message translates to:
  /// **'Open it to review the model and the work it asks for.'**
  String get localApprovalBody;

  /// No description provided for @localEffectApprovalTitle.
  ///
  /// In en, this message translates to:
  /// **'{pot} needs your approval'**
  String localEffectApprovalTitle(String pot);

  /// No description provided for @localEffectApprovalBody.
  ///
  /// In en, this message translates to:
  /// **'Review the exact action it wants to take.'**
  String get localEffectApprovalBody;

  /// No description provided for @localBudgetTitle.
  ///
  /// In en, this message translates to:
  /// **'{pot} asks for more budget'**
  String localBudgetTitle(String pot);

  /// No description provided for @localBudgetBody.
  ///
  /// In en, this message translates to:
  /// **'Open it to approve or deny.'**
  String get localBudgetBody;

  /// No description provided for @localHandoverTitle.
  ///
  /// In en, this message translates to:
  /// **'{pot} proposes a handover'**
  String localHandoverTitle(String pot);

  /// No description provided for @localHandoverBody.
  ///
  /// In en, this message translates to:
  /// **'Open the thread to review it.'**
  String get localHandoverBody;

  /// No description provided for @localMissedRunTitle.
  ///
  /// In en, this message translates to:
  /// **'{schedule} was missed'**
  String localMissedRunTitle(String schedule);

  /// No description provided for @localMissedRunBody.
  ///
  /// In en, this message translates to:
  /// **'Allow it to run it now, or dismiss it.'**
  String get localMissedRunBody;

  /// No description provided for @localNotificationsNotAsked.
  ///
  /// In en, this message translates to:
  /// **'pirc may not show notifications yet'**
  String get localNotificationsNotAsked;

  /// No description provided for @localNotificationsDenied.
  ///
  /// In en, this message translates to:
  /// **'macOS does not allow pirc to show notifications'**
  String get localNotificationsDenied;

  /// No description provided for @localNotificationsDeniedNote.
  ///
  /// In en, this message translates to:
  /// **'To allow them, open System Settings, choose Notifications, then pirc.'**
  String get localNotificationsDeniedNote;

  /// No description provided for @localCategoryNeedsYouNote.
  ///
  /// In en, this message translates to:
  /// **'Questions, approvals, budget requests and handovers'**
  String get localCategoryNeedsYouNote;

  /// No description provided for @localCategoryMissedRuns.
  ///
  /// In en, this message translates to:
  /// **'Missed schedule runs'**
  String get localCategoryMissedRuns;

  /// No description provided for @localCategoryMissedRunsNote.
  ///
  /// In en, this message translates to:
  /// **'A scheduled run that waits for you to run or dismiss it'**
  String get localCategoryMissedRunsNote;

  /// No description provided for @localNotificationsNote.
  ///
  /// In en, this message translates to:
  /// **'pirc notifies you here while it is open and its window is not in front. These choices stay on this Mac.'**
  String get localNotificationsNote;

  /// No description provided for @pushTargetsElsewhere.
  ///
  /// In en, this message translates to:
  /// **'Push to phones and browsers'**
  String get pushTargetsElsewhere;

  /// No description provided for @pushNoneElsewhere.
  ///
  /// In en, this message translates to:
  /// **'No phone or browser receives push notifications.'**
  String get pushNoneElsewhere;

  /// No description provided for @diagnosticsTitle.
  ///
  /// In en, this message translates to:
  /// **'Diagnostics'**
  String get diagnosticsTitle;

  /// No description provided for @diagnosticsExport.
  ///
  /// In en, this message translates to:
  /// **'Export diagnostics'**
  String get diagnosticsExport;

  /// No description provided for @diagnosticsClear.
  ///
  /// In en, this message translates to:
  /// **'Clear'**
  String get diagnosticsClear;

  /// No description provided for @diagnosticsClearTitle.
  ///
  /// In en, this message translates to:
  /// **'Clear diagnostics?'**
  String get diagnosticsClearTitle;

  /// No description provided for @diagnosticsClearBody.
  ///
  /// In en, this message translates to:
  /// **'The events recorded on this device are deleted. Nothing else changes.'**
  String get diagnosticsClearBody;

  /// No description provided for @diagnosticsNote.
  ///
  /// In en, this message translates to:
  /// **'The last 7 days of connections, failed or slow requests, commands and app errors, with times, IDs, codes and versions. No messages, drafts, file names or contents, addresses, account names or passwords. It stays on this device, and nothing is sent.'**
  String get diagnosticsNote;

  /// No description provided for @diagnosticsEmpty.
  ///
  /// In en, this message translates to:
  /// **'Nothing recorded yet.'**
  String get diagnosticsEmpty;

  /// No description provided for @diagnosticsExportFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not save the file.'**
  String get diagnosticsExportFailed;

  /// No description provided for @diagnosticsSaved.
  ///
  /// In en, this message translates to:
  /// **'Saved {name}'**
  String diagnosticsSaved(String name);

  /// No description provided for @errorWithSentence.
  ///
  /// In en, this message translates to:
  /// **'{words} ({sentence})'**
  String errorWithSentence(String words, String sentence);

  /// No description provided for @errorByCode.
  ///
  /// In en, this message translates to:
  /// **'{code, select, budget_unlimited{This limit is off now, so there is nothing to raise. Deny the request to close it.} other{{message}}}'**
  String errorByCode(String code, String message);

  /// No description provided for @errorPictureSize.
  ///
  /// In en, this message translates to:
  /// **'A picture is at most {value} px on either side'**
  String errorPictureSize(String value);

  /// No description provided for @errorPromptLong.
  ///
  /// In en, this message translates to:
  /// **'A prompt holds at most {value} characters'**
  String errorPromptLong(String value);

  /// No description provided for @errorEndpointKey.
  ///
  /// In en, this message translates to:
  /// **'The endpoint rejected the API key (HTTP {value})'**
  String errorEndpointKey(String value);

  /// No description provided for @errorEndpointStatus.
  ///
  /// In en, this message translates to:
  /// **'The endpoint returned HTTP {value} when listing models.'**
  String errorEndpointStatus(String value);

  /// No description provided for @errorDevicesMax.
  ///
  /// In en, this message translates to:
  /// **'At most {value} devices can be paired; revoke one first'**
  String errorDevicesMax(String value);

  /// No description provided for @errorSchedulesMax.
  ///
  /// In en, this message translates to:
  /// **'At most {value} schedules'**
  String errorSchedulesMax(String value);

  /// No description provided for @errorMemoryProposals.
  ///
  /// In en, this message translates to:
  /// **'{value} proposals are already waiting'**
  String errorMemoryProposals(String value);

  /// No description provided for @errorWorksMax.
  ///
  /// In en, this message translates to:
  /// **'You already run {value} works at once'**
  String errorWorksMax(String value);

  /// No description provided for @errorMemoryBudget.
  ///
  /// In en, this message translates to:
  /// **'The pot\'s memory would be over its budget of {value} characters'**
  String errorMemoryBudget(String value);

  /// No description provided for @errorScheduleProposals.
  ///
  /// In en, this message translates to:
  /// **'{value} schedule proposals already wait for the user\'s approval'**
  String errorScheduleProposals(String value);

  /// No description provided for @errorByReason.
  ///
  /// In en, this message translates to:
  /// **'{reason, select, other{{message}}}'**
  String errorByReason(String reason, String message);

  /// No description provided for @requestIdLabel.
  ///
  /// In en, this message translates to:
  /// **'ID {id}'**
  String requestIdLabel(String id);

  /// No description provided for @antigravityRun.
  ///
  /// In en, this message translates to:
  /// **'Run Antigravity'**
  String get antigravityRun;

  /// No description provided for @antigravityRunNote.
  ///
  /// In en, this message translates to:
  /// **'pirc starts the Antigravity CLI you installed and signed in to on a node.'**
  String get antigravityRunNote;

  /// No description provided for @antigravityTerms.
  ///
  /// In en, this message translates to:
  /// **'Antigravity Additional Terms'**
  String get antigravityTerms;

  /// No description provided for @antigravityRiskTitle.
  ///
  /// In en, this message translates to:
  /// **'Before you turn this on'**
  String get antigravityRiskTitle;

  /// No description provided for @antigravityRisk.
  ///
  /// In en, this message translates to:
  /// **'Google’s terms permit this use, but some users report that their Antigravity access was suspended, possibly by mistake. Google’s forum support cannot see the reason or speed up an appeal. Under the terms, a suspension affects Antigravity only, not your Google account.'**
  String get antigravityRisk;

  /// No description provided for @antigravityAccept.
  ///
  /// In en, this message translates to:
  /// **'I understand and accept this risk'**
  String get antigravityAccept;

  /// No description provided for @antigravityTurnOn.
  ///
  /// In en, this message translates to:
  /// **'Turn on'**
  String get antigravityTurnOn;

  /// No description provided for @antigravityUpdateApp.
  ///
  /// In en, this message translates to:
  /// **'Update the app to switch this on.'**
  String get antigravityUpdateApp;

  /// No description provided for @antigravityNotInstalled.
  ///
  /// In en, this message translates to:
  /// **'Install the Antigravity CLI on this node'**
  String get antigravityNotInstalled;

  /// No description provided for @antigravityTooOld.
  ///
  /// In en, this message translates to:
  /// **'Update the Antigravity CLI on this node'**
  String get antigravityTooOld;

  /// No description provided for @antigravityNotSignedIn.
  ///
  /// In en, this message translates to:
  /// **'Not signed in on this node'**
  String get antigravityNotSignedIn;

  /// No description provided for @antigravityCouldNotCheck.
  ///
  /// In en, this message translates to:
  /// **'The sign-in could not be checked. Try again later.'**
  String get antigravityCouldNotCheck;

  /// No description provided for @antigravitySignInOn.
  ///
  /// In en, this message translates to:
  /// **'To sign in, run this in a terminal on {node}. If the node runs in a container, run it inside the container.'**
  String antigravitySignInOn(String node);

  /// No description provided for @errorProjectsMax.
  ///
  /// In en, this message translates to:
  /// **'This host has the most projects it can have, {value}. Remove one that you no longer use first'**
  String errorProjectsMax(String value);

  /// No description provided for @antigravitySignInAs.
  ///
  /// In en, this message translates to:
  /// **'To sign in, run this in a terminal on {node} as the account {account}. If the node runs in a container, run it inside the container.'**
  String antigravitySignInAs(String node, String account);

  /// No description provided for @antigravitySwitchedOff.
  ///
  /// In en, this message translates to:
  /// **'Run Antigravity is switched off'**
  String get antigravitySwitchedOff;

  /// No description provided for @antigravityWorkOnly.
  ///
  /// In en, this message translates to:
  /// **'Antigravity runs Work conversations only'**
  String get antigravityWorkOnly;

  /// No description provided for @antigravityConversationNotice.
  ///
  /// In en, this message translates to:
  /// **'This conversation runs your own Antigravity CLI on {node}. Some pirc tools are not available in it.'**
  String antigravityConversationNotice(String node);

  /// No description provided for @approvalLabelWebSearch.
  ///
  /// In en, this message translates to:
  /// **'Web search'**
  String get approvalLabelWebSearch;

  /// No description provided for @approvalLabelTask.
  ///
  /// In en, this message translates to:
  /// **'Background task'**
  String get approvalLabelTask;

  /// No description provided for @approvalLabelPlan.
  ///
  /// In en, this message translates to:
  /// **'Plan'**
  String get approvalLabelPlan;

  /// No description provided for @antigravityRunReason.
  ///
  /// In en, this message translates to:
  /// **'Antigravity asks to run a command'**
  String get antigravityRunReason;

  /// No description provided for @antigravityChangeReason.
  ///
  /// In en, this message translates to:
  /// **'Antigravity asks to change {path}'**
  String antigravityChangeReason(String path);

  /// No description provided for @antigravityChangeFileReason.
  ///
  /// In en, this message translates to:
  /// **'Antigravity asks to change a file'**
  String get antigravityChangeFileReason;

  /// No description provided for @antigravityReadReason.
  ///
  /// In en, this message translates to:
  /// **'Antigravity asks to read a file'**
  String get antigravityReadReason;

  /// No description provided for @antigravitySearchReason.
  ///
  /// In en, this message translates to:
  /// **'Antigravity asks to search the web'**
  String get antigravitySearchReason;

  /// No description provided for @antigravityTaskReason.
  ///
  /// In en, this message translates to:
  /// **'Antigravity asks to control a command it started'**
  String get antigravityTaskReason;

  /// No description provided for @antigravityPlanReason.
  ///
  /// In en, this message translates to:
  /// **'Antigravity asks to update its plan'**
  String get antigravityPlanReason;

  /// No description provided for @antigravityNewSessionTitle.
  ///
  /// In en, this message translates to:
  /// **'Start a new Antigravity session?'**
  String get antigravityNewSessionTitle;

  /// No description provided for @antigravityNewSessionMessage.
  ///
  /// In en, this message translates to:
  /// **'Antigravity no longer has the transcript of this conversation, so it cannot continue where it left off. The history in pirc stays, but a new session will not remember it.'**
  String get antigravityNewSessionMessage;

  /// No description provided for @antigravityNoNewSession.
  ///
  /// In en, this message translates to:
  /// **'Antigravity no longer has the transcript of this conversation, and no new session was started.'**
  String get antigravityNoNewSession;

  /// No description provided for @antigravitySignedOut.
  ///
  /// In en, this message translates to:
  /// **'Antigravity is not signed in on this node, or its sign-in expired. Sign in in a terminal on the node: {command}'**
  String antigravitySignedOut(String command);

  /// No description provided for @antigravityEndedCommand.
  ///
  /// In en, this message translates to:
  /// **'pirc ended a command Antigravity left running: it keeps none between messages.'**
  String get antigravityEndedCommand;

  /// No description provided for @antigravityCutOff.
  ///
  /// In en, this message translates to:
  /// **'Antigravity’s answer was cut off at its limit.'**
  String get antigravityCutOff;

  /// No description provided for @antigravityRefused.
  ///
  /// In en, this message translates to:
  /// **'pirc refused Antigravity’s {name}: {why}.'**
  String antigravityRefused(String name, String why);

  /// No description provided for @antigravityRefusedSettings.
  ///
  /// In en, this message translates to:
  /// **'it would change settings Antigravity loads without asking'**
  String get antigravityRefusedSettings;

  /// No description provided for @antigravityRefusedUnoffered.
  ///
  /// In en, this message translates to:
  /// **'Antigravity conversations do not offer it'**
  String get antigravityRefusedUnoffered;

  /// No description provided for @antigravityRefusedMode.
  ///
  /// In en, this message translates to:
  /// **'this workspace’s mode does not allow it'**
  String get antigravityRefusedMode;

  /// No description provided for @antigravityUsage.
  ///
  /// In en, this message translates to:
  /// **'Antigravity: {input} input tokens ({cached} from its cache), {output} output tokens.'**
  String antigravityUsage(String input, String cached, String output);

  /// Title of the sheet a tap on a link in a message opens.
  ///
  /// In en, this message translates to:
  /// **'Open this link?'**
  String get linkOpenTitle;

  /// Opens the address in the browser.
  ///
  /// In en, this message translates to:
  /// **'Open'**
  String get linkOpen;

  /// Copies the address of a link.
  ///
  /// In en, this message translates to:
  /// **'Copy address'**
  String get linkCopy;

  /// Title for a link to an address the app does not open from a message.
  ///
  /// In en, this message translates to:
  /// **'This link cannot be opened here'**
  String get linkRefusedTitle;

  /// Shown for a site name with letters outside a to z.
  ///
  /// In en, this message translates to:
  /// **'This address has letters that can look like others. Open it only if you know the site.'**
  String get linkLookalike;

  /// Shown when no browser could be opened.
  ///
  /// In en, this message translates to:
  /// **'The browser did not open. You can copy the address.'**
  String get linkFailed;

  /// No description provided for @settingsData.
  ///
  /// In en, this message translates to:
  /// **'Data'**
  String get settingsData;

  /// No description provided for @trashTitle.
  ///
  /// In en, this message translates to:
  /// **'Trash'**
  String get trashTitle;

  /// No description provided for @trashNote.
  ///
  /// In en, this message translates to:
  /// **'What you delete stays here for {days} days and does nothing meanwhile. After that it is removed for good.'**
  String trashNote(int days);

  /// No description provided for @trashNothing.
  ///
  /// In en, this message translates to:
  /// **'The trash is empty'**
  String get trashNothing;

  /// No description provided for @trashNothingNote.
  ///
  /// In en, this message translates to:
  /// **'Work, pots and groups that you delete can be brought back from here for {days} days.'**
  String trashNothingNote(int days);

  /// No description provided for @trashKindWork.
  ///
  /// In en, this message translates to:
  /// **'Work'**
  String get trashKindWork;

  /// No description provided for @trashKindPot.
  ///
  /// In en, this message translates to:
  /// **'Pot'**
  String get trashKindPot;

  /// No description provided for @trashKindGroup.
  ///
  /// In en, this message translates to:
  /// **'Group'**
  String get trashKindGroup;

  /// No description provided for @trashGoes.
  ///
  /// In en, this message translates to:
  /// **'removed on {date}'**
  String trashGoes(String date);

  /// No description provided for @trashWaiting.
  ///
  /// In en, this message translates to:
  /// **'Being removed. Waiting for the host {host}'**
  String trashWaiting(String host);

  /// No description provided for @trashWaitingHost.
  ///
  /// In en, this message translates to:
  /// **'Being removed. Waiting for the host'**
  String get trashWaitingHost;

  /// No description provided for @trashRemoving.
  ///
  /// In en, this message translates to:
  /// **'Being removed'**
  String get trashRemoving;

  /// No description provided for @trashFolderKept.
  ///
  /// In en, this message translates to:
  /// **'Its host could not delete the folder'**
  String get trashFolderKept;

  /// No description provided for @trashProblem.
  ///
  /// In en, this message translates to:
  /// **'Its host could not remove it yet; pirc tries again'**
  String get trashProblem;

  /// No description provided for @trashKeepFolder.
  ///
  /// In en, this message translates to:
  /// **'Keep the folder'**
  String get trashKeepFolder;

  /// No description provided for @trashRestore.
  ///
  /// In en, this message translates to:
  /// **'Restore'**
  String get trashRestore;

  /// No description provided for @trashRestoreNamed.
  ///
  /// In en, this message translates to:
  /// **'Restore {name}'**
  String trashRestoreNamed(String name);

  /// No description provided for @trashDeleteNamed.
  ///
  /// In en, this message translates to:
  /// **'Delete {name} now'**
  String trashDeleteNamed(String name);

  /// No description provided for @trashDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete now'**
  String get trashDelete;

  /// No description provided for @trashDeleteTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete {name} for good?'**
  String trashDeleteTitle(String name);

  /// No description provided for @trashDeleteWorkBody.
  ///
  /// In en, this message translates to:
  /// **'Its conversation is removed for good. This cannot be undone.'**
  String get trashDeleteWorkBody;

  /// No description provided for @trashDeletePotBody.
  ///
  /// In en, this message translates to:
  /// **'Its conversation, memory, personality and settings are removed for good. This cannot be undone.'**
  String get trashDeletePotBody;

  /// No description provided for @trashDeleteGroupBody.
  ///
  /// In en, this message translates to:
  /// **'Its messages are removed for good. This cannot be undone.'**
  String get trashDeleteGroupBody;

  /// No description provided for @trashEmpty.
  ///
  /// In en, this message translates to:
  /// **'Empty the trash'**
  String get trashEmpty;

  /// No description provided for @trashEmptyTitle.
  ///
  /// In en, this message translates to:
  /// **'Empty the trash?'**
  String get trashEmptyTitle;

  /// No description provided for @trashEmptyBody.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, one{1 item is} other{{count} items are}} removed for good. This cannot be undone.'**
  String trashEmptyBody(int count);

  /// No description provided for @trashEmptyFolders.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, one{The folder of 1 work goes} other{The folders of {count} works go}} too, as you chose.'**
  String trashEmptyFolders(int count);

  /// No description provided for @trashEmptyAction.
  ///
  /// In en, this message translates to:
  /// **'Empty'**
  String get trashEmptyAction;

  /// No description provided for @trashMoved.
  ///
  /// In en, this message translates to:
  /// **'{name} is in the trash'**
  String trashMoved(String name);

  /// No description provided for @trashRestored.
  ///
  /// In en, this message translates to:
  /// **'{name} is back'**
  String trashRestored(String name);

  /// No description provided for @trashRestoredPot.
  ///
  /// In en, this message translates to:
  /// **'{name} is back and paused'**
  String trashRestoredPot(String name);

  /// No description provided for @trashUnknown.
  ///
  /// In en, this message translates to:
  /// **'Not sure this reached the Gateway. Check the trash; it was not sent again.'**
  String get trashUnknown;

  /// No description provided for @trashFolderToo.
  ///
  /// In en, this message translates to:
  /// **'Delete its folder too'**
  String get trashFolderToo;

  /// No description provided for @trashFolderNote.
  ///
  /// In en, this message translates to:
  /// **'The folder goes when the work is removed for good. Otherwise it stays.'**
  String get trashFolderNote;

  /// No description provided for @deleteWorkTrashBody.
  ///
  /// In en, this message translates to:
  /// **'It stops at once. You can bring it back from the trash for 30 days.'**
  String get deleteWorkTrashBody;

  /// No description provided for @deleteWorkTrashRunBody.
  ///
  /// In en, this message translates to:
  /// **'It stops at once, with the scheduled run in it. The task goes on. You can bring it back from the trash for 30 days.'**
  String get deleteWorkTrashRunBody;

  /// No description provided for @groupDeleteTrashBody.
  ///
  /// In en, this message translates to:
  /// **'Its replies and waiting messages stop at once. You can bring it back with its messages from the trash for 30 days. The member pots and their works stay.'**
  String get groupDeleteTrashBody;

  /// No description provided for @retireDeleteTrashNote.
  ///
  /// In en, this message translates to:
  /// **'Delete: it stops at once and stays in the trash for 30 days, with its personality, memory and settings.'**
  String get retireDeleteTrashNote;

  /// No description provided for @retireDeleteTrashBody.
  ///
  /// In en, this message translates to:
  /// **'It stops at once. You can bring it back from the trash for 30 days; what you hand over stays with its new owner. Type {name} to confirm.'**
  String retireDeleteTrashBody(String name);

  /// No description provided for @retireItemToTrash.
  ///
  /// In en, this message translates to:
  /// **'goes to the trash with it'**
  String get retireItemToTrash;

  /// No description provided for @retireStopsToTrash.
  ///
  /// In en, this message translates to:
  /// **'{name} stops at once and goes to the trash'**
  String retireStopsToTrash(String name);

  /// No description provided for @retireKeptInTrash.
  ///
  /// In en, this message translates to:
  /// **'Its conversation, memory, personality and settings, for {days} days in the trash'**
  String retireKeptInTrash(String days);

  /// No description provided for @retireKeepsGroupMessages.
  ///
  /// In en, this message translates to:
  /// **'Its activity and its messages in groups, with its name and look, until your retention removes them'**
  String get retireKeepsGroupMessages;

  /// No description provided for @activityKindDeletion.
  ///
  /// In en, this message translates to:
  /// **'Deletion'**
  String get activityKindDeletion;

  /// No description provided for @activityOnDevice.
  ///
  /// In en, this message translates to:
  /// **'On {device}'**
  String activityOnDevice(String device);

  /// No description provided for @activitySayMovedToTrash.
  ///
  /// In en, this message translates to:
  /// **'{what, select, work{Moved the work “{name}” to the trash} pot{Moved the pot “{name}” to the trash} group{Moved the group “{name}” to the trash} other{Moved “{name}” to the trash}}'**
  String activitySayMovedToTrash(String what, String name);

  /// No description provided for @activitySayBroughtBack.
  ///
  /// In en, this message translates to:
  /// **'{what, select, work{Brought back the work “{name}”} pot{Brought back the pot “{name}”} group{Brought back the group “{name}”} other{Brought back “{name}”}}'**
  String activitySayBroughtBack(String what, String name);

  /// No description provided for @activitySayRemovedForGood.
  ///
  /// In en, this message translates to:
  /// **'{what, select, work{Removed a work from the trash for good} pot{Removed a pot from the trash for good} group{Removed a group from the trash for good} other{Removed something from the trash for good}}'**
  String activitySayRemovedForGood(String what);

  /// No description provided for @activitySayRemovedByTime.
  ///
  /// In en, this message translates to:
  /// **'{what, select, work{Removed a work whose time in the trash was over} pot{Removed a pot whose time in the trash was over} group{Removed a group whose time in the trash was over} other{Removed something whose time in the trash was over}}'**
  String activitySayRemovedByTime(String what);

  /// No description provided for @filesPageTitle.
  ///
  /// In en, this message translates to:
  /// **'Files'**
  String get filesPageTitle;

  /// No description provided for @filesShowAll.
  ///
  /// In en, this message translates to:
  /// **'Show files'**
  String get filesShowAll;

  /// No description provided for @filesSpace.
  ///
  /// In en, this message translates to:
  /// **'Space for files in Chat'**
  String get filesSpace;

  /// No description provided for @filesSpaceUsed.
  ///
  /// In en, this message translates to:
  /// **'{used} of {max} used'**
  String filesSpaceUsed(String used, String max);

  /// No description provided for @filesSpaceTrash.
  ///
  /// In en, this message translates to:
  /// **'{size} of it is in the trash'**
  String filesSpaceTrash(String size);

  /// No description provided for @filesSpaceMax.
  ///
  /// In en, this message translates to:
  /// **'At most'**
  String get filesSpaceMax;

  /// No description provided for @filesSpaceLevel.
  ///
  /// In en, this message translates to:
  /// **'More than {percent}% of the space for files in Chat is used'**
  String filesSpaceLevel(int percent);

  /// No description provided for @filesSpaceNothingRemoved.
  ///
  /// In en, this message translates to:
  /// **'Nothing is removed by itself. When the space is used up, new files are refused.'**
  String get filesSpaceNothingRemoved;

  /// No description provided for @filesSpaceFull.
  ///
  /// In en, this message translates to:
  /// **'The space is used up, so new files are refused. Delete files you no longer need, or allow more.'**
  String get filesSpaceFull;

  /// No description provided for @filesSearch.
  ///
  /// In en, this message translates to:
  /// **'Search by name'**
  String get filesSearch;

  /// No description provided for @filesPlace.
  ///
  /// In en, this message translates to:
  /// **'Where'**
  String get filesPlace;

  /// No description provided for @filesAllChats.
  ///
  /// In en, this message translates to:
  /// **'All chats'**
  String get filesAllChats;

  /// No description provided for @filesOneChat.
  ///
  /// In en, this message translates to:
  /// **'One chat'**
  String get filesOneChat;

  /// No description provided for @filesInChat.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, one{1 file} other{{count} files}} · {size}'**
  String filesInChat(int count, String size);

  /// No description provided for @filesWorkOn.
  ///
  /// In en, this message translates to:
  /// **'Work on {host}'**
  String filesWorkOn(String host);

  /// No description provided for @filesWorkNote.
  ///
  /// In en, this message translates to:
  /// **'Files of Work stay on their host and are deleted with their conversation.'**
  String get filesWorkNote;

  /// No description provided for @filesKind.
  ///
  /// In en, this message translates to:
  /// **'Kind'**
  String get filesKind;

  /// No description provided for @filesKindAll.
  ///
  /// In en, this message translates to:
  /// **'All kinds'**
  String get filesKindAll;

  /// No description provided for @filesKindImage.
  ///
  /// In en, this message translates to:
  /// **'Pictures'**
  String get filesKindImage;

  /// No description provided for @filesKindVideo.
  ///
  /// In en, this message translates to:
  /// **'Videos'**
  String get filesKindVideo;

  /// No description provided for @filesKindAudio.
  ///
  /// In en, this message translates to:
  /// **'Audio'**
  String get filesKindAudio;

  /// No description provided for @filesKindOther.
  ///
  /// In en, this message translates to:
  /// **'Documents and others'**
  String get filesKindOther;

  /// No description provided for @filesOrder.
  ///
  /// In en, this message translates to:
  /// **'Order'**
  String get filesOrder;

  /// No description provided for @filesOrderNewest.
  ///
  /// In en, this message translates to:
  /// **'Newest first'**
  String get filesOrderNewest;

  /// No description provided for @filesOrderLargest.
  ///
  /// In en, this message translates to:
  /// **'Largest first'**
  String get filesOrderLargest;

  /// No description provided for @filesMore.
  ///
  /// In en, this message translates to:
  /// **'Show more'**
  String get filesMore;

  /// No description provided for @filesNone.
  ///
  /// In en, this message translates to:
  /// **'No files yet'**
  String get filesNone;

  /// No description provided for @filesNoneFound.
  ///
  /// In en, this message translates to:
  /// **'No file matches'**
  String get filesNoneFound;

  /// No description provided for @fileMenu.
  ///
  /// In en, this message translates to:
  /// **'More for {name}'**
  String fileMenu(String name);

  /// No description provided for @fileShowMessage.
  ///
  /// In en, this message translates to:
  /// **'Go to message'**
  String get fileShowMessage;

  /// No description provided for @fileShowWork.
  ///
  /// In en, this message translates to:
  /// **'Open conversation'**
  String get fileShowWork;

  /// No description provided for @fileDeleteTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete {name}?'**
  String fileDeleteTitle(String name);

  /// No description provided for @fileDeleteBody.
  ///
  /// In en, this message translates to:
  /// **'Its content is removed and cannot be brought back. The message keeps its name. A copy that a pot was given stays in that pot\'s folder.'**
  String get fileDeleteBody;

  /// No description provided for @fileDeletedNamed.
  ///
  /// In en, this message translates to:
  /// **'{name} was deleted'**
  String fileDeletedNamed(String name);

  /// No description provided for @messageNotFound.
  ///
  /// In en, this message translates to:
  /// **'That message is no longer here'**
  String get messageNotFound;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'zh'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'zh':
      return AppLocalizationsZh();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
