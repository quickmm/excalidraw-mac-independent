import sys
from pathlib import Path
from ds_store import DSStore

with DSStore.open(str(Path(sys.argv[1]) / ".DS_Store"), "r") as ds:
    if ds["."]["icvp"]["backgroundType"] != 2:
        raise ValueError("Missing installer background")
    if ds["Excalidraw.app"]["Iloc"] != (167, 195) or ds["Applications"]["Iloc"] != (493, 195):
        raise ValueError("Unexpected installer icon locations")
