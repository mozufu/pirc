# 28 What is new, inside the app

Status: ready-for-agent

Blocked by: none

Decision: P102, and P52 in its new form.

## 1. Notes exist only on GitHub

**Now.** The index has a short English sentence for each version.

**Want.** Settings → About and updates: installed and newest version of app, Gateway and
hosts, "What is new" for each version in English and Traditional Chinese, and "Update".
The notes come with the release's own files through the Gateway (P22), as plain Markdown
without pictures and outside links that open by themselves. After an update the app
offers them once.

**Done when.** A release check demands both languages; tests for a missing one and an
old release without notes. `docs/development/releasing.md` says how to write them.

## 2. A pre-release user never hears of the next one

**Now.** "Also offer pre-releases" is off by default (P52).

**Want.** A Gateway that runs a pre-release offers newer pre-releases unless the user
has turned it off. On a final version the default stays off.

**Done when.** Tests for both and for a user's own choice.
