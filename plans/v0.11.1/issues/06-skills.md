# 06 Installing and using skills

Status: ready-for-agent

Blocked by: 01

Decision: P103 (replaces "install skills on the node" in `docs/guides`).

## 1. Skills are copied to the host by hand

**Now.** `SKILL.md` folders are read from fixed places on the node; there is no list,
switch or check.

**Want.** The user asks for a skill, or names an address. The agent finds it and
proposes it; it cannot install it itself. A review model without tools reads every file;
fixed rules look for downloads, hidden text and scripts. The card shows source, files,
findings and risks, and says that the review is no guarantee. Only after the user agrees
does pirc store it with its fingerprint. A changed version is reviewed and asked again.

**Done when.** Tests for a harmless one, one with a hidden order, one that changes after
the review, and one over the size limit.

## 2. One place for all

**Want.** Settings → Skills: list, source, version, where it is on, remove. A new one is
off everywhere and is turned on for each Work or pot. Claude Code and Antigravity
conversations do not use them; the page says so.

**Done when.** Tests that an inactive skill is not in the prompt; goldens.
