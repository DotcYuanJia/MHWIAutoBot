-- Monster action classes, coarse response limits and authored projectile frames.
local Rules=require("orange.policy.rules")
local number=Rules.number
local Rathalos=require("orange.policy.rathalos")
local fire_window=Rathalos.fire_window
local M={}

-- Names in em0156_00_actionparam.user.3, _ActionClassList, local patch 014.
-- These describe action states, not measured hitbox or invulnerability frames.
local moves = {}
local function moveset(category, names)
    for name in names:gmatch("%S+") do moves[name] = category end
end

moveset("aim", "cRailgun cRailgunBackStep cRailgunFly")
moveset("beam", [[cToRailgunAttack cToRailgunBackStepAttack cToRailgunFly
    cRailgunMiddle cRailgunPetitFly cRailgunPetitLeftFly cRailgunPetitRightFly cRailgunPetitDouble]])
moveset("area", "cStungun cRailgunShortRange cToRailgunShortRangeTakeOff cBladeSlam cBladeSlamTired cTailSlam")
moveset("glide", [[cBladeGlide cBladeGlideFromGlide cBladeGlideFromGlideToGround
    cBladeGlideToGround cBladeGlideFromGround cToBladeGlideFromGroundAttack
    cBladeGlideFromGroundToGround cToBladeGlideFromGroundToGroundAttack]])
moveset("swing", [[cTurningBite cTailSwing cSlash cSlashLeftDouble cToSlashLeftDoubleSecond
    cSlashRightDouble cToSlashRightDoubleSecond cHook cHookLeftWing cHookRightWing
    cTailAttackBackStep cTailAttackBackStepToFly cBladeSwing cBladeSwingFly cBladeSwingFromGlide]])
moveset("opening", [[cDamageParalyse cDamageStun cDamageScarDown cDamageScarDownCombat cDamageScarDownFly
    cDamageSleep cDamageTrapFallSleep cDamageDown cDamageFallDown cDamageTrapFall cDamageTrapParalyse
    cDamageTrapIvy cDamageTrapFallStun]])
moveset("falling_asleep", "cToDamageSleepFallDown")
moveset("finished", "cDie cDieDown cDieTrapFall cCaptureTrapParalyse cCaptureTrapFall")

-- Tuning distances use the hunter-to-monster transform distance, not hitbox distance.
local threats = {aim = 65, beam = 65, area = 13, glide = 23, swing = 11}
-- b38f9a, actual hunter HP loss in motion 171 between frames 107 and 123,
-- and in motion 152 between frames 26 and 41. Lead time covers the input bridge.
local observed_evades = {
    cToRailgunFly = {[171] = {96, 132}, [169] = {98, 166}},
    cToRailgunShortRangeTakeOff = {[366] = {4, 23}, [368] = {0, 18}},
    cRailgunMiddle = {[247] = {146, 182}},
    cToBladeGlideFromGroundToGroundAttack = {[152] = {22, 61}, [26] = {15, 43}},
    cTurningBite = {[128] = {9, 34}}, cTailSlam = {[256] = {100, 138}},
    cSlashLeftDouble = {[86] = {66, 122}}, cSlashRightDouble = {[87] = {90, 125}},
    cToSlashLeftDoubleSecond = {[87] = {89, 155}},
    cToSlashRightDoubleSecond = {[86] = {89, 155}},
    cBladeSwingFly = {[96] = {43, 100}, [99] = {48, 91}}, cBladeSlam = {[315] = {84, 115}, [301] = {0, 22}},
    cBladeGlideFromGroundToGround = {[213] = {12, 37}},
    cToRailgunBackStepAttack = {[248] = {9, 32}},
}
-- All motion-tree leaves agree on projectile creation. The de485c trace
-- confirms the corresponding impacts at 116.7 / 111.4 / 83.4 frames.
local king_railgun = {}
local function railgun_trees(first, last, action, from, through, release)
    local shot = {action=action, window={from, through},release=release}
    for i = first, last do king_railgun[i] = shot end
end
-- Every candidate leaf in each bank-50 family creates the same projectile
-- at f111, f107, f101 and f78 respectively. 24ae01 was hit at 274/f87;
-- ecaab1 at 246/f115 and 277/f85, including at a range of 65 metres.
railgun_trees(163,166, "cToRailgunAttack", 98,132,111)
railgun_trees(169,172, "cToRailgunFly", 94,132,107)
railgun_trees(246,247, "cRailgunMiddle", 89,126,101)
railgun_trees(274,277, "cToRailgunBackStepAttack", 65,101,78)
-- These limits bound defense for actions that include several seconds of
-- recovery in the same class. A measured motion window takes priority.
local defense_span = {aim = 1.2, beam = 1.65, area = 1.1, glide = 1.05, swing = 1.1}

local function enemy_move(obs)
    local full = obs.action_name
    if type(full) ~= "string" then return nil end
    local rey = full:match("^app%.Em0156_00Action[%.%+]([%w_]+)$")
    if rey and obs.target_profile ~= "generic" then return rey, moves[rey] end
    if obs.target_profile ~= "generic" or not obs.target_found then return nil end
    local name = full:match("[%.%+](c[%w_]+)$")
    if not name then return nil end
    local threat, outside = fire_window(obs, "generic." .. name)
    if threat then return "generic." .. name, threat.body and "swing" or "beam" end
    if outside then return "generic." .. name end
    local class = moves[name]
    -- Shared reaction classes can advertise a punish or a completed hunt.
    -- Prefix other names so a shared motion ID cannot trigger a Rey Dau tell.
    if class == "opening" or class == "falling_asleep" or class == "finished" then
        return name, class
    end
    if name:find("^cDie") or name:find("^cCaptureTrap") then return name, "finished" end
    if name:find("^cDamageDown") or name:find("^cDamageStun") or name:find("^cDamageTrap") then
        return name, "opening"
    end
    if name:find("^cBite") or name:find("^cTailSwing") or name:find("^cAttack") then
        return "generic." .. name, "swing"
    end
    return "generic." .. name
end

local function recovery_opening(move, motion, frame, bank)
    if not number(frame) then return false end
    -- The ground beam landed by motion 163 frame 176 in b38f9a. The same
    -- state ran to frame 422, followed by motion 46. Both basic slashes hit
    -- during this recovery in 413c5d.
    if move == "cToRailgunAttack" then
        return ((bank == 50 or not bank) and number(motion) and motion >= 163 and motion <= 166 and frame >= 190)
            or ((bank == 2 or not bank) and (motion == 46 or motion == 47))
    end
    return move == "cToRailgunFly" and motion == 64 and frame >= 44
end

M.enemy_move=enemy_move
M.recovery_opening=recovery_opening
M.threats=threats
M.observed_evades=observed_evades
M.king_railgun=king_railgun
M.defense_span=defense_span
return M
