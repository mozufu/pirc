# 05 A manual pots can use, with links to the screens

Status: ready-for-agent

Blocked by: 01

Decision: P103.

## 1. Pots know nothing about pirc

**Now.** `docs/guides` is not shipped with the agents, and the app opens no links of its
own.

**Want.** A manual in English and Traditional Chinese, for people (Settings → Manual)
and for agents (a search tool), covering every page, setting and permission, shipped
with the version and checked against the app's list of screens. The agent learns which
app the user has open (phone, Web, Mac), so that it can describe the way there.

**Done when.** A test fails when a screen or setting has no entry. Twenty questions with
their right entry.

## 2. Leading the user there

**Want.** A tool shows a card "Open <page>" for a fixed list of screens. For a
permission the card holds pirc's own switch, which only the user can move; the pot gets
the result. Text of a pot can never look like this card.

**Done when.** Tests: unknown screens are refused; a pot cannot move the switch;
goldens.
