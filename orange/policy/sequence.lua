-- Continue or cancel the current Great Sword animation before issuing another move.
local GSPlan=require("orange.gs_planner")
local Lifecycle=require("orange.action_lifecycle")
local Exchange=require("orange.exchange")
local Duel=require("orange.duel")
local Flow=require("orange.policy.flow")
local Rules=require("orange.policy.rules")
local number,draw_directions=Rules.number,Rules.draw_directions
local Hunter=require("orange.policy.hunter")
local slash_chain,charging,finishing_swing=Hunter.slash_chain,Hunter.charging,Hunter.finishing_swing
local gs_window,input_ready,offset_neutral=Hunter.gs_window,Hunter.input_ready,Hunter.offset_neutral
local guard_delay=Hunter.guard_delay
local Items=require("orange.policy.items")
local buff_ready_actions=Items.buff_ready_actions
local M={}

function M:cancel_swing(obs, now, hunter)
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

function M:prepare_move(obs, now, preparation, plan)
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

function M.step(self,obs,now,ctx)
    local move,category,hunter_move,plan=ctx.move,ctx.category,ctx.hunter_move,ctx.plan
    local prepare,active,strike=ctx.prepare,ctx.active,ctx.strike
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
    return Flow.next
end

return M
