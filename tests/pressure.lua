local C=require("orange.combat")
local Rider=require("orange.rider")
local P=require("orange.pressure")
local function obs()
    return {target_found=true,target_unique_index=7,target_profile="rey_dau",target_anatomy="rey_dau",
        target_legendary=2,quest_id=450,weapon_type=0,drawn=false,health_ratio=.3,stamina_ratio=.9,
        player_position={x=0,y=0,z=0},target_position={x=18,y=0,z=0},bearing_deg=0,distance=18,
        mounted=true,mount_navigating=true,in_combat=true,hunter_action_name="app.PlayerCommonAction.cPorterRideDash",
        action_name="app.Em0156_00Action.cWalk",motion_id=2,motion_bank_id=2,action_frame=18,
        move_action_enabled=true,damage_action=false}
end
local o,c=obs(),C.new()
c.rescue={riding_since=0}
local i=c:step(o,.4)
assert(i.action=="strafe" and i.direction=="left" and not i.sprint and o.ride_orbit.mode=="orbit")
o.player_position.x=-4
o.distance=22
i=c:step(o,.8)
assert(i.action=="strafe" and o.ride_orbit.away>4 and o.ride_orbit.inward>.65)
o.player_position.x=-18
o.distance=36
i=c:step(o,1.2)
assert(i.direction=="forward","close an expanding gap immediately")
o.health_ratio=.8
o.distance=13
o.player_position.x=5
i=c:step(o,1.6)
assert(i.action=="dismount","return as soon as recovery is adequate")
for yaw=-180,179,5 do
    o,c=obs(),C.new()
    o.bearing_deg=yaw
    c.rescue={riding_since=0}
    o.target_position.x=33
    o.distance=33
    assert(Rider.read(c,o,1,"cPorterRideDash","cWalk")=="strafe")
    assert(o.ride_orbit.inward>.45,"distant steering cannot retreat")
    o.mount_navigating=false
    assert(Rider.read(c,o,1.12,"cPorterRideDash","cDyingGlide")=="mount")
    assert(not Rider.read(c,o,1.4,"cPorterRideDash","cDyingGlide"))
end
o,c=obs(),C.new()
o.mounted=false
P.observe(c,o,0,"cHook")
P.observe(c,o,.1,"cDash")
assert(not o.rey_chain and o.chain_hint.next=="cStungun" and o.chain_hint.source=="pair",
    "seven historical examples are a hint only")
P.observe(c,o,.7,"cDash")
assert(not o.rey_chain and not o.chain_hint,"no stale pair after a gap")
P.observe(c,o,.8,"cSlashLeftDouble")
assert(o.rey_chain.next=="cToSlashLeftDoubleSecond")
o.enemy_intent={change_requested=true,next_name="app.Em0156_00Action.cDamageMax",sample_at=.9}
P.observe(c,o,.9,"cSlashLeftDouble")
assert(o.rey_chain.next=="cDamageMax" and o.rey_chain.source=="queued")
o,c=obs(),C.new()
o.mounted,o.health_ratio,o.distance=false,1,24
o.hunter_action_name="app.PlayerCommonAction.cDash"
o.action_name,o.motion_bank_id,o.motion_id,o.action_frame="app.Em0156_00Action.cRailgunMiddle",50,246,84
o.head_axis_signed,o.head_axis_along,o.head_age,o.head_axis_offset=9,17,.03,9
c:step(o,.05)
o.action_frame=99
i=c:step(o,.29)
assert(i and i.action=="strafe" and o.pressure.mode=="step","clear flank can close without rolling")
o.head_axis_signed,o.head_axis_offset=1,1
o.action_frame=104
assert(c:step(o,.37).action=="dodge","clearance lost, defend again immediately")
o,c=obs(),C.new()
o.mounted,o.health_ratio,o.distance=false,1,8
o.hunter_action_name="app.PlayerCommonAction.cDash"
o.aim_kind,o.aim_distance,o.aim_age,o.aim_bearing_deg,o.aim_height="head",7,.02,0,0
assert(c:step(o,0).action=="approach")
o.aim_distance=5.2
i=c:step(o,.08)
assert(i.action=="attack" and o.early_draw,"do not wait out an old approach after entering draw range")
print("Combat pursuit: bounded orbit, tangent, recovery, migration, paired moves, lost clearance and early draw passed")
