#!/bin/bash
# fetch verified source for an address on HyperEVM (chainid 999) via Etherscan V2
EK=${ETHERSCAN_API_KEY:-R6PYYNEX4CNFAXX4YX3K8W4NXSBGGG4QGJ}
ADDR=$1
OUT=audit/evidence/deployment/$ADDR
mkdir -p "$OUT"
curl -sS --max-time 60 "https://api.etherscan.io/v2/api?chainid=999&module=contract&action=getsourcecode&address=$ADDR&apikey=$EK" -o "$OUT/getsourcecode.json"
python3 - "$ADDR" <<'PY'
import json,sys,os,re
addr=sys.argv[1]
out=f"audit/evidence/deployment/{addr}"
d=json.load(open(f"{out}/getsourcecode.json"))
if d.get("status")!="1":
    print(f"{addr}: FETCH FAIL {d.get('result')}"); sys.exit(0)
r=d["result"][0]
name=r["ContractName"]; sc=r["SourceCode"]
meta={k:r[k] for k in ("ContractName","CompilerVersion","OptimizationUsed","Runs","EVMVersion","Proxy","Implementation","ConstructorArguments")}
json.dump(meta,open(f"{out}/meta.json","w"),indent=1)
os.makedirs(f"{out}/src",exist_ok=True)
if sc.startswith("{{"):
    j=json.loads(sc[1:-1])
    files=j["sources"]
elif sc.startswith("{"):
    try:
        j=json.loads(sc); files=j.get("sources",j)
    except Exception:
        files={f"{name}.sol":{"content":sc}}
else:
    files={f"{name}.sol":{"content":sc}}
n=0
for path,v in files.items():
    content=v["content"] if isinstance(v,dict) else v
    p=os.path.join(f"{out}/src",path.replace("..","_"))
    os.makedirs(os.path.dirname(p),exist_ok=True)
    open(p,"w").write(content); n+=1
print(f"{addr}: {name} solc={r['CompilerVersion']} proxy={r['Proxy']} files={n}")
PY
