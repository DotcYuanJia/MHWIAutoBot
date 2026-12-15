local Retreat=require("orange.policy.retreat")
-- Choose a reachable point, handle necessary recovery, then close distance.
local Rey=require("orange.rey")
local Progress=require("orange.progress_tracker")
local Landing=require("orange.landing")
local Exchange=require("orange.exchange")
local StrikePlan=require("orange.strike_plan")
local Flow=require("orange.policy.flow")
local Rules=require("orange.policy.rules")
local number=Rules.number
local M={}

function M.step(self,obs,now,ctx)
    local move,hunter_move,active=ctx.move,ctx.hunter_move,ctx.active
    local recovery_frames,strike,distance=ctx.recovery_frames,ctx.strike,ctx.distance
    local before_contact,item_on_foot,item_safe=ctx.before_contact,ctx.item_on_foot,ctx.item_safe
    local bearing = obs.bearing_deg
    local aim_on_part = obs.aim_kind and number(obs.aim_distance) and number(obs.aim_bearing_deg)
        and (not obs.aim_age or obs.aim_age <= 0.20)
    local aim_kind=obs.aim_kind
    if strike then
        distance,bearing,aim_kind=strike.distance,strike.bearing_deg,strike.kind
    elseif aim_on_part then
        distance, bearing = obs.aim_distance, obs.aim_bearing_deg
    end
    if not number(bearing) then return nil, "waiting for target bearing" end
    local angle = math.abs(bearing)
    local tolerance = distance <= 7 and 24 or 14
    local steer
    -- The target point is inside the body. After walking up against a large
    -- monster's flank, a short probing strike can connect before that point.
    if not self.progress_at or self.progress_uid~=obs.target_unique_index or self.progress_distance-obs.distance > 0.9
        or (not obs.player_position and self.progress_distance<=7.5 and obs.distance>7.5) then
        self.progress_at,self.progress_distance,self.progress_uid=now,obs.distance,obs.target_unique_index
    end
    local stalled = now - self.progress_at >= 1.25
    local reach = self.config.reach or (obs.target_profile == "generic" and 4.5 or 7.5)
    local in_reach = distance <= reach or (stalled and distance <= reach + 1.5)
    local body_aligned = false
    local correction
    if strike and obs.weapon_type==0 then
        in_reach,body_aligned,correction=strike.reachable,strike.aligned,strike.correction
        obs.rey_draw_sector=strike.sector
    elseif aim_on_part then
        in_reach = distance <= (self.config.reach or 5)
    elseif obs.aim_kind and obs.weapon_type==0 and (obs.aim_age or obs.aim_candidates) then
        -- An old joint must not enlarge the envelope to the root fallback.
        return nil,"waiting for fresh strike point"
    end
    local block=Progress.read(self,obs,now,in_reach)
    local leave,note=Retreat.step(self,obs,now,ctx,in_reach,distance)
    if note then return leave,note end
    if ctx.punishing then item_on_foot=false end
    local needs_heal=number(obs.health_ratio) and obs.health_ratio>0 and obs.health_ratio<=.68
    if active and obs.exchange then
        local step,note=Exchange.reserve(self,obs,now)
        if note then return step,note end
        if not block then
            step,note=StrikePlan.step(self,obs,now,hunter_move,move or "",strike)
            if note then Progress.approach(self,obs,now);return step,note end
        end
        if not in_reach then
            step,note=Exchange.redirect(self,obs,now,hunter_move,move or "",strike)
            if note then Progress.approach(self,obs,now);return step,note end
        end
    end
    if not in_reach and block and angle<=24 and aim_on_part and obs.target_profile=="rey_dau" then
        local dir=Progress.recover(self,obs,now,block)
        if dir then
            return self:emit(now,.36,"strafe","reposition after stalled approach",{direction=dir,duration=.30})
        end
    end
    if correction == "flank" then
        return self:emit(now, 0.22, "strafe", "move to a reachable flank", {direction=self.side, duration=0.34})
    elseif correction == "align" then
        return self:emit(now, 0.16, "approach", "align hunter with strike point",
            {duration=0.13,move_yaw=bearing,stick=.76})
    end
    if active and not in_reach then
        local lead=Landing.approach(obs,strike)
        if lead then bearing,angle=lead,math.abs(lead) end
    end
    local chasing = not in_reach and obs.weapon_type == 0 and distance >= 6.5
    if self.config.input_backend=="gamepad" and not in_reach and angle>tolerance and not body_aligned
        and obs.move_action_enabled==true and obs.drawn==false and not obs.mounted and not self.melee_focus
        and not obs.ground_escape and not obs.rail_escape and not obs.storm and distance>=5.3 then
        steer=math.max(-18,math.min(18,bearing*.52))
    elseif (distance > 10 or chasing) and angle >= 14 and angle <= 55 and not body_aligned then
        steer = math.max(-18, math.min(18, bearing * 0.5))
    elseif angle > tolerance and not body_aligned then
        return self:emit(now, 0.10, "turn", "face target", {degrees = math.max(-65, math.min(65, bearing))})
    end
    if not in_reach then
        local blocked=Progress.obstacle(self,obs,now)
        if not self.pursuit and obs.target_profile~="rey_dau" then blocked=now-self.progress_at>4 end
        if obs.distance > 16 and blocked and obs.mounted == false and now >= self.next_mount then
            self.next_mount,self.progress_at,self.pursuit=now+7,now,nil
            return self:emit(now, 0.25, "mount", "route around obstacle")
        end
        Progress.approach(self,obs,now)
        -- W+Shift sheathes the drawn sword and continues straight into the
        -- sprint. Keep it down through cWpOff and leave small steps drawn.
        local can_sprint = not number(obs.stamina_ratio) or obs.stamina_ratio >= 0.22
        self.sprint_chase = chasing and can_sprint and
            (distance >= 9 or self.sprint_chase or obs.drawn == false)
        local sprint = self.sprint_chase == true
        local duration = distance > 12 and 0.45 or 0.26
        local movement = {duration = duration, sprint = sprint, steer_degrees = steer, move_yaw=bearing,
            stick=not sprint and distance<4 and .76 or 1}
        if sprint and item_on_foot and (hunter_move=="cDash" or hunter_move=="cRun")
            and Rey.heal_in_stride(obs,recovery_frames) then
            self:add_side_item(movement,obs,self:heal_item(obs,now,true),now)
        elseif item_on_foot and item_safe and distance >= (before_contact and 18 or 25) then
            if not sprint and needs_heal then self:add_side_item(movement, obs, self:heal_item(obs, now), now) end
        end
        return self:emit(now, duration * 0.55, "approach",
            sprint and "run to striking distance" or "close distance", movement)
    end
    ctx.distance,ctx.aim_kind,ctx.angle,ctx.bearing=distance,aim_kind,angle,bearing
    ctx.body_aligned,ctx.tolerance=body_aligned,tolerance
    return Flow.next
end

return M
