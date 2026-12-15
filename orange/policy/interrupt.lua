-- Existing commitments, pressure, roar and physical defense take priority over new actions.
local Wake=require("orange.wakeup")
local GSDefense=require("orange.gs_defense")
local GSPlan=require("orange.gs_planner")
local Timeline=require("orange.threat_timeline")
local Offset=require("orange.offset")
local Response=require("orange.gs_response")
local Duel=require("orange.duel")
local Wing=require("orange.wing_intercept")
local Flow=require("orange.policy.flow")
local Hunter=require("orange.policy.hunter")
local Initiative=require("orange.policy.initiative")
local recovering=Hunter.recovering
local M={}

function M.recovery(self,obs,now,ctx)
    local move,hunter_move=ctx.move,ctx.hunter_move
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
    local rising,rise_note=Response.rise(self,obs,now,hunter_move,move,ctx.category)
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
    return Flow.next
end

function M.threat(self,obs,now,ctx)
    local move,category,hunter_move,plan=ctx.move,ctx.category,ctx.hunter_move,ctx.plan
    local reaction, cue = self:answer_roar(obs,now,move)
    if cue then GSDefense.expect(self,obs,now,reaction); return reaction, cue end
    local slope,slope_note=Response.slope(self,obs,now,hunter_move,category)
    if slope_note then return slope,slope_note end
    -- Threat transitions can interrupt movement and item recovery delays.
    local defense, reason, response = self:defend(obs, now, move, category, ctx)
    if reason then
        ctx.response=response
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
        ctx.prepare=nil
        if plan then plan.prepare=nil end
    end
    return Flow.next
end

function M.openers(self,obs,now,ctx)
    local hunter_move=ctx.hunter_move
    if Offset.reaction(hunter_move) then
        local exit,why=Initiative.after_counter(self,obs,now,ctx)
        if why then return exit,why end
        return nil,"wait for offset follow-up evidence"
    end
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
    return Flow.next
end

return M
