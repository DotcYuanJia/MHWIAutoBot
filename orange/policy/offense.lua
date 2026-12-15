local ReyTarget=require("orange.rey_target")
-- Legal follow-ups, wound attacks and primary Great Sword strikes.
local GSPlan=require("orange.gs_planner")
local Lifecycle=require("orange.action_lifecycle")
local Landing=require("orange.landing")
local Discharge=require("orange.discharge")
local Exchange=require("orange.exchange")
local StrikePlan=require("orange.strike_plan")
local Finishers=require("orange.finishers")
local Duel=require("orange.duel")
local Wing=require("orange.wing_intercept")
local Flow=require("orange.policy.flow")
local Rules=require("orange.policy.rules")
local number=Rules.number
local Hunter=require("orange.policy.hunter")
local slash_chain,aim_ready,slash_input=Hunter.slash_chain,Hunter.aim_ready,Hunter.slash_input
local gs_window,input_ready=Hunter.gs_window,Hunter.input_ready
local M={}

function M.follow(self,obs,now,ctx)
    local move,hunter_move,recovery_frames,strike=ctx.move,ctx.hunter_move,ctx.recovery_frames,ctx.strike
    local special,why_special=Duel.critical(self,obs,now,hunter_move,move)
    if why_special then return special,why_special end
    special,why_special=Finishers.step(self,obs,now,hunter_move,move,strike,recovery_frames)
    if why_special and not special then
        local turn,note=Duel.pierce_line(self,obs,now,hunter_move,move)
        if note then return turn,note end
    end
    if why_special then return special,why_special end
    special,why_special=Duel.depart(self,obs,now,hunter_move,move)
    if why_special then return special,why_special end
    special,why_special=Wing.ready(self,obs,now,move,hunter_move)
    if why_special then return special,why_special end
    special,why_special=Duel.down_draw(self,obs,now,hunter_move)
    if why_special then return special,why_special end
    special,why_special=Duel.down_step(self,obs,now,hunter_move)
    if why_special then return special,why_special end
    special,why_special=Duel.down_shoulder(self,obs,now,hunter_move)
    if why_special then return special,why_special end
    special,why_special=Duel.horn(self,obs,now,hunter_move,move)
    if why_special then return special,why_special end
    special,why_special=Duel.short_end(self,obs,now,hunter_move,move)
    if why_special then return special,why_special end
    local push,why_push=Exchange.shoulder(self,obs,now,hunter_move,strike)
    if why_push then return push,why_push end
    return Flow.next
end

function M.strike(self,obs,now,ctx)
    local move,category,hunter_move,active=ctx.move,ctx.category,ctx.hunter_move,ctx.active
    local choice,down_left,down_window,recovery_frames=ctx.choice,ctx.down_left,ctx.down_window,ctx.recovery_frames
    local strike,toppled,distance,aim_kind=ctx.strike,ctx.toppled,ctx.distance,ctx.aim_kind
    local angle,bearing,body_aligned,tolerance=ctx.angle,ctx.bearing,ctx.body_aligned,ctx.tolerance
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
        local pilot = obs.target_profile=="rey_dau" and ReyTarget.assigned(obs)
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
        if not pilot and not focused and exposed
            and angle <= tolerance and obs.drawn == true and obs.focus_active == false and obs.aim_active == false
            and (aim_ready[hunter_move] or hunter_move == nil) and (self.focus_attempts or 0) < 2
            and now >= (self.next_focus or 0) then
            self.focus_attempts = (self.focus_attempts or 0) + 1
            self.next_focus = now + 2
            return self:emit(now, 0.20, "focus", "enter melee focus once")
        end
        if focused then self.focus_attempts = 0 end
        if not pilot and focused and angle <= tolerance and obs.drawn == true and exposed
            and (aim_ready[hunter_move] or hunter_move == "cAimIdle" or gs_window(obs, hunter_move, "focus_strike"))
            and input_ready(obs, hunter_move, "focus_strike") and now >= (self.next_focus_strike or 0) then
            self.next_focus_strike = now + 2.5
            local keys=Finishers.request(self,obs,now,aim_kind)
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
            if recovery_frames and route=="spirit" and recovery_frames<155
                and not (obs.gs_chain and obs.gs_chain.gamble) then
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
            -- A new wound can appear one sample after the strong pre-bit.
            -- Re-read before committing Y, without moving the real release.
            if pilot and self.config.input_backend=="gamepad" and route=="strong"
                and hunter_move=="cVerticalSlash" and obs.hunter_motion_bank_id==20
                and obs.hunter_motion_id==213 and (obs.hunter_action_frame or 99)<41
                and self.chain_attempts==0 and self.cut_check~=self.hunter_since
                and obs.focus_active and obs.aim_type==3 and (obs.last_hit_age or 99)>.35
                and not exposed and (obs.aim_distance or 99)<=5.5 then
                local bit=GSPlan.measured(obs,"focus_strike")
                if bit and bit.index==54 and bit.pre and not bit.open then
                    self.cut_check=self.hunter_since
                    return nil,"read fresh wound before buffering strong charge"
                end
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
                or slash_chain[hunter_move] and "cStrongCharge" or "cCharge"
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
        local route=slash_chain[hunter_move] and GSPlan.chain(obs,hunter_move) or obs.exchange and obs.exchange.link
        local reason=input.draw_direction and "moving draw slash" or route=="spirit" and "tap into true charge"
            or route=="strong" and "tap into strong charge" or "great sword quick slash"
        return self:emit(now, 0.60, "attack", reason, input)
    end
    return self:emit(now, category == "opening" and 0.24 or 0.34, "attack", category or move)
end

return M
