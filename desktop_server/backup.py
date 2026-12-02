"""Make a consistent local database snapshot and copy its media files."""
import argparse
from datetime import datetime
from pathlib import Path
import shutil
import sqlite3
from contextlib import closing


def backup(source: Path, destination: Path):
    source = source.resolve()
    destination = destination.resolve()
    if destination == source or source in destination.parents:
        raise ValueError("备份位置不能位于原数据目录内")
    destination.mkdir(parents=True, exist_ok=False)
    with closing(sqlite3.connect(source/"jiyi.sqlite3")) as db, closing(sqlite3.connect(destination/"jiyi.sqlite3")) as copy:
        db.backup(copy)
        files = copy.execute("SELECT filename,preview FROM media").fetchall()
    (destination/"media").mkdir()
    for original, preview in files:
        for filename in {original, preview} - {None}:
            shutil.copy2(source/"media"/filename, destination/"media"/filename)
    configuration = source / 'private-config.json'
    if configuration.exists():
        shutil.copy2(configuration, destination / configuration.name)
    return destination


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--source", type=Path, default=Path(__file__).resolve().parent.parent/".local/computer-data")
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    print(backup(args.source, args.output/("jiyi-"+datetime.now().strftime("%Y%m%d-%H%M%S"))))
