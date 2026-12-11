#!/usr/bin/env python3
"""Presentation-only patch of pinned Musify; iOS packaging handled separately."""
from pathlib import Path
import sys
import plistlib

root = Path(sys.argv[1])
def change(path, edits):
    p = root / path
    text = p.read_text()
    for old, new in edits:
        if text.count(old) != 1:
            raise RuntimeError(f"{path}: expected one occurrence of {old!r}")
        text = text.replace(old, new)
    p.write_text(text)

change("lib/screens/home_page.dart", [
    ("appBar: AppBar(title: const Text('Musify.')),",
     "appBar: AppBar(title: const Text('YouTube MusicX')),"),
])
change("lib/services/settings_manager.dart", [
    ("get('themeIndex', defaultValue: 0) as int;", "get('themeIndex', defaultValue: 1) as int;"),
    ("get('accentColor', defaultValue: 0xff91cef4)", "get('accentColor', defaultValue: 0xff007AFF)"),
    ("get('useSystemColor', defaultValue: true),\n);", "get('useSystemColor', defaultValue: false),\n);"),
])
change("lib/theme/app_themes.dart", [
    ("? colorScheme.surface\n      : (isPureBlack", "? const Color(0xFFFFFFFF)\n      : (isPureBlack"),
    ("? colorScheme.surfaceContainerLow\n      : (isPureBlack ? _pureBlackElevated", "? const Color(0xFFF2F2F7)\n      : (isPureBlack ? _pureBlackElevated"),
    ("centerTitle: true,", "centerTitle: false,"),
    ("fontFamily: 'paytoneOne',\n        fontWeight: FontWeight.w500,\n        color: effectiveColorScheme.primary,", "fontWeight: FontWeight.w700,\n        color: effectiveColorScheme.onSurface,"),
    ("height: 70,\n      indicatorColor: effectiveColorScheme.primaryContainer,", "height: 58,\n      indicatorColor: effectiveColorScheme.primary.withValues(alpha: 0.10),"),
])
# Keep the original router, navigation branches and player. Only its presentation changes.
change("lib/screens/bottom_navigation_page.dart", [
    ("? NavigationBar(\n                        selectedIndex:", """? Padding(
                      padding: const EdgeInsets.fromLTRB(18, 4, 18, 6),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(34),
                          border: Border.all(color: Theme.of(context).dividerColor.withValues(alpha: 0.35)),
                          boxShadow: const [
                            BoxShadow(color: Color(0x14000000), blurRadius: 12, offset: Offset(0, 3)),
                          ],
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(34),
                          child: NavigationBar(
                        selectedIndex:"""),
    ("""labelBehavior: languageSetting == const Locale('en', '')
                            ? NavigationDestinationLabelBehavior
                                  .onlyShowSelected
                            : NavigationDestinationLabelBehavior.alwaysHide,""",
     "labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,"),
    ("""                            .toList(),
                      )
                    : null,""", """                            .toList(),
                          ),
                        ),
                      ),
                    )
                    : null,"""),
])
# Prevent this independent build from prompting to install an upstream Android update.
change("lib/main.dart", [
    ("if (!isFdroidBuild) {\n      if (shouldWeCheckUpdates.value", "if (!isIosPlatform && !isFdroidBuild) {\n      if (shouldWeCheckUpdates.value"),
    ("child: MaterialApp.router(\n            themeMode:", "child: MaterialApp.router(\n            title: 'YouTube MusicX',\n            themeMode:"),
])
# Preserve upstream source headers, licenses and all service/resolver files.
info = root / "ios/Runner/Info.plist"
p = plistlib.loads(info.read_bytes())
p["CFBundleDisplayName"] = "YouTube MusicX"
p["CFBundleName"] = "YouTube MusicX"
# Native audio_service supports iOS. The scaffold does not set the background mode.
# Preserve the upstream player's audio session behavior; no changes to provider access controls.
p["UIBackgroundModes"] = ["audio"]
info.write_bytes(plistlib.dumps(p, sort_keys=False))
project = root / "ios/Runner.xcodeproj/project.pbxproj"
s = project.read_text()
if "com.huangenxu.musify" not in s:
    raise RuntimeError("Unexpected Flutter-generated bundle ID")
project.write_text(s.replace("com.huangenxu.musify", "com.huangenxu.youtube"))
print("PRESENTATION_AND_IOS_METADATA_OK")
