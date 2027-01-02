// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Chinese (`zh`).
class AppLocalizationsZh extends AppLocalizations {
  AppLocalizationsZh([String locale = 'zh']) : super(locale);

  @override
  String get appTitle => 'pirc';

  @override
  String get tabChat => '聊天';

  @override
  String get tabWork => '工作';

  @override
  String get tabActivity => '動態';

  @override
  String get tabCalendar => '行事曆';

  @override
  String get settings => '設定';

  @override
  String get back => '返回';

  @override
  String get potCropTitle => '調整圖片';

  @override
  String get potCropHint => '拖曳移動 · 雙指或滾輪縮放';

  @override
  String get potCropHintDragging => '放開就好';

  @override
  String get potCropCanvasLabel => '拖曳移動，滾輪或下方滑桿縮放';

  @override
  String get potCropZoom => '縮放';

  @override
  String get potCropBrightness => '亮度';

  @override
  String get potCropPreview => '預覽';

  @override
  String get potCropPreviewList => '48 · 列表';

  @override
  String get potCropPreviewDark => '深色';

  @override
  String get potCropReset => '重設';

  @override
  String get potCropChange => '換一張圖片';

  @override
  String get potCropErrorTitle => '無法使用這張圖片';

  @override
  String get potCropPickFailed => '無法開啟檔案選擇器。';

  @override
  String get potCropPictureNotRead => '無法讀取這張圖片。';

  @override
  String get potCropPictureTooLarge => '這張圖片太大。';

  @override
  String get potCropPictureUnsupported => '請選擇 PNG、JPEG 或 WebP 圖片。';

  @override
  String get emptyChat => '還沒有 pot 或群組';

  @override
  String get chatOnline => '已連線';

  @override
  String get chatNewTooltip => '新增 pots 或群組';

  @override
  String get searchChat => '搜尋 pots、群組與訊息';

  @override
  String get searchClear => '清除搜尋';

  @override
  String get chatFilterUnread => '未讀';

  @override
  String get chatFilterPots => 'pots';

  @override
  String get chatFilterGroups => '群組';

  @override
  String get chatEmptyFilter => '這裡沒有對話。';

  @override
  String get chatNoMessages => '還沒有訊息';

  @override
  String get chatAuthorYou => '你';

  @override
  String chatPreviewBy(String name, String message) {
    return '$name：$message';
  }

  @override
  String groupMemberCount(int count) {
    return '$count 人';
  }

  @override
  String get potPaused => '已暫停';

  @override
  String get potWorking => '工作中';

  @override
  String get potUnavailable => '無法工作';

  @override
  String get chatDeletedPot => '已刪除';

  @override
  String get chatCleanupPending => '等主機清理中';

  @override
  String get chatNewPot => '新增 pots';

  @override
  String get chatNewGroup => '建立群組';

  @override
  String get newSheetTitle => '新增';

  @override
  String get newSheetNote => '新對話（工作）在「工作」分頁右上';

  @override
  String get newPotDetail => '設定名字、頭像、個性和負責的事';

  @override
  String get newGroupDetail => '拉幾個 pots 一起討論，指定一位主持';

  @override
  String get newGroupNeedsTwo => '先建立至少兩個 pots';

  @override
  String approvalSheetTitle(String pot, String model) {
    return '$pot想用 $model';
  }

  @override
  String get approvalRowWork => '工作';

  @override
  String get approvalRowModel => '模型';

  @override
  String get approvalRowInstruction => '工作指令';

  @override
  String get approvalExpandInstruction => '請先展開指令，再允許開始工作。';

  @override
  String get approvalInstructionUnavailable => '無法查看指令。請先取得新的核准，再允許開始工作。';

  @override
  String get approvalExpired => '核准已失效';

  @override
  String get approvalRowWhy => '為什麼';

  @override
  String get approvalRowBudget => '額度';

  @override
  String get approvalNotStarted => '還沒開始';

  @override
  String approvalEstimate(String cost, String pot, String left) {
    return '預估 $cost · $pot本月還剩 $left';
  }

  @override
  String approvalEstimateNoLimit(String cost) {
    return '預估 $cost · 沒有金額上限';
  }

  @override
  String approvalNote(String model, String pot) {
    return '你把 $model 設成「先問你」。允許只對這一次有效；想不再被問，到$pot的設定改成「直接用」。';
  }

  @override
  String get deny => '拒絕';

  @override
  String get denyWithReason => '拒絕並說明原因';

  @override
  String get allowOnce => '允許這一次';

  @override
  String denyReasonHint(String pot) {
    return '告訴$pot為什麼，例如「先用 Sonnet 再比對一次，把不一致的地方列給我」';
  }

  @override
  String get denyAndSend => '拒絕並送出原因';

  @override
  String get answered => '已回覆';

  @override
  String get answeredAllowedOnce => '已允許這一次';

  @override
  String get answeredUsed => '已允許這一次（已使用）';

  @override
  String get answeredDenied => '已拒絕';

  @override
  String get answeredDismissed => '已略過';

  @override
  String answeredDeniedWithReason(String reason) {
    return '已拒絕：$reason';
  }

  @override
  String budgetSheetTitle(String pot) {
    return '$pot想要更多額度';
  }

  @override
  String get budgetRowAsk => '申請';

  @override
  String budgetMoreMoney(String amount) {
    return '本月多 $amount';
  }

  @override
  String budgetMoreTokens(String tokens) {
    return '今天多 $tokens token';
  }

  @override
  String budgetLeftMoney(String amount) {
    return '本月還剩 $amount';
  }

  @override
  String budgetLeftTokens(String tokens) {
    return '今天還剩 $tokens token';
  }

  @override
  String get budgetDismiss => '略過這個申請';

  @override
  String budgetNote(String pot) {
    return '核准只會提高$pot這一期的上限。';
  }

  @override
  String get approve => '核准';

  @override
  String get approveOtherAmount => '核准其他數量';

  @override
  String get approveThisAmount => '核准這個數量';

  @override
  String get budgetAmountMoneyHint => '金額（美元）';

  @override
  String get budgetAmountTokensHint => 'token 數';

  @override
  String get answeredApproved => '已核准';

  @override
  String answeredApprovedAmount(String amount) {
    return '已核准 $amount';
  }

  @override
  String get emptyWork => '還沒有工作階段';

  @override
  String get emptyActivity => '還沒有動態';

  @override
  String get emptyCalendar => '沒有排程';

  @override
  String get nothingOpen => '選取項目以開啟';

  @override
  String get language => '語言';

  @override
  String get languageSystem => '跟隨系統';

  @override
  String get languageEnglish => 'English';

  @override
  String get languageTraditionalChinese => '繁體中文';

  @override
  String get languageLoading => '正在載入中文文字…';

  @override
  String get replyLanguageGroup => '回覆';

  @override
  String get replyLanguage => '回覆語言';

  @override
  String get replyLanguageRow => '回覆時使用';

  @override
  String get replyLanguageNote =>
      'pot 和 agent 寫給你時使用的語言，所有裝置共用。pot 從下一次回覆起套用，Work 從 agent 下次啟動起套用。你用其他語言發問或另外要求時，會改用那個語言。';

  @override
  String replyLanguageElsewhere(String language) {
    return 'App 最後一次設定的語言是$language，在另一台裝置上。要改用這台裝置的語言，請再選一次「跟隨 App」。';
  }

  @override
  String get replyLanguageApp => '跟隨 App';

  @override
  String get replyLanguageTraditionalChinese => '繁體中文';

  @override
  String get replyLanguageEnglish => 'English';

  @override
  String get replyLanguageLoading => '正在載入設定';

  @override
  String get replyLanguageSaving => '正在儲存';

  @override
  String get replyLanguageLoadFailed => '無法讀取這個設定。';

  @override
  String get replyLanguageOffline => '連線到 Gateway 後才能變更。';

  @override
  String get replyLanguageSaveFailed => '變更沒有儲存。';

  @override
  String get replyLanguageUnknown => '不確定變更是否送達 Gateway，已重新讀取目前的設定。';

  @override
  String get compactionGroup => '對話壓縮';

  @override
  String get compactionPercent => '對話用到多少就自動壓縮';

  @override
  String compactionPercentValue(int percent) {
    return '$percent%';
  }

  @override
  String compactionPercentAutomatic(int percent) {
    return '自動 · $percent%';
  }

  @override
  String get compactionPercentAutomaticUnknown => '自動';

  @override
  String get compactionPercentUseAutomatic => '改回自動';

  @override
  String compactionPercentTokens(int tokens, String model, int window) {
    final intl.NumberFormat tokensNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String tokensString = tokensNumberFormat.format(tokens);
    final intl.NumberFormat windowNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String windowString = windowNumberFormat.format(window);

    return '使用 $model 時，約 $tokensString tokens 就會壓縮（上限 $windowString）。';
  }

  @override
  String get compactionPercentNoModel => '實際的 token 數依每個對話的模型而定。';

  @override
  String get compactionPercentNote =>
      '以模型的上下文長度計算，所有模型共用。「自動」是 80%，但最多 400,000 tokens，因為上下文太長時模型容易顧不到細節。調低比較省錢，但更常壓縮、容易忘記細節；調高記得比較多，但每次請求都比較貴。agent 下次啟動起套用。';

  @override
  String get compactionPercentLoading => '正在載入設定';

  @override
  String get compactionPercentSaving => '正在儲存';

  @override
  String get compactionPercentLoadFailed => '無法讀取這個設定。';

  @override
  String get compactionPercentOffline => '連線到 Gateway 後才能變更。';

  @override
  String get compactionPercentSaveFailed => '變更沒有儲存。';

  @override
  String get compactionPercentUnknown => '不確定變更是否送達 Gateway，已重新讀取目前的設定。';

  @override
  String get appearance => '外觀';

  @override
  String get appearanceSystem => '跟隨系統';

  @override
  String get appearanceLight => '淺色';

  @override
  String get appearanceDark => '深色';

  @override
  String get appIcon => '應用程式圖示';

  @override
  String get appIconFollow => '跟隨淺色與深色';

  @override
  String get appIconFollowDetail => '外觀為淺色時顯示淺色圖示，否則顯示深色圖示。離開應用程式後，圖示才會更換。';

  @override
  String get appIconFollowDetailAndroid =>
      '外觀為淺色時顯示淺色圖示，否則顯示深色圖示。離開應用程式後，圖示才會更換。有些主畫面在圖示更換時，可能會讓圖示消失或移位。';

  @override
  String get appIconDark => '深色';

  @override
  String get appIconLight => '淺色';

  @override
  String get pairTitle => '配對這台裝置';

  @override
  String get pairChecking => '檢查中…';

  @override
  String get pairPaired => '已配對';

  @override
  String get pairAppTooOld => '這個 App 版本對 Gateway 來說太舊了，請更新 App。';

  @override
  String get pairUnreachable => '連不到 Gateway。';

  @override
  String get offlineBanner => '離線 · 顯示的可能不是最新狀態';

  @override
  String get reconnecting => '重新連線中…';

  @override
  String get connNoInternet => '目前沒有網路連線';

  @override
  String get connGatewayUnreachable => '尚未連上 Gateway';

  @override
  String offlineBannerReason(String reason) {
    return '$reason · 顯示的可能不是最新狀態';
  }

  @override
  String offlineSavedBanner(String reason, String time) {
    return '$reason · 顯示 $time 的內容';
  }

  @override
  String get cacheUpdating => '更新中…';

  @override
  String get sendNotSent => '未送出';

  @override
  String sendNotSentReason(String reason) {
    return '未送出 · $reason';
  }

  @override
  String get sendUncertainDetail => '再次送出前請先查看對話；草稿已保留。';

  @override
  String get savedStateWaiting => '等待最新狀態';

  @override
  String get sharedComputerTitle => '這是共用電腦，不要在這台裝置保存資料';

  @override
  String get sharedComputerNote => '清單與對話只留在記憶體，關閉分頁後就會消失。';

  @override
  String get listLoading => '載入中';

  @override
  String get loadingTitle => '正在重新連線並取得最新狀態…';

  @override
  String get loadingNote => '確認之前不顯示可操作的按鈕';

  @override
  String get upgradeTitle => '請更新 App';

  @override
  String get upgradeBody => '這個版本的 App 對你的 Gateway 來說太舊了，更新後才能繼續。';

  @override
  String get signedOutTitle => '請重新登入';

  @override
  String get signedOutBody => '登入已經結束，重新載入頁面再登入一次。';

  @override
  String get tokenUnreadableTitle => 'pirc 讀不到登入資料';

  @override
  String get tokenUnreadableBody =>
      '登入資料存放在這台裝置的安全儲存區，但讀取不到。請再試一次；若一直失敗，請重新啟動裝置。配對仍然保留。';

  @override
  String get tokenUnreadableBodyMac =>
      '登入資料存放在這台 Mac 的登入鑰匙圈，pirc 沒有獲准讀取或讀取失敗。請再試一次；macOS 若詢問密碼，輸入後選「永遠允許」。配對仍然保留。';

  @override
  String get tokenUnreadableAgain => '仍然讀取不到。';

  @override
  String get openDrawer => '開啟選單';

  @override
  String get closeDrawer => '關閉選單';

  @override
  String get gatewayConnected => 'Gateway 已連線';

  @override
  String get hosts => '主機';

  @override
  String get hostsFailed => '無法載入主機。';

  @override
  String get noHosts => '沒有連線中的主機。';

  @override
  String get hostIdle => '沒有執行中的工作';

  @override
  String hostRowTitle(String name) {
    return 'pirc · $name';
  }

  @override
  String get hostWorkOffline => '這台機器的工作已離線';

  @override
  String get hostRowOffline => '離線';

  @override
  String hostRemovalsWaiting(int count) {
    return '等待主機收起 $count 個已移除的專案';
  }

  @override
  String get hostDuplicate => '另一台使用相同身分的機器已被拒絕連線。請停掉不再使用的那一台。';

  @override
  String get potsCannotReply => 'pots 暫時無法回覆';

  @override
  String hostRunning(int count) {
    return '$count 個工作執行中';
  }

  @override
  String get switchToLight => '切換成淺色';

  @override
  String get switchToDark => '切換成深色';

  @override
  String get workSubtitle => '依專案';

  @override
  String get searchWork => '搜尋工作與專案';

  @override
  String get filterAll => '全部';

  @override
  String get filterNeedsYou => '需要你';

  @override
  String get filterRunning => '執行中';

  @override
  String get filterMine => '我開的';

  @override
  String get filterPots => 'pots 開的';

  @override
  String get noteNeedsYou => '要你回答、核准或驗收的工作。已讀不等於已處理，處理完才會離開。';

  @override
  String get notePots => 'pots 開的工作由它協調；你可以回答、停止或接管。';

  @override
  String get noteMine => '只看你自己開的工作。';

  @override
  String groupCount(int count) {
    return '$count 個';
  }

  @override
  String get noProject => '沒有專案';

  @override
  String fromPot(String name) {
    return '$name';
  }

  @override
  String get fromYou => '你';

  @override
  String get stateWaiting => '等你回答';

  @override
  String get stateRunning => '執行中';

  @override
  String get stateQueued => '排隊中';

  @override
  String get stateStopping => '停止中…';

  @override
  String get stateIdle => '閒置';

  @override
  String get stateSettled => '已結束';

  @override
  String approvalWaiting(String model) {
    return '還沒開始 · 等你核准 $model';
  }

  @override
  String get needsYouPill => '待你';

  @override
  String get yesterday => '昨天';

  @override
  String get pinned => '已釘選';

  @override
  String get moreActions => '更多動作';

  @override
  String get actionRename => '重新命名';

  @override
  String get actionPin => '釘選';

  @override
  String get actionUnpin => '取消釘選';

  @override
  String get actionSettle => '結束';

  @override
  String get actionUnsettle => '重新開啟';

  @override
  String get actionDelete => '刪除…';

  @override
  String get deleteWorkTitle => '刪除這個工作？';

  @override
  String get deleteWorkBody => '對話會被刪除，無法復原。';

  @override
  String get deleteWorkRunBody => '對話會被刪除，裡面的排程執行會停止；任務本身照常。無法復原。';

  @override
  String get delete => '刪除';

  @override
  String get cancel => '取消';

  @override
  String get save => '儲存';

  @override
  String get leaveTitle => '要儲存變更嗎？';

  @override
  String get leaveDiscardTitle => '要捨棄變更嗎？';

  @override
  String get leaveBody => '你在這裡改的內容還沒有儲存。';

  @override
  String get leaveDiscard => '捨棄';

  @override
  String get leaveKeep => '繼續編輯';

  @override
  String actionFailed(String message) {
    return '沒有完成：$message';
  }

  @override
  String get emptyFilter => '這裡沒有工作。';

  @override
  String get listFailed => '無法載入列表。';

  @override
  String get retry => '重試';

  @override
  String get newConversation => '新對話';

  @override
  String get questionWaits => '有問題等你回答';

  @override
  String get newContent => '有新內容';

  @override
  String get turnFailed => '這一輪失敗了。';

  @override
  String get turnInterrupted => '已中斷。';

  @override
  String get turnStopped => '已停止。';

  @override
  String toolSteps(int count) {
    return '$count 個工具步驟';
  }

  @override
  String toolFailures(int count) {
    return '$count 個失敗';
  }

  @override
  String get stepFailed => '失敗';

  @override
  String get stepDone => '完成';

  @override
  String get sessionDeleted => '這個工作已被刪除。';

  @override
  String get sessionFailed => '無法載入這個工作。';

  @override
  String get conversationStale => '內容不是最新的，正在重新讀取。';

  @override
  String get partialOutputLost => '重新連線時遺失了部分輸出。';

  @override
  String transcriptMissing(String path) {
    return '這段對話的紀錄檔不見了：$path。在你選擇繼續之前，不會寫入任何內容。';
  }

  @override
  String get transcriptContinue => '不帶舊紀錄繼續';

  @override
  String get transcriptContinueFailed => '無法繼續，請再試一次。';

  @override
  String get controlledElsewhere => '由另一台裝置控制中';

  @override
  String controlledByName(String name) {
    return '由 $name 控制中';
  }

  @override
  String continuedOn(String name) {
    return '已改由 $name 繼續';
  }

  @override
  String takeoverConfirm(String name) {
    return '$name 剛剛在這裡工作。仍要送出嗎？';
  }

  @override
  String get anotherDevice => '另一台裝置';

  @override
  String get takeControl => '取得控制權';

  @override
  String get dockGoal => '目標';

  @override
  String get dockTodo => '任務';

  @override
  String dockQueue(int count) {
    return '$count 則排隊中的訊息';
  }

  @override
  String get queueSendNow => '立即送出';

  @override
  String get queueRemove => '移除';

  @override
  String get queueClear => '清除佇列';

  @override
  String dockNotSent(int count) {
    return '$count 則未送出的訊息';
  }

  @override
  String get notSentPutBack => '放回輸入框';

  @override
  String get whenSteer => '插話';

  @override
  String get whenQueue => '排隊';

  @override
  String get sendSteerAction => '插話送出';

  @override
  String get sendQueueAction => '排隊送出';

  @override
  String get sendChoiceHint => '往上拖到「插話」或「排隊」後放開。Shift+F10 可開啟選項。';

  @override
  String get thinkingOff => '關閉';

  @override
  String get thinkingMinimal => '最低';

  @override
  String get thinkingLow => '低';

  @override
  String get thinkingMedium => '中';

  @override
  String get thinkingHigh => '高';

  @override
  String get thinkingXhigh => '超高';

  @override
  String get thinkingMax => '最高';

  @override
  String get thinkingDefault => '預設思考';

  @override
  String get modelRow => '模型';

  @override
  String get thinkingRow => '思考';

  @override
  String get modelDefault => '預設模型';

  @override
  String modelSignInRemoved(String models) {
    return 'pirc 已移除 Claude 訂閱登入，$models 無法再使用。請改選其他模型。';
  }

  @override
  String modelNoLongerAvailable(String model) {
    return '已無法使用：$model';
  }

  @override
  String modelNotConnected(String model) {
    return '未連線：$model';
  }

  @override
  String modelDropped(String models) {
    return 'Gateway 已不再提供 $models。請改選其他模型。';
  }

  @override
  String modelProviderOff(String provider, String models) {
    return '$provider 已登出或已不在設定中，$models 無法使用。請到設定重新登入或重新新增，或改選其他模型。';
  }

  @override
  String get thinkingUnsupported => '這個模型沒有思考強度';

  @override
  String get composerLocked => '接管後才能輸入一般訊息';

  @override
  String get composerChecking => '正在讀取最新狀態…';

  @override
  String get composerReadOnly => '由另一台裝置控制中';

  @override
  String get composerOffline => '離線中，草稿會保留。';

  @override
  String get composerHint => '輸入訊息…';

  @override
  String get expandDraft => '展開草稿';

  @override
  String get commandRejected => '工作拒絕了這則訊息。';

  @override
  String refusedBecause(String reason) {
    return '工作拒絕了這則訊息：$reason';
  }

  @override
  String get refusedHostOffline => '主機離線，訊息沒有送出。';

  @override
  String get refusedAuthority => 'pirc 無法確認這台裝置的控制權，agent 沒有收到這則訊息。';

  @override
  String get refusedSettings => '模型設定被拒絕，訊息沒有送出。';

  @override
  String get refusedGatewayRestart => 'Gateway 在轉交訊息前重新啟動了。';

  @override
  String get refusedControlMoved => '另一台裝置接手了控制權，訊息沒有送出。';

  @override
  String get refusedModel => '選定的模型無法使用。';

  @override
  String get refusedFirstPending => '這個對話的第一則訊息還沒有送出。請先再送一次或捨棄它。';

  @override
  String get staleEnvironment => '工作的環境已變更，草稿已保留。';

  @override
  String get attach => '附加檔案';

  @override
  String get stopWork => '停止這個工作';

  @override
  String get send => '送出';

  @override
  String get notSureArrived => '不確定是否送達';

  @override
  String get checkStatus => '確認狀態';

  @override
  String removeAttachment(String name) {
    return '移除 $name';
  }

  @override
  String get composerRestoreBlocked => '清空草稿和附件後即可還原這則訊息。';

  @override
  String get pickWorkspace => '選擇專案';

  @override
  String get firstSending => '送出中…';

  @override
  String get firstRefused => '第一則訊息被拒絕。';

  @override
  String get sendAgain => '再送一次';

  @override
  String get firstNotSent => '沒有送出。';

  @override
  String uploadingProgress(String name, int percent) {
    return '正在上傳 $name：$percent%';
  }

  @override
  String get rowNotSent => '沒有送出';

  @override
  String get takingControl => '正在取得控制權…';

  @override
  String get noControlNotSent => '無法取得這個對話的控制權，訊息沒有送出。';

  @override
  String heldNotSent(String name) {
    return '$name 正在控制這個對話，訊息沒有送出。';
  }

  @override
  String get firstEarlierHeld => 'Gateway 可能仍保留先前那則訊息，所以改過的這則沒有送出。';

  @override
  String get firstStartAnother => '開始另一個對話';

  @override
  String get firstEdit => '編輯訊息';

  @override
  String get firstDiscard => '捨棄';

  @override
  String get firstDiscardTitle => '要捨棄這則訊息嗎？';

  @override
  String get firstDiscardBody => '這則訊息沒有送出。它的對話會一併刪除。';

  @override
  String get newConversationEmpty => '選擇專案並寫下第一則訊息。';

  @override
  String get noWorkspaces => '還沒有專案。';

  @override
  String hostOffline(String host) {
    return '$host · 離線';
  }

  @override
  String get workspaceHostOffline => '主機離線';

  @override
  String get workspaceUnavailable => '這個 Gateway 沒有它的模式';

  @override
  String handledElsewhere(String title) {
    return '$title · 已在另一台裝置處理';
  }

  @override
  String answeredOn(String name, String time) {
    return '由 $name 於 $time 回答';
  }

  @override
  String answeredOnName(String name) {
    return '由 $name 回答';
  }

  @override
  String approvedOn(String name) {
    return '已在 $name 核准';
  }

  @override
  String declinedOn(String name) {
    return '已在 $name 拒絕';
  }

  @override
  String get questionAnswered => '已回答';

  @override
  String get questionOther => '其他（自行輸入答案）';

  @override
  String get sessionUntitled => '新對話';

  @override
  String get approvalAutoModeTitle => '自動模式：要允許這個可能有風險的動作嗎？';

  @override
  String get approvalReadOnlyTitle => '唯讀模式：要允許這個動作嗎？';

  @override
  String approvalMessage(
    String label,
    String tool,
    String place,
    String text,
    String reason,
  ) {
    return '$label（$tool，位於 $place）：\n\n$text\n\n原因：$reason';
  }

  @override
  String get approvalLabelFileChange => '檔案變更';

  @override
  String get approvalLabelInput => '輸入';

  @override
  String get approvalLabelScript => '腳本';

  @override
  String get approvalLabelCommand => '指令';

  @override
  String get confirmMemoryAdd => '要新增使用者記憶嗎？';

  @override
  String get confirmMemoryReplace => '要修改使用者記憶嗎？';

  @override
  String get confirmMemoryRemove => '要移除使用者記憶嗎？';

  @override
  String get confirmMemoryChange => '要變更使用者記憶嗎？';

  @override
  String get confirmScheduleCreate => '要排定這個任務嗎？';

  @override
  String confirmScheduleChange(String title) {
    return '要變更排程「$title」嗎？';
  }

  @override
  String confirmScheduleDelete(String title) {
    return '要刪除排程「$title」嗎？';
  }

  @override
  String get confirmScheduleButton => '排定';

  @override
  String get confirmKeepButton => '保留';

  @override
  String get confirmDeclineButton => '不要';

  @override
  String get confirmEventCreate => '要建立這個事件嗎？';

  @override
  String get confirmEventUpdate => '要儲存事件的變更嗎？';

  @override
  String get confirmEventDelete => '要刪除這個事件嗎？';

  @override
  String get confirmEventReview => '請檢查這項行事曆變更';

  @override
  String get confirmGoalReplace => '取代目標';

  @override
  String confirmGoalReplaceMessage(String goal) {
    return '要取代目標「$goal」嗎？';
  }

  @override
  String get confirmGoalClear => '清除目標';

  @override
  String get confirmGoalClearMessage => '要移除這段對話的目標嗎？';

  @override
  String get confirmTodosClear => '清除待辦';

  @override
  String get confirmFolderAdd => '要把這個資料夾加入對話嗎？';

  @override
  String confirmFolderAddRead(String folder) {
    return 'agent 想讀取 $folder 裡的檔案';
  }

  @override
  String confirmFolderAddWrite(String folder) {
    return 'agent 想讀取並修改 $folder 裡的檔案';
  }

  @override
  String confirmFolderAddReason(String reason) {
    return '原因：$reason';
  }

  @override
  String get confirmFolderAddNote => '從你的下一則訊息開始可以使用，之後隨時可以在對話裡移除。';

  @override
  String get confirmTodosClearMessage => '要刪除目前所有待辦項目嗎？';

  @override
  String get confirmBrowserTakeOver => '接手瀏覽器';

  @override
  String get confirmBrowserTakeOverMessage =>
      '到側邊面板開啟「瀏覽器」分頁並按「取得控制」。完成後在那裡按「交還控制」，或在這裡確認。';

  @override
  String cardMemoryCurrent(String id) {
    return '目前的記憶（$id）：';
  }

  @override
  String get cardMemoryForgotten => '（已忘記）';

  @override
  String get cardMemoryProposed => '提議的記憶：';

  @override
  String get cardMemoryQuote => '你說的話：';

  @override
  String get cardMemoryNote =>
      '你的決定會立即儲存，助理下一輪就會看到。使用者記憶（USER）適用於每個 Node 上的新對話和程式工作階段。';

  @override
  String cardEventProposed(String title) {
    return '提議的事件：$title';
  }

  @override
  String get cardEventCurrent => '目前的事件：';

  @override
  String get cardEventAfter => '核准後：';

  @override
  String cardEventWhen(String start, String end, String zone) {
    return '時間：$start → $end（$zone）';
  }

  @override
  String cardEventWhenAllDay(String start, String end, String zone) {
    return '時間：$start → $end（$zone），整天';
  }

  @override
  String cardEventRepeats(String rule) {
    return '重複：$rule';
  }

  @override
  String cardEveryDays(int count) {
    return '每 $count 天';
  }

  @override
  String cardEveryWeeks(int count) {
    return '每 $count 週';
  }

  @override
  String cardEveryMonths(int count) {
    return '每 $count 個月';
  }

  @override
  String cardEveryYears(int count) {
    return '每 $count 年';
  }

  @override
  String cardRepeatOn(String days) {
    return '逢$days';
  }

  @override
  String cardRepeatUntil(String date) {
    return '到 $date 為止';
  }

  @override
  String cardRepeatCount(int count) {
    return '共 $count 次';
  }

  @override
  String get cardListSeparator => '、';

  @override
  String get cardClauseSeparator => '，';

  @override
  String cardEventReminders(String minutes) {
    return '提醒：開始前 $minutes 分鐘';
  }

  @override
  String cardEventLocation(String location) {
    return '地點：$location';
  }

  @override
  String cardEventDescription(String description) {
    return '說明：$description';
  }

  @override
  String cardEditScope(String scope) {
    return '修改範圍：$scope';
  }

  @override
  String cardDeleteScope(String scope) {
    return '刪除範圍：$scope';
  }

  @override
  String get cardScopeOccurrence => '只有這一次';

  @override
  String get cardScopeFollowing => '這一次和之後的每一次';

  @override
  String get cardScopeSeries => '整個系列';

  @override
  String cardScheduleWorkspace(String name, String host) {
    return '$host 上的 $name';
  }

  @override
  String cardScheduleWhere(String place) {
    return '位置：$place';
  }

  @override
  String cardScheduleWhereNew(String place) {
    return '位置：$place（每次執行都開新的工作階段）';
  }

  @override
  String cardScheduleCron(String expression, String zone) {
    return 'cron「$expression」（$zone）';
  }

  @override
  String cardScheduleOnce(String time, String zone) {
    return '執行一次：$time（$zone）';
  }

  @override
  String cardScheduleWhen(String when) {
    return '時間：$when';
  }

  @override
  String cardScheduleNext(String when, String time, String zone) {
    return '時間：$when；下次 $time（$zone）';
  }

  @override
  String cardScheduleModel(String model) {
    return '模型：$model';
  }

  @override
  String cardScheduleModelThinking(String model, String thinking) {
    return '模型：$model，思考等級 $thinking';
  }

  @override
  String get cardScheduleModelDefault => '預設';

  @override
  String get cardScheduleNotifyNone => '通知：不通知';

  @override
  String get cardScheduleNotifyNeedsYou => '通知：只在需要你時';

  @override
  String get cardScheduleDeletes => '排程和它的執行紀錄會刪除；各次執行的工作階段會保留。';

  @override
  String get agentProjectUntrusted =>
      '這個工作區的 .pirc/config.json 設定了 hooks、env、allowedPaths 或 defaultModel；因為工作區尚未受信任（或信任之後內容改過），這些設定沒有套用。請到工作區設定檢視並信任。';

  @override
  String agentIgnoredModel(String model) {
    return '未套用的 defaultModel 是 $model。';
  }

  @override
  String get agentAutoModeRetired =>
      'features.autoMode.enabled 已停用：請改把 features.autoMode.mode 設為 \"read-only\"、\"auto\" 或 \"full-access\"。在那之前，enabled: false 代表 full-access（不做核准檢查），enabled: true 代表 auto。';

  @override
  String agentNotFeature(String name) {
    return 'features.$name 不是一項功能，已忽略。';
  }

  @override
  String agentNotSetting(String name) {
    return 'features.autoMode.$name 不是一個設定項目，已忽略。';
  }

  @override
  String agentSettingInvalid(String name, String used) {
    return 'features.autoMode.$name 的值不正確；$used。';
  }

  @override
  String get agentUsesReadOnly => '改用 read-only';

  @override
  String get agentUsesFalse => '改用 false';

  @override
  String get agentUsesDefault => '改用預設值';

  @override
  String get agentUsesText => '不是文字的項目已忽略';

  @override
  String get agentAutoModeObject =>
      'features.autoMode 必須是物件；改正之前，核准模式是 read-only。';

  @override
  String agentFeatureBool(String name) {
    return 'features.$name.enabled 必須是 true 或 false；改正之前 $name 保持關閉。';
  }

  @override
  String agentFeatureObject(String name) {
    return 'features.$name 必須是物件；改正之前 $name 保持關閉。';
  }

  @override
  String agentMemoryConfig(String summary, String fields) {
    return '工作區記憶設定：$summary$fields。請修正 Node 的 config.json 裡的 features.workspaceMemory，然後重新啟動 agent。';
  }

  @override
  String get agentMemoryUnknown => '不認得的欄位已忽略，正確的設定仍然有效。';

  @override
  String get agentMemoryInvalid => '不正確的欄位改用預設值或直接停用，正確的設定仍然有效。';

  @override
  String agentField(String field, String problem) {
    return '$field：$problem';
  }

  @override
  String get agentFieldUnknown => '不認得的欄位（已忽略）';

  @override
  String get agentFieldOption => '需要支援的選項';

  @override
  String agentFieldType(String type) {
    return '類型應為 $type';
  }

  @override
  String agentFieldAtLeast(String value) {
    return '至少要是 $value';
  }

  @override
  String agentFieldOver(String value) {
    return '必須大於 $value';
  }

  @override
  String agentHookPattern(String matcher, String command) {
    return 'Hook 的比對式 \"$matcher\" 不是有效的樣式；改正之前這個 hook 會在每個工具執行：$command';
  }

  @override
  String agentHookRetired(String matcher) {
    return 'Hook 的比對式 \"$matcher\" 指的是已停用的 code 工具，現在套用到 ptc。請改成比對 \"ptc\"。';
  }

  @override
  String agentHookTimeout(String name, String command) {
    return 'Hook $name 逾時：$command';
  }

  @override
  String agentHookExited(String name, String code, String detail) {
    return 'Hook $name 結束代碼 $code：$detail';
  }

  @override
  String agentHookStart(String name, String detail) {
    return 'Hook $name 無法啟動：$detail';
  }

  @override
  String get agentHandoffRefresh => '交接已完成，但有一個面板沒有更新成功';

  @override
  String get agentWarmUpFailed => '壓縮成功，但快取預熱失敗；下一輪照常進行。';

  @override
  String agentToolsIgnored(String names) {
    return '工具清單：已忽略 $names；只要有任何能力就會附帶 ptc 和 ptc_docs';
  }

  @override
  String agentToolsUnknown(String names) {
    return '工具清單：不認得或無法使用的能力 $names 不會給任何權限';
  }

  @override
  String agentRunStart(String detail) {
    return '無法開始執行：$detail';
  }

  @override
  String agentCrashed(String detail) {
    return 'agent 迴圈異常中止：$detail';
  }

  @override
  String agentBackgroundResult(String detail) {
    return '有一項背景結果無法記錄：$detail';
  }

  @override
  String agentInstructionNotRun(String reason) {
    return 'pot 的指示沒有執行：$reason。';
  }

  @override
  String get agentContextNotSaved => '無法儲存上下文快照；即時檢視仍然可用。';

  @override
  String agentImagesOmitted(String count, String limit) {
    return '為了符合 $limit MiB 的推論上限，這次模型要求省略了 $count 張較早的圖片。已儲存的紀錄沒有改變；可以用 /compact 縮減對話。';
  }

  @override
  String agentTurnLimit(String count) {
    return '執行 $count 輪後停止';
  }

  @override
  String agentTurnLimitTeam(String count) {
    return '執行 $count 輪後停止；團隊的工作可能還沒完成。';
  }

  @override
  String get agentCheckpointOutside => '這個已允許的檔案操作在檢查點工作區之外，不會記錄。';

  @override
  String get agentCheckpointFull => '檢查點儲存空間已滿：這次變更無法復原。';

  @override
  String get agentCheckpointIncomplete => '檔案操作已完成，但檢查點不完整。請不要依賴它來復原。';

  @override
  String agentModelSwitched(String from, String reason, String to) {
    return '模型 $from 失敗（$reason），改用 $to';
  }

  @override
  String get agentGoalHistory => '目標紀錄有問題；已略過損壞的快照。';

  @override
  String get agentTodoHistory => '待辦紀錄有問題；已略過損壞的快照。';

  @override
  String agentGoalRounds(String count) {
    return '目標已暫停：$count 輪自動接續已用完。';
  }

  @override
  String get agentGoalStopped => '目標已暫停：上一次執行被中斷或失敗。';

  @override
  String get agentGoalComplete => '目標已完成。';

  @override
  String agentGoalBlocked(String reason) {
    return '目標受阻：$reason';
  }

  @override
  String agentSkillSkipped(String problem) {
    return '已略過一個 skill：$problem';
  }

  @override
  String agentPreferences(String detail) {
    return '無法更新你的 USER 偏好：$detail；舊的快取偏好不會使用。';
  }

  @override
  String get agentRecapRunning => '回顧已經在進行中。';

  @override
  String get agentRecapCancelled => '回顧已取消或逾時；沒有儲存部分報告。';

  @override
  String get agentRecapFailed => '回顧失敗；沒有儲存部分報告。';

  @override
  String get agentRecapDays => '回顧天數必須是 1 到 90 的整數。';

  @override
  String get agentRecapFocus => '回顧重點最多 2000 個字元。';

  @override
  String agentBackgroundTask(String summary) {
    return '背景工作：$summary';
  }

  @override
  String get modelOverloaded => '模型供應商目前太忙。';

  @override
  String get modelRefused => '模型供應商拒絕回答，或過濾掉了這則回覆。';

  @override
  String get modelNoBalance => '模型要求失敗（HTTP 402）：餘額不足。';

  @override
  String get modelNotFound => '模型要求失敗（HTTP 404）：找不到這個模型。';

  @override
  String modelFailedStatus(String status) {
    return '模型要求失敗（HTTP $status）。';
  }

  @override
  String get modelFailed => '模型要求失敗。';

  @override
  String get modelFailedCheck => '模型要求失敗；請檢查供應商設定，或重新登入。';

  @override
  String get modelRateLimit => '已達模型供應商的速率上限。';

  @override
  String get modelTimedOut => '模型要求逾時。';

  @override
  String get modelNetwork => '連不上模型供應商。';

  @override
  String get modelContextFull => '內容超過模型的上下文長度。';

  @override
  String get modelNotAStream => '供應商的回應不是事件串流。';

  @override
  String modelChatgptLimit(String url) {
    return '你的 ChatGPT 方案已達用量上限。可以在 Manage usage 查看：$url';
  }

  @override
  String get modelChatgptEnded => '你的 ChatGPT 登入已失效。請到設定的模型供應商重新登入。';

  @override
  String get modelChatgptRenewal => '無法更新 ChatGPT 登入（網路或服務有問題）。請稍後再試。';

  @override
  String modelProviderSaid(String words, String detail) {
    return '$words供應商的說明：$detail';
  }

  @override
  String get questionInputPlaceholder => '輸入你的回答';

  @override
  String get questionWithdrawn => '已撤回';

  @override
  String get questionStale => '工作階段重新啟動時結束';

  @override
  String questionEnded(String title) {
    return '$title · 已結束';
  }

  @override
  String get questionExpired => '已過期';

  @override
  String expiresAt(String time) {
    return '$time 過期';
  }

  @override
  String get no => '否';

  @override
  String get yes => '是';

  @override
  String get questionSkipped => '已略過';

  @override
  String get skip => '略過';

  @override
  String get approvalReadOnly => '唯讀';

  @override
  String get approvalAuto => '自動';

  @override
  String get approvalFullAccess => '完全存取';

  @override
  String get approvalMode => '核准模式';

  @override
  String get approvalFullAccessWarning =>
      'agent 可以不經詢問執行任何指令、修改任何檔案。只在你信任的工作使用。';

  @override
  String get approvalFullAccessConfirm => '允許完全存取';

  @override
  String get sendWhileWorkingSetting => '工作進行中送出';

  @override
  String get sendWhileWorkingNote =>
      '長按送出鍵可為單一訊息另選。Claude Code 與 Antigravity 對話一律排隊。';

  @override
  String get approvalShieldSetting => '訊息框中的核准模式';

  @override
  String get approvalShieldFullAccess => '僅完全存取時顯示';

  @override
  String get approvalShieldAlways => '一律顯示';

  @override
  String get approvalShieldNever => '永不顯示';

  @override
  String get approvalShieldNote => '隨時可以在工作設定中變更模式。';

  @override
  String get workSettings => '工作設定';

  @override
  String get workSettingsLocked => '本裝置取得這個對話的控制權時才能變更。';

  @override
  String get approvalReadOnlyDetail => '只有讀取會直接執行，其他動作都先問你。';

  @override
  String get approvalAskDetail => '修改檔案或執行指令前先問你。';

  @override
  String get approvalAutoDetail => '自動執行，只在動作有風險時問你。';

  @override
  String get approvalFullAccessDetail => '不再詢問直接執行，只用在你信任的工作。';

  @override
  String get notSentByYou => '不是你直接傳的訊息';

  @override
  String potCoordinates(String name) {
    return '由 $name 協調中。可回答或停止；要傳送請先接管。';
  }

  @override
  String get potUnknownName => '未知的 pot';

  @override
  String get takeOver => '接管';

  @override
  String potBarOpen(String name) {
    return '開啟和 $name 的對話';
  }

  @override
  String takenOver(String name) {
    return '$name不會再對這個工作下指令。';
  }

  @override
  String get resultGenerating => '生成中…';

  @override
  String get resultFailed => '失敗';

  @override
  String get resultReadSoFar => '閱讀已產生內容';

  @override
  String get resultOpen => '開啟';

  @override
  String get copy => '複製';

  @override
  String get copied => '已複製';

  @override
  String get copyFailed => '無法複製';

  @override
  String get share => '分享';

  @override
  String get close => '關閉';

  @override
  String get resultMissing => '這個成果已不在對話中。';

  @override
  String get resultVersions => '版本';

  @override
  String resultNewer(int version) {
    return 'v$version 已完成。';
  }

  @override
  String resultSwitch(int version) {
    return '切換到 v$version';
  }

  @override
  String resultFailedShowingLast(int version) {
    return 'v$version 生成失敗，顯示最後可用的版本。';
  }

  @override
  String get resultNoColumns => '這個表格沒有欄位。';

  @override
  String get resultUnsupported => '這種成果以摘要顯示。';

  @override
  String get contentHoldsScripts => '這段內容含有指令碼，指令碼不會執行。';

  @override
  String get accessNeeded => '需要核准';

  @override
  String get accessOpenInBrowser => '在已登入的瀏覽器開啟這個網址並核准：';

  @override
  String accessRequestExpires(String time) {
    return '請求在 $time 過期。';
  }

  @override
  String get accessDenied => '請求被拒絕。';

  @override
  String get accessExpired => '請求或存取權已過期。';

  @override
  String get accessRequestOver => '這個請求已經失效。請重新請求存取。';

  @override
  String get accessDeniedAgain => '請求被拒絕。如果原本要允許，請重新請求。';

  @override
  String get accessLapsed => '存取權已經到期。請重新請求存取。';

  @override
  String get accessRefused => 'Gateway 已經不接受這份存取權，剛才的操作沒有執行。請重新請求存取。';

  @override
  String get accessTooMany => '這台裝置請求太多次了。最多等 5 分鐘，再重新請求。';

  @override
  String get accessUnreachable => '連不上 Gateway，所以沒有送出請求。請檢查網路連線，再重新請求。';

  @override
  String get accessRequestFailed => '請求存取失敗。請再試一次。';

  @override
  String get accessRetrying => '已核准。App 還沒拿到存取權，正在重試。';

  @override
  String get accessLost => '請求已核准，但存取權沒有送到 App。請重新請求存取。';

  @override
  String get accessAsk => '請求存取';

  @override
  String get settingsDevices => '裝置與主機';

  @override
  String get chatNodeTitle => '聊天節點';

  @override
  String get chatNodeOnline => '在線';

  @override
  String get chatNodeOffline => '離線';

  @override
  String get chatNodeRelease => '解除綁定';

  @override
  String get chatNodeReleaseInBrowser => '請在瀏覽器開啟 pirc 解除綁定。';

  @override
  String chatNodeReleaseTitle(String id) {
    return '解除 $id 的綁定？';
  }

  @override
  String get chatNodeReleaseBody => '之後另一個聊天節點就能接手你的 pots。請先停掉這一個：它還在執行時會再綁回來。';

  @override
  String get chatNodeReleaseFailed => '聊天節點沒有解除綁定。請確認後再試。';

  @override
  String get chatNodeReleaseUnknown => '不確定解除綁定是否送達 Gateway。請檢查狀態。';

  @override
  String get accessDevicesReason => '列出和移除已配對的裝置，需要先在瀏覽器短暫核准。';

  @override
  String deviceLastUsed(String time) {
    return '上次使用 $time';
  }

  @override
  String devicePendingRevocation(String name, String node, String time) {
    return '已移除的裝置「$name」：節點 $node 尚未結束它的終端機（自 $time 起）';
  }

  @override
  String devicePendingRevocationUnnamed(String node, String time) {
    return '已移除的裝置：節點 $node 尚未結束它的終端機（自 $time 起）';
  }

  @override
  String get devicesProxyHidesAddress =>
      '反向代理沒有傳遞各裝置的位址，待處理的配對請求一多，可能會暫時擋住新的請求。設定方式見反向代理指南。';

  @override
  String get devicePendingRevocationHint =>
      'Gateway 會持續詢問，直到節點回應。這個裝置本身已被拒絕連線。';

  @override
  String get deviceRevoke => '移除';

  @override
  String get deviceRevokeNeedsAccess => '移除裝置需要移除裝置的存取權。';

  @override
  String deviceRevokeTitle(String name) {
    return '移除 $name？';
  }

  @override
  String get deviceRevokeBody => '重新配對前，它無法再連到這個 Gateway。';

  @override
  String get done => '完成';

  @override
  String get deviceName => '裝置名稱';

  @override
  String get capabilityProviders => '變更模型供應商與憑證';

  @override
  String get capabilityDevicesRead => '查看已配對的裝置';

  @override
  String get capabilityDevicesRevoke => '移除已配對的裝置';

  @override
  String get capabilityUpdatesApply => '套用下方說明的更新';

  @override
  String get capabilityExportsCreate => '建立下方說明的匯出';

  @override
  String get approvalBoundUpdatePlan => '一份更新計畫';

  @override
  String get approvalBoundExportSelection => '一份匯出選取範圍';

  @override
  String approvalBoundDigest(String digest) {
    return '指紋：$digest';
  }

  @override
  String get approvalBoundOnce => '這個核准只能用一次，而且只對這裡說明的內容有效。';

  @override
  String get approvalBoundUnreadable =>
      '這個請求的內容，這個版本的 App 無法顯示，因此不能在這裡核准。請更新 App 後再請求一次。';

  @override
  String approvalTitle(String device) {
    return '$device 請求存取';
  }

  @override
  String approvalPairingLifetime(int idle, int max) {
    return '每台新裝置閒置 $idle 天後失效，最長 $max 天。';
  }

  @override
  String get approvalGrantLifetime => '存取權維持 15 分鐘，只在那台裝置有效。';

  @override
  String get approvalApproved => '已核准，請回到 App。';

  @override
  String get approvalDenied => '已拒絕。';

  @override
  String get approvalNotPending => '這個請求已不在等待中。';

  @override
  String get approvalAccessNotPending =>
      '這個請求已不在等待中。如果 App 還需要存取權，請在 App 裡重新請求。';

  @override
  String get approvalAccessMissing => '這個請求不存在或已過期。請在 App 裡重新請求存取。';

  @override
  String get approvalDeny => '拒絕';

  @override
  String get approvalApprove => '核准';

  @override
  String get approvalMissing => '這個請求不存在或已過期。';

  @override
  String get panelsTitle => '面板';

  @override
  String get panelMore => '更多';

  @override
  String get panelFiles => '檔案';

  @override
  String get panelGit => 'Git';

  @override
  String get panelTerminal => '終端';

  @override
  String get panelTasks => '任務';

  @override
  String get panelBrowser => '瀏覽器';

  @override
  String get panelContext => '上下文';

  @override
  String get panelCheckpoints => '檢查點';

  @override
  String get panelOffline => '離線中，連上 Gateway 後才會載入這個面板。';

  @override
  String get panelHostOffline => '主機離線。';

  @override
  String get panelFailed => '無法載入這個面板。';

  @override
  String get panelReadOnly => '唯讀：另一台裝置控制著這個工作。';

  @override
  String get panelDisconnected => '已中斷連線，正在重新連線…';

  @override
  String get panelsOpen => '面板';

  @override
  String get filesRoot => '根目錄';

  @override
  String get refresh => '重新整理';

  @override
  String get filesEmpty => '這個資料夾是空的。';

  @override
  String get filesImageTooLarge => '圖片太大，無法顯示。';

  @override
  String get filesBinary => '這不是文字檔。';

  @override
  String get filesShowSource => '顯示原始碼';

  @override
  String get filesShowPicture => '顯示圖片';

  @override
  String get panelTruncated => '只顯示前面一部分。';

  @override
  String panelStale(String time) {
    return '無法重新整理，顯示的是 $time 的內容。';
  }

  @override
  String gitNoSandbox(String message) {
    return '主機上沒有可用的沙箱，因此無法執行 Git。請安裝主機要求的元件後再試一次。主機訊息：$message';
  }

  @override
  String gitRefused(String message) {
    return 'Git 拒絕處理這個儲存庫。請在主機上照它的要求處理後再試一次。Git 訊息：$message';
  }

  @override
  String get filesUnreadableHere =>
      '主機沒有權限讀取。請讓執行 pirc 的使用者可以讀取（chmod u+r，資料夾用 u+rx）。';

  @override
  String get filesNameNotUtf8 => '這個檔名不是有效的 UTF-8，無法在這裡開啟。請在主機上改名。';

  @override
  String get filesTextTruncated => '檔案超過 1 MiB，只顯示前面的部分。其餘內容請在終端開啟。';

  @override
  String get gitDiffTruncated => '差異超過 1 MiB，只顯示前面的部分。其餘請在終端執行 git diff。';

  @override
  String get gitStatusTruncated => '變更太多，無法全部列出。請在終端執行 git status。';

  @override
  String gitOlderCommits(int count) {
    return '只顯示最新的 $count 筆提交。更早的請在終端執行 git log。';
  }

  @override
  String get gitStaged => '已暫存';

  @override
  String get gitNotStaged => '未暫存';

  @override
  String get gitNoDiff => '沒有變更。';

  @override
  String get gitChanges => '變更';

  @override
  String get gitHistory => '歷史';

  @override
  String get gitNoCommits => '還沒有提交。';

  @override
  String get gitClean => '沒有變更。';

  @override
  String get gitNotRepo => '這個資料夾不是 Git 倉庫。';

  @override
  String get gitDetached => '沒有分支';

  @override
  String gitAheadBehind(String upstream, int ahead, int behind) {
    return '$upstream · 領先 $ahead · 落後 $behind';
  }

  @override
  String get tasksEmpty => '沒有背景任務或隊友。';

  @override
  String get tasksBackground => '背景任務';

  @override
  String get tasksTeam => '隊友';

  @override
  String get tasksStop => '停止';

  @override
  String get tasksNoOutput => '還沒有輸出。';

  @override
  String get contextEmpty => '先送出訊息才能查看 context。';

  @override
  String contextUsage(int used, int window) {
    return '約 $used / $window tokens';
  }

  @override
  String contextTokens(int count) {
    return '約 $count tokens';
  }

  @override
  String contextTools(int count) {
    return '$count 個工具';
  }

  @override
  String get terminalStarting => '啟動中…';

  @override
  String get terminalNew => '新終端';

  @override
  String get terminalsEmpty => '沒有終端。';

  @override
  String terminalExited(String code) {
    return '已結束（$code）';
  }

  @override
  String get terminalClose => '關閉終端';

  @override
  String get terminalReadOnly => '唯讀：取得控制權才能輸入。';

  @override
  String get terminalGone => '主機上已經沒有這個終端機。';

  @override
  String get terminalRefused => '主機拒絕開啟這個終端機。';

  @override
  String get terminalRequestLost => '主機沒有收到這個要求，沒有啟動任何終端機。';

  @override
  String get terminalIsolatedUnavailable => '這個 Node 無法啟動隔離的工作終端，沒有執行任何指令。';

  @override
  String terminalNotStarted(String reason) {
    return '終端沒有啟動（$reason）。';
  }

  @override
  String get browserUnavailable => '這台主機沒有瀏覽器。';

  @override
  String get browserEmpty => '這個工作沒有開啟瀏覽器。';

  @override
  String get browserReturn => '交還控制';

  @override
  String get browserTake => '取得控制';

  @override
  String get browserStopRecording => '停止錄影';

  @override
  String get browserRecord => '錄影';

  @override
  String get browserAgentWaiting => 'agent 在等你。';

  @override
  String get browserNoFrame => '等待頁面…';

  @override
  String get browserType => '輸入到頁面';

  @override
  String get browserEnter => '按 Enter';

  @override
  String get checkpointsEmpty => '還沒有檢查點。';

  @override
  String get checkpointsOff => '這個專案沒有開啟檢查點。';

  @override
  String checkpointsFiles(int count) {
    return '$count 個檔案';
  }

  @override
  String get checkpointsCoverage => '只記錄檔案工具做的變更，不含指令或其他程式的變更。';

  @override
  String get checkpointsPreview => '預覽';

  @override
  String checkpointsPreviewBody(int bytes, int excluded) {
    return '複製 $bytes bytes · 略過 $excluded 個';
  }

  @override
  String checkpointsJob(String state) {
    return '復原：$state';
  }

  @override
  String get checkpointsPreviewAction => '預覽';

  @override
  String get checkpointsRecover => '復原';

  @override
  String get checkpointsContinue => '在新對話繼續';

  @override
  String get checkpointsUndoNote => '勾選的變更會在副本中撤銷。你的檔案維持原狀。';

  @override
  String get checkpointsNotCopied => '存取控制清單和其他檔案屬性不會複製。';

  @override
  String checkpointsOnlyFirst(int count) {
    return '這次執行只列出前 $count 項變更。';
  }

  @override
  String get checkpointsCopies => '準備好的副本';

  @override
  String checkpointsLeftOut(int count) {
    return '沒放進副本的檔案：$count 個';
  }

  @override
  String get checkpointsKeep => '沒有撤銷的檔案保留目前內容';

  @override
  String get checkpointsRelease => '刪除副本';

  @override
  String get checkpointsOpen => '開啟對話';

  @override
  String get checkpointPathUndone => '已在副本中撤銷';

  @override
  String get checkpointPathConflict => '維持目前內容：之後又改過';

  @override
  String get checkpointPathExcluded => '維持目前內容：無法撤銷';

  @override
  String get checkpointPathNotReviewed => '維持目前內容：未經確認';

  @override
  String get checkpointWhyUntracked => '它改了什麼沒有紀錄';

  @override
  String get checkpointWhyUnfinished => '無法撤銷：沒有完成';

  @override
  String get checkpointWhyFailed => '無法撤銷：寫入失敗';

  @override
  String get checkpointWhyStoreFull => '無法撤銷：檢查點儲存空間已滿';

  @override
  String get checkpointWhyUnreadable => '無法撤銷：讀不到檔案';

  @override
  String get checkpointWhyTooLarge => '無法撤銷：檔案太大';

  @override
  String get checkpointWhyRepository => '無法撤銷：位於另一個儲存庫';

  @override
  String get checkpointWhyIgnored => '無法撤銷：Git 忽略此檔案';

  @override
  String get checkpointWhyNotRecorded => '無法撤銷：沒有紀錄';

  @override
  String get checkpointWhySamePath => '同一個檔案的另一項變更：一次只能選一項';

  @override
  String get settingsGeneral => '一般';

  @override
  String get textSize => '文字大小';

  @override
  String get textSmall => '小';

  @override
  String get textDefault => '預設';

  @override
  String get textLarge => '大';

  @override
  String get textLarger => '更大';

  @override
  String get startTab => '打開 App 時';

  @override
  String get tabsSetting => '分頁';

  @override
  String get keepTabs => '保留各分頁的位置';

  @override
  String get keepTabsDetail => '關閉後，在手機上點分頁會回到它的列表。草稿會保留。';

  @override
  String get swipeTabs => '左右滑動切換分頁';

  @override
  String get swipeTabsDetail => '在手機上，於分頁的列表左右滑動，切換到相鄰的分頁。';

  @override
  String get motionEffects => '動態效果';

  @override
  String get motionEffectsSystem => '跟隨系統';

  @override
  String get motionEffectsFull => '完整';

  @override
  String get motionEffectsReduced => '減少';

  @override
  String get motionEffectsOff => '關閉';

  @override
  String get refreshRate => '更新率';

  @override
  String get refreshRateSystem => '跟隨系統';

  @override
  String get refreshRateSixty => '60 Hz';

  @override
  String get refreshRateHighest => '最高';

  @override
  String get refreshRateNote =>
      'pirc 會向 Android 要求這個更新率。Android 可能會用別的更新率，例如在省電時。更新率高會比較耗電。';

  @override
  String get interaction => '互動';

  @override
  String get avatarMovement => '頭像移動';

  @override
  String get avatarMovementDetail => '開啟對話時，頭像飛到標題。';

  @override
  String get characterReveal => '逐字顯示回覆';

  @override
  String get characterRevealDetail => '已收到的文字會逐字出現。';

  @override
  String get idleMotion => '自然待命動作';

  @override
  String get idleMotionDetail => '待命時的眨眼與小動作。';

  @override
  String get hapticFeedback => '觸覺回饋';

  @override
  String get hapticFeedbackDetail => '操作時的輕微回饋。';

  @override
  String get potExpressions => 'Pot 表情';

  @override
  String get proactiveExpressions => '允許 pot 主動表達';

  @override
  String get proactiveExpressionsDetail => '在新回覆附上短暫表情。';

  @override
  String get settingsThisDevice => '這台裝置';

  @override
  String get thisDeviceWebHint => '留空則由 Gateway 依瀏覽器命名。';

  @override
  String get thisDeviceNameRule => '名稱需為 1 至 60 個字元。';

  @override
  String get thisDeviceSaved => '已儲存裝置名稱。';

  @override
  String get settingsAccount => '帳號與這台裝置';

  @override
  String get accountName => '帳號';

  @override
  String get accountGateway => 'Gateway';

  @override
  String get unpair => '取消配對這台裝置…';

  @override
  String get unpairTitle => '取消配對這台裝置？';

  @override
  String get unpairBody => '這台裝置的權杖和草稿會被移除。重新配對需要新的連結。';

  @override
  String get unpairConfirm => '取消配對';

  @override
  String get settingsAbout => '關於與更新';

  @override
  String get aboutApp => 'App 版本';

  @override
  String get aboutGateway => 'Gateway 版本';

  @override
  String get aboutLicences => '授權';

  @override
  String get aboutStartupTitle => '啟動時間';

  @override
  String get aboutStartupChatList => '第一次顯示聊天列表';

  @override
  String get aboutStartupThread => '第一次顯示對話';

  @override
  String get aboutStartupWorkList => '第一次顯示工作列表';

  @override
  String aboutStartupCold(String cached, String fresh) {
    return '冷啟動 · 已存內容 $cached · Gateway 回應 $fresh';
  }

  @override
  String aboutStartupWarm(String cached, String fresh) {
    return '熱啟動 · 已存內容 $cached · Gateway 回應 $fresh';
  }

  @override
  String aboutStartupMs(int ms) {
    return '$ms 毫秒';
  }

  @override
  String get aboutStartupNone => '尚無';

  @override
  String get settingsAi => 'AI';

  @override
  String get settingsProviders => '模型供應商與預設模型';

  @override
  String get settingsMemory => '記憶';

  @override
  String get settingsModes => '模式';

  @override
  String get settingsNotificationsAndAccess => '通知與權限';

  @override
  String get settingsNotifications => '通知';

  @override
  String get settingsCalendar => '行事曆與 agent 權限';

  @override
  String get accessProvidersReason => '變更模型供應商需要先在瀏覽器短暫核准。';

  @override
  String get providersDefaultModel => '預設模型';

  @override
  String get providersList => '供應商';

  @override
  String get providerChatGptPlan => 'OpenAI（ChatGPT 訂閱額度）';

  @override
  String providersRow(String api, int count) {
    return '$api · $count 個模型';
  }

  @override
  String get providersReplaceKey => '更換 API key';

  @override
  String get providersRemove => '移除';

  @override
  String providersRemoveTitle(String name, String id) {
    return '移除 $name（$id）？';
  }

  @override
  String get providersRemoveBody => '它儲存的 API key 和模型會從這個 Gateway 移除。';

  @override
  String get providersAdd => '新增供應商';

  @override
  String get providersAccounts => '帳號';

  @override
  String get providersConnected => '已登入';

  @override
  String get providersNotConnected => '未登入';

  @override
  String get providersSignOut => '登出';

  @override
  String get providersSignIn => '登入';

  @override
  String get providersApiKey => 'API key';

  @override
  String get providersPreset => '供應商';

  @override
  String get providersId => '在這個 Gateway 的名稱';

  @override
  String get providersBaseUrl => 'API 位址';

  @override
  String get providersBaseUrlHint => '只有要經由代理伺服器時才需要修改。API key 會送到這個位址。';

  @override
  String get providersBaseUrlLocalHint =>
      '這是從 Gateway 連過去的位址：localhost 指的是 Gateway 所在的電腦或容器。';

  @override
  String get providersBaseUrlInvalid =>
      '請輸入以 http:// 或 https:// 開頭的位址，不可包含帳號、密碼、? 或 #。';

  @override
  String get providersChangeConnection => '變更';

  @override
  String get providersIdInvalid => '最多 80 個英文字母、數字、句點、底線或連字號，且要以字母或數字開頭。';

  @override
  String get providersIdTaken => '已經有其他供應商使用這個名稱。';

  @override
  String providersModelsChosen(int chosen, int total) {
    return '已選 $chosen / $total 個模型';
  }

  @override
  String get providersModelSearch => '搜尋模型';

  @override
  String get providersSelectAll => '全選';

  @override
  String get providersClearAll => '全部取消';

  @override
  String get providersSelectShown => '選取搜尋結果';

  @override
  String get providersClearShown => '取消搜尋結果';

  @override
  String providersModelsUpTo(int max) {
    return '最多可以加入 $max 個模型。';
  }

  @override
  String providersModelsAtLimit(int max) {
    return '已達上限 $max 個模型。要選別的，請先取消一個。';
  }

  @override
  String get providersModelChooseOne => '請至少選一個模型。';

  @override
  String get providersNoModelMatch => '沒有符合搜尋的模型。';

  @override
  String get providersPrice => '價格';

  @override
  String providersPriceSet(String model) {
    return '設定 $model 的價格';
  }

  @override
  String get providersPriceHint => '每百萬 token 的美元價格。全部留空表示沒有價格。';

  @override
  String get providersPriceInput => '輸入';

  @override
  String get providersPriceOutput => '輸出';

  @override
  String get providersPriceCacheRead => '快取讀取（選填）';

  @override
  String get providersPriceCacheWrite => '快取寫入（選填）';

  @override
  String get providersPriceInvalid => '請輸入零或以上的數字。';

  @override
  String providersPriceNote(String input, String output) {
    return '輸入 US\$$input、輸出 US\$$output';
  }

  @override
  String get providersNoEndEvent => '伺服器不送結束訊號';

  @override
  String get providersNoEndEventDetail =>
      '只有在這個伺服器的回覆一律顯示為中斷時才開啟。開啟後，被截斷的回覆看起來會像是完整的。';

  @override
  String providersMoreModels(int count) {
    return '這個位址的模型比列出的 $count 個更多。其他模型請加在 models.json。';
  }

  @override
  String get providersNoModels => '這個位址沒有列出任何模型。';

  @override
  String providersNotSaved(String reason) {
    return '沒有儲存：$reason';
  }

  @override
  String get providersAddUnknown => '不確定 Gateway 是否已儲存這個供應商。';

  @override
  String get providersAddNotSaved => '供應商沒有儲存，可以再試一次。';

  @override
  String get providersFindModels => '尋找模型';

  @override
  String get providersEditModels => '編輯模型';

  @override
  String get providersListingModels => '正在向位址查詢模型…';

  @override
  String providersListFailed(String reason) {
    return '無法列出模型。$reason\n仍可移除已儲存的模型。';
  }

  @override
  String get providersModelNotListed => '位址目前未列出';

  @override
  String get providersChangedElsewhere =>
      '這個供應商已在其他地方變更。已保留你的選擇，套用在目前儲存的內容上。請確認後再儲存一次。';

  @override
  String get providersGoneElsewhere => '這個供應商已被移除，或無法再從這裡變更。沒有儲存任何內容。';

  @override
  String get providersEditUnknown => '不確定 Gateway 是否已儲存這次變更。';

  @override
  String get providersEditNotSaved => '變更沒有儲存，可以再試一次。';

  @override
  String get providersRemoveUsedTitle => '要移除使用中的模型嗎？';

  @override
  String get providersRemoveUsedAfter => '儲存之後：';

  @override
  String get providersKeyUnknown => '不確定 Gateway 是否已儲存 API key，可以再儲存一次。';

  @override
  String get providersSignInNote => '請在供應商自己的頁面登入。要開啟的網址和要輸入的內容會顯示在這裡。';

  @override
  String get providersCopyAddress => '複製網址';

  @override
  String get providersCopyCode => '複製驗證碼';

  @override
  String providersSignInCode(String code) {
    return '驗證碼：$code';
  }

  @override
  String get providersSignInWaiting => '等待登入完成';

  @override
  String get providersSignInExpired => '登入已逾時。請重新開始。';

  @override
  String get providersSignInGone => '這次登入已經不存在，例如 Gateway 重新啟動過。請重新開始。';

  @override
  String get providersSignInCancelled => '這次登入已取消，可能是被較新的登入取代。要繼續的話請重新開始。';

  @override
  String get providersSignInAccessEnded =>
      '瀏覽器核准的存取權已經結束，這次登入因此停止。請先請求存取，再重新登入。';

  @override
  String get providersSignInUnreachable => '連不上 Gateway，正在重試。';

  @override
  String get providersSignInStartAgain => '重新開始';

  @override
  String get providersSignInFailed => '登入沒有成功。';

  @override
  String providersSignInTo(String name) {
    return '登入 $name';
  }

  @override
  String get providersConsent => '我同意這個供應商透過 pirc 使用的條款。';

  @override
  String get providersOpenAddress => '開啟這個網址並登入：';

  @override
  String get providersSignedIn => '已登入。';

  @override
  String get providersContinueChatGpt => '使用 ChatGPT 繼續';

  @override
  String get providersChatGptPlanNote => '未登入。使用你的 ChatGPT 方案內含的用量。';

  @override
  String get providersChatGptConnected => '已登入，使用你的 ChatGPT 方案。';

  @override
  String get providersChatGptEnded => 'ChatGPT 登入已結束，請重新登入。';

  @override
  String get providersChatGptUpgrade => '請重新登入，改用 OpenAI 官方登入方式';

  @override
  String get providersChatGptSignInNote =>
      '這會使用你的 ChatGPT 方案內含的用量。請在 OpenAI 自己的頁面登入，要開啟的網址會顯示在這裡。';

  @override
  String get providersChatGptOtherAccount => '改用其他帳號或工作區';

  @override
  String get providersChatGptPaste =>
      '如果瀏覽器在另一台裝置上，127.0.0.1 的頁面在那裡會打不開。請複製它的完整網址並貼到這裡。';

  @override
  String get providersChatGptDeclined => 'ChatGPT 登入未獲同意。';

  @override
  String get providersChatGptPlanNotGranted =>
      'ChatGPT 沒有授權使用你的方案，因此尚未登入。請再試一次並允許使用。';

  @override
  String get providersChatGptAccountMismatch =>
      '這是另一個 ChatGPT 帳號或工作區，和這裡保留的不同。如要更換，請選取「改用其他帳號或工作區」。';

  @override
  String get providersChatGptUnverified => '無法驗證登入回應，請再試一次。';

  @override
  String get providersChatGptRevocationUnconfirmed =>
      '已在這裡登出，但 OpenAI 未確認。若要確保中斷連結，請到 ChatGPT 設定中移除 pirc。';

  @override
  String get providersManageUsage => '管理用量';

  @override
  String get providersManageUsageNote => '開啟你的 ChatGPT 用量頁面';

  @override
  String get chatGptPlanUsing => '使用 ChatGPT 方案';

  @override
  String get chatGptPlanIntroTitle => '你正在使用 ChatGPT 方案';

  @override
  String get chatGptPlanIntro =>
      '這個帳號的模型會使用你 ChatGPT 方案內含的用量，pirc 不會另外收費。你可以在 ChatGPT 的設定查看和管理用量。';

  @override
  String get chatGptPlanGotIt => '知道了';

  @override
  String get providersReplyDetail => '回覆詳細程度';

  @override
  String get providersReplyDetailNote => 'ChatGPT 帳號的回覆。從下一次請求起套用。';

  @override
  String get providersReplyDetailLow => '低';

  @override
  String get providersReplyDetailMedium => '中';

  @override
  String get providersReplyDetailHigh => '高';

  @override
  String get memoryRestore => '還原';

  @override
  String get memoryForget => '忘記';

  @override
  String get memoryProposals => '等你回答';

  @override
  String get memoryReject => '拒絕';

  @override
  String get memoryApprove => '核准';

  @override
  String get memoryProposalAdd => '新增到記憶';

  @override
  String get memoryProposalReplace => '修改一則記憶';

  @override
  String get memoryProposalRemove => '移除一則記憶';

  @override
  String get memoryProposalNow => '目前內容';

  @override
  String get memoryProposalNew => '建議內容';

  @override
  String get memoryProposalWords => '你說的話';

  @override
  String memoryProposalWordsIn(String chat) {
    return '你在「$chat」說的話';
  }

  @override
  String get memoryAboutYou => '關於你';

  @override
  String get memoryNone => '還沒有。';

  @override
  String get memoryNotes => '筆記';

  @override
  String get memoryRemoved => '已移除';

  @override
  String get projectNotes => '專案筆記';

  @override
  String projectNotesCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 則筆記',
      zero: '沒有筆記',
    );
    return '$_temp0';
  }

  @override
  String get projectNotesOffline => 'Node 離線';

  @override
  String get projectNotesGatewayCopy =>
      'Node 目前離線。這是 Gateway 上的副本，Node 上線後才能忘記筆記。';

  @override
  String get projectNotesNodeUpdate => '更新 Node 後才能在這裡忘記筆記。目前顯示 Gateway 上的副本。';

  @override
  String get projectNotesNotStarted => '這個儲存庫的對話執行過之後，才能忘記筆記。';

  @override
  String get projectNotesRolledBack =>
      'Node 上的筆記比 Gateway 的副本舊，例如從備份還原之後。選擇從哪一份開始之前，對話不會拿到筆記。';

  @override
  String get projectNotesFromNode => '從 Node 的副本開始';

  @override
  String get projectNotesFromNodeLoses =>
      '備份之後學到的筆記會遺失。逐則忘記的筆記維持忘記。備份之後一次全部忘記的筆記會回來。';

  @override
  String get projectNotesFromGateway => '從 Gateway 的副本開始';

  @override
  String get projectNotesFromGatewayLoses =>
      '還原的筆記會失去與原始訊息的連結；Node 上有而 Gateway 已經沒有的內容也會遺失。';

  @override
  String get projectNotesShared => '其他人在這個儲存庫也有筆記。';

  @override
  String get projectNotesStart => '開始';

  @override
  String get projectNotesReplaced => '已被較新的筆記取代';

  @override
  String get projectNotesRemoveAll => '忘記全部筆記';

  @override
  String get projectNotesRemoveAllMessage => '你在這個儲存庫的筆記會全部忘記，無法復原。';

  @override
  String projectNotesOmitted(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '因篇幅限制，每次請求會略過 $count 則筆記；最新、最相關的優先。',
    );
    return '$_temp0';
  }

  @override
  String get projectNotesNone => '沒有筆記。';

  @override
  String get projectNotesSkipped => '未能學習的對話';

  @override
  String get projectNotesSkippedInvalid => '模型沒有給出可用的回答';

  @override
  String get projectNotesSkippedCutOff => '模型的回答被截斷';

  @override
  String get projectNotesSkippedTooLarge => '這段對話太大';

  @override
  String get pushTargets => '通知送到哪裡';

  @override
  String get pushNone => '還沒有裝置接收通知。';

  @override
  String get pushFailing => '傳送失敗';

  @override
  String get pushSendTest => '送出測試通知';

  @override
  String pushSent(int count) {
    return '已送到 $count 個目標。';
  }

  @override
  String get notificationChecking => '正在重新連線並取得最新狀態';

  @override
  String get notificationHandled => '這項已經處理過了';

  @override
  String get notificationExpired => '問題已過期';

  @override
  String get notificationExpiredDetail => '已無法再回答。';

  @override
  String get notificationOffline => '無法確認最新狀態';

  @override
  String notificationChoiceKept(String choice) {
    return '已保留你的選擇：$choice';
  }

  @override
  String get notificationOpenConversation => '開啟對話';

  @override
  String get answerSheetTitle => '確認你的回答';

  @override
  String answerSheetCheckedHere(String time) {
    return '來自通知 · $time 已重新確認：問題仍有效，控制權在此裝置';
  }

  @override
  String answerSheetChecked(String time) {
    return '來自通知 · $time 已重新確認：問題仍有效';
  }

  @override
  String answerSheetControlledBy(String name) {
    return '由 $name 控制中。取得控制權後才能送出。';
  }

  @override
  String get answerSheetTakeControl => '取得控制權';

  @override
  String get answerSheetSend => '送出答案';

  @override
  String get pushThisPhoneOn => '此手機會收到通知';

  @override
  String get pushThisPhoneOff => '此手機不會收到通知';

  @override
  String get pushConnecting => '正在連線推播服務…';

  @override
  String get pushSetupFailed => '無法設定推播';

  @override
  String pushLastDelivered(String time) {
    return '最後成功 $time';
  }

  @override
  String get pushThisDevice => '這支手機';

  @override
  String get pushOn => '推播通知';

  @override
  String get pushDistributor => '推播服務';

  @override
  String get pushChooseDistributor => '選擇';

  @override
  String get pushNoDistributor =>
      '沒有安裝 UnifiedPush 推播服務。請先安裝一個（例如 ntfy），再回來開啟推播。';

  @override
  String get pushConflict => '這些設定已在別處變更。目前的值已顯示；請再變更一次。';

  @override
  String get pushTargetGone => 'Gateway 已沒有這支手機。請關閉推播再開啟。';

  @override
  String get pushCategories => '通知類別';

  @override
  String get pushCategoryNeedsYou => '需要你回應';

  @override
  String get pushCategoryNeedsYouNote => '問題、錯過的排程、模型核准、預算申請、交接';

  @override
  String get pushCategoryDone => '完成';

  @override
  String get pushCategoryDoneNote => '完成的排程、pot 的回覆、pot 注意到的事';

  @override
  String get pushCategoryProgress => '進度';

  @override
  String get pushCategoryProgressNote => 'pot 開啟工作';

  @override
  String get pushCategoryCalendar => '行事曆提醒';

  @override
  String get pushCategoryCalendarNote => '你的事件提醒';

  @override
  String get pushLevelImmediate => '立即';

  @override
  String get pushLevelDigest => '摘要';

  @override
  String get pushLevelOff => '不通知';

  @override
  String get pushDigestAt => '摘要時間';

  @override
  String get pushDigestAtNote => '設為摘要的項目每天一起送達一次。';

  @override
  String get pushQuietHours => '勿擾時段';

  @override
  String get pushQuietHoursNote => '需要你回應的項目靜音送達；完成與進度等勿擾結束時的摘要。';

  @override
  String get pushQuietStart => '開始';

  @override
  String get pushQuietEnd => '結束';

  @override
  String get pushLockScreen => '鎖定畫面';

  @override
  String get pushLockScreenShows => '顯示';

  @override
  String get pushLockHidden => '隱藏內容';

  @override
  String get pushLockTitle => '只顯示標題';

  @override
  String get pushLockFull => '全部';

  @override
  String get pushLockScreenNote =>
      'Android 的鎖定畫面設定隱藏敏感通知內容時，才只會顯示標題（設定 → 通知 → 鎖定畫面上的通知）。未開啟該設定時 Android 會顯示整則通知；「隱藏內容」則一律不顯示。';

  @override
  String pushTimeZone(String zone) {
    return '時間以 $zone 計算。';
  }

  @override
  String get pushThisBrowser => '這個瀏覽器';

  @override
  String get pushWebOn => '這個瀏覽器會收到通知';

  @override
  String get pushWebOff => '這個瀏覽器不會收到通知';

  @override
  String get pushWebAsking => '正在等你回答瀏覽器的詢問…';

  @override
  String get pushWebTurningOn => '正在開啟…';

  @override
  String get pushWebTurningOff => '正在關閉…';

  @override
  String get pushWebShared =>
      '共用電腦上不開啟：通知會顯示名稱和訊息內容，關閉分頁後仍會送達。要使用通知，請到「設定 → 帳號與這台裝置」關閉「這是共用電腦」。';

  @override
  String get pushWebInsecure => '通知需要 https。請用 pirc 的 https 網址開啟。';

  @override
  String get pushWebHomeScreen =>
      '在 iPhone 和 iPad 上，只有加入主畫面的 pirc 能收到通知（需 iOS 16.4 以上）。請從分享選單加入主畫面，再從主畫面開啟。';

  @override
  String get pushWebUnsupported => '這個瀏覽器不支援 Web Push。無痕視窗也可能停用它。';

  @override
  String get pushWebBlocked => '瀏覽器封鎖了這個網站的通知。只能在瀏覽器的網站設定中重新允許。';

  @override
  String get pushWebDismissed => '沒有允許通知。請重試並選擇允許。';

  @override
  String get pushWebUnanswered => '瀏覽器沒有回應。請查看網址列附近的權限詢問，再重試。';

  @override
  String get pushWebNoWorker => 'pirc 的背景服務沒有在這個瀏覽器執行。請重新載入頁面後再重試。';

  @override
  String get pushWebSubscribeFailed =>
      '瀏覽器無法向它的推播服務註冊。請確認網路後重試。有些瀏覽器會在隱私權設定中封鎖推播服務。';

  @override
  String get pushWebGatewayRefused => 'Gateway 沒有接受這個瀏覽器。請重試。';

  @override
  String get pushWebGatewayUnknown => '不確定 Gateway 是否收到這個瀏覽器的訂閱。請重試。';

  @override
  String get pushWebTurnOffFailed => '瀏覽器無法關閉通知。請重試，或在瀏覽器設定中封鎖這個網站的通知。';

  @override
  String get pushWebStillListed =>
      '這個瀏覽器不會再收到通知，但無法告知 Gateway，它可能仍列著這個瀏覽器。通知送不到時 Gateway 會自行移除，也可以在「通知送到哪裡」移除。';

  @override
  String get pushWebDropped => '瀏覽器已捨棄這個訂閱。請重新開啟通知。';

  @override
  String get pushWebKeyChanged => 'Gateway 的推播金鑰已變更，這個訂閱無法再使用。請重新開啟通知。';

  @override
  String get pushWebGone => 'Gateway 已沒有這個瀏覽器。請重新開啟通知。';

  @override
  String get pushWebUnconfirmed => 'Gateway 尚未確認這個瀏覽器。請重試。';

  @override
  String get pushWebTurnOnAgain => '重新開啟';

  @override
  String get pushWebTestUnknown => '不確定測試通知是否已送出。請確認這個瀏覽器的通知。';

  @override
  String get pushPermissionTitle => '權限';

  @override
  String get pushPermissionGranted => 'pirc 可以顯示通知';

  @override
  String get pushPermissionDenied => 'Android 不允許 pirc 顯示通知';

  @override
  String get pushPermissionAsk => '允許';

  @override
  String get pushChannelsNote => '聲音、震動與彈出方式由 Android 通知類別管理。';

  @override
  String get pushOpenSystemSettings => '開啟系統通知設定';

  @override
  String get pushStyle => '樣式';

  @override
  String get quickReplyOverlay => '下方快速回應視窗';

  @override
  String get quickReplyOverlayNote =>
      '在其他 App 上層顯示問題與選項，先確認最新狀態才可送出。需要「顯示在其他應用程式上層」權限；未授權時改用一般通知。';

  @override
  String get quickReplyOverlayWaiting => '在允許「顯示在其他應用程式上層」之前保持關閉。';

  @override
  String get calendarAllowRead => 'agent 可以讀取行事曆';

  @override
  String get calendarAllowPropose => 'agent 可以提議變更';

  @override
  String get calendarAllowProposeNote => '每個變更都會在對話中等你回答。';

  @override
  String get modesNoWarnings => 'Gateway 目前不回報模式檔案和警告，請看它的記錄。';

  @override
  String get transitionTitle => '切換主機中';

  @override
  String get transitionCancelled => '已取消切換，工作留在原處。';

  @override
  String get transitionStopping => '停止原主機上的工作';

  @override
  String get transitionRevoking => '確認已撤銷原本的權限';

  @override
  String get transitionPreparing => '準備新主機';

  @override
  String get transitionSwitched => '已切換';

  @override
  String get transitionSourceOffline => '原主機離線。原主機確認前，新主機上不會開始任何事。';

  @override
  String get transitionNeedsAck => '有些存取權無法證明已移除。';

  @override
  String get transitionNeedsAuthority => '切換的授權已過期，請更新後繼續。';

  @override
  String get transitionUncertain => '不確定上一步是否送達，正在等主機。';

  @override
  String get transitionBlocked => '舊環境仍有工作在執行。要等它停止，切換才能繼續。';

  @override
  String get transitionReviewRequired => '你確認過的內容已經改變，所以切換沒有開始。請取消後重新預覽。';

  @override
  String transitionCancelling(String host) {
    return '正在取消，等待 $host。';
  }

  @override
  String get transitionNothingStarted => '新環境尚未啟動任何工作。';

  @override
  String get transitionAccessUnproven => '無法證明舊的存取權已移除。';

  @override
  String transitionAckAll(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '繼續代表你確認以下全部 $count 個項目：',
    );
    return '$_temp0';
  }

  @override
  String transitionItem(String what, int count) {
    return '$what：$count';
  }

  @override
  String transitionItemWhy(String what, int count, String why) {
    return '$what：$count，$why';
  }

  @override
  String get transitionItemBrowser => '瀏覽器';

  @override
  String get transitionItemHostCommand => '在主機上核准執行的指令';

  @override
  String get transitionItemHostTerminal => '主機上的終端機';

  @override
  String get transitionItemTerminal => '終端機';

  @override
  String get transitionItemSandbox => '沙箱內的程序';

  @override
  String get transitionItemProxy => '網路存取';

  @override
  String get transitionItemContainment => '這台主機無法圈限的程序';

  @override
  String get transitionItemLegacy => '開始記錄之前的工作';

  @override
  String get transitionItemUnattributed => '無法對應到資料夾的工作';

  @override
  String get transitionWhyUnwatched => '已無人監看';

  @override
  String get transitionWhyUnconfirmed => '未確認已停止';

  @override
  String get transitionWhyRunning => '仍在執行';

  @override
  String get transitionWhyEffects => '影響可能仍在';

  @override
  String get transitionErrorControl => '另一台裝置正在控制。';

  @override
  String get transitionErrorChangedList => '需要確認的清單已改變，請重新檢視。';

  @override
  String get transitionErrorUnproven => '尚未確認舊的存取權已移除。';

  @override
  String get transitionErrorFinished => '切換已經完成。';

  @override
  String get transitionErrorCancelled => '切換已經取消。';

  @override
  String get transitionErrorStopping => '工作仍在停止中，請稍後再試。';

  @override
  String get transitionErrorOther => '這個步驟沒有完成，切換狀態不變。';

  @override
  String get transitionPlanChanged => '計畫已變更，請重新預覽。';

  @override
  String get transitionAcknowledge => '仍然繼續';

  @override
  String get transitionReauthorize => '更新授權';

  @override
  String get transitionCancel => '取消切換';

  @override
  String get composerTransitioning => '切換主機中，草稿已保留。';

  @override
  String get envFolders => '資料夾與權限';

  @override
  String get envRead => '唯讀';

  @override
  String get envReadAroundWorkspace => '唯讀。裡面的工作區仍可寫入。';

  @override
  String get envWrite => '可以修改';

  @override
  String get envDeny => '不可存取';

  @override
  String get envRevoke => '移除';

  @override
  String get envAddFolder => '加入資料夾';

  @override
  String get envFolderNext => '下一則訊息開始生效。執行中的工作維持原本的權限。';

  @override
  String get envFolderNextWaiting =>
      '變更從下一則訊息開始生效。正在執行的工作（包括背景工作）和開著的終端機維持原本的權限。';

  @override
  String get envFolderDenyStops => '會停止這段對話正在執行的工作。';

  @override
  String get envFolderPath => '主機上的資料夾路徑';

  @override
  String get envSwitch => '切換主機…';

  @override
  String get envSwitchTo => '切換到';

  @override
  String envPreviewTitle(String target) {
    return '切換到 $target？';
  }

  @override
  String get envPreviewStops => '原主機上執行中的工作、終端和瀏覽器會停止。';

  @override
  String get envPreviewStays => '對話、任務和草稿會保留。檔案不會複製。';

  @override
  String get envConfirm => '切換';

  @override
  String get envBlockedCrossNode => '還不能移到另一台主機。';

  @override
  String get envBlockedPendingWork => '這裡還有工作在執行。';

  @override
  String get envBlockedNode => '主機離線或不支援。';

  @override
  String get envBlockedUnchanged => '這就是目前的環境。';

  @override
  String get envBlockedResource => '目標缺少資料夾或資源。';

  @override
  String get envBlockedUnderWay => '已有一個切換正在進行。';

  @override
  String get envBlockedOverlap => '這個資料夾與需要檢視的資料夾重疊。';

  @override
  String get envBlockedPolicy => '新資料夾的主機規則不同。';

  @override
  String get envBlockedMode => '新資料夾不提供這個對話的模式。';

  @override
  String get envBlockedTarget => '主機無法設定新資料夾。';

  @override
  String get envBlockedOther => '目前無法進行這個切換。';

  @override
  String envPreviewUnobserved(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '有 $count 個先前的項目無法證明已停止，之後會請你確認。',
    );
    return '$_temp0';
  }

  @override
  String get scopeOccurrence => '只有這一次';

  @override
  String get scopeFollowing => '這次和之後';

  @override
  String get scopeSeries => '整個系列';

  @override
  String get eventNew => '新事件';

  @override
  String get eventEdit => '編輯';

  @override
  String get eventTitle => '標題';

  @override
  String get eventAllDay => '整天';

  @override
  String eventAllDaySpan(String first, String last) {
    return '整天，$first – $last';
  }

  @override
  String get eventStart => '開始（YYYY-MM-DD）';

  @override
  String get eventTime => '時間（HH:mm）';

  @override
  String get eventEnd => '結束（YYYY-MM-DD）';

  @override
  String get eventRepeat => '重複';

  @override
  String get repeatNone => '不重複';

  @override
  String get repeatDaily => '每天';

  @override
  String get repeatWeekly => '每週';

  @override
  String get repeatMonthly => '每月';

  @override
  String get repeatYearly => '每年';

  @override
  String get eventLocation => '地點';

  @override
  String get eventNotes => '備註';

  @override
  String timeZoneUse(String zone) {
    return '改用 $zone';
  }

  @override
  String timeZoneUseNote(String offset) {
    return '取代固定的 $offset。時鐘上的時間不變，並隨日光節約時間調整。';
  }

  @override
  String eventZone(String zone) {
    return '此事件的時區：$zone';
  }

  @override
  String eventTimesInZone(String zone) {
    return '表單中的時間使用 $zone。';
  }

  @override
  String eventSavedInCalendarZone(String zone, String time) {
    return '目前儲存的時間在你的行事曆（$zone）是 $time';
  }

  @override
  String get eventReminder => '提醒';

  @override
  String get reminderNone => '不提醒';

  @override
  String get reminderAtStart => '開始時';

  @override
  String get reminder10Minutes => '10 分鐘前';

  @override
  String get reminder1Hour => '1 小時前';

  @override
  String get reminder1Day => '1 天前';

  @override
  String get reminderCustom => '自訂時間';

  @override
  String get reminderMinutesLabel => '提前分鐘數';

  @override
  String get reminderAdd => '新增提醒';

  @override
  String get reminderInvalid => '請輸入 0 到 43200 之間的整數分鐘。';

  @override
  String get taskNew => '新 agent 任務';

  @override
  String get taskEdit => '編輯任務';

  @override
  String get taskPrompt => 'agent 要做的事';

  @override
  String get taskPickTarget => '選擇專案';

  @override
  String get taskRepeats => '重複';

  @override
  String get taskCron => '時間（cron）';

  @override
  String get taskCronHelp => '分 時 日 月 星期，例如 0 9 * * 1-5';

  @override
  String get taskAt => '時間';

  @override
  String get calendarNew => '新增';

  @override
  String get calendarPrevious => '上一段';

  @override
  String get calendarNext => '下一段';

  @override
  String get viewMonth => '月';

  @override
  String get viewWeek => '週';

  @override
  String get viewDay => '日';

  @override
  String get viewList => '清單';

  @override
  String get calendarToday => '今天';

  @override
  String get runGatewayStoppedStarting => 'Gateway 在啟動這次執行時停止了';

  @override
  String get runGatewayStoppedBefore => '任務送到 agent 之前 Gateway 就停止了';

  @override
  String get runAgentStoppedBefore => 'agent 接下任務前就停止了';

  @override
  String get runNoAnswer => '執行結束時沒有最後的回答';

  @override
  String runNotStarted(String reason) {
    return '無法開始這次執行：$reason';
  }

  @override
  String get taskMissed => '已錯過';

  @override
  String get taskMark => 'agent 任務';

  @override
  String get taskPlanned => '預定';

  @override
  String get taskDone => '完成';

  @override
  String get calendarItemGone => '這個項目已不在顯示的範圍內。';

  @override
  String get eventDeleteTitle => '刪除這個事件？';

  @override
  String get eventRepeats => '重複';

  @override
  String get taskAllowRun => '現在執行';

  @override
  String get taskDismiss => '略過';

  @override
  String get taskSkipAsk => '略過這次錯過的執行？';

  @override
  String get taskSkipAskNote => '這次不會執行。工作會在下次排定的時間再執行。';

  @override
  String get taskTargetGone => '已暫停：它的專案已不存在。請編輯並選擇新的專案。';

  @override
  String get taskPaused => '已暫停';

  @override
  String get taskRunNow => '立即執行';

  @override
  String get taskResume => '繼續';

  @override
  String get taskPause => '暫停';

  @override
  String get legendEvent => '個人事件';

  @override
  String calendarDayCount(String day, int count) {
    return '$day · $count 項';
  }

  @override
  String get calendarWeekEmpty => '這週沒有排程';

  @override
  String get calendarChooseMonth => '選擇月份';

  @override
  String get calendarYearLabel => '年份';

  @override
  String get calendarMonthLabel => '月份';

  @override
  String get projectRemove => '移除專案…';

  @override
  String get projectStillLoading => '正在等待專案載入。';

  @override
  String projectRemoveTitle(String name) {
    return '移除 $name？';
  }

  @override
  String get projectRemoveBody =>
      '它會從列表中移除，agent 任務會暫停。資料夾、檔案和紀錄都留在主機上；再次加入同一個資料夾即可恢復。';

  @override
  String get projectRemoveFreesBody =>
      '它會從列表中移除，agent 任務會暫停，也不再佔用主機的專案名額。資料夾、檔案和對話都留在主機上；再次加入同一個資料夾即可恢復。';

  @override
  String get projectRemoveWaiting => '已移除。等待主機回來後空出名額。';

  @override
  String get projectRemoveConfirm => '移除';

  @override
  String get projectRemoveOffline => '主機離線。請連上主機讓它確認專案已閒置，再試一次。';

  @override
  String get projectRemoveSwitchTarget => '有對話正在切換到這個專案。請先完成或取消那次切換。';

  @override
  String get projectConversations => '對話';

  @override
  String get projectResources => '資源';

  @override
  String get projectRules => '規則';

  @override
  String get capMemorySearch => '搜尋記憶';

  @override
  String get capRemoteRecall => '引用其他對話';

  @override
  String get capSchedules => '建立 agent 任務';

  @override
  String get capWebSearch => '搜尋網路';

  @override
  String get projectConfigChanged => '專案設定已變更，信任前請重新檢查。';

  @override
  String get projectConfigInvalid => '專案設定無效。';

  @override
  String configUnreadable(String file, String detail) {
    return '無法讀取 $file：$detail';
  }

  @override
  String configJson(String file, int line, int column, String detail) {
    return '$file 不是有效的 JSON（第 $line 行第 $column 欄）：$detail';
  }

  @override
  String configRequired(String expected) {
    return '必填（$expected）';
  }

  @override
  String configType(String expected, String received) {
    return '類型應為 $expected，實際是 $received';
  }

  @override
  String get configInteger => '必須是整數';

  @override
  String configOption(String options, String received) {
    return '必須是 $options 其中之一，實際是 \'$received\'';
  }

  @override
  String configAtMost(String value) {
    return '最多是 $value';
  }

  @override
  String configUnder(String value) {
    return '必須小於 $value';
  }

  @override
  String configCharactersAtLeast(String value) {
    return '至少要 $value 個字元';
  }

  @override
  String configCharactersOver(String value) {
    return '必須多於 $value 個字元';
  }

  @override
  String configCharactersAtMost(String value) {
    return '最多 $value 個字元';
  }

  @override
  String configCharactersUnder(String value) {
    return '必須少於 $value 個字元';
  }

  @override
  String configUnknownKeys(String keys) {
    return '不認得的欄位：$keys';
  }

  @override
  String errorProjectConfig(String detail) {
    return '專案設定無效：$detail';
  }

  @override
  String get projectConfigEmpty => '這個專案沒有需要信任的設定。';

  @override
  String get projectTrusted => '已信任：會執行它的 hooks 與設定。';

  @override
  String get projectNotTrusted => '未信任：不會執行它的 hooks 與設定。';

  @override
  String get projectUntrust => '取消信任';

  @override
  String get projectTrust => '信任';

  @override
  String projectCreated(String name) {
    return '已加入 $name。';
  }

  @override
  String get projectNew => '新專案';

  @override
  String get workStandalone => '獨立工作';

  @override
  String get workOwnFolder => '只看得到自己的資料夾';

  @override
  String workOwnFolderAnd(int count) {
    return '自己的資料夾，以及另外 $count 個';
  }

  @override
  String get workOwnFolderNote => '它只能讀取和修改自己的資料夾。需要更多時，在這裡加入資料夾。';

  @override
  String get workStandaloneEmpty => '不需要專案。送出第一則訊息時，會建立它自己的資料夾。';

  @override
  String workFolderMissing(String path) {
    return '這段對話的資料夾已經不在主機上：$path。資料夾回來之前不會執行任何內容。';
  }

  @override
  String get workFolderRestore => '重新建立空的資料夾';

  @override
  String get workPlaceTitle => '獨立工作的資料夾';

  @override
  String get workPlaceNote => '每個獨立工作都會在這裡有自己的資料夾。變更只影響新的工作，現有的資料夾留在原處。';

  @override
  String get workPlaceMissing => '這個資料夾不在了。等它回來或選擇另一個之後，才能開始新的獨立工作。';

  @override
  String workPlaceFolder(String host) {
    return '$host 上的資料夾';
  }

  @override
  String workPlaceUsual(String path) {
    return '改回 $path';
  }

  @override
  String get workPlaceOffline => '主機上線後才會顯示';

  @override
  String get projectHost => '主機';

  @override
  String get projectName => '名稱';

  @override
  String get projectPath => '主機上的資料夾';

  @override
  String get hostFolderBrowse => '瀏覽';

  @override
  String get hostFolderTitle => '選擇資料夾';

  @override
  String get hostFolderChoose => '選擇';

  @override
  String get hostFolderUp => '上一層';

  @override
  String get hostFolderSearch => '在這個資料夾裡搜尋';

  @override
  String get hostFolderNew => '新增資料夾';

  @override
  String get hostFolderNewName => '資料夾名稱';

  @override
  String get hostFolderCreate => '建立';

  @override
  String get hostFolderHidden => '顯示隱藏的資料夾';

  @override
  String get hostFolderEmpty => '這裡沒有資料夾。';

  @override
  String get hostFolderNoMatch => '沒有符合的資料夾。';

  @override
  String get hostFolderCut => '這個資料夾的內容太多，無法全部列出。請搜尋名稱，或直接輸入路徑。';

  @override
  String get hostFolderNoProject => '不能直接選這個資料夾。請打開裡面的一個資料夾，或新增一個。';

  @override
  String get projectFolderMade => '讓 pirc 建立';

  @override
  String get projectFolderMadeBody => '主機上 ~/pirc/projects 裡的新資料夾';

  @override
  String get projectFolderOwn => '選擇資料夾';

  @override
  String get projectFolderOwnBody => '主機上已經有的資料夾';

  @override
  String get projectNoHost =>
      '沒有可以放專案的主機連線中。聊天用的是另一個 Node。要加主機，請在放程式碼的電腦上安裝 pirc Node，步驟在安裝說明裡。';

  @override
  String projectOnHost(String host) {
    return '在 $host 上';
  }

  @override
  String get projectCreate => '加入';

  @override
  String get browserRecordings => '錄影';

  @override
  String get browserRecordingLoad => '載入';

  @override
  String browserRecordingEnded(String time) {
    return '錄影在 $time 結束，已儲存。';
  }

  @override
  String browserRecordingEndedEmpty(String time) {
    return '錄影在 $time 結束，沒有存下任何內容。';
  }

  @override
  String get browserRecordingFailed => '無法載入錄影。';

  @override
  String get browserRecordingOpen => '用其他 App 開啟';

  @override
  String browserRecordingSize(String megabytes) {
    return '$megabytes MB';
  }

  @override
  String get browserRecordingPlay => '在 App 內播放';

  @override
  String get recordingPlay => '播放';

  @override
  String get recordingPause => '暫停';

  @override
  String recordingPosition(String position, String duration) {
    return '$position／$duration';
  }

  @override
  String get recordingSpeed => '播放速度';

  @override
  String get recordingSave => '儲存到「下載」';

  @override
  String get recordingClose => '關閉播放器';

  @override
  String recordingSaved(String name) {
    return '已儲存到「下載」：$name。';
  }

  @override
  String get recordingSaveFailed => '無法儲存錄影。';

  @override
  String get recordingPlaybackFailed => '無法播放錄影。';

  @override
  String get imageLabel => '圖片';

  @override
  String get imageViewerRemove => '移除';

  @override
  String get pictureEdit => '編輯';

  @override
  String get pictureRestore => '還原原圖';

  @override
  String get pictureEditTitle => '編輯圖片';

  @override
  String get pictureEditFailed => '無法儲存這張圖片，請再試一次。';

  @override
  String get pictureCrop => '裁切';

  @override
  String get pictureDraw => '畫線';

  @override
  String get pictureRedo => '重做';

  @override
  String get pictureRotate => '向右旋轉';

  @override
  String get pictureShapeFree => '自由';

  @override
  String get pictureLineThin => '細線';

  @override
  String get pictureLineMedium => '中等線';

  @override
  String get pictureLineThick => '粗線';

  @override
  String get pictureColorRed => '紅色';

  @override
  String get pictureColorYellow => '黃色';

  @override
  String get pictureColorGreen => '綠色';

  @override
  String get pictureColorBlue => '藍色';

  @override
  String get pictureColorBlack => '黑色';

  @override
  String get pictureColorWhite => '白色';

  @override
  String get imageUnreadable => '無法顯示這張圖片。';

  @override
  String get statusCompleted => '已完成';

  @override
  String get statusStopped => '已停止';

  @override
  String get statusTimedOut => '逾時';

  @override
  String get statusPending => '等待中';

  @override
  String get statusStarting => '啟動中…';

  @override
  String get statusInProgress => '進行中';

  @override
  String get jobPreparing => '準備中';

  @override
  String get jobReady => '已就緒';

  @override
  String get jobOpened => '已開啟';

  @override
  String get jobStale => '已過期';

  @override
  String get jobInterrupted => '已中斷';

  @override
  String get operationRecorded => '已記錄';

  @override
  String get resultKindMarkdown => '文件';

  @override
  String get resultKindCode => '程式碼';

  @override
  String get resultKindTable => '表格';

  @override
  String get timeZone => '時區';

  @override
  String timeZoneDevice(String offset) {
    return '跟隨這台裝置（UTC$offset）';
  }

  @override
  String timeZoneUtc(String offset) {
    return 'UTC$offset';
  }

  @override
  String get timeZoneNote => '行事曆以這個時區顯示時間，並以它建立事件與工作。';

  @override
  String get newPotTitle => '新增 pots';

  @override
  String newPotStep(int step, String title) {
    return '$step / 4 · $title';
  }

  @override
  String get newPotStepLook => '外觀與個性';

  @override
  String get newPotStepWork => '工作內容';

  @override
  String get newPotStepReach => '能做什麼';

  @override
  String get newPotStepModels => '模型';

  @override
  String get newPotNext => '下一步';

  @override
  String newPotCreate(String name) {
    return '建立$name';
  }

  @override
  String get newPotCreatePlain => '建立';

  @override
  String get potThisPot => '它';

  @override
  String get potAvatarColors => '頭像顏色';

  @override
  String potAvatarColor(int n) {
    return '顏色 $n';
  }

  @override
  String get potAvatarUpload => '上傳圖片';

  @override
  String get potAvatarNote => '選擇顏色或上傳圖片。';

  @override
  String get potAvatarChoose => '換一張圖片';

  @override
  String get potAvatarRemove => '移除圖片';

  @override
  String get potAvatarUploading => '正在上傳圖片…';

  @override
  String get potGroupBasic => '基本';

  @override
  String get potName => '名字';

  @override
  String get potNameHint => '怎麼稱呼它';

  @override
  String get potGroupPersonality => '個性（soul）';

  @override
  String get potTemplateRigorous => '嚴謹';

  @override
  String get potTemplateConcise => '簡潔';

  @override
  String get potTemplateFriendly => '友善';

  @override
  String get potTemplateCustom => '自訂';

  @override
  String get potTemplateRigorousText => '精確細心，回答前先查證，不確定時直說，寧可正確也不求快。';

  @override
  String get potTemplateConciseText => '簡短直接，用最少的字回答，不寒暄。';

  @override
  String get potTemplateFriendlyText => '溫暖、鼓勵人，用平常的話說明，確認你對下一步沒有疑問。';

  @override
  String get potPersonalityHint => '它怎麼說話';

  @override
  String get potPersonalityNote => '個性只影響說話方式，不會給它任何權限。';

  @override
  String get potGroupAnswers => '回答長度';

  @override
  String get potAnswersShort => '簡短';

  @override
  String get potAnswersNormal => '一般';

  @override
  String get potAnswersDetailed => '詳細';

  @override
  String get potAnswersShortNote => '幾句話說完，長的內容會用檔案給你。';

  @override
  String get potAnswersNormalNote => '一兩段，附上重要的理由。';

  @override
  String get potAnswersDetailedNote => '先說結果，再說明理由、其他做法和要注意的地方。';

  @override
  String get potGroupPreview => '說話預覽';

  @override
  String get potPreviewRigorous =>
      '查到了：iPad 浮動鍵盤時 viewInsets 會回報 0。來源：Flutter MediaQuery 文件。';

  @override
  String get potPreviewConcise => '浮動鍵盤：viewInsets 是 0。';

  @override
  String get potPreviewFriendly =>
      '好消息，找到了！浮動鍵盤時 viewInsets 會是 0。要我帶你看文件裡的位置嗎？';

  @override
  String get potPreviewCustom => '這是我查到的浮動鍵盤與 viewInsets 的資料。';

  @override
  String get potPreviewNote => '預覽，不是真的回覆';

  @override
  String get potGroupIntro => '簡介';

  @override
  String get potIntroHint => '一句話說明它做什麼';

  @override
  String get potIntroNote => '顯示在聊天列表和 @ 選單，讓你和其他 pots 知道該找誰。';

  @override
  String get potGroupDescription => '工作說明';

  @override
  String get potDescriptionHint => '它該怎麼做事';

  @override
  String get potDescriptionNote => '告訴它怎麼做事。和個性一樣，寫在這裡不會給它權限。';

  @override
  String get potGroupResponsibilities => '負責的事';

  @override
  String get potAddResponsibility => '新增負責的事';

  @override
  String get potResponsibilityNew => '新增負責的事';

  @override
  String get potResponsibilityEdit => '負責的事';

  @override
  String get potResponsibilityTitle => '標題';

  @override
  String get potResponsibilityDetail => '細節（可不填）';

  @override
  String get potMoveUp => '上移';

  @override
  String get potMoveDown => '下移';

  @override
  String get potRemove => '移除';

  @override
  String potTooLong(int max) {
    return '最多 $max 個字';
  }

  @override
  String get potNameMissing => '請輸入名字';

  @override
  String get potGroupReach => '能做到哪裡';

  @override
  String get potReachAnswer => '只回答你';

  @override
  String get potReachAnswerDetail => '不主動觀察，也不能開始工作';

  @override
  String get potReachObserve => '觀察並提出建議';

  @override
  String get potReachObserveDetail => '只看你允許的範圍；建議要你決定才會做';

  @override
  String get potReachWork => '可以開始工作';

  @override
  String potReachWorkDetail(String name) {
    return '在預設位置開工作；每個工作都會標上$name的名字，並花它的額度';
  }

  @override
  String get potGroupObserve => '能看什麼';

  @override
  String get potObserveCalendar => '行事曆';

  @override
  String get potObserveCalendarDetail => '行事曆上的事件';

  @override
  String get potObserveSchedules => '排程';

  @override
  String get potObserveSchedulesDetail => '排程的執行與結果';

  @override
  String get potObserveWorkspace => '專案';

  @override
  String get potObserveProject => '聊天專案';

  @override
  String get potObserveSession => '工作';

  @override
  String get potSourceDeleted => '已刪除';

  @override
  String get potObserveWorkspaces => '專案';

  @override
  String get potObserveProjects => '聊天專案';

  @override
  String get potObserveSessions => '工作';

  @override
  String get potObserveAdd => '新增專案或工作';

  @override
  String get potObserveNothing => '沒有其他可新增的項目。';

  @override
  String get potObserveOff => '只回答你時，它不觀察任何東西。選「觀察並提出建議」才能讓它看更多。';

  @override
  String get potGroupDmSend => '私訊其他 pots';

  @override
  String get potGroupDmReceive => '接收其他 pots 的私訊';

  @override
  String get potDmAll => '所有 pots';

  @override
  String get potDmSelected => '選擇的';

  @override
  String get potDmOff => '關閉';

  @override
  String get potDmNoPots => '還沒有其他 pots。';

  @override
  String potDmNote(String name) {
    return '私訊都記在動態，你都看得到。關閉後，$name和其他 pots 只能在群組裡說話。';
  }

  @override
  String potDmOffNote(String name) {
    return '$name不會和其他 pots 私訊；群組裡的對話不受影響。';
  }

  @override
  String get potGroupWork => '開工';

  @override
  String get potWorkLocationAdd => '新增開工位置';

  @override
  String get potWorkLocationsNone => '沒有可新增的專案。';

  @override
  String get potAccessRead => '唯讀';

  @override
  String get potAccessWrite => '可讀寫';

  @override
  String potAccessLabel(String access) {
    return '權限：$access';
  }

  @override
  String potRemoveNamed(String name) {
    return '移除$name';
  }

  @override
  String get potMaxWorks => '同時進行的工作';

  @override
  String potMaxWorksValue(int count) {
    return '最多 $count 個';
  }

  @override
  String get potFewer => '減少';

  @override
  String get potMore => '增加';

  @override
  String potWorkNote(String name) {
    return '它開的每個工作都會標上「$name」，你隨時可以接管。';
  }

  @override
  String get potGroupBudget => '額度';

  @override
  String get potBudgetMoney => '每月金額';

  @override
  String get potBudgetTokens => '每天 token';

  @override
  String get potBudgetDollars => 'US\$';

  @override
  String get potBudgetTokenUnit => 'tokens';

  @override
  String get potBudgetInvalid => '請輸入大於 0 的數字';

  @override
  String get potBudgetNote =>
      '它自己和它開的工作都算在裡面；用完就停止開新工作並通知你。訂閱的用量會算進 token 上限；只有在開啟「顯示 API 等價價格」時才算進金額上限。';

  @override
  String get potBudgetNoneNote => '兩個上限都已關閉：它沒有自己的上限能讓它停止花費。「合計上限」（有設定的話）仍然適用。';

  @override
  String get potNoBudget => '沒有額度上限';

  @override
  String get potNoLimitsTitle => '要關掉兩個上限嗎？';

  @override
  String potNoLimitsBody(String name) {
    return '$name會自己醒來做事。兩個上限都關掉後，它沒有任何自己的上限能讓它停止花費；只有「合計上限」（有設定的話）或由你暫停它才會停。暫停不會停掉它已經開的工作，要停請到那個工作按停止。';
  }

  @override
  String get potNoLimitsConfirm => '兩個都關掉';

  @override
  String potNoLimitsApproveNote(String name) {
    return '$name現在沒有額度上限，沒有可以提高的上限。';
  }

  @override
  String potLimitOffApproveNote(String name) {
    return '$name的這項上限現在是關閉的，沒有可以提高的上限。';
  }

  @override
  String get potGroupReview => '自主檢視';

  @override
  String get potReviewOff => '關閉';

  @override
  String get potReviewDay => '1 天';

  @override
  String get potReviewTwoDays => '2 天';

  @override
  String get potReviewWeek => '1 週';

  @override
  String get potReviewNote => '多久自己回顧一次負責的事和工作。';

  @override
  String potReachNote(String name) {
    return '建立後都能在$name的設定裡改。權限改小時立即生效，進行中的工作會依新權限重新檢查。';
  }

  @override
  String potGroupOwnModels(String name) {
    return '$name自己用的模型';
  }

  @override
  String get potMainModel => '主模型';

  @override
  String potFallback(int n) {
    return '備援 $n';
  }

  @override
  String get potAddFallback => '新增備援';

  @override
  String get potRemoveFallback => '移除這個備援';

  @override
  String get potModelsNote =>
      '主模型不能用（額度用完、服務中斷、主機離線）時依序改用備援；切換會記在動態，主模型恢復後自動換回。';

  @override
  String get potNoModels => 'Gateway 還沒有提供模型。';

  @override
  String get potModelsLoading => '正在載入模型…';

  @override
  String get potPickModel => '選擇模型';

  @override
  String get potGroupThinking => '思考程度';

  @override
  String get potThinkingNone => '這個模型沒有思考程度';

  @override
  String get potThinkingAuto => '依情況自己調整';

  @override
  String get potThinkingAutoDetail => '平常用上面選的程度，需要時自己調高或調低';

  @override
  String potThinkingAutoOn(String level) {
    return '平常用「$level」。它覺得需要時會自己調高或調低，不會問你；每次調整都記在動態並寫出原因。';
  }

  @override
  String potThinkingAutoOff(String level) {
    return '一直用「$level」，不會自己改。';
  }

  @override
  String get potGroupWorkModels => '開工作時可以用的模型';

  @override
  String get potModeDirect => '直接用';

  @override
  String get potModeAsk => '先問你';

  @override
  String potModeLabel(String mode) {
    return '使用方式：$mode';
  }

  @override
  String potWorkModelsNote(String name) {
    return '要用更強的模型時，$name會開一個工作、選好模型，再跟它對話；那個工作會標上「$name」。設成「先問你」的模型，開工作前會等你核准。';
  }

  @override
  String potWorkModelsOffSettings(String reach, String section, String name) {
    return '「$section」選了「$reach」，$name不能開工作，也就不能用其他模型。要讓它用更強的模型，請在那裡改成「可以開始工作」。';
  }

  @override
  String potWorkModelsOff(String reach, String name) {
    return '上一步選了「$reach」，$name不能開工作，也就不能用其他模型。要讓它用更強的模型，回上一步改成「可以開始工作」。';
  }

  @override
  String get potHeaderAnswer => '只回答你';

  @override
  String get potHeaderObserve => '觀察中';

  @override
  String get potHeaderWork => '可以開工作';

  @override
  String potBudgetMonthUsed(String used, String limit) {
    return '本月 $used / $limit';
  }

  @override
  String potBudgetDayUsed(String used, String limit) {
    return '今天 $used / $limit tokens';
  }

  @override
  String potProfileOf(String name) {
    return '$name的資料';
  }

  @override
  String threadDayToday(String time) {
    return '今天 $time';
  }

  @override
  String threadDayYesterday(String time) {
    return '昨天 $time';
  }

  @override
  String threadComposerHint(String name) {
    return '傳訊息給$name…';
  }

  @override
  String threadReadOnlyDeleted(String name) {
    return '$name已刪除，這段對話只能閱讀。';
  }

  @override
  String threadReadOnlyArchived(String name) {
    return '$name已封存，這段對話只能閱讀。';
  }

  @override
  String threadRefused(String name, String reason) {
    return '沒有叫醒$name：$reason';
  }

  @override
  String get threadFailed => '無法載入這段對話。';

  @override
  String get cardReview => '查看';

  @override
  String get cardFailed => '無法載入這一項。';

  @override
  String cardUnknown(String kind) {
    return '這個版本的 App 無法顯示這一項（$kind）。';
  }

  @override
  String cardWorkCoordinatedBy(String name) {
    return '由$name協調';
  }

  @override
  String get cardWorkTakenOver => '你已接手';

  @override
  String get cardWorkMissing => '這個工作已不存在';

  @override
  String get cardWorkRunFinished => '執行結束';

  @override
  String get cardWorkRunFailed => '執行失敗';

  @override
  String get cardWorkResultUnknown => '結果未知';

  @override
  String get cardWorkCheckAgain => '重新查詢';

  @override
  String get chatChecksVerified => '檢查通過';

  @override
  String get chatChecksFailed => '檢查失敗';

  @override
  String get chatChecksChecking => '正在執行檢查';

  @override
  String get chatChecksUnknown => '無法確認檢查結果';

  @override
  String get chatChecksUnavailable => '此主機無法執行檢查';

  @override
  String get chatChecksReasonNodeOffline => '主機離線';

  @override
  String get chatChecksReasonRefused => '主機拒絕執行檢查';

  @override
  String get chatChecksReasonNotRun => '主機無法執行檢查';

  @override
  String get chatChecksReasonNodeLost => '與主機的連線中斷';

  @override
  String get chatChecksReasonGatewayRestarted => 'Gateway 重新啟動';

  @override
  String get chatChecksReasonNoAnswer => '主機未及時回應';

  @override
  String get chatChecksReasonSuperseded => '開始新的執行時已停止檢查';

  @override
  String get chatChecksReasonStopped => '已隨工作階段停止檢查';

  @override
  String get chatChecksReasonWorkspaceChanged => '檢查期間檔案有變動';

  @override
  String get chatChecksReasonNotChecked => '尚未執行檢查';

  @override
  String get chatChecksReasonOther => '無法確認檢查狀態';

  @override
  String workResultPassed(int count) {
    return '$count 通過';
  }

  @override
  String workResultFailed(int count) {
    return '$count 失敗';
  }

  @override
  String workResultSkipped(int count) {
    return '$count 略過';
  }

  @override
  String get runChecksUnverified => '執行結束';

  @override
  String get runChecksVerified => '檢查通過';

  @override
  String get runChecksFailed => '檢查失敗';

  @override
  String get runChecksChecking => '檢查中…';

  @override
  String get runChecksUnknown => '檢查結果未知';

  @override
  String get runChecksCheckAgain => '再檢查一次';

  @override
  String runChecksPassed(int count) {
    return '$count 通過';
  }

  @override
  String runChecksCountFailed(int count) {
    return '$count 失敗';
  }

  @override
  String runChecksSkipped(int count) {
    return '$count 略過';
  }

  @override
  String get runChecksDetails => '詳細資料';

  @override
  String get runChecksHideDetails => '收合詳細資料';

  @override
  String get runChecksLoadingDetails => '正在載入檢查輸出…';

  @override
  String get runChecksDetailsFailed => '無法載入檢查明細。';

  @override
  String get runChecksDetailsUnavailable => '已無法取得檢查明細。';

  @override
  String get runChecksDetailsOffline => '連線後才會載入檢查輸出。';

  @override
  String get runChecksOffline => '離線中，連線後才能再檢查一次。';

  @override
  String runChecksCheckAgainFailed(String message) {
    return '再檢查失敗：$message';
  }

  @override
  String get runChecksRefusedNoChecks => '這個專案尚未設定檢查。';

  @override
  String get runChecksRefusedRunChanged => '這個執行已不是最新，已重新整理結果。';

  @override
  String get runChecksRefusedUnavailable => '這台主機無法執行檢查。';

  @override
  String get runChecksRefusedRunning => '已有檢查正在執行。';

  @override
  String get runChecksCheckStatus => '確認狀態';

  @override
  String get runChecksActionUnknown => '無法確定檢查是否已開始，請先確認狀態再試一次。';

  @override
  String get runChecksReasonNodeOffline => '節點離線。';

  @override
  String get runChecksUnavailableOnHost => '此主機無法執行檢查';

  @override
  String get runChecksReasonRefused => '節點拒絕執行檢查。';

  @override
  String get runChecksReasonNotRun => '無法執行檢查。';

  @override
  String get runChecksReasonNodeLost => '與節點的連線中斷。';

  @override
  String get runChecksReasonGatewayRestarted => '檢查期間 Gateway 重新啟動。';

  @override
  String get runChecksReasonNoAnswer => '期限前未回報檢查結果。';

  @override
  String get runChecksReasonSuperseded => '因開始新的執行而停止檢查。';

  @override
  String get runChecksReasonStopped => '已隨工作階段停止。';

  @override
  String get runChecksReasonWorkspaceChanged => '檢查期間工作區的檔案有變動。';

  @override
  String get runChecksReasonNotChecked => '這次執行尚未進行檢查。';

  @override
  String get runChecksReasonOther => '檢查結果未知。';

  @override
  String get runChecksCheckPassed => '通過';

  @override
  String get runChecksCheckFailed => '失敗';

  @override
  String get runChecksCheckTimedOut => '逾時';

  @override
  String get runChecksCheckError => '無法執行';

  @override
  String get runChecksCheckFallback => '檢查';

  @override
  String runChecksExitCode(int code) {
    return '結束碼 $code';
  }

  @override
  String get runChecksOutputTruncated => '只保留最後一段輸出。';

  @override
  String get runChecksNoResults => '沒有記錄檢查結果。';

  @override
  String runChecksDurationSeconds(String seconds) {
    return '$seconds 秒';
  }

  @override
  String runChecksDurationMinutes(int minutes, int seconds) {
    return '$minutes 分 $seconds 秒';
  }

  @override
  String runChecksDurationHours(int hours, int minutes) {
    return '$hours 小時 $minutes 分';
  }

  @override
  String cardHandoverTitle(String pot) {
    return '$pot提議交接';
  }

  @override
  String cardHandoverTo(String to) {
    return '交給$to';
  }

  @override
  String get cardHandoverApplied => '已確認交接';

  @override
  String get cardHandoverRejected => '已拒絕交接';

  @override
  String get cardLoopTitle => '已暫停連鎖';

  @override
  String cardLoopBody(String pot, int wakes, int messages) {
    return '由$pot開始。上次有進展後，叫醒了 $wakes 次、傳了 $messages 則訊息。';
  }

  @override
  String cardLoopLastProgress(String time) {
    return '上次進展 $time';
  }

  @override
  String get cardLoopResume => '繼續';

  @override
  String get cardLoopStop => '停止連鎖';

  @override
  String get cardLoopPause => '暫停相關的 pots';

  @override
  String get cardLoopStopConfirm => '要停止這個連鎖嗎？等待中的訊息會丟棄，之後不能再繼續。';

  @override
  String get cardLoopResumed => '已繼續';

  @override
  String get cardLoopStopped => '已停止連鎖';

  @override
  String get cardLoopPotsPaused => '相關的 pots 已暫停';

  @override
  String get potActionMessage => '訊息';

  @override
  String get potActionPause => '暫停';

  @override
  String get potActionResume => '恢復';

  @override
  String get potActionHandOver => '交接';

  @override
  String get potActionActivity => '動態';

  @override
  String potHostsGroups(int count) {
    return '主持 $count 個群組';
  }

  @override
  String get potPausedBannerTitle => '已暫停。';

  @override
  String get potPausedBannerText => '不會觀察、建議或開新工作；負責的事與追蹤都保留。';

  @override
  String get potProfileNoResponsibilities => '還沒有負責的事。';

  @override
  String get potProfileMayDo => '能做什麼';

  @override
  String get potProfileObserveNothing => '還沒有';

  @override
  String get potProfileWorkPlaces => '在哪裡開工';

  @override
  String get potProfileNoPlaces => '還沒有';

  @override
  String potProfilePlace(String name, String access) {
    return '$name（$access）';
  }

  @override
  String potProfileMoneyMonth(String amount) {
    return '每月 $amount';
  }

  @override
  String potProfileTokensDay(String count) {
    return '每天 $count tokens';
  }

  @override
  String potProfileReviewDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '每 $count 天',
      one: '每天',
    );
    return '$_temp0';
  }

  @override
  String potProfileReviewHours(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '每 $count 小時',
      one: '每小時',
    );
    return '$_temp0';
  }

  @override
  String potProfileReviewMinutes(int count) {
    return '每 $count 分鐘';
  }

  @override
  String get potProfileReviewWeekly => '每週';

  @override
  String get potListSeparator => '、';

  @override
  String get potProfileActivity => '最近動態';

  @override
  String get potProfileSeeAll => '查看全部';

  @override
  String get potProfileNoActivity => '還沒有動態。';

  @override
  String get potProfileMemory => '記憶';

  @override
  String get potProfileForget => '忘記';

  @override
  String get potProfileNoMemory => '還沒有筆記。';

  @override
  String potProfileMemoryNote(String name, String used, String budget) {
    return '$name自己記下的筆記，其他 pot 看不到。已用 $used / $budget 字。';
  }

  @override
  String potProfileMemoryPrompt(String name) {
    return '只有確認過的筆記會在每次開始時交給$name；其他筆記它要搜尋才會看到。';
  }

  @override
  String get potNoteOriginUser => '寫於你開始的執行';

  @override
  String get potNoteOriginPot => '寫於 pot 觸發的執行';

  @override
  String get potNoteOriginEvent => '寫於事件觸發的執行';

  @override
  String get potNoteOriginSelf => '寫於自己開始的執行';

  @override
  String get potNoteOriginSystem => '寫於系統的執行';

  @override
  String get potNoteOriginUnknown => '來源不明';

  @override
  String get potNoteTooLong => '筆記最多 2,000 字。';

  @override
  String get potNoteTrustClean => '當時沒有讀過外部內容';

  @override
  String get potNoteTrustExternal => '當時讀過外部內容';

  @override
  String get potNoteConfirmed => '已確認';

  @override
  String get potNotePromote => '確認';

  @override
  String get potNoteUnpromote => '取消確認';

  @override
  String get potNoteEdit => '編輯';

  @override
  String get potNoteEditTitle => '編輯筆記';

  @override
  String get potNotePromoteTitle => '確認這則筆記？';

  @override
  String potNotePromoteExternal(String name) {
    return '$name寫下這則筆記時已讀過外部內容。確認後，$name每次開始時都會拿到它，它的對話也會算作讀過外部內容。';
  }

  @override
  String get potNoteConflict => '這則筆記在別處改過了，已重新讀取，請再試一次。';

  @override
  String get activityToYou => '你';

  @override
  String potPauseTitle(String name) {
    return '暫停$name？';
  }

  @override
  String get potPauseWhile => '暫停期間';

  @override
  String get potPauseNoDelivery => '不會收到新的訊息或事件';

  @override
  String get potPauseNoDeliveryDetail => '訊息會等你恢復它後送達；期間的事件會整理成一份摘要送給它';

  @override
  String get potPauseWait => '自主檢視與提醒先等著';

  @override
  String get potPauseNoWork => '不開新工作';

  @override
  String get potPauseGoesOn => '照常';

  @override
  String get potPauseWorks => '已經開的工作會繼續';

  @override
  String get potPauseWorksDetail => '各自照工作的控制進行；要停請到那個工作按停止';

  @override
  String get potPauseThreads => '它的對話照樣可以看';

  @override
  String get potPauseNothingMoves => '不移交任何東西';

  @override
  String get potPauseNothingMovesDetail => '負責的事、權限與記憶都保留；不想保留請改用交接或封存';

  @override
  String potSettingsTitle(String name) {
    return '$name的設定';
  }

  @override
  String get potSettingsSubtitle => '每一段分開儲存';

  @override
  String get potSettingsSave => '儲存';

  @override
  String get potSettingsSaved => '已儲存';

  @override
  String potSettingsConflict(String name) {
    return '$name在別處改過了，已重新讀取。你的修改還在，再儲存一次即可套用。';
  }

  @override
  String get potSettingsOther => '其他';

  @override
  String get potSettingsPause => '暫停…';

  @override
  String get potSettingsResume => '恢復';

  @override
  String get potSettingsHandOver => '交接…';

  @override
  String get potSettingsRetire => '封存或刪除…';

  @override
  String get activityKindDm => '私訊';

  @override
  String get activityKindGroupMessage => '群組';

  @override
  String get activityKindAssign => '交辦';

  @override
  String get activityKindWorkOpened => '開工';

  @override
  String get activityKindWorkInstruction => '送出指示';

  @override
  String get activityKindFileRead => '讀取';

  @override
  String get activityKindThinkingAdjust => '自動調整';

  @override
  String get activityKindFallback => '備援';

  @override
  String get activityKindAwaitingConfirm => '等你確認';

  @override
  String get activityKindAwaitingApproval => '等你核准';

  @override
  String get activityKindApprovalAnswered => '已回覆';

  @override
  String get activityKindForwardedToUser => '轉給你';

  @override
  String get activityKindBudgetRequest => '申請額度';

  @override
  String get activityKindBudgetExhausted => '額度用完';

  @override
  String get activityKindLoopGuard => '已暫停連鎖';

  @override
  String get activityKindHandoverProposed => '提議交接';

  @override
  String get activityKindReview => '自主檢視';

  @override
  String get activityKindReminderSet => '提醒';

  @override
  String get activityKindAutonomyChanged => '自主設定';

  @override
  String get activityKindRefused => '已拒絕';

  @override
  String get activityKindEffectApproval => '動作核准';

  @override
  String get activityKindTrustReset => '重設信任';

  @override
  String get activityKindContextExternal => '外部內容';

  @override
  String get activityKindStatus => '狀態';

  @override
  String get activityKindUpdate => '更新';

  @override
  String activitySayPircUpdated(String version, String from) {
    return 'pirc 已從 $from 更新到 $version';
  }

  @override
  String activitySayPircReturned(String version, String from) {
    return 'pirc 已從 $from 退回到 $version';
  }

  @override
  String activitySayUpdateUndone(String version, String to) {
    return '對 $to 的更新已還原，pirc 目前執行 $version';
  }

  @override
  String activitySayCreated(String name) {
    return '$name已建立';
  }

  @override
  String activitySayUpdated(String sections) {
    return '你修改了：$sections';
  }

  @override
  String activitySayPaused(String name) {
    return '你暫停了$name';
  }

  @override
  String activitySayResumed(String name) {
    return '你讓$name繼續運作';
  }

  @override
  String activitySayRestored(String name) {
    return '你恢復了$name；按「繼續」之前會維持暫停';
  }

  @override
  String activitySayArchived(String name) {
    return '你封存了$name';
  }

  @override
  String activitySayDeleted(String name) {
    return '你刪除了$name';
  }

  @override
  String get activitySaySectionProfile => '外觀與個性';

  @override
  String get activitySaySectionWork => '工作內容';

  @override
  String get activitySaySectionPermissions => '能做什麼';

  @override
  String get activitySaySectionModels => '模型';

  @override
  String get activitySaySectionAutonomy => '自主回顧';

  @override
  String get activitySaySectionTrust => '信任等級';

  @override
  String activitySayModelRequested(String model, String title) {
    return '要求使用 $model 做「$title」';
  }

  @override
  String activitySayModelAllowed(String model, String title) {
    return '你允許使用一次 $model 做「$title」';
  }

  @override
  String activitySayModelDenied(String model, String title) {
    return '你拒絕使用 $model 做「$title」';
  }

  @override
  String activitySayDays(int count) {
    return '$count 天';
  }

  @override
  String activitySayHours(int count) {
    return '$count 小時';
  }

  @override
  String activitySayMinutes(int count) {
    return '$count 分鐘';
  }

  @override
  String activitySayWithReason(String text, String reason) {
    return '$text：$reason';
  }

  @override
  String activitySayReviewsEvery(String name, String interval) {
    return '$name把自主回顧的間隔設為 $interval';
  }

  @override
  String activitySayReviewsOff(String name) {
    return '$name關閉了自主回顧';
  }

  @override
  String activitySayThinkingSet(String name, String level) {
    return '$name把思考等級設為「$level」';
  }

  @override
  String activitySayReminderSet(String name, String time, String note) {
    return '$name設定了 $time 的提醒：$note';
  }

  @override
  String activitySayReminderMissed(String note) {
    return '提醒晚了超過一天，已錯過：$note';
  }

  @override
  String activitySayModelFallback(String name, String from, String to) {
    return '$name從 $from 改用 $to';
  }

  @override
  String get activitySayReviewStarted => '開始自主回顧';

  @override
  String get activitySayBudgetPotMoney => '它本月的金額預算已用完';

  @override
  String get activitySayBudgetPotTokens => '它今天的 token 預算已用完';

  @override
  String get activitySayBudgetOwnerMoney => '帳號本月的金額預算已用完';

  @override
  String get activitySayBudgetOwnerTokens => '帳號今天的 token 預算已用完';

  @override
  String activitySayBudgetAskedMoney(String amount) {
    return '向你申請本月再增加 $amount';
  }

  @override
  String activitySayBudgetAskedTokens(String count) {
    return '向你申請今天再增加 $count token';
  }

  @override
  String get activitySayBudgetDenied => '你拒絕了預算申請';

  @override
  String activitySayBudgetGrantedMoney(String amount) {
    return '你核准本月再增加 $amount';
  }

  @override
  String activitySayBudgetGrantedTokens(String count) {
    return '你核准今天再增加 $count token';
  }

  @override
  String get activitySayBudgetGrantedNothing => '你沒有核准增加';

  @override
  String activitySayRootSuspended(String why) {
    return '暫停了一串訊息：$why';
  }

  @override
  String get activitySayRootCeiling => '超過頻率上限太久';

  @override
  String activitySayRootWakes(int count, int limit) {
    return '沒有進展就喚醒了 $count 次（上限 $limit）';
  }

  @override
  String activitySayRootMessages(int count, int limit) {
    return '沒有進展就傳了 $count 則訊息（上限 $limit）';
  }

  @override
  String activitySayRootRepeat(int count, String action, String target) {
    return '同一個步驟重複 $count 次仍沒有進展：$action $target';
  }

  @override
  String activitySayRootPair(String pots, int wakes, int messages) {
    return '$pots 之間喚醒 $wakes 次、傳了 $messages 則訊息，仍沒有進展';
  }

  @override
  String get activitySayRootResumed => '你讓暫停的訊息串繼續';

  @override
  String activitySayRootStopped(int count) {
    return '你停止了一串訊息；等待中的 $count 次喚醒不會執行';
  }

  @override
  String activitySayToldUser(String preview) {
    return '告訴你：$preview';
  }

  @override
  String activitySayHandoverProposed(int count, String name) {
    return '提議把 $count 個項目交接給$name';
  }

  @override
  String activitySayHandoverProposedYou(int count) {
    return '提議把 $count 個項目交接給你';
  }

  @override
  String activitySayHandedOver(int count, String name) {
    return '把 $count 個項目交接給了$name';
  }

  @override
  String activitySayHandedOverYou(int count) {
    return '把 $count 個項目交接給了你';
  }

  @override
  String activitySayMessageToPot(String name, String preview) {
    return '給$name：$preview';
  }

  @override
  String activitySayMessageInGroup(String group, String preview) {
    return '在「$group」：$preview';
  }

  @override
  String activitySayMessageToUser(String preview) {
    return '給你：$preview';
  }

  @override
  String get activitySayReplyNotPosted => '回覆沒有貼出：它已經不在那個群組裡';

  @override
  String activitySayWorkOpened(String title, String model) {
    return '用 $model 開了工作「$title」';
  }

  @override
  String activitySayWorkInstruction(String title, String preview) {
    return '給「$title」：$preview';
  }

  @override
  String activitySayEffectAsks(String op, String target, String kind) {
    return '想對 $target 執行 $op（$kind），先問你';
  }

  @override
  String activitySayEffectInSession(String text, String session) {
    return '$text，在它的工作對話 $session 裡';
  }

  @override
  String activitySayEffectBecause(String text, String reason) {
    return '$text。它的理由：$reason';
  }

  @override
  String activitySayEffectAllowedOnce(String op, String target) {
    return '你允許對 $target 執行一次 $op';
  }

  @override
  String activitySayEffectAllowedFor(String op, String target, int minutes) {
    return '你允許在 $minutes 分鐘內對 $target 執行 $op';
  }

  @override
  String activitySayEffectDenied(String op, String target) {
    return '你拒絕對 $target 執行 $op';
  }

  @override
  String activitySayAllowedByGrant(String op, String target) {
    return '對 $target 執行 $op：依限時許可放行';
  }

  @override
  String activitySayAllowedByApproval(String op, String target) {
    return '對 $target 執行 $op：依你的核准放行';
  }

  @override
  String get activitySayTrustReset => '你重設了信任：從空白的內容開始，不記得先前的對話';

  @override
  String activitySayOutside(String why) {
    return '讀了外部內容：$why';
  }

  @override
  String get activitySayWakeUser => '你的訊息';

  @override
  String get activitySayWakeGroup => '群組訊息';

  @override
  String get activitySayWakeDm => 'pot 傳來的訊息';

  @override
  String get activitySayWakeApproval => '核准的回覆';

  @override
  String get activitySayWakeHandover => '交接';

  @override
  String get activitySayWakeReminder => '提醒';

  @override
  String get activitySayWakeReview => '自主回顧';

  @override
  String get activitySayWakeBudget => '預算申請的回覆';

  @override
  String get activitySayWakeEvent => '事件';

  @override
  String activitySayOutsideWake(String source) {
    return '喚醒它的是$source';
  }

  @override
  String activitySayOutsideTool(String tool) {
    return '使用了 $tool';
  }

  @override
  String activitySayOutsideUnanswered(String tool) {
    return '$tool 沒有等到權限檢查的回覆就執行了';
  }

  @override
  String activitySayOutsideWorkResult(String title) {
    return '工作「$title」的結果';
  }

  @override
  String get activitySayOutsideConfirmedNote => '一則經你確認、在讀過外部內容時寫下的筆記';

  @override
  String get activitySayOutsideNote => '一則在讀過外部內容時寫下的筆記';

  @override
  String get activitySayOutsideEvent => '觀察到的事件';

  @override
  String get activitySayOutsideLinkDropped => '執行中與它的 Node 斷線';

  @override
  String get activitySayOutsideRestart => 'Gateway 重新啟動時，它可能正在執行';

  @override
  String get activitySayOutsideReconnect => 'Node 沒有連線時，它正在執行';

  @override
  String activitySayInstructionNotRun(String title, String why) {
    return '給「$title」的指示沒有執行：$why';
  }

  @override
  String activitySayToolRefused(String tool, String why) {
    return '$tool 被拒絕：$why';
  }

  @override
  String activitySayToolUnansweredWork(String tool) {
    return '$tool 沒有等到權限檢查的回覆就執行了；這項工作現在視為讀過外部內容';
  }

  @override
  String activitySayToolUnansweredPot(String tool) {
    return '$tool 沒有等到權限檢查的回覆就執行了；這個 pot 現在視為讀過外部內容';
  }

  @override
  String activitySayOpenWorkRefused(String workspace, String why) {
    return '在 $workspace 開工作被拒絕：$why';
  }

  @override
  String activitySayInstructionRefused(String title, String why) {
    return '給「$title」的指示被拒絕：$why';
  }

  @override
  String activitySayMessageRefused(String why) {
    return '訊息被拒絕：$why';
  }

  @override
  String activitySayMessageToPotRefused(String name, String why) {
    return '給$name的訊息被拒絕：$why';
  }

  @override
  String activitySayPotNotWoken(String name, String why) {
    return '沒有喚醒$name：$why';
  }

  @override
  String activitySayMentionNotDelivered(String name, String why) {
    return '對$name的提及沒有送達：$why';
  }

  @override
  String activitySayMessageNotDelivered(String name, String why) {
    return '給$name的訊息沒有送達：$why';
  }

  @override
  String activitySayHandoverRefused(String why) {
    return '交接被拒絕：$why';
  }

  @override
  String activitySayTakeWorkRefused(String workspace, String why) {
    return '無法接手 $workspace 的工作：$why';
  }

  @override
  String activitySayActionRefused(String what, String why) {
    return '無法$what：$why';
  }

  @override
  String activitySayToolUseRefused(String tool, String why) {
    return '無法使用 $tool：$why';
  }

  @override
  String activitySayEventReadRefused(String why) {
    return '無法讀取觀察到的事件：$why';
  }

  @override
  String activitySayEventNoteRefused(String why) {
    return '無法記下觀察：$why';
  }

  @override
  String activitySayBudgetRequestRefused(String why) {
    return '預算申請被拒絕：$why';
  }

  @override
  String get activitySayWhatReviewInterval => '設定回顧間隔';

  @override
  String get activitySayWhatReminder => '設定提醒';

  @override
  String get activitySayWhatThinking => '設定思考等級';

  @override
  String get activitySayWhatNote => '寫筆記';

  @override
  String get activitySayWhatSchedule => '提議排程';

  @override
  String get activitySayWhatScheduleChange => '提議修改排程';

  @override
  String get activitySayWhatEventCreate => '提議新增行事曆事件';

  @override
  String get activitySayWhatEventUpdate => '提議修改行事曆事件';

  @override
  String get activitySayWhatEventDelete => '提議刪除行事曆事件';

  @override
  String get activitySayWhySenderPaused => '傳送方已暫停';

  @override
  String get activitySayWhySenderArchived => '傳送方已封存';

  @override
  String get activitySayWhyReceiverArchived => '接收方已封存';

  @override
  String get activitySayWhySenderRules => '傳送方的訊息規則不允許';

  @override
  String get activitySayWhyReceiverRules => '接收方的訊息規則不允許';

  @override
  String get activitySayWhyReceiverLeft => '接收方已經不在群組裡';

  @override
  String get activitySayWhyClaimed => '這則指示已經領取過';

  @override
  String get activitySayWhyRefused => '這則指示已經被拒絕過';

  @override
  String get activitySayWhyNoRevision => '指示沒有附上 pot 的版本';

  @override
  String get activitySayWhyNoSender => '指示沒有記錄是哪個 pot 傳的';

  @override
  String get activitySayWhyWorkMoved => '這項工作已經不屬於那個 pot';

  @override
  String get activitySayWhyPotGone => '那個 pot 已經不存在';

  @override
  String get activitySayWhySettingsChanged => '指示受理後，pot 的設定改過了';

  @override
  String get activitySayWhyModelNotDirect => '它的模型已經不在 pot 可以直接啟動的範圍';

  @override
  String get potProfileArchived => '已封存';

  @override
  String get handoverKindResponsibility => '負責';

  @override
  String get handoverKindReminder => '追蹤';

  @override
  String get handoverKindWork => '工作';

  @override
  String get handoverKindGroupHost => '主持';

  @override
  String get handoverToLabel => '交給';

  @override
  String get handoverMeAvatar => '我';

  @override
  String get handoverNoOne => '不交接';

  @override
  String get handoverFitOk => '權限足夠';

  @override
  String get handoverFitOkYou => '由你直接管理，等同接管';

  @override
  String handoverNeedsReach(String reach, String name) {
    return '需要：和$name一樣「$reach」';
  }

  @override
  String handoverWillDo(String text) {
    return '會做：$text';
  }

  @override
  String get handoverNeedsNothing => '需要：不用其他權限';

  @override
  String get handoverReminderDoes => '會做：在設定的時間提醒';

  @override
  String get handoverNeedsWork => '需要：可以在這個工作的位置開工作';

  @override
  String handoverWorkDoes(String name) {
    return '會做：協調這個工作；紀錄仍標著「$name」';
  }

  @override
  String get handoverNeedsMember => '需要：是這個群組的成員';

  @override
  String get handoverHostDoes => '會做：沒有 @ 時接話，並決定交給誰';

  @override
  String handoverGroupPots(int count) {
    return '$count 人';
  }

  @override
  String handoverAdjust(String name) {
    return '調整$name的權限…';
  }

  @override
  String get handoverCheckLabel => '交接這一項';

  @override
  String get handoverTitle => '交接';

  @override
  String handoverRoute(String from, String to) {
    return '$from → $to';
  }

  @override
  String get handoverWho => '交給誰';

  @override
  String get handoverItems => '要交接的事';

  @override
  String handoverNote(String name) {
    return '交接後$name不再負責這些事，之後可以再交接回來。兩邊的對話和動態都會記一筆。pots 自己提出的交接也要你確認。';
  }

  @override
  String handoverProposedTitle(String name) {
    return '$name提議交接。';
  }

  @override
  String handoverProposedText(String items, String to) {
    return '它想把$items交給$to，你確認後才生效。';
  }

  @override
  String handoverQuoted(String text) {
    return '「$text」';
  }

  @override
  String get handoverNext => '下一步';

  @override
  String handoverConfirm(int count, String name) {
    return '交接 $count 項給$name';
  }

  @override
  String get handoverReject => '拒絕';

  @override
  String handoverNothingFits(String name) {
    return '這些事都不能交給$name；請拒絕或重新選擇。';
  }

  @override
  String get handoverApplied => '已交接。';

  @override
  String get handoverRejected => '已拒絕，沒有交接任何事。';

  @override
  String handoverTokensLeft(String tokens) {
    return '今天剩 $tokens tokens';
  }

  @override
  String get handoverYouSub => '工作交給你；其他事會停止';

  @override
  String handoverEmpty(String name) {
    return '$name目前沒有可以交接的事。';
  }

  @override
  String retireTitle(String name) {
    return '移除$name';
  }

  @override
  String get retireSubtitle => '先決定事情交給誰';

  @override
  String get retireArchive => '封存';

  @override
  String get retireDelete => '刪除';

  @override
  String get retireArchiveNote => '封存：停止運作，保留個性與記憶，之後可以恢復。';

  @override
  String get retireDeleteNote => '刪除：移除個性、記憶與設定，無法復原。';

  @override
  String retireItems(int count) {
    return '可以交接 · $count';
  }

  @override
  String get retireItemsNote => '點一項看細節。交接只轉移事情，不轉移權限。';

  @override
  String get retireGiveAll => '全部交給…';

  @override
  String get retireResponsibilityStays => '留在封存的 pot';

  @override
  String get retireResponsibilityRemoved => '會移除';

  @override
  String get retireReminderCancelled => '會取消';

  @override
  String get retireWorkGoesOn => '工作會繼續，但不再屬於任何 pot，由你接手';

  @override
  String get retireGroupNoHost => '群組會沒有主持人';

  @override
  String get retireNeedsHost => '請先替群組選新的主持人';

  @override
  String get fitUserNoResponsibilities => '使用者不承接 pot 的職責';

  @override
  String get fitReminderEnds => '提醒會結束';

  @override
  String get fitGroupNeedsPot => '群組要由 pot 主持';

  @override
  String fitMayDoLess(String name) {
    return '$name能做的比較少';
  }

  @override
  String fitMayNotWork(String name) {
    return '$name不能在那裡工作';
  }

  @override
  String fitNotInGroup(String name) {
    return '$name不在群組裡';
  }

  @override
  String fitHadRecently(String name) {
    return '$name最近才持有過，只有你能交回去';
  }

  @override
  String get fitChanged => '項目已改變或不在了';

  @override
  String retireDropsWaiting(String count) {
    return '$count 則等待中的訊息和事件會丟棄';
  }

  @override
  String retireTakesNoWakes(String name) {
    return '恢復之前，$name不會被喚醒，也不會做任何事';
  }

  @override
  String get retireDeletesAll => '它的對話、記憶、個性和設定會刪除';

  @override
  String get retireKeepsActivity => '它的活動和對話裡的訊息（含名稱和外觀），保留到你的保存期限為止';

  @override
  String get retireKeepsSettings => '它的個性、設定和記憶；恢復時不會拿回已交接的項目';

  @override
  String get retireBlocked => '這些項目還交不出去。請改選接手者，或讓它們結束：';

  @override
  String retireBlockedItem(String item, String reason) {
    return '$item：$reason';
  }

  @override
  String get retireStops => '會移除或失效';

  @override
  String get retireKept => '保留';

  @override
  String get consentsEnd => '會失效的同意';

  @override
  String get consentsEndNote => '同意不會轉交，接手者需要時會再問你。';

  @override
  String get consentStartWork => '開始工作';

  @override
  String consentLine(String pot, String what, String target) {
    return '$pot：$what · $target';
  }

  @override
  String retireArchiveButton(String name) {
    return '交接並封存$name';
  }

  @override
  String retireDeleteButton(String name) {
    return '交接並刪除$name';
  }

  @override
  String retirePickTitle(String item) {
    return '$item交給誰？';
  }

  @override
  String get retirePickSub => '接手者只用自己的權限；不夠時會縮小範圍，不會自動加權限';

  @override
  String get retirePickAllTitle => '全部交給誰？';

  @override
  String get retirePickAllSub => '每一項都會改成同一位；之後還能個別調整';

  @override
  String get retirePickAllFits => '每一項權限都足夠';

  @override
  String retirePickAllMisfits(int count) {
    return '$count 項權限不足';
  }

  @override
  String retireDeleteTitle(String name) {
    return '刪除$name？';
  }

  @override
  String retireDeleteBody(String name) {
    return '它的個性、記憶與設定會永久移除，對話會保留為唯讀。輸入「$name」確認。';
  }

  @override
  String get retireDeleteField => 'pots 名稱';

  @override
  String groupNewCount(int count) {
    return '已選 $count 位 pots';
  }

  @override
  String get groupAvatarFaces => '用成員頭像';

  @override
  String get groupAvatarNote => '預設用成員頭像；也可以選顏色或上傳圖片';

  @override
  String get groupName => '名稱';

  @override
  String get groupNameHint => '群組名稱';

  @override
  String get groupMembers => '成員';

  @override
  String get groupHost => '主持';

  @override
  String get groupHostNote => '沒有 @ 任何人時由主持回覆，並決定交給誰。主持不會因此拿到其他成員的權限。';

  @override
  String get groupHostPickFirst => '先勾選成員，再選主持。';

  @override
  String get groupCreate => '建立';

  @override
  String get groupNameMissing => '替群組取個名字';

  @override
  String get groupMemberRule => '群組要有 2 到 16 位 pots';

  @override
  String get groupHostMissing => '從成員中選一位主持';

  @override
  String get groupHostTag => '主持';

  @override
  String groupMemberHost(String name) {
    return '$name（主持）';
  }

  @override
  String groupComposerHint(String host) {
    return '沒有 @ 時由$host回覆…';
  }

  @override
  String get groupComposerHintNoHost => '傳訊息到群組…';

  @override
  String groupComposerTo(String names) {
    return '傳給$names…';
  }

  @override
  String get groupTargetTo => '傳給';

  @override
  String groupTargetRemove(String name) {
    return '不傳給$name';
  }

  @override
  String get groupMention => '@ 成員';

  @override
  String get groupMentionLabel => '選擇要 @ 的成員';

  @override
  String get groupMentionHeader => '要找誰？各自只用自己的權限與額度';

  @override
  String get groupMentionAll => '所有人';

  @override
  String get groupMentionAllWarning => '每位都會回覆，各自花自己的額度';

  @override
  String get groupInfo => '群組資訊';

  @override
  String get groupEditLook => '更改名稱與頭像';

  @override
  String groupMembersCount(int count) {
    return '成員 · $count';
  }

  @override
  String get groupYouDetail => '建立者 · 可以更改成員和主持';

  @override
  String get groupEditMembers => '新增或移除成員';

  @override
  String get groupPermissionsNote => '權限不會因為在同一個群組而合併。主持把事情交給別人時，對方只用自己的權限。';

  @override
  String get groupNoHost => '沒有主持';

  @override
  String get groupHostStays => '主持一定是成員；要移除請先換主持';

  @override
  String get groupDelete => '刪除群組…';

  @override
  String get groupDeleteNote => '刪除群組不會刪除成員或它們開的工作。';

  @override
  String groupDeleteTitle(String name) {
    return '刪除$name？';
  }

  @override
  String get groupDeleteBody => '它的訊息會永久刪除；成員 pots 和它們的工作都會留著。';

  @override
  String get createUnansweredAgain => '沒有收到回應。再按一次「建立」即可，不會重複建立。';

  @override
  String get createUnansweredLook => '沒有收到回應。再按「建立」之前，先看看清單裡有沒有。';

  @override
  String get groupConflict => '群組在別的裝置上改過了。你的修改還在，確認後再儲存一次。';

  @override
  String groupChangedName(String name) {
    return '名稱現在是「$name」';
  }

  @override
  String get groupChangedAvatar => '頭像改過了';

  @override
  String groupChangedMembers(String names) {
    return '成員現在是 $names';
  }

  @override
  String groupChangedHost(String name) {
    return '主持現在是 $name';
  }

  @override
  String get groupGone => '這個群組已刪除。';

  @override
  String get settingsPots => 'pots';

  @override
  String settingsPotsCount(int count) {
    return '$count 位';
  }

  @override
  String settingsPotsMonth(String used, String cap) {
    return '本月合計 $used / $cap';
  }

  @override
  String settingsPotsMonthNoCap(String used) {
    return '本月合計 $used';
  }

  @override
  String get potsPageSubtitle => '點一位打開它的設定';

  @override
  String get potsTotals => '全部 pots 合計';

  @override
  String get potsTotalMonth => '本月';

  @override
  String get potsTotalToday => '今天 token';

  @override
  String potsTotalNoCap(String used) {
    return '$used · 不設上限';
  }

  @override
  String get potsCaps => '合計上限';

  @override
  String potsCapsBoth(String money, String tokens) {
    return '每月 $money · 每天 $tokens tokens';
  }

  @override
  String potsCapsMoney(String money) {
    return '每月 $money';
  }

  @override
  String potsCapsTokens(String tokens) {
    return '每天 $tokens tokens';
  }

  @override
  String get potsNoLimit => '不設上限';

  @override
  String get potsCapsMonth => '每月';

  @override
  String get potsCapsDay => '每天';

  @override
  String get potsCapsUsd => '美元';

  @override
  String get potsCapsTokensUnit => 'tokens';

  @override
  String get potsCapsSheetNote => '0 表示不設合計上限。訂閱的用量只有在打開「顯示 API 等價價格」時才計入金額。';

  @override
  String get potsCapsMoneyInvalid => '請輸入 0 以上的金額，例如 50 或 12.5。';

  @override
  String get potsCapsTokensInvalid => '請輸入 0 以上的整數 token。';

  @override
  String get potsExhausted => '用完時';

  @override
  String get potsExhaustedAsk => '停止開新工作並通知你';

  @override
  String get potsExhaustedAskDetail => 'pots 下一次要用模型時會被擋下，並通知你。';

  @override
  String get potsExhaustedPause => '暫停所有 pots';

  @override
  String get potsExhaustedPauseDetail => '訊息和事件會等到額度重新計算。';

  @override
  String get potsRetention => '動態保存';

  @override
  String potsRetentionDays(int days) {
    return '$days 天';
  }

  @override
  String get potsRetentionUnit => '天';

  @override
  String get potsRetentionNote => '1 到 3650 天。更早的動態，以及已刪除 pots 的名字，會被移除。';

  @override
  String get potsRetentionInvalid => '請輸入 1 到 3650 天。';

  @override
  String get potsApiEquivalent => '顯示 API 等價價格';

  @override
  String get potsApiEquivalentDetail => '訂閱的用量依 API 價格計入金額上限，並標示為估計。';

  @override
  String get potsCapsNote => '每位 pots 還有自己的額度；兩個上限先到哪個就停在哪個。';

  @override
  String get potsCapsNoteNone =>
      'pots 自己的額度也適用，先到哪個上限就停在哪個。沒有自己上限的 pots 只受合計上限限制。';

  @override
  String get potsSettingsConflict => '設定在別的裝置上改過了，已重新讀取。你的修改還在，再儲存一次即可套用。';

  @override
  String get potsNone => '還沒有 pots。';

  @override
  String get potsReaderGroup => '閱讀網頁';

  @override
  String get potsReaderModel => '閱讀模型';

  @override
  String potsReaderModelDefault(String model) {
    return '預設（$model）';
  }

  @override
  String get potsReaderModelNone => '沒有可用的模型';

  @override
  String get potsReaderModelFailed => '無法讀取';

  @override
  String get potsReaderModelNote =>
      'pots 透過這個模型寫的簡短摘要閱讀網頁，而不是直接讀網頁本身。所有 pots 共用同一個模型。';

  @override
  String get potsReaderModelUseDefault => '使用預設';

  @override
  String get potsReaderModelUseDefaultDetail => '已設定的模型中價格最低的一個。';

  @override
  String get potsReaderModelConflict => '閱讀模型在別的裝置上改過了。這是目前的設定。';

  @override
  String potsThinkingAuto(String level) {
    return '$level（自動）';
  }

  @override
  String get potsArchived => '已封存';

  @override
  String potsArchivedOn(String date) {
    return '$date 封存';
  }

  @override
  String get potsRestore => '恢復…';

  @override
  String potsRestoreTitle(String name) {
    return '恢復$name？';
  }

  @override
  String potsRestoreBody(String name) {
    return '$name會以暫停狀態回來，設定和對話都還在。要讓它工作，到它的資料頁按「恢復」。';
  }

  @override
  String get potsRestoreConfirm => '恢復';

  @override
  String potsRestoreConflict(String name) {
    return '$name在別處改過了，已重新讀取，請再試一次。';
  }

  @override
  String get meEdit => '編輯';

  @override
  String get meOverview => '總覽';

  @override
  String get meStatTotal => '累計 token';

  @override
  String get meStatTopDay => '單日最高 token';

  @override
  String get meStatSpent => '本月花費';

  @override
  String get meStatRequests => '本月請求數';

  @override
  String get meStatLongestStreak => '最長連續使用';

  @override
  String get meStatStreak => '目前連續使用';

  @override
  String meDays(int count) {
    return '$count 天';
  }

  @override
  String get meStatsNote => '包含你自己和所有 pots；費用依各供應商的計價估算。';

  @override
  String meEstimate(String amount) {
    return '本月訂閱的用量若以 API 價格計，約 $amount。這是估計，不是實際花費。';
  }

  @override
  String get meActivity => 'Token 活動';

  @override
  String get meDaily => '每天';

  @override
  String get meWeekly => '每週';

  @override
  String get meCumulative => '累計';

  @override
  String get meTabDay => '每日';

  @override
  String get meTabWeek => '每週';

  @override
  String get meTabTotal => '累計';

  @override
  String get meLess => '少';

  @override
  String get meMore => '多';

  @override
  String meHeatmapLabel(int weeks) {
    return '每天的 token 用量，最近 $weeks 週';
  }

  @override
  String get meWeeksLabel => '最近 12 週每週的 token 用量';

  @override
  String get meTotalLabel => '累計的 token 用量';

  @override
  String get meTwelveWeeksAgo => '12 週前';

  @override
  String meThisWeek(String value) {
    return '本週 $value';
  }

  @override
  String meNow(String value) {
    return '現在 $value';
  }

  @override
  String meDayTip(String date, String tokens) {
    return '$date · $tokens tokens';
  }

  @override
  String meDayTipNone(String date) {
    return '$date · 沒有使用';
  }

  @override
  String get meByWho => '本月誰用了多少';

  @override
  String meNoPriceKnown(String models) {
    return '沒有 $models 的價格資料，這些請求沒有計入金額。';
  }

  @override
  String get meEstimatedCounts => '有些服務沒有回報用量，這部分的數字是估計值。';

  @override
  String get meByModel => '本月用了哪些模型';

  @override
  String meYou(String name) {
    return '$name（你）';
  }

  @override
  String get meDeletedPot => '已刪除的 pots';

  @override
  String get meNothingThisMonth => '本月還沒有用量。';

  @override
  String get meOnlyYou => '只有你看得到。';

  @override
  String meDrawerMonth(String amount) {
    return '本月 $amount';
  }

  @override
  String meDrawerStreak(int count) {
    return '連續 $count 天';
  }

  @override
  String get meOpen => '你與用量';

  @override
  String get meEditTitle => '編輯個人資料';

  @override
  String get meName => '名字';

  @override
  String get meNameHint => '你的名字';

  @override
  String get meNameNote => 'pots 會用這個名字稱呼你；群組和動態裡也顯示這個名字。';

  @override
  String get meNameInvalid => '名字要 1 到 60 個字。';

  @override
  String get meConflict => '你的個人資料在別的裝置上改過了，已重新讀取。你的修改還在，再儲存一次即可套用。';

  @override
  String get activitySubtitle => 'pots 在做什麼';

  @override
  String get activityFilterKind => '依類型篩選';

  @override
  String get activityFilterPots => '依 pots 篩選';

  @override
  String get activityAllKinds => '全部類型';

  @override
  String activitySeePov(String name) {
    return '查看$name的視角';
  }

  @override
  String get activitySeePovDetail => '用它看到的聊天列表瀏覽紀錄 · 唯讀';

  @override
  String get activityFootnote => 'pots 之間的私訊、對工作送出的指示、讀取的檔案都會記在這裡；沒有你看不到的頻道。';

  @override
  String get activityEmptyFilter => '沒有符合篩選的動態。';

  @override
  String get activityNoticed => '注意到';

  @override
  String get activityMarkRead => '標為已讀';

  @override
  String get activityNoticeOpen => '新';

  @override
  String get activityNoticeSeen => '已讀';

  @override
  String activityNoteBy(String pot, String note) {
    return '$pot：$note';
  }

  @override
  String get activityNotesAll => '顯示完整附註';

  @override
  String get activityNotesLess => '收合附註';

  @override
  String activityNoticedMerged(int count) {
    return '$count 位 pots';
  }

  @override
  String get activityConditionRunFinished => '工作跑完了';

  @override
  String get activityConditionWaitingInput => '工作在等你回答';

  @override
  String get activityConditionStartingSoon => '快開始了';

  @override
  String get activityConditionRunFailed => '工作執行失敗';

  @override
  String get activityConditionTaskCompleted => 'agent 任務完成';

  @override
  String get activityConditionTaskMissed => 'agent 任務已錯過';

  @override
  String get activityConditionTaskFailed => 'agent 任務執行失敗';

  @override
  String povTitle(String name) {
    return '$name的視角';
  }

  @override
  String get povSubtitle => '唯讀 · 模擬它看到的聊天列表';

  @override
  String povNote(String name) {
    return '這是$name看到的對話，包含它送進工作的訊息。你不能在這裡用它的身分發訊息。';
  }

  @override
  String povThreadNote(String name) {
    return '以$name的視角 · 右邊是它送出的訊息';
  }

  @override
  String get povWorks => '我協調的工作';

  @override
  String get povSent => '它送出的訊息';

  @override
  String get povShowOlder => '顯示更早的';

  @override
  String get povNoThreads => '它還沒有加入任何對話。';

  @override
  String get povYou => '你（使用者）';

  @override
  String get povAuthorMe => '我';

  @override
  String povMe(String name) {
    return '我（$name）';
  }

  @override
  String get povWorkLabel => '工作';

  @override
  String povReadOnly(String name) {
    return '唯讀：$name的紀錄';
  }

  @override
  String get povGoToWork => '前往工作';

  @override
  String get povBackToActivity => '回到動態';

  @override
  String get povDmSubtitle => '私訊 · pots 之間的私訊你都看得到';

  @override
  String get povDirectSubtitle => '它和你的對話';

  @override
  String get povNoInstructions => '它還沒有對這個工作送出指示。';

  @override
  String get povDelivered => '已送達';

  @override
  String get povRefused => '被拒絕';

  @override
  String get povUncertain => '未確認';

  @override
  String get pairScan => '掃描 QR 碼';

  @override
  String get pairScanFailed => '無法開啟掃描器，請重試或改為手動輸入。';

  @override
  String get pairScanDownloading => '掃描器仍在安裝中，請稍後再試。';

  @override
  String get pairScanUnsupported => '這台裝置無法掃描 QR 碼，請改為手動輸入。';

  @override
  String get pairNotACodeV2 => '這個 QR 碼不是 Gateway 網址。';

  @override
  String get pairUnreadable => '這部裝置已無法讀取儲存的登入資料。請重新配對；你的設定會保留。';

  @override
  String get pairExpired => '配對已過期；你的設定都保留著。';

  @override
  String get pairV2Body =>
      '輸入 Gateway 網址，或掃描只含網址的 QR 碼。接著在已登入 Gateway 的瀏覽器核准這台裝置。';

  @override
  String get pairV2AddressLabel => 'Gateway 網址';

  @override
  String get pairV2DefaultName => 'Android 手機';

  @override
  String get pairV2DefaultNameMac => 'Mac';

  @override
  String get pairV2Start => '繼續';

  @override
  String get pairV2Creating => '正在詢問 Gateway…';

  @override
  String get pairV2NotAnAddress => '這不是 Gateway 網址，例如 https://pirc.example。';

  @override
  String get pairV2BadName => '裝置名稱須為 1 到 100 個字元。';

  @override
  String pairV2Device(String name) {
    return '這台裝置：$name';
  }

  @override
  String get pairV2OpenInBrowser => '在瀏覽器開啟以核准';

  @override
  String get pairV2OpenBrowser => '開啟瀏覽器';

  @override
  String get pairV2BrowserFailed => '無法開啟瀏覽器，請自行開啟這個網址：';

  @override
  String pairV2Expires(String time) {
    return '請求將於 $time 失效。';
  }

  @override
  String get pairV2Waiting => '正在等待瀏覽器核准…';

  @override
  String get pairV2Approved => '已核准。請輸入瀏覽器顯示的 6 位數代碼。';

  @override
  String get pairV2CodeLabel => '6 位數代碼';

  @override
  String get pairV2Claim => '配對';

  @override
  String get pairV2Claiming => '檢查中…';

  @override
  String pairV2WrongCode(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '代碼錯誤，還可以再試 $count 次。',
    );
    return '$_temp0';
  }

  @override
  String get pairV2TooManyCodes => '錯誤次數過多，這個請求已結束。請重新開始。';

  @override
  String get pairV2Denied => '瀏覽器已拒絕這個請求。請重新開始。';

  @override
  String get pairV2Expired => '這個請求已過期。請重新開始。';

  @override
  String get pairV2TooManyRequests => 'Gateway 上待處理的配對請求太多，請幾分鐘後再試。';

  @override
  String get pairV2TooManyPhones => '這個帳號已配對 10 台裝置。請在瀏覽器移除一台，再送出代碼。';

  @override
  String get pairV2NotSaved => '這部裝置無法儲存配對，因此沒有保留。請重新開始。如果一直失敗，請重新啟動裝置。';

  @override
  String get pairV2Failed => '配對失敗，請重新開始。';

  @override
  String get pairV2StartAgain => '重新開始';

  @override
  String get pairV2Paired => '已配對，連線中…';

  @override
  String pairApprovalTitle(String device) {
    return '要配對 $device 嗎？';
  }

  @override
  String pairApprovalPlatform(String platform) {
    return '平台：$platform';
  }

  @override
  String get pairApprovalNote => '只核准你自己剛剛提出的請求。配對後，這台裝置在這個 Gateway 上能做你能做的一切。';

  @override
  String get pairApprovalCodeTitle => '在 App 輸入這組代碼';

  @override
  String pairApprovalCodeNote(String time) {
    return '代碼在 $time 前有效，請勿分享。';
  }

  @override
  String get pairApprovalDenied => '已拒絕，裝置沒有配對。';

  @override
  String get pairApprovalDecided => '這個請求已經處理過了。';

  @override
  String get pairApprovalExpired => '這個請求已過期，請在 App 重新開始。';

  @override
  String get pairApprovalNameNote => '名稱由提出請求的裝置自行設定';

  @override
  String get pairApprovalAskedNow => '剛剛提出請求';

  @override
  String pairApprovalAskedMinutes(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 分鐘前提出請求',
    );
    return '$_temp0';
  }

  @override
  String pairApprovalAskedAt(String time) {
    return '時間：$time';
  }

  @override
  String pairApprovalSource(String address) {
    return '來源：$address';
  }

  @override
  String get pairApprovalSourceUnknown => '來源位址不明';

  @override
  String get pairApprovalSourceUnknownNote => 'Gateway 沒有收到這個請求的來源位址。';

  @override
  String get pairApprovalReplaced => '較新的請求取代了這一個。請在 App 重新開始。';

  @override
  String get pairV2Replaced => 'Gateway 上有較新的配對請求取代了這一個。請重新開始，建立新的請求。';

  @override
  String pairingEndsWarning(String date) {
    return '配對將於 $date 結束。請在那之前在這支手機開啟 pirc，或重新配對。';
  }

  @override
  String pairingEndsWarningMac(String date) {
    return '配對將於 $date 結束。請在那之前在這台 Mac 開啟 pirc，或重新配對。';
  }

  @override
  String get filePickerFailed => '無法開啟檔案選擇器。';

  @override
  String get fileDeleted => '檔案已刪除';

  @override
  String filesTooLarge(String names) {
    return '檔案太大，未加入：$names。';
  }

  @override
  String filesNoSpace(String names) {
    return '這台裝置空間不足，未加入：$names。';
  }

  @override
  String saveNamed(String name) {
    return '儲存 $name';
  }

  @override
  String saveCancel(String name) {
    return '取消儲存 $name';
  }

  @override
  String get saveToDownloads => '儲存到「下載」';

  @override
  String get saveToPlace => '另存到…';

  @override
  String saveDone(String name) {
    return '已儲存：$name';
  }

  @override
  String saveFailed(String name, String reason) {
    return '無法儲存 $name：$reason';
  }

  @override
  String saveFailedHere(String name) {
    return '無法儲存 $name，這台裝置可能空間不足。';
  }

  @override
  String filesUnreadable(String names) {
    return '無法讀取，未加入：$names。';
  }

  @override
  String filesTooMany(String names) {
    return '一次最多加入 16 個檔案，未加入：$names。';
  }

  @override
  String get pictureNotRead => '無法讀取這張圖片。';

  @override
  String get shareFailed => '無法分享。';

  @override
  String get messageMediaTap => '點一下以載入媒體';

  @override
  String messageMediaFrom(String host) {
    return '來自 $host';
  }

  @override
  String get messageMediaFailed => '無法載入媒體。';

  @override
  String get messageMediaUnsupported => '無法在此播放這個媒體。';

  @override
  String get trustExternalLabel => '讀過外部內容';

  @override
  String trustExternalSince(String time) {
    return '$time起讀過外部內容';
  }

  @override
  String get trustExternalNote => '這來自讀過外部內容的對話。';

  @override
  String get trustCleanLabel => '沒有讀過外部內容';

  @override
  String get activityOriginUser => '你要求的';

  @override
  String get activityOriginPot => '來自 pot';

  @override
  String get activityOriginEvent => '來自事件';

  @override
  String get activityOriginSelf => '自己的提醒或檢視';

  @override
  String get activityOriginSystem => '來自 pirc';

  @override
  String get activityTrustExternal => '當時讀過外部內容';

  @override
  String get potGroupTrust => '讀過外部內容時';

  @override
  String get potTrustStrict => '嚴格';

  @override
  String get potTrustStrictDetail => '會先問你才做可以復原的變更，也會先問你才做無法復原或送出 pirc 的事';

  @override
  String get potTrustStandard => '標準（預設）';

  @override
  String get potTrustStandardDetail => '在權限內直接做可以復原的變更；無法復原或送出 pirc 的事會先問你';

  @override
  String get potTrustTrusted => '信任';

  @override
  String get potTrustTrustedDetail => '只有要直接讀網頁時才問你；權限照樣適用';

  @override
  String potTrustNote(String name) {
    return '會讀網頁或收到其他 pot 訊息的 pot，大多時候都讀過外部內容，這很正常。不論選哪一個，$name要直接讀網頁前都會先問你，權限也照樣適用。';
  }

  @override
  String get potGroupOutbound => '可以讀的網址';

  @override
  String potOutboundNote(String name) {
    return '讀過外部內容之後，$name讀開頭是這些的網址時不用問你。預設是空的。';
  }

  @override
  String get potOutboundAdd => '加入網址';

  @override
  String get potOutboundHint => 'https://docs.example.com/';

  @override
  String get potOutboundInvalid =>
      '請用 https:// 開頭、有主機名稱的網址，不能有空白、# 後面的部分或使用者名稱。';

  @override
  String potOutboundTooMany(int max) {
    return '最多 $max 個網址';
  }

  @override
  String potOutboundRemove(String address) {
    return '移除 $address';
  }

  @override
  String get potOutboundEmpty => '沒有網址';

  @override
  String get potGroupBrowser => '瀏覽器登入';

  @override
  String get potBrowserKeep => '保留瀏覽器登入';

  @override
  String get potBrowserKeepDetail => '下次執行時仍維持登入';

  @override
  String potBrowserNote(String name) {
    return '沒有開啟時，$name的瀏覽器每次都從未登入的狀態開始，關閉瀏覽器後登入過的資料就會清除。開啟後，登入資料會留在這個 pot 專用的一份設定檔裡，直到你關閉此選項或刪除這個 pot。';
  }

  @override
  String get potSettingsResetTrust => '重設信任…';

  @override
  String potResetTrustTitle(String name) {
    return '要重設$name的信任嗎？';
  }

  @override
  String potResetTrustBody(String name) {
    return '$name會開始新的對話，不會記得這段對話：之前的內容都不會留在它的上下文裡，也不保留摘要。你仍然可以看這段對話。它的筆記和提醒保留各自的信任等級。';
  }

  @override
  String get potResetTrustConfirm => '重設信任';

  @override
  String potResetTrustFailed(String reason) {
    return '無法重設信任：$reason';
  }

  @override
  String effectSheetTitle(String pot) {
    return '$pot想先問你再做一件事';
  }

  @override
  String get effectRowAction => '動作';

  @override
  String get effectRowTarget => '對象';

  @override
  String get effectRowKind => '類型';

  @override
  String get effectRowFrom => '來自';

  @override
  String get effectRowArgs => '參數';

  @override
  String get effectClassRead => '讀取資料';

  @override
  String get effectClassInternal => '改它自己的筆記或設定';

  @override
  String get effectClassReversible => '可以復原的變更';

  @override
  String get effectClassIrreversible => '無法復原，或會送出 pirc';

  @override
  String get effectClassRawPage => '直接讀網頁';

  @override
  String get effectFromPot => '它自己的對話';

  @override
  String effectFromWork(String title) {
    return '工作：$title';
  }

  @override
  String get effectFromWorkSession => '它開的工作';

  @override
  String get effectBrowserProfileKept => '會使用這個 pot 保留的瀏覽器設定檔，以及在那裡登入的網站。';

  @override
  String get effectBrowserProfileTemporary => '會使用沒有登入的暫時瀏覽器設定檔，用完即刪除。';

  @override
  String get effectUserAsked => '這是你在這則訊息裡要求的。不過它讀過的內容仍可能改變了這個動作。';

  @override
  String get effectExpandArgs => '請先打開參數看過，才能允許。';

  @override
  String effectAllowFor(String duration) {
    return '允許 $duration';
  }

  @override
  String effectMinutes(int count) {
    return '$count 分鐘';
  }

  @override
  String effectHours(int count) {
    return '$count 小時';
  }

  @override
  String effectGrantScope(String target, String scope) {
    return '選「允許 …分鐘」或「允許 …小時」時，也會允許$scope在時間內對 $target 做同類的動作，直到時間到或 pot 的設定改變。';
  }

  @override
  String get effectOnceOnly => '這個只能允許一次。';

  @override
  String effectAllowedUntil(String time) {
    return '允許到 $time';
  }

  @override
  String effectGrantLine(String scope, String target, String time) {
    return '$scope在 $time 前可以對 $target 做同類的動作，除非 pot 的設定改變。';
  }

  @override
  String effectGroupTitle(int count) {
    return '同一個要求的 $count 個動作';
  }

  @override
  String get effectGroupNote => '每個動作分別回覆。';

  @override
  String effectAllowAll(int count) {
    return '允許這 $count 個，各一次';
  }

  @override
  String get effectAllowAllReview => '請先打開每個動作的參數，才能全部允許。';

  @override
  String effectAllowAllFailed(int count) {
    return '有 $count 個無法回覆，已顯示目前狀態。';
  }

  @override
  String effectWaiting(String action) {
    return '等你回覆 · $action';
  }

  @override
  String get effectReviewRequired => '請重新查看這個動作再允許。';

  @override
  String get workApprovalTag => '來自 pirc';

  @override
  String get workApprovalAllowed => '你允許了這個工作的動作';

  @override
  String get workApprovalDenied => '你拒絕了這個工作的動作';

  @override
  String get workApprovalAnswered => '你回覆了這個工作的動作';

  @override
  String get effectScopePot => '它自己的對話';

  @override
  String effectScopeWork(String title) {
    return '工作「$title」';
  }

  @override
  String get effectScopeWorkSession => '它開的工作';

  @override
  String get effectDigestMismatch => '顯示的動作和 pirc 記錄的不一致，所以不能允許。請關掉再打開一次，或拒絕它。';

  @override
  String get combinationTitle => '這個 pot 的權限組合有風險';

  @override
  String get combinationBody =>
      '這個 pot 會讀外部內容、能取得你的私人資料、能做事或對外送出，而且會自己行動。被誤導的一次執行可能把這幾項結合起來。確認不會改變其他設定：信任設定要它先問你的事，它仍然會先問你。';

  @override
  String get combinationConfirm => '我了解';

  @override
  String aboutNode(String id) {
    return '節點 $id';
  }

  @override
  String aboutChatNode(String id) {
    return '聊天節點 $id';
  }

  @override
  String aboutNodeManualUpdate(String id) {
    return '節點 $id 要手動更新';
  }

  @override
  String get aboutNodeManualUpdateHint => '它的主機上沒有參與更新的更新程式。請依發行版的說明更新。';

  @override
  String get aboutVersionUnknown => '版本不明';

  @override
  String aboutNodeChromium(String id) {
    return '$id 的 Chromium';
  }

  @override
  String aboutChromiumTooOld(String minimum) {
    return '比這個版本所能啟動的最舊版本 $minimum 還舊。這個節點的瀏覽器工具與網頁讀取（web_read）已停用，其餘功能照常運作。';
  }

  @override
  String aboutChromiumUnknown(String minimum) {
    return '讀不到版本，而這個版本只啟動 $minimum 或更新的 Chromium。這個節點的瀏覽器工具與網頁讀取（web_read）已停用，其餘功能照常運作。';
  }

  @override
  String get aboutInstallation => '目前的安裝';

  @override
  String get updatesTitle => '更新';

  @override
  String get updatesChecking => '正在讀取更新資訊…';

  @override
  String get updatesUnavailable => '這個 Gateway 不提供更新資訊。';

  @override
  String get updatesReadFailed => '無法讀取更新資訊。';

  @override
  String get updatesNotChecked => 'Gateway 還沒檢查過更新。';

  @override
  String updatesCouldNotCheck(String time) {
    return '無法檢查更新。上次成功檢查：$time。';
  }

  @override
  String get updatesCouldNotCheckNever => '無法檢查更新。目前還沒有成功過。';

  @override
  String updatesStale(String time) {
    return '上次成功檢查：$time。這些資訊可能已經過時。';
  }

  @override
  String updatesUpToDate(String time) {
    return '已是最新版本。檢查於 $time。';
  }

  @override
  String updatesChecked(String time) {
    return '檢查於 $time。';
  }

  @override
  String get updatesOff => '自動檢查更新已關閉。';

  @override
  String updatesNewest(String version) {
    return 'pirc $version 已推出';
  }

  @override
  String updatesPublished(String time) {
    return '發布於 $time';
  }

  @override
  String updatesWaiting(String time) {
    return '等待期至 $time';
  }

  @override
  String get updatesPrerelease => '預發行版';

  @override
  String get updatesSecurityFix => '安全修正';

  @override
  String get updatesNeedsNewApp => '這次更新後，這個 App 也需要更新。';

  @override
  String get updatesHowTo => '更新方式';

  @override
  String updatesHowArchive(String platform) {
    return '從發行頁面下載 $platform 的封存檔，停止 pirc，替換檔案後再啟動。';
  }

  @override
  String get updatesHowNix => '把 pirc 的 flake input 更新到發行標籤，重新建置並重新啟動服務。';

  @override
  String get updatesHowDocker => '拉取這個發行版的映像檔，然後重建容器。';

  @override
  String get updatesHowSource => '切換到發行標籤，建置後重新啟動服務。';

  @override
  String get updatesHowTogether => 'Gateway 和所有節點要一起更新。';

  @override
  String get updatesNeedsNewer => '有些更新資訊需要較新版本的 pirc 才能顯示。';

  @override
  String get updatesViewRelease => '查看發行版';

  @override
  String get updatesReload => '重新載入';

  @override
  String get newVersionReady => '新版本已經準備好';

  @override
  String get reloadWorking => '正在取得新版本…';

  @override
  String get reloadOffline => '目前沒有網路連線。連上網路後再試一次。';

  @override
  String get reloadDownloadFailed => '新版本下載失敗，請再試一次。';

  @override
  String get reloadTimedOut => '新版本還沒下載完成。再試一次可以繼續等待。';

  @override
  String get reloadTakeOverFailed => '新版本無法啟動。請關閉這個 App 的所有分頁，再重新開啟。';

  @override
  String get updatesOpenAddress => '請在瀏覽器開啟這個網址：';

  @override
  String get updatesCheckSetting => '自動檢查';

  @override
  String get updatesCheckSettingNote =>
      'Gateway 會在啟動時和每 12 小時向 GitHub 查詢一次。即使關閉，按下「立即檢查」仍會查詢一次。';

  @override
  String get updatesPrereleaseSetting => '也提供預發行版';

  @override
  String get updatesCheckNow => '立即檢查';

  @override
  String get updatesTooSoon => '一分鐘內已經檢查過更新。';

  @override
  String get updatesSettingsChanged => '設定剛剛被改過了，請再試一次。';

  @override
  String get advisoriesTitle => '已知問題';

  @override
  String advisoryAffects(String hosts) {
    return '影響：$hosts。';
  }

  @override
  String get advisoryThisApp => '這個 App';

  @override
  String get advisoryGateway => 'Gateway';

  @override
  String get advisoryWebApp => '網頁版';

  @override
  String advisoryNode(String id) {
    return '節點 $id';
  }

  @override
  String advisoryFixedIn(String version) {
    return '已在 $version 修正。';
  }

  @override
  String get advisoryUpdateNow => '請盡快更新。';

  @override
  String get advisoryUpdate => '方便時請更新。';

  @override
  String advisoryWorkaround(String text) {
    return '處理方式：$text';
  }

  @override
  String get advisoryHide => '隱藏';

  @override
  String get advisorySecurity => '安全';

  @override
  String get advisorySecuritySemantics => '安全公告';

  @override
  String upgradeServerNamed(String version) {
    return '你的 Gateway 執行的是 pirc $version。請安裝該發行版的 App 後再繼續。';
  }

  @override
  String upgradeServerOlder(String version, String appVersion) {
    return '你的 Gateway 執行的是 pirc $version，比這個 App 舊。請把 Gateway 更新到 pirc $appVersion。';
  }

  @override
  String get upgradeWebBody => '這個頁面和你的 Gateway 版本不符。重新載入即可取得 Gateway 提供的版本。';

  @override
  String updatesLastGood(String time) {
    return '上次成功檢查：$time。';
  }

  @override
  String updatesNoUpgradePath(String version) {
    return 'pirc $version 無法直接安裝：它沒有從目前資料庫升級的路徑。請依它的發行說明先安裝指定版本。';
  }

  @override
  String get updatesMixedVersions => '並非所有部分都執行同一個版本。請一起更新 Gateway、所有節點和 App。';

  @override
  String get updatePlanTitle => '安裝更新';

  @override
  String get updatePlanUnavailable => '無法連上更新程式。在它回應之前，只能手動更新。';

  @override
  String updatePlanPreparing(String version) {
    return '正在下載並檢查 pirc $version…';
  }

  @override
  String updatePlanReady(String version, String time) {
    return '更新到 $version 已可核准，期限到 $time。';
  }

  @override
  String get updatePlanConsented => '更新已核准，即將開始。';

  @override
  String updatePlanWaitingIdle(String time) {
    return '沒有工作在執行時就會開始更新，最晚到 $time。';
  }

  @override
  String updatePlanDraining(String time) {
    return '正在等待執行中的工作結束（最晚 $time）。新訊息會先等候。';
  }

  @override
  String updatePlanApplying(String version) {
    return '正在更新到 $version。pirc 會重新啟動，更新完成後請重新打開 App。';
  }

  @override
  String get updatePlanRollingBack => '更新失敗，正在復原。';

  @override
  String get updatePlanRecovery => '這次更新需要在 Gateway 主機上處理。';

  @override
  String updatePlanDone(String version) {
    return '已更新到 $version。';
  }

  @override
  String updatePlanAborted(String version) {
    return '更新到 $version 已取消，沒有任何變更。';
  }

  @override
  String updatePlanExpired(String version) {
    return '更新到 $version 在開始前就過期了，沒有任何變更。';
  }

  @override
  String updatePlanRolledBack(String version) {
    return '更新到 $version 失敗，已復原。';
  }

  @override
  String get updatePlanReview => '檢視並核准';

  @override
  String updatePlanHostUpdating(String node) {
    return '$node：正在更新。';
  }

  @override
  String updatePlanHostUpdated(String node) {
    return '$node：已更新。';
  }

  @override
  String updatePlanHostRolledBack(String node) {
    return '$node：已復原。';
  }

  @override
  String updatePlanHostRestoring(String node) {
    return '$node：正在還原備份，完成前不接受工作。';
  }

  @override
  String updatePlanHostAway(String node) {
    return '$node：未連線，尚未確認復原，確認前不接受工作。';
  }

  @override
  String updatePlanHostWaiting(String node) {
    return '$node：尚未確認復原，確認前不接受工作。';
  }

  @override
  String updatePlanHostFailed(String node) {
    return '$node：復原失敗，復原前不接受工作。';
  }

  @override
  String updatePlanWaitingFor(String nodes) {
    return '更新要等這些節點連上後才會開始：$nodes。';
  }

  @override
  String updatePlanNotBackedUp(String services) {
    return '沒有備份，復原時不會還原：$services。';
  }

  @override
  String get updatePlanCancel => '取消更新';

  @override
  String updatePlanPrepare(String version) {
    return '準備更新到 $version';
  }

  @override
  String get updatePlanNone => '目前沒有準備中的更新。';

  @override
  String updateSheetTitle(String version) {
    return '更新到 $version';
  }

  @override
  String get updateSheetApproves => '你要核准的內容';

  @override
  String updateSheetDigest(String digest) {
    return '計畫雜湊值 $digest…';
  }

  @override
  String updateSheetWaitingPeriod(int hours, int wait) {
    return '這個發行版 $hours 小時前發布。它的等待期是 $wait 小時，讓有問題的發行版來得及撤回。';
  }

  @override
  String get updateSheetStops =>
      'pirc 會短暫停止。重新啟動時，等待你回答的工作、側邊欄終端機、背景工作和瀏覽器都會結束。對話會保留。';

  @override
  String get updateSheetWhen => '時機';

  @override
  String get updateSheetNow => '立即更新';

  @override
  String get updateSheetWhenIdle => '閒置時更新';

  @override
  String get updateSheetWhenIdleLater => '等待期結束後才能選。';

  @override
  String get updateSheetDeadline => '最多等待';

  @override
  String updateSheetHours(int hours) {
    return '$hours 小時';
  }

  @override
  String get updateSheetOverrun => '如果執行中的工作超過 10 分鐘還沒結束';

  @override
  String get updateSheetOverrunCancel => '取消更新';

  @override
  String get updateSheetOverrunWait => '再多等一下';

  @override
  String get updateSheetOverrunStop => '在下一個工具步驟停止它們';

  @override
  String get updateSheetExtra => '最多再等';

  @override
  String updateSheetMinutes(int minutes) {
    return '$minutes 分鐘';
  }

  @override
  String get updateSheetApprove => '在瀏覽器中核准';

  @override
  String get updateSheetNotNow => '暫不更新';

  @override
  String get updateSheetConfirmTitle => '要在等待期內更新嗎？';

  @override
  String updateSheetConfirmBody(int hours, int wait) {
    return '這個發行版 $hours 小時前發布。它的等待期是 $wait 小時，讓有問題的發行版來得及撤回。仍要立即更新嗎？';
  }

  @override
  String get updateSheetPlanChanged => '計畫已變更，請重新檢視。';

  @override
  String get updateSheetWebOnly => '如果你沒有已配對的裝置，就在這個瀏覽器中核准；如果有，請在該裝置上核准。';

  @override
  String get updateSheetApproveHere => '核准';

  @override
  String updateSheetWebConfirmTitle(String version) {
    return '要把 pirc 更新到 $version 嗎？';
  }

  @override
  String get updateSheetWebConfirmBody =>
      '你以這個 pirc 擁有者的身分核准這個計畫。會停止的項目已列在計畫中。';

  @override
  String get updateDrainingBanner => 'pirc 正在更新。新訊息和工作會等更新完成後再開始。';

  @override
  String get composerHeldForUpdate => '更新完成後送出';

  @override
  String get composerUpdateDraining =>
      'pirc 正在更新，所以這則訊息沒有送出。訊息保留在這裡，更新完成後請再送一次。';

  @override
  String updatePlanRenew(String version) {
    return '再次核准更新到 $version';
  }

  @override
  String updateSheetFixes(String titles) {
    return '修正：$titles';
  }

  @override
  String get updateSheetHostsCompose => '會更新 Gateway 和聊天節點。';

  @override
  String get updateSheetHostsGateway => '會更新 Gateway。';

  @override
  String updateSheetNotUpdated(String nodes) {
    return '這個計畫不會更新：$nodes。請自行更新它們。';
  }

  @override
  String get updateSheetDowntime => '預估停機時間：執行中的工作結束後，服務重新啟動約需 1 到 2 分鐘。';

  @override
  String get appUpdateAction => '更新 App';

  @override
  String appUpdateDetail(String version, String size) {
    return 'pirc $version · $size';
  }

  @override
  String get appUpdateCheckFirst => '上次檢查已超過一天。請先立即檢查，再更新 App。';

  @override
  String get appUpdateConfirmTitle => '要在等待期內更新 App 嗎？';

  @override
  String appUpdateDownloading(String version) {
    return '正在下載 pirc $version…';
  }

  @override
  String appUpdatePercent(int percent) {
    return '$percent%';
  }

  @override
  String get appUpdateAllowTitle => '允許 pirc 安裝應用程式';

  @override
  String get appUpdateAllowBody =>
      '在你允許之前，Android 會關閉這項功能。請開啟設定、為 pirc 打開它，再回來：更新會自動繼續。';

  @override
  String get appUpdateOpenSettings => '開啟設定';

  @override
  String get appUpdateInstalling => '正在安裝…';

  @override
  String get appUpdateInstallingBody =>
      '請在 Android 的對話框中確認。更新安裝完成後，pirc 會重新啟動。';

  @override
  String get appUpdateTryAgain => '再試一次';

  @override
  String get appUpdateProblemNetwork => '下載中斷了。請檢查網路連線後再試一次。';

  @override
  String get appUpdateProblemHttp => 'GitHub 沒有提供這個檔案。請稍後再試。';

  @override
  String get appUpdateProblemTooLarge => '下載的檔案比發行版所列的大，已停止並刪除。';

  @override
  String get appUpdateProblemMismatch => '下載的檔案與發行版所列的不符，已刪除，沒有安裝。';

  @override
  String get appUpdateProblemForeignHost => 'GitHub 把下載導向 pirc 不信任的位址，已停止。';

  @override
  String get appUpdateProblemStorage => '手機空間不足，無法下載或安裝更新。';

  @override
  String get appUpdateProblemInvalid => '這個發行版的檔案 pirc 無法安裝。';

  @override
  String get appUpdateProblemSignature =>
      'Android 拒絕了：這個版本的簽署金鑰與已安裝的 App 不同。請解除安裝 pirc、安裝新版本，再重新配對這支手機。';

  @override
  String get appUpdateProblemIncompatible =>
      '這支手機無法安裝這個版本。它需要 Android 10 以上的 64 位元 ARM 手機。';

  @override
  String get appUpdateProblemFailed => 'Android 無法安裝這次更新。';

  @override
  String appDownloadTitle(String version) {
    return '適用於這台 Mac 的 pirc $version';
  }

  @override
  String get appDownloadBody => '從發行頁面下載，取代「應用程式」裡的 App。';

  @override
  String get welcomeTitle => '歡迎使用 pirc';

  @override
  String get welcomeSubtitle => '和你的 pots 聊天，查看工作進度。';

  @override
  String get welcomeStart => '開始使用';

  @override
  String get welcomePreferences => '語言與外觀';

  @override
  String get pairingHelp => '說明';

  @override
  String get pairingHelpIntro =>
      '在已登入 Gateway 的瀏覽器開啟「設定 → 裝置 → 配對手機」，頁面會以 QR 碼和文字顯示 Gateway 網址。這台裝置需要能透過私人網路連到該網址。';

  @override
  String get pairingHelpDeviceTokens => '裝置權杖與反向代理';

  @override
  String get pairingHelpTroubleshooting => '疑難排解';

  @override
  String get pairingHelpQuickstart => '快速開始：配對與第一個 pot';

  @override
  String get pairingAddressManual => '手動輸入網址';

  @override
  String get pairingSuccess => '已配對並連線';

  @override
  String get firstPotTitle => '你的第一個 pot';

  @override
  String get firstPotSubtitle => '為你的 pot 取名，選擇它能做的事。';

  @override
  String get firstPotCreate => '建立第一個 pot';

  @override
  String get potReceived => '已收到訊息';

  @override
  String get potThinking => '思考中';

  @override
  String get potReplying => '回覆中';

  @override
  String get replyingTitle => '正在回覆';

  @override
  String replyingNames(String names) {
    return '$names正在回覆';
  }

  @override
  String get stopThisReply => '停止這次回覆';

  @override
  String get messageCut => '這裡只顯示回答的前段。';

  @override
  String get messageOpenFull => '開啟全文';

  @override
  String get messageFullTitle => '完整回答';

  @override
  String get showFullMessage => '顯示完整訊息';

  @override
  String get collapseMessage => '收合';

  @override
  String get copyWholeMessage => '複製整則';

  @override
  String get selectText => '選取文字';

  @override
  String get copyCode => '複製程式碼';

  @override
  String jumpToNewest(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 則新訊息，前往最新',
      zero: '回到最新訊息',
    );
    return '$_temp0';
  }

  @override
  String get searchMessages => '搜尋訊息';

  @override
  String get searchHistoryFailed => '無法搜尋全部訊息。';

  @override
  String get searchNoMatches => '找不到符合的訊息';

  @override
  String get previousMatch => '上一筆';

  @override
  String get nextMatch => '下一筆';

  @override
  String get searchHistoryLoading => '正在搜尋較早的訊息…';

  @override
  String searchMatchCount(int current, int total) {
    return '第 $current 筆，共 $total 筆';
  }

  @override
  String get replyStopping => '正在停止回覆…';

  @override
  String get threadWaitingHost => '等待聊天節點';

  @override
  String get threadJoined => '已加入目前的回覆';

  @override
  String threadWaitingBusy(String names) {
    return '等待中：$names正在處理其他事';
  }

  @override
  String threadWaitingPaused(String names) {
    return '等待中：$names已暫停';
  }

  @override
  String get threadTakeBack => '收回';

  @override
  String get threadWaitingBudget => '等待額度';

  @override
  String limitPotMoney(String left) {
    return '這個 pot 的每月金額上限剩下 $left，不夠下一次請求。';
  }

  @override
  String limitAccountMoney(String left) {
    return '所有 pot 合計的每月金額上限剩下 $left，不夠下一次請求。';
  }

  @override
  String limitPotTokens(String left) {
    return '這個 pot 的每日 token 上限剩下 $left 個 token，不夠下一次請求。';
  }

  @override
  String limitAccountTokens(String left) {
    return '所有 pot 合計的每日 token 上限剩下 $left 個 token，不夠下一次請求。';
  }

  @override
  String limitPotMoneyNearly(String left) {
    return '這個 pot 的每月金額上限快用完了：剩下 $left。';
  }

  @override
  String limitPotTokensNearly(String left) {
    return '這個 pot 的每日 token 上限快用完了：剩下 $left 個 token。';
  }

  @override
  String limitUnpriced(String tokens) {
    return '沒有這個模型的價格資料，金額上限算不到它。已設定每日 $tokens 個 token 的上限，可在 pot 設定修改。';
  }

  @override
  String noticeYouStopped(String name) {
    return '你停止了$name的回覆。';
  }

  @override
  String noticeUserStopped(String name) {
    return '使用者停止了$name的回覆。';
  }

  @override
  String noticeReplyFailed(String name, String reason) {
    return '$name無法回覆這則訊息：$reason';
  }

  @override
  String get noticeNotAllWoken => '這裡不是每個 pot 都被喚醒。';

  @override
  String noticeNotWoken(String name, String reason) {
    return '$name沒有被喚醒：$reason';
  }

  @override
  String noticeWakeDepth(String limit) {
    return '這串訊息已達深度上限（$limit）';
  }

  @override
  String noticeWakeFanout(String limit) {
    return '這串訊息已達同時喚醒的上限（$limit）';
  }

  @override
  String get noticeRootStopped => '這串訊息已被停止';

  @override
  String get noticePotArchived => '這個 pot 已封存';

  @override
  String get reasonNotMember => '你已經不是那個群組的成員';

  @override
  String get reasonUnconfirmed => '無法確認是否送達';

  @override
  String get reasonPotArchived => 'pot 已經封存';

  @override
  String get reasonPotStopped => 'pot 在收下訊息之前就停止了';

  @override
  String pushErrorAnswered(String status) {
    return 'Gateway 回應 $status';
  }

  @override
  String get pushErrorNoKey => 'Gateway 沒有提供推播金鑰';

  @override
  String get pushErrorNoSubscription => 'Gateway 沒有建立推播訂閱';

  @override
  String get pushErrorUnpaired => '這台裝置尚未配對';

  @override
  String get pushErrorNoDistributor => '推播分派器沒有安裝';

  @override
  String get pushErrorDistributor => '無法向推播分派器註冊';

  @override
  String get pushErrorNoKeys => '推播分派器沒有提供 Web Push 金鑰；需要 UnifiedPush 3';

  @override
  String get pushErrorEndpoint => '無法註冊這個推播端點';

  @override
  String get modeWork => '工作';

  @override
  String get modeWorkDescription => '在 repository 裡寫程式的對話。';

  @override
  String get modePot => 'Pot';

  @override
  String get modePotDescription => '有名字的 pot 自己的長期對話。';

  @override
  String get noticeSessionRestarted => '這個 pot 之前的對話已經不在，已開始新的對話。它不記得之前說過的話。';

  @override
  String get noticeBudgetDismissed => '已略過預算申請。';

  @override
  String get noticeBudgetDenied => '預算申請已拒絕。';

  @override
  String get noticeBudgetApproved => '預算申請已核准。';

  @override
  String noticeBudgetApprovedMoney(String amount) {
    return '預算申請已核准：本月增加 $amount。';
  }

  @override
  String noticeBudgetApprovedTokens(String tokens) {
    return '預算申請已核准：今天增加 $tokens tokens。';
  }

  @override
  String noticeModelDenied(String title, String reason) {
    return '工作「$title」的模型核准已拒絕，理由：$reason';
  }

  @override
  String noticeEffectDenied(String op, String target, String reason) {
    return '已拒絕對 $target 執行 $op，理由：$reason';
  }

  @override
  String noticeWorkOpened(String title, String workspace) {
    return '在 $workspace 開始了「$title」。';
  }

  @override
  String noticeHandover(String count) {
    return '提議交接 $count 個項目。';
  }

  @override
  String noticeAsksModel(String model, String title) {
    return '想用 $model 做「$title」。';
  }

  @override
  String noticeAsksMoney(String amount) {
    return '預算申請：本月增加 $amount。';
  }

  @override
  String noticeAsksTokens(String tokens) {
    return '預算申請：今天增加 $tokens tokens。';
  }

  @override
  String noticeReason(String reason) {
    return '理由：$reason';
  }

  @override
  String get noticeLoopGuard => '迴圈防護：已暫停這串訊息。';

  @override
  String get limitMessagesWait => '訊息會先等著：提高上限、改用其他模型，或收回訊息。';

  @override
  String get threadChecking => '正在確認訊息是否送達…';

  @override
  String get threadTakeBackFailed => '無法收回這則訊息。';

  @override
  String replyFailed(String name) {
    return '$name無法回覆';
  }

  @override
  String get potWaiting => '等你處理';

  @override
  String get potIdle => '待命中';

  @override
  String get potDone => '已完成';

  @override
  String get potLookTitle => '外觀';

  @override
  String potLookPreview(String name) {
    return '$name 的外觀預覽';
  }

  @override
  String get potLookCancel => '取消';

  @override
  String get potLookDone => '完成';

  @override
  String get potLookModeSection => '外觀來源';

  @override
  String get potLookModeCreature => '生物';

  @override
  String get potLookModeColor => '單色';

  @override
  String get potLookModeImage => '自訂圖片';

  @override
  String get customColor => '自訂顏色';

  @override
  String get customColorArea => '飽和度與亮度';

  @override
  String customColorAreaValue(int saturation, int brightness) {
    return '飽和度 $saturation%，亮度 $brightness%';
  }

  @override
  String get customColorHue => '色相';

  @override
  String get customColorCode => '色碼';

  @override
  String get customColorCodeError => '請輸入 6 位色碼（0–9、A–F），例如 #5D7FDB。';

  @override
  String get potLookColorSection => '顏色';

  @override
  String potLookColorSwatch(int color) {
    return '顏色 $color';
  }

  @override
  String get potLookColor1 => '霧藍';

  @override
  String get potLookColor2 => '鼠尾草綠';

  @override
  String get potLookColor3 => '陶土';

  @override
  String get potLookColor4 => '丁香紫';

  @override
  String get potLookColor5 => '沙色';

  @override
  String get potLookColor6 => '石灰';

  @override
  String get potLookColor7 => '杏色';

  @override
  String get potLookColor8 => '墨色';

  @override
  String get potLookSolidColor1 => '石板藍';

  @override
  String get potLookSolidColor2 => '藍綠';

  @override
  String get potLookSolidColor3 => '赤陶';

  @override
  String get potLookSolidColor4 => '梅紫';

  @override
  String get potLookSolidColor5 => '橄欖';

  @override
  String get potLookShapeSection => '形狀';

  @override
  String get potLookMoreShapes => '更多形狀';

  @override
  String get potLookShapesTitle => '形狀';

  @override
  String get potLookShapeBasic => '基本';

  @override
  String get potLookShapeSpecial => '特殊';

  @override
  String get potLookShapeRandom => '隨機';

  @override
  String get potLookShapeRandomHint => '同一個 pot 的隨機形狀在每台裝置上都會一樣。';

  @override
  String get potLookShuffle => '重新產生';

  @override
  String get potLookShuffleHint => '新的隨機形狀';

  @override
  String get potLookRandomize => '隨機搭配';

  @override
  String get potLookRandomizeHint => '隨機搭配顏色和形狀';

  @override
  String get potLookRandomizeNote => '隨機搭配只會改變顏色和形狀。';

  @override
  String get potLookUndo => '復原';

  @override
  String get potLookUndoRandom => '復原隨機搭配';

  @override
  String get potLookSolidNote => '單色會顯示 pot 名稱的第一個字。';

  @override
  String get potLookImageNote => '選擇圖片，再調整位置、縮放和亮度。圖片會依形狀裁切。';

  @override
  String get potLookImageChoose => '選擇圖片';

  @override
  String get potLookImageChange => '調整或更換圖片';

  @override
  String get potLookImageRemove => '移除圖片';

  @override
  String get potLookImageEmpty => '還沒有圖片';

  @override
  String get potLookImageEmptyHint => '選擇一張圖片作為這個 pot 的外觀。';

  @override
  String get potLookImageFailed => '無法開啟圖片編輯器。';

  @override
  String get potLookCreatureNote => '只能選顏色和形狀。生物的眼睛和動作會跟著狀態改變。';

  @override
  String get potLookShapeBlob => '柔軟';

  @override
  String get potLookShapeCircle => '圓';

  @override
  String get potLookShapeRound => '圓角方';

  @override
  String get potLookShapePill => '膠囊';

  @override
  String get potLookShapeCloud => '雲';

  @override
  String get potLookShapeFlower => '花';

  @override
  String get potLookShapeScallop => '餅乾';

  @override
  String get potLookShapeStar4 => '四角星';

  @override
  String get potLookShapeHexagon => '六角';

  @override
  String get potLookShapeTriangle => '三角';

  @override
  String get potLookShapeDrop => '水滴';

  @override
  String get potLookShapeTilt => '斜方塊';

  @override
  String get potLookShapePot => '花盆';

  @override
  String get potLookShapePudding => '布丁';

  @override
  String get potLookShapeSlime => '史萊姆';

  @override
  String get potLookShapeGhost => '幽靈';

  @override
  String get potLookShapeSprout => '嫩芽';

  @override
  String get potLookShapeApple => '蘋果';

  @override
  String get potLookShapeGummy => '軟糖';

  @override
  String get potLookShapeCat => '貓耳';

  @override
  String get potLookImageSection => '圖片';

  @override
  String get potLookShapeRandomTitle => '隨機形狀';

  @override
  String get potLookRandomPairingTitle => '隨機配對';

  @override
  String get activityMarkReadUnknown => '不確定是否已標示為已讀。請確認通知；沒有再次標示。';

  @override
  String get groupDeleteUnknown => '不確定群組是否已刪除。請確認目前的群組；沒有再次刪除。';

  @override
  String get potNoteUpdateUnknown => '不確定筆記變更是否送達 Gateway。已重新讀取筆記。';

  @override
  String get potResetTrustUnknown => '不確定信任是否已重設。已重新讀取 pot；請確認目前的信任狀態。';

  @override
  String get potResumeUnknown => '不確定 pot 是否已恢復。請確認目前狀態；沒有再次恢復。';

  @override
  String get calendarChanged => '行事曆已在其他地方變更。已顯示最新行事曆；請再試一次。';

  @override
  String get calendarActionUnknown => '不確定變更是否送達 Gateway。請確認行事曆；沒有再次送出。';

  @override
  String get needsGateway => '尚未連上 Gateway，這個動作需要連線。';

  @override
  String get calendarStillLoading => '正在等待行事曆載入。';

  @override
  String get calendarAlreadySaved => '先前儲存的內容已經在行事曆中。請關閉表單，再編輯該事件。';

  @override
  String get memoryEntryChanged => '這則記憶在顯示之後改過或移除了。請看過再決定。';

  @override
  String get memoryChangeFailed => '記憶變更沒有完成。已顯示目前的項目；請檢查後再試。';

  @override
  String get memoryChangeUnknown => '不確定記憶變更是否送達 Gateway。已重新讀取目前的項目。';

  @override
  String get settingChangeUnknown => '不確定設定變更是否送達 Gateway。已重新讀取目前的值。';

  @override
  String get calendarAccessFailed => '行事曆存取設定沒有變更。請檢查後再試。';

  @override
  String get providersChanged => '模型供應商已在其他地方變更。已顯示目前的清單；請再試一次。';

  @override
  String get providersActionFailed => '供應商變更沒有完成。請檢查目前的供應商後再試。';

  @override
  String get providersOutcomeUnknown => '不確定供應商變更是否送達 Gateway。已重新讀取目前的供應商。';

  @override
  String get pushTestFailed => '無法送出測試通知。請再試一次。';

  @override
  String get pushTestUnknown => '不確定測試通知是否已送出。請確認這支手機的通知。';

  @override
  String get pushTestUnknownMac => '不確定測試通知是否已送出。請確認手機或瀏覽器的通知；這台 Mac 不接收推播。';

  @override
  String get pushSettingFailed => '通知設定沒有變更。已顯示目前的值。';

  @override
  String get pushSettingUnknown => '不確定通知設定是否送達 Gateway。已重新讀取目前的值。';

  @override
  String get pushTargetRemoveFailed => '無法移除通知目標。已顯示目前的目標。';

  @override
  String get pushTargetRemoveUnknown => '不確定通知目標是否已移除。已重新讀取目前的目標。';

  @override
  String get deviceRevokeFailed => '無法移除裝置。已顯示目前的裝置清單。';

  @override
  String get deviceRevokeUnknown => '不確定裝置是否已移除。已重新讀取目前的裝置清單。';

  @override
  String get updatesActionFailed => '更新動作沒有完成。請檢查更新狀態後再試。';

  @override
  String get updatesOutcomeUnknown => '不確定這個動作是否送達 Gateway。已重新讀取更新狀態。';

  @override
  String get takeOverUnknown => '不確定接管是否送達 Gateway。請確認這個工作的目前狀態；沒有再次接管。';

  @override
  String get workActionUnknown => '不確定這項變更是否送達 Gateway。請確認工作清單；沒有再次送出。';

  @override
  String get projectRemoveUnknown => '不確定專案是否已移除。請確認清單；沒有再次移除。';

  @override
  String get projectResourceUnknown => '不確定資源設定是否送達 Gateway。已重新讀取目前的值。';

  @override
  String get projectTrustUnknown => '不確定專案信任變更是否送達 Gateway。已重新讀取規則。';

  @override
  String get taskStopUnknown => '不確定停止要求是否送達主機。請確認工作的目前狀態；沒有再次停止。';

  @override
  String get terminalStartUnknown => '不確定終端是否已啟動。請確認狀態；沒有再次要求新終端。';

  @override
  String get terminalStillStarting => '終端仍在啟動中。請再次確認是否已就緒。';

  @override
  String get potPauseUnknown => '不確定 pot 是否已暫停。請確認目前狀態；沒有再次暫停。';

  @override
  String get projectChecksTab => '檢查';

  @override
  String get projectChecksListGroup => '執行後檢查';

  @override
  String get projectChecksListNote =>
      '執行成功結束後，主機會在專案中依序執行這些指令。所有檢查都以結束代碼 0 結束，執行才算已驗證。';

  @override
  String get projectChecksEmpty => '尚未設定檢查。加入檢查前，執行不會標示為已驗證。';

  @override
  String get projectChecksAdd => '新增檢查';

  @override
  String get projectChecksAddTitle => '新增檢查';

  @override
  String get projectChecksEditTitle => '編輯檢查';

  @override
  String get projectChecksName => '名稱';

  @override
  String get projectChecksCommand => '指令';

  @override
  String get projectChecksCommandHint => '會在專案資料夾中用 bash -c 執行。';

  @override
  String projectChecksNameInvalid(int max) {
    return '請輸入 1 到 $max 個字的單行名稱。';
  }

  @override
  String projectChecksCommandInvalid(int max) {
    return '請輸入 1 到 $max 個字的指令。';
  }

  @override
  String get projectChecksTestNote =>
      '讀得到測試執行器的完整摘要時，才會顯示通過、失敗與略過數量：cargo test、flutter test、dart test、pytest、go test（需加 -v 或 -json）與 jest。';

  @override
  String get projectChecksMoveUp => '上移';

  @override
  String get projectChecksMoveDown => '下移';

  @override
  String get projectChecksRemove => '移除';

  @override
  String get projectChecksClear => '清除所有檢查';

  @override
  String projectChecksMaxNote(int max) {
    return '最多 $max 項檢查，依序執行。';
  }

  @override
  String get projectChecksTimeoutGroup => '逾時';

  @override
  String get projectChecksTimeoutLabel => '每項檢查的逾時（秒）';

  @override
  String get projectChecksSeconds => '秒';

  @override
  String projectChecksTimeoutHint(int min, int max, int defaultSeconds) {
    return '$min 到 $max 秒，預設 $defaultSeconds 秒。';
  }

  @override
  String projectChecksTimeoutInvalid(int min, int max) {
    return '請輸入 $min 到 $max 之間的整數秒數。';
  }

  @override
  String get projectChecksSave => '儲存';

  @override
  String get projectChecksSaved => '已儲存';

  @override
  String get projectChecksSavedToast => '檢查已儲存。';

  @override
  String get projectChecksConflict => '檢查已在其他裝置上變更，已重新讀取。你的修改還在，再儲存一次即可套用。';

  @override
  String get projectChecksConflictReadFailed => '檢查已在其他裝置上變更，但無法讀取最新內容，請再試一次。';

  @override
  String get projectChecksSaveUnknown =>
      '不確定檢查是否已送到 Gateway。請檢查狀態以重新讀取目前的檢查；不會再次儲存。';

  @override
  String get projectChecksSaveFailed => '檢查未儲存。你的修改還在，請再試一次。';

  @override
  String get projectChecksLoadFailed => '無法載入檢查。';

  @override
  String get projectChecksNoAccess => '你沒有權限檢視此專案的檢查。';

  @override
  String get projectChecksSaveNoAccess => '你無法變更此專案的檢查。';

  @override
  String get projectChecksOffline => '連線到 Gateway 後才能變更檢查。';

  @override
  String get documentFrameLabel => '文件';

  @override
  String get documentFrameLoading => '正在載入文件…';

  @override
  String get documentFrameRefused => '這裡不顯示這份文件：目前的瀏覽器和伺服器無法讓它完全不連網路。';

  @override
  String get documentFrameUnavailable => '無法載入這份文件。如果一直發生，提供 pirc 的伺服器可能需要更新。';

  @override
  String get potDomainsGroup => '網路';

  @override
  String get potDomainsTitle => '指令可連線的網域';

  @override
  String get potDomainsSubtitle => '所有 pots 及其工作的終端指令';

  @override
  String get potDomainsRowNone => '尚未加入';

  @override
  String potDomainsRowCount(int count) {
    return '已加入 $count 個';
  }

  @override
  String get potDomainsBuiltIn => 'pot 工作內建';

  @override
  String potDomainsBuiltInCount(int count) {
    return '$count 個網域';
  }

  @override
  String get potDomainsBuiltInNote =>
      'pot 開出的工作可以用指令連到這些網域。pot 自己的指令連不到其中任何一個，只能連到你加入的網域；需要的話請在下面加入。';

  @override
  String get potDomainsAdded => '你加入的';

  @override
  String get potDomainsEmpty => '尚未加入網域';

  @override
  String get potDomainsHint => 'example.com 或 *.example.com';

  @override
  String get potDomainsAdd => '加入網域';

  @override
  String potDomainsRemove(String domain) {
    return '移除 $domain';
  }

  @override
  String get potDomainsSendNote => '在這裡加入的網域，pot 也能把資料傳過去。';

  @override
  String get potDomainsWhenNote =>
      '移除會立即生效，執行中的 agent 也一樣，已開啟的連線會被關閉。新增的網域要到 agent 下次啟動才生效。';

  @override
  String get potDomainsFormNote =>
      '只能連 443 連接埠。*.example.com 包含 example.com 底下的子網域，不包含 example.com 本身。';

  @override
  String get potDomainsMachineNote => '各台主機自己的設定可能另外放行或封鎖網域，這裡不會顯示。';

  @override
  String get potDomainsReadNote => '這和 pot 設定裡的「可以讀的網址」不同，那一項是用來閱讀網頁。';

  @override
  String get potDomainsUrl => '只輸入網域名稱，不要包含 https:// 或路徑。';

  @override
  String potDomainsUseHost(String host) {
    return '改用 $host';
  }

  @override
  String get potDomainsPort => '不要填連接埠，一律使用 443。';

  @override
  String get potDomainsAddress => '不能加入 IP 位址。';

  @override
  String get potDomainsLocal => '不能加入 localhost 或區域網路的名稱。';

  @override
  String get potDomainsSingleLabel => '請輸入完整的網域名稱，例如 example.com。';

  @override
  String get potDomainsWildcard => '*. 只能放在像 example.com 這樣的網域前面。';

  @override
  String get potDomainsInvalid => '這不是網域名稱。';

  @override
  String get potDomainsDuplicate => '清單裡已經有這個網域。';

  @override
  String potDomainsFull(int count) {
    return '清單最多 $count 個網域。移除一個之後才能再加入。';
  }

  @override
  String get potDomainsConflict => '清單在別的裝置上改過了。這是目前的清單。';

  @override
  String get potDomainsSaving => '儲存中';

  @override
  String get potDomainsOffline => '離線中。這是上次讀到的清單，目前無法修改。';

  @override
  String potDomainsNodeOffline(String host) {
    return '$host 離線中。重新連線時才會收到清單，在那之前沿用原本的清單。';
  }

  @override
  String potDomainsNodeOutdated(String host) {
    return '$host 的版本不支援這份清單，請更新。';
  }

  @override
  String potDomainsNodeUnconfirmed(String host) {
    return '$host 尚未確認收到清單。';
  }

  @override
  String get devicePhoneTitle => '配對手機';

  @override
  String devicePhoneStepOpen(String start) {
    return '在手機開啟 pirc。新安裝時先點「$start」。';
  }

  @override
  String devicePhoneStepScan(String scan, String next) {
    return '點「$scan」掃描這個 QR 碼，再點「$next」。';
  }

  @override
  String devicePhoneStepApprove(String approve, String pair) {
    return '在自動開啟的瀏覽器點「$approve」，把 6 位數代碼輸入 App，再點「$pair」。';
  }

  @override
  String devicePhoneQr(String address) {
    return 'Gateway 網址 $address 的 QR 碼';
  }

  @override
  String devicePhoneUnreachable(String host) {
    return '手機連不到 $host，它指的是你現在用的這台電腦。請改用手機連得到的網址開啟這個頁面，再掃描。';
  }

  @override
  String get devicePhoneNotHttps =>
      '手機 App 需要 HTTPS，而這個頁面是 HTTP 網址。請改用 Gateway 的 HTTPS 網址開啟，再掃描。';

  @override
  String get claudeCodeRun => '執行 Claude Code';

  @override
  String get claudeCodeRunNote => 'pirc 會啟動你在主機上安裝並登入的 Claude Code。';

  @override
  String get claudeCodeTerms => 'Anthropic 商業條款';

  @override
  String get claudeCodeSwitchLoadFailed => '無法讀取這個開關。';

  @override
  String get claudeCodeSaveFailed => '無法儲存變更。';

  @override
  String get switchSaveNoAccess => '沒有儲存：Gateway 不接受這台裝置的存取權。請重新請求存取，再試一次。';

  @override
  String get switchSaveNoticeChanged => '沒有儲存：須知內容已經更新。請更新 App，再重新開啟。';

  @override
  String get switchSaveDisk => '沒有儲存：Gateway 無法把設定寫入磁碟。請檢查剩餘空間與權限，再試一次。';

  @override
  String get claudeCodeSaveUnknown => '不確定變更是否送達。開關顯示的是 Gateway 目前的設定。';

  @override
  String get claudeCodeCheckAgain => '重新檢查';

  @override
  String get claudeCodeChecking => '檢查中…';

  @override
  String get claudeCodeNodeTooOld => '請更新這台主機';

  @override
  String get claudeCodeNodeUnsupported => '這台主機尚不支援';

  @override
  String get claudeCodeNotInstalled => '請在這台主機安裝 Claude Code';

  @override
  String get claudeCodeTooOld => '請更新這台主機上的 Claude Code';

  @override
  String get claudeCodeNotSignedIn => '請在這台主機開啟終端機，在那裡登入';

  @override
  String get claudeCodeReady => '這台主機已就緒';

  @override
  String get claudeCodeStateUnknown => '請更新 App 以查看這台主機的狀態';

  @override
  String get claudeCodeNodeOffline => '主機離線';

  @override
  String get claudeCodeCheckFailed => '無法檢查這台主機';

  @override
  String get claudeCodeOwnModel => '它自己的預設模型';

  @override
  String claudeCodeRunsOn(String node) {
    return '在 $node 上執行';
  }

  @override
  String get claudeCodeSwitchedOff => '「執行 Claude Code」已關閉';

  @override
  String get claudeCodeWorkOnly => 'Claude Code 只能執行工作對話';

  @override
  String get approvalAsk => '詢問';

  @override
  String claudeCodeNotice(String node) {
    return '這個對話在 $node 上執行你自己的 Claude Code，部分 pirc 工具無法使用。';
  }

  @override
  String get claudeCodeAllowTitle => '要允許這個動作嗎？';

  @override
  String get claudeCodeAllowDangerTitle => '要允許這個可能有風險的動作嗎？';

  @override
  String get approvalLabelFileRead => '讀取檔案';

  @override
  String get claudeCodeRunReason => 'Claude Code 要求執行指令';

  @override
  String claudeCodeChangeReason(String path) {
    return 'Claude Code 要求修改 $path';
  }

  @override
  String claudeCodeReadReason(String path) {
    return 'Claude Code 要求讀取 $path';
  }

  @override
  String get claudeCodeNewSessionTitle => '要開始新的 Claude Code 工作階段嗎？';

  @override
  String get claudeCodeNewSessionMessage =>
      'Claude Code 已經沒有這個對話的紀錄，無法從中斷處接續。pirc 裡的歷史紀錄會保留，但新的工作階段不會記得它。';

  @override
  String get claudeCodeNoNewSession => 'Claude Code 已經沒有這個對話的紀錄，也沒有開始新的工作階段。';

  @override
  String claudeCodeKeyUsed(String source) {
    return '這次執行使用 API 金鑰（$source），費用記在該金鑰上，而不是 Claude 訂閱。';
  }

  @override
  String get claudeCodeSignedOut =>
      '這台主機上的 Claude Code 尚未登入，或登入已過期。請在該主機開啟終端機並在那裡登入。';

  @override
  String get claudeCodeBilling => 'Claude Code 的要求因帳務問題被拒絕。';

  @override
  String get claudeCodeNoAnswer => 'Anthropic 的服務沒有回應 Claude Code。';

  @override
  String get claudeCodeRequestFailed => 'Claude Code 的要求失敗。';

  @override
  String get claudeCodeLimitReached => '已達到 Claude Code 的用量上限。';

  @override
  String get claudeCodeLimitClose => 'Claude Code 快要達到用量上限。';

  @override
  String claudeCodeLimitResets(String time) {
    return '$time 重置。';
  }

  @override
  String claudeCodeUsage(String input, String cached, String output) {
    return 'Claude Code：輸入 $input 個 token（其中 $cached 個來自快取），輸出 $output 個 token。';
  }

  @override
  String claudeCodeUsageCost(String cost) {
    return '它自己估算目前的費用是 $cost，這不是帳單。';
  }

  @override
  String localQuestionTitle(String name) {
    return '$name 正在等你回覆';
  }

  @override
  String get localQuestionBody => '需要你的回答才能繼續。';

  @override
  String localApprovalTitle(String pot) {
    return '$pot 想使用模型';
  }

  @override
  String get localApprovalBody => '開啟查看它要用的模型和工作。';

  @override
  String localEffectApprovalTitle(String pot) {
    return '$pot 需要你核准';
  }

  @override
  String get localEffectApprovalBody => '查看它想做的確切動作。';

  @override
  String localBudgetTitle(String pot) {
    return '$pot 申請更多預算';
  }

  @override
  String get localBudgetBody => '開啟來核准或拒絕。';

  @override
  String localHandoverTitle(String pot) {
    return '$pot 提出交接';
  }

  @override
  String get localHandoverBody => '開啟對話查看。';

  @override
  String localMissedRunTitle(String schedule) {
    return '$schedule 已錯過';
  }

  @override
  String get localMissedRunBody => '現在執行，或略過這次。';

  @override
  String get localNotificationsNotAsked => 'pirc 還沒有獲准顯示通知';

  @override
  String get localNotificationsDenied => 'macOS 不允許 pirc 顯示通知';

  @override
  String get localNotificationsDeniedNote => '要允許通知，請開啟「系統設定」，選「通知」，再選 pirc。';

  @override
  String get localCategoryNeedsYouNote => '問題、核准、預算申請和交接';

  @override
  String get localCategoryMissedRuns => '錯過的排程';

  @override
  String get localCategoryMissedRunsNote => '等你決定要現在執行或略過的排程執行';

  @override
  String get localNotificationsNote =>
      'pirc 開啟中、視窗不在最前面時，會在這台 Mac 通知你。這些選擇只存在這台 Mac。';

  @override
  String get pushTargetsElsewhere => '推播到手機和瀏覽器';

  @override
  String get pushNoneElsewhere => '沒有手機或瀏覽器會收到推播通知。';

  @override
  String get diagnosticsTitle => '診斷';

  @override
  String get diagnosticsExport => '匯出診斷紀錄';

  @override
  String get diagnosticsClear => '清除';

  @override
  String get diagnosticsClearTitle => '清除診斷紀錄？';

  @override
  String get diagnosticsClearBody => '會刪除這台裝置上記錄的事件，其他資料不受影響。';

  @override
  String get diagnosticsNote =>
      '最近 7 天的連線狀態、失敗或過慢的請求、指令和 App 錯誤，含時間、編號、錯誤代碼和版本。不含訊息、草稿、檔名或檔案內容、網址、帳號名稱或密碼。紀錄只留在這台裝置上，不會傳送到任何地方。';

  @override
  String get diagnosticsEmpty => '目前沒有紀錄。';

  @override
  String get diagnosticsExportFailed => '無法儲存檔案。';

  @override
  String diagnosticsSaved(String name) {
    return '已儲存 $name';
  }

  @override
  String errorWithSentence(String words, String sentence) {
    return '$words（$sentence）';
  }

  @override
  String errorByCode(String code, String message) {
    String _temp0 = intl.Intl.selectLogic(code, {
      'workspace_conversation_running': '這個專案還有對話在執行。請先停止它。',
      'workspace_terminal_running': '這個專案還有終端機開著。請先關閉它。',
      'workspace_command_running': '這個專案還有指令在執行。請等它結束，或先停止它。',
      'workspace_changing': '這個專案有對話正在建立、搬移或刪除。請稍後再試。',
      'workspace_configured':
          '這個專案寫在主機的 PIRC_WORKSPACES 設定裡。請先從設定拿掉它並重新啟動主機，再回來移除。',
      'archive_failed': '主機無法更新已收起專案的清單',
      'files_full': '聊天檔案的空間已用完。請到「設定 → 檔案」刪除檔案或調高上限',
      'files_unsupported': '這台主機的 pirc 版本太舊，無法列出檔案',
      'aborted': '作業已中止',
      'acceptance_not_found': '找不到已接受的環境切換',
      'account_changed': '登入的帳號已經換了。請用原本的帳號重新操作',
      'admission_attempt_changed': '第一則訊息的送出嘗試已經改變，請查看結果',
      'admission_not_retryable': '只有確定被拒絕的訊息才能重送',
      'already_answered': '這個問題已經回覆過了',
      'already_decided': '這次交接已經決定了',
      'already_delivered': '這則訊息已經不在等待中',
      'already_handled': '已經有其他 pot 在處理',
      'already_noted': '這件事已經記下了',
      'antigravity_busy': 'Antigravity 正在這個 Node 上工作，結束後再檢查一次',
      'antigravity_disabled': '「執行 Antigravity」已關閉',
      'antigravity_node_unready': '這個 Node 還不能執行 Antigravity',
      'antigravity_notice_required': '要開啟必須先接受目前的聲明。如果 App 沒有顯示聲明，請更新 App',
      'antigravity_unsupported': '這個 Node 還不支援 Antigravity 對話',
      'antigravity_work_only': 'Antigravity 只能用在「工作」對話',
      'approval_expired': '這項核准已過期，請重新要求',
      'approval_mismatch': '這項核准是給其他工作的',
      'approval_review_required': '請先在最新版的 pirc 檢視內容再允許',
      'approval_unavailable': '這項核准不允許這次呼叫（等待中、已拒絕或已用過）',
      'arguments_too_large': '這次呼叫的內容太長，無法讓你檢視',
      'attachment_cleanup_pending': '正在清除過期的附件暫存，完成後再試一次',
      'attachment_conflict': '附件內容和當初的清單不一致',
      'attachment_mime_mismatch': '附件的圖片類型和內容不符',
      'attachment_storage_unavailable': '附件暫存目前無法使用。請保留原始檔案，稍後重試',
      'attachment_too_large': '附件超過 Node 或連線的大小上限',
      'attachments_expired': '尚未送出的附件暫存已過期，請重新上傳原始檔案',
      'attachments_incomplete': '所有附件上傳完成後才能送出這則訊息',
      'awaiting_approval': '正在等你核准',
      'bearer_not_allowed': '配對要求不能帶裝置權杖',
      'binding_changed': '聊天節點的綁定已經改變，重新整理後再解除',
      'browser_authority_revoked': '原本的瀏覽器要求已不再有授權',
      'browser_error': '瀏覽器操作失敗',
      'browser_stop_unconfirmed': '尚未確認瀏覽器已停止，工作階段資料會保留',
      'budget_exhausted': '預算已用完，上限內沒有空間處理這次要求',
      'budget_request_denied': '你已拒絕這個期間的預算申請，等你發新訊息後才能再申請',
      'budget_request_open': '這個 pot 已經有一筆等待中的預算申請',
      'budget_unlimited': '這項上限現在是關閉的，沒有可以提高的。拒絕這個申請就能結束它。',
      'calendar_conflict': '行事曆事件在這之後改過了，請重新讀取',
      'calendar_limit': '行事曆已達數量上限',
      'calendar_permission_required': '行事曆存取權已關閉，可以在行事曆設定裡開啟',
      'calendar_proposals_full': '等待核准的行事曆提議太多',
      'cannot_hand_over': '有些項目無法交接',
      'capability_disabled': '這個聊天工作區沒有開啟這項功能，可以到工作區設定開啟',
      'chat_node_exists': '已經有另一個聊天節點',
      'checkpoint_retained': '檢查點仍保留著',
      'checkpoint_unavailable': '檢查點目前無法使用',
      'checks_running': '這段對話已經有一輪檢查在執行',
      'checks_unavailable': '這台主機無法執行檢查',
      'claude_code_disabled': '「執行 Claude Code」已關閉',
      'claude_code_node_unready': '這個 Node 還不能執行 Claude Code',
      'claude_code_unsupported': '這個 Node 還不支援 Claude Code 對話',
      'claude_code_work_only': 'Claude Code 只能用在「工作」對話',
      'client_upgrade_required': '這個版本的 App 或網頁太舊，請更新或重新整理後繼續',
      'combination_unconfirmed':
          '這個 pot 同時能讀外部內容、碰到私人資料、對外行動，而且會自己行動。確認這個組合後才能儲存',
      'command_authority_unavailable': '無法確認指令目前的授權，沒有送給 agent',
      'command_environment_unsupported': '請先升級這個 Node，才能送出這類對話指令',
      'command_identity_conflict': '原本的指令識別碼已被使用',
      'command_not_dispatchable': '這個指令已經不在等待送出',
      'command_voided': '這個指令已經作廢',
      'conflict': '和目前的狀態衝突，請重新讀取後再試',
      'control_held': '另一個用戶端正握有停止的控制權',
      'control_lost': '請先取得停止的控制權',
      'conversation_not_found': '這段對話沒有對應的 Node',
      'creation_cancelled': '原本的建立要求已取消，不能重新執行',
      'creation_cleanup_blocked': '保留的儲存空間裡有非預期的資料，無法清除',
      'creation_stop_unavailable': 'Node 尚未確認原本的停止要求',
      'creation_stop_unsupported': '這個 Node 不支援在建立前停止',
      'creation_storage_unavailable': '無法準備對話儲存空間，請用同一個要求重試',
      'dm_refused': '你或對方的訊息規則不允許',
      'domain_duplicate': '這個網域已經在清單裡',
      'domain_limit': '網域數量已達上限',
      'environment_required': '指令沒有指定對話環境',
      'environment_transition_pending': '對話環境正在切換，完成前不能開始新的操作',
      'evaluation_not_found': '找不到這次評估',
      'event_deleted': '這個活動已經刪除',
      'file_unreadable': 'Node 沒有讀取這個檔案的權限',
      'first_message_pending': '第一則訊息還在處理，完成後才能送出其他指令',
      'first_message_stopped': '第一則訊息已停止，請查看送出結果',
      'first_send_unsupported': '請升級 Node 後再送出第一則訊息',
      'folder_confined': 'pot 和它開的工作不能加入主機的資料夾',
      'folder_deny_unenforceable_on_host': '主機執行無法套用這段對話的資料夾拒絕規則',
      'folder_exists': '已經有同名的檔案或資料夾',
      'folder_grants_unavailable': '這台主機無法授權資料夾',
      'folder_name_invalid': '資料夾名稱要有 1 到 255 個位元組，而且不能有斜線',
      'folder_not_a_directory': '這個路徑不是資料夾',
      'folder_not_found': '找不到這個資料夾',
      'folder_outside_grant_roots': '這個資料夾不在可授權的範圍內',
      'folder_outside_home': '只能選 Node 使用者的家目錄裡的資料夾',
      'folder_private': '這個資料夾是私人資料夾，不能授權',
      'folder_too_wide': '這個資料夾的範圍太大，請選擇裡面的資料夾',
      'folder_unreadable': 'Node 沒有權限打開這個資料夾',
      'folders_unsupported': '這個 Node 的版本太舊，無法列出資料夾',
      'forbidden': '沒有權限執行這個操作',
      'forgotten': '你要求過忘記這則內容',
      'gateway_offline': '連不上 Gateway',
      'git_refused': 'Git 拒絕了這個操作',
      'git_unavailable': '這個 Node 無法使用 Git',
      'grant_not_found': '找不到這項授權',
      'held_changed': 'pot 持有的項目變了，請重新檢查清單',
      'host_admission_busy': 'agent 正在更新狀態，完成後再重試主機指令',
      'host_disk_full': '主機的磁碟已滿，無法建立這個工作的資料夾',
      'host_management_approval_required': '主機管理需要 Node 針對這個指令和環境發出的核准',
      'host_stop_unconfirmed': '尚未確認主機指令已停止，請重新確認',
      'host_terminal_review_required': '主機管理需要你在 Node 上明確確認這個終端機和環境',
      'host_write_conflict': '另一段對話握有這個指令需要的寫入權限，請等它結束',
      'host_write_pending': '已核准的主機指令仍握有寫入權限，或結果尚未確定。請先處理它的對話',
      'idempotency_conflict': '這個要求的識別碼已用在不同的內容上',
      'initial_admission_exists': '第一則訊息已開始處理，請改用對話的停止按鈕',
      'initial_retry_unsupported': '請升級 Node 後再重試第一則訊息',
      'initial_settings_rejected': '模型設定被拒絕，訊息沒有排入',
      'internal_error': '伺服器發生內部錯誤',
      'invalid_admission_receipt': 'Node 沒有確認原本的第一則訊息',
      'invalid_calendar': '行事曆資料不正確',
      'invalid_cancellation_receipt': 'Node 沒有確認原本的取消要求',
      'invalid_code': '確認碼不正確',
      'invalid_creation_receipt': 'Node 沒有確認預期的對話或附件',
      'invalid_host': '這個主機名稱不被允許',
      'invalid_input': '輸入的內容不符合要求',
      'invalid_origin': '這個來源不被允許',
      'invalid_stop_receipt': 'Node 沒有確認原本的停止要求',
      'invalid_transition': '目前的狀態不能做這項變更',
      'invalid_transition_receipt': 'Node 回覆的內容和接受的切換不一致',
      'isolated_terminal_unavailable': '這個 Node 無法啟動隔離的工作終端，沒有執行任何指令',
      'limit_reached': '已達數量上限',
      'limits_unconfirmed': '兩種上限都關閉時，pot 的花費沒有自己的上限。確認後才能儲存',
      'lost_control': '控制權在其他裝置上',
      'lost_reply': '沒有收到回覆，不確定結果',
      'memory_full': '記憶已滿，請先縮短或移除一些筆記',
      'memory_mirror_quota_exceeded': '記憶內容超過鏡像容量',
      'mode_unavailable': '這個工作區模式目前無法使用',
      'model_unavailable': '請先選擇可用的模型',
      'name_not_utf8': '這個檔名不是有效的 UTF-8，無法開啟',
      'network_confined': 'pot 和它開的工作只能連到沙箱的網域清單，核准也不能放寬',
      'network_stop_unconfirmed': '網路連線尚未完全停止',
      'no_checks_configured': '這個專案沒有宣告任何檢查',
      'no_context': '送出訊息後才能查看上下文',
      'node_cleanup_pending': 'Node 的儲存或檢查點清理尚未完成',
      'node_cleanup_unavailable': 'Node 尚未確認取消',
      'node_connection_changed': 'Node 重新連線過了，請先查看已保存的操作再繼續',
      'node_conversation_deleted': 'Node 上的對話已刪除，無法確認指令是否曾被接受',
      'node_error': 'Node 或服務回覆失敗，請稍後再試',
      'node_identity_in_use': '另一個使用相同身分的 Node 已經連線',
      'node_offline': 'Node 離線中',
      'node_timeout': 'Node 回應逾時，不確定結果',
      'node_unavailable': '工作無法開始',
      'node_update_required': '請更新 Node 後再管理這些筆記',
      'not_a_member': '你已經不在這個群組裡',
      'not_a_pot': '這段 pot 對話已經結束',
      'not_delivered': '指示沒有送達',
      'not_found': '找不到要操作的項目',
      'not_pot_work': '這段對話不是這個 pot 的工作',
      'operation_authority_clock_uncertain': '無法確定 Node 的時間，不能驗證授權',
      'operation_authority_expired': '操作授權已過期',
      'operation_authority_invalid': '操作授權不相符',
      'operation_authority_missing': '缺少操作授權',
      'operation_authority_revision': '操作授權的版本不符',
      'operation_authority_revoked': '操作授權已撤銷',
      'operation_authority_superseded': '操作授權已被新的取代',
      'operation_authority_unavailable': '這個 Gateway 不發出操作授權',
      'operation_voided': '這次環境切換在 Node 建立前就取消了，請重新切換',
      'pairing_ended': '這個配對要求已被拒絕、過期或結束',
      'pairing_replaced': '較新的配對要求取代了這一個，請重新開始',
      'password_field': 'agent 不會在密碼欄位輸入，請接手瀏覽器自己輸入',
      'payload_too_large': '內容超過大小上限',
      'plan_changed': '檢視過的環境變了，請重新切換',
      'pot_archived': '這個 pot 已封存，請先恢復',
      'pot_deleted': '這個 pot 已刪除，訊息沒有送出',
      'pot_inactive': '暫停或封存的 pot 不能做這件事',
      'pot_working': 'pot 正在回覆，完成後再重設信任',
      'preview_not_found': '找不到切換預覽',
      'project_not_found': '找不到這個專案的筆記',
      'read_only': 'pot 之間的訊息只能查看',
      'reason_required': '直接讀取網頁需要說明理由',
      'recap_failed': '無法收集工作區回顧資料',
      'receipt_not_found': '找不到切換回條',
      'receiver_gone': '接手者已刪除，沒有交接任何項目',
      'redirected_to_another_site': '頁面轉到了另一個網站，沒有讀取',
      'rejected_before': '你已經拒絕過這項變更',
      'reminder_missed': '提醒晚了超過一天，已錯過',
      'resource_preflight_required': '需要先讓 Node 檢查資源',
      'retry_identity_conflict': '重試識別碼屬於另一次嘗試',
      'revision_conflict': '內容在別處改過了，請重新讀取',
      'revision_mismatch': '設定在別處改過了，請重新讀取',
      'revocation_digest_changed': '未確認的項目變了，請重新檢視',
      'revocation_unconfirmed': '撤銷尚未確認',
      'root_stopped': '這串訊息已停止，不會再送出',
      'run_not_succeeded': '這次執行沒有成功',
      'runner_unavailable': 'agent 沒有在執行，或無法啟動',
      'session_busy': '請先停止執行中的工作並清掉排隊訊息，再切換分支',
      'session_control_required': '對話已經往前走了，請用對話的控制和停止按鈕',
      'source_binding_changed': '切換來源的對應已經改變',
      'stale_checks': '檢查在讀取之後改過了',
      'stale_environment': '對話環境已經改變，請重新整理後再試',
      'stale_interaction': '這個問題已經回答過或失效了',
      'stale_reply': '回覆已經改變，請重新讀取',
      'stale_resource_preflight': '檢視過的資源或活動變了，請重新整理',
      'stale_transition_target': '切換目標已經改變',
      'standalone_work_stays': '獨立工作不能移除，也不能移進或移出專案',
      'standalone_work_unsupported': '這個 Node 的版本太舊，還不支援獨立工作',
      'stop_unsupported': '只有和 pot 的直接對話可以停止回覆',
      'submission_accepted': '這則訊息已被接受，請使用對話的控制項',
      'submission_cancelled': '這次送出已取消',
      'submission_changed': '原本的第一則訊息內容改過了',
      'submission_conflict': '這個送出識別碼已用於其他內容或工作區',
      'submission_not_accepted': '要先接受送出內容',
      'submission_not_ready': 'Node 和附件準備好後才能送出',
      'submission_target_changed': '原本的對話綁定已經改變',
      'submission_unavailable': '這次送出已取消、刪除或無法使用',
      'taken_over': '你已經接手這項工作',
      'terminal_capacity': '終端機數量已達上限',
      'terminal_execution_path_required': '新的終端機需要隔離工作或經過確認的主機管理終端機',
      'terminal_request_not_found': 'Node 沒有收到這個終端機要求',
      'terminal_request_not_unknown': '只有啟動結果不明的終端機要求可以確認',
      'terminal_stop_unconfirmed': '尚未確認終端機已停止，請先處理它的對話',
      'thinking_fixed': '這個 pot 的思考等級由你設定',
      'too_many_requests': '要求太多，請稍後再試',
      'tool_disabled': '這個工具在這裡沒有開啟',
      'transcript_missing': '這段對話的紀錄不見了',
      'transition_cancel_requested': '已要求取消這次切換',
      'transition_coordinator_unavailable': '切換環境要等撤銷和安裝都經過確認',
      'transition_deleted': '這次切換已刪除',
      'transition_ended': '這次切換已經結束',
      'transition_installed': '目標已安裝，要換回去需要新的切換',
      'transition_not_drained': '原本的工作還沒結束',
      'transition_not_reviewable': '目前不能確認這次切換',
      'transition_not_unproven': '只有未確認的撤銷項目可以確認',
      'transition_outcome_unknown': 'Node 端的結果不明，請先確認狀態再取消',
      'transition_receipt_required': '請先確認 Node 的回條，再停止資源',
      'transition_released': '這次切換已經放行',
      'transition_review_changed': '資源或活動改變了，請重新檢視',
      'transition_step_failed': 'Node 沒有完成切換步驟，請查看狀態',
      'transition_stop_unsupported': '請升級 Node 後再停止切換用的資源',
      'transition_target_mismatch': '切換目標不一致',
      'transition_target_unreviewed': '切換目標尚未檢視',
      'transition_void_unsupported': '這個 Node 不支援取消這次切換',
      'transport_closed': '連線已中斷',
      'unauthenticated': '需要重新登入或配對',
      'unauthorized': '這台配對裝置已沒有授權',
      'unclassified_operation': '這個工具沒有分類，因此拒絕執行',
      'unknown_model': '這個 Gateway 沒有提供這個模型',
      'update_draining': 'pirc 正在更新，更新完成後再送一次',
      'update_refused': '無法更新：有些 Node 沒辦法跟 Gateway 一起更新',
      'updater_busy': '更新程式正在忙',
      'updater_error': '更新程式回報錯誤',
      'updater_protocol': '更新程式的版本不相容',
      'updater_unavailable': '連不上更新程式',
      'user_in_control': '瀏覽器還在你手上，交還控制後才能繼續',
      'wake_depth': '這串訊息已達深度上限',
      'wake_fanout': '這串訊息已達同時喚醒的上限',
      'work_folder_missing': '這段對話的資料夾已經不在主機上',
      'work_folder_unavailable': '無法在主機上建立這個工作的資料夾',
      'work_place_missing': '新的獨立工作要放的資料夾不在了。請接上它的磁碟，或到設定選擇另一個資料夾',
      'work_terminal_request_conflict': '這個要求屬於另一個終端機，請查詢原本的結果',
      'work_terminal_request_required': '隔離工作終端機需要固定的要求識別碼',
      'workspace_archived': '這個專案已經收起。再次加入它的資料夾即可恢復',
      'workspace_authority_unavailable': '儲存庫記憶的授權目前無法使用',
      'workspace_removed': '請先還原原本的工作區',
      'workspace_shared': '這個工作區和其他使用者共用',
      'workspace_source_blocked': '部分來源無法擷取儲存庫記憶',
      'workspace_switch_target': '這個工作區是切換環境的目標',
      'redirect_refused': 'Gateway 回應了重新導向，沒有跟隨',
      'gateway_timeout': 'Gateway 沒有回應',
      'unknown_operation': '不認得的操作',
      'being_removed': '它正在移除，已經無法還原',
      'in_trash': '這個對話在垃圾桶裡，請先還原',
      'project_removed': '它的專案已經移除。請先把專案加回來',
      'work_folder_kept': '主機無法刪除這個對話的資料夾',
      'file_deleted': '檔案已刪除',
      'file_exists': '這個檔案已經送出過了，請先看看對話裡有沒有這則訊息',
      'file_not_ready': '訊息裡有檔案已經不在了，請重新加入再送出',
      'file_too_large': '檔案超過大小上限',
      'no_space': '這台主機的磁碟空間不足，放不下這個檔案',
      'gateway_no_space': 'Gateway 的磁碟空間不足，放不下這個檔案',
      'transfer_offset': '檔案傳到一半接不上，請再試一次',
      'transfer_damaged': '檔案傳輸後和原本的不一致，請再傳一次',
      'transfer_unknown': '這個檔案的傳輸已經結束，請再傳一次',
      'large_files_unsupported': '這台主機的 pirc 版本較舊，還不能這樣傳送或儲存檔案',
      'invalid_node_response': '主機的回應不正確，請再試一次',
      'no_thread': '找不到這個對話',
      'file_changed': '檔案在儲存途中被改過，請再儲存一次',
      'folder_too_large': '資料夾超過一次能儲存的大小',
      'archive_gone': '這個資料夾的壓縮檔已經不在，請再儲存一次',
      'picked_file_changed': '這台裝置上的檔案已經改過或不在了，請重新加入',
      'other': '$message',
    });
    return '$_temp0';
  }

  @override
  String errorPictureSize(String value) {
    return '圖片每邊最多 $value px';
  }

  @override
  String errorPromptLong(String value) {
    return '內容最多 $value 個字';
  }

  @override
  String errorEndpointKey(String value) {
    return '端點拒絕了 API 金鑰（HTTP $value），請檢查後再試';
  }

  @override
  String errorEndpointStatus(String value) {
    return '列出模型時端點回傳 HTTP $value';
  }

  @override
  String errorDevicesMax(String value) {
    return '最多配對 $value 台裝置，請先撤銷一台';
  }

  @override
  String errorSchedulesMax(String value) {
    return '最多 $value 個排程';
  }

  @override
  String errorMemoryProposals(String value) {
    return '已有 $value 筆提議在等你回答，請到「設定 › 記憶」查看';
  }

  @override
  String errorWorksMax(String value) {
    return '同時進行的工作已達 $value 個';
  }

  @override
  String errorMemoryBudget(String value) {
    return 'pot 的記憶會超過 $value 個字的上限';
  }

  @override
  String errorScheduleProposals(String value) {
    return '已有 $value 筆排程提議在等你核准';
  }

  @override
  String errorByReason(String reason, String message) {
    String _temp0 = intl.Intl.selectLogic(reason, {
      'message_size': '訊息長度要在 1 byte 到 32 KiB 之間',
      'group_members': '群組要有 2 到 16 個 pot',
      'group_host': '群組需要一個主持人',
      'group_name': '群組名稱要 1 到 60 個字',
      'name_length': '名稱要 1 到 60 個字',
      'mentions_member': '只能提及這個對話的成員',
      'note_length': '筆記要 1 到 2000 個字',
      'picture_type': '圖片必須是 PNG、JPEG 或 WebP',
      'upload_first': '請先上傳圖片',
      'work_title': '工作標題要 1 到 200 個字',
      'instruction_size': '指示長度要在 1 byte 到 32 KiB 之間',
      'outbound_url': '對外允許清單的項目要是帶主機名稱的 https:// 網址開頭',
      'outbound_https': '對外允許清單的項目要以 https:// 開頭',
      'outbound_many': '對外允許清單的項目太多',
      'models_many': '模型太多',
      'responsibilities_many': '職責太多',
      'scopes_many': '觀察範圍或工作位置太多',
      'peers': '訊息對象必須是你的其他 pot',
      'answers_only': '只回覆的 pot 不能觀察任何來源',
      'observe_source': '除了行事曆和排程，觀察範圍要指定來源',
      'work_locations_work': '只有能開工作的 pot 才有工作位置',
      'work_models_work': '只有能開工作的 pot 才有工作模型',
      'work_locations_yours': '工作位置必須是你的工作區',
      'work_model_needed': '請指定工作模型：目前沒有不需核准就能啟動的模型',
      'autonomy_interval': '自主間隔要在 1 小時到 1 年之間，或關閉',
      'max_works': '同時工作數要在 0 到 16 之間',
      'setting_range': '有一項設定超出範圍',
      'reader_model': '閱讀模型不是這個 Gateway 提供的模型',
      'thinking_level': '不認得的思考等級',
      'time_zone': '不認得的時區',
      'calendar_years': '日期要在 1900 到 2200 年之間',
      'calendar_range': '日期範圍超出支援的區間',
      'event_end': '結束要晚於開始，活動最長 366 天',
      'event_fields': '標題最多 200 個字，說明最多 20000 個字，地點最多 1000 個字',
      'repeat_end': '重複的結束不能早於開始',
      'recurrence': '重複規則不正確',
      'local_time': '日期時間不正確',
      'local_time_form': '請用 YYYY-MM-DDTHH:mm 的日期時間',
      'calendar_date': '請用正確的日期（YYYY-MM-DD）',
      'reminders': '最多五個提醒，最早可在開始前 30 天',
      'cron_fields': 'cron 需要 5 個欄位：分、時、日、月、星期',
      'cron_invalid': 'cron 寫法不正確',
      'cron_never': '這個 cron 永遠不會觸發',
      'at_future': '時間必須在未來',
      'at_past': '這個時間已經過了',
      'prompt_required': '請填寫內容',
      'workspace_required': '請選擇工作區',
      'once_or_repeat': '請指定重複時間或單次時間',
      'once_time_passed': '單次時間已過，請指定新的時間',
      'run_going': '它的執行還在進行中',
      'login_running': '這個供應商已經有一個登入在進行',
      'backend_exists': '這個供應商 ID 已經存在',
      'backend_id': '供應商 ID 不正確',
      'backend_managed': '由檔案管理的供應商只能查看',
      'backend_reserved': '這個 ID 保留給檔案管理的供應商',
      'backend_settings': '供應商設定不正確',
      'backend_url': '網址要是完整的 http:// 或 https:// 網址，不含使用者名稱、查詢或片段',
      'auth_session': '這次登入已經結束',
      'auth_sessions_many': '登入嘗試太多，請稍後再試',
      'auth_input': '登入輸入的內容不正確',
      'auth_response': '請輸入回覆',
      'prompt_gone': '這個提示已經結束',
      'model_unconfigured': '這個模型沒有設定',
      'preset_unknown': '不認得的供應商範本',
      'endpoint_no_list': '這個端點不提供模型清單（HTTP 404），請手動新增模型 ID',
      'endpoint_rate': '端點限制了要求頻率（HTTP 429），請稍後再試',
      'endpoint_unrecognized': '端點回傳的模型清單看不懂',
      'endpoint_large': '模型清單太大，無法讀取',
      'settings_unsaved': '無法儲存供應商設定',
      'preferences_unsaved': '無法儲存偏好設定',
      'setting_unsaved': '無法儲存設定',
      'pairing_not_pending': '這個配對要求已經結束',
      'management_not_pending': '這個管理要求已經結束',
      'management_active': '這台裝置已經有一個進行中的管理要求',
      'pairing_many': '等待中的配對要求太多，請幾分鐘後再試',
      'management_busy': '管理授權暫時忙碌中',
      'management_many': '這台裝置的管理要求太多',
      'push_https': '通知端點必須使用 https',
      'quiet_hours': '勿擾時段的開始和結束要不一樣',
      'chat_deleting': '這段對話正在刪除，請再按一次刪除完成清理',
      'project_deleting': '這個專案正在刪除，請再按一次刪除完成清理',
      'workspace_registered': '這個工作區 ID 或路徑已經登記過',
      'pot_handover_self': 'pot 不能交接給自己',
      'handover_nothing': '沒有可以交接的項目',
      'targets_held': '接手對象必須對應 pot 持有的項目',
      'reason_length': '理由最多 2000 個字',
      'pots_max': 'pot 數量已達上限',
      'threads_max': '對話數量已達上限',
      'reminders_max': '這個 pot 等待中的提醒已達上限',
      'approvals_max': '這個 pot 等待中的核准已達上限',
      'payload_entry': '上傳的內容超過大小上限',
      'request_large': '要求的內容超過大小上限',
      'other': '$message',
    });
    return '$_temp0';
  }

  @override
  String requestIdLabel(String id) {
    return '編號 $id';
  }

  @override
  String get antigravityRun => '執行 Antigravity';

  @override
  String get antigravityRunNote => 'pirc 會啟動你在主機上安裝並登入的 Antigravity CLI。';

  @override
  String get antigravityTerms => 'Antigravity 附加條款';

  @override
  String get antigravityRiskTitle => '開啟之前';

  @override
  String get antigravityRisk =>
      'Google 的條款允許這種用法，但仍有使用者回報 Antigravity 被停權，可能是誤判。Google 論壇支援人員無法查詢原因，也無法加速申訴。依條款，停權只影響 Antigravity，不影響你的 Google 帳號。';

  @override
  String get antigravityAccept => '我了解並接受這個風險';

  @override
  String get antigravityTurnOn => '開啟';

  @override
  String get antigravityUpdateApp => '請更新 App 才能開啟。';

  @override
  String get antigravityNotInstalled => '請在這台主機安裝 Antigravity CLI';

  @override
  String get antigravityTooOld => '請更新這台主機上的 Antigravity CLI';

  @override
  String get antigravityNotSignedIn => '這台主機尚未登入';

  @override
  String get antigravityCouldNotCheck => '無法確認登入狀態，請稍後再試。';

  @override
  String antigravitySignInOn(String node) {
    return '要登入，請在 $node 的終端機執行下列指令。如果主機跑在容器裡，請在容器內執行。';
  }

  @override
  String errorProjectsMax(String value) {
    return '這台主機的專案已達上限 $value 個。請先移除一個不用的專案';
  }

  @override
  String antigravitySignInAs(String node, String account) {
    return '要登入，請在 $node 的終端機以帳號 $account 執行下列指令。如果主機跑在容器裡，請在容器內執行。';
  }

  @override
  String get antigravitySwitchedOff => '「執行 Antigravity」已關閉';

  @override
  String get antigravityWorkOnly => 'Antigravity 只能執行工作對話';

  @override
  String antigravityConversationNotice(String node) {
    return '這個對話在 $node 上執行你自己的 Antigravity CLI，部分 pirc 工具無法使用。';
  }

  @override
  String get approvalLabelWebSearch => '搜尋網路';

  @override
  String get approvalLabelTask => '背景工作';

  @override
  String get approvalLabelPlan => '計畫';

  @override
  String get antigravityRunReason => 'Antigravity 要求執行指令';

  @override
  String antigravityChangeReason(String path) {
    return 'Antigravity 要求修改 $path';
  }

  @override
  String get antigravityChangeFileReason => 'Antigravity 要求修改檔案';

  @override
  String get antigravityReadReason => 'Antigravity 要求讀取檔案';

  @override
  String get antigravitySearchReason => 'Antigravity 要求搜尋網路';

  @override
  String get antigravityTaskReason => 'Antigravity 要求控制它啟動的指令';

  @override
  String get antigravityPlanReason => 'Antigravity 要求更新它的計畫';

  @override
  String get antigravityNewSessionTitle => '要開始新的 Antigravity 工作階段嗎？';

  @override
  String get antigravityNewSessionMessage =>
      'Antigravity 已經沒有這個對話的紀錄，無法從中斷處接續。pirc 裡的歷史紀錄會保留，但新的工作階段不會記得它。';

  @override
  String get antigravityNoNewSession => 'Antigravity 已經沒有這個對話的紀錄，也沒有開始新的工作階段。';

  @override
  String antigravitySignedOut(String command) {
    return '這台主機上的 Antigravity 尚未登入，或登入已過期。請在該主機的終端機登入：$command';
  }

  @override
  String get antigravityEndedCommand =>
      'pirc 結束了 Antigravity 留下的執行中指令：兩則訊息之間不保留任何指令。';

  @override
  String get antigravityCutOff => 'Antigravity 的回答因達到上限而被截斷。';

  @override
  String antigravityRefused(String name, String why) {
    return 'pirc 拒絕了 Antigravity 的 $name：$why。';
  }

  @override
  String get antigravityRefusedSettings => '它會修改 Antigravity 不經詢問就載入的設定';

  @override
  String get antigravityRefusedUnoffered => 'Antigravity 對話不提供這個工具';

  @override
  String get antigravityRefusedMode => '這個工作區的模式不允許';

  @override
  String antigravityUsage(String input, String cached, String output) {
    return 'Antigravity：輸入 $input 個 token（其中 $cached 個來自快取），輸出 $output 個 token。';
  }

  @override
  String get linkOpenTitle => '要開啟這個連結嗎？';

  @override
  String get linkOpen => '開啟';

  @override
  String get linkCopy => '複製網址';

  @override
  String get linkRefusedTitle => '這個連結不能在這裡開啟';

  @override
  String get linkLookalike => '這個網址含有容易混淆的字母，確定認得這個網站再開啟。';

  @override
  String get linkFailed => '沒有成功開啟瀏覽器，可以改成複製網址。';

  @override
  String get settingsData => '資料';

  @override
  String get trashTitle => '垃圾桶';

  @override
  String trashNote(int days) {
    return '刪除的東西會在這裡放 $days 天，期間完全停止。時間到就會永久移除。';
  }

  @override
  String get trashNothing => '垃圾桶是空的';

  @override
  String trashNothingNote(int days) {
    return '刪除的工作、pot 和群組，$days 天內都可以從這裡還原。';
  }

  @override
  String get trashKindWork => '工作';

  @override
  String get trashKindPot => 'pot';

  @override
  String get trashKindGroup => '群組';

  @override
  String trashGoes(String date) {
    return '$date移除';
  }

  @override
  String trashWaiting(String host) {
    return '移除中，等待主機 $host';
  }

  @override
  String get trashWaitingHost => '移除中，等待主機';

  @override
  String get trashRemoving => '移除中';

  @override
  String get trashFolderKept => '主機無法刪除它的資料夾';

  @override
  String get trashProblem => '主機還沒能移除，pirc 會再試';

  @override
  String get trashKeepFolder => '保留資料夾';

  @override
  String get trashRestore => '還原';

  @override
  String trashRestoreNamed(String name) {
    return '還原「$name」';
  }

  @override
  String trashDeleteNamed(String name) {
    return '立即刪除「$name」';
  }

  @override
  String get trashDelete => '立即刪除';

  @override
  String trashDeleteTitle(String name) {
    return '永久刪除「$name」？';
  }

  @override
  String get trashDeleteWorkBody => '對話會永久移除，無法復原。';

  @override
  String get trashDeletePotBody => '它的對話、記憶、個性和設定會永久移除，無法復原。';

  @override
  String get trashDeleteGroupBody => '它的訊息會永久移除，無法復原。';

  @override
  String get trashEmpty => '清空垃圾桶';

  @override
  String get trashEmptyTitle => '清空垃圾桶？';

  @override
  String trashEmptyBody(int count) {
    return '$count 個項目會永久移除，無法復原。';
  }

  @override
  String trashEmptyFolders(int count) {
    return '依照你的選擇，其中 $count 個工作的資料夾會一起刪除。';
  }

  @override
  String get trashEmptyAction => '清空';

  @override
  String trashMoved(String name) {
    return '「$name」已移到垃圾桶';
  }

  @override
  String trashRestored(String name) {
    return '「$name」已還原';
  }

  @override
  String trashRestoredPot(String name) {
    return '「$name」已還原，目前暫停中';
  }

  @override
  String get trashUnknown => '不確定 Gateway 有沒有收到。請查看垃圾桶；沒有重送。';

  @override
  String get trashFolderToo => '一起刪除它的資料夾';

  @override
  String get trashFolderNote => '工作永久移除時，資料夾也會刪除；不選就會留著。';

  @override
  String get deleteWorkTrashBody => '它會立刻停止。30 天內可以從垃圾桶還原。';

  @override
  String get deleteWorkTrashRunBody => '它和裡面的排程執行會立刻停止；任務本身照常。30 天內可以從垃圾桶還原。';

  @override
  String get groupDeleteTrashBody =>
      '裡面的回覆和等待中的訊息會立刻停止。30 天內可以連同訊息從垃圾桶還原；成員 pots 和它們的工作都會留著。';

  @override
  String get retireDeleteTrashNote => '刪除：立刻停止，連同個性、記憶與設定在垃圾桶放 30 天。';

  @override
  String retireDeleteTrashBody(String name) {
    return '它會立刻停止。30 天內可以從垃圾桶還原；交接出去的項目會留在新的負責者那裡。輸入「$name」確認。';
  }

  @override
  String get retireItemToTrash => '會跟著移到垃圾桶';

  @override
  String retireStopsToTrash(String name) {
    return '$name 會立刻停止並移到垃圾桶';
  }

  @override
  String retireKeptInTrash(String days) {
    return '它的對話、記憶、個性和設定，在垃圾桶保留 $days 天';
  }

  @override
  String get retireKeepsGroupMessages => '它的活動和群組裡的訊息（含名稱和外觀），保留到你的保存期限為止';

  @override
  String get activityKindDeletion => '刪除';

  @override
  String activityOnDevice(String device) {
    return '在 $device 上';
  }

  @override
  String activitySayMovedToTrash(String what, String name) {
    String _temp0 = intl.Intl.selectLogic(what, {
      'work': '把工作「$name」移到垃圾桶',
      'pot': '把 pot「$name」移到垃圾桶',
      'group': '把群組「$name」移到垃圾桶',
      'other': '把「$name」移到垃圾桶',
    });
    return '$_temp0';
  }

  @override
  String activitySayBroughtBack(String what, String name) {
    String _temp0 = intl.Intl.selectLogic(what, {
      'work': '還原了工作「$name」',
      'pot': '還原了 pot「$name」',
      'group': '還原了群組「$name」',
      'other': '還原了「$name」',
    });
    return '$_temp0';
  }

  @override
  String activitySayRemovedForGood(String what) {
    String _temp0 = intl.Intl.selectLogic(what, {
      'work': '從垃圾桶永久刪除了一個工作',
      'pot': '從垃圾桶永久刪除了一個 pot',
      'group': '從垃圾桶永久刪除了一個群組',
      'other': '從垃圾桶永久刪除了一個項目',
    });
    return '$_temp0';
  }

  @override
  String activitySayRemovedByTime(String what) {
    String _temp0 = intl.Intl.selectLogic(what, {
      'work': '移除了一個在垃圾桶到期的工作',
      'pot': '移除了一個在垃圾桶到期的 pot',
      'group': '移除了一個在垃圾桶到期的群組',
      'other': '移除了一個在垃圾桶到期的項目',
    });
    return '$_temp0';
  }

  @override
  String get filesPageTitle => '檔案';

  @override
  String get filesShowAll => '查看檔案';

  @override
  String get filesSpace => '聊天檔案的空間';

  @override
  String filesSpaceUsed(String used, String max) {
    return '已使用 $used，共 $max';
  }

  @override
  String filesSpaceTrash(String size) {
    return '其中 $size 在垃圾桶裡';
  }

  @override
  String get filesSpaceMax => '上限';

  @override
  String filesSpaceLevel(int percent) {
    return '聊天檔案的空間已使用超過 $percent%';
  }

  @override
  String get filesSpaceNothingRemoved => '不會自動移除任何檔案。空間用完後，新檔案會被拒收。';

  @override
  String get filesSpaceFull => '空間已用完，新檔案會被拒收。請刪除不再需要的檔案，或調高上限。';

  @override
  String get filesSearch => '搜尋檔名';

  @override
  String get filesPlace => '位置';

  @override
  String get filesAllChats => '所有聊天';

  @override
  String get filesOneChat => '一個聊天';

  @override
  String filesInChat(int count, String size) {
    return '$count 個檔案 · $size';
  }

  @override
  String filesWorkOn(String host) {
    return '工作 · $host';
  }

  @override
  String get filesWorkNote => '工作的檔案留在主機上，會跟著對話一起刪除。';

  @override
  String get filesKind => '類型';

  @override
  String get filesKindAll => '所有類型';

  @override
  String get filesKindImage => '圖片';

  @override
  String get filesKindVideo => '影片';

  @override
  String get filesKindAudio => '音訊';

  @override
  String get filesKindOther => '文件與其他';

  @override
  String get filesOrder => '排序';

  @override
  String get filesOrderNewest => '最新優先';

  @override
  String get filesOrderLargest => '最大優先';

  @override
  String get filesMore => '顯示更多';

  @override
  String get filesNone => '還沒有檔案';

  @override
  String get filesNoneFound => '沒有符合的檔案';

  @override
  String fileMenu(String name) {
    return '$name 的更多動作';
  }

  @override
  String get fileShowMessage => '前往訊息';

  @override
  String get fileShowWork => '開啟對話';

  @override
  String fileDeleteTitle(String name) {
    return '刪除「$name」？';
  }

  @override
  String get fileDeleteBody => '內容會移除，無法復原；訊息裡會留下檔名。pot 收到的複本會留在它的資料夾裡。';

  @override
  String fileDeletedNamed(String name) {
    return '「$name」已刪除';
  }

  @override
  String get messageNotFound => '找不到這則訊息';
}
