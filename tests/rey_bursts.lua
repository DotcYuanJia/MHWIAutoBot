local Combat=require("orange.combat")
local function frame()
    return {weapon_type=0, target_profile="rey_dau",target_anatomy="rey_dau",target_id=23,
        action_name="app.Em0156_00Action.cToRailgunShortRangeTakeOff", motion_bank_id=2,
        motion_id=365,action_frame=10,target_legendary=2,target_found=true,target_unique_index=1,
        quest_id=450,target_hp=29291,health_ratio=.8,stamina_ratio=.9,drawn=false,
        mounted=false,move_action_enabled=true,damage_action=false,hunter_action_name="app.PlayerCommonAction.cDash",
        in_combat=true,distance=9,head_axis_signed=1.3,head_age=.05,head_axis_along=3.7,
        bearing_deg=0,facing_bearing_deg=0,player_position={x=0,z=0},
        rail_events={warning={at=10.1,id=20,collision=-1}}}
end
local function step(c,o,t,f)
    o.action_frame=f
    local i=c:step(o,t)
    return i and i.action
end
for _,clip in ipairs({365,366}) do
    local c,o=Combat.new(),frame()
    o.motion_id=clip
    assert(step(c,o,10.56,8)=="strafe" and not o.threat_timeline.takeoff.ready)
    assert(step(c,o,10.6,11)=="dodge","0c9c62: do not wait through early impact")
    o.rail_events.beam={at=10.62,id=18,collision=13}
    assert(step(c,o,10.65,13.6)~="dodge")
    assert(step(c,o,10.73,19.4)~="dodge")
    o.motion_id=clip+2
    assert(step(c,o,10.76,2.5)~="dodge" and c.evaded)
    assert(step(c,o,10.97,16)~="dodge" and o.threat_timeline.takeoff.expired)
end
local c,o=Combat.new(),frame()
o.head_axis_along=7.1
assert(step(c,o,10.52,5.25)=="strafe")
assert(step(c,o,10.59,9.4)=="dodge" and o.threat_timeline.takeoff.direct)
c,o=Combat.new(),frame()
o.head_axis_along,o.head_age=8,.34
assert(step(c,o,10.65,9.5)~="dodge" and not o.threat_timeline.takeoff.direct)
assert(step(c,o,10.70,12)=="dodge","bounded even without beam callback")
c,o=Combat.new(),frame()
assert(step(c,o,10.6,8)~="dodge")
o.rail_events.beam={at=10.62,id=18,collision=13}
o.motion_id=367
assert(step(c,o,10.76,3)=="dodge","roll allowed after a sparse transition")
c,o=Combat.new(),frame()
o.rail_events.warning.at=5
assert(step(c,o,10.6,13)=="dodge" and not o.threat_timeline.takeoff)
o=frame()
o.action_name,o.motion_id,o.distance="app.Em0156_00Action.cRailgunPetitFly",137,26
c=Combat.new()
assert(step(c,o,0,146)=="strafe")
assert(step(c,o,.11,152)=="dodge")
o=frame()
o.action_name,o.motion_id="app.Em0156_00Action.cSlashLeftDouble",86
o.aim_kind,o.aim_height,o.aim_distance,o.aim_bearing_deg="head",1,3,0
o.drawn,o.hunter_action_name=true,"app.Wp00Action.cGuardReaction_Tech"
c=Combat.new()
assert(step(c,o,0,135)=="strafe","do not counter into delayed current")
o.motion_bank_id,o.motion_id,o.action_name=50,180,"app.Em0156_00Action.cToSlashLeftDoubleSecond"
o.hunter_action_name="app.Wp00Action.cMove"
assert(step(c,o,.54,30)~="dodge")
assert(step(c,o,.65,37)=="dodge")
c=Combat.new()
o.motion_bank_id,o.motion_id=2,87
assert(step(c,o,0,134)~="attack")
assert(step(c,o,.55,168)~="dodge")
assert(step(c,o,.88,189)=="dodge")
print("Rey: close discharge, direct shot, missed event, multi-clip roll and residual pulses passed")

o,c=frame(),Combat.new()
o.action_name,o.motion_bank_id,o.motion_id,o.distance="app.Em0156_00Action.cToRailgunAttack",50,163,35
assert(step(c,o,0,98)=="strafe" and o.rail_timing.roll_at==107)
assert(step(c,o,.16,108)=="dodge")
c=Combat.new()
o.hunter_action_name,o.hunter_motion_bank_id,o.hunter_motion_id="app.Wp00Action.cWpMoveOff",20,3
o.hunter_action_frame=39
assert(step(c,o,0,98)=="dodge" and o.rail_timing.buffer==12)
o.motion_id=169
o.action_name="app.Em0156_00Action.cToRailgunFly"
o.hunter_action_name,o.hunter_motion_bank_id="app.PlayerCommonAction.cRun",0
c=Combat.new()
assert(step(c,o,0,94)=="strafe" and o.rail_timing.roll_at==103)
assert(step(c,o,.18,104)=="dodge")
