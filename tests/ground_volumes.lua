local D=require("orange.discharge")
local S=require("orange.storm_guard")
local C=require("orange.combat")
local function point(x,y,z)return {x=x,y=y,z=z} end
local function frame(x,y,z,dt)
    return {quest_id=450,target_found=true,target_legendary=2,target_unique_index=2,
        player_position=point(0,0,0),target_position=point(0,0,12),bearing_deg=0,facing_bearing_deg=0,
        motion_id=128,motion_bank_id=2,action_frame=78,ground_uid=2,target_profile="rey_dau",
        weapon_type=0,move_action_enabled=true,stamina_ratio=1,health_ratio=1,drawn=true,mounted=false,
        ground_events={{at=10+dt,id=16,x=x,y=y,z=z,radius=3}},
        hurt_pose={at=10,hunter_source="live",velocity={0,0,0},hunter={{0,1.5,0,0,.9,0,.27,1},{0,.25,0,0,.60,0,.27,1}}}}
end
local high=frame(0,5.5,0,.46)
assert(not D.route({},high,10),"overhead sphere")
local close=frame(0,.4,3.13,.67)
local hit=D.route({},close,10)
assert(hit and hit.source=="volume" and hit.margin<0 and hit.clear and hit.sector==4)
local c=C.new()
local q=frame(0,.4,1.86,.12)
D.route(c,q,10)
S.observe(c,q,10,"cTurningBite","cAttackToWalk")
local i=S.guard(c,q,10,"cAttackToWalk",.075,false)
assert(i and i.storm_guard and i.action=="guard" and q.storm.source=="point")
local e=frame(0,.4,3.99,.23)
assert(not D.route({},e,10))
e.hurt_pose.velocity={0,0,6.5}
assert(D.route({},e,10).drift<0,"hunter about to run into static sphere")
e.hurt_pose.hunter[1][8]=0
assert(not D.pose(e,10))
e.hurt_pose.hunter[1][8]=1
assert(not D.pose(e,10.084))
local p=frame(1.6,.4,0,.36)
p.ground_events[2]={at=10.43,id=29,x=-2.15,y=.3,z=0,radius=2}
local both=D.route({},p,10)
assert(both and both.fields==2 and not both.clear)
local a=frame(0,.4,2,.4)
a.ground_events=nil
a.ground_diag={spawn=true,last_ready=9.95}
a.motion_id,a.action_frame,a.distance=128,27,8
S.observe({},a,10,"cTurningBite","cMove")
assert(not a.storm,"do not invent an area from timing while real points are observed")
a.ground_status,a.ground_diag=a.ground_diag,nil
S.observe({},a,10,"cTurningBite","cMove")
assert(not a.storm,"lean samples retain the current field clock")
a.ground_diag={spawn=false,last_ready=7}
S.observe({},a,10,"cTurningBite","cMove")
assert(not a.storm,"stale diagnostics cannot replace the current field clock")
a.ground_diag=nil
a.storm={source="timing",lead=.1,at=10.1,last=10.1}
assert(not S.guard({storm={}},a,10,"cMove",.08,false))
print("Ground spheres: height, capsule edge, drift into pulse, competing fields and measured guard passed")
