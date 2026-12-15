-- Fallback movement through a threat when no immediate defensive press is needed.
local Pressure=require("orange.pressure")
local Exchange=require("orange.exchange")
local Duel=require("orange.duel")
local GSPlan=require("orange.gs_planner")
local Sky=require("orange.sky_rail")
local Rules=require("orange.policy.rules")
local number,draw_directions=Rules.number,Rules.draw_directions
local Rathalos=require("orange.policy.rathalos")
local fire_release=Rathalos.fire_release
local Hunter=require("orange.policy.hunter")
local slash_chain=Hunter.slash_chain
local M={}

function M.step(self,obs,now,ctx)
    local move,category,body_eta,close_beam=ctx.move,ctx.category,ctx.body_eta,ctx.close_beam
    local fireball,glide_contact,ground,king=ctx.fireball,ctx.glide_contact,ctx.ground,ctx.king
    local nearby_shape,shot,spark,timed_shot=ctx.nearby_shape,ctx.shot,ctx.spark,ctx.timed_shot
    local timeline,direction,space,hunter=ctx.timeline,ctx.direction,ctx.space,ctx.hunter
    local frame,id,timely=ctx.frame,ctx.id,ctx.timely
    if now >= self.next_input then
        if not nearby_shape and not ground and not spark and not close_beam then
            if not timely then
                local face,note=Exchange.face(self,obs,now,move)
                if note then return face,note end
            end
            local step,note=Exchange.reserve(self,obs,now)
            if note then return step,note end
            if not timely and (not body_eta or body_eta>.48) then
                step,note=Duel.advance(self,obs,now,move,nearby_shape,body_eta,ground,spark,timely)
                if note then return step,note end
                step,note=Exchange.close_early(self,obs,now,move)
                if note then return step,note end
            end
        end
        local advance = not king and not fireball and not timed_shot and not glide_contact and category ~= "area" and obs.distance > 10 and number(obs.bearing_deg)
            and math.abs(obs.bearing_deg) <= 48
        local stamina_ok = not number(obs.stamina_ratio) or obs.stamina_ratio >= 0.22
        local escape_sprint = not nearby_shape and not timely and
            (king=="rail_aim" or move == "cRailgunShortRange" or timed_shot and obs.action_frame < shot.window[1] - 48)
        if escape_sprint and obs.exchange and obs.drawn and obs.distance<=29 and move=="cToRailgunAttack"
            and obs.motion_bank_id==50 and id>=163 and id<=166 and frame<=111 then
            -- At f29 and f4, Shift took the guard out of both deep
            -- overlaps at 402s and 878s. Stay mobile with R available.
            escape_sprint=false
            obs.exchange.reserve="ground_beam_guard"
        end
        -- A shift input between the two shots of 2/358 locked the hunter in
        -- cWpMoveOff through the second roll. Allow a sidestep with sword out.
        if fireball and fire_release[id] and fire_release[id][2] then escape_sprint = false end
        if timed_shot and not fireball and obs.drawn and ((hunter or ""):match("^cDodge")
            or timeline and timeline.phase and not timeline.preparation) then
            -- 4ab79d f10: Shift turned the last roll into cWpDodgeOff,
            -- consuming the remaining back-step shot windup.
            escape_sprint=false
        end
        if close_beam and obs.target_profile=="rey_dau" and obs.drawn and
            ((obs.motion_bank_id==2 and (id==363 or id==364) and (frame or 0)>=12)
            or self.early_clear==self.move_started or slash_chain[self.hunter_move]
            or self.hunter_move=="cAttackToWalk" or self.hunter_move=="cAttackToWalkLater"
            or (self.hunter_move or ""):match("^cDodge")) then
            escape_sprint=false
        end
        if timed_shot and obs.air_rail and not (body_eta or nearby_shape or ground or spark or close_beam) then
            local sector=Sky.flank(self,obs,now)
            if sector then direction=draw_directions[sector+1] end
        end
        local movement = {direction=direction, forward=advance, sprint=(obs.drawn == false or escape_sprint) and stamina_ok, duration=0.38}
        -- Keep the next guard facing the actual command after a jab.
        -- A long back-step here turned the hunter 150 degrees away by
        -- the next touch. Only replace otherwise idle defensive footwork.
        if ctx.offense and king=="thrust_windup" and not timely and not nearby_shape and not body_eta
            and not (ground or spark or close_beam or obs.storm or obs.slinger_aim_active or self.charge_until)
            and (hunter=="cAttackToWalk" or hunter=="cAttackToWalkLater" or hunter=="cGuardReaction_Tech"
                or hunter=="cAimWalk" or hunter=="cAimIdle" or hunter=="cMove")
            and obs.bearing_deg and math.abs(obs.bearing_deg)<86 and GSPlan.thrust_line(obs) then
            movement.sprint,movement.forward,movement.face_step=false,false,true
            movement.duration=.13
            movement.move_yaw=obs.bearing_deg+(self.side=="left" and -52 or 52)
            movement.steer_degrees=math.max(-28,math.min(28,obs.bearing_deg*.78))
            return self:emit(now,.08,"strafe","keep facing the next electric thrust",movement)
        end
        if ctx.face_after_step and not timely and not nearby_shape and not ground and not spark then
            movement.steer_degrees=ctx.face_after_step
        end
        local chain=obs.rey_chain
        if space=="step" and not close_beam then
            if not glide_contact then
                local side=self.escape_side or self.side
                if obs.rey_lane_yaw then
                    side=(obs.rey_lane_yaw-obs.bearing_deg+180)%360-180<0 and "left" or "right"
                end
                movement.direction=draw_directions[Pressure.move(obs,side)]
            end
            movement.forward,movement.sprint,movement.duration=false,obs.drawn==false and stamina_ok,.21
            return self:emit(now,.105,"strafe","close along clear flank",movement)
        end
        if chain and not nearby_shape and not timed_shot and not timely and not close_beam
            and not glide_contact and obs.distance>=8 and number(obs.bearing_deg)
            and (chain.kind=="sweep" or chain.kind=="shot" or chain.kind=="hook"
                 or chain.kind=="burst" or chain.kind=="thrust") then
            movement.direction=draw_directions[Pressure.move(obs,self.escape_side or self.side)]
            movement.forward,movement.sprint,movement.duration=false,obs.drawn==false and stamina_ok,.21
            chain.response="flank"
            return self:emit(now,.11,"strafe","close outside predicted follow-up",movement)
        end
        -- While already running clear of a tell, a max potion can ride on
        -- that same movement. Rolls, counters and guards above stay exclusive.
        local clear = not nearby_shape and not advance and obs.distance >= 12
            and (category == "aim" or category == "area" or timed_shot)
            and (not number(obs.body_attack_distance) or obs.body_attack_distance >= 8)
        -- In d01940 a dust request at 50/170 f77 kept the hunter in
        -- cWalk through a sent roll and a 69 HP impact. Keep running,
        -- but reserve the last part of a beam tell for the roll itself.
        if close_beam or (timed_shot and not fireball and shot.window[1]-frame<72) then
            clear=false
        end
        if clear and movement.sprint and obs.mounted == false and number(obs.health_ratio) and obs.health_ratio <= 0.55
            and (self.hunter_move == "cDash" or self.hunter_move == "cRun") then
            self:add_side_item(movement, obs, self:heal_item(obs, now, true), now)
        end
        return self:emit(now, 0.18, "strafe", move, movement)
    end
    return nil, "defending"
end

return M
