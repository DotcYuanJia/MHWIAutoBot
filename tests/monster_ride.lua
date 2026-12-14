local Combat=require("orange.combat")
local c=Combat.new({input_backend="gamepad"})
local o={target_found=true,quest_id=450,target_profile="rey_dau",weapon_type=0,
    target_unique_index=6,target_id=23,target_legendary=2,target_hp=900,playing=true,
    health_ratio=.86,distance=5,mounted=false,action_name="app.Em0156_00Action.cRideRampageHeadFly",
    hunter_motion_bank_id=16,move_action_enabled=false,aim_kind="head",bearing_deg=70}
local function read(h,t,bank)
    o.hunter_motion_bank_id=bank or 16
    o.hunter_action_name="app.PlayerCommonAction.cBattleRide"..h
    local i=c:step(o,t)
    assert(o.decision_stage=="monster_ride" and not o.decision_change)
    assert(not i or not (i.draw_yaw or i.sprint or i.track_blade or i.move_yaw))
    return i and i.action
end
c.charge_until,c.closing_path=20,{}
assert(read("Start",1)=="release" and not c.charge_until and not c.closing_path)
assert(not read("Start",1.08))
assert(read("Start",1.32)=="ride_knife")
assert(not read("Attack",2))
assert(read("Move",2.16)=="ride_weapon")
assert(not read("Move",2.35))
assert(read("DamageLow",2.73)=="ride_brace")
assert(not read("AttackWp",3.33,20))
assert(not read("SuccessJump",3.92,1) and not read("SuccessJumpLand",4.3))
o.hunter_action_name,o.move_action_enabled="app.PlayerCommonAction.cIdle",true
c:step(o,4.5)
assert(not c.on_monster and o.decision_stage~="monster_ride")
print("Player monster mount has separate controls through weapon attack and landing")
