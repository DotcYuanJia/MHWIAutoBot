local ReyTarget=require("orange.rey_target")
-- Automatic travel, maintenance and optional supplies before engagement.
local Wake=require("orange.wakeup")
local Rey=require("orange.rey")
local Edge=require("orange.sharpness")
local Flow=require("orange.policy.flow")
local Rules=require("orange.policy.rules")
local number,draw_directions=Rules.number,Rules.draw_directions
local Moves=require("orange.policy.moves")
local threats=Moves.threats
local Hunter=require("orange.policy.hunter")
local migrating=Hunter.migrating
local Items=require("orange.policy.items")
local drinks,quick_healing,mobile_actions=Items.drinks,Items.quick_healing,Items.mobile_actions
local M={}

-- Mounted navigation owns its entire tick. It still recognises the
-- assigned enemy, incoming shots and a valid rear dismount, but cannot
-- fall through to a ground roll, a guard or a primary swing.
function M.route(self,obs,now,ctx)
    if self.config.input_backend~="gamepad" or not ReyTarget.assigned(obs) or not obs.target_found
        or obs.target_profile~="rey_dau" or obs.target_legendary~=2 or obs.target_id~=23
        or obs.weapon_type~=0 or obs.playing~=true or obs.loading or obs.ending or obs.failed
        or obs.result or not ctx.move or ctx.category=="finished" or (obs.target_hp or 0)<=0 then
        return Flow.next
    end
    if obs.mounted then
        obs.hunt_mode=self.rescue and "rescue" or "seikret"
        -- The four-second re-call timeout is a ground timer. Once the
        -- mount is actually present it must not block a close dismount.
        if obs.quest_asset_id=="650002" and not self.ride_arrival then
            self.ride_arrival=now
            self.next_mount=math.min(self.next_mount,now+.28)
        end
        self.combat_return,self.closing_path=nil,nil
        self.charge_until,self.charge_action,self.ordinary_charge=nil,nil,nil
        self.tackle_setup,self.offset_cast,self.offset_probe=nil,nil,nil
        self.block_carry,self.guard_until,self.finisher=nil,nil,nil
        local key,note=self:rescue_knockdown(obs,now,ctx.hunter_move)
        if note then return key,note end
        if self.opener and not obs.in_combat then
            local action,reason,report=self.opener:step(obs,now)
            obs.sneak_report=report
            if report.handled then return action,reason end
        end
        ctx.recovery_frames=Rey.recovery(obs,ctx.move)
        local arrived=obs.quest_asset_id=="650002" and obs.distance<=20
            and now>=self.next_mount and self.last_input~="dismount" and not obs.item_pending
        if now<self.next_input and not arrived
            and not Rey.ride_crossing(obs,ctx.move,ctx.category) then return nil,"mounted input settling" end
        local action,reason=M.step(self,obs,now,ctx)
        if action==Flow.next then return nil,"riding to target" end
        return action,reason
    end
    self.ride_arrival=nil
    local transfer=obs.distance>=(obs.encounter_active and 55 or 42)
        or migrating[ctx.move] and obs.distance>=23
    if transfer and not threats[ctx.category] and not ctx.prepare and not self.charge_until
        and not (self.wake and self.wake.run) and not self.rescue and not self.offset_cast
        and not obs.damage_action and not obs.prone and not obs.storm and not obs.beam_events
        and not obs.ground_events and not obs.body_attack_read_error and (obs.body_attack_shapes or 0)==0
        and obs.mounted==false and obs.move_action_enabled and not obs.drawn then
        obs.hunt_mode="travel"
        if now<self.next_input then return nil,"travel input settling" end
        return M.step(self,obs,now,ctx)
    end
    return Flow.next
end

-- Ground combat only needs item eligibility, not an entire navigation
-- pass. A long transfer or emergency still uses step.
function M.ground(self,obs,now,ctx)
    if not ctx.offense or obs.mounted~=false or not obs.in_combat
        or self.ride_recovery or migrating[ctx.move] or obs.distance>=34
        or (ctx.hunter_move or ""):match("^cPorter") or (ctx.hunter_move or ""):match("^cFastTravel") then
        return M.step(self,obs,now,ctx)
    end
    self.ride_point=nil
    local h=ctx.hunter_move
    ctx.distance,ctx.before_contact=obs.distance,false
    ctx.item_on_foot=obs.drawn~=true and (not h or mobile_actions[h] or h=="cMove" or h=="cMoveStop" or h=="cDashStop")
    ctx.item_safe=ctx.move and not ctx.prepare and (not threats[ctx.category] or obs.distance>threats[ctx.category]+6)
        and (not number(obs.body_attack_distance) or obs.body_attack_distance>8)
    return Flow.next
end

function M.step(self,obs,now,ctx)
    local move,category,hunter_move,prepare=ctx.move,ctx.category,ctx.hunter_move,ctx.prepare
    local recovery_frames=ctx.recovery_frames
    local distance = obs.distance
    local cruising = obs.mounted == true and type(obs.hunter_action_name) == "string"
        and obs.hunter_action_name:match("cPorterRideDash$") ~= nil
    local item_safe = move and not prepare and (not threats[category] or distance > threats[category] + 6)
        and (not number(obs.body_attack_distance) or obs.body_attack_distance > 8)
    local before_contact = obs.in_combat == false or (obs.in_combat == nil and distance >= 42)
    local item_on_foot = obs.mounted == false and obs.drawn ~= true
        and (hunter_move == nil or mobile_actions[hunter_move] or hunter_move == "cMove"
            or hunter_move == "cMoveStop" or hunter_move == "cDashStop")
    local stationary = hunter_move == nil or hunter_move == "cIdle" or hunter_move == "cRunStop"
        or hunter_move == "cMoveStop" or hunter_move == "cDashStop"
    -- 4ab79d: at 16 HP a rejected dust use was followed by a mount
    -- order before the receipt timeout. A different available heal can
    -- ride on a lateral escape. No item may replace defense or a hit.
    if obs.target_profile=="rey_dau" and item_safe and (obs.health_ratio or 1)<.35
        and obs.drawn==false and distance>=34 and not obs.damage_action then
        if item_on_foot and number(obs.bearing_deg) then
            local pending=obs.item_pending and (quick_healing[obs.pending_item_name] or drinks[obs.pending_item_name])
            local heal=not pending and self:heal_item(obs,now) or nil
            if heal or pending then
                local yaw=obs.bearing_deg+(self.side=="left" and -90 or 90)
                local move_away={direction=draw_directions[math.floor((yaw+22.5)/45)%8+1],move_yaw=yaw,
                    sprint=not (drinks[heal or obs.pending_item_name] or
                        (self.drink_walk_until and now<self.drink_walk_until)),duration=.26}
                return self:emit(now,.16,"strafe","verify emergency heal before mounting",
                    self:add_side_item(move_away,obs,heal,now))
            end
        elseif obs.mounted and (hunter_move=="cPorterRideRun" or cruising) and distance>=40 then
            local heal=self:heal_item(obs,now,true)
            if heal then return self:use(obs,heal,now) end
        end
    end
    -- Only an already moving automatic route may spend time on maintenance.
    -- Re-evaluate danger, steering and dismounting on every observation.
    if obs.mounted and not self.rescue and Edge.travel(obs) then
        if (obs.health_ratio or 1)<.68 and not self.sharpening and (obs.distance or 0)>=95
            and (hunter_move=="cPorterRideRun" or cruising) and not obs.storm and not obs.beam_events
            and not obs.ground_events and (obs.body_attack_shapes or 0)==0 then
            local item=self:heal_item(obs,now,cruising)
            if item then return self:use(obs,item,now) end
        end
        local maintenance=Edge.request(self,obs,now,hunter_move)
        if maintenance then return maintenance,"sharpen during automatic ride" end
    end
    if obs.mounted == false and hunter_move and
        (hunter_move:match("^cPorterDismount") or hunter_move:match("^cFastTravel") or hunter_move == "cPorterRideRespawn") then
        return nil, "landing"
    end
    -- At camp and before contact the hunter can finish stationary preparations.
    -- Once engaged, geometric reach and the ordinary attack path take priority.
    if before_contact and not migrating[move] and item_safe and item_on_foot and stationary and distance >= 20
        and (distance < 42 or not number(obs.bearing_deg) or not hunter_move) then
        local item = self:heal_item(obs, now)
        if item then return self:use(obs, item, now) end
    end
    if obs.mounted == true then
        local crossing=Rey.ride_crossing(obs,move,category)
        local rider,note=self:steer_mount(obs,now,move,category,hunter_move,crossing,recovery_frames)
        if note then return rider,note end
        if crossing then return self:cross_mounted(obs,now,crossing) end
        if item_safe and not cruising and distance >= 23 and hunter_move == "cPorterRideIdle" then
            local heal = self:heal_item(obs, now)
            if heal then return self:use(obs, heal, now) end
        end
        -- In f7bbbb a stop at 31m let the still-migrating target gain
        -- another 244m. Stay mounted until the migration animation ends.
        local punish_landing=Rey.land_for_opening(obs,move,recovery_frames)
        local at_nest=self.config.input_backend=="gamepad" and Wake.dismount(obs,hunter_move)
        if not migrating[move] and (distance <= 13 or punish_landing or at_nest) and now >= self.next_mount
            and not Rey.ride_through(obs,move,category) then
            self.ride_point, self.ride_recovery = nil, nil
            self.next_mount = now + 1.6
            return self:emit(now, 0.25, "dismount", at_nest and "arrived at sleeping target"
                or punish_landing and "land for ground beam recovery" or "arrived")
        end
        local p = obs.player_position
        if not p or not number(p.x) or not number(p.z) or hunter_move == "cPorterRideStart" then
            self.ride_point = nil
            return nil, "riding to target"
        end
        local function moved_from(point, limit)
            local dy = number(p.y) and number(point.y) and p.y - point.y or 0
            return (p.x-point.x)^2 + dy^2 + (p.z-point.z)^2 >= limit^2
        end
        if self.ride_recovery then
            local s=self.ride_recovery
            s.riding_since=s.riding_since or now
            if not moved_from(s,8) and now-s.riding_since<2.0 then return nil,"waiting for remount progress" end
            self.ride_recovery = nil
        end
        -- Navigation can remain true throughout a stationary cPorterRideIdle.
        -- Displacement in any direction counts, including detours and climbing.
        local last = self.ride_point
        local idle=obs.quest_asset_id=="650002" and self.config.input_backend=="gamepad"
            and (hunter_move=="cPorterRideIdle" or hunter_move=="cPorterRideWalk")
            and not self.sharpening and not obs.item_pending and not obs.storm and not obs.beam_risk
            and not obs.ground_escape and (obs.body_attack_shapes or 0)==0
        local timeout=idle and (last and last.attempts>0 and 1.32 or .72) or 3.5
        if not last or moved_from(last, 1.8) then
            self.ride_point = {x = p.x, y = p.y, z = p.z, at = now, attempts = 0}
        elseif now - last.at >= timeout and now >= self.next_mount then
            last.at, last.attempts = now, (last.attempts or 0) + 1
            if idle and last.attempts==1 and obs.mount_navigating then
                last.accelerated=true
                return self:emit(now,.22,"mount_accelerate","restart a stationary guided ride",{duration=.34})
            end
            if last.attempts==2 and last.accelerated then
                return self:emit(now,.24,"mount","resume stalled Seikret navigation")
            end
            if last.attempts == 1 then return self:emit(now, 0.25, "mount", "resume Seikret auto-move") end
            if last.attempts == 2 then
                return self:emit(now, 0.45, "mount_accelerate", "accelerate stationary Seikret", {duration = 0.40})
            end
            self.ride_recovery = {x = p.x, y = p.y, z = p.z}
            self.next_mount = now + 1.6
            return self:emit(now, 0.30, "dismount", "dismount stationary Seikret once")
        end
        return nil, "riding to target"
    end
    self.ride_point = nil
    if self.ride_recovery and not self.ride_recovery.remount_sent and distance > 13 then
        if now < self.next_mount or (hunter_move and hunter_move:match("^cPorterDismount")) then
            return nil, "waiting for dismount to finish"
        end
        self.ride_recovery.remount_sent = true
        self.next_mount = now + 4
        return self:emit(now, 0.25, "mount", "remount to resume pursuit")
    end
    local remount_distance = obs.encounter_active and 55 or 42
    if (distance >= remount_distance or migrating[move] and distance >= 23) and obs.mounted == false then
        if now >= self.next_mount then
            self.next_mount = now + 4
            return self:emit(now, 0.25, "mount", "follow quest target")
        end
        return nil, "waiting for Seikret"
    end
    ctx.distance,ctx.before_contact,ctx.item_on_foot,ctx.item_safe=distance,before_contact,item_on_foot,item_safe
    return Flow.next
end

return M
