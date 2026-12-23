#!/usr/bin/env python3
"""Test the matching logic of scripts/sync-cpa-key-labels.py (no network)."""

import importlib.util
import os

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
spec = importlib.util.spec_from_file_location("labels", os.path.join(REPO, "scripts", "sync-cpa-key-labels.py"))
labels = importlib.util.module_from_spec(spec)
spec.loader.exec_module(labels)

HASH = "91e644578797a5220bc28c89f3debdde29dbbb59"
policy = [
    {"id": HASH, "name": "[P4]a.chernyshova", "key_preview": "cpa_Zl6...29Z2Y"},  # new key: matched by id
    {"id": "cdx-1", "name": "[P4]k.nedelina", "key_preview": "sk-clb-7DYEG0qm…"},  # old key: matched by mask
    {"id": "cdx-2", "name": "[P4]fresh", "key_preview": "sk-clb-new…"},  # no traffic yet
    {"id": "cdx-3", "name": "Ambiguous", "key_preview": "sk-clb-dup…"},  # two billing rows: do not guess
]
billing = [
    {"scope": "a", "preview": "91e644…bb59", "label": "", "in_config": False},
    {"scope": "b", "preview": "sk-clb-7DYEG0qm…", "label": "[P4]k.nedelina", "in_config": False},  # already right
    {"scope": "c", "preview": "sk-clb-dup…", "label": "", "in_config": False},
    {"scope": "d", "preview": "sk-clb-dup…", "label": "", "in_config": False},
    {"scope": "e", "preview": "cpa-Zf…UY1g", "label": "Yan_client-key", "in_config": True},
    {"scope": "f", "preview": "cdx-aa…bb12"},  # brand-new row: the API sends no "label" field
]
policy.append({"id": "cdx-aaaaaa-bb12", "name": "Fresh-key", "key_preview": "cpa_xx...yy"})

changes, missing, extra = labels.plan(policy, billing)
assert [(row["scope"], name) for row, name in changes] == [("a", "[P4]a.chernyshova"), ("f", "Fresh-key")], changes
assert [key["name"] for key in missing] == ["[P4]fresh", "Ambiguous"], missing
assert [row["scope"] for row in extra] == ["c", "d", "e"], extra
print("ok")

# Two policy keys share a mask but only one billing row exists: the row is ambiguous for both.
shared = [
    {"id": "cdx-1", "name": "Alice", "key_preview": "sk-clb-same…"},
    {"id": "cdx-2", "name": "Bob", "key_preview": "sk-clb-same…"},
]
one_row = [{"scope": "x", "preview": "sk-clb-same…", "label": "Alice", "in_config": False}]
changes, missing, extra = labels.plan(shared, one_row)
assert changes == [] and len(missing) == 2, (changes, missing)
