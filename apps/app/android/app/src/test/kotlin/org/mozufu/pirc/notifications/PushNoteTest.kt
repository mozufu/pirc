package org.mozufu.pirc.notifications

import java.io.File
import java.io.IOException
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.mozufu.pirc.background.BackgroundResult
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class PushNoteTest {
    private fun parse(json: String) = PushNote.parse(json.toByteArray())

    @Test fun questionTagsMatchTheGateways() {
        // crates/pirc-gateway/src/push/interactions.rs: interaction_tag (hex UTF-8).
        assertEquals("interaction:7331:3:7131", PushNote.questionTag("s1", "3", "q1"))
        assertEquals(Triple("s1", "3", "q1"), PushNote.parseQuestionTag("interaction:7331:3:7131"))
        assertEquals(Triple("ä", "0", "x"), PushNote.parseQuestionTag(PushNote.questionTag("ä", "0", "x")))
        assertNull(PushNote.parseQuestionTag("interaction:zz:3:7131"))
        assertNull(PushNote.parseQuestionTag("session:s1"))
    }

    @Test fun readsTheCommonFields() {
        val note = parse(
            """{"title":"T","body":"B","tag":"thread:t1","target":{"potId":"p","threadId":"t1"},"at":9,
               "category":"done","lockScreen":"hidden","silent":true}""",
        )!!
        assertEquals("T", note.title)
        assertEquals("B", note.body)
        assertEquals("thread:t1", note.tag)
        assertEquals("done", note.category)
        assertEquals("hidden", note.lockScreen)
        assertTrue(note.silent)
        assertEquals(9L, note.at)
        assertEquals(PushKind.PotThread("p", "t1"), note.kind)
    }

    @Test fun readsTheSessionNameOfAQuestion() {
        val note = parse(
            """{"title":"New session is waiting for you","body":"B","tag":"interaction:7331:3:7131",
               "target":{"sessionId":"s1"},"at":1,"kind":"interaction_created","sessionId":"s1",
               "interactionId":"q1","interactionEpoch":"3","sessionName":"New session"}""",
        )!!
        assertEquals("New session", note.sessionName)
        assertNull(parse("""{"title":"T","body":"B","tag":"test","target":{"schedules":true},"at":1}""")!!.sessionName)
    }

    @Test fun readsThePushText() {
        val note = parse(
            """{"title":"Butler replied","body":"B","tag":"thread:t1","target":{"potId":"p","threadId":"t1"},"at":1,
               "text":{"key":"potReplied","args":{"pot":"Butler","odd":7}}}""",
        )!!
        assertEquals(PushText("potReplied", mapOf("pot" to "Butler")), note.text)
        val summary = parse(
            """{"title":"2 new updates","body":"a · b","tag":"summary","target":{"activity":true,"summary":{"count":2,"categories":{}}},"at":1}""",
        )!!
        assertEquals(PushText(PushNote.SUMMARY_KEY, mapOf("count" to "2")), summary.text)
        val listed = parse(
            """{"title":"2 new updates","body":"a · b","tag":"summary","target":{"activity":true,"summary":{"count":2,"categories":{}}},"at":1,
               "text":{"key":"summary","args":{"count":"2","more":"1"},"items":[{"key":"potReplied","args":{"pot":"a"}},7]}}""",
        )!!
        assertEquals(
            PushText(PushNote.SUMMARY_KEY, mapOf("count" to "2", "more" to "1"), listOf(PushText("potReplied", mapOf("pot" to "a")))),
            listed.text,
        )
        assertNull(parse("""{"title":"T","body":"B","tag":"test","target":{"schedules":true},"at":1}""")!!.text)
    }

    @Test fun defaultsWhenFieldsAreMissingOrUnknown() {
        val note = parse("""{"title":"T","body":"B","tag":"test","target":{"schedules":true},"at":1,"lockScreen":"odd","category":"odd"}""")!!
        assertEquals("title", note.lockScreen)
        assertNull(note.category)
        assertFalse(note.silent)
        assertEquals(PushKind.Test, note.kind)
    }

    @Test fun aQuestionWhoseTagDisagreesIsNotTrusted() {
        assertNull(
            parse(
                """{"title":"T","body":"B","tag":"interaction:7332:3:7131","target":{"sessionId":"s1"},"at":1,
                   "kind":"interaction_created","sessionId":"s1","interactionId":"q1","interactionEpoch":"3"}""",
            ),
        )
        assertNull(parse("not json"))
        assertNull(
            parse("""{"tag":"x","kind":"interaction_created","sessionId":"s1","interactionId":"q1"}"""),
        )
    }

    /**
     * What a tap opens, from the table the Web service worker and the app share
     * (fixtures/push-targets/targets.json). The compact reads are unreachable: the
     * target comes from the push alone.
     */
    @Test fun opensTheTargetsOfTheSharedTable() {
        val folder = generateSequence(File(System.getProperty("user.dir")!!).absoluteFile) { it.parentFile }
            .first { File(it, "fixtures/push-targets").isDirectory }
        val cases = JSONObject(File(folder, "fixtures/push-targets/targets.json").readText()).getJSONArray("cases")
        assertTrue(cases.length() > 0)
        val unreachable = object : CompactReads {
            override fun interaction(sessionId: String, interactionId: String) =
                BackgroundResult.Unreachable(IOException("offline"))

            override fun scheduleRun(scheduleId: String, runId: String) =
                BackgroundResult.Unreachable(IOException("offline"))
        }
        val receipt = PushReceipt(unreachable, shown = { emptySet() })
        for (i in 0 until cases.length()) {
            val entry = cases.getJSONObject(i)
            val name = entry.getString("name")
            val note = parse(entry.getJSONObject("push").toString())!!
            val show = receipt.plan(note).single() as ReceiptStep.Show
            val open = entry.getJSONObject("open")
            val expected = open.keys().asSequence().associateWith { open.getString(it) }
            assertEquals(name, expected, show.spec.open.fields)
        }
    }

    @Test fun eachTargetHasItsKind() {
        fun kind(target: String, tag: String = "t", extra: String = "") =
            parse("""{"title":"T","body":"B","tag":"$tag","target":$target,"at":1$extra}""")!!.kind
        assertEquals(PushKind.Run("s", "r"), kind("""{"schedules":true,"scheduleId":"s","runId":"r"}"""))
        assertEquals(PushKind.Schedules, kind("""{"schedules":true,"scheduleId":"s"}"""))
        assertEquals(PushKind.Session("s1"), kind("""{"sessionId":"s1"}"""))
        assertEquals(PushKind.Calendar("e", "o"), kind("""{"calendar":true,"eventId":"e","occurrenceStart":"o"}"""))
        assertEquals(PushKind.Approval("a"), kind("""{"approvalId":"a"}"""))
        assertEquals(PushKind.BudgetRequest("b"), kind("""{"budgetRequestId":"b"}"""))
        assertEquals(PushKind.EffectApproval("e"), kind("""{"effectApprovalId":"e","potId":"p"}"""))
        assertEquals(PushKind.ActivityNotification("n"), kind("""{"activityNotificationId":"n"}"""))
        assertEquals(PushKind.Files, kind("""{"files":true}"""))
        assertEquals(PushKind.Summary, kind("""{"activity":true}""", tag = "summary"))
        assertEquals(PushKind.Other, kind("""{}"""))
        assertEquals(
            PushKind.Refresh("s1"),
            kind("""{"sessionId":"s1"}""", extra = ""","kind":"interaction_refresh","sessionId":"s1""""),
        )
    }
}
