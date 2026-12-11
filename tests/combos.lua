local Combat = require("orange.combat")
local function frame(enemy, bank, motion, f, hunter, clip, hf)
    return {weapon_type=0, drawn=true, health_ratio=.85, stamina_ratio=1, distance=4,
        target_found=true, target_profile="generic", target_anatomy="rathalos",
        bearing_deg=0, facing_bearing_deg=10, aim_kind="head", aim_height=1,
        aim_distance=3, aim_bearing_deg=0, hit_count=1, in_combat=true, mounted=false,
        move_action_enabled=true, action_name="app.Em0002_00Action." .. enemy,
        motion_bank_id=bank, motion_id=motion, action_frame=f,
        hunter_action_name="app.Wp00Action." .. hunter, hunter_motion_bank_id=20,
        hunter_motion_id=clip, hunter_action_frame=hf}
end

local bot=Combat.new()
local o=frame("cRoarDiscover",50,140,32,"cIdle",8,0)
assert(bot:step(o,0)==nil)
o.motion_bank_id,o.motion_id,o.action_frame=4,1,12
assert(bot:step(o,.9)==nil)
o.action_frame=26
assert(bot:step(o,1.1).action=="guard")
assert(bot:step(o,1.14)==nil, "no double guard")
bot=Combat.new()
o=frame("cRoarDiscover",50,141,75,"cStrongVerticalSlash",237,54)
assert(bot:step(o,0)==nil,"40 frames cannot bridge a new true charge to its f100 tackle")
o.motion_bank_id,o.motion_id,o.action_frame=4,1,3
assert(bot:step(o,.1)==nil)
o.hunter_action_name,o.hunter_motion_id,o.hunter_action_frame,o.action_frame="app.Wp00Action.cSpiritCharge",326,30,19
assert(bot:step(o,.35)==nil,"fresh true charge cannot absorb this roar")
o=frame("cRoarDiscoverFly",4,101,6,"cStrongCharge",12,21)
o.hunter_motion_bank_id=21
local answer=Combat.new():step(o,0)
assert(answer.action=="tackle" and answer.confirmed_charge)
o=frame("cRoarShort",4,63,25,"cIdle",8,0)
assert(Combat.new():step(o,0).action=="attack", "cosmetic roar never costs an attack")
o.action_name,o.target_anatomy,o.target_profile="app.Em0156_00Action.cRoar",nil,"rey_dau"
o.motion_id=1
bot=Combat.new()
assert(bot:step(o,0)==nil)
o.action_frame=111
assert(bot:step(o,1.4).action=="guard")

o=frame("cToDamageSleepFallDown",3,78,20,"cIdle",8,0)
bot=Combat.new()
assert(bot:step(o,0)==nil)
o.motion_bank_id,o.motion_id=4,40
assert(bot:step(o,1).action=="charge","punish sleep loop even when action class stays constant")
o=frame("cToDamageFallDown",3,25,6,"cVerticalSlash",213,42)
bot=Combat.new()
assert(bot:step(o,0).action=="attack")
o.hunter_action_name,o.hunter_motion_id,o.hunter_action_frame="app.Wp00Action.cStrongVerticalSlash",237,64
o.motion_id=15
assert(bot:step(o,2.8).action=="charge")
o.hunter_action_name="app.Wp00Action.cSpiritCharge"
assert(bot:step(o,4.2)==nil)
o.charge_level=3
assert(bot:step(o,4.7).action=="release")

o=frame("cWalk",2,1,50,"cSpiritVerticalSlash2",248,108)
bot=Combat.new()
assert(bot:step(o,0)==nil)
o.hunter_action_frame,o.cancel_pre_dodge=155,false
assert(bot:step(o,.72)==nil)
o.cancel_pre_dodge=true
assert(bot:step(o,.77).action=="dodge")
assert(bot:step(o,1.05)==nil,"only one recovery input per finisher")
o=frame("cWalk",2,1,50,"cVerticalSlash",213,10)
bot=Combat.new()
assert(bot:step(o,0)==nil)
o.aim_distance,o.hunter_action_frame=8,42
assert(bot:step(o,.54).action=="dodge", "whiff rolls only after hit window")
print("Roar timing, confirmed charge, sleep, topple combo and whiff recovery passed")
