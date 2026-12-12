local Combat = require("orange.combat")
local function encounter(name, distance)
    return {weapon_type=0, drawn=false, mounted=false, health_ratio=1, stamina_ratio=1,
        distance=distance, bearing_deg=0, hunter_action_name="app.PlayerCommonAction.cRun",
        action_name="app.Em0156_00Action." .. name}
end

local chase = Combat.new()
local obs = encounter("cWalk", 10)
obs.drawn = true
assert(chase:step(obs, 0).sprint, "pursuit begins in the middle distance with drawn weapon")
obs.distance, obs.drawn, obs.hunter_action_name = 8, false, "app.PlayerCommonAction.cDash"
assert(chase:step(obs, .3).sprint, "continue sprint while closing")
obs.distance = 4
local hit = chase:step(obs, .6)
assert(hit.action == "attack" and hit.draw_direction == "forward", "go directly from dash to advancing slash")
obs.hunter_action_name = "app.Wp00Action.cWpMoveOn"
assert(chase:step(obs, 1.25) == nil, "allow moving draw to complete")
obs = encounter("cWalk", 6)
obs.facing_bearing_deg, obs.aim_kind, obs.aim_bearing_deg, obs.aim_height, obs.aim_distance = 0,"head",0,1,5.8
assert(Combat.new():step(obs, 0).draw_direction == "forward", "take the advancing draw in stride")
obs.drawn, obs.hunter_action_name = true, "app.Wp00Action.cMove"
assert(Combat.new():step(obs, 0).action == "approach", "drawn blade retains standing strike reach")

-- The camera can face away from a part already inside the hunter's blade envelope.
for _, sample in ipairs({{-47,"forward_left"},{90,"right"},{179,"back"}}) do
    obs = encounter("cDamageDown", 3)
    obs.bearing_deg, obs.aim_bearing_deg = sample[1], sample[1]
    obs.facing_bearing_deg, obs.aim_kind, obs.aim_height, obs.aim_distance = 0,"head",1,3
    local charge = Combat.new():step(obs, 0)
    assert(charge.action == "charge" and charge.draw_direction == sample[2], "draw toward the part")
    assert(charge.draw_yaw==sample[1],"keep the measured yaw for LS")
end
obs=encounter("cWalk",12)
obs.move_action_enabled,obs.bearing_deg=true,-73.25
local move=Combat.new({input_backend="gamepad"}):step(obs,0)
assert(move.action=="approach" and move.move_yaw==-73.25 and move.sprint and move.steer_degrees==-18)
assert(Combat.new({input_backend="keyboard"}):step(obs,0).action=="turn")
do
    local revive=encounter("cWalk",14)
    revive.hunter_action_name="app.PlayerCommonAction.cFeintDieStand"
    revive.hunter_motion_bank_id,revive.move_action_enabled=7,true
    for _,id in ipairs({262,263,264,260,261,265}) do
        revive.hunter_motion_id,revive.hunter_action_frame=id,53
        assert(not Combat.new():step(revive,0))
        revive.hunter_action_frame=87
        assert((Combat.new():step(revive,0)~=nil)==(id==260 or id==261 or id==265))
    end
end
obs = encounter("cWalk", 8)
obs.drawn = true
assert(not Combat.new():step(obs, 0).sprint, "keep a drawn weapon for short corrections")
obs.distance, obs.stamina_ratio = 12, .12
assert(not Combat.new():step(obs, 0).sprint, "reserve stamina to defend")
obs = encounter("cWalk", 185)
obs.mounted, obs.mount_navigating, obs.in_combat = true, true, false
obs.hunter_action_name = "app.PlayerCommonAction.cPorterRideDash"
obs.buffs, obs.inventory = {seed=0}, {might_seed=3}
local buff = Combat.new():step(obs, 0)
assert(buff and buff.riding_buff and buff.item == "might_seed", "buff en route on a distant automatic ride")
obs.distance = 40
assert(not Combat.new():step(obs, 0), "keep the approach clear at close range")

-- Consumables have their own cooldown. The ordinary movement or attack
-- request is still the action the executor should perform this tick.
obs = encounter("cWalk", 29)
obs.in_combat, obs.inventory, obs.buffs = true, {might_seed=3}, {seed=0}
local without = encounter("cWalk", 29)
without.in_combat = true
local plain = Combat.new():step(without, 0)
local runner = Combat.new()
local seeded = runner:step(obs, 0)
assert(seeded.action == plain.action and seeded.sprint == plain.sprint and seeded.duration == plain.duration)
assert(seeded.side_item == "might_seed" and seeded.item_mode == "quick", "fast item rides on pursuit")
runner:item_dispatched("might_seed", 0)
obs.item_pending = true
local continue = runner:step(obs, .4)
assert(continue.action == "approach" and continue.sprint and not continue.side_item, "keep sprinting while pending")
obs.action_name, obs.distance, obs.health_ratio = "app.Em0156_00Action.cDamageDown", 3, .45
obs.inventory = {max_potion=2, mega_potion=10, demon_powder=3}
assert(runner:step(obs, .8).action == "charge", "reachable opening takes priority over inventory")

obs = encounter("cWalk", 27)
obs.in_combat, obs.health_ratio, obs.inventory = true, .50, {mega_potion=5}
runner = Combat.new()
local medicine = runner:step(obs, 0)
assert(medicine.action == "strafe" and medicine.direction == "back" and medicine.sprint == false)
assert(medicine.side_item == "mega_potion" and medicine.item_mode == "drink", "walk during safe recovery")
runner:item_dispatched("mega_potion", 0)
obs.item_pending = true
medicine = runner:step(obs, .3)
assert(medicine.action == "strafe" and not medicine.sprint and not medicine.side_item, "no duplicate drink")
obs.action_name, obs.distance = "app.Em0156_00Action.cToRailgunAttack", 14
assert(runner:step(obs, .34).action == "dodge", "actual threat overrides slow drinking")
obs = encounter("cWalk", 12)
obs.in_combat, obs.drawn, obs.health_ratio = true, true, .22
obs.inventory, obs.item_pending = {mega_potion=10}, true
local escape = Combat.new():step(obs, 0)
assert(escape.action == "strafe" and escape.sprint and not escape.side_item, "sheathe and sprint out without drinking")
obs = encounter("cToRailgunAttack", 20)
obs.health_ratio, obs.motion_bank_id, obs.motion_id, obs.action_frame = .4, 50, 164, 3
obs.hunter_action_name, obs.inventory = "app.PlayerCommonAction.cDash", {max_potion=1}
runner = Combat.new()
escape = runner:step(obs, 0)
assert(escape.action == "strafe" and escape.sprint and escape.side_item=="max_potion",
    "combine emergency item and lateral sprint during a telegraph")
obs.action_frame, obs.item_pending = 100, true
assert(runner:step(obs, .3).action == "dodge", "pending item cannot delay the discharge roll")
obs = encounter("cWalk", 30)
obs.in_combat, obs.inventory, obs.buffs = true, {mega_demondrug=1}, {drug=0}
local moving_drug = Combat.new():step(obs, 0)
assert(moving_drug.sprint and moving_drug.side_item=="mega_demondrug", "buff keeps the chase input")
obs = encounter("cWalk", 19)
obs.in_combat, obs.arena, obs.health_ratio = true, true, .34
obs.inventory, obs.hunter_action_name = {mega_potion=4}, "app.PlayerCommonAction.cStepUpWallDash"
runner = Combat.new()
local lateral = runner:step(obs, 0)
assert(lateral.action=="strafe" and lateral.direction=="left" and lateral.sprint,
    "get out of a repeating wall climb while retreating")
obs.hunter_action_name = "app.PlayerCommonAction.cRun"
local walk = runner:step(obs, .25)
assert(walk.action=="strafe" and not walk.sprint and walk.side_item=="mega_potion",
    "use the available arena clearance for a walking potion")
obs = encounter("cWalk", 16)
obs.in_combat, obs.health_ratio, obs.inventory = true, .24, {max_potion=2}
obs.hunter_action_name = "app.PlayerCommonAction.cSlipFrontToStandUp"
obs.damage_action,obs.move_action_enabled,obs.prone=false,true,false
local escaped=Combat.new():step(obs,0)
assert(escaped.action=="strafe" and escaped.sprint, "resume movement when the recovery lock is lifted")
obs.damage_action = true
assert(Combat.new():step(obs,0)==nil, "active hit reaction still blocks actions")
obs = encounter("cFireBurnerLandingStartFly", 23)
obs.action_name,obs.target_profile,obs.target_found = "app.Em0002_00Action.cFireBurnerLandingStartFly","generic",true
obs.target_anatomy,obs.motion_bank_id,obs.motion_id,obs.action_frame = "rathalos",2,306,132
obs.in_combat,obs.health_ratio,obs.inventory=true,.18,{max_potion=2}
local burner = Combat.new()
assert(burner:step(obs,0).action=="strafe", "leave the landing stream lane before projectile creation")
obs.action_frame = 168
assert(burner:step(obs,.60).action=="dodge", "roll near the observed 23-metre landing-stream contact")
obs=encounter("cWalk",24)
obs.in_combat,obs.drawn,obs.health_ratio,obs.inventory=true,true,.26,{max_potion=2}
obs.focus_active,obs.hunter_action_name=true,"app.Wp00Action.cAimIdle"
runner=Combat.new()
local unfocus=runner:step(obs,0)
assert(unfocus.action=="strafe" and unfocus.exit_focus and not unfocus.sprint and not unfocus.side_item)
local wait=runner:step(obs,.16)
assert(not wait.sprint and not wait.exit_focus, "no repeated toggle before focus clears")
obs.focus_active,obs.hunter_action_name=false,"app.Wp00Action.cMove"
assert(runner:step(obs,.32).sprint, "sprint only after focus exit")
obs=encounter("cWalk",135)
obs.in_combat,obs.max_health,obs.inventory=false,100,{well_done_steak=2}
obs.hunter_action_name="app.PlayerCommonAction.cIdle"
runner=Combat.new()
assert(runner:step(obs,0).item=="well_done_steak")
obs.item_pending,obs.pending_item_name=true,"well_done_steak"
assert(runner:step(obs,1)==nil,"avoid cancelling the camp meal with a mount")
obs.max_health=150
assert(runner:step(obs,3).action=="mount")
print("mobility: passed")
