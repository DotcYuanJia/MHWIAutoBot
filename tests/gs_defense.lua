local Combat=require("orange.combat")
local GS=require("orange.gs_defense")
local function frame(h,clip,hf,m,em,f)
    return {action_name="app.Em0156_00Action."..m, target_profile="rey_dau",
        target_anatomy="rey_dau",target_found=true,target_unique_index=7,weapon_type=0,
        hunter_action_name="app.Wp00Action."..h, hunter_motion_bank_id=20,
        hunter_motion_id=clip,hunter_action_frame=hf,drawn=true,mounted=false,
        health_ratio=.85,stamina_ratio=.9,move_action_enabled=true,damage_action=false,
        in_combat=true, distance=7.5,bearing_deg=4,facing_bearing_deg=4,aim_distance=3,
        aim_height=1,aim_bearing_deg=4,aim_kind="head",motion_bank_id=2,motion_id=em,action_frame=f}
end
local function act(c,o,t)
    local i=c:step(o,t)
    return i and i.action,i
end
-- Pre-input and actual transition differ for all four drawn rolls.
for _,x in ipairs({{"cDodgeFront",60,15,37,10,38},{"cDodgeLeft",61,15,30,18,38},
    {"cDodgeRight",62,15,35,10,38},{"cDodgeBack",63,25,49,10,50}}) do
    local a,i=x[1],x[2]
    local tackle,guard=GS.window(a,i,"tackle"),GS.window(a,i,"guard")
    assert(tackle[1]==x[3] and tackle[2]==x[4] and guard[1]==x[5] and guard[2]==x[6])
    local o=frame(a,i,x[3]-1,"cHook",225,13)
    assert(not GS.choose(o,a,17,true,nil))
    o.hunter_action_frame=x[4]-6
    assert(GS.choose(o,a,17,true,nil)=="roll_tackle")
    o.drawn=false
    assert(not GS.choose(o,a,17,true,nil))
end
-- 4ab79d: attack during the roll would be a tackle, not a slash.
local o=frame("cDodgeLeft",61,23,"cTurningBite",128,6)
o.facing_bearing_deg,o.bearing_deg=59.32,49.21
local c=Combat.new()
local action,keys=act(c,o,0)
assert(action=="tackle" and keys.tackle_source=="roll_tackle")
assert(act(c,o,.05)==nil,"no second shoulder during the same input")
o.health_ratio=.28
assert(act(Combat.new(),o,0)~="tackle","no chip damage trade at low health")
o=frame("cSideSlash",214,60,"cHook",225,12)
action,keys=act(Combat.new(),o,0)
assert(action=="tackle" and keys.tackle_source=="side_tackle")
-- c72561: a back roll at frame 20 can buffer R for f50 before the tail.
o=frame("cDodgeBack",63,20,"cTailSlam",256,26)
action,keys=act(Combat.new(),o,0)
assert(action=="guard" and keys.duration>.6)
o=frame("cTackle",217,64,"cHook",225,15)
assert(act(Combat.new(),o,0)=="guard")
-- Short movement during 237 unlocks a guard without waiting for f124.
o=frame("cStrongVerticalSlash",237,83,"cTailSlam",256,40)
c=Combat.new()
action,keys=act(c,o,0)
assert(action=="approach" and not keys.sprint and o.combo_defense.route=="step")
assert(act(c,o,.05)==nil)
o.hunter_action_name,o.hunter_motion_id,o.hunter_action_frame="app.Wp00Action.cAttackToWalk",341,4
o.action_frame=48
assert(act(c,o,.13)=="guard","confirm step before switching to R")
assert(GS.window("cAttackToWalkLater",346,"guard")[2]==10)
o=frame("cStrongVerticalSlash",237,83,"cTailSlam",256,40)
c=Combat.new()
act(c,o,0)
o.action_name,o.motion_bank_id,o.motion_id="app.Em0156_00Action.cToRailgunFly",50,171
assert(act(c,o,.11)~="guard","no stale guard after attack change")
for _,m in ipairs({"cToRailgunFly","cToRailgunShortRangeTakeOff","cBladeSwingFly","cBladeSlam"}) do
    local v=frame("cDodgeLeft",61,23,m,128,6)
    assert(not GS.contact(v,m),"wrong action sharing a motion ID")
end
-- 4ab79d: the head turned past the hunter just before release.
o=frame("cWpDodgeOff",55,42,"cToRailgunBackStepAttack",275,61)
o.motion_bank_id=50
o.head_bearing_deg,o.head_age,o.head_axis_along,o.head_axis_signed=1,.1,11.8,2.8
o.distance=18
c=Combat.new()
act(c,o,0)
o.action_frame,o.head_age,o.head_axis_signed=66.77,.04,-1.66
action,keys=act(c,o,.1)
assert(action=="dodge" and keys.direction=="right")
-- Roll already in progress is not acknowledgement of another button.
o=frame("cDodgeRight",62,38,"cTurningBite",129,18)
c=Combat.new()
c.hunter_move="cDodgeRight"
c.move_started,c.next_evade,c.evaded=1,2,true
GS.expect(c,o,1,{action="dodge"})
o.hunter_action_frame=43
GS.observe(c,o,1.09,"cDodgeRight")
assert(c.expected_defense and not o.gs_response)
o.body_attack_shapes,o.body_attack_distance=2,2.4
GS.observe(c,o,1.25,"cMove")
assert(o.gs_response.result=="unconfirmed" and not c.evaded and c.next_evade==1.25)
o.gs_response=nil
c.hunter_move="cMove"
GS.expect(c,o,1.26,{action="guard"})
o.guard_active=true
GS.observe(c,o,1.39,"cGuard")
assert(o.gs_response.result=="observed")
o.guard_active,o.gs_response=false,nil
GS.expect(c,o,1.4,{action="tackle"})
o.damage_action=true
GS.observe(c,o,1.5,"cDamageSmash")
assert(o.gs_response.result=="interrupted")
o.gs_response=nil
GS.expect(c,o,1.55,{action="dodge"})
o.target_unique_index=8
GS.observe(c,o,1.62,"cDodgeLeft")
assert(not c.expected_defense and not o.gs_response)
-- Both strong-charge trees and both true-charge trees have a shoulder
-- route. Do not request another true charge from a strong slash at f68.
for id,h in pairs({[12]="cStrongCharge",[13]="cStrongCharge",[14]="cSpiritCharge",[15]="cSpiritCharge"}) do
    o=frame(h,id,34,"cRoar",1,108)
    o.motion_bank_id,o.hunter_motion_bank_id=4,21
    assert(act(Combat.new(),o,0)=="tackle")
end
o=frame("cStrongVerticalSlash",237,68,"cRoar",1,2)
o.motion_bank_id=4
c=Combat.new()
assert(act(c,o,0)==nil)
o.action_frame,o.hunter_action_frame=21,85
assert(act(c,o,.28)=="approach")
o.action_frame,o.hunter_action_frame=110,32
o.hunter_action_name,o.hunter_motion_id="app.Wp00Action.cAttackToWalk",341
assert(act(c,o,1.67)=="guard")
o=frame("cStrongVerticalSlash",237,67,"cToRailgunAttack",47,126)
c=Combat.new()
assert(act(c,o,0)==nil)
o.action_frame,o.hunter_action_name,o.hunter_motion_id,o.hunter_action_frame=184,"app.Wp00Action.cAttackToWalk",341,18
assert(act(c,o,.35)==nil,"don't use a late true charge as a quick slash")
print("Combo defense: four roll routes, shoulder, buffered guard, step recovery, beam side correction passed")
