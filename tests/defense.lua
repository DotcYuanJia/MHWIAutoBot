-- Great Sword counter timing. Run from the repository root with Lua 5.4.
local Combat = require("orange.combat")
local count = 0
local function check(test, reason) assert(test, reason); count = count + 1 end
local function next_action(policy, obs, now)
    local intent, detail = policy:step(obs, now)
    return intent and intent.action, intent, detail
end
local function melee(move, bank, motion, frame)
    return {distance=8, bearing_deg=12, facing_bearing_deg=22, weapon_type=0, drawn=true,
        mounted=false, health_ratio=0.86, stamina_ratio=0.9, aim_kind="head",
        aim_distance=6, aim_height=1.5, aim_bearing_deg=12, move_action_enabled=true,
        hunter_action_name="app.Wp00Action.cMove", hunter_motion_bank_id=20,
        action_name="app.Em0156_00Action." .. move, motion_bank_id=bank, motion_id=motion, action_frame=frame}
end

-- de485c, 378.92s: right double sweep prep, drawn back roll, physical set 2.
local o = melee("cSlashRightDouble", 50, 180, 25)
o.hunter_action_name, o.hunter_motion_id, o.hunter_action_frame = "app.Wp00Action.cDodgeBack", 63, 29
local c = Combat.new()
local a, i = next_action(c, o, 0)
check(a == "offset" and i.duration > 1.30, "queue the offset with allowance for native roll recovery")
o.hunter_action_name = "app.Wp00Action.cIdleToParryCharge"
check(next_action(c, o, 0.60) == nil, "keep both keys held once offset startup is visible")
o.motion_bank_id, o.motion_id, o.action_frame = 2, 87, 35
o.hunter_action_name = "app.Wp00Action.cParrySlash"
check(next_action(c, o, 1.40) == nil, "do not cut the offset strike short")
o.hunter_action_name = "app.Wp00Action.cMove"
check(next_action(c, o, 2.9) ~= "offset", "one offset attempt for the same sweep")
o = melee("cSlashLeftDouble", 2, 86, 90)
check(next_action(Combat.new(), o, 0) ~= "offset", "no slow start during an active wing sweep")
o = melee("cSlashLeftDouble", 50, 179, 2)
o.health_ratio = 0.30
check(next_action(Combat.new(), o, 0) ~= "offset", "low health uses the normal defensive options")
o.health_ratio, o.facing_bearing_deg = 0.9, 130
check(next_action(Combat.new(), o, 0) ~= "offset", "no blind offset away from the target")
o.facing_bearing_deg, o.body_attack_shapes, o.body_attack_distance, o.body_attack_set = 0, 1, 1.2, 9
check(next_action(Combat.new(), o, 0) ~= "offset", "a currently close hitbox overrides windup prediction")
o, c = melee("cSlashLeftDouble", 50, 179, 29), Combat.new()
check(next_action(c, o, 0) == "offset", "eligible neutral posture can start the offset")
o.hunter_action_name, o.body_attack_set = "app.Wp00Action.cIdleToParryCharge", 2
o.body_attack_shapes, o.body_attack_distance = 1, 1.0
local reaction = next_action(c, o, 0.20)
check(reaction == "guard" or reaction == "dodge", "break windup when the actual body is already near")

-- de485c 286.84s enemy opening; subsequent hunter timings come from the
-- charge-to-tackle training probe. This is a decision test, not a live counter.
o, c = melee("cHookLeftWing", 50, 263, 2), Combat.new()
check(next_action(c, o, 0) == "charge", "begin charge on the long wing-hook setup")
o.hunter_action_name, o.action_frame = "app.Wp00Action.cIdleToCharge", 8
check(next_action(c, o, 0.084) == nil, "wait for the hunter to enter charging")
o.hunter_action_name, o.hunter_motion_id, o.hunter_action_frame = "app.Wp00Action.cCharge", 212, 8
o.action_frame = 35
check(next_action(c, o, 0.70) == nil, "do not tackle at the start of the preparatory tree")
o.motion_bank_id, o.motion_id, o.action_frame = 2, 225, 4
check(next_action(c, o, 0.81) == nil, "save tackle before the real hook reaches melee")
o.action_frame = 17
check(next_action(c, o, 1.02) == "tackle", "confirmed charge can shoulder into the physical wing hook")
check(next_action(c, o, 1.09) ~= "tackle", "no duplicate shoulder from the same charge")
o, c = melee("cHookRightWing", 50, 265, 4), Combat.new()
check(next_action(c, o, 0) == "charge", "right wing uses its own tree")
o.action_frame = 34
check(next_action(c, o, 0.58) == "release", "abandon setup when the hunter never enters charge")
check(next_action(c, o, 0.72) ~= "charge", "no loop on rejected setup")
o = melee("cHookLeftWing", 2, 225, 25)
check(next_action(Combat.new(), o, 0) ~= "tackle", "no shoulder request without a held charge")
o, c = melee("cHook", 2, 225, 1), Combat.new()
o.facing_bearing_deg, o.health_ratio = nil, 0.40
check(next_action(c, o, 0) ~= "dodge", "do not spend a roll at the start of a wing hook")
o.action_frame = 19
check(next_action(c, o, 0.30) == "dodge", "roll as the hook approaches its active frames")
o = melee("cBladeSlam", 2, 302, 5)
c = Combat.new()
c.charge_until, o.hunter_action_name = 2, "app.Wp00Action.cCharge"
check(next_action(c, o, 0) ~= "tackle", "do not trade with strong slam and lightning follow-up")
for _, spec in ipairs({
    {"cToRailgunAttack",163,98}, {"cToRailgunFly",169,94}, {"cToRailgunFly",172,94},
    {"cRailgunMiddle",246,89}, {"cRailgunMiddle",247,89},
    {"cToRailgunBackStepAttack",274,65}, {"cToRailgunBackStepAttack",277,65},
}) do
    o, c = melee(spec[1], 50, spec[2], 5), Combat.new()
    o.distance, o.bearing_deg = 66, 90
    local first, lane = next_action(c, o, 0)
    check(first == "strafe" and lane.direction == "forward" and not lane.forward,
        "cross a quarter-turn shot axis; reserve roll until its true firing variant")
    o.action_frame = spec[3]
    o.hostile_target_is_player, o.head_facing_player_deg, o.head_axis_offset = false, 78, 1.3
    check(next_action(c, o, 2) == "dodge", "a nearby firing line still threatens the hunter when the Palico is targeted")
end
o, c = melee("cRailgunShortRange", 2, 363, 16), Combat.new()
o.bearing_deg = 0
a, i = next_action(c,o,0)
check(a == "strafe" and i.direction == "back_left" and i.sprint,
    "begin diagonal clearance, including sheathing, before the short-range discharge")
o.action_name, o.motion_id, o.action_frame = "app.Em0156_00Action.cToRailgunShortRangeTakeOff",365,12
check(next_action(c,o,0.8) == "dodge", "24ae01: protect left takeoff leaf before the observed frame-18 hit")
o, c = melee("cToBladeGlideFromGroundToGroundAttack",2,167,19), Combat.new()
o.distance, o.drawn = 11, false
o.body_attack_diag = {state="no_current_request"}
a, i = next_action(c,o,0)
check(a == "strafe" and not i.forward, "reserve the roll before the approaching blade has an active nearby collider")
o.motion_id, o.action_frame, o.body_attack_set, o.body_attack_shapes = 27, 1, 7, 24
o.body_attack_distance = 7.5
next_action(c,o,0.11)
o.body_attack_distance, o.action_frame = 5.4, 4
check(next_action(c,o,0.16) == "dodge", "use measured approach velocity outside the old 4.5-metre cutoff")
o, c = melee("cTurningBite",2,129,16), Combat.new()
o.drawn, o.player_position = false, {x=0,z=0}
check(next_action(c,o,0) == "dodge", "bank-2 bite contact")
o.action_frame = 86
check(next_action(c,o,1.2) == "dodge", "separate delayed ground discharge where the hunter stayed")
o, c = melee("cBladeSwingFly",2,96,3), Combat.new()
check(next_action(c,o,0) == "dodge", "take the native frame-0-to-8 wing impact, not just the delayed spark")
local function rath(name, bank, id, frame)
    local s = melee(name,bank,id,frame)
    s.target_found, s.target_profile, s.target_anatomy = true, "generic", "rathalos"
    s.action_name = "app.Em0002_00Action." .. name
    return s
end
o,c = rath("cFlameBreathFly",2,121,19), Combat.new()
o.distance, o.drawn = 11, false
check(next_action(c,o,0) == "strafe", "move across the beam instead of spending the roll at frame 19")
o.action_frame=33
check(next_action(c,o,.24) == "dodge", "roll toward actual flame arrival at 11m")
o,c = rath("cToBandBreathTwiceShootLGround",2,425,37), Combat.new()
check(next_action(c,o,0) == "dodge", "first projectile of the ground sweep")
o.action_frame=75
next_action(c,o,.70)
o.action_frame=117
check(next_action(c,o,1.40) == "dodge", "second projectile has its own defense after a quiet gap")
o,c = rath("cDoubleTurnTailAttackRight",2,378,114), Combat.new()
o.drawn = false
check(next_action(c,o,0) == "dodge", "do not walk into first tail collision")
o.action_frame=192
check(next_action(c,o,1.3) ~= "dodge", "let hunter act between tail swings")
o.action_frame=254
check(next_action(c,o,2.35) == "dodge", "second returning tail collision")
o,c = rath("cMultiBiteRStart",50,124,63), Combat.new()
o.drawn = false
check(next_action(c,o,0) == "dodge", "bank-50 lunge telegraph leads its frame-zero bite leaf")
o,c = rath("cForwardShortKickLFly",2,108,13), Combat.new()
o.hunter_action_name, o.hunter_motion_bank_id, o.hunter_motion_id, o.hunter_action_frame =
    "app.Wp00Action.cCharge",20,212,12
c.charge_until = 2
check(next_action(c,o,0) == "tackle", "held charge can shoulder a verified light claw")
o,c = rath("cFireBurnerLandingStartFly",2,306,168), Combat.new()
o.distance, o.hunter_action_name, c.charge_until = 23, "app.Wp00Action.cCharge", 2
check(next_action(c,o,0) == "dodge", "no shoulder trade with a landing fire stream")
o,c = rath("cToVerticalKickFlyEnd",2,224,4), Combat.new()
o.hunter_action_name = "app.PlayerCommonAction.cWpMoveOff"
check(next_action(c,o,0) ~= "guard", "do not claim a frontal guard while the blade is sheathing")
-- e04d54 151.51s. The visible charge can legally accept even after the
-- original LMB tap has been released. Source 20/326 f91, active request 20.
o,c = rath("cKickFly",2,211,8), Combat.new()
o.hunter_action_name, o.hunter_motion_id, o.hunter_action_frame = "app.Wp00Action.cSpiritCharge",326,91
o.health_ratio,o.distance,o.facing_bearing_deg=.98,9,63
o.body_attack_shapes,o.body_attack_set,o.body_attack_distance=10,20,4.7
a,i = next_action(c,o,0)
check(a=="tackle" and i.confirmed_charge and o.tackle_lead_frames==10, "meet the actual moderate aerial kick from a ready true charge")
check(next_action(c,o,.12)~= "tackle", "do not double-tap an unacknowledged shoulder")
o.hunter_action_frame=30
check(next_action(Combat.new(),o,0)~="tackle", "326 f30 has no buffered strong tackle")
o.hunter_action_frame,o.body_attack_set=91,23
check(next_action(Combat.new(),o,0)~="tackle", "wrong active body request cannot authorize a tackle")
o,c = rath("cBiteFly",2,191,10), Combat.new()
o.hunter_action_name,o.hunter_motion_bank_id,o.hunter_motion_id,o.hunter_action_frame="app.Wp00Action.cStrongCharge",21,12,22
o.body_attack_shapes,o.body_attack_set,o.body_attack_distance=5,6,3.2
check(next_action(c,o,0)=="tackle", "confirmed strong-charge loop can absorb the active aerial bite")
o.health_ratio=.25
check(next_action(Combat.new(),o,0)~="tackle", "do not trade on a quarter of the health bar")
o,c = rath("cKickFly",2,211,9), Combat.new()
o.body_attack_shapes,o.body_attack_set,o.body_attack_distance=10,20,7.4
next_action(c,o,0)
o.action_frame,o.body_attack_distance=18,5.0
a,i=next_action(c,o,.12)
check(a=="guard" and o.guard_contact_eta<.3, "time guard to a closing, blockable body before it crosses the 4.5m floor")
o.guard_active,o.hunter_action_name,o.action_frame,o.body_attack_distance=true,"app.Wp00Action.cGuard",40,1.2
check(next_action(c,o,.70)=="guard", "maintain a confirmed guard through a close follow-on hit")
o,c = rath("cMultiBiteFly",2,151,7), Combat.new()
o.hunter_action_name,o.hunter_motion_id,o.hunter_action_frame="app.Wp00Action.cDodgeFront",60,12
o.cancel_pre_guard,o.body_attack_shapes,o.body_attack_set,o.body_attack_distance=true,10,9,.5
check(next_action(c,o,0)~="guard", "c92539 f12 roll: pre-guard will not transition by contact at half a metre")
o,c = rath("cRoarDiscover",4,1,20), Combat.new()
o.hunter_action_name,o.hunter_motion_id,o.hunter_action_frame="app.Wp00Action.cSpiritCharge",326,86
check(next_action(c,o,0)=="tackle", "c92539 f86: buffered shoulder reaches its opening as the roar lands")
o,c = rath("cRoarDiscover",50,141,25), Combat.new()
o.facing_bearing_deg=127
check(next_action(c,o,0)=="charge", "off-angle neutral preps a normal shoulder with sufficient roar lead")
print("defense: " .. count .. " assertions passed")
