# 07 Settings: leaving, names and refresh rate

Status: ready-for-agent

Blocked by: none

## 1. Unsaved changes are lost silently

**Now.** In pot settings, pot limits, project checks, device name, profile and group
forms.

**Want.** Leaving with a change asks "Save", "Discard" or "Keep editing". Save is off
without a change. One shared guard, also for the system's Back, a tab change and closing
the browser tab.

**Done when.** A widget test for each form and way out.

## 2. "OpenAI Codex" for a ChatGPT subscription

**Now.** The name comes from `_providerNames` in `chat/pot_form.dart` and shows in model
pickers, decisions and the context panel; the provider list shows the raw
`openai-codex-responses`.

**Want.** "OpenAI (ChatGPT subscription)" (OpenAI（ChatGPT 訂閱額度）) in all of them, from
one place. The ID `oauth:openai-codex` stays.

**Done when.** A test finds no "codex" in any visible text of these pages.

## 3. No choice of refresh rate

**Want.** Android only, in Settings → General: "System" (default), "60 Hz", "Highest".
It is a request to Android, and the page says so.

**Done when.** A Kotlin test of the chosen mode and a widget test.

**Owner checks.** Battery and smoothness on the phone.
