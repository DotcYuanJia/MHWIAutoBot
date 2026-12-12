local P=require("orange.strike_plan")
local C=require("orange.combat")
local Candidates=require("orange.combat_candidates")
local Paths=require("orange.landing")
do
    local joint={forward=3.9,lateral=.45,prediction={n=5,travel=1.4,change=20,bearing=26,gap=4}}
    assert(P.stick_aim(joint,6)==18,"blend headings continuously rather than snapping to 45 degrees")
    joint.prediction.change=43
    assert(P.stick_aim(joint,6)==6)
    joint.prediction={n=4}
    assert(P.stick_aim(joint,6)==6)
    joint.prediction={n=6,travel=1,change=15,bearing=-170,gap=3}
    assert(P.stick_aim(joint,175)==-176)
end
local function frame()
    local c=C.new()
    c.hunter_since=1
    local o={quest_id=450,target_id=23,target_profile="rey_dau",target_object_address="a",
        target_found=true,target_unique_index=3,target_legendary=2,target_hp=12345,health_ratio=.85,
        target_position={x=6,z=0},player_position={x=0,z=0},head_position={x=9,z=0},
        distance=6,head_age=.02,bearing_deg=0,facing_bearing_deg=0,weapon_type=0,drawn=false,
        in_combat=true,mounted=false,move_action_enabled=true,damage_action=false,stamina_ratio=.88,
        aim_age=.01,aim_candidate_uid=3,aim_kind="right_wing",aim_distance=4,aim_height=0,aim_bearing_deg=0,
        aim_candidates={{kind="right_wing",distance=4,height=0,bearing_deg=0,age=.01},
                        {kind="left_foot",distance=4.25,height=0,bearing_deg=8,age=.01}},
        exchange={frames=196,stage="recovery",move="cBladeSwingFly"},rey_tempo={serial=1,rate=63},
        motion_bank_id=2,motion_id=96,action_frame=158,action_name="app.Em0156_00Action.cBladeSwingFly"}
    return c,o
end
local function select(c,o,h)
    local a,b,report=Candidates.compare(o,h,o.exchange.frames,false)
    return P.select(c,o,1.1,h,a,b,report,o.exchange.frames,false),report
end
local c,o=frame()
local original=Paths.read
Paths.read=function(o,lead)
    return {path={right_wing={4.1,2,12},left_foot={.12,.11,8}},lead=lead,cam=0,x=1,z=0}
end
local sel,report=select(c,o,"cDash")
assert(sel.kind=="left_foot" and o.strike_plan.kind=="draw" and report.ready)
assert(P.aim(o)==0)
o.enemy_intent={change_requested=true}
select(c,o,"cDash")
assert(not o.strike_plan)
o.enemy_intent=nil
o.aim_candidate_uid=2
select(c,o,"cDash")
assert(not o.strike_plan)
Paths.read=original
c,o=frame()
o.drawn=true;o.gs_flags={tackle_category=2,tackle_index=17}
o.exchange.frames=175
sel=select(c,o,"cTackle")
assert(o.strike_plan.kind=="spirit" and o.strike_plan.leap.fit)
assert(o.strike_plan.leap.cancel>2.3 and o.strike_plan.leap.cancel<2.5)
o.exchange.frames=45
select(c,o,"cTackle")
assert(o.strike_plan.leap.late and not o.strike_plan.leap.fit)
o.exchange.stage="roar";o.exchange.frames=110;o.hunter_action_frame=51
o.distance=3.4
select(c,o,"cTackle")
assert(not P.before(c,o,1.23,"cTackle","cRoar",{kind="head",distance=2.9,reachable=true,relative=5}))
o.hunter_action_frame=88;o.exchange.frames=51
select(c,o,"cTackle")
assert(P.before(c,o,1.23,"cTackle","cRoar",{kind="head",distance=2.9,reachable=true,relative=5}))
c,o=frame()
o.exchange={riposte=true,start=24,frames=118}
o.motion_id=257;o.action_frame=135;o.hunter_action_frame=13;o.hunter_motion_id=129
o.strike_plan={kind="guard_cut"};o.just_guard_action=true;o.guard_active=true;o.drawn=true
o.aim_decision={selected="head",ready=true,distance=3,relative=8,bearing=3}
o.storm={lead=.08}
assert(not P.riposte(c,o,2,"cGuardReaction_Tech","cTailSlam"))
o.storm=nil
local action=P.riposte(c,o,2.1,"cGuardReaction_Tech","cTailSlam")
assert(action.action=="attack" and action.guard_punish)
local _,note=P.riposte(c,o,2.22,"cGuardReaction_Tech","cTailSlam")
assert(note=="preserve confirmed counter input")
o.body_attack_shapes=1
local _,urgent=P.riposte(c,o,2.25,"cGuardReaction_Tech","cTailSlam",true)
assert(not urgent and not c.counter_edge)
print("Intercept: future joint selection, reaction budget, shoulder options, last-pulse counter and hazard priority")
