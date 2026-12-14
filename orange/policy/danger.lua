-- Classify the warning once and read actual attack volumes before any response.
local Rey=require("orange.rey")
local Discharge=require("orange.discharge")
local HitPolicy=require("orange.hit_policy")
local Flow=require("orange.policy.flow")
local Rules=require("orange.policy.rules")
local number=Rules.number
local Rathalos=require("orange.policy.rathalos")
local fire_window=Rathalos.fire_window
local Moves=require("orange.policy.moves")
local threats,king_railgun=Moves.threats,Moves.king_railgun
local Hunter=require("orange.policy.hunter")
local charging=Hunter.charging
local M={}

function M.read(self,obs,now,ctx)
    local move,category=ctx.move,ctx.category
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
    ctx.category,ctx.body_eta,ctx.close_beam,ctx.fire_key=category,body_eta,close_beam,fire_key
    ctx.fireball,ctx.first,ctx.glide_contact,ctx.ground=fireball,first,glide_contact,ground
    ctx.hit,ctx.king,ctx.last,ctx.nearby_shape=hit,king,last,nearby_shape
    ctx.reach,ctx.shot,ctx.spark,ctx.timed_shot=reach,shot,spark,timed_shot
    ctx.timeline=timeline
    return Flow.next
end

return M
