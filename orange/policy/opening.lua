-- Estimate the opening and select a reachable body part before choosing a commitment.
local Wake=require("orange.wakeup")
local Rey=require("orange.rey")
local Candidates=require("orange.combat_candidates")
local Exchange=require("orange.exchange")
local StrikePlan=require("orange.strike_plan")
local Horn=require("orange.horn_opening")
local Flow=require("orange.policy.flow")
local Rules=require("orange.policy.rules")
local number=Rules.number
local Moves=require("orange.policy.moves")
local recovery_opening=Moves.recovery_opening
local M={}

function M.read(self,obs,now,ctx)
    local move,category,hunter_move,plan=ctx.move,ctx.category,ctx.hunter_move,ctx.plan
    local timeline=ctx.timeline
    local frame = obs.action_frame
    local down_left=Exchange.topple(self,obs,now,move)
    local recovery_frames=down_left or Rey.recovery(obs,move)
    obs.rey_recovery_frames=recovery_frames
    Exchange.observe(self,obs,now,move,hunter_move,recovery_frames)
    -- Use one remaining budget in part selection, movement, primary
    -- follow-ups and the interaction arbiter. No 'windup' or 'slam'
    -- time is ever converted into a knockdown.
    local x=obs.exchange
    if x and (x.stage=="stagger" or x.stage=="topple") and number(x.frames) then
        recovery_frames=x.frames
        obs.rey_recovery_frames=recovery_frames
    end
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
    if active then strike=Horn.select(self,obs,now,move,hunter_move,strike,choice) end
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
    ctx.category,ctx.active,ctx.choice,ctx.down_left=category,active,choice,down_left
    ctx.down_window,ctx.recovery_frames,ctx.strike,ctx.toppled=down_window,recovery_frames,strike,toppled
    return Flow.next
end

return M
