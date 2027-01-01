import subprocess
import sys
from pathlib import Path

import pytest

src = Path(__file__).resolve().parents[1] / "src"
sys.path.insert(0, str(src / "custompios_core"))
import base_image_downloader as downloader
from execution_order import write_modules_scripts


def test_bad_download_never_succeeds(tmp_path, monkeypatch):
    def retrieve(url, path, progress):
        Path(path).write_bytes(b"corrupt")
        return path, {}

    monkeypatch.setattr(downloader.urllib.request, "urlretrieve", retrieve)
    with pytest.raises(downloader.ChecksumFailException):
        downloader.download_http("https://example.org/os.img.gz", "bad os.img.gz",
                                 str(tmp_path), downloader.ChecksumType.STRING)
    assert not (tmp_path / "os.img.gz").exists()


def test_reject_debian_only_module(tmp_path, monkeypatch):
    monkeypatch.setenv("BASE_OS", "libreelec")
    with (tmp_path / "hooks").open("w") as out:
        with pytest.raises(ValueError, match="does not support"):
            write_modules_scripts("gui", "start", str(src / "modules/gui"), out)


@pytest.mark.parametrize("wanted,remembered,expected", [
    ("auto", None, ""),
    ("auto", "abcd", "/dev/sdb1"),
    ("abcd", None, "/dev/sdb1"),
    ("ffff", "abcd", ""),
    ("", None, ""),
    ("bogus", None, ""),
    ("abcd\nMEDIA_UUID=1234", None, ""),
])
def test_drive_selection(tmp_path, wanted, remembered, expected):
    script = (src / "modules/auto-mount-removable/media-watch").read_text()
    selection = script.split("serve_drive()")[0].replace("/sys/class/block", str(tmp_path))
    selection = selection.replace("/storage/.config/media.uuid", str(tmp_path / "saved"))
    for partition in ("sda1", "sdb1"):
        directory = tmp_path / "usb1" / partition
        directory.mkdir(parents=True)
        (directory / "ro").write_text("0")
        (tmp_path / partition).symlink_to(directory)
    if remembered:
        (tmp_path / "saved").write_text(remembered)
    config = tmp_path / "media.txt"
    config.write_bytes(f"MEDIA_UUID={wanted}\r\n".encode())
    selection += """
blkid() {
    case "$2:$5" in
        TYPE:*) echo ext4 ;;
        UUID:/dev/sda1) echo 1234 ;;
        UUID:/dev/sdb1) echo abcd ;;
    esac
}
if select_drive "$1"; then printf '%s' "$device"; fi
"""
    assert subprocess.check_output(["sh", "-c", selection, "test", config], text=True) == expected
