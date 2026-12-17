"""Generate the embedded Enterprise ATT&CK catalogue from a checked-out attack-stix-data tree."""
import json
import sys
from pathlib import Path

root = Path(sys.argv[1])
objects = json.loads((root / "enterprise-attack/enterprise-attack.json").read_text())["objects"]
active = [o for o in objects if not o.get("revoked") and not o.get("x_mitre_deprecated")]
matrix = next(o for o in active if o["type"] == "x-mitre-matrix")
lookup = {o["id"]: o for o in active if o["type"] == "x-mitre-tactic"}
tactics = [lookup[k] for k in matrix["tactic_refs"]]
names = {o["x_mitre_shortname"]: o["name"] for o in tactics}
techniques = {}
for obj in active:
    if obj["type"] != "attack-pattern":
        continue
    key = next(x["external_id"] for x in obj["external_references"] if x["source_name"] == "mitre-attack")
    phases = [p["phase_name"] for p in obj["kill_chain_phases"] if p["phase_name"] in names]
    techniques[key] = {"name": obj["name"], "tactics": phases}
data = {"version": next(o["x_mitre_version"] for o in active if o["type"] == "x-mitre-collection"),
        "license": (root / "LICENSE.txt").read_text(), "tactics": names, "techniques": dict(sorted(techniques.items()))}
Path("panel/web/vendor/attack.json").write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n")
