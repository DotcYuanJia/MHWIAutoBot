local ReyTarget=require("orange.rey_target")
-- Use the present motion window and remaining startup time to choose a block or roll.
local Rey=require("orange.rey")
local Discharge=require("orange.discharge")
local Exchange=require("orange.exchange")
local Landing=require("orange.landing")
local Response=require("orange.gs_response")
local Stow=require("orange.stow")
local Clearance=require("orange.clearance")
local HitPolicy=require("orange.hit_policy")
local Forecast=require("orange.hit_forecast")
local Flow=require("orange.policy.flow")
local Rules=require("orange.policy.rules")
local number,draw_directions=Rules.number,Rules.draw_directions
local Moves=require("orange.policy.moves")
local observed_evades,defense_span=Moves.observed_evades,Moves.defense_span
local Hunter=require("orange.policy.hunter")
local charging,gs_window,input_ready=Hunter.charging,Hunter.gs_window,Hunter.input_ready
local guard_delay=Hunter.guard_delay
local Contact=require("orange.policy.contact")
local hook_lead,body_guard_set=Contact.hook_lead,Contact.body_guard_set
local M={}

function M.timing(self,obs,now,ctx)
    local move,category,fireball,first=ctx.move,ctx.category,ctx.fireball,ctx.first
    local glide_contact,king,last,nearby_shape=ctx.glide_contact,ctx.king,ctx.last,ctx.nearby_shape
    local shot,timed_shot,timeline,direction=ctx.shot,ctx.timed_shot,ctx.timeline,ctx.direction
    local space,hunter=ctx.space,ctx.hunter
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
        and obs.target_legendary==2 and ReyTarget.assigned(obs) and obs.target_found and not nearby_shape then
        -- 0c9c62 at 2043.18/2183.91 s: immediate rolls were sent
        -- 14-15 frames before creation and expired before contact.
        -- Keep the old buffering margin on locked transitions only.
        local w=gs_window(obs,hunter,"dodge")
        local startup=w and number(obs.hunter_action_frame) and
            math.max(0,w[2]-obs.hunter_action_frame) or (obs.move_action_enabled and 0 or 10)
        local stow=Stow.lock(obs,hunter)
        if stow then startup=60*stow end
        local target=math.max(shot.window[1],shot.release-4-math.ceil(startup))
        local distant,geometry=Exchange.distant(obs,move)
        if distant and startup==0 then target=math.max(target,distant) end
        -- Keep a free runner on the selected exit line a few frames
        -- longer when it's the delayed ground burst, not the beam core,
        -- that encloses them. Direct overlaps and committed cancels keep
        -- the earlier window and re-evaluate on the next sample.
        local risk=obs.beam_risk
        if move=="cToRailgunAttack" and startup==0 and obs.drawn==false and obs.mounted==false
            and (hunter=="cDash" or hunter=="cRun" or hunter=="cDashTurn")
            and obs.move_action_enabled and not (obs.ground_escape or obs.storm or ctx.body_eta)
            and self.config.input_backend=="gamepad" and obs.beam_uid==obs.target_unique_index
            and risk and risk.family=="large" and risk.count==2 and risk.source=="terrain"
            and risk.stage=="warning" and (risk.age or 1)<=((risk.impact_gap or 0)<-4 and .64 or .5)
            and risk.sector and risk.scores
            and ((risk.direct_gap or -99)>.80 or (risk.direct_gap or -99)>0
                and (risk.impact_gap or 0)<-4 and risk.lead and risk.lead<.105)
            and (risk.impact_gap or 99)<.35
            and risk.impact_gap<risk.direct_gap-.3 and (risk.scores[risk.sector+1] or 99)<1 then
            target,geometry=math.max(target,shot.release),"delayed_ground_impact"
        end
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
    ctx.direction,ctx.frame,ctx.id,ctx.timely=direction,frame,id,timely
    ctx.window,ctx.wing=window,wing
    return Flow.next
end

function M.step(self,obs,now,ctx)
    local move,category,body_eta,close_beam=ctx.move,ctx.category,ctx.body_eta,ctx.close_beam
    local fire_key,ground,hit,king=ctx.fire_key,ctx.ground,ctx.hit,ctx.king
    local nearby_shape,spark,timed_shot,direction=ctx.nearby_shape,ctx.spark,ctx.timed_shot,ctx.direction
    local dive,hunter,frame,id=ctx.dive,ctx.hunter,ctx.frame,ctx.id
    local timely,window,wing=ctx.timely,ctx.window,ctx.wing
    local free=Clearance.body(self,obs,now,ctx)
    if free then return Clearance.advance(self,obs,now,free) end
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
        if not guard and not cancel_charge and not close_beam and not timed_shot and not ground and not dive
            and self.config.input_backend=="gamepad" then
            local mode,sector=Discharge.glide_roll(obs,now,hunter,move,direction,hit)
            if mode=="guard" then
                self.body_reacted,self.guard_until,self.next_evade=true,now+.19,now+.12
                return self:emit(now,.08,"guard","keep the confirmed block off the return discharge",
                    {continue_guard=true,duration=.21})
            end
            if mode=="roll" then direction=draw_directions[sector+1] end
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
        if not guard and not dive and not ground and not spark and not timed_shot and not close_beam
            and not cancel_charge and obs.ground_events and self.config.input_backend=="gamepad" then
            local free=Discharge.delayed_roll(obs,now,hunter,direction)
            if free then direction=draw_directions[free+1] end
        end
        if not guard and not dive and not close_beam and not timed_shot and not cancel_charge
            and obs.ground_escape and self.config.input_backend=="gamepad" then
            local crossing=Discharge.glide_crossing(obs,now,move,hit)
            if crossing then direction=draw_directions[crossing+1] end
        end
        if not guard and not dive and not close_beam and not timed_shot and not cancel_charge
            and not ground and not spark and hit and hit.route_limited and self.config.input_backend=="gamepad" then
            direction=Exchange.cross_pass(obs,now,move,hit) or direction
        end
        local roll_yaw
        if not guard and not dive and not ground and not spark and not cancel_charge and not timed_shot
            and not close_beam and hit and hit.danger_set==2 and hit.state=="uncertain"
            and self.config.input_backend=="gamepad" and (hunter=="cMove" or hunter=="cAimWalk"
                or hunter=="cIdle" or hunter=="cGuardEnd" and (obs.hunter_action_frame or 0)>=16
                or hunter=="cAttackToWalk" or hunter=="cAttackToWalkLater") then
            for n,label in ipairs(draw_directions) do
                if direction==label then
                    local k=Forecast.sweep_exit(hit,n-1)
                    if k then direction=draw_directions[k+1] end
                    break
                end
            end
        end
        if not guard and not cancel_charge and not dive and not ground and not spark and not timed_shot
            and not close_beam and self.config.input_backend=="gamepad" and obs.roll_line then
            local mode,yaw=Landing.pass_roll(self,obs,now,hunter,hit)
            if mode=="step" then
                return self:emit(now,.038,"strafe","step across the pass before the blade arrives",
                    {move_yaw=yaw,duration=.12,sprint=obs.drawn==false})
            elseif mode=="cross" then
                roll_yaw,direction=yaw,draw_directions[math.floor((yaw+22.5)/45)%8+1]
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
            {direction = direction,move_yaw=roll_yaw,dive=dive or nil})
    end
    ctx.direction=direction
    return Flow.next
end

return M
