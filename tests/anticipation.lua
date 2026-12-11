local Plan = require("orange.anticipation")
local Combat = require("orange.combat")
local function sample(action,bank,id,frame)
    return {target_found=true, target_unique_index=123, target_profile="generic",target_anatomy="rathalos",
        action_name="app.Em0002_00Action."..action, motion_id=id,motion_bank_id=bank,action_frame=frame,
        distance=7,aim_distance=4,aim_kind="head",aim_height=1,aim_bearing_deg=2,
        bearing_deg=3,facing_bearing_deg=4,health_ratio=1,stamina_ratio=1,weapon_type=0,
        hunter_action_name="app.Wp00Action.cIdle",drawn=true,mounted=false,move_action_enabled=true}
end
local o=sample("cMultiBiteFly",50,68,10)
local c=Combat.new()
local step=c:step(o,0)
assert(o.combat_plan.next=="cMultiBiteFly" and o.combat_plan.motion==151)
assert(step.action=="strafe" and not step.sprint,"leave a clear cancel path")
o.action_frame=66
assert(c:step(o,.90).action=="guard","brace before the active-at-entry motion")
for _,a in ipairs({"cWpOff","cWpMoveOff","cStrongCharge","cSpiritCharge"}) do
    local early=Combat.new()
    early.hunter_move=a
    local action=early:prepare_move(o,.90,"sidestep",o.combat_plan)
    assert(not action or action.action~="guard","invalid predictive guard in "..a)
end
o=sample("cMultiBiteFly",50,68,10)
o.targeting_player=false
assert(Combat.new():step(o,0).action=="attack","no automatic retreat from a feint aimed at the cat")
o.enemy_intent={change_requested=true,sample_at=1,first_seen=.95,next_name="app.Em0002_00Action.cDamageMax"}
assert(not Plan.read(o,1),"an actual interruption cancels an earlier forecast")
assert(Plan.read(o,2).kind=="melee","stale requests do not mask the current motion")
o.enemy_intent=nil
o.action_name="app.Em0156_00Action.cMultiBiteFly"
assert(not Plan.read(o,2),"species and action namespace must agree")
o=sample("cWalk",1,3,10)
o.enemy_state={last_sign_edge={at=4,name="ANGRY_BEGIN"},sign_name="ANGRY_BEGIN",angry=true}
o.target_airborne=true
assert(Plan.read(o,4.10).next=="cRoarDiscoverFly")
o.target_airborne=false
assert(Plan.read(o,4.12).next=="cRoarDiscover")
assert(not Plan.read(o,4.5),"old sign cannot reserve an attack")
o.action_name="app.Em0002_00Action.cQuickTurn"
o.enemy_state={combat_started_at=4,combat_player=true}
assert(Plan.read(o,4.6).source=="combat_turn")
o.action_name="app.Em0002_00Action.cToDamageSleepCancel"
assert(not Plan.read(o,4.6),"waking up does not imply an immediate roar")
o.action_name="app.Em0002_00Action.cWalk"
o.enemy_intent={change_requested=true,sample_at=4.5,first_seen=4.4,next_name="app.Em0002_00Action.cScratchFly"}
assert(Plan.read(o,4.5).source=="queued")
o=sample("cDoubleKickTurnBackFly",50,70,10)
o.distance=22
assert(Plan.read(o,1).kick_speed==45)
o.distance=18
assert(Plan.read(o,1).kick_speed==35)

-- The 421.78 s cut in c92539 was released after only .04 s on a class change.
o=sample("cDamageFallDown",3,38,18)
o.health_ratio=.38
c=Combat.new()
c.charge_until,c.charge_action=2.1,"cCharge"
o.hunter_action_name="app.Wp00Action.cCharge"
assert(c:step(o,0)==nil and o.combat_plan.kind=="topple")
o.action_name,o.motion_id,o.action_frame="app.Em0002_00Action.cToDamageFallDown",25,3
assert(c:step(o,.04)==nil and c.charge_until)
o.charge_level=3
assert(c:step(o,1.9).action=="release")
o.aim_distance,o.distance,o.drawn,o.hunter_action_name=7,8,false,"app.PlayerCommonAction.cRun"
o.inventory={max_potion=1}
o.in_combat=true
assert(Combat.new():step(o,0).action=="approach","pursue a confirmed knockdown")
o.health_ratio=.16
assert(Combat.new():step(o,0).action=="strafe","emergency recovery still takes precedence")
local gap=sample("cBandBreathTripleShootRFly",2,357,73)
local rush=sample("cMultiBiteFly",2,151,13.2)
rush.distance,rush.body_attack_distance,rush.body_attack_shapes=9.17,5.63,1
rush.drawn,rush.hunter_action_name=false,"app.PlayerCommonAction.cDash"
local evade=Combat.new()
local keep=evade:step(rush,0)
assert(keep.action=="strafe" and keep.direction=="left","cross wide bite without early roll")
rush.distance,rush.body_attack_distance,rush.action_frame=7.59,2.7,19.8
assert(evade:step(rush,.11).action=="dodge","roll once the live shape is in reach")
gap.distance,gap.head_axis_along,gap.head_axis_offset=20,12,8
gap.health_ratio,gap.inventory,gap.arena=.35,{mega_potion=5},true
gap.hunter_action_name="app.Wp00Action.cDodge"
local skip=Combat.new():step(gap,0)
assert(skip.action=="strafe" and not skip.sprint,"no sheathing between shots")
local v=sample("cToBandBreathTripleShootLGround",2,425,74)
v.drawn,v.distance,v.hunter_action_name=false,56,"app.PlayerCommonAction.cIdle"
v.head_axis_along,v.head_axis_offset=49,16
local controller=Combat.new()
local crossing=controller:step(v,0)
assert(crossing.action=="strafe" and crossing.sprint and crossing.direction=="left")
v.action_frame=114
assert(controller:step(v,.6).action=="strafe")
v.motion_id,v.action_frame=427,58
assert(controller:step(v,1.9).action=="strafe","preserve previous shot across clip boundary")
v.action_name="app.Em0002_00Action.cWalk"
assert(controller:step(v,2.2).action=="strafe")
v.target_unique_index=124
controller:step(v,2.5)
assert(not controller.volley,"no tracking a different target")
print("Branch forecasts, identity, interruptions, state cues and knockdown continuity passed")
