package org.mozufu.pirc.notifications

import android.content.Context
import org.mozufu.pirc.R

/**
 * Fixed English text the Gateway and the agent send, shown in the system language
 * instead. The values mirror `pirc_protocol` (`crates/pirc-protocol/src/lib.rs`);
 * anything else is shown as sent.
 */
object KnownText {
    /** `PLACEHOLDER_SESSION_NAME`: a new session's name until its title replaces it. */
    const val PLACEHOLDER_SESSION_NAME = "New session"

    /** `AUTO_MODE_APPROVAL_TITLE` and `READ_ONLY_APPROVAL_TITLE`. */
    const val AUTO_MODE_APPROVAL_TITLE = "Auto mode: allow a potentially dangerous action?"
    const val READ_ONLY_APPROVAL_TITLE = "Read-only mode: allow this action?"

    /** A session's name for display. */
    fun sessionName(context: Context, name: String): String =
        if (name == PLACEHOLDER_SESSION_NAME) context.getString(R.string.session_untitled) else name

    /** A question's title (or a notification's body made from it) for display. */
    fun questionTitle(context: Context, text: String): String = when (text) {
        AUTO_MODE_APPROVAL_TITLE -> context.getString(R.string.approval_auto_mode_title)
        READ_ONLY_APPROVAL_TITLE -> context.getString(R.string.approval_read_only_title)
        else -> confirmation(text)?.let { pushBody(context, it) } ?: text
    }

    /**
     * The confirmations with fixed words (`CONFIRMATIONS` in the Gateway's
     * `push/text.rs`): their key and English title, `{schedule}` standing for its name.
     */
    private val CONFIRMATIONS = listOf(
        "confirmMemoryAdd" to "Add USER memory?",
        "confirmMemoryReplace" to "Replace USER memory?",
        "confirmMemoryRemove" to "Remove USER memory?",
        "confirmMemoryChange" to "Change USER memory?",
        "confirmEventCreate" to "Create this event?",
        "confirmEventUpdate" to "Save these event changes?",
        "confirmEventDelete" to "Delete this event?",
        "confirmEventReview" to "Review this calendar change?",
        "confirmScheduleCreate" to "Schedule this task?",
        "confirmScheduleChange" to "Change the schedule “{schedule}”?",
        "confirmScheduleDelete" to "Delete the schedule “{schedule}”?",
        "confirmGoalReplace" to "Replace goal",
        "confirmGoalClear" to "Clear goal",
        "confirmTodosClear" to "Clear todos",
        "confirmBrowserTakeOver" to "接手瀏覽器 / Take over the browser",
        "confirmClaudeCodeSession" to "Start a new Claude Code session?",
        "confirmAntigravitySession" to "Start a new Antigravity session?",
    )

    private fun confirmation(title: String): PushText? = CONFIRMATIONS.firstNotNullOfOrNull { (key, english) ->
        val before = english.substringBefore("{schedule}")
        val after = english.substringAfter("{schedule}", "")
        when {
            before == english -> PushText(key, emptyMap()).takeIf { title == english }
            title.length > before.length + after.length && title.startsWith(before) && title.endsWith(after) ->
                PushText(key, mapOf("schedule" to title.substring(before.length, title.length - after.length)))
            else -> null
        }
    }

    /** Who answered, for display: the Gateway's name for a device it does not know in our words. */
    fun deviceName(context: Context, name: String): String =
        if (name == "Another device") context.getString(R.string.notification_another_device) else name

    /**
     * An approval question's message for display. The agent writes
     * `<label> (<tool>, in <place>):\n\n<text>\n\nReason: <reason>`
     * (`crates/pirc-agent/src/auto_mode/mod.rs`, `approve`); the frame is shown in the
     * system language, the command and the reason (the classifier's) as sent. Anything
     * else, or a message under another title, is shown as sent.
     */
    fun questionMessage(context: Context, title: String, message: String): String {
        // A proposal's card is worded by the app's conversation; the quick reply
        // window, which cannot answer it, says where to read it instead of English.
        val proposal = confirmation(title)?.key?.let { key -> PROPOSAL_KEYS.any(key::startsWith) } == true
        if (proposal && !context.resources.getBoolean(R.bool.proposal_body_as_sent)) {
            return context.getString(R.string.overlay_proposal_details)
        }
        if (title != AUTO_MODE_APPROVAL_TITLE && title != READ_ONLY_APPROVAL_TITLE) return message
        val cut = message.lastIndexOf(REASON_MARK).takeIf { it >= 0 } ?: return message
        val head = message.substring(0, cut)
        val reason = message.substring(cut + REASON_MARK.length)
        val textAt = head.indexOf("):\n\n").takeIf { it >= 0 } ?: return message
        val header = head.substring(0, textAt)
        val text = head.substring(textAt + 4)
        val (label, id) = APPROVAL_LABELS.entries.firstOrNull { header.startsWith("${it.key} (") } ?: return message
        val where = header.substring(label.length + 2)
        val inAt = where.indexOf(", in ").takeIf { it >= 0 } ?: return message
        return context.getString(
            R.string.approval_message,
            context.getString(id),
            where.substring(0, inAt),
            where.substring(inAt + 5),
            text,
            reason,
        )
    }

    private val PROPOSAL_KEYS = listOf("confirmMemory", "confirmEvent", "confirmSchedule")
    private const val REASON_MARK = "\n\nReason: "
    private val APPROVAL_LABELS = mapOf(
        "File change" to R.string.approval_label_file_change,
        "Input" to R.string.approval_label_input,
        "Script" to R.string.approval_label_script,
        "Command" to R.string.approval_label_command,
    )

    /**
     * A push's fixed title or body for display: the English of
     * `crates/pirc-gateway/src/push/text.rs`, or a question's title.
     */
    fun pushFixed(context: Context, text: String): String =
        FIXED[text]?.let { context.getString(it) } ?: questionTitle(context, text)

    private val FIXED = mapOf(
        "It needs your answer to go on." to R.string.push_question_body,
        "A budget limit is used up. Open the thread to review its limits." to R.string.push_pot_budget_blocked_body,
        "A budget limit is nearly used up. Open the thread to review its limits." to
            R.string.push_pot_budget_nearly_body,
        "Open it to approve or deny." to R.string.push_pot_budget_request_body,
        "Open it to review the model and the work it asks for." to R.string.push_pot_approval_body,
        "Open the thread to see it." to R.string.push_pot_opened_work_body,
        "Review the exact action it wants to take." to R.string.push_pot_effect_approval_body,
        "Open the thread to review it." to R.string.push_pot_handover_body,
        "Open the thread to read it." to R.string.push_pot_replied_body,
        "A pot noticed something" to R.string.push_pot_noticed_unknown_title,
        "Open it to read what it noticed." to R.string.push_pot_noticed_body,
        "Allow it to run it now, or dismiss it." to R.string.push_schedule_missed_body,
        "The scheduled run needs your answer to go on." to R.string.push_schedule_waiting_body,
        "Scheduled run: open it to read the result." to R.string.push_schedule_result_body,
        "Nothing is removed by itself. Delete files you no longer need, or allow more space." to
            R.string.push_files_nearly_body,
        "An update was undone" to R.string.push_update_undone_title,
        "pirc runs the version it had before. Open About and updates for details." to
            R.string.push_update_undone_body,
        "pirc notifications work" to R.string.push_test_title,
        "Scheduled runs and anything waiting for you will show up here." to R.string.push_test_body,
    )

    /** A push's title from its [PushText], or null to show the one sent. */
    fun pushTitle(context: Context, text: PushText): String? {
        val a = text.args
        fun named(id: Int, name: String) = a[name]?.let { context.getString(id, it) }
        return when (text.key) {
            "potApproval" -> named(R.string.push_pot_approval_title, "pot")
            "potBudgetBlocked" -> named(R.string.push_pot_budget_blocked_title, "pot")
            "potBudgetNearly" -> named(R.string.push_pot_budget_nearly_title, "pot")
            "potBudgetRequest" -> named(R.string.push_pot_budget_request_title, "pot")
            "potEffectApproval" -> named(R.string.push_pot_effect_approval_title, "pot")
            "potHandover" -> named(R.string.push_pot_handover_title, "pot")
            "potReplied" -> named(R.string.push_pot_replied_title, "pot")
            "potOpenedWork" -> named(R.string.push_pot_opened_work_title, "pot")
            "potNoticed" -> named(R.string.push_pot_noticed_title, "pot")
            "filesNearly" -> named(R.string.push_files_nearly_title, "percent")
            "scheduleFinished" -> named(R.string.push_schedule_finished_title, "schedule")
            "scheduleFailed" -> named(R.string.push_schedule_failed_title, "schedule")
            "scheduleMissed" -> named(R.string.push_schedule_missed_title, "schedule")
            // A session that waits reads like a schedule, and may have no name yet.
            "scheduleWaiting" -> a["schedule"]?.let {
                context.getString(R.string.push_schedule_waiting_title, sessionName(context, it))
            }
            "calendarNow", "calendarStarts" -> named(R.string.push_calendar_title, "event")
            PushNote.SUMMARY_KEY -> a["count"]?.toIntOrNull()?.let {
                context.resources.getQuantityString(R.plurals.push_summary_title, it, it)
            }
            else -> null
        }
    }

    /** The confirmations' bodies by key. */
    private val CONFIRMATION_BODIES = mapOf(
        "confirmMemoryAdd" to R.string.push_confirm_memory_add_body,
        "confirmMemoryReplace" to R.string.push_confirm_memory_replace_body,
        "confirmMemoryRemove" to R.string.push_confirm_memory_remove_body,
        "confirmMemoryChange" to R.string.push_confirm_memory_change_body,
        "confirmEventCreate" to R.string.push_confirm_event_create_body,
        "confirmEventUpdate" to R.string.push_confirm_event_update_body,
        "confirmEventDelete" to R.string.push_confirm_event_delete_body,
        "confirmEventReview" to R.string.push_confirm_event_review_body,
        "confirmScheduleCreate" to R.string.push_confirm_schedule_create_body,
        "confirmScheduleChange" to R.string.push_confirm_schedule_change_body,
        "confirmScheduleDelete" to R.string.push_confirm_schedule_delete_body,
        "confirmGoalReplace" to R.string.push_confirm_goal_replace_body,
        "confirmGoalClear" to R.string.push_confirm_goal_clear_body,
        "confirmTodosClear" to R.string.push_confirm_todos_clear_body,
        "confirmBrowserTakeOver" to R.string.push_confirm_browser_take_over_body,
        "confirmClaudeCodeSession" to R.string.push_confirm_claude_code_session_body,
        "confirmAntigravitySession" to R.string.push_confirm_antigravity_session_body,
    )

    /** The digest's body: each listed title, and a mark where the English goes on. */
    private fun summaryBody(context: Context, text: PushText): String? {
        val items = text.items.map { item ->
            pushTitle(context, item) ?: item.args["title"]?.let { pushFixed(context, it) } ?: return null
        }
        if (items.isEmpty()) return null
        return items.joinToString(" · ") + if (text.args["more"] == "1") " …" else ""
    }

    /** A push's body from its [PushText], or null to show the one sent (through [pushFixed]). */
    fun pushBody(context: Context, text: PushText): String? {
        val a = text.args
        CONFIRMATION_BODIES[text.key]?.let { id ->
            if (!context.getString(id).contains("%1\$s")) return context.getString(id)
            return a["schedule"]?.let { context.getString(id, it) }
        }
        return when (text.key) {
            PushNote.SUMMARY_KEY -> summaryBody(context, text)
            "calendarNow", "calendarStarts" -> {
                val whenText = a["when"] ?: return null
                val zone = a["timezone"] ?: return null
                val id = if (text.key == "calendarNow") R.string.push_calendar_now_body else R.string.push_calendar_starts_body
                context.getString(id, whenText, zone)
            }
            else -> null
        }
    }
}
