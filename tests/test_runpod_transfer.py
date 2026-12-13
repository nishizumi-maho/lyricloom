"""packaging/runpod/pod_transfer.py: the archive helper the Runpod sync scripts run on the Pod."""
from __future__ import annotations

import importlib.util
import os
import time
import zipfile
from pathlib import Path

import pytest

_SPEC = importlib.util.spec_from_file_location(
    "pod_transfer", Path(__file__).resolve().parents[1] / "packaging" / "runpod" / "pod_transfer.py")
pod_transfer = importlib.util.module_from_spec(_SPEC)
_SPEC.loader.exec_module(pod_transfer)


def _zip(path: Path, entries: dict[str, bytes], when=(2024, 5, 1, 10, 20, 30)) -> Path:
    with zipfile.ZipFile(path, "w") as z:
        for name, data in entries.items():
            info = zipfile.ZipInfo(name, date_time=when)
            z.writestr(info, data)
    return path


def test_unpack_keeps_utf8_names_and_the_archive_time(tmp_path):
    archive = _zip(tmp_path / "up.zip", {"星空 Artist/きらきら's/01 星の歌.flac": b"audio"})
    library = tmp_path / "music"
    assert pod_transfer.unpack(archive, library) == 1
    song = library / "星空 Artist" / "きらきら's" / "01 星の歌.flac"
    assert song.read_bytes() == b"audio"
    assert time.localtime(song.stat().st_mtime)[:6] == (2024, 5, 1, 10, 20, 30)
    assert not list(library.rglob("*.lyricloom-part"))


def test_unpack_accepts_backslash_names_from_old_dotnet(tmp_path):
    archive = _zip(tmp_path / "up.zip", {"Album\\song.mp3": b"x"})
    pod_transfer.unpack(archive, tmp_path / "music")
    assert (tmp_path / "music" / "Album" / "song.mp3").is_file()


@pytest.mark.parametrize("name", ["../evil.lrc", "Album/../../evil.lrc", "/etc/evil", "C:/evil", "C:\\evil"])
def test_unpack_refuses_paths_outside_the_library_and_writes_nothing(tmp_path, name):
    archive = _zip(tmp_path / "up.zip", {"Album/ok.mp3": b"x", name: b"y"})
    with pytest.raises(ValueError):
        pod_transfer.unpack(archive, tmp_path / "music")
    assert not (tmp_path / "music" / "Album" / "ok.mp3").exists()
    assert not (tmp_path / "evil.lrc").exists()


def test_pack_lrc_takes_only_lrc_files_relative_to_the_library(tmp_path):
    album = tmp_path / "music" / "Artist" / "Album"
    album.mkdir(parents=True)
    for name in ("01.flac", "01.lrc", "01.original.lrc", "01.romaji.lrc", "01.lrc.bak", "01.lrc.bak1"):
        (album / name).write_text(name, encoding="utf-8")
    (tmp_path / "music" / "Other").mkdir()
    (tmp_path / "music" / "Other" / "x.lrc").write_text("x", encoding="utf-8")
    archive = tmp_path / "lyrics.zip"
    assert pod_transfer.pack_lrc(tmp_path / "music", "Artist", archive) == 3
    with zipfile.ZipFile(archive) as z:
        assert sorted(z.namelist()) == ["Artist/Album/01.lrc", "Artist/Album/01.original.lrc",
                                        "Artist/Album/01.romaji.lrc"]


def test_pack_lrc_refuses_a_folder_outside_the_library(tmp_path):
    (tmp_path / "music").mkdir()
    with pytest.raises(ValueError):
        pod_transfer.pack_lrc(tmp_path / "music", "..", tmp_path / "l.zip")


def test_main_reports_errors_with_exit_code_1(tmp_path, capsys):
    archive = _zip(tmp_path / "up.zip", {"../x": b"y"})
    assert pod_transfer.main(["unpack", str(archive), str(tmp_path / "music")]) == 1
    assert "unsafe path" in capsys.readouterr().err


@pytest.mark.skipif(os.name == "nt", reason="symlinks need privileges on Windows")
def test_pack_lrc_skips_symlinks(tmp_path):
    album = tmp_path / "music" / "A"
    album.mkdir(parents=True)
    secret = tmp_path / "secret.lrc"
    secret.write_text("s", encoding="utf-8")
    (album / "link.lrc").symlink_to(secret)
    assert pod_transfer.pack_lrc(tmp_path / "music", "A", tmp_path / "l.zip") == 0
