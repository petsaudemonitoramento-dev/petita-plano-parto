#!/usr/bin/env python3
"""Byte-level invariant requested for the canonical questionnaire."""
import hashlib
import json
from pathlib import Path

path = Path(__file__).resolve().parents[1] / "assets/data/birth_plan_flow.json"
raw = path.read_bytes()
expected = "9dbc0ceebb6b507df1c5d15a812ddbb689fe2935e4ba8c8e9637f8de0d4678dd"
# Explicitly authorized replacement: no other bundled questionnaire bytes
# may change. Dynamic published instruments use separately versioned records.
old = "Analgesia medicamentosa, se indicada e disponível".encode("utf-8")
new = "Analgesia medicamentosa (peridural), se indicada e disponível".encode("utf-8")
if raw.count(new) != 1 or hashlib.sha256(raw.replace(new, old, 1)).hexdigest() != expected:
    raise SystemExit("Canonical questionnaire differs beyond authorized peridural wording.")
questions = json.loads(raw)
if len(questions) != 31 or len({q['id'] for q in questions}) != 31:
    raise SystemExit("Expected 31 unique canonical questions.")
print("31 canonical questions: exact authorized peridural change; remaining bytes preserved.")
