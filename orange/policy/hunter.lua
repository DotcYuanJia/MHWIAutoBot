local ReyTarget=require("orange.rey_target")
-- Great Sword state, cancel windows and measured startup delays.
local great_sword_windows=require("orange.gs_windows")
local GSDefense=require("orange.gs_defense")
local GSPlan=require("orange.gs_planner")
local Rider=require("orange.rider")
local Rules=require("orange.policy.rules")
local number,draw_directions=Rules.number,Rules.draw_directions
local M={}

local slash_chain = GSPlan.slash_chain
local aim_ready = {cIdle = true, cRunStop = true, cMove = true, cAttackToWalk = true, cAttackToWalkLater = true}
local migrating=Rider.travel
local charging = {cCharge = true, cStrongCharge = true, cSpiritCharge = true}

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
        or move == "cSpiritSideSlash" or (move and move:match("^cPenetrateSlash")~=nil)
end

local function gs_window(obs, action, route)
    if obs.weapon_type ~= 0 or (obs.hunter_motion_bank_id ~= nil and obs.hunter_motion_bank_id ~= 20) then return nil end
    local by_motion = great_sword_windows[action]
    local tracks = by_motion and by_motion[obs.hunter_motion_id]
    return (tracks and tracks[route]) or GSDefense.window(action,obs.hunter_motion_id,route)
end

local function input_ready(obs, action, route)
    if route=="dodge" and obs.target_profile=="rey_dau"
        and (action=="cStepUpWallDash" or action=="cStepUpCancel") then
        local bit=GSPlan.measured(obs,route)
        if bit and (bit.open or bit.pre) then return true end
        if obs.move_action_enabled==false or obs.cancel_pre_dodge==false then return false end
    end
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
        -- The unarmed 55 clip has no weapon tracks. A can only start
        -- another roll after its exit. A missing PRE flag is not a pass.
        if action=="cDodge" and obs.drawn==false and obs.hunter_motion_id==55
            and (obs.hunter_motion_bank_id==0 or obs.hunter_motion_bank_id==1)
            and obs.move_action_enabled==false and (obs.hunter_action_frame or 99)<20 then return false end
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
    if obs.prone and name:match("^cLandSmash") then return true end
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

local offset_neutral = {cIdle=true, cAimIdle=true, cMove=true, cMoveStop=true, cWalk=true, cRunStop=true}

local function offset_delay(obs, hunter)
    if offset_neutral[hunter] and obs.move_action_enabled == true then return 0 end
    local w = gs_window(obs, hunter, "offset")
    local frame = obs.hunter_action_frame
    if w and number(frame) and frame >= w[1] and frame <= w[3] then
        return math.max(0, w[2] - frame) / 60
    end
end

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
    if obs.gs_flags and obs.gs_tracks and obs.gs_tracks.slot==0 and ReyTarget.assigned(obs)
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
    if obs.gs_flags and obs.gs_tracks and obs.gs_tracks.slot==0 and ReyTarget.assigned(obs)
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

M.slash_chain=slash_chain
M.aim_ready=aim_ready
M.migrating=migrating
M.charging=charging
M.slash_input=slash_input
M.finishing_swing=finishing_swing
M.gs_window=gs_window
M.input_ready=input_ready
M.recovering=recovering
M.offset_neutral=offset_neutral
M.offset_delay=offset_delay
M.shoulder_delay=shoulder_delay
M.guard_delay=guard_delay
return M
