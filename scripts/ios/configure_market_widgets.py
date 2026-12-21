#!/usr/bin/env python3
"""Set matching host, extension and App Group identifiers for each iOS flavor."""
import argparse
from collections import Counter
import os
from pathlib import Path
import re
import stat
import tempfile

SETTINGS = re.compile(r"^(?P<indent>[ \t]+)buildSettings = \{.*?^(?P=indent)\};", re.M | re.S)
IDENTIFIER = re.compile(r"[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+")
NUMBER = re.compile(r"\d+(?:\.\d+){0,2}")


def configure(text, host, version, build, group=None):
    group = group or f"group.{host}.market"
    if not IDENTIFIER.fullmatch(host) or not IDENTIFIER.fullmatch(group) or not group.startswith("group."):
        raise ValueError("Invalid bundle or App Group identifier")
    if not all(NUMBER.fullmatch(value) for value in (version, build)):
        raise ValueError("Invalid version or build number")
    changed = Counter()

    def update(match):
        settings = match.group()
        plist = re.search(r'INFOPLIST_FILE = "?(Runner|CakeWidgets)/Info\.plist"?;', settings)
        if not plist:
            return settings
        target = plist.group(1)
        changed[target] += 1
        overrides = {
            "PRODUCT_BUNDLE_IDENTIFIER": host if target == "Runner" else host + ".market",
            "CAKE_WIDGET_APP_GROUP": group,
            "MARKETING_VERSION": version,
            "CURRENT_PROJECT_VERSION": build,
        }
        for key, value in overrides.items():
            settings, count = re.subn(rf"(?m)^([ \t]*){key} = [^;\n]+;",
                                      rf"\g<1>{key} = {value};", settings)
            if count != 1:
                raise ValueError(f"Expected a single {key} for {target}")
        return settings

    result = SETTINGS.sub(update, text)
    if not changed["Runner"] or changed["Runner"] != changed["CakeWidgets"]:
        raise ValueError("Expected matching Runner and CakeWidgets configurations")
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("project", type=Path)
    parser.add_argument("host")
    parser.add_argument("version")
    parser.add_argument("build")
    parser.add_argument("--group", default=os.environ.get("APP_IOS_WIDGET_GROUP"))
    args = parser.parse_args()
    file = args.project
    original = file.read_text()
    value = configure(original, args.host, args.version, args.build, args.group)
    if value != original:
        with tempfile.NamedTemporaryFile(mode="w", dir=file.parent, delete=False) as output:
            output.write(value)
        temporary = Path(output.name)
        try:
            temporary.chmod(stat.S_IMODE(file.stat().st_mode))
            temporary.replace(file)
        finally:
            temporary.unlink(missing_ok=True)
