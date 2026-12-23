#!/usr/bin/env python3
"""Copy key names from the CPA policy plugin to the CPA Key Billing plugin.

Keys are managed in one place: the cpa-key-policy panel.  The billing plugin
only counts usage, but it keeps its own copy of each key's name (label), and
that copy is empty for new keys.  This script makes the billing label equal to
the policy name.  It is an admin tool: it needs the CPA management key.

It only changes labels.  It never touches keys, models or limits, and it does
not delete anything.  By default it only shows what would change; pass --apply
to write.  It is safe to run again at any time.
"""

from __future__ import annotations

import argparse
import getpass
import json
import os
import sys
import urllib.error
import urllib.request

DEFAULT_URL = "https://cpa.2brain.pro"
POLICY = "/v0/management/plugins/cpa-key-policy"
BILLING = "/v0/management/plugins/cpa-key-billing"


def api(method: str, url: str, token: str, payload: dict | None = None) -> dict:
    request = urllib.request.Request(
        url,
        data=None if payload is None else json.dumps(payload).encode(),
        method=method,
        headers={"Authorization": f"Bearer {token}", "Content-Type": "application/json"},
    )
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            return json.load(response)
    except urllib.error.HTTPError as error:
        sys.exit(f"{method} {url}: HTTP {error.code}")
    except urllib.error.URLError as error:
        sys.exit(f"{method} {url}: {error.reason}")


def management_token(path: str | None) -> str:
    if path:
        with open(path, encoding="utf-8") as handle:
            token = handle.read().strip()
    else:
        token = os.environ.get("CPA_MANAGEMENT_KEY", "").strip()
        if not token and sys.stdin.isatty():
            token = getpass.getpass("CPA management key: ").strip()
    if not token:
        sys.exit("Нужен management key CPA: CPA_MANAGEMENT_KEY или --management-key-file.")
    return token


def billing_previews(policy_key: dict) -> set[str]:
    """Masks under which billing may know this policy key.

    Old keys (sk-clb-...) keep the policy mask.  Newer keys are shown by the
    first 6 and last 4 characters of the policy id.
    """
    ident = str(policy_key.get("id", ""))
    masks = {str(policy_key.get("key_preview", ""))}
    if len(ident) > 10:
        masks.add(f"{ident[:6]}…{ident[-4:]}")
    masks.discard("")
    return masks


def plan(policy_keys: list[dict], billing_keys: list[dict]) -> tuple[list, list, list]:
    """Return (changes, policy keys missing in billing, billing keys missing in policy)."""
    by_mask: dict[str, list[dict]] = {}
    for row in billing_keys:
        by_mask.setdefault(row["preview"], []).append(row)
    candidates = [
        (key, [r for mask in billing_previews(key) for r in by_mask.get(mask, [])])
        for key in policy_keys
    ]
    claims: dict[str, int] = {}  # billing scope -> number of policy keys that could own it
    for _, rows in candidates:
        for scope in {r["scope"] for r in rows}:
            claims[scope] = claims.get(scope, 0) + 1
    changes, missing, matched = [], [], set()
    for key, rows in candidates:
        # none yet (no traffic) or ambiguous in either direction: do not guess
        if len(rows) != 1 or claims[rows[0]["scope"]] != 1:
            missing.append(key)
            continue
        matched.add(rows[0]["scope"])
        if rows[0].get("label", "") != key["name"]:  # a new row has no "label" field at all
            changes.append((rows[0], key["name"]))
    extra = [r for r in billing_keys if r["scope"] not in matched]
    return changes, missing, extra


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--url", default=os.environ.get("CPA_MANAGEMENT_URL", DEFAULT_URL))
    parser.add_argument("--management-key-file", help="Файл с management key")
    parser.add_argument("--apply", action="store_true", help="Записать подписи (по умолчанию только показать)")
    parser.add_argument("--quiet", action="store_true", help="Печатать только изменения (для запуска по таймеру)")
    args = parser.parse_args()
    token = management_token(args.management_key_file)
    base = args.url.rstrip("/")

    policy_keys = api("GET", base + POLICY + "/keys", token).get("keys") or []
    billing_keys = api("GET", base + BILLING + "/keys", token).get("keys") or []
    changes, missing, extra = plan(policy_keys, billing_keys)

    for row, name in changes:
        print(f"{'ПОДПИСЬ' if args.apply else 'изменить'}: {row['preview']}  {row.get('label', '')!r} -> {name!r}")
        if args.apply:
            api("POST", base + BILLING + "/keys/label", token, {"scope": row["scope"], "label": name})
    if not args.quiet:
        for key in missing:
            print(f"нет в биллинге (ещё не было запросов или маска не совпала): {key['name']}")
        for row in extra:
            origin = "в config.yaml" if row.get("in_config") else "нет в политиках"
            print(f"только в биллинге ({origin}): {row['preview']}  {row.get('label', '')!r}")
        print(f"{len(changes)} подписей к изменению" + ("" if args.apply else " (режим просмотра, добавьте --apply)"))
    return 0


if __name__ == "__main__":
    sys.exit(main())
