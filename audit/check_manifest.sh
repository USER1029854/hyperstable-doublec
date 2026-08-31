#!/bin/bash
# Verifies every file referenced by the manifest exists and is non-empty,
# and counts deployment-behaviour claims resting on `reference` evidence (must be 0).
cd "$(dirname "$0")/.." || exit 1
python3 - <<'PY'
import json,os,sys
m=json.load(open('audit/manifest.json'))
missing=[];empty=[];ref=0;n=0
for tag,c in m["claims"].items():
    if c.get("tag")=="reference": ref+=1
    for f in c.get("files",[]):
        n+=1
        if not os.path.exists(f): missing.append((tag,f))
        elif os.path.getsize(f)==0: empty.append((tag,f))
print(f"claims: {len(m['claims'])}   files referenced: {n}")
print(f"missing: {len(missing)}"); [print("   MISSING",t,f) for t,f in missing]
print(f"empty:   {len(empty)}");   [print("   EMPTY  ",t,f) for t,f in empty]
print(f"deployment-behaviour claims resting on 'reference' evidence: {ref}  (must be 0)")
sys.exit(1 if (missing or empty or ref) else 0)
PY
