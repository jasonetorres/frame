from pathlib import Path
import json
import os
import tempfile
import re
import hashlib
from mcp.server.fastmcp import FastMCP

mcp = FastMCP("Frame")
ROOT = Path.home() / "Library/Application Support/Frame"
MANIFEST = ROOT / "production.json"

def read():
    return json.loads(MANIFEST.read_text(encoding="utf-8"))

def write(data):
    ROOT.mkdir(parents=True, exist_ok=True)
    fd, name = tempfile.mkstemp(dir=ROOT)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(data, f, ensure_ascii=False)
        os.replace(name, MANIFEST)
    finally:
        if os.path.exists(name):
            os.unlink(name)
    return data

@mcp.tool()
def create_project(title: str, shots: list[dict[str, str]]) -> dict:
    """Create or replace the active production. Each shot has title, dialogue and optional notes."""
    if not title.strip() or not shots:
        raise ValueError("Title and at least one shot required")
    normalized = [{"title": s["title"], "dialogue": s.get("dialogue", ""), "notes": s.get("notes", "")} for s in shots]
    return write({"title": title, "shots": normalized, "selected": 0})

@mcp.tool()
def import_script(markdown: str) -> dict:
    """Import Markdown with a project heading and level-two scene headings."""
    title = "Production"
    shots = []
    current = None
    for line in markdown.splitlines():
        if line.startswith("# "):
            title = line[2:].strip()
        elif line.startswith("## "):
            current = {"title": line[3:].strip(), "dialogue": "", "notes": ""}
            shots.append(current)
        elif current is not None:
            key = "notes" if line.strip().lower().startswith(("duration:", "framing:", "source:", "bokeh:", "notes:", "type:")) else "dialogue"
            current[key] += line + "\n"
    for shot in shots:
        for key in ("dialogue", "notes"):
            shot[key] = shot[key].strip()
    return create_project(title, shots)

@mcp.tool()
def list_shots() -> dict:
    """Read the active production and selected scene."""
    return read()

@mcp.tool()
def load_shot(number: int) -> dict:
    """Select a one-based scene number. Frame loads its dialogue when idle."""
    data = read()
    if not 1 <= number <= len(data["shots"]):
        raise ValueError("Invalid scene number")
    data["selected"] = number - 1
    write(data)
    return data["shots"][number - 1]

@mcp.tool()
def export_project() -> dict:
    """Return the current production manifest for editing agents."""
    return read()

def take_inventory():
    data = read()
    folder_file = ROOT / "recording-folder.json"
    folder = Path(json.loads(folder_file.read_text())["path"]) if folder_file.exists() else Path.home()
    prefix = "_".join(filter(None, re.split(r"[^\w]+|_+", data["title"]))) or "Project"
    pattern = re.compile(re.escape(prefix) + r"_Shot_(\d+)_Take_(\d+)(\.bokeh)?\.mov$")
    takes = {}
    for path in folder.iterdir():
        match = pattern.fullmatch(path.name)
        if not match or not path.is_file():
            continue
        shot, take = map(int, match.group(1, 2))
        entry = takes.setdefault((shot, take), {"shot": shot, "take": take})
        entry["bokeh" if match.group(3) else "original"] = {"path": str(path), "bytes": path.stat().st_size}
    return data, folder, sorted(takes.values(), key=lambda t: (t["shot"], t["take"]))

@mcp.tool()
def list_takes() -> dict:
    """Discover existing production recordings in Frame's current recording folder. Read only."""
    data, folder, takes = take_inventory()
    return {"title": data["title"], "folder": str(folder), "takes": takes}

@mcp.tool()
def production_status() -> dict:
    """Report scenes with and without discovered original takes; does not judge recording quality."""
    data, folder, takes = take_inventory()
    return {"title": data["title"], "folder": str(folder), "selected": data["selected"] + 1,
            "scenes": [{"number": i, "title": shot["title"], "takes": [t for t in takes if t["shot"] == i],
                        "has_original": any(t["shot"] == i and "original" in t for t in takes)}
                       for i, shot in enumerate(data["shots"], 1)]}

def selection_file(data):
    key = hashlib.sha256(json.dumps([data["title"], data["shots"]], sort_keys=True).encode()).hexdigest()
    return ROOT / ("preferred-" + key + ".json")

@mcp.tool()
def select_take(shot: int, take: int, variant: str = "original") -> dict:
    """Mark an existing take as preferred for editing, without modifying footage."""
    data, folder, takes = take_inventory()
    if not 1 <= shot <= len(data["shots"]) or variant not in ("original", "bokeh"):
        raise ValueError("Invalid scene or variant")
    entry = next((t for t in takes if t["shot"] == shot and t["take"] == take and variant in t), None)
    if entry is None:
        raise ValueError("Take not found")
    path = selection_file(data)
    selected = json.loads(path.read_text()) if path.exists() else {}
    selected[str(shot)] = {"take": take, "variant": variant}
    fd, name = tempfile.mkstemp(dir=ROOT)
    try:
        with os.fdopen(fd, "w") as f:
            json.dump(selected, f)
        os.replace(name, path)
    finally:
        if os.path.exists(name):
            os.unlink(name)
    return {"shot": shot, **selected[str(shot)], **entry[variant]}

@mcp.tool()
def editing_plan() -> dict:
    """Return ordered scene dialogue, notes and preferred media paths for an editing agent."""
    data, folder, takes = take_inventory()
    path = selection_file(data)
    selected = json.loads(path.read_text()) if path.exists() else {}
    scenes = []
    for i, shot in enumerate(data["shots"], 1):
        choice = selected.get(str(i))
        entry = next((t for t in takes if choice and t["shot"] == i and t["take"] == choice["take"]), None)
        media = entry.get(choice["variant"]) if entry and choice else None
        scenes.append({"number": i, **shot, "preferred_media": media, "selection": choice})
    return {"title": data["title"], "scenes": scenes}

if __name__ == "__main__":
    mcp.run(transport="stdio")
