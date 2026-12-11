-- From the project root: lua tests/combat.lua
local Combat = require("orange.combat")
local count = 0
local function equal(actual, expected, label)
    assert(actual == expected, label .. " expected " .. tostring(expected) .. ", got " .. tostring(actual))
    count = count + 1
end
local function sample(name, distance)
    return {action_name = "app.Em0156_00Action." .. name, distance = distance or 4,
        health_ratio = 1, bearing_deg = 0, mounted = false, weapon_type = 1}
end
local function action(controller, obs, now)
    local result = controller:step(obs, now)
    return result and result.action, result
end

local c = Combat.new()
equal(action(c, {}, 0), nil, "no target")
equal(action(c, sample("cDamageDown"), 0), "attack", "opening")
equal(action(c, sample("cToRailgunAttack", 26), 0.04), "dodge", "beam interrupts attack cadence")
equal(action(c, sample("cToRailgunAttack", 26), 0.3), "strafe", "no repeated evade for one release")
equal(action(c, sample("cRailgun", 26), 0.7), "strafe", "charging phase")
equal(action(c, sample("cToRailgunAttack", 26), 0.76), "dodge", "second discharge")
equal(action(c, sample("cDie", 2), 1), nil, "stop attacking dead target")

c = Combat.new()
local obs = sample("cSearch", 82)
obs.inventory = {mega_demondrug = 1, demondrug = 2, might_seed = 2, demon_powder = 1}
obs.buffs = {drug = 0, seed = 0, powder = false}
local _, intent = action(c, obs, 0)
equal(intent.item, "mega_demondrug", "prefer stronger drug")
obs.item_pending = true
equal(action(c, obs, 0.4), "mount", "pending consumable does not lock departure")
obs.item_pending = false
obs.inventory.mega_demondrug, obs.buffs.drug = 0, 1765
_, intent = action(c, obs, 4)
equal(intent.item, "might_seed", "seed stacks with drug")
obs.buffs.seed = true
_, intent = action(c, obs, 8)
equal(intent.item, "demon_powder", "powder stacks with seed")
obs.buffs.powder = 175
equal(action(c, obs, 12), "mount", "chase instead of repeating active buffs")
obs.mounted = true
equal(action(c, obs, 14), nil, "let Seikret navigate")
obs.distance = 12
equal(action(c, obs, 17), "dismount", "arrive at target")

c = Combat.new()
obs = sample("cDamageDown")
obs.health_ratio, obs.inventory = 0.2, {max_potion = 1, mega_potion = 6}
equal(action(c, obs, 0), "attack", "use a reachable knockdown opening before selecting a heal")
equal(action(c, sample("cBladeSlam"), 0.1), "dodge", "slam interrupts healing")
obs = sample("cSearch")
obs.weapon_type = 12
equal(action(c, obs, 5), nil, "no melee logic on ranged weapon")
obs.weapon_type, obs.bearing_deg = 1, -89
_, intent = action(c, obs, 6)
equal(intent.degrees < 0, true, "turn left")
obs.bearing_deg, obs.distance = 0, 8.5
equal(action(c, obs, 7), "approach", "reach body")
equal(action(c, obs, 8.5), "attack", "probe flank when root is inaccessible")

c = Combat.new()
obs = sample("cDamageDown")
obs.weapon_type, obs.drawn, obs.charge_level = 0, true, 0
equal(action(c, obs, 0), "charge", "great sword starts charge on knockdown")
obs.charge_level = 2
equal(action(c, obs, 1.6), nil, "hold while opening persists")
obs.charge_level = 3
equal(action(c, obs, 2.31), "release", "release at level three")
obs.charge_level = 0
equal(action(c, obs, 3.5), "charge", "chain during same opening")
obs.action_name, obs.hunter_action_name = "app.Em0156_00Action.cHookLeftWing", "app.Wp00Action.cStrongCharge"
obs.hunter_motion_bank_id, obs.hunter_motion_id, obs.hunter_action_frame = 21, 12, 10
obs.motion_bank_id, obs.motion_id, obs.action_frame, obs.facing_bearing_deg = 2, 225, 17, 0
equal(action(c, obs, 3.8), "tackle", "cancel charged posture on incoming physical wing hook")
obs.action_name, obs.distance = "app.Em0156_00Action.cWalk", 20
obs.hunter_action_name = "app.Wp00Action.cMove"
_, intent = action(c, obs, 4.6)
equal(intent.sprint, true, "sheathe and sprint in a single pursuit input")

c = Combat.new()
obs = sample("cDamageStun")
obs.weapon_type = 0
equal(action(c, obs, 0), "charge", "charge without level telemetry")
equal(action(c, obs, 2.76), "release", "deadline under overheat threshold")
equal(action(c, obs, 3.5), "charge", "charge recovery")
obs.action_name = "app.Em0156_00Action.cWalk"
equal(action(c, obs, 3.61), "release", "release before target leaves")

c = Combat.new()
obs = sample("cWalk", 80)
obs.mounted, obs.mount_navigating = true, false
obs.player_position = {x = 100, z = 20}
equal(action(c, obs, 0), nil, "allow mount to start")
obs.player_position.x = 115
equal(action(c, obs, 4), nil, "ride is making progress")
equal(action(c, obs, 7.6), "mount", "resume confirmed stopped navigation")
obs.mount_navigating = true
equal(action(c, obs, 12), "mount_accelerate", "navigation flag may stay true while stationary")
equal(action(c, obs, 16), "dismount", "one dismount after auto-move and accelerate fail")
equal(action(c, obs, 22), nil, "do not repeat dismount before seeing the rider leave")
obs.mounted = false
equal(action(c, obs, 23), "mount", "remount once after dismount is observed")
obs.mounted = true
equal(action(c, obs, 31), nil, "no repeat recovery while still at same mount location")
obs.player_position.x = 130
equal(action(c, obs, 32), nil, "actual displacement completes recovery")
c = Combat.new()
obs.mount_navigating, obs.hunter_action_name = true, "app.PlayerCommonAction.cPorterRideIdle"
obs.player_position = {x = 20, y = 1, z = 30}
equal(action(c, obs, 0), nil, "sample mounted position independent of navigation flag")
obs.player_position.z, obs.distance = 30.10, 77
equal(action(c, obs, 4), "mount", "monster movement and rider idle jitter do not imply progress")
c = Combat.new()
for i = 0, 8 do
    obs.distance = 77 + i * 2
    obs.player_position = {x = 10, y = i * 3, z = 10}
    equal(action(c, obs, i * 3.6), nil, "vertical travel on a detour must not trigger recovery")
end

c = Combat.new()
obs = sample("cSearch", 85)
obs.mounted, obs.hunter_action_name = true, "app.PlayerCommonAction.cPorterRideDash"
obs.inventory, obs.buffs = {demon_powder = 3}, {powder = 0}
equal(action(c, obs, 1), nil, "skip dust while galloping")
obs.distance = 30
obs.action_name = "app.Em0156_00Action.cGlide"
equal(action(c, obs, 2), nil, "retain pursuit of a migrating target while buffs are missing")
obs.distance, obs.action_name, obs.in_combat = 24, "app.Em0156_00Action.cSunbathing", false
equal(action(c, obs, 2.5), nil, "missing dust never triggers an early dismount")
obs.distance = 12
equal(action(c, obs, 2.8), "dismount", "dismount to strike the resting target")
obs.distance = 24
obs.mounted = false
obs.hunter_action_name = "app.PlayerCommonAction.cPorterDismountMoving"
equal(action(c, obs, 3), nil, "wait through dismount animation")
obs.hunter_action_name = "app.PlayerCommonAction.cRunStop"
equal(action(c, obs, 3.7), "use_item", "use dust on foot")
c = Combat.new()
obs.hunter_action_name, obs.distance, obs.in_combat = "app.PlayerCommonAction.cIdle", 875, false
equal(action(c, obs, 0), "mount", "mount before trying to use dust at a distant camp")

c = Combat.new()
obs = sample("cToRailgunFly", 28)
obs.weapon_type = 0
obs.motion_id, obs.action_frame = 171, 5
equal(action(c, obs, 0), "strafe", "advance sideways during measured railgun startup")
obs.action_frame = 101
equal(action(c, obs, 1.5), "dodge", "dodge near observed beam contact")
obs.motion_id, obs.action_frame = 64, 190
_, intent = action(c, obs, 5)
equal(intent.sprint, true, "recover distance during long railgun recovery")
obs = sample("cSearch", 10)
obs.aim_kind, obs.aim_bearing_deg, obs.aim_distance = "active_head", 2, 3
equal(action(c, obs, 6), "attack", "strike nearby exposed head even if root is distant")
c = Combat.new()
obs = sample("cWalk", 8)
obs.weapon_type, obs.health_ratio, obs.drawn = 0, 0.1, false
obs.inventory = {max_potion = 2}
_, intent = action(c, obs, 0)
equal(intent.side_item, "max_potion", "carry fast heal on a retreat before the next lethal hit")
c:item_rejected("max_potion", 0.05)
_, intent = action(c, obs, 0.55)
equal(intent.side_item, "max_potion", "retry rejected request after the hunter stands")
c = Combat.new()
obs = sample("cTailSlam", 15)
obs.weapon_type, obs.drawn, obs.facing_bearing_deg = 0, true, 12
obs.motion_id, obs.action_frame = 256, 108
equal(action(c, obs, 0), "guard", "guard measured frontal tail slam")
equal(action(c, obs, 0.2), nil, "hold guard through contact")
c = Combat.new()
obs = sample("cToDamageSleepFallDown", 3)
obs.weapon_type = 0
equal(action(c, obs, 0), nil, "let sleep finish before wake-up hit")
obs.action_name = "app.Em0156_00Action.cDamageSleep"
equal(action(c, obs, 1), "charge", "charge wake-up strike")
obs.max_charge = true
equal(action(c, obs, 2), "release", "respect loadout-adjusted max charge")
obs = sample("cWalk")
obs.weapon_type, obs.damage_action = 0, true
equal(action(c, obs, 3), nil, "no attack input while in damage reaction")
obs.hunter_action_name, obs.damage_action = "app.Wp00Action.cVerticalSlash", false
equal(action(c, obs, 4), nil, "allow current swing to start")
equal(action(c, obs, 4.4), "attack", "queue next swing")
c = Combat.new()
obs = sample("cWalk", 8)
obs.weapon_type, obs.aim_kind, obs.aim_bearing_deg = 0, "head", 4
obs.aim_distance, obs.aim_height, obs.bearing_deg, obs.facing_bearing_deg = 8, 4.9, 30, 124
equal(action(c, obs, 0), "approach", "do not swing at high distant head while misaligned")
obs.aim_kind, obs.aim_distance, obs.aim_height = "left_wing", 4.8, 0.5
obs.aim_bearing_deg, obs.bearing_deg, obs.facing_bearing_deg = 18, -25, -25
equal(action(c, obs, 1), "attack", "confirmed contact geometry on the left wing")
obs.action_name, obs.motion_id, obs.action_frame = "app.Em0156_00Action.cToRailgunAttack", 163, 207
equal(action(c, obs, 2), "charge", "punish observed long ground beam recovery")
c = Combat.new()
obs = sample("cWalk", 4)
obs.weapon_type, obs.melee_aim_option = 0, 0
_, intent = action(c, obs, 0)
equal(intent.focus, nil, "do not append Alt to attacks with option zero")
obs.drawn, obs.aim_active, obs.focus_active = true, false, false
obs.aim_kind = "active_head"
equal(action(c, obs, 1), "focus", "toggle once after observing inactive focus")
obs.aim_active, obs.focus_active = true, true
obs.hunter_action_name = "app.Wp00Action.cAimIdle"
_, intent = action(c, obs, 1.3)
equal(intent.action, "focus_strike", "use the active focus against an exposed head")
c = Combat.new()
obs = sample("cWalk", 11)
obs.body_attack_shapes, obs.body_attack_shape = 1, "capsule"
obs.body_attack_distance = 4.8
equal(action(c, obs, 0), "approach", "distant body shape by itself is insufficient")
obs.body_attack_distance = 3.1
equal(action(c, obs, 0.12), "dodge", "prioritize observed body shape closing on hunter")
obs = sample("cToRailgunAttack", 25)
obs.body_attack_shapes = 0
equal(action(Combat.new(), obs, 0), "dodge", "preserve shell defense when body collider is absent")
c = Combat.new()
obs = sample("cTailSlam", 14)
obs.weapon_type, obs.drawn, obs.facing_bearing_deg = 0, true, 10
obs.motion_id, obs.action_frame = 256, 110
obs.hunter_action_name, obs.hunter_motion_id = "app.Wp00Action.cVerticalSlash", 213
obs.hunter_motion_bank_id, obs.hunter_action_frame = 20, 39
equal(action(c, obs, 0), nil, "do not burn defensive request at recorded frame-39 guard failure")
obs.hunter_action_frame = 39.43
equal(action(c, obs, 0.01), "dodge", "buffer roll confirmed by the narrow frame-39.43 training probe")
c = Combat.new()
obs.hunter_action_frame = 63.43
equal(action(c, obs, 0), "guard", "held guard can bridge to frame 80")
c = Combat.new()
obs = sample("cWalk", 3)
obs.weapon_type, obs.hunter_motion_bank_id = 0, 20
obs.hunter_action_name, obs.hunter_motion_id = "app.Wp00Action.cStrongVerticalSlash", 237
obs.hunter_action_frame = 37
equal(action(c, obs, 0), nil, "withhold the failed frame-37 true charge request")
obs.hunter_action_frame = 57
equal(action(c, obs, 0.4), "attack", "use native pre-charge during observed successful frame-57 chain")
c = Combat.new()
obs.hunter_action_name, obs.hunter_motion_id = "app.Wp00Action.cVerticalSlash", 213
obs.hunter_action_frame = 30.43
equal(action(c, obs, 0), nil, "reject the measured early strong-charge input")
obs.hunter_action_frame = 36.43
equal(action(c, obs, 0.1), "attack", "buffer strong charge at the successful earlier training probe")
c = Combat.new()
obs = sample("cDamageSleep", 4)
obs.weapon_type, obs.charge_time_rate = 0, 1.1764706373
_, intent = action(c, obs, 0)
equal(intent.duration < 2.4, true, "bound charge by measured Focus-3 timing")
obs.action_name, obs.hunter_action_name = "app.Em0156_00Action.cHookRightWing", "app.Wp00Action.cCharge"
obs.drawn, obs.motion_bank_id, obs.motion_id, obs.action_frame, obs.facing_bearing_deg = true, 2, 226, 14, 0
obs.hunter_motion_id, obs.hunter_action_frame, obs.hunter_motion_bank_id = 212, 4, 20
equal(action(c, obs, 0.6), nil, "hold until measured tackle transition")
obs.hunter_action_frame = 8.2
equal(action(c, obs, 0.67), "tackle", "cancel at recorded charge phase into shoulder tackle")
c = Combat.new()
obs = sample("cWalk", 5)
obs.weapon_type, obs.drawn, obs.aim_active, obs.focus_active = 0, true, true, true
obs.hunter_action_name = "app.Wp00Action.cAimIdle"
obs.aim_kind, obs.aim_bearing_deg, obs.aim_distance = "open_wound", 2, 3
_, intent = action(c, obs, 0)
equal(intent.action, "focus_strike", "select trained piercing strike on observed close wound")
equal(intent.focus_active, true, "send only the strike button when already focused")
for _, bearing in ipairs({-55, -14, 14, 55}) do
    local chase = sample("cWalk", 20)
    chase.weapon_type, chase.bearing_deg = 0, bearing
    local kind, movement = action(Combat.new(), chase, 0)
    equal(kind, "approach", "steer without interrupting approach")
    equal(movement.sprint, true, "preserve running while steering")
    equal(movement.steer_degrees, math.max(-18, math.min(18, bearing * 0.5)), "bounded yaw correction")
end
obs = sample("cWalk", 10)
obs.bearing_deg = 28
equal(action(Combat.new(), obs, 0), "turn", "turn independently at close range")
obs.distance, obs.bearing_deg = 22, 56
equal(action(Combat.new(), obs, 0), "turn", "turn independently for large angle")
obs.action_name, obs.bearing_deg = "app.Em0156_00Action.cToRailgunAttack", 25
equal(action(Combat.new(), obs, 0), "dodge", "threat interrupts steering")
local prone = sample("cBladeSlam", 25)
prone.weapon_type, prone.health_ratio, prone.in_combat = 0, 0.40, true
prone.hunter_action_name = "app.PlayerCommonAction.cSmashSmallLandBack"
prone.move_action_enabled, prone.prone, prone.porter_call_enabled = false, true, true
prone.inventory = {max_potion = 1}
c = Combat.new()
equal(action(c, prone, 0), "rescue_mount", "one manual Seikret call on confirmed low-HP knockdown")
equal(action(c, prone, 1), nil, "no repeated rescue on the same knockdown")
equal(action(c, prone, 12), nil, "failed pickup cannot become a Q loop")
for _, name in ipairs({"cIdle", "cDownFaceUpStandUp", "cSmashMiddleBackToStandUp", "cFeintDieStand", "cDieBack"}) do
    prone.hunter_action_name = "app.PlayerCommonAction." .. name
    equal(action(Combat.new(), prone, 0) == "rescue_mount", false, "no rescue on " .. name)
end
prone.hunter_action_name = "app.PlayerCommonAction.cSmashSmallLandBack"
prone.porter_call_enabled = nil
equal(action(Combat.new(), prone, 0), nil, "unknown porter availability cannot permit rescue")
prone.porter_call_enabled, prone.prone = true, nil
equal(action(Combat.new(), prone, 0), nil, "unknown ground posture cannot permit rescue")
prone.prone, prone.move_action_enabled = true, true
equal(action(Combat.new(), prone, 0), nil, "ordinary movement still available")
prone.move_action_enabled = false
c = Combat.new()
equal(action(c, prone, 0), "rescue_mount", "begin pickup")
prone.mounted, prone.hunter_action_name = true, "app.PlayerCommonAction.cPorterRideRescueShort"
equal(action(c, prone, 0.5), nil, "wait for actual pickup animation")
prone.hunter_action_name, prone.distance = "app.PlayerCommonAction.cPorterRideIdle", 12
_, intent = action(c, prone, 1)
equal(intent.direction, "back", "ride away before using the pouch")
prone.distance = 22
_, intent = action(c, prone, 2)
equal(intent.item, "max_potion", "heal in safe riding position")
equal(intent.rescue_heal, true, "use confirmed pouch selection on rescue mount")
prone.health_ratio = 1
equal(action(c, prone, 6), nil, "resume normal pursuit after observed heal")

c = Combat.new()
obs = sample("cDamageDown", 4)
obs.weapon_type, obs.hunter_motion_id, obs.hunter_motion_bank_id, obs.hunter_action_frame = 0, 213, 20, 70
obs.hunter_action_name, obs.charge_level, obs.max_charge = "app.Wp00Action.cVerticalSlash", 3, true
equal(action(c, obs, 0), "charge", "queue strong charge after an earlier full charge")
equal(action(c, obs, .04), nil, "previous charge level cannot release the next request")
obs.hunter_action_name, obs.charge_level, obs.max_charge = "app.Wp00Action.cStrongCharge", 0, false
equal(action(c, obs, .60), nil, "next charge observed at level zero")
obs.charge_level, obs.max_charge = 3, true
equal(action(c, obs, 2.20), "release", "release after the new charge reaches level three")

obs = sample("cRoar", 6)
obs.weapon_type, obs.bearing_deg = 0, -55
obs.hunter_action_name = "app.Wp00Action.cSpiritVerticalSlash2"
equal(action(Combat.new(), obs, 0), nil, "moving aim cannot interrupt true charge recovery")
obs = sample("cWalk", 4)
obs.weapon_type, obs.bearing_deg, obs.facing_bearing_deg = 0, -32, 15
obs.aim_kind, obs.aim_distance, obs.aim_bearing_deg, obs.aim_height = "right_wing", 3.9, -47, 3.55
obs.hunter_action_name = "app.Wp00Action.cMoveStop"
_, intent = action(Combat.new(), obs, 0)
equal(intent.action, "attack", "side-facing camera does not reject a strike that is inside the hunter's blade envelope")
equal(intent.forward, false, "do not move the already-aligned hunter towards the camera")
obs = sample("cBladeSwingFly", 13.5)
obs.motion_bank_id, obs.motion_id, obs.action_frame = 2, 96, 50
equal(action(Combat.new(), obs, 0), "dodge", "flying blade swing reaches past the normal melee distance")
for _, entry in ipairs({{"cToRailgunAttack", 164, 98}, {"cToRailgunFly", 170, 94},
                          {"cToRailgunBackStepAttack", 276, 65}}) do
    obs = sample(entry[1], 23)
    obs.motion_bank_id, obs.motion_id, obs.action_frame = 50, entry[2], 4
    c = Combat.new()
    _, intent = action(c, obs, 0)
    equal(intent.action, "strafe", "hold the roll during the bank-50 railgun tell")
    equal(intent.forward, false, "do not run into the railgun axis")
    obs.action_frame = entry[3]
    equal(action(c, obs, 1.7), "dodge", "respond just before known shell creation")
end
obs = sample("cBreathAttack", 15)
obs.target_found, obs.target_profile, obs.target_anatomy = true, "generic", "rathalos"
obs.action_name, obs.motion_bank_id, obs.motion_id, obs.action_frame = "app.Em0002_00Action.cBreathAttack", 2, 76, 32
equal(action(Combat.new(), obs, 0), "dodge", "respond to the observed Rathalos fireball")
obs.action_name, obs.distance = "app.Em0002_00Action.cDamageDown", 3
obs.weapon_type = 0
equal(action(Combat.new(), obs, 0), "charge", "generic downed target permits a punish")
obs.target_hp = 0
equal(action(Combat.new(), obs, 0), nil, "stop on confirmed target death")
print("combat: " .. count .. " assertions passed")
