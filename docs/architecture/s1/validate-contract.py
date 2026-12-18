"""S1 design checks only: JSON Schema and envelope-level semantic negatives.
No network, database, authentication, or production data. Requires jsonschema.
"""
import copy
import json
from pathlib import Path
from jsonschema import Draft202012Validator, FormatChecker

schema = json.loads(Path(__file__).with_name("import-envelope.schema.json").read_text())
Draft202012Validator.check_schema(schema)
validator = Draft202012Validator(schema, format_checker=FormatChecker())
valid = {
    "schema_version": "1.0", "competition_id": "synthetic",
    "batch_id": "00000000-0000-4000-8000-000000000001",
    "adapter": {"id": "xlsx.row_assignments", "version": "1.0.0"},
    "source_documents": [{"local_id": "doc1", "media_type": "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", "sha256": "a"*64, "source_type": "OFFICIAL_ASSIGNMENTS"}],
    "declared_scope": {"dates": ["2027-06-10"], "entity_kinds": ["assignment"]},
    "coverage_mode": "PATCH", "base_revision": 12,
    "candidates": [{"candidate_id": "a1", "entity_kind": "assignment", "proposed_action": "UPSERT",
        "identity": {"target_external_key": "MS-QF-01", "issuer": "demo"},
        "fields": {"official": {"op": "ASSERT", "value": {"raw_name": "Example Official", "association": "AAA"}}},
        "evidence": {"identity": [{"document": "doc1", "sheet": "Assignments", "range": "A8:C8"}],
                     "official": [{"document": "doc1", "sheet": "Assignments", "range": "D8:E8"}]}}],
    "coverage": {"observed": 1, "emitted": 1, "ignored": 0, "unresolved": 0,
        "sections": [{"document": "doc1", "section": "Assignments", "observed": 1, "emitted": 1, "ignored": 0, "unresolved": 0}]}
}

def check(doc):
    validator.validate(doc)
    sources = [x["local_id"] for x in doc["source_documents"]]
    ids = [x["candidate_id"] for x in doc["candidates"]]
    assert len(sources) == len(set(sources)), "duplicate source"
    assert len(ids) == len(set(ids)), "duplicate candidate"
    permitted = set(doc["declared_scope"]["entity_kinds"])
    for c in doc["candidates"]:
        assert c["entity_kind"] in permitted, "outside asserted entity scope"
        assert set(c["evidence"]) == set(c["fields"]) | {"identity"}, "missing or stray evidence"
        for locs in c["evidence"].values():
            for loc in locs:
                assert loc["document"] in sources, "unknown source locator"
    for issue in doc.get("issues", []):
        assert "candidate_id" not in issue or issue["candidate_id"] in ids, "unknown issue candidate"
    cov = doc["coverage"]
    keys = ("emitted", "ignored", "unresolved")
    assert cov["observed"] == sum(cov[k] for k in keys), "unaccounted source blocks"
    if "sections" in cov:
        sections = cov["sections"]
        pairs = [(x["document"], x["section"]) for x in sections]
        assert len(pairs) == len(set(pairs)), "duplicate section"
        for x in sections:
            assert x["document"] in sources and x["observed"] == sum(x[k] for k in keys), "bad section"
        for k in ("observed", *keys):
            assert cov[k] == sum(x[k] for x in sections), "section total mismatch"
    # emitted counts source blocks, not candidate records: one-to-many allowed.
    # SNAPSHOT source authority/completeness, typed per-kind fields, evidence bytes,
    # user identity, coverage truthfulness and all relational constraints are S2/S3 gates.

def run():
    check(valid)
    cases = {
        "bad major": lambda d: d.update(schema_version="2.0"),
        "invalid hash": lambda d: d["source_documents"][0].update(sha256="x"),
        "forged actor": lambda d: d.update(actor_id="admin"),
        "invalid date": lambda d: d["declared_scope"].update(dates=["2027-02-30"]),
        "both scope modes": lambda d: d["declared_scope"].update(all_dates=True),
        "null assertion": lambda d: d["candidates"][0]["fields"]["official"].update(value=None),
        "clear without reason": lambda d: d["candidates"][0]["fields"].update(official={"op":"CLEAR"}),
        "duplicate local ID": lambda d: d["source_documents"].append(copy.deepcopy(d["source_documents"][0])),
        "duplicate candidate": lambda d: d["candidates"].append(copy.deepcopy(d["candidates"][0])),
        "outside scope": lambda d: d["candidates"][0].update(entity_kind="contest"),
        "missing evidence": lambda d: d["candidates"][0]["evidence"].pop("official"),
        "unknown document": lambda d: d["candidates"][0]["evidence"]["official"][0].update(document="doc2"),
        "mixed locator": lambda d: d["candidates"][0]["evidence"]["official"][0].update(pointer="/a"),
        "coverage gap": lambda d: d["coverage"].update(observed=2),
        "section mismatch": lambda d: d["coverage"]["sections"][0].update(observed=2,emitted=2),
        "approval injection": lambda d: d["candidates"][0].update(approval_id="fake")
    }
    from jsonschema.exceptions import ValidationError
    for name, change in cases.items():
        doc = copy.deepcopy(valid)
        change(doc)
        try:
            check(doc)
        except (AssertionError, ValidationError):
            print("PASS reject:", name)
        else:
            raise AssertionError("unexpected acceptance: " + name)
    print(f"PASS {1 + len(cases)}/{1 + len(cases)} (1 valid, {len(cases)} invalid; transport only)")
if __name__ == "__main__":
    run()
