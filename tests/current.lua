local D=require("orange.discharge")
local Combat=require("orange.combat")
local Rey=require("orange.rey")
local w={uid=98,root={x=7,y=0,z=0},expires=8,points={}}
local v={x=1,y=0,z=1}
D.add(w,D.types[611639840],v,1)
D.add(w,D.types[611639840],v,1.01)
assert(#w.points==1 and w.points[1].radius==3 and w.points[1].at==2)
local o={target_found=true,target_unique_index=98,quest_id=450,target_legendary=2,target_profile="rey_dau",
    target_position=w.root,player_position={x=0,y=0,z=0},bearing_deg=0,weapon_type=0,drawn=false,
    hunter_action_name="app.PlayerCommonAction.cRun",distance=7,health_ratio=1,stamina_ratio=1,
    move_action_enabled=true,action_name="app.Em0156_00Action.cWalk",mounted=false,
    action_frame=20,motion_bank_id=2,motion_id=1}
D.sample(w,o,1.2)
local c=Combat.new()
assert(not D.route(c,o,1.05))
local direction=D.route(c,o,1.2)
assert(direction.sector==5 and direction.margin<0,"diagonal away from observed hazard")
local action=c:step(o,1.2)
assert(action.action=="strafe" and action.direction=="back_left")
assert(c:step(o,1.88).action=="dodge")
D.add(w,D.types[1029343015],v,2.01)
assert(#w.points==1 and w.points[1].id==17,"replace a ready object by its child")
o.ground_uid=97
assert(not D.route(c,o,2.1))
D.sample(w,o,2.4)
assert(#w.points==0)
D.add(w,D.types[2925538390],{x=80,y=0,z=0},2.5)
D.add(w,D.types[2925538390],v,8.1)
assert(#w.points==0)

o.ground_events=nil
o.action_name,o.motion_id,o.action_frame="app.Em0156_00Action.cRailgunShortRange",364,50
o.rail_escape={ground_gap=4,ground_facing=12,lead=21,sector=4}
o.drawn,o.facing_bearing_deg=true,4
assert(Rey.burst_response(o,"cRailgunShortRange","cMove",.11)=="hold")
o.rail_escape.ground_gap=9
assert(not Rey.burst_response(o,"cRailgunShortRange","cMove",.11))
o.action_name,o.motion_id="app.Em0156_00Action.cToRailgunShortRangeTakeOff",366
o.drawn,o.in_combat,o.facing_bearing_deg=false,true,154
o.rail_escape.ground_gap=4
assert(Rey.burst_response(o,"cToRailgunShortRangeTakeOff","cDash")=="dive")
assert(not Rey.burst_response(o,"cToRailgunShortRangeTakeOff","cWpMoveOff"))
o.drawn,o.action_frame,o.facing_bearing_deg=true,5.04,-.15
o.rail_escape.ground_gap,o.rail_escape.lead=5.66,5.96
assert(Rey.burst_response(o,"cToRailgunShortRangeTakeOff","cAttackToWalk",.11)=="hold")
o.facing_bearing_deg=157
assert(not Rey.burst_response(o,"cToRailgunShortRangeTakeOff","cAttackToWalk",.11))
o.action_name,o.motion_bank_id,o.motion_id,o.action_frame="app.Em0156_00Action.cRailgunShortRange",50,356,20
assert(Rey.charge_exit(o,"cRailgunShortRange",6))
print("Current: owner, expiry, ready-child spacing, direction and confirmed short pulse conditions passed")
