"""Validates an envelope against the S1 transport schema and the semantic
checks that accompany it. Reuses the checker written for the design phase
rather than restating its rules, so the envelope is judged by the contract and
not by the code that produced it.

    python3 tools/csdm/validate-envelope.py envelope.json
"""
import json
import sys
import importlib.util
from pathlib import Path

root = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("contract", root / "docs/architecture/s1/validate-contract.py")
contract = importlib.util.module_from_spec(spec)
spec.loader.exec_module(contract)          # defines the validator and check(); run() is guarded

paths = [Path(p) for p in sys.argv[1:]]
if not paths:
    print("usage: validate-envelope.py <envelope.json> […]")
    raise SystemExit(2)

bad = 0
for p in paths:
    doc = json.loads(p.read_text())
    try:
        contract.check(doc)
    except Exception as e:
        bad += 1
        print(f"REJECT {p.name}: {type(e).__name__}: {str(e).splitlines()[0][:160]}")
    else:
        print(f"PASS   {p.name}: {len(doc['candidates'])} candidates, "
              f"coverage {doc['coverage']['observed']} observed / {doc['coverage']['unresolved']} unread")
raise SystemExit(1 if bad else 0)
