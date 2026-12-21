/// Existing direct framework dropdown, menu, picker and overlay calls:
/// historical exceptions, listed per file and kind. Counts may only decrease,
/// never increase, and there is no package-wide exemption. Migrate a call to a
/// shared pirc_ui wrapper instead; ratchet lowered counts later.
const Map<String, Map<String, int>> uiGateBaseline = {
  'apps/app/lib/src/calendar/calendar_detail.dart': {'overlay': 2},
  'apps/app/lib/src/calendar/calendar_screen.dart': {'overlay': 2},
  'apps/app/lib/src/chat/pot_profile_screen.dart': {'overlay': 1},
  'apps/app/lib/src/settings/devices_page.dart': {'overlay': 2},
  'apps/app/lib/src/settings/providers_page.dart': {'overlay': 3},
  'apps/app/lib/src/updates/about_page.dart': {'overlay': 1},
  'apps/app/lib/src/updates/updates.dart': {'overlay': 1},
  'apps/app/lib/src/work/environment/environment_ui.dart': {'overlay': 2},
  'apps/app/lib/src/work/project_screen.dart': {'overlay': 1},
  'apps/app/lib/src/work/timeline.dart': {'overlay': 1},
  'apps/app/lib/src/work/work_list_screen.dart': {'overlay': 1},
};
