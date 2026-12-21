"""Check the resolved production Dart import/export graph, including parts."""
import json
import re
from pathlib import Path
from urllib.parse import urljoin, urlparse, unquote

config = Path(".dart_tool/package_config.json").resolve()
packages = {
    p["name"]: Path(unquote(urlparse(urljoin(config.as_uri(), p["rootUri"])).path))
    / p["packageUri"]
    for p in json.loads(config.read_text())["packages"]
}
allowed_packages = {"crypto", "typed_data", "collection", "meta", "threshold_recovery", Path.cwd().name}
allowed_sdk = {"dart:core", "dart:convert", "dart:math", "dart:typed_data", "dart:ffi"}
directives = re.compile(r"^\s*(?:import|export|part(?!\s+of\b))\s+([^;]+);", re.M)
pending = list(Path("lib").rglob("*.dart"))
visited = set()
while pending:
    path = pending.pop().resolve()
    if path in visited:
        continue
    visited.add(path)
    for directive in directives.findall(path.read_text()):
        # Include every alternate target in conditional imports.
        for uri in re.findall(r"""['"]([^'"]+)['"]""", directive):
            if uri in allowed_sdk:
                continue
            if uri.startswith("package:"):
                package, file = uri[8:].split("/", 1)
                if package not in allowed_packages:
                    raise SystemExit(f"Unexpected production package in {path}: {package}")
                pending.append(packages[package] / file)
            elif ":" in uri:
                raise SystemExit(f"Unexpected production import in {path}: {uri}")
            else:
                pending.append(path.parent / uri)
print(f"Offline import check passed ({len(visited)} Dart files)")
