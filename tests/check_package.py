"""Check a Welsh Fencing game ZIP with Python 3.9+ and the standard library."""

import posixpath
import re
import sys
import zipfile
from pathlib import Path
from xml.etree import ElementTree as ET


def check(archive):
    if archive.name != "FS25_DM_WelshFencing.zip":
        raise ValueError("Use the release filename FS25_DM_WelshFencing.zip")
    with zipfile.ZipFile(archive) as package:
        names = [row.filename for row in package.infolist() if not row.is_dir()]
        assert len(names) == len({s.casefold() for s in names}), "Duplicate filenames"
        assert package.testzip() is None
        assert [s for s in names if "/" not in s] == ["modDesc.xml"]
        for name in names:
            assert "\\" not in name and ":" not in name and not name.startswith("/"), name
            assert posixpath.normpath(name) == name and not name.startswith("../"), name
        files = {name: package.read(name) for name in names}

    # FS25 resolves XML references from the mod root. A scene's textures and
    # external shapes are relative to that scene's own directory.
    used = {"modDesc.xml"}

    def link(source, name):
        if name.startswith(("$data/", "$dataS/")):
            return
        base = posixpath.dirname(source) if source.endswith(".i3d") else ""
        resolved = posixpath.normpath(posixpath.join(base, name))
        assert resolved in files, f"{source} points to missing {resolved}"
        used.add(resolved)

    desc = ET.fromstring(files["modDesc.xml"])
    prefix = desc.find("l10n").attrib["filenamePrefix"]
    for language in ("en", "fr", "de"):
        link("modDesc.xml", f"{prefix}_{language}.xml")
    registrations = [s.attrib["xmlFilename"] for s in desc.findall("storeItems/storeItem")]
    assert len(registrations) == len(set(registrations)) == 8
    assert {f for f in registrations if ET.fromstring(files[f]).get("type") == "newFence"} == {
        "objects/fences/cleanWall.xml", "objects/fences/timber.xml"
    }
    scripts = [s.attrib["filename"] for s in desc.findall("extraSourceFiles/sourceFile")]
    assert len(scripts) == len(set(scripts)) == 14
    assert scripts.index("scripts/PastureBoundary.lua") < scripts.index("scripts/SurveySave.lua")

    for source, data in files.items():
        if source.endswith((".xml", ".i3d")):
            for node in ET.fromstring(data).iter():
                if node.tag in ("image", "iconFilename", "filename") and node.text:
                    link(source, node.text.strip())
                for key in ("filename", "xmlFilename", "externalShapesFile", "hud", "file"):
                    if key in node.attrib:
                        link(source, node.attrib[key])
        elif source.endswith(".lua"):
            assert source.startswith("scripts/"), source
            text = data.decode("utf-8")
            for name in re.findall(r'"([\w/]+\.(?:xml|i3d))"', text):
                if not name.startswith("/"):  # The survey sidecar lives in the save.
                    link(source, name)
            for kit in re.findall(r'\bkit="([^"]+)"', text):
                assert kit + ".xml" in registrations
                link(source, kit + ".xml")
        elif source.endswith(".dds"):
            assert source.startswith("textures/") and data[:4] == b"DDS ", source
    assert used == set(files), f"Unreferenced files: {sorted(set(files) - used)}"
    print(f"{archive.name} passed with {len(files)} files and {len(registrations)} store items")


if __name__ == "__main__":
    if not __debug__ or len(sys.argv) != 2:
        sys.exit("Run python tests/check_package.py <path-to-zip> with assertions enabled")
    check(Path(sys.argv[1]))
