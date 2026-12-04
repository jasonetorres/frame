# Frame MCP

From the repository root:

```sh
python3 -m venv mcp/.venv
mcp/.venv/bin/python -m pip install -r mcp/requirements.txt
cd mcp
.venv/bin/python -m unittest -v
```

Configure your MCP client with stdio transport, command set to the absolute path to mcp/.venv/bin/python, and args containing the absolute path to mcp/server.py.

The server edits the active production manifest in ~/Library/Application Support/Frame/production.json. Frame reloads changes while idle. Creating or importing a project replaces the active manifest, not existing footage. Recording remains manual.
