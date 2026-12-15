-- Aim the escape, check active beam volumes and arbitrate the available guard.
local Rey=require("orange.rey")
local Landing=require("orange.landing")
local Exchange=require("orange.exchange")
local Response=require("orange.gs_response")
local HitPolicy=require("orange.hit_policy")
local Beam=require("orange.beam_geometry")
local Clearance=require("orange.clearance")
local Duel=require("orange.duel")
local Sky=require("orange.sky_rail")
local BurstReturn=require("orange.burst_return")
local Flow=require("orange.policy.flow")
local Rules=require("orange.policy.rules")
local number,draw_directions=Rules.number,Rules.draw_directions
local Hunter=require("orange.policy.hunter")
local input_ready,guard_delay=Hunter.input_ready,Hunter.guard_delay
local Contact=require("orange.policy.contact")
local sweep_leaf,hook_lead,body_guard_set=Contact.sweep_leaf,Contact.hook_lead,Contact.body_guard_set
local M={}

function M.projectile(self,obs,now,ctx)
    local move,category,body_eta,close_beam=ctx.move,ctx.category,ctx.body_eta,ctx.close_beam
    local fireball,glide_contact,ground,king=ctx.fireball,ctx.glide_contact,ctx.ground,ctx.king
    local nearby_shape,shot,spark,timed_shot=ctx.nearby_shape,ctx.shot,ctx.spark,ctx.timed_shot
    local timeline=ctx.timeline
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
        local sector=Beam.route(obs,now,move,shot.release or timeline and timeline.release,
            shot.window and shot.window[2])
        if sector then direction=draw_directions[sector+1] end
        local free=Clearance.ray(self,obs,now,ctx)
        if free then return Clearance.advance(self,obs,now,free) end
        if not ground and not spark and not body_eta and Duel.free_lane(self,obs,now,move) then return end
        local advance,why=Exchange.rail(self,obs,now,move,nearby_shape or body_eta and body_eta<=.42,ground,spark)
        if why then return advance,why end
        if not (ground or spark or body_eta) then
            local avoid,reason=Beam.deep_escape(self,obs,now,self.hunter_move,move)
            if reason then return avoid,reason end
        end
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
    ctx.direction=direction
    return Flow.next
end

function M.contact(self,obs,now,ctx)
    local move,category,body_eta,close_beam=ctx.move,ctx.category,ctx.body_eta,ctx.close_beam
    local fireball,ground,hit,nearby_shape=ctx.fireball,ctx.ground,ctx.hit,ctx.nearby_shape
    local spark,timed_shot,direction=ctx.spark,ctx.timed_shot,ctx.direction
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
        if not (body_eta or ground or spark) then
            local key,note=BurstReturn.step(self,obs,now,self.hunter_move,move)
            if note then return key,note end
        end
        local delay=guard_delay(obs,self.hunter_move)
        local mode,hold=Rey.burst_response(obs,move,self.hunter_move,delay)
        if not mode then mode,hold=Duel.burst(self,obs,now,self.hunter_move,move,delay) end
        if mode=="hold" and now>=(self.burst_guard or 0) and input_ready(obs,self.hunter_move,"guard") then
            if not (body_eta or ground or spark) and Sky.wait_guard(self,obs,self.hunter_move,move,delay) then
                obs.rail_escape.response="await_guard"
                return nil,"reserve fresh guard for the takeoff burst"
            end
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
    ctx.direction,ctx.dive=direction,dive
    return Flow.next
end

return M
