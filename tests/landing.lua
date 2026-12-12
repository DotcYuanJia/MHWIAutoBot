local model=require("orange.rey_paths")
local Landing=require("orange.landing")
local Candidates=require("orange.combat_candidates")
assert(model.width==22 and model["cBladeGlideFromGlide/2/26/0/26"].root[3]>=3)
-- The root and camera lie on +X. Movement toward -X crosses the
-- player with +Z clearance, so the safer strafing direction is -Z.
local o={quest_id=450,weapon_type=0,drawn=false,target_found=true,target_unique_index=9,
    target_profile="rey_dau",motion_bank_id=2,motion_id=9000,action_frame=2,
    action_name="app.Em0156_00Action.cMock",player_position={x=0,z=0},target_position={x=5,z=0},
    head_position={x=8,z=0},head_age=0,bearing_deg=0,facing_bearing_deg=0,
    aim_kind="head",aim_height=0,aim_distance=4,aim_age=0,aim_bearing_deg=0,aim_candidate_uid=9,
    aim_candidates={{kind="head",height=0,distance=4,bearing_deg=0},
        {kind="left_foot",height=0,distance=3,bearing_deg=2}}}
model["cMock/2/9000/0/26"]={root={-5,2,9}}
model["cMock/2/9000/0/62"]={head={3,0,3},left_foot={0,.5,5}}
local old,new,trace=Candidates.compare(o,"cRun")
assert(old.kind=="head" and new.kind=="left_foot" and trace.reranked)
assert(trace.prediction.n==5 and trace.prediction.seconds==.62)
assert(Landing.cross(o)<-60 and o.glide_path.along>0)
model["cMock/2/9000/0/26"].root={3,1,8}
assert(not Landing.cross(o),"outgoing pass")
o.head_age=.3
assert(not Landing.read(o,62))
o.head_age,o.enemy_intent=.01,{change_requested=true}
assert(not Landing.read(o,62))
o.enemy_intent=nil
o.aim_candidates[2].distance=8
old,new,trace=Candidates.compare(o,"cRun")
assert(new.kind=="head" and not trace.reranked,"never invent reach for predicted point")
o.motion_id=9001
assert(not Landing.read(o,62))
local s={bearing_deg=18,reachable=true,prediction={seconds=.62,n=3,travel=1.2,gap=4,bearing=37,change=19}}
assert(Landing.draw_angle(s)==37)
s.prediction.change=44
assert(not Landing.draw_angle(s))
print("Landing: real model, measured alternate, freshness, heading, gliding direction passed")
o.motion_id,o.mounted,o.drawn=9000,false,false
model["cMock/2/9000/0/62"].head={-1,2,3}
local part={forward=8,lateral=0,relative=0,bearing_deg=0,kind="head",limit=5.95,reachable=false}
local lead=Landing.approach(o,part)
assert(lead>0 and lead<=16 and o.approach_prediction.n==3)
part.reachable=true
assert(not Landing.approach(o,part))
part.reachable=false
o.body_attack_shapes=2
assert(not Landing.approach(o,part))
