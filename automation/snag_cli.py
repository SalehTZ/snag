#!/usr/bin/env python3
"""Command line control for a running Snag desktop app.

Set SNAG_API_TOKEN (and optionally SNAG_API_PORT) or pass --port/--token.
Enable the API first in Snag > Settings > Automation (CLI & MCP).
"""
from __future__ import annotations

import argparse
import json
import sys

from snag_client import SnagClient, SnagError

ACTIONS = ("pause", "resume", "cancel", "retry", "remove")
BULK = ("pause-all", "resume-all", "retry-failed", "clear-finished")


def common_args(parser: argparse.ArgumentParser) -> None:
    parser.add_argument("--port", type=int, default=None,
                        help="API port (default: SNAG_API_PORT or 47654)")
    parser.add_argument("--token", default=None,
                        help="API token (default: SNAG_API_TOKEN)")


def client_for(args) -> SnagClient:
    return SnagClient(port=args.port, token=args.token)


def print_table(downloads) -> None:
    if not downloads:
        print("No downloads.")
        return
    for d in downloads:
        progress = d.get("progress") or {}
        fraction = progress.get("fraction")
        pct = f"{fraction * 100:3.0f}%" if isinstance(fraction, (int, float)) else "  - "
        speed = progress.get("speed")
        speed_text = f" {speed / 1024 / 1024:5.1f} MB/s" if isinstance(speed, (int, float)) and speed else ""
        print(f"{d['id']}  {d['status']:<10} {pct} {speed_text:<13} {d.get('title') or d.get('url')}")


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description="Control Snag downloads from the terminal.")
    subs = parser.add_subparsers(dest="command", required=True)

    p = subs.add_parser("ping", help="check that Snag's API is reachable")
    common_args(p)

    p = subs.add_parser("list", help="list downloads")
    common_args(p)
    p.add_argument("--status", help="filter: downloading,queued,paused,completed,failed,...")
    p.add_argument("--query", "-q", help="search title or URL")
    p.add_argument("--json", action="store_true")

    p = subs.add_parser("add", help="add one or more URLs")
    common_args(p)
    p.add_argument("urls", nargs="+")
    p.add_argument("--mode", choices=["video", "audio"])
    p.add_argument("--quality", help="best, 4k, 1440p, 1080p, 720p, 480p, 360p")
    p.add_argument("--audio-format", dest="audio_format", help="best, mp3, m4a, opus, flac")
    p.add_argument("--connections", type=int)
    p.add_argument("--wait", action="store_true", help="wait until they finish")
    p.add_argument("--timeout", type=float, default=600, help="seconds for --wait")
    p.add_argument("--json", action="store_true")

    p = subs.add_parser("get", help="show one download")
    common_args(p)
    p.add_argument("id")
    p.add_argument("--json", action="store_true")

    p = subs.add_parser("wait", help="wait for downloads to finish")
    common_args(p)
    p.add_argument("ids", nargs="+")
    p.add_argument("--timeout", type=float, default=600)
    p.add_argument("--interval", type=float, default=1.0)
    p.add_argument("--json", action="store_true")

    for action in ACTIONS:
        p = subs.add_parser(action, help=f"{action} one download by id")
        common_args(p)
        p.add_argument("id")

    for action in BULK:
        p = subs.add_parser(action, help=f"{action} for the queue")
        common_args(p)

    args = parser.parse_args(argv)
    client = client_for(args)
    try:
        if args.command == "ping":
            data = client.ping()
            print(f"{data.get('app', 'Snag')} {data.get('version', '')}".strip())
            return 0
        if args.command == "list":
            data = client.list_downloads(status=args.status, query=args.query)
            if args.json:
                print(json.dumps(data, indent=2))
            else:
                print_table(data.get("downloads", []))
            return 0
        if args.command == "add":
            data = client.add_downloads(
                args.urls, mode=args.mode, quality=args.quality,
                audio_format=args.audio_format, connections=args.connections,
            )
            if args.wait:
                waited = client.wait_for(data.get("ids", []), timeout=args.timeout)
                if args.json:
                    print(json.dumps({"added": data, "wait": waited}, indent=2))
                else:
                    print(f"Added {data.get('accepted', 0)} download(s).")
                    print_table(waited.get("downloads", []))
                return 0 if waited.get("succeeded") else 1
            if args.json:
                print(json.dumps(data, indent=2))
            else:
                print(f"Added {data.get('accepted', 0)} download(s): " + ", ".join(data.get("ids", [])))
            return 0
        if args.command == "get":
            download = client.get_download(args.id)
            print(json.dumps(download, indent=2))
            return 0
        if args.command == "wait":
            waited = client.wait_for(args.ids, timeout=args.timeout, interval=args.interval)
            if args.json:
                print(json.dumps(waited, indent=2))
            else:
                print_table(waited.get("downloads", []))
                if waited.get("timed_out"):
                    print("Timed out.", file=sys.stderr)
            return 0 if waited.get("succeeded") else 1
        if args.command in ACTIONS:
            client.control(args.id, args.command)
            print(f"{args.command}: {args.id}")
            return 0
        if args.command in BULK:
            client.control_all(args.command)
            print(args.command)
            return 0
    except SnagError as exc:
        print(f"snag: {exc}", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
