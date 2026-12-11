-- Great Sword input policy. The caller owns quest and target identity checks.
-- Call step with a fresh sensor sample and a monotonic timestamp in seconds.
local Combat = {}
Combat.__index = Combat
local great_sword_windows = require("orange.gs_windows")
local Plan = require("orange.anticipation")
local Sneak = require("orange.sneak")
local Wake = require("orange.wakeup")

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
local function railgun_trees(first, last, action, from, through)
    local shot = {action=action, window={from, through}}
    for i = first, last do king_railgun[i] = shot end
end
-- Every candidate leaf in each bank-50 family creates the same projectile
-- at f111, f107, f101 and f78 respectively. 24ae01 was hit at 274/f87;
-- ecaab1 at 246/f115 and 277/f85, including at a range of 65 metres.
railgun_trees(163,166, "cToRailgunAttack", 98,132)
railgun_trees(169,172, "cToRailgunFly", 94,132)
railgun_trees(246,247, "cRailgunMiddle", 89,126)
railgun_trees(274,277, "cToRailgunBackStepAttack", 65,101)
-- These limits bound defense for actions that include several seconds of
-- recovery in the same class. A measured motion window takes priority.
local defense_span = {aim = 1.2, beam = 1.65, area = 1.1, glide = 1.05, swing = 1.1}
local buffs = {
    {group = "drug", items = {"mega_demondrug", "demondrug"}},
    {group = "seed", items = {"might_seed"}},
    {group = "powder", items = {"demon_powder"}},
}
local function number(v)
    return type(v) == "number" and v == v and math.abs(v) < math.huge
end

-- These are bank-2 leaf frames from EM0002's own ShellCreate tracks, not
-- timestamps on the preceding bank-50 blending trees. The straight shells
-- have native speed 38. The two beams use speeds 50 and 20 respectively.
local fire_release = {
    [37]={5}, [76]={22}, [81]={22}, [100]={128}, [131]={14}, [201]={45},
    [121]={28}, [372]={28}, [306]={143},
    [357]={33,115}, [358]={33,115}, [361]={40}, [362]={40},
    [405]={35,114}, [425]={35,114}, [407]={41}, [427]={41},
}
-- body ID -> first active frame, last active frame, observed near-range bound.
-- Paired entries also carry a second entirely separate active interval.
local rathalos_body = {
    [1]={0,35,8}, [141]={0,30,10}, [151]={0,47,12}, [191]={0,27,9},
    [26]={72,84,11}, [29]={72,84,11}, [27]={0,4,10}, [28]={0,10,10},
    [30]={0,4,10}, [31]={0,10,10}, [108]={13,41,11}, [115]={13,41,11},
    [139]={4,11,10}, [140]={4,11,10}, [166]={0,22,11}, [167]={0,14,11},
    [168]={0,30,11}, [169]={0,30,11}, [211]={30,42,11,64,85},
    [222]={0,22,12}, [224]={0,10,12},
    [277]={0,13,8}, [292]={0,13,8}, [279]={50,57,8}, [294]={50,57,8},
    [181]={109,148,15}, [182]={108,147,15},
    [378]={115,138,13,259,282}, [379]={115,138,13,259,282},
    [380]={115,138,13,259,282}, [381]={115,138,13,259,282},
}
-- Windows observed in the parent tree just before an active-at-entry body
-- clip. 50/124 -> 2/292 and 50/127 -> 2/277 hit before leaf frame 5.
local rathalos_windup = {
    [124]={"cMultiBiteR",25,59,76,9}, [126]={"cMultiBiteR",25,59,79,9},
    [127]={"cMultiBiteL",25,61,80,9},
    [41]={"cDashBite",44,99,110,13},
    [84]={"cVerticalKickFly",125,148,171,12}, [85]={"cVerticalKickFly",125,148,171,12},
    [111]={"cBackStepBreathTakeOff",45,66,83,18}, [113]={"cBackStepBreathTakeOff",45,66,83,18},
}

local rathalos_names = {}
local function rath_family(fragment, ...)
    for _, id in ipairs({...}) do rathalos_names[id] = fragment end
end
rath_family("BackStepBreathTakeOff",37); rath_family("BackStepBreathFly",100)
rath_family("cBreathAttack",76,81,131); rath_family("GlideBreath",201)
rath_family("FlameBreath",121,372); rath_family("FireBurnerLandingStart",306)
rath_family("BandBreath",357,358,361,362,405,425,407,427)
rath_family("Bite",1,151,191,277,292,279,294); rath_family("ScratchFly",141)
rath_family("JumpStomp",26,29,27,28,30,31); rath_family("Kick",108,115,139,140,166,167,168,169,211,222,224)
rath_family("TailAttackLFly",181); rath_family("TailAttackRFly",182)
rath_family("DoubleTurnTailAttack",378,379,380,381)

local function fire_window(obs, move)
    if not move or not move:match("^generic%.") or not number(obs.action_frame) then return end
    if obs.target_anatomy ~= "rathalos" and not (type(obs.action_name) == "string"
        and obs.action_name:match("^app%.Em0002_00Action[%.%+]")) then return end
    local id, frame = obs.motion_id, obs.action_frame
    if not number(id) then return end
    if obs.motion_bank_id == 50 then
        local lead = rathalos_windup[id]
        if lead and move:find("generic." .. lead[1],1,true)==1 and frame >= lead[2] and frame <= lead[4] then
            return {window={lead[3],lead[4]}, phase=1, body=not move:find("Breath"), reach=lead[5]}
        end
        -- Move across the target line without committing a roll or a long
        -- slash when the hunter can already see the fireball lead-in.
        if ((id >= 54 and id <= 57 and move == "generic.cBreathAttack")
            or (id == 50 and move == "generic.cFlameBreathFly")
            or ((id == 61 or id == 62) and move == "generic.cBreathAttackFly")) and frame >= 22 then
            return {window={math.huge,math.huge}, phase=0, reach=34}
        end
        if ((id == 79 or id == 82) and move:find("ForwardShortKick",1,true))
            or ((id == 64 or id == 65) and move == "generic.cScratchFly")
            or ((id == 90 or id == 91 or id == 93) and move == "generic.cBite") then
            return {window={math.huge,math.huge}, phase=0, body=true, reach=10}
        end
        return
    end
    if obs.motion_bank_id ~= 2 then return end
    local family = rathalos_names[id]
    if not family or not move:find(family,1,true) then return end
    local releases = fire_release[id]
    if releases then
        local second = releases[2] and frame > (releases[1]+releases[2])/2
        local release = releases[second and 2 or 1]
        local mouth = math.max(0, obs.distance - 4)
        if number(obs.head_axis_along) and number(obs.head_axis_offset) then
            mouth = math.sqrt(obs.head_axis_along^2 + obs.head_axis_offset^2)
        end
        local speed = 38
        if id == 121 or id == 372 then speed, mouth = 50, math.max(mouth, obs.distance-2) end
        if id == 306 then speed = 20 end
        local travel = math.max(2, math.min(32, 60*mouth/speed))
        local impact = release + travel
        -- A ten-frame lead on the moving stream covers the dispatch/readback
        -- delay: d9dcf3 sampled 2/121 f30 immediately before the hit at f40.
        local lead = (id == 121 or id == 372) and 10 or 8
        local start = math.max(release-3, impact-lead)
        local finish = impact + (id == 306 and 32 or 14)
        -- 8c726e f73: a one-tick gap between two shots prompted Shift,
        -- leaving the hunter in cWpDodgeOff at the next impact. Continue
        -- crossing with the blade out until the next projectile takes over.
        if releases[2] and not second and frame>finish and frame>=releases[2]-45
            and obs.targeting_player~=false and number(obs.head_axis_offset)
            and obs.head_axis_offset<=12 then
            return {window={math.huge,math.huge},phase=1,reach=40}
        end
        if frame >= release-43 and frame <= finish then
            return {window={start,finish}, phase=second and 2 or 1, reach=id==306 and 46 or 40}
        end
        return nil, true
    end
    local b = rathalos_body[id]
    if b then
        local second = b[4] and frame > (b[2]+b[4])/2
        local first, last = second and b[4] or b[1], second and b[5] or b[2]
        local lead_frames = (id==181 or id==182 or b[4]) and 85 or 33
        if frame >= first-lead_frames and frame <= last+6 then
            local roll = math.max(0, first-6)
            -- 26/29 go straight into a second ground collision. The four
            -- b054e0 knockbacks are at 27/28/31 f1–14, after takeoff f75–82.
            if id == 26 or id == 29 then roll = 76 end
            if id == 151 then
                -- d9dcf3: close contact f18. In 8c726e at f13 the live
                -- shape was still 5.63 m away. The dash arrived at f30.
                roll = 10
                if obs.distance>8.25 and number(obs.body_attack_distance)
                    and obs.body_attack_distance>4.5 then roll=19 end
            end
            return {window={roll,last+4}, phase=second and 2 or 1, body=true, reach=b[3]}
        end
        return nil, true
    end
end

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

local buff_ready_actions = {cIdle = true, cRun = true, cRunStop = true, cWalk = true, cDash = true}
local slash_chain = {cVerticalSlash = true, cStrongVerticalSlash = true, cTackle = true}
local aim_ready = {cIdle = true, cRunStop = true, cMove = true, cAttackToWalk = true, cAttackToWalkLater = true}
local migrating = {cGlide = true, cSearchFly = true, cSmellSearchMaxFly = true, cSmellSearchMinFly = true}
local charging = {cCharge = true, cStrongCharge = true, cSpiritCharge = true}
local draw_directions = {"forward", "forward_right", "right", "back_right", "back", "back_left", "left", "forward_left"}

local function slash_input(obs, bearing, body_aligned)
    if obs.drawn == false then
        -- WEAPON_MOVE_ON consumes the camera-relative stick direction on the
        -- draw edge. Neutral LMB produced cWpOn with no cut in the hunt trace.
        local sector = math.floor((bearing + 22.5) / 45) % 8
        return {draw_direction = draw_directions[sector + 1]}
    end
    return {forward = not body_aligned or math.abs(bearing) <= 15}
end

local function finishing_swing(move)
    return move == "cSpiritVerticalSlash" or move == "cSpiritVerticalSlash2"
        or move == "cPenetrateSlashHigh" or move == "cPenetrateSlashHighHit"
end

local function gs_window(obs, action, route)
    if obs.weapon_type ~= 0 or (obs.hunter_motion_bank_id ~= nil and obs.hunter_motion_bank_id ~= 20) then return nil end
    local by_motion = great_sword_windows[action]
    local tracks = by_motion and by_motion[obs.hunter_motion_id]
    return tracks and tracks[route]
end

local function input_ready(obs, action, route)
    local window = gs_window(obs, action, route)
    local frame = obs.hunter_action_frame
    if not window or not number(frame) then return true end
    local first = window[1]
    -- Training recordings 3319f3 and b91011. Frame 36 rejected dodge but 39
    -- queued it until 54. Attack at 36 queued until 48. Holding R from 63.4
    -- for 0.45s reached guard at 80; a short R pulse is not equivalent.
    if action == "cVerticalSlash" and obs.hunter_motion_id == 213 then
        if route == "guard" then first = 63.4 end
        if route == "dodge" then first = 39.4 end
        if route == "strong" then first = 36.4 end
    end
    if action == "cCharge" and obs.hunter_motion_id == 212 and route == "tackle" then first = 8 end
    if window[1] == window[3] then return frame >= first end
    return frame >= first and frame <= window[3]
end

local function recovering(obs, name)
    if obs.damage_action == true then return true end
    if not name then return false end
    -- 1d496e 213.9-217.6: the actor kept the slip recovery name long
    -- after both the movement gate opened and the damage flag cleared.
    if obs.move_action_enabled == true and obs.damage_action == false and obs.prone ~= true
        and (name:match("StandUp$") or name == "cDamageEarEnd" or name == "cGuardReaction_Tech") then
        return false
    end
    return name:match("^cDamage") or name:match("^cSmash") or name:match("^cDownFace")
        or name:match("^cDie") or name:match("^cGuardReaction") or name:match("^cSlip.*StandUp")
end

function Combat.new(config)
    return setmetatable({
        opener = Sneak.new(), wake = Wake.new(config),
        config = config or {}, next_input = 0, next_evade = 0, next_mount = 0,
        retries = {}, last_move = nil, evaded = false, side = "left",
    }, Combat)
end

function Combat:emit(now, interval, action, reason, extras)
    self.next_input = now + interval
    local out = extras or {}
    -- Shift becomes Focus Strike in melee focus. The hunter remained in
    -- cAimIdle and repeatedly entered cPenetrateSlashHigh during the final
    -- retreat of 1d496e. Keep moving until the focus exit is acknowledged.
    if out.sprint and self.melee_focus then
        out.sprint = false
        out.side_item, out.item_mode = nil, nil
        if now >= (self.next_focus_exit or 0) then
            out.exit_focus = true
            self.next_focus_exit = now + .5
        end
        self.next_input = now + .12
        reason = "leave melee focus while moving"
    end
    out.action = action
    return out, reason
end

function Combat:can_use(obs, item, now)
    if obs.item_pending == true or now < (self.next_item or 0) then return false end
    local inventory = obs.inventory or {}
    if not (number(inventory[item]) and inventory[item] > 0) then return false end
    if self.config.items and self.config.items[item] == false then return false end
    local retry = self.retries[item]
    return not retry or retry.count ~= inventory[item] or now >= retry.after
end

local drinks = {potion=true, mega_potion=true}
local function item_mode(item) return drinks[item] and "drink" or "quick" end

function Combat:reserve_item(obs, item, now)
    local count = obs.inventory[item]
    local last = self.retries[item]
    -- Give the animation time to finish. A dispatch cannot establish consumption.
    local tries = last and last.count == count and last.tries + 1 or 1
    self.retries[item] = {count = count, tries = tries, after = now + (tries >= 2 and 30 or 6)}
    self.next_item = now + 0.45
end

function Combat:use(obs, item, now)
    self:reserve_item(obs, item, now)
    return {action = "use_item", item = item, item_mode = item_mode(item)}, item
end

function Combat:item_dispatched(item, now)
    -- ecaab1: mega potion HP continued to rise more than two seconds after
    -- use. This clock suppresses *another item*; the hunter can still act.
    self.next_item = now + (drinks[item] and 2.8 or 0.85)
    self.drink_walk_until = drinks[item] and self.next_item or nil
end

-- A rejected game request (for example while standing up) did not consume the item.
function Combat:item_rejected(item, now)
    local retry = self.retries[item]
    if retry then retry.after = now + 0.45 end
    self.next_item = now + 0.35
end

function Combat:buff_item(obs, now, quick_only)
    for _, buff in ipairs(buffs) do
        local remaining = (obs.buffs or {})[buff.group]
        if remaining == false or remaining == 0 then
            for _, item in ipairs(buff.items) do
                if (not quick_only or not drinks[item]) and self:can_use(obs, item, now) then return item end
            end
        end
    end
end

function Combat:heal_item(obs, now, quick_only)
    if not number(obs.health_ratio) or obs.health_ratio <= 0 or obs.health_ratio > 0.68 then return nil end
    if quick_only then return self:can_use(obs, "max_potion", now) and "max_potion" or nil end
    local healing = obs.health_ratio < 0.43 and {"max_potion", "mega_potion", "potion"}
        or {"mega_potion", "potion", "max_potion"}
    for _, item in ipairs(healing) do
        if self:can_use(obs, item, now) then return item end
    end
end

function Combat:add_side_item(movement, obs, item, now)
    if item and not (drinks[item] and movement.sprint) then
        self:reserve_item(obs, item, now)
        movement.side_item, movement.item_mode = item, item_mode(item)
    end
    return movement
end

function Combat:body_threat(obs, now)
    local distance = obs.body_attack_distance
    if not (number(obs.body_attack_shapes) and obs.body_attack_shapes > 0 and number(distance)) then
        self.body_sample, self.body_reacted = nil, nil
        return false
    end
    local before = self.body_sample
    local shape = tostring(obs.body_attack_set) .. "/" .. tostring(obs.body_attack_shape)
    local predicted = distance
    local seconds_to_body
    local fast_glide = obs.body_attack_set == 7 and (obs.target_profile == "rey_dau"
        or type(obs.action_name) == "string" and obs.action_name:match("^app%.Em0156_00Action[%.%+]") ~= nil)
    if before and before.shape == shape and now > before.at and now - before.at < 0.3 then
        local closing = math.max(0, math.min(fast_glide and 32 or 20, (before.distance - distance) / (now - before.at)))
        if closing >= 3 then seconds_to_body = math.max(0, distance - 0.5) / closing end
        -- 24ae01: set 7 closed from 7.5 to 5.4 to 0.4 m in 0.38s.
        -- A fixed 4.5m cutoff threw away the first useful approach sample.
        predicted = distance - closing * (fast_glide and 0.25 or 0.18)
    else
        self.body_reacted = nil
    end
    self.body_sample = {at = now, shape = shape, distance = distance}
    return distance < (fast_glide and 7.5 or 4.5) and predicted < (fast_glide and 2.4 or 2), seconds_to_body
end

local sweep_leaf = {
    cSlashLeftDouble = 86, cToSlashRightDoubleSecond = 86,
    cSlashRightDouble = 87, cToSlashLeftDoubleSecond = 87,
}
local offset_neutral = {cIdle=true, cAimIdle=true, cMove=true, cMoveStop=true, cWalk=true, cRunStop=true}

local function offset_delay(obs, hunter)
    if offset_neutral[hunter] and obs.move_action_enabled == true then return 0 end
    local w = gs_window(obs, hunter, "offset")
    -- 3c3715/de485c identify the back roll as 20/63; Wp00Cancel provides
    -- _Pre_PARRY_CHARGE at 25 and _PARRY_CHARGE at 57, ending at 81.
    if hunter == "cDodgeBack" and obs.hunter_motion_bank_id == 20 and obs.hunter_motion_id == 63 then
        w = {25, 57, 81}
    end
    local frame = obs.hunter_action_frame
    if w and number(frame) and frame >= w[1] and frame <= w[3] then
        return math.max(0, w[2] - frame) / 60
    end
end

function Combat:plan_offset(obs, now, move, nearby)
    local leaf = sweep_leaf[move]
    if not leaf or nearby or self.offset_tried_at == self.move_started or self.charge_until
        or obs.weapon_type ~= 0 or obs.drawn ~= true or obs.distance > 11
        or not number(obs.health_ratio) or obs.health_ratio < 0.60
        or not number(obs.stamina_ratio) or obs.stamina_ratio < 0.25
        or not number(obs.facing_bearing_deg) or math.abs(obs.facing_bearing_deg) > 52
        or not number(obs.aim_distance) or obs.aim_distance > 8 then return nil end
    local frame = obs.action_frame
    if not number(frame) then return nil end
    -- Only request 2's physical double sweep. Its leaf is active at frames
    -- 44–121, with near passes observed at 68–116. In de485c the preceding
    -- tree (179/180) ended around frame 38. Never reinterpret other bank IDs.
    local remaining
    if obs.motion_bank_id == 50 and obs.motion_id == leaf + 93 and frame <= 39 then
        remaining = 38 - frame
    elseif obs.motion_bank_id == 2 and obs.motion_id == leaf and frame <= 18 then
        remaining = -frame
    else
        return nil
    end
    local delay = offset_delay(obs, self.hunter_move)
    if not delay or delay > 0.53 then return nil end
    local contact = (delay + 1.267) * 60  -- 3319f3: press to first training hit
    if contact < remaining + 60 or contact > remaining + 115 then return nil end
    self.offset_tried_at = self.move_started
    local hold = 0.90 + delay
    self.offset_cast = {move=move, ack=now+delay+0.38, release=now+hold, finish=now+hold+1.02}
    return self:emit(now, 0.09, "offset", "offset approaching double wing sweep", {duration=hold})
end

local hook_lead = {
    cHook = {[261]=true, [262]=true},
    cHookLeftWing = {[263]=true, [264]=true},
    cHookRightWing = {[265]=true, [266]=true},
}

-- Nominal frames until a shoulder can actually start, not just the frame at
-- which the input may be buffered. Unknown charge clips are not proof.
local shoulder_starts = {
    [321]={"cStrongCharge",20,40,41}, [322]={"cStrongCharge",20,40,40},
    [326]={"cSpiritCharge",70,100,100}, [327]={"cSpiritCharge",24,44,48},
    [335]={"cCharge",45,62,76},
}
local function shoulder_delay(obs,hunter)
    if not charging[hunter] then return end
    local bank,id,f=obs.hunter_motion_bank_id,obs.hunter_motion_id,obs.hunter_action_frame
    if not number(f) then return end
    if bank==21 and ((hunter=="cCharge" and (id==10 or id==11))
        or (hunter=="cStrongCharge" and id==12) or (hunter=="cSpiritCharge" and id==15)) then return 6 end
    if bank~=20 then return end
    if hunter=="cCharge" and id==212 and f>=8 then return 5 end
    local w=shoulder_starts[id]
    if w and hunter==w[1] and f>=w[2] and f<=w[4] then return math.max(5,w[3]-f+1) end
end

local function guard_delay(obs,hunter)
    if charging[hunter] then return end
    if obs.guard_active == true then return 0 end
    local w, f = gs_window(obs,hunter,"guard"), obs.hunter_action_frame
    if w and number(f) and input_ready(obs,hunter,"guard") then
        return math.max(.075,(w[2]-f+1)/60)
    end
    if w then return end
    if hunter == nil and obs.move_action_enabled == nil then return .12 end -- older sparse samples
    if (offset_neutral[hunter] or hunter=="cAimWalk" or hunter=="cAttackToWalk" or hunter=="cAttackToWalkLater")
        and obs.move_action_enabled ~= false then return .11 end
    if obs.cancel_pre_guard == true and hunter and hunter:match("^cDodge") then return .20 end
end

local function close_set(obs, max_gap, a, b)
    return number(obs.body_attack_shapes) and obs.body_attack_shapes>0 and number(obs.body_attack_distance)
        and obs.body_attack_distance<=max_gap and (obs.body_attack_set==a or (b~=nil and obs.body_attack_set==b))
end

local rath_guard_sets = {[0]=true,[1]=true,[2]=true,[5]=true,[6]=true,[8]=true,[9]=true,[10]=true,
    [13]=true,[15]=true,[20]=true,[21]=true}
local rey_guard_sets = {[0]=true,[1]=true,[2]=true,[6]=true,[7]=true,[8]=true,[12]=true}
local function body_guard_set(obs)
    if obs.target_anatomy=="rathalos" then return rath_guard_sets[obs.body_attack_set] end
    if obs.target_profile=="rey_dau" or (type(obs.action_name)=="string" and obs.action_name:match("^app%.Em0156_00Action[%.%+]")) then
        return rey_guard_sets[obs.body_attack_set]
    end
end

local function tackle_contact(obs, move, nearby)
    local bank, id, frame = obs.motion_bank_id, obs.motion_id, obs.action_frame
    if not number(frame) then return nil end
    if type(move) == "string" and move:match("^generic%.") and type(obs.action_name) == "string"
        and obs.action_name:match("^app%.Em0002_00Action[%.%+]") then
        -- e04d54 151.51s: set 20 was already 4.7m away while the true charge
        -- was on 20/326 frame 91. Set 15 followed and damaged the hunter.
        if bank==2 and id==211 and move=="generic.cKickFly" and frame<=78 and close_set(obs,5.3,15,20) then
            return "contact", math.max(6,(frame<44 and 42 or 84)-frame)
        end
        if bank==2 and id==191 and move=="generic.cBiteFly" and frame<=24 and close_set(obs,4.8,6) then
            return "contact", math.max(5,27-frame)
        end
        if bank==2 and (id==277 or id==292) and move:find("MultiBite",1,true) and frame<=11
            and close_set(obs,4,13,21) then return "contact", math.max(5,13-frame) end
        local light = move == "generic.cBite" or move == "generic.cScratchFly" or move:find("ForwardShortKick",1,true)
        if not light then return nil end
        if bank == 50 and not nearby and fire_window(obs,move) then return "windup" end
        if bank ~= 2 or not rathalos_names[id] or not move:find(rathalos_names[id],1,true) then return nil end
        local req = obs.body_attack_set
        if id == 1 and (not nearby or req == 0 or req == 1) and frame <= 22 then return "contact" end
        if id == 141 and (not nearby or req == 5) and frame <= 22 then return "contact" end
        if (id == 108 or id == 115 or id == 139 or id == 140) and (not nearby or req == 8) then
            if (id == 108 or id == 115) and frame < 6 and not nearby then return "windup" end
            if frame <= ((id == 108 or id == 115) and 27 or 10) then return "contact" end
        end
        return nil
    end
    local hook = move == "cHook" or move == "cHookLeftWing" or move == "cHookRightWing"
    if bank == 50 and (hook or sweep_leaf[move]) and not nearby then return "windup" end
    if bank ~= 2 then return nil end
    -- Rey Dau bite request 12 is a light physical hit (9, guard power 15).
    -- Its timed ground discharge is a separate threat and never selects this route.
    if move=="cTurningBite" and (id==128 or id==129) and frame<=26 and close_set(obs,4.6,12) then
        return "contact", math.max(5,26-frame)
    end
    -- Request 6: left/right wing hook (20–44), hit sampled near 30.
    if hook and (id == 225 or id == 226) then
        if nearby and obs.body_attack_set ~= 6 then return nil end
        if frame < 11 and not nearby then return "windup" end
        if frame <= 34 then return "contact" end
    end
    -- Request 2 sweeps have a broad active phase. Prefer observed proximity
    -- or the portion where real close contacts occurred. Neither covers shells.
    if sweep_leaf[move] == id then
        if nearby and obs.body_attack_set ~= 2 then return nil end
        if frame < 57 and not nearby then return "windup" end
        if (nearby and frame >= 44 and frame <= 121) or (frame >= 57 and frame <= 103) then return "contact" end
    end
end

-- A 2/425 projectile was still in flight when the monster switched to
-- 2/427. At 56 m the hunter stopped to mount and got hit (8c726e 191.8s).
-- Cross the line through the estimated arrival, including the clip change.
local function distant_volley(self,obs,now,move)
    if not obs.target_unique_index or obs.mounted or obs.distance<25 or obs.distance>90
        or not number(obs.bearing_deg) or obs.target_anatomy~="rathalos" then
        self.volley=nil
        return
    end
    local v=self.volley
    if v and (v.uid~=obs.target_unique_index or now>v.until_at) then v=nil end
    local id,f=obs.motion_id,obs.action_frame
    if move and move:find("BandBreath",1,true) and obs.motion_bank_id==2
        and rathalos_names[id]=="BandBreath" and number(f) and obs.targeting_player~=false then
        local distance=math.max(0,obs.distance-4)
        if number(obs.head_axis_along) and number(obs.head_axis_offset) then
            distance=math.sqrt(obs.head_axis_along^2+obs.head_axis_offset^2)
        end
        for _,frame in ipairs(fire_release[id]) do
            local left=(frame-f)/60
            local arrive=left+distance/38
            if left<=.65 and arrive>=-.1 then
                v=v or {side=self.side,uid=obs.target_unique_index,until_at=now}
                v.until_at=math.max(v.until_at,now+arrive+.14)
            end
        end
    end
    self.volley=v
    if not v then return end
    obs.volley_seconds_left=v.until_at-now
    if now<(v.next_at or 0) then return nil,"crossing volley" end
    v.next_at=now+.17
    self.charge_until=nil
    local angle=obs.bearing_deg+(v.side=="left" and -90 or 90)
    local direction=draw_directions[math.floor((angle+22.5)/45)%8+1]
    local movement={direction=direction,sprint=obs.drawn==false and (obs.stamina_ratio or 1)>.18,duration=.32}
    if movement.sprint and self.hunter_move=="cDash" and (obs.health_ratio or 1)<=.55 then
        self:add_side_item(movement,obs,self:heal_item(obs,now,true),now)
    end
    return self:emit(now,.17,"strafe","cross distant fire volley",movement)
end

function Combat:defend(obs, now, move, category)
    local reach = threats[category]
    local shot = obs.motion_bank_id == 50 and king_railgun[obs.motion_id]
    local fireball = fire_window(obs, move)
    local timed_shot = shot and shot.action == move and number(obs.action_frame)
    local fire_key
    if fireball then
        fire_key = move.."/"..obs.motion_bank_id.."/"..obs.motion_id.."/"..fireball.phase.."/"..tostring(self.move_started)
        if fireball.phase == 2 and self.fire_phase ~= fire_key then self.evaded = false end
        self.fire_phase = fire_key
        shot, timed_shot = fireball, not fireball.body
        reach, category = fireball.reach, fireball.body and "swing" or "beam"
        local pending = self.rath_defense
        if pending and pending.key == fire_key then
            local posture = self.hunter_move or ""
            local ack = obs.guard_active == true or posture:match("^cGuard") or posture:match("^cDodge")
            if ack then
                self.rath_defense = nil
            elseif now >= pending.at + 0.20 and now <= pending.at + 0.65 and not pending.retry
                and obs.move_action_enabled == true and not charging[posture] then
                self.evaded, self.next_evade, self.guard_until, pending.retry = false, now, nil, true
            end
        end
    end
    if timed_shot and not fireball and obs.action_frame <= shot.window[2] + 8 then reach = 82 end
    local close_beam = move == "cRailgunShortRange" or move == "cToRailgunShortRangeTakeOff"
    local glide_contact = category == "glide"
    if move == "cTailSlam" or move == "cRailgunShortRange" or move == "cToRailgunShortRangeTakeOff" then reach = 21 end
    -- f7bbbb and c5a2e1 lost HP at 13–16m during the flying blade swing.
    if move == "cBladeSwingFly" then reach = 19 end
    local nearby_shape, body_eta = self:body_threat(obs, now)
    local prep = self.tackle_setup
    if prep then
        local posture = self.hunter_move
        local started = posture == "cIdleToCharge" or charging[posture]
        local still_safe = self.charge_until and now < prep.deadline and move == prep.move
            and number(obs.health_ratio) and obs.health_ratio >= 0.50
            and number(obs.facing_bearing_deg) and math.abs(obs.facing_bearing_deg) <= 65
            and obs.distance <= 12
        local phase = tackle_contact(obs, move, nearby_shape)
        if still_safe and phase and (
            (phase == "windup" and (started or now < prep.ack))
            or (phase == "contact" and charging[posture] and not input_ready(obs, posture, "tackle"))) then
            return nil, "preparing shoulder tackle for wing hook"
        end
        self.tackle_setup = nil
        if not (still_safe and phase == "contact" and charging[posture]) then
            self.charge_until = nil
            if not nearby_shape then return self:emit(now, 0.07, "release", "tackle setup interrupted") end
        end
    end
    local cast = self.offset_cast
    if cast then
        local hunter = self.hunter_move
        local winding = hunter == "cIdleToParryCharge" or hunter == "cParryCharge"
        local striking = hunter == "cParrySlash" or hunter == "cParrySlashForward"
        local blade_ready = striking and obs.hunter_motion_id == 476 and number(obs.hunter_action_frame)
            and obs.hunter_action_frame >= 20 and obs.hunter_action_frame <= 57
        if move == cast.move and now < cast.finish and (not nearby_shape or (obs.body_attack_set == 2 and blade_ready))
            and (winding or striking
            or (now < cast.ack and not nearby_shape)) then
            return nil, now < cast.release and "holding offset input" or "offset swing in progress"
        end
        self.offset_cast = nil
        if now < cast.release and not nearby_shape then
            return self:emit(now, 0.07, "release", "offset opportunity ended")
        end
    end
    if nearby_shape then
        category = (category == "area" and "area") or "swing"
        reach = math.huge
        move = move or "active monster hitbox"
    end
    if not nearby_shape and (obs.distance>40 or self.volley) then
        local step,why=distant_volley(self,obs,now,move)
        if why then return step,why end
    end
    if not reach or obs.distance > reach or obs.mounted == true then return nil end
    if not fireball and not nearby_shape and not timed_shot and category ~= "area" and obs.targeting_player == false then return nil end
    -- A narrowly aimed shot at the Palico can be punished from the far flank.
    if not fireball and (category == "beam" or category == "aim") and obs.hostile_target_is_player == false
        and number(obs.head_facing_player_deg) and obs.head_facing_player_deg >= 65
        and number(obs.head_axis_offset) and obs.head_axis_offset > 7 then return nil end
    local direction = category == "area" and "back" or self.side
    if fireball or timed_shot or close_beam or category == "aim" or glide_contact then
        local lane = fireball and "rath" or glide_contact and "glide" or "rail"
        if self.escape_lane ~= lane or not self.escape_seen or now - self.escape_seen > 0.65 then
            self.escape_lane, self.escape_side = lane, self.side
        end
        self.escape_seen = now
        if number(obs.bearing_deg) then
            -- Against a shot, camera-left/right only crosses the firing line
            -- if the camera happens to face the monster. Near the ground blast,
            -- also gain radial clearance before its second collision.
            local clearance = (close_beam or fireball and fireball.body) and 135 or 90
            if fireball and fireball.body and obs.motion_id==151 and obs.motion_bank_id==2 then
                clearance=90
            end
            local angle = obs.bearing_deg + (self.escape_side == "left" and -1 or 1) * clearance
            direction = draw_directions[math.floor((angle + 22.5) / 45) % 8 + 1]
        else
            direction = self.escape_side
        end
    end
    if self.guard_until and not (close_beam or timed_shot) and obs.guard_active==true
        and body_guard_set(obs) and (nearby_shape or (number(body_eta) and body_eta<=.30))
        and self.guard_until-now<.13 and now>=self.next_input then
        local face=obs.body_attack_facing_deg or obs.facing_bearing_deg
        if number(face) and math.abs(face)<48 then
            self.guard_until=now+.25
            return self:emit(now,.14,"guard","maintain confirmed guard through body contact",{duration=.32})
        end
    end
    if self.guard_until and now < self.guard_until and not (close_beam or timed_shot) then
        return nil, obs.guard_active == false and "waiting for guard stance" or "holding great sword guard"
    end
    local offset, offset_reason = self:plan_offset(obs, now, move, nearby_shape)
    if offset then return offset, offset_reason end
    local hunter = self.hunter_move
    -- de485c: first wing-hook preparatory frames preceded the 2/225,226
    -- body attack by about one second. A real charge reached tackle eligibility
    -- at about 0.70s in 3319f3. Too late, off-angle or low health: use defense.
    local lead = hook_lead[move]
    if not self.charge_until and not nearby_shape and self.tackle_tried_at ~= self.move_started
        and lead and obs.motion_bank_id == 50 and lead[obs.motion_id]
        and number(obs.action_frame) and obs.action_frame >= 0 and obs.action_frame <= 10
        and obs.weapon_type == 0 and obs.drawn == true and obs.move_action_enabled == true
        and offset_neutral[hunter] and obs.distance <= 11
        and number(obs.health_ratio) and obs.health_ratio >= 0.65
        and number(obs.stamina_ratio) and obs.stamina_ratio >= 0.25
        and number(obs.facing_bearing_deg) and math.abs(obs.facing_bearing_deg) <= 50 then
        self.tackle_tried_at = self.move_started
        self.tackle_setup = {move=move, ack=now+0.48, deadline=now+1.40}
        self.charge_until = self.tackle_setup.deadline
        return self:emit(now, 0.09, "charge", "prepare shoulder tackle for wing hook", {duration=1.50})
    end
    -- Tap-buffered strong/true charges can be active after LMB was lifted.
    -- A confirmed charge on a light claw is still a legal shoulder route.
    local live_charge = charging[hunter] and (shoulder_delay(obs,hunter) ~= nil or (self.charge_until and now < self.charge_until))
    local attack_angle = number(obs.body_attack_facing_deg) and obs.body_attack_facing_deg or obs.facing_bearing_deg
    if live_charge and obs.weapon_type == 0 and obs.drawn == true
        and number(obs.health_ratio) and obs.health_ratio >= 0.50
        and number(attack_angle) and math.abs(attack_angle) <= 65 and obs.distance <= 12 then
        local phase, budget = tackle_contact(obs, move, nearby_shape)
        if phase == "windup" then return nil, "holding charge for physical contact" end
        if phase == "contact" then
            local delay = shoulder_delay(obs,hunter)
            if delay and delay <= (budget or 30) then
                local prior = self.shoulder_request
                if prior and prior.started == self.move_started and now < prior.at + .24 then
                    return nil, "waiting for shoulder input response"
                end
                if prior and prior.started == self.move_started and prior.retry then
                    self.charge_until = nil
                else
                    self.shoulder_request = {started=self.move_started, at=now, retry=prior~=nil and prior.started==self.move_started}
                    self.charge_until = nil
                    self.evaded, self.next_evade = true, now + 0.48
                    obs.tackle_lead_frames = delay
                    return self:emit(now, 0.22, "tackle", "interrupt great sword charge for " .. move,
                        {confirmed_charge=true})
                end
            elseif hunter=="cCharge" and obs.hunter_motion_bank_id==20 and obs.hunter_motion_id==212
                and number(obs.hunter_action_frame) and obs.hunter_action_frame<8 and not nearby_shape then
                return nil, "waiting for tackle cancel"
            end
        end
    end
    local known = observed_evades[move]
    local window = known and known[obs.motion_id]
    -- In ecaab1 a roll at 2/225 frame 1 ended before the hit at
    -- frame 33. Save the fallback roll for contact after the wing tell.
    local hook_tell = obs.motion_bank_id == 50 and hook_lead[move] and hook_lead[move][obs.motion_id]
    if hook_lead[move] and obs.motion_bank_id == 2 and (obs.motion_id == 225 or obs.motion_id == 226) then
        window = {18, 43}
    end
    if timed_shot or fireball then window = shot.window end
    if move == "cBladeSwingFly" and obs.motion_bank_id and obs.motion_bank_id ~= 2 then window = nil end
    local id, frame = obs.motion_id, obs.action_frame
    local bite = move == "cTurningBite" and (id == 128 or id == 129)
    local wing = (move == "cBladeSwing" or move == "cBladeSwingFly" or move == "cBladeSwingFromGlide")
        and (id == 96 or id == 99)
    if obs.motion_bank_id == 2 and number(frame) and (bite or wing) then
        local p = obs.player_position
        local near = self.spark_start
        -- Body and ground-current contacts are separate. Bite request 12 is
        -- active at 15–26; its ground warnings spawn at 27/28 and live 1s.
        -- Wing request 5 is already active at 0–8, before its warning at 16.
        if frame <= (bite and 34 or 16) then
            window = bite and {9, 32} or {0, 13}
            if p and number(p.x) and number(p.z) and obs.distance <= 13 then
                self.spark_start = {x=p.x, z=p.z, at=self.move_started, id=id, crossed=false}
            end
        elseif near and near.at == self.move_started and near.id == id and p and number(p.x) and number(p.z) then
            if (p.x-near.x)^2 + (p.z-near.z)^2 < 25 then
                window = bite and {77, 101} or {66, 103}
                if frame >= window[1] and not near.crossed then
                    near.crossed, self.evaded = true, false
                end
            elseif not nearby_shape and frame > 48 then
                return nil
            end
        end
    end
    local timely = true
    local short_release = move == "cToRailgunShortRangeTakeOff" and obs.motion_bank_id == 2
        and (obs.motion_id == 365 or obs.motion_id == 366)
    if short_release then window = {4, 24} end  -- set 61 emitted at frame 11 on *both* clips
    local body_observed = obs.body_attack_diag and obs.body_attack_diag.state
    local before_set_zero = obs.motion_bank_id == 2 and id == 167 and number(frame) and frame < 20
    local wide_glide = glide_contact and not nearby_shape
        and (now - self.move_started <= defense_span.glide or (obs.body_attack_shapes or 0) > 0)
        and ((obs.distance > 8 and (body_observed == "no_current_request" or before_set_zero))
            or (number(obs.body_attack_distance) and obs.body_attack_distance > 4.5))
    if nearby_shape then
        timely = true
    elseif wide_glide or hook_tell or move == "cRailgunShortRange" then
        -- Three separate contacts occurred as motion 366 transitions to 368.
        -- Make room during the preceding state and save the roll for release.
        timely = false
    elseif window and number(obs.action_frame) then
        if obs.action_frame > window[2] + 8 then return nil end
        timely = obs.action_frame >= window[1] and obs.action_frame <= window[2]
    elseif now - self.move_started > defense_span[category] then
        return nil
    end
    if self.charge_until then self.charge_until = nil end
    local guard_start = obs.weapon_type == 0 and obs.drawn == true and guard_delay(obs,self.hunter_move) or nil
    local guard_angle = number(obs.body_attack_facing_deg) and obs.body_attack_facing_deg or obs.facing_bearing_deg
    -- c92539 and de485c: the R input preceded the observed precise guard by
    -- .36-.39s. Buffer earlier if the hunter is coming out of a roll, but
    -- only when the measured body is closing and the blade can face it.
    local body_guard = guard_start and body_guard_set(obs) and number(body_eta) and body_eta >= guard_start-.045
        and body_eta <= guard_start+.23 and obs.body_attack_distance <= 7
        and number(guard_angle) and math.abs(guard_angle) < 48
        and (not number(obs.stamina_ratio) or obs.stamina_ratio > .20)
        and not close_beam and not timed_shot and not wing
        and (category == "swing" or category == "area")
    if category ~= "aim" and (timely or body_guard) and (not self.evaded or ((nearby_shape or body_guard) and not self.body_reacted))
        and now >= self.next_evade then
        local facing = guard_angle
        if not number(facing) and self.aligned_at and now - self.aligned_at < 0.85 then facing = obs.bearing_deg end
        local reachable_guard = guard_start and (not number(body_eta) or body_eta+.045 >= guard_start)
            and (not number(obs.body_attack_distance) or obs.body_attack_distance > 1 or guard_start <= .12)
        local guard = reachable_guard and not close_beam and not wing and obs.weapon_type == 0 and obs.drawn == true and number(facing) and math.abs(facing) < (body_guard and 48 or 42)
            and (not number(obs.stamina_ratio) or obs.stamina_ratio > 0.16)
            and (category == "swing" or category == "area") and input_ready(obs, self.hunter_move, "guard")
        if not guard and not input_ready(obs, self.hunter_move, "dodge") then
            return nil, "waiting for defensive cancel window"
        end
        self.evaded = true
        if fire_key and (not self.rath_defense or self.rath_defense.key ~= fire_key) then
            self.rath_defense = {key=fire_key,at=now}
        end
        self.body_reacted = nearby_shape or body_guard
        self.next_evade = now + 0.64
        if guard then
            local hold = window and number(obs.action_frame)
                and math.min(1.05, math.max(0.58, (window[2] - obs.action_frame) / 60 + 0.2)) or 0.58
            self.guard_until = now + hold
            if body_guard then obs.guard_contact_eta = body_eta end
            local reason = (nearby_shape or body_guard) and "guard approaching monster collider" or "guard frontal " .. move
            return self:emit(now, 0.12, "guard", reason, {duration = hold + 0.07})
        end
        return self:emit(now, 0.15, "dodge", nearby_shape and "evade approaching monster collider" or move,
            {direction = direction})
    end
    if now >= self.next_input then
        local advance = not fireball and not timed_shot and not glide_contact and category ~= "area" and obs.distance > 10 and number(obs.bearing_deg)
            and math.abs(obs.bearing_deg) <= 48
        local stamina_ok = not number(obs.stamina_ratio) or obs.stamina_ratio >= 0.22
        local escape_sprint = not nearby_shape and not timely and
            (move == "cRailgunShortRange" or timed_shot and obs.action_frame < shot.window[1] - 48)
        -- A shift input between the two shots of 2/358 locked the hunter in
        -- cWpMoveOff through the second roll. Allow a sidestep with sword out.
        if fireball and fire_release[id] and fire_release[id][2] then escape_sprint = false end
        local movement = {direction=direction, forward=advance, sprint=(obs.drawn == false or escape_sprint) and stamina_ok, duration=0.38}
        -- While already running clear of a tell, a max potion can ride on
        -- that same movement. Rolls, counters and guards above stay exclusive.
        local clear = not nearby_shape and not advance and obs.distance >= 12
            and (category == "aim" or category == "area" or timed_shot)
            and (not number(obs.body_attack_distance) or obs.body_attack_distance >= 8)
        if clear and movement.sprint and obs.mounted == false and number(obs.health_ratio) and obs.health_ratio <= 0.55
            and (self.hunter_move == "cDash" or self.hunter_move == "cRun") then
            self:add_side_item(movement, obs, self:heal_item(obs, now, true), now)
        end
        return self:emit(now, 0.18, "strafe", move, movement)
    end
    return nil, "defending"
end

function Combat:rescue_knockdown(obs, now, hunter_move)
    if not hunter_move then return nil end
    if hunter_move:match("^cDie") or hunter_move:match("^cFeintDie")
        or hunter_move:find("Respawn", 1, true) then
        self.rescue, self.rescue_attempted = nil, nil
        return nil
    end
    if not number(obs.health_ratio) then return nil end
    if obs.mounted == true and self.rescue then
        local rescue = self.rescue
        rescue.riding_since = rescue.riding_since or now
        if obs.health_ratio >= 0.68 then
            self.rescue, self.rescue_attempted = nil, nil
            return nil
        end
        if hunter_move:find("Rescue", 1, true) or hunter_move:match("^cPorterRideStart") then
            return nil, "Seikret picking up hunter"
        end
        if now < self.next_input then return nil, "recovering on Seikret" end
        if obs.distance < 18 then
            if not number(obs.bearing_deg) then return nil, "waiting for safe rescue direction" end
            local bearing = obs.bearing_deg
            local direction = math.abs(bearing) < 45 and "back" or math.abs(bearing) > 135 and "forward"
                or (bearing > 0 and "left" or "right")
            return self:emit(now, 0.21, "strafe", "ride clear to heal", {direction = direction, sprint = true, duration = 0.35})
        end
        -- Mounted item requests can be ignored during a gallop. Give the rider
        -- a chance to settle; fall back to ground healing only at a safe distance.
        if now - rescue.riding_since > 15 and obs.distance >= 18 then
            self.rescue = nil
            return self:emit(now, 0.45, "dismount", "dismount clear of target to heal")
        end
        if hunter_move == "cPorterRideDash" then return nil, "slowing for rescue heal" end
        for _, item in ipairs({"max_potion", "mega_potion", "potion"}) do
            if self:can_use(obs, item, now) then
                local intent, detail = self:use(obs, item, now)
                intent.rescue_heal = true
                return intent, detail
            end
        end
        return nil, "waiting for rescue heal"
    end
    if obs.in_combat == true and obs.mounted == false and obs.prone == true and obs.move_action_enabled == false
        and obs.porter_call_enabled == true and obs.health_ratio > 0 and obs.health_ratio < 0.43
        and recovering(obs, hunter_move) and not hunter_move:find("StandUp", 1, true)
        and not self.rescue_attempted and not self.rescue then
        self.rescue_attempted, self.rescue = true, {requested = now}
        self.charge_until = nil
        return self:emit(now, 0.20, "rescue_mount", "call Seikret for downed hunter")
    end
    if self.rescue and not self.rescue.riding_since and now - self.rescue.requested > 10 then self.rescue = nil end
    if obs.mounted == false and obs.prone == false and obs.move_action_enabled == true
        and not recovering(obs, hunter_move) then
        self.rescue_attempted = nil
        if self.rescue and self.rescue.riding_since then self.rescue = nil end
    end
    return nil
end

-- Bank 4 voice shells last 0.15 s. The animation number is shared across
-- species, but the release frame differs. The bank 50 lead-in is only for
-- positioning and buffering a charge. Final timing uses the actual leaf.
local function roar_lead(obs, move)
    local bank, id, frame = obs.motion_bank_id, obs.motion_id, obs.action_frame
    if not number(frame) then return end
    if obs.target_anatomy == "rathalos" then
        if move == "generic.cRoarDiscover" then
            if bank == 50 and (id == 140 or id == 141) then return 115 - frame end
            if bank == 4 and id == 1 then return 35 - frame end
        elseif move == "generic.cRoarDiscoverFly" then
            if bank == 50 and (id == 145 or id == 146) then return 85 - frame end
            if bank == 4 and id == 101 then return 20 - frame end
        end
    elseif bank == 4 then
        if move == "cRoar" and id == 1 then return 119 - frame end
        if move == "cRoarFly" and id == 101 then return 87 - frame end
    end
end

local function frame_ready(obs, hunter, route)
    local w = gs_window(obs, hunter, route)
    if w and number(obs.hunter_action_frame) then
        return input_ready(obs, hunter, route) and obs.hunter_action_frame + 7 >= w[2]
    end
    return not finishing_swing(hunter) and not slash_chain[hunter] and obs.move_action_enabled ~= false
end

function Combat:answer_roar(obs, now, move)
    local left = roar_lead(obs, move)
    if not left or left < -10 or obs.distance > 24 or obs.mounted or obs.weapon_type ~= 0 then
        self.roar_answer, self.roar_input_at, self.roar_retried, self.roar_prepared = nil, nil, nil, nil
        return
    end
    obs.roar_frames_left = left
    local hunter = self.hunter_move
    if self.roar_answer then
        obs.roar_response = self.roar_answer
        if self.roar_answer=="tackle" and charging[hunter] and not self.roar_retried
            and self.roar_input_at and now-self.roar_input_at>=.13 then
            local delay = shoulder_delay(obs,hunter)
            if delay and left >= delay and left <= 12 then
                self.roar_retried = true
                return self:emit(now,.1,"tackle","retry unacknowledged roar tackle",{confirmed_charge=true})
            end
        end
        return nil, "hold through roar"
    end
    if left < -2 then return nil, "roar still active" end
    local face = obs.facing_bearing_deg
    local aimed = number(face) and math.abs(face) <= 54
    local stamina = not number(obs.stamina_ratio) or obs.stamina_ratio > .18
    -- Hold an existing charge through the tell. Tackle requires the actual
    -- charge action, not just a queued LMB or the preceding swing's level.
    if charging[hunter] then
        local delay = shoulder_delay(obs,hunter)
        if delay and left <= math.max(18,delay+3) and left >= delay-1 then
            self.roar_answer, self.charge_until, self.roar_input_at = "tackle", nil, now
            obs.tackle_lead_frames = delay
            return self:emit(now, .22, "tackle", "shoulder through roar", {confirmed_charge=true})
        end
        if not self.charge_until and left > 18 then
            local hold = math.min(2.2, left / 60 + .12)
            self.charge_until, self.charge_action = now + hold, hunter
            return self:emit(now, .08, "charge", "sustain charge for roar", {duration=hold+.08})
        end
        return nil, "waiting for roar tackle"
    end
    local guard = gs_window(obs,hunter,"guard")
    local queue_guard = guard and number(obs.hunter_action_frame) and input_ready(obs,hunter,"guard")
        and obs.hunter_action_frame < guard[2] and left >= guard[2]-obs.hunter_action_frame
        and left <= guard[2]-obs.hunter_action_frame+8
    if queue_guard and aimed and stamina then
        self.roar_answer, self.charge_until = "guard", nil
        return self:emit(now,.18,"guard","buffer roar guard through swing recovery",
            {duration=left/60+.25})
    end
    if left > 17 then
        if self.charge_until then return nil, "waiting for queued roar charge" end
        -- Queue a stronger charge only when its own shoulder route will
        -- open in time. 326 still had no shoulder at f30 in e04d54.
        local route = hunter == "cVerticalSlash" and "strong" or hunter == "cStrongVerticalSlash" and "spirit"
        if route and left >= (route == "strong" and 55 or 110) and gs_window(obs,hunter,route)
            and input_ready(obs,hunter,route) and obs.distance <= 10 then
            local hold = left / 60 + .15
            self.charge_until = now + hold
            self.charge_action = route == "strong" and "cStrongCharge" or "cSpiritCharge"
            return self:emit(now, .1, "charge", "buffer charge for roar tackle", {duration=hold+.08})
        end
        if not aimed and left>=61 and left<=110 and obs.drawn==true and offset_neutral[hunter]
            and obs.move_action_enabled==true and number(obs.health_ratio) and obs.health_ratio>=.55
            and not self.roar_prepared and not self.charge_until and obs.distance<=14 then
            -- 3319f3: idle -> cCharge -> cTackle in .783s. Avoid turning a
            -- drawn blade across the roar once its release is imminent.
            local hold = left/60+.15
            self.roar_prepared, self.charge_until, self.charge_action = true, now+hold, "cCharge"
            return self:emit(now,.10,"charge","prepare shoulder for off-angle roar",{duration=hold+.08})
        end
        if now >= self.next_input and not charging[hunter] and not finishing_swing(hunter)
            and not slash_chain[hunter] and obs.move_action_enabled ~= false and number(obs.bearing_deg) then
            if math.abs(obs.bearing_deg) > 26 and not aimed then
                return self:emit(now,.09,"turn","face roar source",{degrees=math.max(-65,math.min(65,obs.bearing_deg))})
            end
            if obs.distance > 8 or not aimed then
                return self:emit(now,.11,"approach","line up roar defense",{duration=.14})
            end
        end
        return nil, "reserve roar response"
    end
    if left > 11 then return nil, "time the roar guard" end
    self.charge_until = nil
    if aimed and stamina and frame_ready(obs,hunter,"guard") then
        self.roar_answer = "guard"
        return self:emit(now,.20,"guard","time guard against roar",{duration=.43})
    end
    if left <= 6 and stamina and frame_ready(obs,hunter,"dodge") then
        self.roar_answer = "dodge"
        return self:emit(now,.17,"dodge","roll through unguardable roar window",{direction=self.side})
    end
    return nil, "waiting for roar cancel"
end

function Combat:cancel_swing(obs, now, hunter)
    if self.recovery_sent or obs.drawn ~= true or not number(obs.hunter_action_frame)
        or not gs_window(obs, hunter, "dodge") or not input_ready(obs, hunter, "dodge")
        or obs.cancel_pre_dodge == false or now < self.next_evade
        or (number(obs.stamina_ratio) and obs.stamina_ratio < .25) then return end
    local finisher = hunter == "cSpiritVerticalSlash2" and obs.hunter_motion_id == 248
    local reach = obs.aim_distance or obs.distance
    local far = reach >= 7 or obs.aim_reachable == false
    local missed = slash_chain[hunter] and not self.stroke_hit and number(obs.hit_count)
        and now - self.hunter_since >= .25 and far
    if not finisher and not missed then return end
    -- A 248 finisher hit at 100-111 and ran until 361. Buffer a roll at
    -- 150 for the 167 cancel. Whiffs must also clear their actual hit phase.
    local angle = obs.aim_bearing_deg or obs.bearing_deg
    if not number(angle) then return end
    if reach >= 11 and math.abs(angle) <= 40 and not self.melee_focus
        and obs.move_action_enabled == true and obs.hunter_action_frame >= gs_window(obs,hunter,"dodge")[2] then
        self.sprint_chase, self.recovery_sent = true, true
        return self:emit(now, .16, "approach", "sheathe and chase after swing",
            {sprint=true, duration=.36, steer_degrees=angle*.5})
    end
    local offset = reach < 3.5 and (self.side == "left" and -90 or 90) or 0
    if obs.health_ratio and obs.health_ratio < .35 then offset = 135 end
    local direction = draw_directions[math.floor((angle + offset + 22.5) / 45) % 8 + 1]
    self.recovery_sent = true
    return self:emit(now,.18,"dodge",finisher and "roll out of true slash recovery" or "roll after missed slash",
        {direction=direction, duration=.14})
end

function Combat:prepare_move(obs, now, preparation, plan)
    local hunter = self.hunter_move
    if obs.move_action_enabled == false or obs.guard_active then return end
    if self.guard_until and now < self.guard_until then return nil, "maintain guard during transition" end
    if preparation == "align" then
        if math.abs(obs.bearing_deg) > 24 then
            return self:emit(now, .10, "turn", "align for expected roar",
                {degrees=math.max(-65,math.min(65,obs.bearing_deg))})
        end
        return self:emit(now,.10,"approach","prepare for state change",{duration=.13})
    end
    local eta = plan.event_frames
    local aligned = number(obs.facing_bearing_deg) and math.abs(obs.facing_bearing_deg) < 45
    local stamina = not number(obs.stamina_ratio) or obs.stamina_ratio >= .22
    -- Only a matched early melee clip with an active-at-entry successor
    -- warrants a guard ahead of the transition. Its arrival can be interrupted.
    -- c92539: cWpOff still advertised drawn=true at 187.75 s.
    local delay=guard_delay(obs,hunter)
    if preparation == "sidestep" and plan.kind == "melee" and eta and eta <= 13
        and plan.transition_frames > 0 and obs.distance <= 9 and obs.drawn and aligned
        and stamina and delay and delay<=eta/60+.045 and obs.targeting_player ~= false then
        self.guard_until = now + .42
        return self:emit(now,.1,"guard","brace before contact motion",{duration=.48})
    end
    if not (offset_neutral[hunter] or buff_ready_actions[hunter] or hunter=="cDashStop"
        or hunter=="cAttackToWalk" or hunter=="cAttackToWalkLater" or slash_chain[hunter]) then return end
    -- A quiet interval may permit a single advancing cut, but cannot cover
    -- the full strong-to-true chain. Reserve that chain for a real opening.
    local short = plan.kind == "follow_melee" or plan.kind == "follow_shot"
    if short and obs.aim_reachable and number(obs.aim_distance) and obs.aim_distance <= 4.2
        and not slash_chain[hunter] and not obs.drawn and plan.transition_frames
        and plan.transition_frames > 32 then return end
    local lateral = preparation == "cross" and 90 or 112
    local angle = obs.bearing_deg + (self.side == "left" and -lateral or lateral)
    local direction = draw_directions[math.floor((angle+22.5)/45)%8+1]
    local run = stamina and (obs.drawn == false or (plan.motion==306 and eta and eta >= 115))
    return self:emit(now,.12,"strafe",preparation=="cross" and "cross predicted fire lane" or "sidestep predicted chain",
        {direction=direction,sprint=run,duration=.24})
end

function Combat:step(obs, now)
    if type(obs) ~= "table" or not number(now) then return nil, "invalid sample" end
    local unavailable = (number(obs.health_ratio) and obs.health_ratio <= 0) or
        (not number(obs.distance) or obs.distance < 0)
    if unavailable then
        self.wake.run=nil
        if number(obs.health_ratio) and obs.health_ratio <= 0 then self.rescue, self.rescue_attempted = nil, nil end
        if self.charge_until then
            self.charge_until = nil
            return self:emit(now, 0.1, "release", "hunter or target unavailable")
        end
        return nil, "waiting for hunter and target"
    end
    local move, category = enemy_move(obs)
    local plan = Plan.read(obs, now)
    obs.combat_plan = plan
    local prepare = Plan.prepare(obs, plan)
    if plan then plan.prepare = prepare end
    -- A bank-50 bite is still winding up. Defer the generic first-frame
    -- roll while the real attack track has not started.
    if plan and plan.kind == "melee" and obs.motion_bank_id == 50 and category == "swing"
        and obs.target_anatomy == "rathalos" and not fire_window(obs,move) then category = nil end
    local hunter_move = type(obs.hunter_action_name) == "string" and obs.hunter_action_name:match("([%w_]+)$") or nil
    self.melee_focus = obs.drawn == true and (obs.focus_active == true or hunter_move == "cAimIdle"
        or (obs.aim_active == true and obs.aim_type == 3))
    if hunter_move ~= self.hunter_move then
        self.hunter_move, self.hunter_since = hunter_move, now
        self.chain_attempts, self.next_chain = 0, now
        self.recovery_sent, self.stroke_hit, self.stroke_count = nil, false, obs.hit_count
    end
    if self.stroke_count and obs.hit_count and obs.hit_count > self.stroke_count then self.stroke_hit = true end
    local rescue, rescue_reason = self:rescue_knockdown(obs, now, hunter_move)
    if rescue_reason then return rescue, rescue_reason end
    if recovering(obs, hunter_move) then
        if self.charge_until then
            self.charge_until = nil
            return self:emit(now, 0.1, "release", "hunter interrupted")
        end
        return nil, "hunter recovering from hit"
    end
    local frame = obs.action_frame
    if recovery_opening(move, obs.motion_id, frame, obs.motion_bank_id) or (obs.in_combat == false
        and (move == "cSunbathing" or move == "cToSunbathingEnd")) then category = "opening" end
    if self.last_move ~= move or not self.move_started then
        self.move_started = now
    end
    -- d9dcf3 kept the transition class for 41 s. Loop 4/40 is already
    -- asleep. Bound the fallback for missing transition telemetry as well.
    if category == "falling_asleep" and ((obs.motion_bank_id == 4 and obs.motion_id == 40)
        or now - self.move_started >= 7) then category = "opening" end
    -- A grounded Rathalos remains down 8.5-8.9 s across motions 25/15/16.
    -- Spend the first two inputs on advancing the chain. Reserve charge
    -- time for the second hit of the finisher while enough time remains.
    local falling = plan and plan.kind == "topple"
    local toppled = obs.target_anatomy == "rathalos" and (move == "generic.cToDamageFallDown" or falling)
    local down_window = toppled and obs.motion_id ~= 16 and now-self.move_started < 6.6
    if toppled then
        local early = now - self.move_started < 4.1 and obs.motion_id ~= 16
        local queued = self.charge_until and (self.charge_action == "cSpiritCharge" or down_window)
        if queued or (early and hunter_move == "cStrongVerticalSlash") then
            category = "opening"
        elseif falling then
            category = nil
        end
    end
    if self.last_move ~= move or (obs.motion_id and self.enemy_motion ~= obs.motion_id)
        or (number(frame) and number(self.frame) and frame + 2 < self.frame) then
        if self.evaded then self.side = self.side == "left" and "right" or "left" end
        self.last_move = move
        self.evaded = false
    end
    self.frame, self.enemy_motion = frame, obs.motion_id
    if category == "finished" or (number(obs.target_hp) and obs.target_hp <= 0) then
        if self.charge_until then
            self.charge_until = nil
            return self:emit(now, 0.1, "release", "target finished")
        end
        return nil, "target finished"
    end
    local reaction, cue = self:answer_roar(obs,now,move)
    if cue then return reaction, cue end
    -- Threat transitions can interrupt movement and item recovery delays.
    local defense, reason = self:defend(obs, now, move, category)
    if reason then return defense, reason end
    if self.wake.run or Wake.sleeping(obs) then
        local action, note = self.wake:step(obs, now, hunter_move)
        if note then
            self.charge_until, self.charge_action = nil, nil
            self.next_input = now
            return action, note
        end
    elseif not self.charge_until then
        local action, note, report = self.opener:step(obs,now)
        obs.sneak_report = report
        if report.handled then return action, note end
    end
    if self.charge_until then
        -- Patch 014 wp00globalactionparam: LV3 at 2.30 s, overcharge at 3.00 s.
        -- Focus and animation startup change the time, so prefer the observed level.
        local level = obs.charge_level or 0
        local started = not self.charge_action or not hunter_move or hunter_move == self.charge_action
        local ready = started and (level >= 3 or obs.max_charge == true)
        local charge_distance = number(obs.aim_distance) and obs.aim_distance or obs.distance
        if category == "opening" and charge_distance <= 9 and not ready and now < self.charge_until then
            return nil, "charging great sword"
        end
        self.charge_until = nil
        return self:emit(now, 0.42, "release", "release great sword charge")
    end
    if now < self.next_input then return nil, "input settling" end
    local cancel, why = self:cancel_swing(obs, now, hunter_move)
    if cancel then return cancel, why end
    -- Navigation cannot take over a committed finisher. Guard and dodge have
    -- already had a chance to use the measured cancel paths above.
    if finishing_swing(hunter_move) then return nil, "great sword finishing swing" end
    if charging[hunter_move] then return nil, "great sword charge already underway" end
    if hunter_move == "cWpMoveOn" then return nil, "moving draw underway" end
    if hunter_move == "cIdleToCharge" then return nil, "slash startup" end
    if slash_chain[hunter_move] then
        local follow = hunter_move == "cStrongVerticalSlash" and "spirit" or "strong"
        if gs_window(obs,hunter_move,follow) and not input_ready(obs,hunter_move,follow) then
            return nil, "protect swing until combo window"
        end
    end
    if prepare then
        local movement, detail = self:prepare_move(obs,now,prepare,plan)
        if detail then return movement, detail end
    end

    local distance = obs.distance
    local cruising = obs.mounted == true and type(obs.hunter_action_name) == "string"
        and obs.hunter_action_name:match("cPorterRideDash$") ~= nil
    local item_safe = move and not prepare and (not threats[category] or distance > threats[category] + 6)
        and (not number(obs.body_attack_distance) or obs.body_attack_distance > 8)
    local before_contact = obs.in_combat == false or (obs.in_combat == nil and distance >= 42)
    local item_on_foot = obs.mounted == false and obs.drawn ~= true
        and (hunter_move == nil or buff_ready_actions[hunter_move] or hunter_move == "cMove"
            or hunter_move == "cMoveStop" or hunter_move == "cDashStop")
    local stationary = hunter_move == nil or hunter_move == "cIdle" or hunter_move == "cRunStop"
        or hunter_move == "cMoveStop" or hunter_move == "cDashStop"
    -- An expired meal dropped the hunter's cap from 150 to 100 in 1d496e.
    -- Use an ordinary carried steak away from combat before mounting.
    if before_contact and distance >= 45 and obs.mounted == false and obs.drawn == false
        and number(obs.max_health) and obs.max_health < 150 then
        if obs.pending_item_name == "well_done_steak" then return nil, "finishing meal at camp" end
        if stationary and not self.meal_attempted and self:can_use(obs, "well_done_steak", now) then
            self.meal_attempted = true
            return self:use(obs, "well_done_steak", now)
        end
    end
    -- The long drink can be used en route. Start short buffs nearer the encounter.
    local buff = self:buff_item(obs, now)
    -- A pop-up camp starts the hunter already on a galloping Seikret. In
    -- ecaab1 the first engagement started with all three timers at zero.
    -- Select the item during automatic travel while there is still room to
    -- finish the animation. The Seikret keeps following its assigned target.
    if cruising and buff == "might_seed" and (obs.buffs or {}).powder == 0
        and self:can_use(obs, "demon_powder", now) then
        buff = "demon_powder"
    end
    if buff and cruising and obs.mount_navigating == true and obs.in_combat == false
        and obs.drawn == false and distance >= 78
        and (distance <= 260 or buff == "mega_demondrug" or buff == "demondrug") then
        local intent, detail = self:use(obs, buff, now)
        intent.riding_buff = true
        return intent, detail
    end
    if obs.mounted == false and hunter_move and
        (hunter_move:match("^cPorterDismount") or hunter_move:match("^cFastTravel") or hunter_move == "cPorterRideRespawn") then
        return nil, "landing"
    end
    -- At camp and before contact the hunter can finish stationary preparations.
    -- Once engaged, geometric reach and the ordinary attack path take priority.
    if before_contact and not migrating[move] and item_safe and item_on_foot and stationary and distance >= 20
        and (distance < 42 or not number(obs.bearing_deg) or not hunter_move) then
        local item = self:heal_item(obs, now) or buff
        if item then return self:use(obs, item, now) end
    end
    if obs.mounted == true then
        if item_safe and not cruising and distance >= 23 and hunter_move == "cPorterRideIdle" then
            local heal = self:heal_item(obs, now)
            if heal then return self:use(obs, heal, now) end
        end
        -- In f7bbbb a buff stop at 31m let the still-migrating target gain
        -- another 244m. Stay mounted until the migration animation ends.
        if not migrating[move] and distance <= 13 and now >= self.next_mount then
            self.ride_point, self.ride_recovery = nil, nil
            self.next_mount = now + 1.6
            return self:emit(now, 0.25, "dismount", "arrived")
        end
        local p = obs.player_position
        if not p or not number(p.x) or not number(p.z) or hunter_move == "cPorterRideStart" then
            self.ride_point = nil
            return nil, "riding to target"
        end
        local function moved_from(point, limit)
            local dy = number(p.y) and number(point.y) and p.y - point.y or 0
            return (p.x-point.x)^2 + dy^2 + (p.z-point.z)^2 >= limit^2
        end
        if self.ride_recovery then
            if not moved_from(self.ride_recovery, 8) then return nil, "waiting for remount progress" end
            self.ride_recovery = nil
        end
        -- Navigation can remain true throughout a stationary cPorterRideIdle.
        -- Displacement in any direction counts, including detours and climbing.
        local last = self.ride_point
        if not last or moved_from(last, 1.8) then
            self.ride_point = {x = p.x, y = p.y, z = p.z, at = now, attempts = 0}
        elseif now - last.at >= 3.5 and now >= self.next_mount then
            last.at, last.attempts = now, (last.attempts or 0) + 1
            if last.attempts == 1 then return self:emit(now, 0.25, "mount", "resume Seikret auto-move") end
            if last.attempts == 2 then
                return self:emit(now, 0.45, "mount_accelerate", "accelerate stationary Seikret", {duration = 0.40})
            end
            self.ride_recovery = {x = p.x, y = p.y, z = p.z}
            self.next_mount = now + 1.6
            return self:emit(now, 0.30, "dismount", "dismount stationary Seikret once")
        end
        return nil, "riding to target"
    end
    self.ride_point = nil
    if self.ride_recovery and not self.ride_recovery.remount_sent and distance > 13 then
        if now < self.next_mount or (hunter_move and hunter_move:match("^cPorterDismount")) then
            return nil, "waiting for dismount to finish"
        end
        self.ride_recovery.remount_sent = true
        self.next_mount = now + 4
        return self:emit(now, 0.25, "mount", "remount to resume pursuit")
    end
    local remount_distance = obs.encounter_active and 55 or 42
    if (distance >= remount_distance or migrating[move] and distance >= 23) and obs.mounted == false then
        if now >= self.next_mount then
            self.next_mount = now + 4
            return self:emit(now, 0.25, "mount", "follow quest target")
        end
        return nil, "waiting for Seikret"
    end
    local bearing = obs.bearing_deg
    local aim_on_part = obs.aim_kind and number(obs.aim_distance) and number(obs.aim_bearing_deg)
        and (not obs.aim_age or obs.aim_age <= 0.20)
    if aim_on_part then
        distance, bearing = obs.aim_distance, obs.aim_bearing_deg
    end
    if not number(bearing) then return nil, "waiting for target bearing" end
    local angle = math.abs(bearing)
    local tolerance = distance <= 7 and 24 or 14
    local steer
    -- The target point is inside the body. After walking up against a large
    -- monster's flank, a short probing strike can connect before that point.
    if not self.progress_at or math.abs(distance - self.progress_distance) > 0.9 then
        self.progress_at, self.progress_distance = now, distance
    end
    local stalled = now - self.progress_at >= 1.25
    local reach = self.config.reach or (obs.target_profile == "generic" and 4.5 or 7.5)
    local in_reach = distance <= reach or (stalled and distance <= reach + 1.5)
    local body_aligned = false
    local correction
    if aim_on_part and number(obs.aim_height) and obs.weapon_type == 0 then
        -- The native support hunter's strong-charge evaluator checks an AABB
        -- from (-2,-0.5,0) to (2,3.5,4.5) against the body collider. Aim
        -- samples are joint centers. Allow a small margin for the collider.
        local horizontal = math.sqrt(math.max(0, distance * distance - obs.aim_height * obs.aim_height))
        local hunter_angle = bearing
        if number(obs.facing_bearing_deg) and number(obs.bearing_deg) then
            hunter_angle = (obs.facing_bearing_deg + bearing - obs.bearing_deg + 180) % 360 - 180
        end
        local radians = math.rad(hunter_angle)
        local forward, lateral = horizontal * math.cos(radians), horizontal * math.sin(radians)
        local height_ok = obs.aim_height >= -1.0 and obs.aim_height <= 3.7
        -- The measured sheathed cRun/cDash draw advances before its hit
        -- (both hit the cart from 6.4 m). Keep the shorter reach for a
        -- stationary hunter, broadside movement and elevated targets.
        local moving_draw = obs.drawn == false and (hunter_move == "cRun" or hunter_move == "cDash")
            and angle <= 18 and math.abs(hunter_angle) <= 18 and obs.aim_height <= 2.8
        local forward_limit = moving_draw and 5.95 or 4.85
        in_reach = height_ok and math.abs(lateral) <= 2.25 and forward >= 0 and forward <= forward_limit
        -- A recent confirmed hit permits a small step into the next cut.
        -- Never force the combo across a target that has passed behind us.
        if not in_reach and slash_chain[hunter_move] and self.stroke_hit and height_ok
            and angle <= 17 and math.abs(hunter_angle) <= 29 and horizontal <= 5.45 then
            in_reach = true
        end
        body_aligned = in_reach and number(obs.facing_bearing_deg)
        if angle <= tolerance and not in_reach and horizontal < 5.2 and not height_ok then
            if obs.aim_height > 3.7 then
                correction = "flank"
            end
        elseif angle <= tolerance and not in_reach and horizontal < 5.3 and math.abs(hunter_angle) >= 32 then
            correction = "align"
        end
    elseif aim_on_part then
        in_reach = distance <= (self.config.reach or 5)
    end
    -- A reachable opening (including a moving draw) goes straight to the
    -- attack decision below. Use a verified retreat when the hunter is hurt
    -- and has no immediate strike. Sheathing is part of that sprint.
    local hp = obs.health_ratio
    local stock = obs.inventory or {}
    local needs_heal = number(hp) and hp > 0 and hp <= 0.68
    local has_heal = (stock.max_potion or 0) > 0 or (stock.mega_potion or 0) > 0 or (stock.potion or 0) > 0
    local recovering_drink = self.drink_walk_until and now < self.drink_walk_until
    local urgent = needs_heal and hp < 0.43
    -- A straight 24 m retreat hit the ST401 wall repeatedly in b054e0.
    -- After a wall contact, move along it until the hunter is back on open ground.
    if obs.arena and hunter_move and hunter_move:find("Wall", 1, true) then
        self.wall_until = now + 1.15
    end
    local near_wall = self.wall_until and now < self.wall_until
    local drink_range = obs.arena and 18 or 24
    local distant_heal = needs_heal and hp <= 0.60 and item_safe and obs.distance >= drink_range
        and self:heal_item(obs, now) ~= nil
    local recovering_target = plan and plan.kind == "recover" and obs.aim_reachable == true
    local punish = (down_window or recovering_target) and distance <= 12 and hp and hp >= .30 and not recovering_drink
        and (not number(obs.body_attack_distance) or obs.body_attack_distance > 5)
    if not in_reach and not punish and needs_heal and (has_heal or recovering_drink) and (urgent or recovering_drink or distant_heal)
        and not before_contact and not migrating[move] and number(obs.bearing_deg) then
        local away = obs.bearing_deg
        local direction = math.abs(away) < 45 and "back" or math.abs(away) > 135 and "forward"
            or (away > 0 and "left" or "right")
        if near_wall then
            local tangent = away + (self.side == "left" and -90 or 90)
            direction = draw_directions[math.floor((tangent+22.5)/45)%8 + 1]
        end
        local safe_walk = item_on_foot and item_safe and obs.distance >= drink_range
        local item
        if item_on_foot and item_safe and obs.distance >= 8 then
            item = self:heal_item(obs, now, not safe_walk)
        end
        local walking = safe_walk and (recovering_drink or (item and drinks[item]))
        local movement = {direction=direction, sprint=not walking, duration=0.36}
        return self:emit(now, 0.19, "strafe", walking and "walk clear while drinking" or "retreat to heal",
            self:add_side_item(movement, obs, item, now))
    end
    if near_wall and not in_reach then
        return self:emit(now, .18, "strafe", "sidestep arena wall", {direction=self.side, duration=.28})
    end
    if correction == "flank" then
        return self:emit(now, 0.22, "strafe", "move to a reachable flank", {direction=self.side, duration=0.34})
    elseif correction == "align" then
        return self:emit(now, 0.16, "approach", "align hunter with strike point", {duration=0.13})
    end
    local chasing = not in_reach and obs.weapon_type == 0 and distance >= 6.5
    if (distance > 10 or chasing) and angle >= 14 and angle <= 55 and not body_aligned then
        steer = math.max(-18, math.min(18, bearing * 0.5))
    elseif angle > tolerance and not body_aligned then
        return self:emit(now, 0.10, "turn", "face target", {degrees = math.max(-65, math.min(65, bearing))})
    end
    if not in_reach then
        if distance > 16 and now - self.progress_at > 4 and obs.mounted == false and now >= self.next_mount then
            self.next_mount, self.progress_at = now + 7, now
            return self:emit(now, 0.25, "mount", "route around obstacle")
        end
        -- W+Shift sheathes the drawn sword and continues straight into the
        -- sprint. Keep it down through cWpOff and leave small steps drawn.
        local can_sprint = not number(obs.stamina_ratio) or obs.stamina_ratio >= 0.22
        self.sprint_chase = chasing and can_sprint and
            (distance >= 9 or self.sprint_chase or obs.drawn == false)
        local sprint = self.sprint_chase == true
        local duration = distance > 12 and 0.45 or 0.26
        local movement = {duration = duration, sprint = sprint, steer_degrees = steer}
        if item_on_foot and item_safe and distance >= (before_contact and 18 or 25) then
            if not sprint and needs_heal then self:add_side_item(movement, obs, self:heal_item(obs, now), now)
            else self:add_side_item(movement, obs, self:buff_item(obs, now, sprint), now) end
        end
        return self:emit(now, duration * 0.55, "approach",
            sprint and "run to striking distance" or "close distance", movement)
    end
    self.sprint_chase = false
    if not move then return nil, "waiting for target action" end
    if category == "falling_asleep" then return nil, "positioned for sleeping target" end
    if not number(obs.weapon_type) or obs.weapon_type < 0 or obs.weapon_type > 10 then
        return nil, "melee primary attack requires a melee weapon"
    end
    if obs.weapon_type == 0 then
        -- On this keyboard Alt toggled cAimIdle even with melee_aim_option=0.
        -- Never send Alt with repeated swings. Verify the resulting hunter state.
        local focused = self.melee_focus
        local exposed = obs.aim_kind == "open_wound" or obs.aim_kind == "active_head" or obs.aim_kind == "active_weak_point"
        if not focused and exposed
            and angle <= tolerance and obs.drawn == true and obs.focus_active == false and obs.aim_active == false
            and (aim_ready[hunter_move] or hunter_move == nil) and (self.focus_attempts or 0) < 2
            and now >= (self.next_focus or 0) then
            self.focus_attempts = (self.focus_attempts or 0) + 1
            self.next_focus = now + 2
            return self:emit(now, 0.20, "focus", "enter melee focus once")
        end
        if focused then self.focus_attempts = 0 end
        if focused and angle <= tolerance and obs.drawn == true and exposed
            and (aim_ready[hunter_move] or hunter_move == "cAimIdle" or gs_window(obs, hunter_move, "focus_strike"))
            and input_ready(obs, hunter_move, "focus_strike") and now >= (self.next_focus_strike or 0) then
            self.next_focus_strike = now + 2.5
            return self:emit(now, 0.35, "focus_strike", "pierce exposed target", {focus_active = true})
        end
        if slash_chain[hunter_move] then
            -- The first trial produced a hit with cVerticalSlash, followed by
            -- cStrongVerticalSlash. Buffer the next input once the stroke has
            -- started; allow a single retry if the game was still locked out.
            -- This build's actual slashes connected near frame 30 on motion
            -- 213, and frame 57 on 237. Do not buffer the next attack during
            -- their windup, including when these actions start in another clip.
            local route = hunter_move == "cStrongVerticalSlash" and "spirit" or "strong"
            local native = gs_window(obs, hunter_move, route)
            local waiting = not input_ready(obs, hunter_move, route) or
                (not native and (now - self.hunter_since < 0.30 or obs.hunter_motion_id == 302))
            if waiting or now < self.next_chain or self.chain_attempts >= 2 then
                return nil, "great sword swing in progress"
            end
            self.chain_attempts, self.next_chain = self.chain_attempts + 1, now + 0.55
        elseif obs.move_action_enabled == false and hunter_move and
            (hunter_move == "cWpOff" or hunter_move == "cWpMoveOff" or hunter_move == "cDodge" or hunter_move == "cDodgeToRun") then
            return nil, "waiting for hunter movement"
        end
        self.aligned_at = now
        if category == "opening" then
            -- Trial 3319f3: with Focus 3 (rate 1.17647) the first LV3 sample
            -- was 2.034s after pressing. The ordinary max-charge feedback
            -- takes precedence; keep the fallback below the adjusted overheat.
            local hold = 2.75
            if number(obs.charge_time_rate) and obs.charge_time_rate > 0 then
                hold = math.min(hold, 0.20 + 2.3 / obs.charge_time_rate)
            end
            if toppled then hold = math.min(hold, 6.05 - (now - self.move_started)) end
            self.charge_until = now + hold
            self.charge_action = hunter_move == "cStrongVerticalSlash" and "cSpiritCharge"
                or (hunter_move == "cVerticalSlash" or hunter_move == "cTackle") and "cStrongCharge" or "cCharge"
            local input = slash_input(obs, bearing, body_aligned)
            input.duration = hold + 0.10
            return self:emit(now, 0.10, "charge", input.draw_direction and "moving draw charge" or "great sword punish", input)
        end
        local input = slash_input(obs, bearing, body_aligned)
        return self:emit(now, 0.60, "attack", input.draw_direction and "moving draw slash" or "great sword quick slash", input)
    end
    return self:emit(now, category == "opening" and 0.24 or 0.34, "attack", category or move)
end

return Combat
