"""Check every bundled file and symbolic link without traversing framework links."""
from pathlib import Path
import hashlib
import os
import sys

def manifest(root):
    entries = {}
    for path in root.rglob("*"):
        relative = str(path.relative_to(root))
        if path.is_symlink():
            metadata = ("symlink", os.readlink(path))
        elif path.is_file():
            metadata = ("file", hashlib.sha256(path.read_bytes()).digest(), path.stat().st_mode & 0o111)
        elif path.is_dir():
            metadata = ("directory",)
        else:
            raise ValueError("Unknown file type: " + relative)
        entries[relative] = metadata
    return entries

left, right = (manifest(Path(name)) for name in sys.argv[1:])
different = sorted(k for k in left.keys() | right.keys() if left.get(k) != right.get(k))
if different or not left:
    raise SystemExit("Bundle verification failed: " + ", ".join(different[:8]))
print(f"Verified {len(left)} bundle files, directories and links")
