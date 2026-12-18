import hashlib
import lzma
from pathlib import Path
import sys

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "src/custompios_core"))
from base_image_downloader import select_imager_image, verify_imager_image


def test_select_latest_matching_console_image():
    earlier = {"name": "Debian 13 Base (console)", "devices": ["aml-s905x-cc"],
               "release_date": "2026-12-01", "url": "https://example.org/old.img.xz"}
    latest = dict(earlier, release_date="2026-12-04", url="https://example.org/new.img.xz")
    desktop = dict(earlier, name="Debian 13 Desktop", release_date="2026-12-06")
    other_board = dict(earlier, devices=["aml-s905x-cc-v2"], release_date="2026-12-07")
    feed = {"os_list": [{"subitems": [latest, earlier, desktop, other_board]}]}
    assert select_imager_image(feed, earlier["name"], "aml-s905x-cc") == latest
    with pytest.raises(ValueError, match="No Imager feed entry"):
        select_imager_image(feed, earlier["name"], "unknown")
    feed["os_list"].append(dict(latest, url="https://example.org/different.img.xz"))
    with pytest.raises(ValueError, match="Ambiguous"):
        select_imager_image(feed, earlier["name"], "aml-s905x-cc")


def test_verify_decompressed_image_checksum(tmp_path):
    image = b"real xz payload"
    archive = tmp_path / "base.img.xz"
    archive.write_bytes(lzma.compress(image))
    verify_imager_image(archive, hashlib.sha256(image).hexdigest())
    with pytest.raises(ValueError, match="SHA-256 mismatch"):
        verify_imager_image(archive, hashlib.sha256(archive.read_bytes()).hexdigest())
