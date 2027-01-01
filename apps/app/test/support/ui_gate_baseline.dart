/// Existing direct framework dropdown, menu, picker and overlay calls:
/// historical exceptions, listed per file and kind. Counts may only decrease,
/// never increase, and there is no package-wide exemption. Migrate a call to a
/// shared pirc_ui wrapper instead; ratchet lowered counts later.
const Map<String, Map<String, int>> uiGateBaseline = {};
