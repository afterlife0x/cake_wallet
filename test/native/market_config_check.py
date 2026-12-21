"""Verify the flavor generator using the checkout without editing Xcode files."""
from pathlib import Path
import plistlib
import re
import runpy

root = Path(__file__).resolve().parents[2]
configure = runpy.run_path(str(root / "scripts/ios/configure_market_widgets.py"))["configure"]
original = (root / "ios/Runner.xcodeproj/project.pbxproj").read_text()
result = original
for host in ("com.example.first", "org.example.second"):
    result = configure(result, host, "1.2.3", "7")
    if configure(result, host, "1.2.3", "7") != result:
        raise RuntimeError("The second configuration changed the project")
    for identifier in (host, host + ".market"):
        if result.count(f"PRODUCT_BUNDLE_IDENTIFIER = {identifier};") != 3:
            raise RuntimeError("Expected Debug, Release and Profile for each target")
    if result.count(f"CAKE_WIDGET_APP_GROUP = group.{host}.market;") != 6:
        raise RuntimeError("Runner and WidgetKit require the same App Group")
    if result.count("MARKETING_VERSION = 1.2.3;") < 6 or result.count("CURRENT_PROJECT_VERSION = 7;") < 6:
        raise RuntimeError("Extension and host versions differ")
    if re.findall(r"DEVELOPMENT_TEAM = .*?;", result) != re.findall(r"DEVELOPMENT_TEAM = .*?;", original):
        raise RuntimeError("Flavor generation changed the signing team")

for folder, filename in [("Runner", "InfoBase.plist"), ("CakeWidgets", "Info.plist")]:
    info = plistlib.loads((root / "ios" / folder / filename).read_bytes())
    entitlements = plistlib.loads((root / "ios" / folder / (folder + ".entitlements")).read_bytes())
    if info.get("CakeWidgetAppGroup") != "$(CAKE_WIDGET_APP_GROUP)":
        raise RuntimeError("The shared group is missing from the source plist")
    if info["CakeWidgetAppGroup"] not in entitlements["com.apple.security.application-groups"]:
        raise RuntimeError("App Group is missing from entitlements")

print("PASS host and extension settings for two successive app flavors")
