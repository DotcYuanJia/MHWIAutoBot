-- Capture one view of both actors. Enemy and hunter clocks are independent.
local Attention=require("orange.rey_target")
local Plan=require("orange.anticipation")
local GSDefense=require("orange.gs_defense")
local GSPlan=require("orange.gs_planner")
local Timeline=require("orange.threat_timeline")
local Pressure=require("orange.pressure")
local Read=require("orange.rey_read")
local StormGuard=require("orange.storm_guard")
local Sky=require("orange.sky_rail")
local Front=require("orange.front_read")
local Rear=require("orange.rear_attack")
local Windows=require("orange.instinct_windows")
local Flow=require("orange.policy.flow")
local Rules=require("orange.policy.rules")
local number=Rules.number
local Rathalos=require("orange.policy.rathalos")
local fire_window=Rathalos.fire_window
local Moves=require("orange.policy.moves")
local enemy_move=Moves.enemy_move
local M={}

function M.read(self,obs,now,ctx)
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
    Sky.observe(self,obs,now,move)
    Front.observe(self,obs,now,move)
    Rear.observe(self,obs,now,move)
    Windows.observe(self,obs,now,move)
    ctx.move,ctx.category,ctx.hunter_move,ctx.plan=move,category,hunter_move,plan
    ctx.prepare,ctx.timeline=prepare,timeline
    return Flow.next
end

return M
