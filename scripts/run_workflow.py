#!/usr/bin/env python3
"""Submit a ComfyUI API-format workflow, wait for completion, record the result.

Generalized version of the one-off runner used for the 2026-11-19 MiniMax H3
measurements. Runs against a ComfyUI server (by default on the same host).

Usage:
    python3 run_workflow.py --workflow ../workflows/t2v_scooter_sunset.json \
        [--api-base http://127.0.0.1:8188] [--out-dir ./run-output] \
        [--timeout 3600] [--poll-interval 5]

Writes <out-dir>/result.json with prompt_id, status, wall-clock seconds,
outputs and (on failure) the execution error messages. Exit code 0 only when
the prompt completed successfully.
"""
import argparse
import json
import os
import sys
import time
import urllib.request


def post_json(url, payload, timeout=30):
    req = urllib.request.Request(
        url,
        data=json.dumps(payload).encode(),
        headers={"Content-Type": "application/json"},
    )
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return json.load(r)


def get_json(url, timeout=15):
    with urllib.request.urlopen(url, timeout=timeout) as r:
        return json.load(r)


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--workflow", required=True, help="API-format workflow JSON")
    ap.add_argument("--api-base", default=os.environ.get("COMFY_API_BASE", "http://127.0.0.1:8188"))
    ap.add_argument("--out-dir", default="./run-output")
    ap.add_argument("--timeout", type=int, default=3600, help="max wait seconds")
    ap.add_argument("--poll-interval", type=int, default=5)
    args = ap.parse_args()

    os.makedirs(args.out_dir, exist_ok=True)
    result_path = os.path.join(args.out_dir, "result.json")

    with open(args.workflow) as f:
        workflow = json.load(f)

    t0 = time.time()
    try:
        resp = post_json(args.api_base + "/prompt", {"prompt": workflow})
    except Exception as e:
        with open(result_path, "w") as f:
            json.dump({"status": "submit_failed", "error": str(e)[:1000]}, f, indent=1)
        raise

    pid = resp["prompt_id"]
    print("prompt_id", pid, flush=True)
    result = {"prompt_id": pid}

    while True:
        time.sleep(args.poll_interval)
        try:
            history = get_json(args.api_base + "/history/" + pid)
        except Exception:
            # Transient read failure: treat as "not finished yet". Fall through
            # so the timeout check below still runs; a continue here would skip
            # it and keep polling forever while the server is unreachable.
            history = {}
        if pid in history:
            entry = history[pid]
            st = entry.get("status", {})
            result["status"] = st.get("status_str")
            result["completed"] = st.get("completed")
            result["outputs"] = entry.get("outputs", {})
            result["wall_sec"] = round(time.time() - t0, 1)
            msgs = [m for m in st.get("messages", [])
                    if m[0] in ("execution_error", "execution_interrupted")]
            if msgs:
                result["errors"] = str(msgs)[:3000]
            break
        if time.time() - t0 > args.timeout:
            result["status"] = "timeout"
            result["wall_sec"] = round(time.time() - t0, 1)
            break

    with open(result_path, "w") as f:
        json.dump(result, f, indent=1)
    print(json.dumps(result)[:1200], flush=True)
    return 0 if result.get("status") == "success" else 1


if __name__ == "__main__":
    sys.exit(main())
