local Attention=require("orange.rey_target")
-- Great Sword input policy. The caller owns quest and target identity checks.
-- Call step with a fresh sensor sample and a monotonic timestamp in seconds.
local Combat = {}
Combat.__index = Combat
local great_sword_windows = require("orange.gs_windows")
local Plan = require("orange.anticipation")
local Sneak = require("orange.sneak")
local Wake = require("orange.wakeup")
local Rey = require("orange.rey")
local GSDefense = require("orange.gs_defense")
local GSPlan = require("orange.gs_planner")
local Candidates = require("orange.combat_candidates")
local Progress = require("orange.progress_tracker")
local Timeline = require("orange.threat_timeline")
local Lifecycle = require("orange.action_lifecycle")
local Edge = require("orange.sharpness")
local Offset = require("orange.offset")
local Landing = require("orange.landing")
local Discharge = require("orange.discharge")
local Rider = require("orange.rider")
local Pressure = require("orange.pressure")
local Read = require("orange.rey_read")
local Exchange = require("orange.exchange")
local Response = require("orange.gs_response")
local StrikePlan = require("orange.strike_plan")
local Finishers = require("orange.finishers")
local StormGuard = require("orange.storm_guard")
local HitPolicy = require("orange.hit_policy")
local Beam = require("orange.beam_geometry")
local Duel = require("orange.duel")
local Wing = require("orange.wing_intercept")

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
local migrating=Rider.travel
local charging = {cCharge = true, cStrongCharge = true, cSpiritCharge = true}
local draw_directions = {"forward", "forward_right", "right", "back_right", "back", "back_left", "left", "forward_left"}

local function slash_input(obs, bearing, body_aligned)
    if obs.drawn == false then
        -- WEAPON_MOVE_ON consumes the camera-relative stick direction on the
        -- draw edge. Neutral LMB produced cWpOn with no cut in the hunt trace.
        local sector = math.floor((bearing + 22.5) / 45) % 8
        return {draw_direction = draw_directions[sector + 1],draw_yaw=bearing}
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
    return (tracks and tracks[route]) or GSDefense.window(action,obs.hunter_motion_id,route)
end

local function input_ready(obs, action, route)
    -- 20/338 (from precision guard) can only release the offset at
    -- f72. A dodge token here was ignored at f62 in f06b5a.
    if action=="cParryCharge" and obs.weapon_type==0 and obs.hunter_motion_bank_id==20
        and obs.hunter_motion_id==338 and (route=="dodge" or route=="guard") then
        local b=GSPlan.measured(obs,route)
        return b and b.open or false
    end
    local bit=GSPlan.measured(obs,route)
    local native=gs_window(obs,action,route)
    if bit and native and number(obs.hunter_action_frame) then
        -- A real active bit can outlive the last on key. A missing pre
        -- bit cannot veto a held R or a separately verified transition.
        if bit.open and obs.hunter_action_frame>=native[2]-1 then return true end
        if route=="guard" and GSPlan.guard(obs,action) then return true end
    end
    if route=="dodge" and action and obs.target_profile=="rey_dau" then
        if action:match("^cPorterDismount") and obs.move_action_enabled==false then return false end
        if action=="cEscapeDodge" or action=="cEscapeDodgeLand" then return false end
        if obs.cancel_pre_dodge==false and ((action:match("^cDodge") and not action:match("^cDodgeTo"))
            or action:match("^cAimDodge") or charging[action] or action=="cIdleToCharge") then
            return false
        end
    end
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
    -- All eight observed revivals kept the move flag set during a
    -- fixed-length two-part animation. Permit buffering near its end.
    if name=="cFeintDieStand" and obs.hunter_motion_bank_id==7 then
        local k=obs.hunter_motion_id
        if k==262 or k==263 or k==264 then return true end
        if k==260 or k==261 or k==265 then
            return obs.move_action_enabled~=true or (obs.hunter_action_frame or 0)<82
        end
    end
    -- 1d496e 213.9-217.6: the actor kept the slip recovery name long
    -- after both the movement gate opened and the damage flag cleared.
    if obs.move_action_enabled == true and obs.damage_action == false and obs.prone ~= true
        and (name:match("StandUp$") or name == "cDamageEarEnd" or name == "cGuardReaction_Tech"
             or name=="cGuardReaction_TechMiddle" and obs.hunter_motion_id==131 and (obs.hunter_action_frame or 0)>=36) then
        return false
    end
    return name:match("^cDamage") or name:match("^cSmash") or name:match("^cDownFace")
        or name:match("^cDie") or name=="cFeintDieStand" and obs.move_action_enabled~=true
        or name:match("^cGuardReaction") or name:match("^cSlip.*StandUp")
end

function Combat.new(config)
    return setmetatable({
        opener = Sneak.new(config), wake = Wake.new(config),
        config = config or {}, next_input = 0, next_evade = 0, next_mount = 0,
        retries = {}, last_move = nil, evaded = false, side = "left",
    }, Combat)
end

function Combat:emit(now, interval, action, reason, extras)
    self.next_input = now + interval
    self.last_input,self.last_input_at=action,now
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
    local miss=self.unverified and self.unverified[item]
    if miss and miss.count==inventory[item] and miss.failures>=2 then return false end
    local retry = self.retries[item]
    return not retry or retry.count ~= inventory[item] or now >= retry.after
end

-- In 4ab79d the GUI accepted both powders, but their pouch counts never
-- fell. Avoid alternating two four-second timeouts at critical HP. This
-- applies only to the same unchanged stack and resets on a new hunt.
function Combat:powder_receipt(job,left,consumed)
    if job.name~="dust_of_life" and job.name~="lifepowder"
        and not (self.config and self.config.input_backend=="gamepad"
            and (job.name=="might_seed" or job.name=="demon_powder")) then return end
    if not number(left) or not number(job.count) then return end
    self.unverified=self.unverified or {}
    local previous=self.unverified[job.name]
    if consumed or left~=job.count then self.unverified[job.name]=nil;return end
    local misses=previous and previous.count==left and previous.failures or 0
    self.unverified[job.name]={count=left,failures=misses+1}
end

local drinks = {potion=true, mega_potion=true}
local quick_healing = {max_potion=true,ancient_potion=true,dust_of_life=true,lifepowder=true}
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
    -- A failed buff request used to leave a four-second receipt open
    -- over both flash knockdowns in a8f64d. Keep those frames for Y.
    if self.config.input_backend=="gamepad" and obs.quest_id==450 and obs.target_id==23
        and obs.in_combat and (obs.exchange and obs.exchange.stage=="topple"
            or obs.weak_damage_action or obs.target_airborne or obs.sleep_active) then return end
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
    if obs.target_profile=="rey_dau" then
        local low = obs.health_ratio < .43
        local choices = low and {"max_potion","ancient_potion","dust_of_life","lifepowder"}
            or {"dust_of_life","lifepowder","max_potion","ancient_potion"}
        for _,k in ipairs(choices) do
            if self:can_use(obs,k,now) then return k end
        end
    end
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
    local hit=HitPolicy.read(obs,now)
    local urgent,eta=HitPolicy.threat(hit)
    if urgent~=nil then
        local key=table.concat({hit.uid,hit.danger_activation,hit.danger_set},"/")
        if self.body_key~=key then self.body_reacted=nil end
        self.body_key,self.body_sample=key,nil
        return urgent,eta
    end
    local distance = obs.body_attack_distance
    local at=obs.body_attack_at or now
    if not (number(obs.body_attack_shapes) and obs.body_attack_shapes > 0 and number(distance))
        or not number(at) or now-at>.12 or now<at then
        self.body_sample, self.body_reacted = nil, nil
        return false
    end
    local before = self.body_sample
    local shape=table.concat({tostring(obs.target_unique_index),tostring(obs.body_attack_resource),
        tostring(obs.body_attack_set),tostring(obs.body_attack_index),tostring(obs.body_attack_activation),
        tostring(obs.body_attack_shape)},"/")
    local usable=not obs.body_attack_ambiguous and (not obs.body_attack_at
        or (obs.body_attack_index~=nil and obs.body_attack_activation~=nil and obs.body_attack_resource~=nil))
    local predicted = distance
    local seconds_to_body
    local fast_glide = obs.body_attack_set == 7 and (obs.target_profile == "rey_dau"
        or type(obs.action_name) == "string" and obs.action_name:match("^app%.Em0156_00Action[%.%+]") ~= nil)
    if usable and before and before.shape==shape and at==before.at then
        return before.danger,before.eta and math.max(0,before.eta-(now-at))
    end
    if usable and before and before.shape == shape and at > before.at and at - before.at < 0.3 then
        local closing = math.max(0, math.min(fast_glide and 32 or 20, (before.distance - distance) / (at - before.at)))
        if closing >= 3 then seconds_to_body = math.max(0, distance - 0.5) / closing end
        -- 24ae01: set 7 closed from 7.5 to 5.4 to 0.4 m in 0.38s.
        -- A fixed 4.5m cutoff threw away the first useful approach sample.
        predicted = distance - closing * (fast_glide and 0.25 or 0.18)
    else
        self.body_reacted = nil
    end
    local danger=distance < (fast_glide and 7.5 or 4.5) and predicted < (fast_glide and 2.4 or 2)
    self.body_sample=usable and {at=at,shape=shape,distance=distance,danger=danger,eta=seconds_to_body} or nil
    return danger,seconds_to_body and math.max(0,seconds_to_body-(now-at))
end

local sweep_leaf = {
    cSlashLeftDouble = 86, cToSlashRightDoubleSecond = 86,
    cSlashRightDouble = 87, cToSlashLeftDoubleSecond = 87,
}
local offset_neutral = {cIdle=true, cAimIdle=true, cMove=true, cMoveStop=true, cWalk=true, cRunStop=true}

local function offset_delay(obs, hunter)
    if offset_neutral[hunter] and obs.move_action_enabled == true then return 0 end
    local w = gs_window(obs, hunter, "offset")
    local frame = obs.hunter_action_frame
    if w and number(frame) and frame >= w[1] and frame <= w[3] then
        return math.max(0, w[2] - frame) / 60
    end
end

function Combat:plan_offset(obs, now, move, nearby)
    -- The controller plans both wings from a single activation. Never
    -- let the older fixed-delay input bypass a rejected intercept.
    if Wing.selected(self,obs,move) then return end
    local leaf = sweep_leaf[move]
    if Duel.after_parry(self,obs,now,move) then return end
    local pad=self.config.input_backend=="gamepad" and obs.target_profile=="rey_dau"
    local delay = offset_delay(obs, self.hunter_move)
    if pad and not delay and self.hunter_move=="cAimWalk" and obs.hunter_motion_bank_id==21
        and obs.focus_active and obs.move_action_enabled and obs.gs_flags and not obs.gs_flags.guard_locked then
        delay=.06
    end
    if pad and not nearby and self.offset_tried_at~=self.move_started and not self.offset_cast then
        local hold,set,lead,follow=Offset.intercept(self,obs,now,move,delay)
        if hold then
            self.offset_tried_at=self.move_started
            self.offset_cast={move=move,follow=follow,ack=now+delay+.38,release=now+hold,
                finish=now+hold+1.02,set=set,uid=obs.target_unique_index,owner=obs.target_object_address}
            Offset.begin(self,obs,now,move,hold,set,lead)
            obs.duel={choice="intercept",set=set,hold=hold,lead=lead}
            return self:emit(now,.08,"offset","meet advancing body with rising slash",{duration=hold})
        end
    end
    if nearby or self.offset_tried_at == self.move_started or self.charge_until
        or obs.weapon_type ~= 0 or obs.drawn ~= true or obs.distance > 11
        or not number(obs.health_ratio) or obs.health_ratio < 0.60
        or not number(obs.stamina_ratio) or obs.stamina_ratio < 0.25
        or not number(obs.facing_bearing_deg) or math.abs(obs.facing_bearing_deg) > 52
        or not number(obs.aim_distance) or obs.aim_distance > 8 then return nil end
    local frame = obs.action_frame
    if not number(frame) then return nil end
    if not delay or delay > 0.53 then return nil end
    local guarded=(self.hunter_move=="cGuardReaction_Tech" and obs.hunter_motion_id==129
        or self.hunter_move=="cGuardReaction_TechMiddle" and obs.hunter_motion_id==131
        or (self.hunter_move=="cAttackToWalk" or self.hunter_move=="cAttackToWalkLater")
            and obs.hunter_motion_id==346 and self.post_tech and now-self.post_tech<1.6)
        and obs.hunter_motion_bank_id==20
    -- e67c96 L4003/L7955. Even after the first recovery step, 346
    -- still chose parry-charge 338 (f72), not the f30 release on 474.
    if guarded and (not leaf or self.hunter_move~="cGuardReaction_Tech") then
        obs.offset_declined={source=obs.hunter_motion_id,charge=338,earliest=delay*60+96}
        return
    end
    if not leaf then
        local hold,set,lead=Offset.short_tell(obs,move,delay)
        if not hold then return end
        if set==6 and self.hunter_move=="cVerticalSlash" and obs.hunter_motion_bank_id==20
            and obs.hunter_motion_id==213 and (obs.hunter_action_frame or 0)>=39 and obs.exchange
            and obs.distance<=5 and math.abs(obs.facing_bearing_deg)<=42 then
            -- Actual 476 frames 20.7 and 21.3 just before two hook
            -- contacts. Start the arc 4f sooner, preserving the f30
            -- release plus input allowance on the preceding 474.
            local old=hold
            hold=math.min(old,math.max(delay+.57,old-4/60))
            obs.exchange.arc_lead=(old-hold)*60
        end
        self.offset_tried_at=self.move_started
        self.offset_cast={move=move,ack=now+delay+.38,release=now+hold,finish=now+hold+1.02,set=set}
        Offset.begin(self,obs,now,move,hold,set,lead)
        return self:emit(now,.09,"offset","offset incoming "..move,{duration=hold})
    end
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
    local from_guard=self.hunter_move=="cGuardReaction_Tech" and obs.hunter_motion_bank_id==20
        and obs.hunter_motion_id==129
    local contact = (delay + (from_guard and 1.65 or 1.267))*60
    if from_guard and contact>remaining+80 then
        obs.offset_declined={source=129,charge=338,earliest=contact,target=remaining+80}
        return nil
    end
    if contact < remaining + 60 or contact > remaining + 115 then return nil end
    self.offset_tried_at = self.move_started
    local hold = pad and Offset.sweep_hold(obs,move,delay,remaining) or 0.90 + delay
    self.offset_cast = {move=move, ack=now+delay+0.38, release=now+hold, finish=now+hold+1.02,set=2}
    Offset.begin(self,obs,now,move,hold,2,remaining+85)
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
    if hunter=="cStrongCharge" and obs.hunter_motion_bank_id==20
        and (obs.hunter_motion_id==524 or obs.hunter_motion_id==525) then
        local delay,kind=GSPlan.shoulder(obs,hunter)
        if kind=="charge" then return delay end
        return
    end
    if not charging[hunter] then return end
    if obs.gs_flags and obs.gs_tracks and obs.gs_tracks.slot==0 and obs.quest_id==450
        and obs.target_profile=="rey_dau" and obs.target_legendary==2 then
        local frames,route=GSPlan.shoulder(obs,hunter)
        if route=="charge" then return frames end
        return
    end
    local bank,id,f=obs.hunter_motion_bank_id,obs.hunter_motion_id,obs.hunter_action_frame
    if not number(f) then return end
    if bank==21 and ((hunter=="cCharge" and (id==10 or id==11))
        or (hunter=="cStrongCharge" and (id==12 or id==13))
        or (hunter=="cSpiritCharge" and (id==14 or id==15))) then return 6 end
    if bank~=20 then return end
    if hunter=="cCharge" and id==212 and f>=8 then return 5 end
    local w=shoulder_starts[id]
    if w and hunter==w[1] and f>=w[2] and f<=w[4] then return math.max(5,w[3]-f+1) end
end

local function guard_delay(obs,hunter)
    if charging[hunter] then return end
    if obs.gs_flags and obs.gs_tracks and obs.gs_tracks.slot==0 and obs.quest_id==450
        and obs.target_profile=="rey_dau" and obs.target_legendary==2 and obs.drawn then
        local delay=GSPlan.guard(obs,hunter)
        if delay then return delay/60 end
        return
    end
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

function Combat:protect_combo(o,now,left,set,source,move)
    if self.offset_cast or self.tackle_setup or not o.gs_flags or not o.gs_tracks then return end
    local h=self.hunter_move
    local old=self.route_pending
    if old and (old.uid~=o.target_unique_index or now<old.at or now>old.expires
        or old.source~=source or old.move~=move or old.set~=set) then old=nil;self.route_pending=nil end
    local route,start=GSPlan.decide(o,h,left,set,source)
    if not route then return end
    if old then
        if old.route=="step" then
            if h=="cAttackToWalk" or h=="cAttackToWalkLater" then
                self.route_pending=nil
                if route~="guard" and left>=9 then return nil,"confirm recovery before timed guard" end
            elseif now-old.at<.13 and left>=7 then return nil,"await recovery step" end
        elseif now-old.at<.18 and route~="covered" and route~="holding" then
            return nil,"await defensive action"
        end
    end
    if route=="covered" or route=="holding" or route=="evading" then
        return nil,"preserve active protection"
    end
    if route=="reserve" then return nil,"keep defensive cancel available" end
    if route=="prepare" then
        if charging[h] and not self.charge_until and (o.charge_level or 0)<3 and not o.max_charge
            and self.armor_hold~=self.hunter_since then
            self.armor_hold=self.hunter_since
            self.charge_until,self.charge_action=now+left/60+.08,h
            return self:emit(now,.06,"charge","hold for timed shoulder",{duration=left/60+.12,sustain=true})
        end
        if self.charge_until then return nil,"keep charge until shoulder" end
        return
    end
    if route=="roll" then
        -- Do not throw away the only usable pre-roll on a strong cut.
        -- On 0f370c L6337 the solver chose roll at 20/237 f60.75 but
        -- fell through to a strafe. The next sample already had 4f left.
        if source=="body" and o.exchange and h=="cStrongVerticalSlash" and o.hunter_motion_id==237
            and (set==6 or set==3 or set==1 or set==12) and (o.hunter_action_frame or 0)>=60
            and (o.hunter_action_frame or 99)<70 and left>=start-1 and left<=start+7
            and now>=self.next_evade and not (o.ground_escape or o.storm or o.beam_risk)
            and not (self.guard_until and now<self.guard_until) then
            local q=o.hit_forecast
            local dir=q and q.roll and q.roll.sector and draw_directions[q.roll.sector+1] or self.side
            self.evaded,self.next_evade,self.charge_until=true,now+.54,nil
            o.combo_defense={route="roll",from=h,lead=left,start=start,request=set,source=source}
            return self:emit(now,.126,"dodge","buffer roll on last strong cancel",{direction=dir,duration=.14})
        end
        return
    end
    if route=="step" and (old or o.ground_escape or source=="field") then return end
    if self.guard_until and now<self.guard_until and not (h=="cGuardEnd" or h=="cGuardReaction_Tech") then return end
    if self.expected_defense and now-self.expected_defense.at<.14 then return end
    self.route_pending={at=now,uid=o.target_unique_index,move=move,set=set,source=source,
        route=route,expires=now+math.min(.69,math.max(.19,start/60+.10))}
    o.combo_defense={route=route,from=h,lead=left,start=start,request=set,source=source}
    if route=="step" then
        return self:emit(now,.055,"approach","step into verified guard recovery",{duration=.14})
    end
    if source=="roar" then self.roar_answer,self.roar_input_at=route=="guard" and "guard" or "tackle",now end
    self.charge_until=nil
    self.evaded,self.next_evade=true,now+.33
    if route=="guard" then
        local hold=math.min(1.22,math.max(.34,left/60+.22))
        self.guard_until=now+hold
        o.guard_contact_eta=left/60
        return self:emit(now,.09,"guard","guard at combo contact",{duration=hold+.045,combo_source=source})
    end
    local key={duration=.11,combo_source=source}
    if route=="charge" then key.confirmed_charge=true else key.tackle_source=route end
    o.tackle_lead_frames=start
    return self:emit(now,.13,"tackle","shoulder at combo contact",key)
end

function Combat:combo_defense(o,now,move,eta)
    if o.target_profile~="rey_dau" or self.charge_until or self.offset_cast then return end
    local left,light,set=GSDefense.contact(o,move,eta)
    local h=self.hunter_move
    if not left or not h then self.combo_request=nil;return end
    local prior=self.combo_request
    if prior and (prior.uid~=o.target_unique_index or prior.move~=self.move_started
        or now-prior.at>.38 or prior.set~=set) then prior=nil; self.combo_request=nil end
    if prior and prior.route~="step" then
        if h=="cTackle" or o.guard_active or h:match("^cGuard") then
            o.combo_ack=prior.route
        end
        if now-prior.at<.22 then return nil,"await combo defense" end
        return
    end
    local delay=guard_delay(o,h)
    local route,start=GSDefense.choose(o,h,left,light,delay)
    if prior and prior.route=="step" and route~="guard" then
        if left>9 and now-prior.at<.20 then return nil,"await guardable recovery" end
        return
    end
    if not route then return end
    if self.evaded and (h=="cTackle" or h:match("^cAttackToWalk")) and now<self.next_evade then return end
    self.combo_request={uid=o.target_unique_index,at=now,set=set,move=self.move_started,route=route}
    o.combo_defense={route=route,from=h,lead=left,start=start,request=set}
    if route=="step" then
        return self:emit(now,.07,"approach","step out of swing for guard",{duration=.11})
    end
    self.evaded,self.next_evade=true,now+.42
    if route=="guard" then
        local hold=math.min(.88,left/60+.23)
        self.guard_until=now+hold
        return self:emit(now,.10,"guard","buffer guard during combo",{duration=hold+.06})
    end
    return self:emit(now,.17,"tackle","shoulder from combo recovery",
        {tackle_source=route,duration=.09})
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
    local king, first, last = Rey.impact(obs,move)
    local spark = Rey.spark(self,obs,now,move)
    obs.rey_response=king
    local reach = threats[category]
    local shot = obs.motion_bank_id == 50 and king_railgun[obs.motion_id]
    local fireball = fire_window(obs, move)
    local timed_shot = shot and shot.action == move and number(obs.action_frame)
    local timeline=obs.threat_timeline
    if timeline and timeline.phase then
        local fire=timeline.release
        -- At 26 m in ab5b83, a roll at f146 was well into recovery
        -- before the second shot reached the hunter in clip 139.
        local distant=move=="cRailgunPetitFly" and obs.distance>=18 and obs.move_action_enabled==true
        -- 727f67 at 711.64 was still waiting at f72.47. The next
        -- observation already had zero HP at f77.72. Allow one more
        -- control tick without returning to the early f66 roll.
        local lead=distant and 5 or 9
        shot={window=timeline.preparation and {math.huge,math.huge} or {fire-lead,fire+14}}
        timed_shot=true
    end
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
    if timed_shot and not fireball and (obs.action_frame <= shot.window[2] + 8
        or timeline and timeline.between) then reach = 82 end
    local close_beam = move == "cRailgunShortRange" or move == "cToRailgunShortRangeTakeOff"
    local glide_contact = category == "glide"
    if king=="glide_return" then reach=34 end
    if move == "cTailSlam" or move == "cRailgunShortRange" or move == "cToRailgunShortRangeTakeOff" then reach = 21 end
    -- f7bbbb and c5a2e1 lost HP at 13–16m during the flying blade swing.
    if Rey.wing(move) then
        -- d01940: the 50/243 windup briefly passed 19 m. A chase
        -- at 20.8 m triggered cWpMoveOff just as 2/98 rushed back.
        -- 95fea6 at 1386.08 entered cWpMoveOff just beyond 32m. The
        -- same wing hit the lower capsule before the dodge could start.
        reach = king=="wing_windup" and 44 or king=="wing_entry" and 28 or 19
    end
    local nearby_shape, body_eta = self:body_threat(obs, now)
    local hit=HitPolicy.read(obs,now)
    local ground=Discharge.route(self,obs,now)
    -- dc59b0 L12647: 50/166 was 85 frames past its only shot.
    -- Still classing it as active suppressed the visible delayed field
    -- and allowed a running draw straight into a measured blast.
    if timed_shot and not fireball and not close_beam and not (timeline and timeline.phase)
        and shot.release and obs.action_frame>shot.release+31 and obs.target_legendary==2
        and obs.quest_id==450 and obs.target_profile=="rey_dau" and (ground or obs.storm)
        and not (obs.beam_risk and (obs.beam_risk.gap or 0)<3) then
        timed_shot=false
        if obs.exchange then obs.exchange.expired_beam=true end
    end
    if hit and hit.entry and not close_beam and not timed_shot and not fireball and not ground
        and (hit.source=="active" or hit.tracks==hit.total) and not (obs.storm and obs.storm.lead<hit.entry) then
        local action,note=self:protect_combo(obs,now,hit.entry*60,hit.danger_set,"body",move)
        if note then return action,note end
    elseif not hit and not nearby_shape and not timed_shot and not close_beam and not fireball
        and not ground and not spark and obs.distance<=10 and not obs.storm and obs.gs_flags then
        local left,_,set=GSDefense.contact(obs,move)
        if left and left>=4 and left<=34 and (Attention.player(obs)==true or obs.distance<=6.5) then
            local action,note=self:protect_combo(obs,now,left,set,"body",move)
            if note then return action,note end
        end
    end
    -- The previous shell is independent of a newly selected attack.
    -- Respect a confirmed physical approach, actionable offset follow-up
    -- or a live beam before spending the input on residual current.
    local blocking=nearby_shape or (body_eta and body_eta<.26) or charging[self.hunter_move]
        or (self.offset_probe and self.offset_probe.ok and Offset.reaction(self.hunter_move))
        or (timed_shot and obs.action_frame>=shot.window[1]-13 and obs.action_frame<=shot.window[2]+7)
        or (close_beam and obs.motion_bank_id==2 and (obs.motion_id or 0)>=365)
        or king=="wing_entry" or king=="thrust"
    if not blocking and not close_beam and not timed_shot then
        local strike,note=StrikePlan.riposte(self,obs,now,self.hunter_move,move,nearby_shape,body_eta,ground,spark)
        if note then return strike,note end
        strike,note=Duel.riposte(self,obs,now,self.hunter_move,move,nearby_shape,body_eta,ground,spark)
        if note then return strike,note end
    end
    local shield,shield_note=StormGuard.guard(self,obs,now,self.hunter_move,guard_delay(obs,self.hunter_move),blocking)
    if shield_note then return shield,shield_note end
    if not (blocking or ground or spark or nearby_shape or close_beam or timed_shot or fireball) then
        local counter,why,press=Duel.reclaim(self,obs,now,move,self.hunter_move)
        if why then return counter,why end
        if press then return end
    end
    if ground and not nearby_shape and not timed_shot and not close_beam
        and not (body_eta and body_eta<=.35) and not (king=="wing_entry" or king=="thrust")
        and not charging[self.hunter_move] and not self.offset_cast then
        local dir=draw_directions[ground.sector+1]
        if self.ground_guard and now<self.ground_guard and
            (obs.guard_active or now-self.ground_input<.20 or (self.hunter_move or ""):match("^cGuard")) then
            return nil,"cover residual discharge"
        end
        -- 998c5a L394: straight-line drift intersects the pulse, but
        -- the new diagonal retains .716 m lower-bound clearance. Replace
        -- the still-held movement immediately, without spending the roll.
        if ground.onward and ground.clear and ground.lower>.28 and ground.margin>.4
            and obs.move_action_enabled and obs.drawn==false and not obs.storm
            and (self.hunter_move=="cDash" or self.hunter_move=="cRun")
            and (obs.stamina_ratio or 0)>.26 then
            if self.drift_step and now-self.drift_step<.064 then return nil,"hold clear running line" end
            self.drift_step=now
            return self:emit(now,.079,"strafe","redirect run around active discharge",
                {direction=dir,sprint=true,duration=.165})
        end
        local delay=obs.drawn and guard_delay(obs,self.hunter_move)
        if delay and ground.lead>=delay+.01 and ground.lead<=delay+.20 and ground.margin<0
            and (obs.stamina_ratio or 0)>.28 and now>=(self.ground_guard or 0)
            and input_ready(obs,self.hunter_move,"guard") and math.abs(obs.facing_bearing_deg or 180)<60 then
            self.ground_input,self.ground_guard=now,now+ground.lead+.32
            self.guard_until=self.ground_guard
            return self:emit(now,.11,"guard","hold against observed ground current",{duration=ground.lead+.39})
        end
        if now>=self.next_evade and ground.lead<=.15 and ground.lead>=-.055
            and input_ready(obs,self.hunter_move,"dodge") and (obs.stamina_ratio or 0)>.22 then
            self.next_evade=now+.50
            if spark and self.spark then self.spark.rolled=true end
            return self:emit(now,.20,"dodge","evade observed ground current",{direction=dir})
        end
        if now>=self.next_input then
            return self:emit(now,.11,"strafe","clear observed ground current",
                {direction=dir,sprint=obs.drawn==false and (obs.stamina_ratio or 0)>.25,duration=.19})
        end
        return nil,"avoid observed ground current"
    end
    if spark and not (ground or nearby_shape or body_eta) and Wing.clear_trail(self,obs,now,move) then
        self.spark,spark,obs.rey_spark_frame,obs.rey_spark_second=nil,nil,nil,nil
    end
    if spark and Pressure.route(self,obs,now,move,category,timed_shot,close_beam,nearby_shape,
        body_eta,ground,spark)=="press" then
        self.spark,spark=nil,nil
    end
    if spark and not nearby_shape and not timed_shot and not close_beam and
        (sweep_leaf[move] or not reach) and number(obs.bearing_deg) then
        local edge,note=Duel.sweep_edge(self,obs,now,move,spark)
        if note then return edge,note end
        -- Do not reverse into the old trail solely because the second
        -- wing animation began (0c9c62, 106.84 -> 106.98).
        local angle=obs.bearing_deg+(self.spark.side=="left" and -1 or 1)*100
        local dir=draw_directions[math.floor((angle+22.5)/45)%8+1]
        -- Residual damage around f180 (first) and f192-197 (second)
        -- outlasted the old single roll at f164 in ab5b83.
        local roll_at=self.spark.second and 184 or 172
        if not self.spark.rolled and spark>=roll_at and spark<=200 and now>=self.next_evade
            and input_ready(obs,self.hunter_move,"dodge") and not charging[self.hunter_move]
            and (obs.stamina_ratio or 1)>.22 then
            self.spark.rolled=true
            self.next_evade=now+.5
            return self:emit(now,.21,"dodge","roll clear of delayed double sweep",{direction=dir})
        end
        if now>=self.next_input then
            return self:emit(now,.12,"strafe","clear delayed double sweep",{direction=dir,duration=.22})
        end
        return nil,"clearing delayed double sweep"
    end
    if not ground and not spark and not nearby_shape and not timed_shot and not close_beam
        and not (hit and hit.entry and hit.entry<=.25) then
        local input,note=Exchange.bridge(self,obs,now,move)
        if note then return input,note end
    end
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
        if cast.wing and not (ground or spark or timed_shot or close_beam) then
            local key,note=Wing.tighten(self,obs,now,hunter,move,cast)
            if key then return key,note end
        end
        if not nearby_shape and not (ground or spark or timed_shot or close_beam) then
            local input,why=Offset.release_bite(self,obs,now,hunter,move,cast)
            if input then return input,why end
        end
        local winding = hunter == "cIdleToParryCharge" or hunter == "cParryCharge"
        local striking = hunter == "cParrySlash" or hunter == "cParrySlashForward"
        local blade_ready = striking and obs.hunter_motion_id == 476 and number(obs.hunter_action_frame)
            and obs.hunter_action_frame >= 24 and obs.hunter_action_frame < 57
        local fits=false
        if hit and hit.entry and hit.danger_set==cast.set and (cast.set==6 or cast.set==2 or cast.set==12
            or cast.uid==obs.target_unique_index and (cast.set==0 or cast.set==7 or cast.set==8 or cast.set==1 or cast.set==3)) then
            local to_blade=winding and math.max(0,cast.release-now)+.40 or
                striking and number(obs.hunter_action_frame) and math.max(0,24-obs.hunter_action_frame)/60
            if winding and obs.hunter_motion_id==338 and number(obs.hunter_action_frame) then
                to_blade=math.max(to_blade,math.max(0,72-obs.hunter_action_frame)/60+.40)
            end
            fits=to_blade and hit.entry+.045>=to_blade and hit.entry<=to_blade+.40
        end
        if Offset.same_cast(obs,move,cast) and now < cast.finish and (not nearby_shape or fits or (obs.body_attack_set == cast.set and blade_ready))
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
    if not (nearby_shape or body_eta or ground or spark or timed_shot or close_beam or fireball)
        and Wing.owns(self,obs,move) then
        local step,why=Wing.return_stance(self,obs,now,move,self.hunter_move)
        if why then return step,why end
        local key,note=Wing.route(self,obs,now,move,self.hunter_move,offset_delay(obs,self.hunter_move))
        if note then return key,note end
    end
    if not (nearby_shape or body_eta or ground or spark or timed_shot or close_beam or fireball)
        and obs.distance>=24 and glide_contact then
        local key,note=Wing.return_line(self,obs,now,self.hunter_move,move)
        if note then return key,note end
    end
    if not reach or obs.distance > reach or obs.mounted == true then return nil end
    if not obs.exchange and not fireball and not nearby_shape and not timed_shot and not close_beam and not king
        and category ~= "area" and obs.targeting_player == false then return nil end
    -- A narrowly aimed shot at the Palico can be punished from the far flank.
    if not fireball and not (timeline and timeline.phase) and (category == "beam" or category == "aim") and Attention.player(obs) == false
        and number(obs.head_facing_player_deg) and obs.head_facing_player_deg >= 65
        and number(obs.head_axis_offset) and obs.head_axis_offset > 7 then return nil end
    local direction = category == "area" and "back" or self.side
    if fireball or timed_shot or close_beam or category == "aim" or glide_contact or king then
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
            if close_beam and obs.target_profile=="rey_dau" and number(obs.head_axis_offset)
                and obs.head_axis_offset<4 then
                -- c72561 at 407.58s: 23.5° + 135° rounded to straight
                -- back and left the hunter inside the line at discharge.
                clearance=90
            end
            if fireball and fireball.body and obs.motion_id==151 and obs.motion_bank_id==2 then
                clearance=90
            end
            local angle = obs.bearing_deg + (self.escape_side == "left" and -1 or 1) * clearance
            if (glide_contact or Rey.wing(move)) and not close_beam and not timed_shot
                and not nearby_shape and not spark then
                angle=Landing.cross(obs) or angle
            end
            if (king=="rail_aim" or close_beam or timed_shot and not fireball) and not nearby_shape then
                angle=Rey.escape_angle(self,obs,now) or angle
                if close_beam then
                    angle=Rey.escape_step(self,obs,now,angle) or Rey.short_clearance(obs,angle)
                end
            end
            direction = draw_directions[math.floor((angle + 22.5) / 45) % 8 + 1]
        else
            direction = self.escape_side
        end
    end
    if timed_shot and not fireball and not close_beam and not nearby_shape then
        local sector=Beam.route(obs,now,move,shot.release or timeline and timeline.release)
        if sector then direction=draw_directions[sector+1] end
        if not ground and not spark and not body_eta and Duel.free_lane(self,obs,now,move) then return end
        local advance,why=Exchange.rail(self,obs,now,move,nearby_shape or body_eta and body_eta<=.42,ground,spark)
        if why then return advance,why end
        local startup=guard_delay(obs,self.hunter_move)
        local hold=Beam.hold(obs,now,startup)
        if not hold and not self.evaded and now>=self.next_evade then
            hold=Duel.rail_guard(self,obs,now,self.hunter_move,move,guard_delay(obs,self.hunter_move))
        end
        local prior=self.beam_guard
        local queued=prior and prior.ready_by and now<=prior.ready_by and now>=prior.sent
            and prior.uid==obs.target_unique_index and prior.owner==obs.target_object_address
            and prior.beam==obs.motion_id and (prior.from==self.hunter_move
                or self.hunter_move=="cAttackToWalk" or self.hunter_move=="cAttackToWalkLater")
            and not (obs.prone or obs.damage_action or obs.ground_escape or obs.storm)
        if prior and prior.move==self.move_started and now<prior.until_at
            and (obs.guard_active or now-prior.sent<.16 or queued) then
            if queued and not obs.guard_active then obs.queued_guard=prior.ready_by-now end
            return nil,"guard through measured railgun volume"
        elseif hold and not self.evaded and now>=self.next_evade and not self.charge_until
            and input_ready(obs,self.hunter_move,"guard") then
            self.beam_guard={move=self.move_started,until_at=now+hold,sent=now}
            -- a7c512 L1164.915s: a sidestep released RT at f74.9
            -- although the active vertical's guard switch is f80.
            -- Keep the physical hold to the measured switch + 90ms.
            if self.config.input_backend=="gamepad" and obs.target_id==23 and startup and startup>.08
                and obs.hunter_motion_bank_id==20 and obs.gs_flags and not obs.gs_sensor_error
                and (self.hunter_move=="cVerticalSlash" and obs.hunter_motion_id==213
                    or self.hunter_move=="cStrongVerticalSlash" and obs.hunter_motion_id==237) then
                local job=self.beam_guard
                job.ready_by=now+math.min(.53,startup+.09)
                job.from,job.uid,job.owner,job.beam=self.hunter_move,obs.target_unique_index,obs.target_object_address,obs.motion_id
            end
            self.guard_until,self.next_evade,self.evaded=now+hold,now+.26,true
            obs.beam_risk.response="hold"
            return self:emit(now,.09,"guard","brace for measured railgun volume",{duration=hold+.04})
        end
    end
    if not close_beam and not fireball and not ground and not spark and not self.evaded then
        local brace,note=Duel.draw_guard(self,obs,now,self.hunter_move,move,not timed_shot and hit or nil)
        if note then return brace,note end
        local draw,detail=Response.running_guard(self,obs,now,self.hunter_move,move,not timed_shot and hit or nil)
        if detail then return draw,detail end
    end
    local route=HitPolicy.choose(obs,hit,self.hunter_move,guard_delay(obs,self.hunter_move),
        close_beam or timed_shot or fireball or spark or ground or self.tackle_setup or self.offset_cast
        or self.charge_until or (self.guard_until and now<self.guard_until)
        or category=="aim" or category=="beam" or (obs.storm and obs.storm.lead<.4))
    if route then
        obs.hit_route=route
        if route=="roll" and hit.roll then
            direction=draw_directions[hit.roll.sector+1]
        elseif route=="press" then
            obs.pressure={reason="outside swept body and advance",mode="press",ready=true}
            return
        elseif route=="watch" or route=="wait_guard" then
            return nil,route=="watch" and "outside swept body" or "await predicted guard contact"
        elseif route=="walk" then
            if now<self.next_input then return nil,"moving outside swept body" end
            return self:emit(now,.085,"strafe","step outside swept body",
                {direction=draw_directions[hit.walk.sector+1],duration=.17,
                 sprint=obs.drawn==false and (obs.stamina_ratio or 1)>=.22})
        elseif route=="guard" and now>=self.next_evade and not self.body_reacted
            and input_ready(obs,self.hunter_move,"guard") then
            local hold=math.min(.56,math.max(.29,hit.entry+.22))
            self.guard_until,self.next_evade,self.evaded,self.body_reacted=now+hold,now+.34,true,true
            obs.guard_contact_eta=hit.entry
            return self:emit(now,.10,"guard","guard predicted volume contact",{duration=hold+.055})
        end
    end
    local dive
    if close_beam and not nearby_shape then
        if self.burst_guard and now<self.burst_guard and self.guard_until and now<self.guard_until
            and (obs.guard_active or now<self.burst_sent+.21 or (self.hunter_move or ""):match("^cGuard")) then
            return nil,"hold through short railgun impact"
        end
        local mode,hold=Rey.burst_response(obs,move,self.hunter_move,guard_delay(obs,self.hunter_move))
        if not mode then mode,hold=Duel.burst(self,obs,now,self.hunter_move,move,guard_delay(obs,self.hunter_move)) end
        if mode=="hold" and now>=(self.burst_guard or 0) and input_ready(obs,self.hunter_move,"guard") then
            self.guard_until,self.burst_guard,self.burst_sent=now+hold,now+hold,now
            self.charge_until=nil
            obs.rail_escape.response="hold"
            return self:emit(now,.14,"guard","hold against nearby ground burst",{duration=hold+.06})
        end
        dive=mode=="dive"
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
    if self.guard_until and now < self.guard_until and not (close_beam or timed_shot)
        and not (obs.just_guard_action and self.hunter_move=="cGuardReaction_Tech" and not nearby_shape
            and obs.motion_bank_id==50 and (hook_lead[move] or sweep_leaf[move])) then
        return nil, obs.guard_active == false and "waiting for guard stance" or "holding great sword guard"
    end
    local space=Pressure.route(self,obs,now,move,category,timed_shot,close_beam,nearby_shape,
        body_eta,ground,spark)
    if space=="press" then return end
    if Exchange.press(self,obs,now,move,timed_shot,close_beam,nearby_shape,body_eta,ground,spark) then return end
    local combo,note=self:combo_defense(obs,now,move,body_eta)
    if note then return combo,note end
    local offset, offset_reason = self:plan_offset(obs, now, move, nearby_shape)
    if offset then return offset, offset_reason end
    if not timed_shot and not close_beam and not ground and not spark then
        local block,why=Duel.frontal(self,obs,now,self.hunter_move,move,hit,guard_delay(obs,self.hunter_move))
        if why then return block,why end
    end
    local hunter = self.hunter_move
    if close_beam and self.early_roll and self.early_roll.started==self.move_started then
        local elapsed=now-self.early_roll.at
        if (hunter or ""):match("^cDodge") then
            self.early_roll.ack=true
        elseif not self.early_roll.ack and not self.early_roll.retried and elapsed>=.18 and elapsed<=.43
            and move=="cRailgunShortRange" and obs.motion_bank_id==50 and obs.action_frame<=48
            and obs.drawn and (obs.stamina_ratio or 0)>.35 and
            ((slash_chain[hunter] and gs_window(obs,hunter,"dodge") and input_ready(obs,hunter,"dodge")
                and obs.cancel_pre_dodge==true)
            or (hunter=="cAttackToWalk" and obs.hunter_motion_id==341 and obs.move_action_enabled)) then
            self.early_roll.retried=true
            return self:emit(now,.17,"dodge","retry missed recovery roll before takeoff",{direction=direction})
        end
    end
    if close_beam and self.early_clear~=self.move_started and now>=self.next_evade
        and Rey.charge_exit(obs,move,shoulder_delay(obs,hunter)) then
        obs.tackle_lead_frames=shoulder_delay(obs,hunter)
        self.early_clear,self.charge_until,self.next_evade=self.move_started,nil,now+.6
        return self:emit(now,.18,"tackle","leave charge ahead of short railgun",{confirmed_charge=true})
    end
    if close_beam and obs.target_profile=="rey_dau" and move=="cRailgunShortRange"
        and obs.motion_bank_id==50 and (obs.motion_id==355 or obs.motion_id==356)
        and obs.action_frame<=36 and obs.drawn and self.early_clear~=self.move_started
        and now>=self.next_evade and (obs.stamina_ratio or 1)>.35
        and slash_chain[hunter] and gs_window(obs,hunter,"dodge") and input_ready(obs,hunter,"dodge")
        and obs.cancel_pre_dodge~=false then
        -- c72561: a Shift queued out of 20/237 f74 only started sheathing
        -- in 2/363 f40, blocking the roll at takeoff. Cancel before that.
        self.early_clear,self.next_evade=self.move_started,now+.65
        self.early_roll={started=self.move_started,at=now}
        self.charge_until=nil
        return self:emit(now,.24,"dodge","cancel slash for short railgun",{direction=direction})
    end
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
        if phase == "windup" then
            -- 0c9c62 at 608.77: the tap that entered StrongCharge
            -- had already ended. Doing nothing released the blade at
            -- 609.45, leaving no shoulder window at hook contact.
            if not self.charge_until and obs.target_profile=="rey_dau" and obs.target_found
                and obs.target_unique_index and Attention.player(obs)==true and not nearby_shape
                and obs.motion_bank_id==50 and lead and lead[obs.motion_id]
                and self.tackle_tried_at~=self.move_started and (obs.action_frame or 99)<=37
                and obs.max_charge~=true and (obs.charge_level or 0)<3
                and (obs.stamina_ratio or 0)>=.25 and (obs.health_ratio or 0)>=.60 then
                local hold=math.min(1.42,(86-obs.action_frame)/60)
                self.tackle_tried_at=self.move_started
                self.tackle_setup={move=move,ack=now+.20,deadline=now+hold}
                self.charge_action,self.charge_until=hunter,now+hold
                return self:emit(now,.09,"charge","sustain charge for incoming hook",
                    {duration=hold+.05,sustain=true})
            end
            return nil,"watch charge for physical contact"
        end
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
    if Rey.wing(move) and obs.motion_bank_id and obs.motion_bank_id ~= 2 then window = nil end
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
                -- ab5b83 L1223/L3221 and the earlier captures place
                -- the remaining shock at ~95/90, after a f66 roll.
                window = bite and {86, 101} or {81, 103}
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
    if short_release and obs.move_action_enabled==false and hunter=="cSlidingSign" then
        -- At d01940 660.047 the roll was ignored during this transition.
        -- Lift sprint, leave the roll available for the next cRun sample.
        if self.cancel_slide~=self.move_started then
            self.cancel_slide=self.move_started
            return self:emit(now,.05,"strafe","release sprint before railgun roll",
                {direction=direction,duration=.09,sprint=false})
        end
        return nil,"waiting for slope transition"
    end
    if king then
        window={first,last}
        if king=="tail_arc_return" and self.return_arc~=self.move_started then
            self.return_arc,self.evaded=self.move_started,false
        end
        if king=="tail_spark" and self.tail_spark~=self.move_started then
            self.tail_spark,self.evaded=self.move_started,false
        end
    end
    local approach_slam=self.slam_wait
    if approach_slam then
        if move~="cBladeSlam" or approach_slam.uid~=obs.target_unique_index
            or approach_slam.owner~=obs.target_object_address or now<approach_slam.at or now-approach_slam.at>.23
            or (obs.motion_bank_id==2 and approach_slam.id~=id) then
            self.slam_wait=nil
        elseif obs.motion_bank_id==2 and frame and frame<=14 then
            window={0,14}
        end
    end
    if timed_shot and not fireball and shot.release and obs.target_profile=="rey_dau"
        and obs.target_legendary==2 and obs.quest_id==450 and obs.target_found and not nearby_shape then
        -- 0c9c62 at 2043.18/2183.91 s: immediate rolls were sent
        -- 14-15 frames before creation and expired before contact.
        -- Keep the old buffering margin on locked transitions only.
        local w=gs_window(obs,hunter,"dodge")
        local startup=w and number(obs.hunter_action_frame) and
            math.max(0,w[2]-obs.hunter_action_frame) or (obs.move_action_enabled and 0 or 10)
        local target=math.max(shot.window[1],shot.release-4-math.ceil(startup))
        local distant,geometry=Exchange.distant(obs,move)
        if distant and startup==0 then target=math.max(target,distant) end
        window={target,shot.window[2]}
        obs.rail_timing={release=shot.release,roll_at=target,buffer=startup,
            geometry=startup==0 and geometry or nil}
    end
    local body_observed = obs.body_attack_diag and obs.body_attack_diag.state
    local before_set_zero = obs.motion_bank_id == 2 and id == 167 and number(frame) and frame < 20
    local wide_glide = glide_contact and not nearby_shape
        and (now - self.move_started <= defense_span.glide or (obs.body_attack_shapes or 0) > 0)
        and ((obs.distance > 8 and (body_observed == "no_current_request" or before_set_zero))
            or (number(obs.body_attack_distance) and obs.body_attack_distance > 4.5))
    if space=="step" then
        timely=false
    elseif nearby_shape then
        timely = true
    elseif timeline and timeline.takeoff then
        if timeline.takeoff.expired then return nil end
        timely=timeline.takeoff.ready
    elseif timeline and timeline.phase and (timeline.preparation or timeline.between) then
        timely=false
    elseif wide_glide or hook_tell or move == "cRailgunShortRange" then
        -- Three separate contacts occurred as motion 366 transitions to 368.
        -- Make room during the preceding state and save the roll for release.
        timely = false
    elseif window and number(obs.action_frame) then
        if obs.action_frame > window[2] + 8 then return nil end
        timely = obs.action_frame >= window[1] and obs.action_frame <= window[2]
    elseif not defense_span[category] or now-self.move_started>defense_span[category] then
        -- The wing range override may outlive the attack classification
        -- in recovery (0f370c, 2/99 f125). Physical threats win above.
        return nil
    end
    local cancel_charge=self.charge_until and charging[hunter]
    if self.charge_until then self.charge_until = nil end
    local guard_start = obs.weapon_type == 0 and obs.drawn == true and guard_delay(obs,self.hunter_move) or nil
    local guard_angle = hit and hit.eta and (hit.impact_angle or hit.angle) or number(obs.body_attack_facing_deg) and obs.body_attack_facing_deg or obs.facing_bearing_deg
    if obs.target_profile=="rey_dau" and number(obs.facing_bearing_deg) and math.abs(obs.facing_bearing_deg)>90 then
        -- c72561: closest point -29 degrees, monster root -103.
        -- The shield came up, but the sweep still struck from behind.
        guard_angle=obs.facing_bearing_deg
    end
    -- c92539 and de485c: the R input preceded the observed precise guard by
    -- .36-.39s. Buffer earlier if the hunter is coming out of a roll, but
    -- only when the measured body is closing and the blade can face it.
    local body_guard = king~="wing_entry" and guard_start and body_guard_set(obs) and number(body_eta) and body_eta >= guard_start-.045
        and (not hit or not hit.eta or HitPolicy.guardable(hit) and hit.source=="active")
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
        local heavy=king=="slam_windup" or ((move=="cBladeSlam" or move=="cBladeSlamTired")
            and obs.motion_bank_id==2 and id and id>=301 and id<=304 and (frame or 0)<18)
        local guard = reachable_guard and not heavy and king~="wing_entry" and king~="tail_spark" and not close_beam and not wing and obs.weapon_type == 0 and obs.drawn == true and number(facing) and math.abs(facing) < (body_guard and 48 or 42)
            and (not hit or not hit.eta or HitPolicy.guardable(hit) and hit.source=="active")
            and (not number(obs.stamina_ratio) or obs.stamina_ratio > 0.16)
            and (category == "swing" or category == "area") and input_ready(obs, self.hunter_move, "guard")
        if not guard and not input_ready(obs, self.hunter_move, "dodge") then
            if cancel_charge then
                return self:emit(now,.045,"release","release locked charge before evasion")
            end
            return nil, "waiting for defensive cancel window"
        end
        if not guard and not cancel_charge and not close_beam and not timed_shot and not spark and not ground
            and Exchange.wait_roll(self,obs,now,hunter,move,hit) then
            return nil,"time roll for measured body entry"
        end
        if not guard and move=="cBladeSlam" and not cancel_charge and not ground and not spark then
            local mode,index=Response.slam(self,obs,now,hunter,move,hit)
            if mode=="wait" then return nil,"reserve free roll for crossing wing" end
            if mode=="sector" then direction=draw_directions[index+1] end
            self.slam_wait=nil
        end
        if not guard and not cancel_charge and not close_beam and not timed_shot and not spark and not ground
            and not nearby_shape and not (body_eta and body_eta<=.42) then
            local side=Discharge.alternative(self,obs,now,direction,move)
            if side then
                self.next_evade=now+.083
                return self:emit(now,.082,"strafe","step clear of delayed current",
                    {direction=draw_directions[side+1],duration=.18,sprint=not obs.drawn and (obs.stamina_ratio or 0)>=.24})
            end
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
        if dive then obs.rail_escape.response="dive" end
        return self:emit(now, 0.15, "dodge", dive and "sprint dive away from short railgun" or
            nearby_shape and "evade approaching monster collider" or move,
            {direction = direction,dive=dive or nil})
    end
    if now >= self.next_input then
        if not nearby_shape and not ground and not spark and not close_beam then
            if not timely then
                local face,note=Exchange.face(self,obs,now,move)
                if note then return face,note end
            end
            local step,note=Exchange.reserve(self,obs,now)
            if note then return step,note end
            if not timely and (not body_eta or body_eta>.48) then
                step,note=Duel.advance(self,obs,now,move,nearby_shape,body_eta,ground,spark,timely)
                if note then return step,note end
                step,note=Exchange.close_early(self,obs,now,move)
                if note then return step,note end
            end
        end
        local advance = not king and not fireball and not timed_shot and not glide_contact and category ~= "area" and obs.distance > 10 and number(obs.bearing_deg)
            and math.abs(obs.bearing_deg) <= 48
        local stamina_ok = not number(obs.stamina_ratio) or obs.stamina_ratio >= 0.22
        local escape_sprint = not nearby_shape and not timely and
            (king=="rail_aim" or move == "cRailgunShortRange" or timed_shot and obs.action_frame < shot.window[1] - 48)
        if escape_sprint and obs.exchange and obs.drawn and obs.distance<=29 and move=="cToRailgunAttack"
            and obs.motion_bank_id==50 and id>=163 and id<=166 and frame<=111 then
            -- At f29 and f4, Shift took the guard out of both deep
            -- overlaps at 402s and 878s. Stay mobile with R available.
            escape_sprint=false
            obs.exchange.reserve="ground_beam_guard"
        end
        -- A shift input between the two shots of 2/358 locked the hunter in
        -- cWpMoveOff through the second roll. Allow a sidestep with sword out.
        if fireball and fire_release[id] and fire_release[id][2] then escape_sprint = false end
        if timed_shot and not fireball and obs.drawn and ((hunter or ""):match("^cDodge")
            or timeline and timeline.phase and not timeline.preparation) then
            -- 4ab79d f10: Shift turned the last roll into cWpDodgeOff,
            -- consuming the remaining back-step shot windup.
            escape_sprint=false
        end
        if close_beam and obs.target_profile=="rey_dau" and obs.drawn and
            ((obs.motion_bank_id==2 and (id==363 or id==364) and (frame or 0)>=12)
            or self.early_clear==self.move_started or slash_chain[self.hunter_move]
            or self.hunter_move=="cAttackToWalk" or self.hunter_move=="cAttackToWalkLater"
            or (self.hunter_move or ""):match("^cDodge")) then
            escape_sprint=false
        end
        local movement = {direction=direction, forward=advance, sprint=(obs.drawn == false or escape_sprint) and stamina_ok, duration=0.38}
        local chain=obs.rey_chain
        if space=="step" and not close_beam then
            if not glide_contact then
                local side=self.escape_side or self.side
                if obs.rey_lane_yaw then
                    side=(obs.rey_lane_yaw-obs.bearing_deg+180)%360-180<0 and "left" or "right"
                end
                movement.direction=draw_directions[Pressure.move(obs,side)]
            end
            movement.forward,movement.sprint,movement.duration=false,obs.drawn==false and stamina_ok,.21
            return self:emit(now,.105,"strafe","close along clear flank",movement)
        end
        if chain and not nearby_shape and not timed_shot and not timely and not close_beam
            and not glide_contact and obs.distance>=8 and number(obs.bearing_deg)
            and (chain.kind=="sweep" or chain.kind=="shot" or chain.kind=="hook"
                 or chain.kind=="burst" or chain.kind=="thrust") then
            movement.direction=draw_directions[Pressure.move(obs,self.escape_side or self.side)]
            movement.forward,movement.sprint,movement.duration=false,obs.drawn==false and stamina_ok,.21
            chain.response="flank"
            return self:emit(now,.11,"strafe","close outside predicted follow-up",movement)
        end
        -- While already running clear of a tell, a max potion can ride on
        -- that same movement. Rolls, counters and guards above stay exclusive.
        local clear = not nearby_shape and not advance and obs.distance >= 12
            and (category == "aim" or category == "area" or timed_shot)
            and (not number(obs.body_attack_distance) or obs.body_attack_distance >= 8)
        -- In d01940 a dust request at 50/170 f77 kept the hunter in
        -- cWalk through a sent roll and a 69 HP impact. Keep running,
        -- but reserve the last part of a beam tell for the roll itself.
        if close_beam or (timed_shot and not fireball and shot.window[1]-frame<72) then
            clear=false
        end
        if clear and movement.sprint and obs.mounted == false and number(obs.health_ratio) and obs.health_ratio <= 0.55
            and (self.hunter_move == "cDash" or self.hunter_move == "cRun") then
            self:add_side_item(movement, obs, self:heal_item(obs, now, true), now)
        end
        return self:emit(now, 0.18, "strafe", move, movement)
    end
    return nil, "defending"
end

function Combat:cross_mounted(obs,now,crossing)
    if now<self.next_input then return nil,"crossing while mounted" end
    if not self.ride_lane or now>self.ride_lane.expires or self.ride_lane.uid~=obs.target_unique_index then
        self.ride_lane={uid=obs.target_unique_index,side=self.side}
    end
    self.ride_lane.expires=now+.4
    local yaw=obs.bearing_deg+(self.ride_lane.side=="left" and -90 or 90)
    if crossing=="shot" or crossing=="short" then yaw=Rey.escape_angle(self,obs,now) or yaw end
    if crossing=="short" then
        yaw=Rey.escape_step(self,obs,now,yaw) or Rey.short_clearance(obs,yaw)
    end
    local direction=draw_directions[math.floor((yaw+22.5)/45)%8+1]
    obs.ride_crossing=crossing
    return self:emit(now,.14,"strafe","cross attack while mounted",{direction=direction,move_yaw=yaw,sprint=true,duration=.26})
end

function Combat:steer_mount(obs,now,move,category,hunter,crossing,recovery)
    local through=Rey.ride_through(obs,move,category)
    if category=="glide" and obs.motion_bank_id==2 and (obs.motion_id==153 or obs.motion_id==154)
        and (obs.action_frame or 0)>18 and (obs.body_attack_shapes or 0)==0 then through=false end
    local action,keys=Rider.read(self,obs,now,hunter,move,crossing,through,recovery)
    if not action then return end
    if action=="dismount" or action=="mount" then
        self.rescue,self.orbit,self.ride_point,self.ride_recovery=nil,nil,nil,nil
        self.next_mount=now+(action=="dismount" and 1.6 or 2)
        return self:emit(now,.24,action,action=="dismount" and "land from combat orbit" or "resume route after orbit")
    end
    if crossing then obs.ride_crossing=crossing end
    if self.rescue and not crossing and (obs.health_ratio or 1)<.45 and obs.distance>=13
        and not obs.item_pending and not self.rescue.side_attempt and (obs.body_attack_shapes or 0)==0 then
        local item=self:heal_item(obs,now,true)
        if item then
            self.rescue.side_attempt=true
            self:add_side_item(keys,obs,item,now)
        end
    end
    return self:emit(now,.12,"strafe","circle and rejoin target",keys)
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
        local move,category=enemy_move(obs)
        local crossing=Rey.ride_crossing(obs,move,category)
        local rider,note=self:steer_mount(obs,now,move,category,hunter_move,crossing,Rey.recovery(obs,move))
        if note then return rider,note end
        if obs.target_profile=="rey_dau" and (migrating[move] or obs.distance>66) then
            self.rescue,self.rescue_attempted=nil,nil
            return nil
        end
        if crossing then return self:cross_mounted(obs,now,crossing) end
        -- ab5b83: at 98.7/150 HP, galloping directly away from
        -- the target for 10 s turned 29 m into 122 m. Stay aboard and
        -- resume pursuit, rather than dismounting to immediately remount.
        if obs.target_profile=="rey_dau" and obs.health_ratio>=.60 and obs.distance>=34
            and obs.target_found and obs.mount_navigating and not obs.item_pending
            and number(obs.bearing_deg) and math.abs(obs.facing_bearing_deg or 0)>=130
            and now-rescue.riding_since>=3 and hunter_move=="cPorterRideDash"
            and (obs.body_attack_shapes or 0)==0 then
            self.rescue,self.rescue_attempted=nil,nil
            local dir=draw_directions[math.floor((obs.bearing_deg+22.5)/45)%8+1]
            return self:emit(now,.21,"strafe","turn rescued rider back toward target",
                {direction=dir,move_yaw=obs.bearing_deg,sprint=true,duration=.34})
        end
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
        local emergency=self:heal_item(obs,now,true)
        for _, item in ipairs({emergency or "max_potion", "mega_potion", "potion"}) do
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
        -- a3ac1e L920, the rescue started 1.47s after the call. At the
        -- end of the pass, the next beam fired during the pickup. Allow
        -- normal recovery and a timed defense when not critically hurt.
        local m=enemy_move(obs)
        if obs.quest_id==450 and obs.target_id==23 and obs.target_legendary==2 and obs.health_ratio>=.30
            and obs.distance>=12 and obs.distance<=30 and obs.drawn and obs.rey_forecast
            and obs.rey_forecast.family=="pass_end" and m=="cToBladeGlideFromGroundToGroundAttack"
            and obs.motion_bank_id==2 and (obs.motion_id==153 or obs.motion_id==154)
            and obs.action_frame>=12 and not obs.storm and not obs.ground_events
            and (obs.body_attack_shapes or 0)==0 then
            obs.rescue_deferred="landing_to_shot"
            return nil,"avoid pickup during a second pass or shot"
        end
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
    if obs.target_profile=="rey_dau" then
        local key,why=self:protect_combo(obs,now,left,4,"roar",move)
        if why then return key,why end
    end
    local face = obs.facing_bearing_deg
    local aimed = number(face) and math.abs(face) <= 54
    -- 727f67 at 104.8 s: the monster pivot swept through the hunter
    -- from +1.10 m to behind them during an otherwise timely guard.
    local under=obs.target_profile=="rey_dau" and obs.distance<=5.5
        and (obs.head_age or 1)<=.16 and math.abs(obs.head_facing_bearing_deg or 0)>=78
    if under and obs.distance<2.5 then aimed=false end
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
            return self:emit(now, .08, "charge", "sustain charge for roar", {duration=hold+.08,sustain=true})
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
    if obs.gs_flags and obs.hunter_motion_bank_id==20 and obs.hunter_motion_id==248
        and (hunter=="cSpiritVerticalSlash" or hunter=="cSpiritVerticalSlash2")
        and number(obs.hunter_action_frame) and stamina and input_ready(obs,hunter,"dodge") then
        local pending=167-obs.hunter_action_frame
        if pending>2 and left>=pending-2 and left<=pending+7 then
            self.roar_answer,self.charge_until="dodge",nil
            return self:emit(now,.13,"dodge","buffer true-slash roll before roar",{direction=self.side})
        end
    end
    if left > 17 then
        if self.charge_until then return nil, "waiting for queued roar charge" end
        -- 4ab79d 224.12/529.25: a true charge starting with 117
        -- roar frames left reached only 20/326 f95-96 at impact.
        -- Recover the blade and face the roar instead. Hold an existing
        -- charge through its real shoulder window in the branch above.
        if obs.target_profile=="rey_dau" and hunter=="cStrongVerticalSlash"
            and obs.hunter_motion_id==237 and obs.hunter_motion_bank_id==20
            and number(obs.hunter_action_frame) then
            if obs.hunter_action_frame>=81 and now>=self.next_input and left>=24
                and number(obs.bearing_deg) and math.abs(obs.bearing_deg)<=38 then
                return self:emit(now,.14,"approach","recover strong slash to face roar",{duration=.12})
            end
            return nil,"reserve strong slash recovery for roar"
        end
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
        if (not aimed or under) and left>=61 and left<=110 and obs.drawn==true and offset_neutral[hunter]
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
    if Exchange.save_cancel(obs,self.last_move,hunter) then
        return nil,"keep roll for the returning wing"
    end
    -- A 248 finisher hit at 100-111 and ran until 361. Buffer a roll at
    -- 150 for the 167 cancel. Whiffs must also clear their actual hit phase.
    local angle = obs.aim_bearing_deg or obs.bearing_deg
    if not number(angle) then return end
    if finisher then
        local yaw,look=Duel.reset_line(self,obs)
        if yaw then
            self.recovery_sent=true
            return self:emit(now,.14,"dodge","roll toward grounded head after true slash",
                {direction=draw_directions[math.floor((yaw+22.5)/45)%8+1],move_yaw=yaw,
                    steer_degrees=math.min(17,math.max(-17,look*.5)),duration=.14})
        end
    end
    if reach >= 11 and math.abs(angle) <= 40 and not self.melee_focus
        and obs.move_action_enabled == true and obs.hunter_action_frame >= gs_window(obs,hunter,"dodge")[2] then
        self.sprint_chase, self.recovery_sent = true, true
        return self:emit(now, .16, "approach", "sheathe and chase after swing",
            {sprint=true, duration=.36, steer_degrees=angle*.5,move_yaw=angle})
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
        {direction=direction,move_yaw=angle,sprint=run,duration=.24})
end

local function decide(self,obs,now)
    if type(obs) ~= "table" or not number(now) then return nil, "invalid sample" end
    obs.strike_plan=nil
    local unavailable = (number(obs.health_ratio) and obs.health_ratio <= 0) or
        (not number(obs.distance) or obs.distance < 0)
    if unavailable then
        self.wake.run,self.combo_request,self.expected_defense=nil,nil,nil
        if number(obs.health_ratio) and obs.health_ratio <= 0 then self.rescue, self.rescue_attempted = nil, nil end
        if self.charge_until then
            self.charge_until = nil
            return self:emit(now, 0.1, "release", "hunter or target unavailable")
        end
        return nil, "waiting for hunter and target"
    end
    local move, category = enemy_move(obs)
    Attention.observe(obs,now)
    Pressure.observe(self,obs,now,move)
    Read.observe(self,obs,now,move)
    local plan = Plan.read(obs, now)
    local timeline=Timeline.read(self,obs,now,move,plan)
    obs.combat_plan = plan
    local prepare = Plan.prepare(obs, plan)
    if plan then plan.prepare = prepare end
    -- A bank-50 bite is still winding up. Defer the generic first-frame
    -- roll while the real attack track has not started.
    if plan and plan.kind == "melee" and obs.motion_bank_id == 50 and category == "swing"
        and obs.target_anatomy == "rathalos" and not fire_window(obs,move) then category = nil end
    local hunter_move = type(obs.hunter_action_name) == "string" and obs.hunter_action_name:match("([%w_]+)$") or nil
    GSPlan.observe(self,obs,hunter_move,now)
    StormGuard.observe(self,obs,now,move,hunter_move)
    GSDefense.observe(self,obs,now,hunter_move)
    if obs.gs_response then Timeline.respond(self,obs,obs.gs_response.result) end
    self.melee_focus = obs.drawn == true and (obs.focus_active == true or hunter_move == "cAimIdle"
        or (obs.aim_active == true and obs.aim_type == 3))
    if hunter_move ~= self.hunter_move then
        if self.hunter_move=="cGuardReaction_Tech" or self.hunter_move=="cGuardReaction_TechMiddle" then
            self.post_tech=now
        elseif hunter_move~="cAttackToWalk" and hunter_move~="cAttackToWalkLater" then self.post_tech=nil end
        if (hunter_move=="cAttackToWalk" or hunter_move=="cAttackToWalkLater")
            and self.hunter_move=="cStrongVerticalSlash" then
            self.strong_recovery=now
        elseif hunter_move~="cAttackToWalk" and hunter_move~="cAttackToWalkLater" then
            self.strong_recovery=nil
        end
        self.before_hunter,self.hunter_move,self.hunter_since=self.hunter_move,hunter_move,now
        self.chain_attempts, self.next_chain = 0, now
        self.recovery_sent, self.stroke_hit, self.stroke_count = nil, false, obs.hit_count
    end
    if self.stroke_count and obs.hit_count and obs.hit_count > self.stroke_count then self.stroke_hit = true end
    local follow,follow_note=Offset.observe(self,obs,now,hunter_move)
    if follow_note then return follow,follow_note end
    local rescue, rescue_reason = self:rescue_knockdown(obs, now, hunter_move)
    if rescue_reason then return rescue, rescue_reason end
    local cover,source=GSPlan.continue_block(obs,hunter_move,move,now)
    if not cover then cover,source=Wing.carry(self,obs,now,hunter_move,move) end
    if cover and (not self.guard_until or self.guard_until<now+cover-.10)
        and now>=(self.cover_retry or 0) then
        self.guard_until,self.cover_retry=now+cover,now+.23
        self.charge_until=nil
        if source=="rail" then self.burst_guard,self.burst_sent=now+cover,now end
        if source=="pulse" and obs.storm and obs.storm.source=="point" and obs.storm.last then
            self.block_carry={uid=obs.target_unique_index,owner=obs.target_object_address,source=source,at=now,last=now,
                impact=now+obs.storm.lead,expires=math.min(now+cover,obs.storm.last+.16)}
        elseif source=="glide" then
            self.block_carry={uid=obs.target_unique_index,owner=obs.target_object_address,source=source,
                at=now,last=now,impact=now+obs.wing_carry.left,expires=now+cover}
        elseif source=="body" then
            self.block_carry={uid=obs.target_unique_index,owner=obs.target_object_address,source=source,at=now,last=now,
                impact=now+obs.hit_forecast.entry,expires=now+cover}
        end
        obs.gs_route="continue_guard_"..source
        return self:emit(now,.12,"guard","carry guard through a second contact",
            {duration=cover+.055,continue_guard=true})
    end
    local refill=GSPlan.renew(self,obs,hunter_move,now)
    if refill then
        return self:emit(now,.08,"guard","extend guard to updated body contact",
            {duration=refill+.065,continue_guard=true})
    end
    if GSPlan.covering(self,obs,hunter_move,now) then return nil,"hold guard across overlapping discharge" end
    local rising,rise_note=Response.rise(self,obs,now,hunter_move,move)
    if rise_note then
        if rising then GSDefense.expect(self,obs,now,rising) end
        return rising,rise_note
    end
    if recovering(obs, hunter_move) then
        if self.charge_until then
            self.charge_until = nil
            return self:emit(now, 0.1, "release", "hunter interrupted")
        end
        return nil, "hunter recovering from hit"
    end
    local frame = obs.action_frame
    local down_left=Exchange.topple(self,obs,now,move)
    local recovery_frames=down_left or Rey.recovery(obs,move)
    obs.rey_recovery_frames=recovery_frames
    Exchange.observe(self,obs,now,move,hunter_move,recovery_frames)
    local reach_budget=Exchange.draw_budget(obs,recovery_frames)
    local primary,alternative,choice=Candidates.compare(obs,hunter_move,reach_budget,self.stroke_hit)
    local active=self.config.parts~="shadow" and obs.target_profile=="rey_dau"
    local strike=active and alternative or primary
    if choice then
        choice.applied=active and choice.changed
        obs.aim_decision=choice
        if active then
            strike=StrikePlan.select(self,obs,now,hunter_move,primary,strike,choice,reach_budget,self.stroke_hit)
        end
    end
    if recovery_opening(move, obs.motion_id, frame, obs.motion_bank_id) or (obs.in_combat == false
        and (move == "cSunbathing" or move == "cToSunbathingEnd")) then category = "opening" end
    if self.last_move ~= move or not self.move_started then
        self.move_started = now
    end
    -- d9dcf3 kept the transition class for 41 s. Loop 4/40 is already
    -- asleep. Bound the fallback for missing transition telemetry as well.
    if category == "falling_asleep" and (Wake.loop(obs)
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
    local changed=self.last_move~=move or (obs.motion_id and self.enemy_motion~=obs.motion_id)
        or (number(frame) and number(self.frame) and frame+2<self.frame)
    if timeline and timeline.phase then
        -- eeec02, 493.44 -> 496.81: the timeline saw the next
        -- projectile during a knockdown. The decision loop did not.
        -- Compare against the last *processed* action and fire phase,
        -- so the previous takeoff roll cannot consume another attack.
        changed=timeline.changed or self.last_move~=move or self.armed_action~=timeline.action_id
            or self.armed_phase~=timeline.phase
        self.armed_action,self.armed_phase=timeline.action_id,timeline.phase
    else self.armed_action,self.armed_phase=nil,nil end
    if timeline and timeline.takeoff and self.last_move==move and
        ((self.enemy_motion==365 and obs.motion_id==367) or
        (self.enemy_motion==366 and obs.motion_id==368)) then changed=false end
    if changed then
        if self.evaded then self.side = self.side == "left" and "right" or "left" end
        self.last_move = move
        self.evaded = false
    end
    self.frame, self.enemy_motion = frame, obs.motion_id
    if down_left then
        category=Exchange.charge(self,obs,hunter_move,down_left) and "opening" or nil
    elseif recovery_frames and recovery_frames>0 then
        -- Advance the chain with quick cuts. Only commit to charged
        -- finishers if the observed clip can actually cover the windup.
        if self.charge_until or (hunter_move=="cStrongVerticalSlash" and recovery_frames>=230)
            or (hunter_move=="cVerticalSlash" and recovery_frames>=430) then
            category="opening"
        else
            category=nil
        end
    end
    if category == "finished" or (number(obs.target_hp) and obs.target_hp <= 0) then
        if self.charge_until then
            self.charge_until = nil
            return self:emit(now, 0.1, "release", "target finished")
        end
        return nil, "target finished"
    end
    local reaction, cue = self:answer_roar(obs,now,move)
    if cue then GSDefense.expect(self,obs,now,reaction); return reaction, cue end
    local slope,slope_note=Response.slope(self,obs,now,hunter_move,category)
    if slope_note then return slope,slope_note end
    -- Threat transitions can interrupt movement and item recovery delays.
    local defense, reason = self:defend(obs, now, move, category)
    if reason then
        GSDefense.expect(self,obs,now,defense)
        if defense and (defense.action=="dodge" or defense.action=="guard" or defense.action=="tackle") then
            Timeline.respond(self,obs,"requested")
        end
        return defense,reason
    end
    if obs.exchange and obs.exchange.stage=="roar" then
        local reply,note=Duel.riposte(self,obs,now,hunter_move,move)
        if note then return reply,note end
    end
    if obs.pressure and obs.pressure.mode=="press" then
        prepare=nil
        if plan then plan.prepare=nil end
    end
    if Offset.reaction(hunter_move) then return nil,"wait for offset follow-up evidence" end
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
    local special,why_special=Duel.depart(self,obs,now,hunter_move,move)
    if why_special then return special,why_special end
    special,why_special=Wing.ready(self,obs,now,move,hunter_move)
    if why_special then return special,why_special end
    special,why_special=Duel.down_draw(self,obs,now,hunter_move)
    if why_special then return special,why_special end
    special,why_special=Duel.down_step(self,obs,now,hunter_move)
    if why_special then return special,why_special end
    special,why_special=Duel.down_shoulder(self,obs,now,hunter_move)
    if why_special then return special,why_special end
    special,why_special=Duel.critical(self,obs,now,hunter_move,move)
    if why_special then return special,why_special end
    special,why_special=Duel.pierce_exit(self,obs,now,hunter_move,move)
    if why_special then return special,why_special end
    special,why_special=Finishers.step(self,obs,now,hunter_move,move,strike,recovery_frames)
    if why_special then return special,why_special end
    special,why_special=Duel.horn(self,obs,now,hunter_move,move)
    if why_special then return special,why_special end
    special,why_special=Duel.short_end(self,obs,now,hunter_move,move)
    if why_special then return special,why_special end
    special,why_special=Duel.after_tackle(self,obs,now,hunter_move,move)
    if why_special then return special,why_special end
    local push,why_push=Exchange.shoulder(self,obs,now,hunter_move,strike)
    if why_push then return push,why_push end
    if self.charge_until then
        -- Patch 014 wp00globalactionparam: LV3 at 2.30 s, overcharge at 3.00 s.
        if Lifecycle.charge_check(self,obs,now,hunter_move) then
            self.charge_until,self.charge_action=nil,nil
            return self:emit(now,.12,"release","release unconfirmed or ended charge")
        end
        -- Focus and animation startup change the time, so prefer the observed level.
        local level = obs.charge_level or 0
        local started = not self.charge_action or not hunter_move or hunter_move == self.charge_action
        local ready = started and (level >= 3 or obs.max_charge == true)
        local charge_distance = strike and strike.distance or number(obs.aim_distance) and obs.aim_distance or obs.distance
        local crit=self.ordinary_charge and self.ordinary_charge.critical and move=="cDamageCriticalHit"
            and obs.motion_bank_id==3 and obs.motion_id==79 and obs.exchange
            and (obs.exchange.frames or 0)>=99 and obs.distance<17 and not obs.storm and not obs.ground_escape
        if (crit or category == "opening" and charge_distance <= 9
            or Duel.keep_on_fall(self,obs,now,hunter_move,move)) and not ready and now < self.charge_until then
            if obs.charge_request and obs.charge_request.state~="confirmed" then
                return nil,"await charge startup"
            end
            return nil, "charging great sword"
        end
        self.charge_until = nil
        return self:emit(now, 0.42, "release", "release great sword charge")
    end
    if now < self.next_input then
        local draw=active and strike and strike.reachable and self.last_input=="approach"
            and now-self.last_input_at>=(obs.strike_plan and .018 or .055) and obs.drawn==false and obs.move_action_enabled
            and (hunter_move=="cRun" or hunter_move=="cDash")
        local chain=active and strike and strike.reachable and self.last_input=="attack"
            and self.chain_attempts==0 and now>=self.next_chain and slash_chain[hunter_move]
            and gs_window(obs,hunter_move,GSPlan.chain(obs,hunter_move))
            and input_ready(obs,hunter_move,GSPlan.chain(obs,hunter_move))
        if not draw and not chain and not Exchange.interrupt_settle(self,obs,now,hunter_move,strike) then
            return nil,"input settling"
        end
        obs.early_draw,obs.early_chain=draw or nil,not not chain
    end
    local cancel, why = self:cancel_swing(obs, now, hunter_move)
    if why then return cancel,why end
    -- Navigation cannot take over a committed finisher. Guard and dodge have
    -- already had a chance to use the measured cancel paths above.
    if finishing_swing(hunter_move) then return nil, "great sword finishing swing" end
    if charging[hunter_move] then return nil, "great sword charge already underway" end
    if hunter_move == "cWpMoveOn" then return nil, "moving draw underway" end
    if hunter_move == "cIdleToCharge" then return nil, "slash startup" end
    if slash_chain[hunter_move] then
        local follow = GSPlan.chain(obs,hunter_move)
        if gs_window(obs,hunter_move,follow) and not input_ready(obs,hunter_move,follow) then
            return nil, "protect swing until combo window"
        end
    end
    -- A normal attack while the roll is still locked can become a
    -- shoulder or be dropped. Only the explicit defensive routes above
    -- may pre-buffer a transition during that phase.
    if obs.move_action_enabled==false and hunter_move and
        (hunter_move:match("^cDodge") or hunter_move:match("^cAimDodge")) then
        return nil,"wait for roll recovery"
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
    -- 4ab79d: at 16 HP a rejected dust use was followed by a mount
    -- order before the receipt timeout. A different available heal can
    -- ride on a lateral escape. No item may replace defense or a hit.
    if obs.target_profile=="rey_dau" and item_safe and (obs.health_ratio or 1)<.35
        and obs.drawn==false and distance>=34 and not obs.damage_action then
        if item_on_foot and number(obs.bearing_deg) then
            local pending=obs.item_pending and (quick_healing[obs.pending_item_name] or drinks[obs.pending_item_name])
            local heal=not pending and self:heal_item(obs,now) or nil
            if heal or pending then
                local yaw=obs.bearing_deg+(self.side=="left" and -90 or 90)
                local move_away={direction=draw_directions[math.floor((yaw+22.5)/45)%8+1],move_yaw=yaw,
                    sprint=not (drinks[heal or obs.pending_item_name] or
                        (self.drink_walk_until and now<self.drink_walk_until)),duration=.26}
                return self:emit(now,.16,"strafe","verify emergency heal before mounting",
                    self:add_side_item(move_away,obs,heal,now))
            end
        elseif obs.mounted and (hunter_move=="cPorterRideRun" or cruising) and distance>=40 then
            local heal=self:heal_item(obs,now,true)
            if heal then return self:use(obs,heal,now) end
        end
    end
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
    -- A distant automatic transfer is time otherwise lost to a drink
    -- at the next landing. Never interrupt a local exchange or evade.
    if self.config.input_backend=="gamepad" and obs.target_profile=="rey_dau" and obs.quest_id==450
        and obs.mounted and obs.mount_navigating and not obs.drawn and cruising and distance>=110
        and obs.in_combat==false and (obs.health_ratio or 1)<.54 and not self.rescue
        and not self.sharpen_select and not self.sharpening and not obs.item_pending
        and not obs.damage_action and now>=(self.ride_heal_after or 0)
        and self:can_use(obs,"mega_potion",now) then
        self.ride_heal_after=now+42
        local item,note=self:use(obs,"mega_potion",now)
        item.riding_buff=true
        return item,note
    end
    if self.sharpen_select and Edge.travel(obs,true) and not self.rescue then
        return nil,"riding to target"
    end
    -- 0c9c62 586-594 s: two unverified refreshes occupied all
    -- remaining distance while the white tier had only 130/600 units.
    -- After the long buff, give a worn edge this quiet stretch. Never
    -- block an emergency response or keep riding just to finish.
    if obs.mounted and not self.sharpening and buff~="mega_demondrug" and buff~="demondrug" then
        local maintenance=Edge.request(self,obs,now,hunter_move)
        if maintenance then return maintenance,"sharpen during automatic ride" end
    end
    if self.sharpening or self.sharpen_select or now<(self.reserve_edge or 0) and obs.mounted then buff=nil end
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
        local crossing=Rey.ride_crossing(obs,move,category)
        local rider,note=self:steer_mount(obs,now,move,category,hunter_move,crossing,recovery_frames)
        if note then return rider,note end
        if crossing then return self:cross_mounted(obs,now,crossing) end
        if item_safe and not cruising and distance >= 23 and hunter_move == "cPorterRideIdle" then
            local heal = self:heal_item(obs, now)
            if heal then return self:use(obs, heal, now) end
        end
        -- In f7bbbb a buff stop at 31m let the still-migrating target gain
        -- another 244m. Stay mounted until the migration animation ends.
        local punish_landing=Rey.land_for_opening(obs,move,recovery_frames)
        if not migrating[move] and (distance <= 13 or punish_landing) and now >= self.next_mount
            and not Rey.ride_through(obs,move,category) then
            self.ride_point, self.ride_recovery = nil, nil
            self.next_mount = now + 1.6
            return self:emit(now, 0.25, "dismount", punish_landing and "land for ground beam recovery" or "arrived")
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
    local aim_kind=obs.aim_kind
    if strike then
        distance,bearing,aim_kind=strike.distance,strike.bearing_deg,strike.kind
    elseif aim_on_part then
        distance, bearing = obs.aim_distance, obs.aim_bearing_deg
    end
    if not number(bearing) then return nil, "waiting for target bearing" end
    local angle = math.abs(bearing)
    local tolerance = distance <= 7 and 24 or 14
    local steer
    -- The target point is inside the body. After walking up against a large
    -- monster's flank, a short probing strike can connect before that point.
    if not self.progress_at or self.progress_uid~=obs.target_unique_index or self.progress_distance-obs.distance > 0.9
        or (not obs.player_position and self.progress_distance<=7.5 and obs.distance>7.5) then
        self.progress_at,self.progress_distance,self.progress_uid=now,obs.distance,obs.target_unique_index
    end
    local stalled = now - self.progress_at >= 1.25
    local reach = self.config.reach or (obs.target_profile == "generic" and 4.5 or 7.5)
    local in_reach = distance <= reach or (stalled and distance <= reach + 1.5)
    local body_aligned = false
    local correction
    if strike and obs.weapon_type==0 then
        in_reach,body_aligned,correction=strike.reachable,strike.aligned,strike.correction
        obs.rey_draw_sector=strike.sector
    elseif aim_on_part then
        in_reach = distance <= (self.config.reach or 5)
    elseif obs.aim_kind and obs.weapon_type==0 and (obs.aim_age or obs.aim_candidates) then
        -- An old joint must not enlarge the envelope to the root fallback.
        return nil,"waiting for fresh strike point"
    end
    local block=Progress.read(self,obs,now,in_reach)
    -- A reachable opening (including a moving draw) goes straight to the
    -- attack decision below. Use a verified retreat when the hunter is hurt
    -- and has no immediate strike. Sheathing is part of that sprint.
    local hp = obs.health_ratio
    local stock = obs.inventory or {}
    local needs_heal = number(hp) and hp > 0 and hp <= 0.68
    local has_heal = (stock.max_potion or 0) > 0 or (stock.mega_potion or 0) > 0 or (stock.potion or 0) > 0
        or (obs.target_profile=="rey_dau" and ((stock.ancient_potion or 0)+(stock.dust_of_life or 0)+(stock.lifepowder or 0)>0))
    local recovering_drink = self.drink_walk_until and now < self.drink_walk_until
    local urgent = needs_heal and hp < 0.43
    if obs.target_profile=="rey_dau" and obs.quest_id==450 and obs.target_legendary==2 then
        if not urgent or in_reach or obs.item_pending or recovering_drink then self.retreat_at=nil
        else
            self.retreat_at=self.retreat_at or now
            -- An unusable slot is not a reason to circle indefinitely.
            if now-self.retreat_at>3.2 and not self:heal_item(obs,now,true) then urgent=false end
        end
    end
    -- A straight 24 m retreat hit the ST401 wall repeatedly in b054e0.
    -- After a wall contact, move along it until the hunter is back on open ground.
    if obs.arena and hunter_move and hunter_move:find("Wall", 1, true) then
        self.wall_until = now + 1.15
    end
    local near_wall = self.wall_until and now < self.wall_until
    local drink_range = obs.arena and 18 or 24
    -- f06b5a 967.55: 1 HP and 230 recovery frames, no usable quick
    -- stack. Waiting for 24 m wasted the entire recovery before a glide.
    if obs.quest_id==450 and obs.target_profile=="rey_dau" and obs.target_legendary==2
        and hp and hp<=.15 and obs.drawn==false and not in_reach and item_safe
        and recovery_frames and recovery_frames>=150 and not self:heal_item(obs,now,true)
        and not obs.ground_events and not obs.storm and not obs.beam_events
        and (obs.body_attack_shapes or 0)==0 and not (obs.enemy_intent and obs.enemy_intent.change_requested) then
        drink_range=14
    end
    local distant_heal = needs_heal and hp <= 0.60 and item_safe and obs.distance >= drink_range
        and self:heal_item(obs, now) ~= nil
    local recovering_target = plan and plan.kind == "recover" and obs.aim_reachable == true
    local punish = (down_window or recovering_target) and distance <= 12 and hp and hp >= .30 and not recovering_drink
        and (not number(obs.body_attack_distance) or obs.body_attack_distance > 5)
    if recovery_frames and recovery_frames>=95 and hp and hp>=.42 and distance<=14 then punish=true end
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
        if not near_wall then
            local arc=Pressure.retreat(obs,self.side,walking)
            if arc then direction=draw_directions[arc] end
        end
        local movement = {direction=direction, sprint=not walking, duration=0.36,
            move_yaw=not near_wall and obs.recovery_arc and obs.recovery_arc.yaw or nil}
        return self:emit(now, 0.19, "strafe", walking and "walk clear while drinking" or "retreat to heal",
            self:add_side_item(movement, obs, item, now))
    end
    if near_wall and not in_reach then
        return self:emit(now, .18, "strafe", "sidestep arena wall", {direction=self.side, duration=.28})
    end
    if active and obs.exchange then
        local step,note=Exchange.reserve(self,obs,now)
        if note then return step,note end
        if not block then
            step,note=StrikePlan.step(self,obs,now,hunter_move,move or "",strike)
            if note then Progress.approach(self,obs,now);return step,note end
        end
        if not in_reach then
            step,note=Exchange.redirect(self,obs,now,hunter_move,move or "",strike)
            if note then Progress.approach(self,obs,now);return step,note end
        end
    end
    if not in_reach and block and angle<=24 and aim_on_part and obs.target_profile=="rey_dau" then
        local dir=Progress.recover(self,obs,now,block)
        if dir then
            return self:emit(now,.36,"strafe","reposition after stalled approach",{direction=dir,duration=.30})
        end
    end
    if correction == "flank" then
        return self:emit(now, 0.22, "strafe", "move to a reachable flank", {direction=self.side, duration=0.34})
    elseif correction == "align" then
        return self:emit(now, 0.16, "approach", "align hunter with strike point",
            {duration=0.13,move_yaw=bearing,stick=.76})
    end
    if active and not in_reach then
        local lead=Landing.approach(obs,strike)
        if lead then bearing,angle=lead,math.abs(lead) end
    end
    local chasing = not in_reach and obs.weapon_type == 0 and distance >= 6.5
    if self.config.input_backend=="gamepad" and not in_reach and angle>tolerance and not body_aligned
        and obs.move_action_enabled==true and obs.drawn==false and not obs.mounted and not self.melee_focus
        and not obs.ground_escape and not obs.rail_escape and not obs.storm and distance>=5.3 then
        steer=math.max(-18,math.min(18,bearing*.52))
    elseif (distance > 10 or chasing) and angle >= 14 and angle <= 55 and not body_aligned then
        steer = math.max(-18, math.min(18, bearing * 0.5))
    elseif angle > tolerance and not body_aligned then
        return self:emit(now, 0.10, "turn", "face target", {degrees = math.max(-65, math.min(65, bearing))})
    end
    if not in_reach then
        local blocked=Progress.obstacle(self,obs,now)
        if not self.pursuit and obs.target_profile~="rey_dau" then blocked=now-self.progress_at>4 end
        if obs.distance > 16 and blocked and obs.mounted == false and now >= self.next_mount then
            self.next_mount,self.progress_at,self.pursuit=now+7,now,nil
            return self:emit(now, 0.25, "mount", "route around obstacle")
        end
        Progress.approach(self,obs,now)
        -- W+Shift sheathes the drawn sword and continues straight into the
        -- sprint. Keep it down through cWpOff and leave small steps drawn.
        local can_sprint = not number(obs.stamina_ratio) or obs.stamina_ratio >= 0.22
        self.sprint_chase = chasing and can_sprint and
            (distance >= 9 or self.sprint_chase or obs.drawn == false)
        local sprint = self.sprint_chase == true
        local duration = distance > 12 and 0.45 or 0.26
        local movement = {duration = duration, sprint = sprint, steer_degrees = steer, move_yaw=bearing,
            stick=not sprint and distance<4 and .76 or 1}
        if sprint and item_on_foot and (hunter_move=="cDash" or hunter_move=="cRun")
            and Rey.heal_in_stride(obs,recovery_frames) then
            self:add_side_item(movement,obs,self:heal_item(obs,now,true),now)
        elseif item_on_foot and item_safe and distance >= (before_contact and 18 or 25) then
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
        if obs.target_profile=="rey_dau" and obs.hunter_motion_bank_id==20 and obs.hunter_action_frame then
            local id=obs.hunter_motion_id
            -- The is-weapon-on flag lags cWpMoveOff. In f06b5a at
            -- 1308.89 a neutral LMB at f18.87 buffered a stationary
            -- draw, then another tap at 20/1 f4.08 was lost. Keep the
            -- direction through the actual draw edge instead.
            local off_at=hunter_move=="cWpMoveOff" and id==3 and 51
                or hunter_move=="cWpDodgeOff" and id==4 and 40
            if off_at and (obs.drawn or obs.hunter_action_frame<off_at) then
                if distance>=3 and angle<=45 and obs.hunter_action_frame>=off_at-12 then
                    return self:emit(now,.055,"approach","keep direction through sheathe",{duration=.135})
                end
                return nil,"wait for the running draw edge"
            elseif hunter_move=="cWpOn" and id==1 and obs.hunter_action_frame<10 then
                return nil,"wait for the drawn slash window"
            end
        end
        -- 474.30s: LMB from 20/341 f18 still chained to a true charge.
        -- Keep the same commitment limit as on the strong cut itself.
        local transition=obs.target_profile=="rey_dau" and obs.enemy_intent and
            (obs.enemy_intent.change_trigger or obs.enemy_intent.change_requested or obs.enemy_intent.end_requested)
            and not (obs.weak_damage_action or category=="opening" or down_window)
        if ((recovery_frames and recovery_frames<155) or (not recovery_frames and transition))
            and self.strong_recovery and now-self.strong_recovery<.85 and obs.hunter_motion_id==341 then
            return nil,"preserve dodge through strong recovery"
        end
        local exposed = aim_kind == "open_wound" or aim_kind == "active_head" or aim_kind == "active_weak_point"
        if obs.drawn and not Discharge.commit(obs,now,slash_chain[hunter_move] and "strong" or "cut",0) then
            return nil,"reserve movement beside active field"
        end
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
            local keys=Finishers.request(self,obs,now,"pierce",aim_kind)
            return self:emit(now, 0.35, "focus_strike", "pierce exposed target", keys)
        end
        local preserve=Exchange.before_attack(self,obs,now,hunter_move)
        if preserve then return nil,preserve end
        preserve=StrikePlan.before(self,obs,now,hunter_move,move,strike)
        if preserve then return nil,preserve end
        if slash_chain[hunter_move] then
            -- The first trial produced a hit with cVerticalSlash, followed by
            -- cStrongVerticalSlash. Buffer the next input once the stroke has
            -- started; allow a single retry if the game was still locked out.
            -- This build's actual slashes connected near frame 30 on motion
            -- 213, and frame 57 on 237. Do not buffer the next attack during
            -- their windup, including when these actions start in another clip.
            local route = GSPlan.chain(obs,hunter_move)
            if not GSPlan.chain_ready(obs,hunter_move,route,recovery_frames,category=="opening" or down_window) then
                return nil,"keep next defensive window available"
            end
            if recovery_frames and move=="cDamageMax" and recovery_frames<36 then
                return nil,"end stagger with a short cut"
            end
            if recovery_frames and route=="spirit" and recovery_frames<155 then
                -- On c72561 the back-step tree ended at 327. Starting
                -- the finisher at 221 left the hunter stuck during a hook.
                return nil,"preserve dodge at end of Rey recovery"
            end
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
        if category == "opening" and now>=(self.next_charge_allowed or 0) then
            -- Trial 3319f3: with Focus 3 (rate 1.17647) the first LV3 sample
            -- was 2.034s after pressing. The ordinary max-charge feedback
            -- takes precedence; keep the fallback below the adjusted overheat.
            local hold = 2.75
            if number(obs.charge_time_rate) and obs.charge_time_rate > 0 then
                hold = math.min(hold, 0.20 + 2.3 / obs.charge_time_rate)
            end
            if toppled then hold = math.min(hold, 6.05 - (now - self.move_started)) end
            self.charge_until = now + hold
            self.charge_action = Exchange.charge_link(self,obs,hunter_move,down_left)
                or GSPlan.chain(obs,hunter_move)=="spirit" and "cSpiritCharge"
                or (hunter_move == "cVerticalSlash" or hunter_move == "cTackle") and "cStrongCharge" or "cCharge"
            if obs.exchange and hunter_move=="cAttackToWalk" and self.charge_action=="cSpiritCharge" then
                obs.exchange.held_transition=true
            end
            Lifecycle.charge_request(self,obs,now)
            local input = slash_input(obs, bearing, body_aligned)
            input.duration = hold + 0.10
            return self:emit(now, 0.10, "charge", input.draw_direction and "moving draw charge" or "great sword punish", input)
        end
        local heading=active and obs.drawn==false and (StrikePlan.aim(obs) or Landing.draw_angle(strike))
        if heading and choice then choice.draw_lead=heading end
        local input = slash_input(obs, heading or bearing, body_aligned)
        if input.draw_direction then input.draw_yaw=StrikePlan.stick_aim(strike,bearing) end
        return self:emit(now, 0.60, "attack", input.draw_direction and "moving draw slash" or "great sword quick slash", input)
    end
    return self:emit(now, category == "opening" and 0.24 or 0.34, "attack", category or move)
end

function Combat:invalidate()
    self.free_lane=nil
    self.hover=nil
    self.strong_end=nil
    self.edge_until,self.block_aim_until=nil,nil
    self.aim_again,self.aim_renew=nil,nil
    Lifecycle.reset(self)
    self.next_input,self.next_evade,self.next_chain=0,0,0
    self.guard_until,self.tackle_setup,self.offset_cast=nil,nil,nil
    self.down_roll,self.glide_wait,self.pierce_turn,self.guard_refill=nil,nil,nil,nil
    self.horn_step,self.horn_turn,self.clear_edge=nil,nil,nil
    self.wing_plan,self.wing_ready,self.return_step,self.aimed_guard=nil,nil,nil,nil
    self.return_pivot=nil
    self.offset_probe,self.sharpening,self.sharpen_select=nil,nil,nil
    self.burst_sent,self.burst_guard,self.beam_guard=nil,nil,nil
    self.spark_course,self.ground_guard,self.ground_input=nil,nil,nil
    self.hunter_move,self.last_move,self.enemy_motion,self.frame=nil,nil,nil,nil
    self.lane,self.ride_lane,self.escape_step,self.early_roll=nil,nil,nil,nil
    self.orbit,self.last_input,self.last_input_at=nil,nil,nil
    self.chain_state,self.body_key,self.body_sample,self.body_reacted=nil,nil,nil,nil
    self.reading,self.pivot,self.before_hunter,self.intercept=nil,nil,nil,nil
    self.topple,self.roll_entry,self.clear_ray,self.deferred_roll=nil,nil,nil,nil
    self.charge_bridge,self.block_carry=nil,nil
    self.rise_hold,self.rise_sent,self.stopped_slide=nil,nil,nil
    self.last_counter,self.counter_edge,self.slam_wait=nil,nil,nil
    self.drift_step=nil
    self.return_arc,self.post_tech=nil,nil
    self.route_pending,self.armor_hold,self.blade_observation,self.cover_retry=nil,nil,nil,nil
    self.storm=nil
    self.armed_phase,self.armed_action=nil,nil
    self.finisher,self.leap_from,self.pierce_follow,self.counter_until=nil,nil,nil,nil
    self.checked_rail_head,self.await_focus,self.finish_after=nil,nil,nil
    self.spark,self.spark_start,self.strong_recovery=nil,nil,nil
end

function Combat:step(obs,now)
    if type(obs)~="table" or not number(now) then return nil,"invalid sample" end
    obs.duel,obs.blade_track,obs.face_step,obs.offset_timing,obs.guard_renew=nil,nil,nil,nil,nil
    obs.horn_line,obs.queued_guard=nil,nil
    obs.wing_plan,obs.wing_trail,obs.wing_prep,obs.wing_carry=nil,nil,nil,nil
    if self.last_uid and self.last_uid~=obs.target_unique_index then self:invalidate() end
    if obs.mounted==false then self.orbit=nil end
    self.last_uid=obs.target_unique_index
    Lifecycle.observe(self,obs,now)
    Finishers.observe(self,obs,now)
    Edge.observe(self,obs,now)
    local intent,detail=decide(self,obs,now)
    local route,start=GSPlan.roll_input(obs,self.hunter_move,intent)
    if route=="wait" then
        self.next_input=now+.065
        intent,detail=nil,"wait for roll exit before attacking"
    elseif route=="roll_tackle" then
        if self.roll_entry and self.roll_entry==self.hunter_since then
            self.next_input=now+.07
            intent,detail=nil,"await confirmed shoulder transition"
        else
            self.next_input,self.charge_until,self.roll_entry=now+.17,nil,self.hunter_since
            obs.gs_route,obs.tackle_lead_frames=route,start
            intent,detail={action="tackle",tackle_source=route,duration=.11},"shoulder from confirmed roll"
            GSDefense.expect(self,obs,now,intent)
        end
    end
    if not intent and detail=="riding to target" then
        intent=Edge.request(self,obs,now,self.hunter_move)
        if intent then detail="sharpen during automatic ride" end
    end
    local hold=GSDefense.roll_exit(obs,self.hunter_move,self.last_move,intent)
        or GSPlan.keep_drawn(obs,self.hunter_move,intent)
    if hold then
        detail=hold
        self.next_input=math.min(self.next_input,now+.08)
    end
    if (intent and intent.action~="approach") or obs.damage_action or obs.mounted then
        Progress.interrupt(self)
    end
    local guided,order,note=Wing.guide(self,obs,now,intent,detail)
    if guided then intent,detail=order,note
    else intent,detail=Duel.guide(self,obs,now,intent,detail) end
    Lifecycle.record(self,obs,now,intent,detail)
    return intent,detail
end

return Combat
