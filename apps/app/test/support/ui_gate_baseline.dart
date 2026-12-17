import 'ui_gate_scan.dart';

/// Existing direct framework dropdown, menu, picker and overlay calls in the
/// app and pirc_ui. These are historical exceptions, listed file by file and
/// kind by kind. Counts may only decrease; never add a new file or raise a
/// count here. Migrate the call to a shared pirc_ui wrapper instead.
///
/// When a migration lowers a count, this map can be ratcheted down in a
/// follow-up; leaving the lower actual count is accepted by the test.
const Map<String, Map<UiGateKind, int>> uiGateBaseline = {
  'apps/app/lib/src/activity/activity_screen.dart': {UiGateKind.overlay: 2},
  'apps/app/lib/src/calendar/calendar_detail.dart': {UiGateKind.overlay: 4},
  'apps/app/lib/src/calendar/calendar_forms.dart': {
    UiGateKind.dropdown: 2,
    UiGateKind.overlay: 2,
  },
  'apps/app/lib/src/calendar/calendar_screen.dart': {
    UiGateKind.menu: 1,
    UiGateKind.overlay: 2,
  },
  'apps/app/lib/src/chat/chat_list_screen.dart': {UiGateKind.overlay: 1},
  'apps/app/lib/src/chat/decision_sheet.dart': {UiGateKind.overlay: 1},
  'apps/app/lib/src/chat/group_info_screen.dart': {UiGateKind.overlay: 3},
  'apps/app/lib/src/chat/pot_form.dart': {UiGateKind.overlay: 1},
  'apps/app/lib/src/chat/pot_pause.dart': {UiGateKind.overlay: 2},
  'apps/app/lib/src/chat/pot_profile_screen.dart': {UiGateKind.overlay: 3},
  'apps/app/lib/src/chat/pot_settings_screen.dart': {UiGateKind.overlay: 2},
  'apps/app/lib/src/chat/retire_screen.dart': {UiGateKind.overlay: 2},
  'apps/app/lib/src/chat/thread_cards.dart': {UiGateKind.overlay: 1},
  'apps/app/lib/src/me/me_screen.dart': {UiGateKind.overlay: 1},
  'apps/app/lib/src/notifications/notification_check.dart': {
    UiGateKind.overlay: 1,
  },
  'apps/app/lib/src/settings/basic_pages.dart': {UiGateKind.overlay: 2},
  'apps/app/lib/src/settings/device_page.dart': {UiGateKind.overlay: 1},
  'apps/app/lib/src/settings/devices_page.dart': {UiGateKind.overlay: 5},
  'apps/app/lib/src/settings/more_pages.dart': {UiGateKind.overlay: 1},
  'apps/app/lib/src/settings/notifications_page.dart': {
    UiGateKind.dropdown: 3,
    UiGateKind.picker: 1,
    UiGateKind.overlay: 2,
  },
  'apps/app/lib/src/settings/pots_page.dart': {UiGateKind.overlay: 3},
  'apps/app/lib/src/settings/providers_page.dart': {
    UiGateKind.dropdown: 2,
    UiGateKind.menu: 1,
    UiGateKind.overlay: 4,
  },
  'apps/app/lib/src/updates/about_page.dart': {UiGateKind.overlay: 3},
  'apps/app/lib/src/updates/app_update_tile.dart': {UiGateKind.overlay: 1},
  'apps/app/lib/src/updates/update_sheet.dart': {
    UiGateKind.dropdown: 2,
    UiGateKind.overlay: 4,
  },
  'apps/app/lib/src/updates/updates.dart': {UiGateKind.overlay: 1},
  'apps/app/lib/src/work/composer/attachment_input.dart': {
    UiGateKind.menu: 2,
    UiGateKind.overlay: 3,
  },
  'apps/app/lib/src/work/composer/composer.dart': {UiGateKind.overlay: 1},
  'apps/app/lib/src/work/composer/model_sheet.dart': {UiGateKind.overlay: 1},
  'apps/app/lib/src/work/environment/environment_ui.dart': {
    UiGateKind.dropdown: 1,
    UiGateKind.overlay: 4,
  },
  'apps/app/lib/src/work/new_conversation/new_conversation_screen.dart': {
    UiGateKind.overlay: 1,
  },
  'apps/app/lib/src/work/panels/browser_panel.dart': {UiGateKind.overlay: 1},
  'apps/app/lib/src/work/panels/recording_player.dart': {UiGateKind.menu: 1},
  'apps/app/lib/src/work/panels/tasks_panel.dart': {UiGateKind.overlay: 1},
  'apps/app/lib/src/work/panels/terminal_panel.dart': {UiGateKind.overlay: 2},
  'apps/app/lib/src/work/pot_bar.dart': {UiGateKind.overlay: 1},
  'apps/app/lib/src/work/project_screen.dart': {
    UiGateKind.dropdown: 1,
    UiGateKind.menu: 1,
    UiGateKind.overlay: 6,
  },
  'apps/app/lib/src/work/questions.dart': {
    UiGateKind.menu: 1,
    UiGateKind.overlay: 1,
  },
  'apps/app/lib/src/work/result_reader.dart': {
    UiGateKind.menu: 1,
    UiGateKind.overlay: 2,
  },
  'apps/app/lib/src/work/timeline.dart': {UiGateKind.overlay: 1},
  'apps/app/lib/src/work/work_list_screen.dart': {UiGateKind.overlay: 4},
  'packages/pirc_ui/lib/src/components/panel_tabs.dart': {UiGateKind.menu: 1},
};

/// Shared pirc_ui wrappers that may call framework entry points directly.
///
/// Every entry must name an exact implementation file under
/// `packages/pirc_ui/lib/src/`, the framework calls it owns, a component
/// legend heading in `docs/design/components.md`, a section in the UI
/// gallery, and a test in `packages/pirc_ui/test/`. Package-wide exemptions
/// are not supported; see P0-2g and UI gate item 5.
const List<UiGateSharedWrapper> uiGateSharedWrappers = <UiGateSharedWrapper>[];
