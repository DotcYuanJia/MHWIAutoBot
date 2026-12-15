local ReyTarget=require("orange.rey_target")
-- Seikret navigation and rescue after knockdown.
local Rey=require("orange.rey")
local Rider=require("orange.rider")
local Rules=require("orange.policy.rules")
local number,draw_directions=Rules.number,Rules.draw_directions
local Moves=require("orange.policy.moves")
local enemy_move=Moves.enemy_move
local Hunter=require("orange.policy.hunter")
local migrating,recovering=Hunter.migrating,Hunter.recovering
local M={}

function M:cross_mounted(obs,now,crossing)
    if now<self.next_input then return nil,"crossing while mounted" end
    if not self.ride_lane or now>self.ride_lane.expires or self.ride_lane.uid~=obs.target_unique_index then
        self.ride_lane={uid=obs.target_unique_index,side=self.side}
    end
    self.ride_lane.expires=now+.4
    local yaw=obs.bearing_deg+(self.ride_lane.side=="left" and -90 or 90)
    if crossing=="shot" or crossing=="short" then yaw=Rey.escape_angle(self,obs,now) or yaw end
    if crossing=="short" then
        yaw=Rey.escape_step(self,obs,now,yaw) or Rey.short_clearance(obs,yaw)
    end
    local direction=draw_directions[math.floor((yaw+22.5)/45)%8+1]
    obs.ride_crossing=crossing
    return self:emit(now,.14,"strafe","cross attack while mounted",{direction=direction,move_yaw=yaw,sprint=true,duration=.26})
end

function M:steer_mount(obs,now,move,category,hunter,crossing,recovery)
    local through=Rey.ride_through(obs,move,category)
    if category=="glide" and obs.motion_bank_id==2 and (obs.motion_id==153 or obs.motion_id==154)
        and (obs.action_frame or 0)>18 and (obs.body_attack_shapes or 0)==0 then through=false end
    local action,keys=Rider.read(self,obs,now,hunter,move,crossing,through,recovery)
    if not action then return end
    if action=="dismount" or action=="mount" then
        self.rescue,self.orbit,self.ride_point,self.ride_recovery=nil,nil,nil,nil
        self.next_mount=now+(action=="dismount" and 1.6 or 2)
        return self:emit(now,.24,action,action=="dismount" and "land from combat orbit" or "resume route after orbit")
    end
    if crossing then obs.ride_crossing=crossing end
    if self.rescue and not crossing and (obs.health_ratio or 1)<.45 and obs.distance>=13
        and not obs.item_pending and (obs.body_attack_shapes or 0)==0 then
        local rescue=self.rescue
        local critical=obs.health_ratio<.27 and self.config and self.config.input_backend=="gamepad"
        local turning=hunter=="cPorterRideTurn90" or hunter=="cPorterRideTurn180"
        -- A missed ground heal should not be repeated through the same
        -- UI path before trying the actual equipped radial shortcut.
        if self.config.input_backend=="gamepad" and not (turning or through or keys.sprint
            or rescue.drink_at or rescue.side_attempt or obs.storm or obs.ground_events
            or obs.beam_events or obs.beam_risk) and obs.distance>=16
            and self.missed_on_foot and next(self.missed_on_foot) and self:can_use(obs,"mega_potion",now) then
            rescue.drink_at=now
            self:add_side_item(keys,obs,"mega_potion",now)
        end
        if not rescue.side_attempt and not rescue.drink_at and not (critical and turning) then
            local item=self:heal_item(obs,now,true)
            if item then
                rescue.side_attempt=true
                self:add_side_item(keys,obs,item,now)
            end
        end
        -- A timed-out pouch request used to force a dismount at 1 HP.
        -- One alternate item can share an existing safe arc. Never
        -- slow the rider or start consuming a drink while crossing fire.
        if critical and not (turning or through or keys.sprint or keys.side_item or rescue.drink_at
            or obs.storm or obs.ground_events or obs.beam_events or obs.beam_risk)
            and obs.distance>=16 and self:can_use(obs,"mega_potion",now) then
            rescue.drink_at=now
            self:add_side_item(keys,obs,"mega_potion",now)
        end
    end
    return self:emit(now,.12,"strafe","circle and rejoin target",keys)
end

function M:rescue_knockdown(obs, now, hunter_move)
    if not hunter_move then return nil end
    if hunter_move:match("^cDie") or hunter_move:match("^cFeintDie")
        or hunter_move:find("Respawn", 1, true) then
        self.rescue, self.rescue_attempted = nil, nil
        return nil
    end
    if not number(obs.health_ratio) then return nil end
    if obs.mounted == true and self.rescue then
        local rescue = self.rescue
        rescue.riding_since = rescue.riding_since or now
        if obs.health_ratio >= 0.68 then
            self.rescue, self.rescue_attempted = nil, nil
            return nil
        end
        if hunter_move:find("Rescue", 1, true) or hunter_move:match("^cPorterRideStart") then
            return nil, "Seikret picking up hunter"
        end
        if now < self.next_input then return nil, "recovering on Seikret" end
        local move,category=enemy_move(obs)
        local crossing=Rey.ride_crossing(obs,move,category)
        local rider,note=self:steer_mount(obs,now,move,category,hunter_move,crossing,Rey.recovery(obs,move))
        if note then return rider,note end
        if obs.target_profile=="rey_dau" and (migrating[move] or obs.distance>66) then
            self.rescue,self.rescue_attempted=nil,nil
            return nil
        end
        if crossing then return self:cross_mounted(obs,now,crossing) end
        -- ab5b83: at 98.7/150 HP, galloping directly away from
        -- the target for 10 s turned 29 m into 122 m. Stay aboard and
        -- resume pursuit, rather than dismounting to immediately remount.
        if obs.target_profile=="rey_dau" and obs.health_ratio>=.60 and obs.distance>=34
            and obs.target_found and obs.mount_navigating and not obs.item_pending
            and number(obs.bearing_deg) and math.abs(obs.facing_bearing_deg or 0)>=130
            and now-rescue.riding_since>=3 and hunter_move=="cPorterRideDash"
            and (obs.body_attack_shapes or 0)==0 then
            self.rescue,self.rescue_attempted=nil,nil
            local dir=draw_directions[math.floor((obs.bearing_deg+22.5)/45)%8+1]
            return self:emit(now,.21,"strafe","turn rescued rider back toward target",
                {direction=dir,move_yaw=obs.bearing_deg,sprint=true,duration=.34})
        end
        if obs.distance < 18 then
            if not number(obs.bearing_deg) then return nil, "waiting for safe rescue direction" end
            local bearing = obs.bearing_deg
            local direction = math.abs(bearing) < 45 and "back" or math.abs(bearing) > 135 and "forward"
                or (bearing > 0 and "left" or "right")
            return self:emit(now, 0.21, "strafe", "ride clear to heal", {direction = direction, sprint = true, duration = 0.35})
        end
        -- Mounted item requests can be ignored during a gallop. Give the rider
        -- a chance to settle; fall back to ground healing only at a safe distance.
        if now - rescue.riding_since > 15 and obs.distance >= 18 then
            self.rescue = nil
            return self:emit(now, 0.45, "dismount", "dismount clear of target to heal")
        end
        if hunter_move == "cPorterRideDash" then return nil, "slowing for rescue heal" end
        local emergency=self:heal_item(obs,now,true)
        for _, item in ipairs({emergency or "max_potion", "mega_potion", "potion"}) do
            if self:can_use(obs, item, now) then
                local intent, detail = self:use(obs, item, now)
                intent.rescue_heal = true
                return intent, detail
            end
        end
        return nil, "waiting for rescue heal"
    end
    if obs.in_combat == true and obs.mounted == false and obs.prone == true and obs.move_action_enabled == false
        and obs.porter_call_enabled == true and obs.health_ratio > 0 and obs.health_ratio < 0.43
        and recovering(obs, hunter_move) and not hunter_move:find("StandUp", 1, true)
        and not self.rescue_attempted and not self.rescue then
        -- a3ac1e L920, the rescue started 1.47s after the call. At the
        -- end of the pass, the next beam fired during the pickup. Allow
        -- normal recovery and a timed defense when not critically hurt.
        local m=enemy_move(obs)
        if ReyTarget.assigned(obs) and obs.target_id==23 and obs.target_legendary==2 and obs.health_ratio>=.30
            and obs.distance>=12 and obs.distance<=30 and obs.drawn and obs.rey_forecast
            and obs.rey_forecast.family=="pass_end" and m=="cToBladeGlideFromGroundToGroundAttack"
            and obs.motion_bank_id==2 and (obs.motion_id==153 or obs.motion_id==154)
            and obs.action_frame>=12 and not obs.storm and not obs.ground_events
            and (obs.body_attack_shapes or 0)==0 then
            obs.rescue_deferred="landing_to_shot"
            return nil,"avoid pickup during a second pass or shot"
        end
        self.rescue_attempted, self.rescue = true, {requested = now}
        self.charge_until = nil
        return self:emit(now, 0.20, "rescue_mount", "call Seikret for downed hunter")
    end
    if self.rescue and not self.rescue.riding_since and now - self.rescue.requested > 10 then self.rescue = nil end
    if obs.mounted == false and obs.prone == false and obs.move_action_enabled == true
        and not recovering(obs, hunter_move) then
        self.rescue_attempted = nil
        if self.rescue and self.rescue.riding_since then self.rescue = nil end
    end
    return nil
end

return M
