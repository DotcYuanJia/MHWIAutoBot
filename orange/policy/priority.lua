-- Respond to a measured contact, take the counter, or stay behind a confirmed clear attack.
local Attention=require("orange.rey_target")
local GSDefense=require("orange.gs_defense")
local GSPlan=require("orange.gs_planner")
local Offset=require("orange.offset")
local StrikePlan=require("orange.strike_plan")
local StormGuard=require("orange.storm_guard")
local Duel=require("orange.duel")
local Sky=require("orange.sky_rail")
local Approach=require("orange.approach")
local Rear=require("orange.rear_attack")
local Flow=require("orange.policy.flow")
local Hunter=require("orange.policy.hunter")
local Instinct=require("orange.instinct")
local Horn=require("orange.horn_opening")
local Finish=require("orange.finishers")
local charging,guard_delay=Hunter.charging,Hunter.guard_delay
local M={}

function M.step(self,obs,now,ctx)
    local move,body_eta,close_beam,fireball=ctx.move,ctx.body_eta,ctx.close_beam,ctx.fireball
    local ground,hit,king,nearby_shape=ctx.ground,ctx.hit,ctx.king,ctx.nearby_shape
    local shot,spark,timed_shot,timeline=ctx.shot,ctx.spark,ctx.timed_shot,ctx.timeline
    Approach.observe(self,obs,now,move)
    -- A delayed 213->pierce can span a change in enemy animation.
    -- Keep its button through that brief transition. Measured contact
    -- or an urgent defence still owns the next input.
    if obs.quest_asset_id=="650002" and self.finisher and not (nearby_shape or body_eta
        or ground or spark or close_beam or fireball or timed_shot or obs.storm or obs.beam_risk
        or hit and (hit.entry or hit.eta or hit.overlap))
        and Finish.buffered(self,obs,now,self.hunter_move) then
        local frames=GSDefense.contact(obs,move)
        if not frames or frames>28 then return nil,"reserve buffered focus strike" end
    end
    if obs.horn_window and obs.horn_window.claim then
        self.closing_path=nil
        local key,note=Horn.step(self,obs,now,ctx)
        if note then return key,note end
    end
    if not (nearby_shape or body_eta or ground or spark or close_beam or fireball) then
        local foot,note=Approach.follow(self,obs,now,self.hunter_move,move)
        if note then
            if foot and foot.action=="tackle" then GSDefense.expect(self,obs,now,foot) end
            return foot,note
        end
    else self.closing_path=nil end
    if obs.air_rail and not (nearby_shape or body_eta or ground or spark or close_beam or fireball) then
        local input,note=Sky.drive(self,obs,now,self.hunter_move)
        if note then return input,note end
    end
    if self.rear_cut and not (nearby_shape or body_eta or ground or spark or close_beam or fireball) then
        local input,note=Rear.track(self,obs,now,self.hunter_move,move)
        if note then return input,note end
    end
    -- dc59b0 L12647: 50/166 was 85 frames past its only shot.
    -- Still classing it as active suppressed the visible delayed field
    -- and allowed a running draw straight into a measured blast.
    if timed_shot and not fireball and not close_beam and not (timeline and timeline.phase)
        and shot.release and obs.action_frame>shot.release+31 and obs.target_legendary==2
        and Attention.assigned(obs) and obs.target_profile=="rey_dau" and (ground or obs.storm)
        and not (obs.beam_risk and (obs.beam_risk.gap or 0)<3) then
        timed_shot=false
        if obs.exchange then obs.exchange.expired_beam=true end
    end
    if hit and hit.entry and not close_beam and not timed_shot and not fireball and not ground
        and (hit.source=="active" or hit.tracks==hit.total) and not (obs.storm and obs.storm.lead<hit.entry) then
        local action,note=self:protect_combo(obs,now,hit.entry*60,hit.danger_set,"body",move)
        if note then return action,note end
    elseif not hit and not nearby_shape and not timed_shot and not close_beam and not fireball
        and not ground and not spark and not obs.storm and obs.gs_flags then
        local aligned=king=="thrust" and GSPlan.thrust_line(obs)
        local left,_,set=GSDefense.contact(obs,move)
        if left and left>=4 and left<=34
            and (aligned or obs.distance<=6.5 or obs.distance<=10 and Attention.player(obs)==true) then
            local action,note=self:protect_combo(obs,now,left,set,"body",move)
            if note then return action,note end
        end
    end
    local probe,reason=Instinct.step(self,obs,now,ctx)
    if reason then return probe,reason end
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
    if not (close_beam or fireball) and (not blocking or king=="thrust") then
        local input,note=Rear.press(self,obs,now,self.hunter_move,move,nearby_shape,body_eta,ground,spark)
        if note then return input,note end
    end
    if not (blocking or ground or spark or nearby_shape or close_beam or timed_shot or fireball) then
        local counter,why,press=Duel.reclaim(self,obs,now,move,self.hunter_move)
        if why then return counter,why end
        if press then return end
    end
    ctx.timed_shot=timed_shot
    return Flow.next
end

return M
