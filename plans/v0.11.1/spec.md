# 0.11.1

[Open work](../README.md) · [Roadmap](../roadmap.md) · before: [M13](../m13/spec.md)

Goal: the larger features after 0.11.0 (P103). The plan is complete now, so that a ticket
can be taken into 0.11.0, in this order, when M12 and M13 are done early. 0.11.1 keeps the
API version of 0.11.0 (P71): every route and field is additive.

**Done when** every ticket is `resolved` or moved by the owner, and `v0.11.1` ships with
both Android variants.

## Order

- [01 One table of permissions for each pot](issues/01-permission-table.md)
- [02 Pots create pots and groups](issues/02-pots-make-pots.md)
- [03 Projects with several folders, and moving a standalone Work](issues/03-projects-with-several-folders.md)
- [04 Private Work](issues/04-private-work.md)
- [05 A manual pots can use, with links to the screens](issues/05-manual.md)
- [06 Installing and using skills](issues/06-skills.md)
- [07 Backups of working folders](issues/07-workspace-backups.md)
- [08 Interactive charts and small programs in Work](issues/08-charts.md)
- [09 Learning mode](issues/09-learning-mode.md)
- [10 Looking into a pot that may have been misled](issues/10-contamination-report.md)
- [11 A widget for Android's home screen](issues/11-home-screen-widget.md)
- [12 Status texts, editing messages, tidying up](issues/12-small-additions.md)
- [13 A guided installation](issues/13-installer.md)
- [14 Embedded Tailscale](issues/14-embedded-tailscale.md)

Problems of M12 marked **Optional** that were left open there are done here, after the
tickets above.

The evidence labels are defined in [the spec of M12](../m12/spec.md#evidence-labels).

## How to work

[AGENTS.md](../../AGENTS.md) and [issue-tracker.md](../../docs/agents/issue-tracker.md)
apply. In addition:

- Take tickets in the order of their numbers when nothing blocks them. One branch for each
  ticket, one commit for each numbered problem in it with its test.
- Reproduce first. When a problem does not appear any more, or never did, write under
  `## Comments` what was tried and leave the code alone.
- Look at the surroundings of a change with [P72](../README.md) in mind: opened menus,
  dialogs and pickers match pirc in both themes and both languages, on phones and wide.
- Names of files and functions are from `327fdb9fb`. Search again when they moved.
- "Owner checks" are done by the owner on a real device, account or second host. They do
  not hold a ticket back; list them in the report.
- Something that could be a security weakness is reported to the owner and written nowhere
  in the repository.

- Before a ticket starts, compare it with what M13 really built and correct its text.
- The tickets on permissions, skills, pots that make pots, the manual's switch cards and
  Tailscale move security boundaries. Each has its own review before the release.

Numbers filled in while writing, used unless the owner says otherwise: three new pots a day
made by one pot; 2,000 points in a chart; refreshing the widget at most every 30 minutes.
