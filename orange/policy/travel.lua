-- Automatic travel, maintenance and optional supplies before engagement.
local Wake=require("orange.wakeup")
local Rey=require("orange.rey")
local Edge=require("orange.sharpness")
local RideSupply=require("orange.ride_supply")
local Flow=require("orange.policy.flow")
local Rules=require("orange.policy.rules")
local number,draw_directions=Rules.number,Rules.draw_directions
local Moves=require("orange.policy.moves")
local threats=Moves.threats
local Hunter=require("orange.policy.hunter")
local migrating=Hunter.migrating
local Items=require("orange.policy.items")
local drinks,quick_healing,buff_ready_actions=Items.drinks,Items.quick_healing,Items.buff_ready_actions
local M={}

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
        and (hunter_move == nil or buff_ready_actions[hunter_move] or hunter_move == "cMove"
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
    -- An expired meal dropped the hunter's cap from 150 to 100 in 1d496e.
    -- Use an ordinary carried steak away from combat before mounting.
    if before_contact and distance >= 45 and obs.mounted == false and obs.drawn == false
        and number(obs.max_health) and obs.max_health < 150 then
        if obs.pending_item_name == "well_done_steak" then return nil, "finishing meal at camp" end
        if stationary and not self.meal_attempted and self:can_use(obs, "well_done_steak", now) then
            self.meal_attempted = true
            return self:use(obs, "well_done_steak", now)
        end
    end
    -- The long drink can be used en route. Start short buffs nearer the encounter.
    local buff = self:buff_item(obs, now)
    local long_flight=obs.mounted and RideSupply.long_flight(self,obs)
    -- A distant automatic transfer is time otherwise lost to a drink
    -- at the next landing. Never interrupt a local exchange or evade.
    if self.config.input_backend=="gamepad" and obs.target_profile=="rey_dau" and obs.quest_id==450
        and obs.mounted and obs.mount_navigating and not obs.drawn and cruising and (distance>=110 or long_flight)
        and (obs.in_combat==false or long_flight) and (obs.health_ratio or 1)<((distance>=165 or long_flight) and .68 or .54)
        and not self.rescue
        and now>=(self.reserve_edge or 0)
        and not self.sharpen_select and not self.sharpening and not obs.item_pending
        and not obs.damage_action and now>=(self.ride_heal_after or 0)
        and self:can_use(obs,"mega_potion",now) then
        self.ride_heal_after=now+42
        local item,note=self:use(obs,"mega_potion",now)
        item.riding_buff=true
        return item,note
    end
    if self.seed_cursor and Edge.travel(obs,true) and not self.rescue and (obs.health_ratio or 0)>.58 then
        return nil,"riding to target"
    end
    if self.sharpen_select and Edge.travel(obs,true) and not self.rescue then
        return nil,"riding to target"
    end
    -- 0c9c62 586-594 s: two unverified refreshes occupied all
    -- remaining distance while the white tier had only 130/600 units.
    -- After the long buff, give a worn edge this quiet stretch. Never
    -- block an emergency response or keep riding just to finish.
    if obs.mounted and not self.sharpening and buff~="mega_demondrug" and buff~="demondrug" then
        local maintenance=Edge.request(self,obs,now,hunter_move)
        if maintenance then return maintenance,"sharpen during automatic ride" end
    end
    if self.sharpening or self.sharpen_select or now<(self.reserve_edge or 0) and obs.mounted then buff=nil end
    -- A pop-up camp starts the hunter already on a galloping Seikret. In
    -- ecaab1 the first engagement started with all three timers at zero.
    -- Select the item during automatic travel while there is still room to
    -- finish the animation. The Seikret keeps following its assigned target.
    if cruising and buff == "might_seed" and (obs.buffs or {}).powder == 0
        and not (now<(self.powder_after_edge or 0) and RideSupply.can_start(self,obs,now))
        and self:can_use(obs, "demon_powder", now) then
        buff = "demon_powder"
    end
    if RideSupply.pilot(self,obs) and buff=="might_seed" then
        if RideSupply.can_start(self,obs,now) then
            return {action="use_item",item="might_seed",riding_seed=true},"select seed while riding"
        end
        buff=nil
    end
    if buff=="demon_powder" and now<(self.powder_after_edge or 0) then buff=nil end
    if buff and cruising and obs.mount_navigating == true and obs.in_combat == false
        and obs.drawn == false and distance >= 78
        and (distance <= 260 or buff == "mega_demondrug" or buff == "demondrug") then
        local intent, detail = self:use(obs, buff, now)
        intent.riding_buff = true
        return intent, detail
    end
    if obs.mounted == false and hunter_move and
        (hunter_move:match("^cPorterDismount") or hunter_move:match("^cFastTravel") or hunter_move == "cPorterRideRespawn") then
        return nil, "landing"
    end
    -- At camp and before contact the hunter can finish stationary preparations.
    -- Once engaged, geometric reach and the ordinary attack path take priority.
    if before_contact and not migrating[move] and item_safe and item_on_foot and stationary and distance >= 20
        and (distance < 42 or not number(obs.bearing_deg) or not hunter_move) then
        local item = self:heal_item(obs, now) or buff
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
        -- In f7bbbb a buff stop at 31m let the still-migrating target gain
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
            if not moved_from(self.ride_recovery, 8) then return nil, "waiting for remount progress" end
            self.ride_recovery = nil
        end
        -- Navigation can remain true throughout a stationary cPorterRideIdle.
        -- Displacement in any direction counts, including detours and climbing.
        local last = self.ride_point
        if not last or moved_from(last, 1.8) then
            self.ride_point = {x = p.x, y = p.y, z = p.z, at = now, attempts = 0}
        elseif now - last.at >= 3.5 and now >= self.next_mount then
            last.at, last.attempts = now, (last.attempts or 0) + 1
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
