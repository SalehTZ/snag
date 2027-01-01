# Snag automation: CLI and MCP server

Snag's desktop app can expose a small **localhost-only** API so scripts, the
bundled CLI and AI agents can add and control downloads. It is **off by
default** and every `/api/*` request needs the random token shown in
**Settings > Automation (CLI & MCP)**.

Enable it in Snag first, then copy the port (default `47654`) and token.

## Command line

The CLI uses only the Python standard library (Python 3.10+):

```bash
export SNAG_API_TOKEN="paste-token-from-snag"
# export SNAG_API_PORT=47654   # if you changed the port

python3 automation/snag_cli.py ping
python3 automation/snag_cli.py add "https://youtu.be/..." --mode video --quality 1080p --wait
python3 automation/snag_cli.py add "https://example.com/file.zip" "magnet:?xt=urn:btih:..."
python3 automation/snag_cli.py list
python3 automation/snag_cli.py get <id>
python3 automation/snag_cli.py wait <id> --timeout 300
python3 automation/snag_cli.py pause <id>
python3 automation/snag_cli.py resume <id>
python3 automation/snag_cli.py pause-all
python3 automation/snag_cli.py resume-all
```

Flags `--port` and `--token` can follow any subcommand if you prefer not to
use environment variables. `add`, `list`, `get` and `wait` accept `--json`.

## MCP server (Claude Desktop, Cursor, VS Code agents, ...)

`snag_mcp.py` is a stdio Model Context Protocol server with tools to add
downloads, list/get progress, wait for completion, pause/resume/retry/cancel,
and pause/resume the whole queue.

```json
{
  "mcpServers": {
    "snag": {
      "command": "python3",
      "args": ["/absolute/path/to/snag/automation/snag_mcp.py"],
      "env": {
        "SNAG_API_PORT": "47654",
        "SNAG_API_TOKEN": "paste-token-from-snag"
      }
    }
  }
}
```

Tools exposed: `snag_ping`, `snag_list_downloads`, `snag_get_download`,
`snag_add_downloads`, `snag_wait_for_downloads`, `snag_pause_download`,
`snag_resume_download`, `snag_cancel_download`, `snag_retry_download`,
`snag_remove_download`, `snag_pause_all`, `snag_resume_all`,
`snag_retry_failed`.

## Notes

- The API binds to `127.0.0.1` only; closing Snag closes the listener.
- Tokens shorter than 16 characters are refused.
- Downloads added through the API use the same queue, settings, formats and
  persistence as the app UI. Removing a download never deletes files on disk.
- The API can only run while the desktop app is open.
