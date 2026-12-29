"""Private runner helper. Only aggregate evidence may leave the runner.
Commands: plan (metadata -> private shard plan), extract (verify + extract),
merge (public numeric shard results -> aggregate). No raw IDs in output.
"""
import argparse, hashlib, json, pathlib, re, stat, zipfile
from collections import defaultdict

PIN = "9246c28e0ae3a8432e97e87debaff7c020640b535fbf543cfb6ab1e3536f3009"
COUNT, SHARDS = 74, 16
def read(p): return json.loads(pathlib.Path(p).read_text())
def write(p, data):
    pathlib.Path(p).write_text(json.dumps(data, sort_keys=True, indent=2)+"\n")
def sha(p): return hashlib.sha256(pathlib.Path(p).read_bytes()).hexdigest()

def plan(meta, shard, out):
    pages=read(meta)
    assets=[x for p in pages for x in p]
    rows=sorted([[x["name"],x["id"],x["size"],x["digest"]] for x in assets])
    assert len(rows)==COUNT*2 and hashlib.sha256(json.dumps(rows,separators=(",",":")).encode()).hexdigest()==PIN, "vault snapshot differs"
    by={r[0]:r for r in rows}
    zips=[r for r in rows if re.fullmatch(r"pv3-[0-9]{8}T[0-9]{6}Z-[0-9a-f]{8}\.zip",r[0])]
    assert len(zips)==COUNT and all(r[0]+".sha256" in by for r in zips)
    # Largest archive is split across 8 case partitions so one runner does
    # not dominate. All other windows remain intact. Greedy balanced weights.
    largest=max(zips,key=lambda r:r[2])[0]
    units=[]
    for i,row in enumerate(zips):
        parts=8 if row[0]==largest else 1
        for part in range(parts):
            units.append(dict(ordinal=i,archive=row,checksum=by[row[0]+".sha256"],part=part,parts=parts))
    bins=[[] for _ in range(SHARDS)]
    weights=[0]*SHARDS
    for u in sorted(units,key=lambda u:(-u["archive"][2]/u["parts"],u["ordinal"],u["part"])):
        idx=min(range(SHARDS),key=lambda i:(weights[i],i))
        bins[idx].append(u);weights[idx]+=u["archive"][2]/u["parts"]
    assert 0<=shard<SHARDS
    write(out,dict(pin=PIN,shard=shard,units=bins[shard]))

def extract(plan_file, zips, raw):
    p=read(plan_file);raw=pathlib.Path(raw);zips=pathlib.Path(zips); raw.mkdir(mode=0o700,exist_ok=True)
    for u in p["units"]:
        name,_,size,digest=u["archive"]; checksum,_,csize,cdigest=u["checksum"]
        zp=zips/name; cp=zips/checksum
        assert zp.stat().st_size==size and cp.stat().st_size==csize
        assert "sha256:"+sha(zp)==digest and "sha256:"+sha(cp)==cdigest
        expected=cp.read_text().strip().split()
        assert len(expected)==2 and expected[0]==sha(zp) and pathlib.Path(expected[1].lstrip("*")).name==name
        dest=raw/name[:-4]
        if not dest.exists():
            with zipfile.ZipFile(zp) as z:
                for member in z.infolist():
                    pth=pathlib.PurePosixPath(member.filename)
                    assert not pth.is_absolute() and ".." not in pth.parts and pth.parts[0]==dest.name
                    assert not stat.S_ISLNK(member.external_attr>>16)
                z.extractall(raw)
        assert (dest/"manifest.json").is_file()
        u["directory"]=str(dest)
    write(plan_file,p)

def add_map(a,b):
    for k,v in b.items():
        if isinstance(v,dict): add_map(a.setdefault(k,{}),v)
        elif isinstance(v,int) and not isinstance(v,bool): a[k]=a.get(k,0)+v
        else: raise ValueError("unexpected aggregate field")
def merge(scope,root,out):
    files=list(pathlib.Path(root).rglob("shard-*.json"));assert len(files)==SHARDS, "missing shard result"
    results=[read(f) for f in files]
    assert {r["shard"] for r in results}==set(range(SHARDS))
    assert all(r["scope"]==scope and r["pin"]==PIN and r["networkAttempts"]==0 for r in results)
    assert len({r["sourceDigest"] for r in results})==1
    parts=defaultdict(list); totals={}; families={}; variants={}; diagnostics={}; transitions={}
    for r in results:
        for u in r["units"]: parts[u["ordinal"]].append((u["part"],u["parts"]))
        add_map(totals,r["counts"]);add_map(families,r["families"]);add_map(variants,r["variants"])
        add_map(diagnostics,r["diagnostics"]);add_map(transitions,r["transitions"])
    assert set(parts)==set(range(COUNT))
    for p in parts.values():
        n=p[0][1]; assert sorted(p)==[(i,n) for i in range(n)]
    result=dict(scope=scope,evidenceClass="COUNTERFACTUAL_OF_LIVE_PASSIVE",notReleaseEvidence=True,
        independentRides=0,archives=COUNT,verifiedPartitions=sum(map(len,parts.values())),pin=PIN,
        sourceDigest=results[0]["sourceDigest"],counts=totals,families=families,variants=variants,
        diagnostics=diagnostics,transitions=transitions)
    stock={k:v["stock"] for k,v in families.items()}
    checks={"base_cases":totals["bases"]==148588,"with_snapshots":totals["withSnapshots"]==59,
            "reappearance":all(stock["reappearance"][k]==v for k,v in {"applicable":219550,"qualified":144299,"wrong":2}.items()),
            "delayed_movement":all(stock["delayed_movement"][k]==v for k,v in {"applicable":260646,"qualified":254492,"wrong":6}.items())}
    if scope=="full":
        sums=defaultdict(int)
        for f in stock.values():
            for k,v in f.items(): sums[k]+=v
        checks.update({"families":len(stock)==33,"all_applicable":sums["applicable"]==6481715,
          "all_qualified":sums["qualified"]==5315180,"all_correct":sums["correct"]==2186354,
          "all_abstain":sums["abstain"]==1976074,"all_wrong":sums["wrong"]==182,
          "late_appearance":stock["late_appearance"]["wrong"]==174})
    result["baselineChecks"]=checks
    write(out,result)
    print(json.dumps({"archives":COUNT,"counts":totals,"baselineChecks":checks,"families":{k:families[k] for k in ("reappearance","delayed_movement")}},sort_keys=True))
    if not all(checks.values()): raise SystemExit("baseline mismatch; not a verified comparison")

if __name__=="__main__":
    p=argparse.ArgumentParser(); sp=p.add_subparsers(dest="cmd",required=True)
    a=sp.add_parser("plan");a.add_argument("meta");a.add_argument("shard",type=int);a.add_argument("out")
    a=sp.add_parser("extract");a.add_argument("plan");a.add_argument("zips");a.add_argument("raw")
    a=sp.add_parser("merge");a.add_argument("scope",choices=["focused","full"]);a.add_argument("root");a.add_argument("out")
    p=p.parse_args()
    if p.cmd=="plan":plan(p.meta,p.shard,p.out)
    elif p.cmd=="extract":extract(p.plan,p.zips,p.raw)
    else:merge(p.scope,p.root,p.out)
