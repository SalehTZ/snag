#!/usr/bin/env python3
"""Model Context Protocol stdio server for a running Snag desktop app.

Requires Python 3.9+ and only the standard library.
Configure the client (Claude Desktop, Cursor, ...) to run this script with
SNAG_API_TOKEN (and optionally SNAG_API_PORT) set in its environment.
"""
from __future__ import annotations

import argparse
import json
import sys
import traceback

from snag_client import SnagClient, SnagError

SERVER_VERSION = "0.4.0"


def tool_defs():
    return [
        {
            "name": "snag_ping",
            "description": "Check whether Snag is open and its local automation API is reachable.",
            "inputSchema": {"type": "object", "properties": {}},
        },
        {
            "name": "snag_list_downloads",
            "description": "List downloads in Snag with their status, progress, speed and destination.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "status": {"type": "string",
                               "description": "Optional status filter: downloading, queued, paused, processing, completed, failed, cancelled."},
                    "query": {"type": "string", "description": "Optional title or URL search."},
                },
            },
        },
        {
            "name": "snag_get_download",
            "description": "Get full details for one Snag download by id, including recent log lines.",
            "inputSchema": {
                "type": "object",
                "properties": {"id": {"type": "string"}},
                "required": ["id"],
            },
        },
        {
            "name": "snag_add_downloads",
            "description": "Add URLs to Snag. Supports video/audio pages (yt-dlp), direct files, torrents and magnet links. Returns the new download ids.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "urls": {"type": "array", "items": {"type": "string"},
                             "description": "http(s) or magnet URLs to download."},
                    "mode": {"type": "string", "enum": ["video", "audio"]},
                    "quality": {"type": "string",
                                "description": "best, 4k, 1440p, 1080p, 720p, 480p or 360p."},
                    "audio_format": {"type": "string", "enum": ["best", "mp3", "m4a", "opus", "flac"]},
                    "connections": {"type": "integer", "minimum": 1, "maximum": 16},
                    "wait": {"type": "boolean", "description": "Wait until added downloads reach a final state."},
                    "timeout_seconds": {"type": "number", "description": "Timeout when wait=true (default 120)."},
                },
                "required": ["urls"],
            },
        },
        {
            "name": "snag_wait_for_downloads",
            "description": "Wait until the given download ids are completed, failed or cancelled (or timeout).",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "ids": {"type": "array", "items": {"type": "string"}},
                    "timeout_seconds": {"type": "number", "description": "Default 120."},
                },
                "required": ["ids"],
            },
        },
        {
            "name": "snag_pause_download",
            "description": "Pause one download by id.",
            "inputSchema": {"type": "object", "properties": {"id": {"type": "string"}}, "required": ["id"]},
        },
        {
            "name": "snag_resume_download",
            "description": "Resume one paused download by id.",
            "inputSchema": {"type": "object", "properties": {"id": {"type": "string"}}, "required": ["id"]},
        },
        {
            "name": "snag_cancel_download",
            "description": "Cancel one download by id.",
            "inputSchema": {"type": "object", "properties": {"id": {"type": "string"}}, "required": ["id"]},
        },
        {
            "name": "snag_retry_download",
            "description": "Retry one failed or cancelled download by id.",
            "inputSchema": {"type": "object", "properties": {"id": {"type": "string"}}, "required": ["id"]},
        },
        {
            "name": "snag_remove_download",
            "description": "Remove one finished row from Snag's Downloads list (never deletes files).",
            "inputSchema": {"type": "object", "properties": {"id": {"type": "string"}}, "required": ["id"]},
        },
        {
            "name": "snag_pause_all",
            "description": "Pause all running and queued downloads.",
            "inputSchema": {"type": "object", "properties": {}},
        },
        {
            "name": "snag_resume_all",
            "description": "Resume all paused downloads.",
            "inputSchema": {"type": "object", "properties": {}},
        },
        {
            "name": "snag_retry_failed",
            "description": "Retry all failed downloads.",
            "inputSchema": {"type": "object", "properties": {}},
        },
    ]


def call_tool(client: SnagClient, name: str, args: dict):
    if name == "snag_ping":
        return client.ping()
    if name == "snag_list_downloads":
        return client.list_downloads(status=args.get("status"), query=args.get("query"))
    if name == "snag_get_download":
        return client.get_download(args["id"])
    if name == "snag_add_downloads":
        urls = args.get("urls")
        if not isinstance(urls, list) or not urls:
            raise SnagError("urls must be a non-empty array")
        result = client.add_downloads(
            urls,
            mode=args.get("mode"),
            quality=args.get("quality"),
            audio_format=args.get("audio_format"),
            connections=args.get("connections"),
        )
        if args.get("wait"):
            result["wait"] = client.wait_for(
                result.get("ids", []),
                timeout=float(args.get("timeout_seconds", 120)),
            )
        return result
    if name == "snag_wait_for_downloads":
        ids = args.get("ids")
        if not isinstance(ids, list) or not ids:
            raise SnagError("ids must be a non-empty array")
        return client.wait_for(ids, timeout=float(args.get("timeout_seconds", 120)))
    if name.startswith("snag_") and name.endswith("_download"):
        action = name[len("snag_"):-len("_download")]
        if action in ("pause", "resume", "cancel", "retry", "remove"):
            return client.control(args["id"], action)
    if name == "snag_pause_all":
        return client.control_all("pause-all")
    if name == "snag_resume_all":
        return client.control_all("resume-all")
    if name == "snag_retry_failed":
        return client.control_all("retry-failed")
    raise SnagError(f"Unknown tool: {name}")


def reply(msg_id, result=None, error=None):
    out = {"jsonrpc": "2.0", "id": msg_id}
    if error is not None:
        out["error"] = error
    else:
        out["result"] = result
    return out


def handle(client: SnagClient, msg: dict):
    if not isinstance(msg, dict):
        return None
    method = msg.get("method")
    msg_id = msg.get("id")
    params = msg.get("params") or {}
    if msg_id is None and method and method.startswith("notifications/"):
        return None
    if method == "initialize":
        return reply(msg_id, {
            "protocolVersion": str(params.get("protocolVersion") or "2024-11-05"),
            "capabilities": {"tools": {"listChanged": False}},
            "serverInfo": {"name": "snag", "version": SERVER_VERSION},
        })
    if method == "ping":
        return reply(msg_id, {})
    if method == "tools/list":
        return reply(msg_id, {"tools": tool_defs()})
    if method == "tools/call":
        name = params.get("name")
        args = params.get("arguments") or {}
        try:
            result = call_tool(client, str(name), args)
            return reply(msg_id, {
                "content": [{"type": "text", "text": json.dumps(result, ensure_ascii=False, indent=2)}],
                "isError": False,
            })
        except Exception as exc:
            return reply(msg_id, {
                "content": [{"type": "text", "text": f"{type(exc).__name__}: {exc}"}],
                "isError": True,
            })
    if msg_id is None:
        return None
    return reply(msg_id, error={"code": -32601, "message": f"Method not found: {method}"})


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description="Snag MCP stdio server")
    parser.add_argument("--port", type=int, default=None)
    parser.add_argument("--token", default=None)
    args = parser.parse_args(argv)
    client = SnagClient(port=args.port, token=args.token)
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            msg = json.loads(line)
        except Exception as exc:
            sys.stdout.write(json.dumps(reply(None, error={"code": -32700, "message": str(exc)})) + "\n")
            sys.stdout.flush()
            continue
        try:
            response = handle(client, msg)
        except Exception:
            traceback.print_exc(file=sys.stderr)
            if isinstance(msg, dict) and msg.get("id") is not None:
                response = reply(msg.get("id"), error={"code": -32603, "message": "Internal error"})
            else:
                response = None
        if response is not None:
            sys.stdout.write(json.dumps(response, ensure_ascii=False) + "\n")
            sys.stdout.flush()
    return 0


if __name__ == "__main__":
    sys.exit(main())
