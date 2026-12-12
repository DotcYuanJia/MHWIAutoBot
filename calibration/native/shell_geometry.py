"""Read all 18 Rey projectile request bindings from the local RCOL pair.

Pass the two local em0156_00_shell_attack.rcol variants exported by
ReWildTool. The reader rejects another layout, ID, label or shape type.
"""
import argparse
import hashlib
import json
from pathlib import Path
import struct
import math

EXPECTED={0:("RAILGUN",3),1:("RAILGUN_IMPACT",1),2:("STUNGUN",1),3:("PETIT_RAILGUN",3),
          4:("BindVoice",1),5:("RAILGUN_MIDDLE",3),6:("SPARK",1),7:("RAILGUN_BACKIMPACT",3),
          8:("STUNGUN_S",1),9:("LAND_SPARK",1),10:("PETIT_RAILGUN_GRAPPLING",3),
          11:("RAILGUN_BACK",3),12:("HIGH_SPARK",1),13:("SHORT_RANGE_RAILGUN",3),
          14:("SHORT_RANGE_RAILGUN_IMPACT",1),15:("SPARK_KING",1),
          16:("PETIT_RAILGUN_GRAPPLING_ONLY_PL",3),17:("RAILGUN_MIDDLE_GRAPPLE",3)}


def read(blob):
    def at(fmt,pos):
        if pos<0 or pos+struct.calcsize("<"+fmt)>len(blob):raise ValueError("RCOL bounds")
        return struct.unpack_from("<"+fmt,blob,pos)
    if at("4s4I",0)!=(b"RCOL",13,21,29,18):raise ValueError("unexpected Rey RCOL header")
    groups,end_shapes,requests,strings=at("4Q",48)
    shapes=groups+80*13
    if not (shapes+160*16==end_shapes and end_shapes<requests and requests+48*18<=strings<len(blob)):
        raise ValueError("unexpected Rey RCOL offsets")
    result={}
    for idx,(key,kind) in EXPECTED.items():
        req=at("12I",requests+idx*48)
        if req[0]!=idx or req[5]!=idx or req[1]>=13 or not strings<=req[8]<len(blob):
            raise ValueError("request or group identity")
        name=blob[req[8]:].decode("utf-16-le","strict").split("\0",1)[0]
        if name!=key:raise ValueError("request name mismatch")
        group=at("20I",groups+req[1]*80)
        shape=group[10]
        count=4 if idx==7 else 1
        if group[7]!=count or not shapes<=shape<=end_shapes-160*count or (shape-shapes)%160:
            raise ValueError("unexpected shape group")
        items=[]
        for slot in range(count):
            position=shape+160*slot
            if at("I",position+44)[0]!=kind:raise ValueError("shape type")
            values=at("9f",position+80)
            r=values[3 if kind==1 else 8]
            if not 0<r<30 or not all(math.isfinite(x) for x in values):raise ValueError("shape data")
            item=dict(a=[round(x,4) for x in values[:3]],radius=round(r,4))
            if kind==3:item["b"]=[round(x,4) for x in values[4:7]]
            items.append(item)
        entry=dict(name=name,group=req[1],shape="sphere" if kind==1 else "capsule",local_shapes=items)
        if count==1:entry["radius"]=items[0]["radius"]
        result[str(idx)]=entry
    return result


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("paths",nargs="+",type=Path)
    p.add_argument("--schema",type=Path,help="Local rszmhwilds.json for the .38 parameter block")
    args=p.parse_args()
    result={}
    inputs={}
    params={}
    for path in args.paths:
        raw=path.read_bytes()
        item=read(raw)
        if result and result!=item:raise ValueError("RCOL variants disagree")
        result=item
        inputs[path.name]=hashlib.sha256(raw).hexdigest()
        if args.schema and path.suffix==".38":
            if __package__:
                from .rey_body_geometry import read_params
            else:
                from rey_body_geometry import read_params
            rows=read_params(raw,args.schema,expected_counts=(39,239))
            requests=struct.unpack_from("<Q",raw,64)[0]
            for idx in EXPECTED:
                a=rows[struct.unpack_from("<I",raw,requests+48*idx+8)[0]]
                if a.get("RequestSetIndex")!=idx or a["class"]!="app.col_user_data.AttackParamEm":
                    raise ValueError("shell attack identity")
                params[str(idx)]={k:a[k] for k in ("_GuardType","_VersusGuardPower","_IsTechGuardBreak","_IsParryBreak")}
    if args.schema and len(params)!=len(EXPECTED):raise ValueError("require a .38 file with schema")
    print(json.dumps(dict(sha256=inputs,requests=result,params=params),indent=2))


if __name__=="__main__":main()
