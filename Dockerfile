# Copyright (c) 2026 Oleg Mishlanov
# SPDX-License-Identifier: BSD-3-Clause

FROM python:3.12-slim

WORKDIR /workspace
COPY . .

RUN python3 - <<'PY'
import pathlib, plistlib, re

root = pathlib.Path(".")

# 1. License & BSD-3-Clause SPDX headers
license_text = (root / "LICENSE").read_text(encoding="utf-8")
assert "BSD 3-Clause License" in license_text
assert "Copyright (c) 2026 Oleg Mishlanov" in license_text

swift_files = sorted(
    list((root / "Sources").rglob("*.swift"))
    + list((root / "Tests").rglob("*.swift"))
    + list((root / "OpenHaylouApp").rglob("*.swift"))
)
assert len(swift_files) >= 25, f"Expected >=25 Swift files, found {len(swift_files)}"
for sf in swift_files:
    text = sf.read_text(encoding="utf-8")
    assert "SPDX-License-Identifier: BSD-3-Clause" in text, f"Missing SPDX in {sf}"

# 2. Package.swift & submodule layout
pkg = (root / "Package.swift").read_text(encoding="utf-8")
for token in ['name: "OpenHaylou"', '.package(path: "deps/libphon")', '.product(name: "CPhon", package: "libphon")', '"OpenHaylouKit"', '"OpenHaylouUI"', '"OpenHaylouKitTests"']:
    assert token in pkg, f"Missing {token} in Package.swift"
assert (root / "deps" / "libphon" / "Package.swift").is_file(), "deps/libphon/Package.swift missing"
assert (root / "deps" / "libphon" / "include" / "cphon" / "cphon.h").is_file(), "cphon.h missing"

# 3. Info.plist & Xcode project invariants
plist_data = plistlib.loads((root / "OpenHaylouApp" / "Info.plist").read_bytes())
assert plist_data.get("CFBundleDisplayName") == "OpenHaylou"
ea_protos = plist_data.get("UISupportedExternalAccessoryProtocols", [])
assert "com.haylou.sound.control" in ea_protos
assert "com.liesheng.haylou.spp" in ea_protos

pbxproj = (root / "OpenHaylou.xcodeproj" / "project.pbxproj").read_text(encoding="utf-8")
assert "PRODUCT_BUNDLE_IDENTIFIER = org.openhaylou.ios;" in pbxproj
assert (root / "OpenHaylou.xcodeproj" / "xcshareddata" / "xcschemes" / "OpenHaylouApp.xcscheme").is_file()

# 4. Zero legacy branding / local path leaks
tokens = [
    bytes.fromhex("6875796c6f").decode(),
    bytes.fromhex("6f70656e6677").decode(),
    bytes.fromhex("3438353535393463").decode(),
    bytes.fromhex("2f55736572732f").decode(),
]
forbidden = re.compile("|".join(re.escape(t) for t in tokens), re.IGNORECASE)
for p in root.rglob("*"):
    if not p.is_file():
        continue
    rel = p.relative_to(root)
    if rel.parts[0] in {".git", "deps", ".build", ".swiftpm"}:
        continue
    try:
        content = p.read_text(encoding="utf-8")
    except UnicodeDecodeError:
        continue
    m = forbidden.search(content)
    if m:
        raise AssertionError(f"Forbidden match {m.group(0)!r} in {rel}")

print(f"Validated OpenHaylou iOS repository ({len(swift_files)} Swift files, Package.swift, Info.plist, BSD headers, zero leaks).")
PY

CMD ["echo", "OpenHaylou iOS validation image ready"]
