"""Stage verified capture intermediates in project trash. Never unlink files."""
import json
import os
from pathlib import Path
import stat
from time import strftime
from uuid import uuid4


def _local(path, base):
    """Reject traversal, drive changes, symlinks and directory junctions."""
    if path.is_absolute() or ".." in path.parts or not path.parts:
        raise ValueError(f"Unsafe relative path {path}")
    target = base
    for part in path.parts:
        target = target / part
        if target.is_symlink() or (target.exists() and
                getattr(target.lstat(), "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT):
            raise ValueError(f"Link not permitted in archive path {target}")
    if not target.resolve().is_relative_to(base):
        raise ValueError(f"Outside the project {target}")
    return target


def stage(root, paths):
    """Stage local generated files only, preserving the original directory tree."""
    base = Path(root).resolve(strict=True)
    batch = Path("trash") / (strftime("%Y%m%d-%H%M%S-") + uuid4().hex[:6])
    rows = []
    for name in sorted(set(map(Path, paths))):
        if not name.parts or name.parts[0] != "runs":
            raise ValueError(f"Only files under runs may be staged: {name}")
        source, dest = _local(name,base), _local(batch/name,base)
        if not source.is_file() or dest.exists():
            raise ValueError(f"Missing file or destination exists: {name}")
        rows.append({"original":name.as_posix(), "bytes":source.stat().st_size})
    if not rows:
        return
    folder = _local(batch,base)
    folder.mkdir(parents=True,exist_ok=False)
    # Persist the whole plan first. A partial move remains recoverable by path.
    with (folder/"manifest.json").open("x",encoding="utf-8") as out:
        json.dump(rows,out,ensure_ascii=False,indent=2)
        out.flush()
        os.fsync(out.fileno())
    for row in rows:
        name = Path(row["original"])
        source, dest = _local(name,base), _local(batch/name,base)
        if dest.exists() or source.stat().st_size!=row["bytes"]:
            raise RuntimeError(f"File changed during staging: {name}")
        dest.parent.mkdir(exist_ok=True,parents=True)
        source.rename(dest)
        if dest.stat().st_size!=row["bytes"]:
            raise RuntimeError(f"Unexpected destination size: {dest}")
    return folder


def raw_files(root, folder, movie):
    """Only after FFprobe verified the full movie and the recorder exited."""
    base = Path(root).resolve(strict=True)
    folder, movie = Path(folder), Path(movie)
    leaf = folder.relative_to(base)
    if len(leaf.parts)!=2 or leaf.parts[0]!="runs" or movie.parent!=folder or movie.suffix!=".mp4":
        raise ValueError("Invalid recording path")
    _local(leaf,base)
    info=json.loads((folder/"media.json").read_bytes())
    types={s["codec_name"] for s in info["streams"]}
    if (not {"h264","aac"}.issubset(types) or float(info["format"]["duration"])<=0 or
            movie.stat().st_size!=int(info["format"]["size"]) or not movie.stat().st_size):
        raise ValueError("Incomplete movie, keeping raw files")
    return [leaf/name for name in ("game.mkv","game.wav","game.stop","game.wav.stop")
            if (folder/name).is_file()]
