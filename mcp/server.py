from pathlib import Path
import json
import os
import tempfile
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

if __name__ == "__main__":
    mcp.run(transport="stdio")
