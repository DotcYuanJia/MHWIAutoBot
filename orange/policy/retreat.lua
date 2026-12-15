-- Withdrawal is a mode change only when there is neither a reachable
-- strike nor a live opportunity to close and punish. Never take ownership
-- of defense, normal approach or the mounted maintenance cycle.
local ReyTarget=require("orange.rey_target")
local Pressure=require("orange.pressure")
local Rules=require("orange.policy.rules")
local Hunter=require("orange.policy.hunter")
local Items=require("orange.policy.items")
local number,draw_directions=Rules.number,Rules.draw_directions
local migrating=Hunter.migrating
local drinks,quick_healing=Items.drinks,Items.quick_healing
local M={}

function M.step(self,obs,now,ctx,in_reach,distance)
    local move,hunter_move,plan=ctx.move,ctx.hunter_move,ctx.plan
    local down_window,recovery_frames=ctx.down_window,ctx.recovery_frames
    local before_contact,item_on_foot,item_safe=ctx.before_contact,ctx.item_on_foot,ctx.item_safe
    local hp = obs.health_ratio
    local stock = obs.inventory or {}
    local needs_heal = number(hp) and hp > 0 and hp <= 0.68
    local has_heal = (stock.max_potion or 0) > 0 or (stock.mega_potion or 0) > 0 or (stock.potion or 0) > 0
        or (obs.target_profile=="rey_dau" and ((stock.ancient_potion or 0)+(stock.dust_of_life or 0)+(stock.lifepowder or 0)>0))
    local recovering_drink = self.drink_walk_until and now < self.drink_walk_until
    local urgent = needs_heal and hp < 0.43
    if obs.target_profile=="rey_dau" and ReyTarget.assigned(obs) and obs.target_legendary==2 then
        -- Count the run back to a displaced part after a wound break.
        -- The old recovery clock excludes the long critical reaction.
        local x,plan=obs.exchange,obs.offense
        if needs_heal and hp>=.30 and not recovering_drink and not before_contact
            and x and (x.stage=="stagger" or x.stage=="topple") and plan and plan.open
            and distance<=17 and (x.frames or 0)>=math.max(90,60*(1+math.max(0,distance-5)/5.5))
            and not (obs.storm or obs.ground_escape or obs.beam_risk or obs.rail_escape
                or obs.body_attack_read_error or obs.ground_sensor_error)
            and (obs.body_attack_shapes or 0)==0 then
            self.retreat_at=nil
            ctx.punishing,plan.pursue_opening=true,true
            return
        end
        if not urgent or in_reach or before_contact then self.retreat_at=nil
        else
            self.retreat_at=self.retreat_at or now
            -- Pending GUI requests cannot restart a retreat. Once a
            -- full receipt interval has passed, keep moving back in
            -- unless the hunter is critical or actually mid-drink.
            if ctx.offense and hp>=.30 and now-self.retreat_at>4.2 and not recovering_drink then
                return
            end
            if now-self.retreat_at>3.2 and not obs.item_pending and not recovering_drink
                and not self:heal_item(obs,now,true)
                and not (ctx.offense and hp<.30 and now-self.retreat_at<8.4
                    and (obs.porter_call_enabled or self:heal_item(obs,now))) then urgent=false end
        end
        if self.config.input_backend=="gamepad" and obs.item_pending and quick_healing[obs.pending_item_name]
            and hp>=.24 and distance>=13 and not recovering_drink then urgent=false end
    end
    -- A straight 24 m retreat hit the ST401 wall repeatedly in b054e0.
    -- After a wall contact, move along it until the hunter is back on open ground.
    if obs.arena and hunter_move and hunter_move:find("Wall", 1, true) then
        self.wall_until = now + 1.15
    end
    local near_wall = self.wall_until and now < self.wall_until
    local drink_range = obs.arena and 18 or 24
    -- f06b5a 967.55: 1 HP and 230 recovery frames, no usable quick
    -- stack. Waiting for 24 m wasted the entire recovery before a glide.
    if ReyTarget.assigned(obs) and obs.target_profile=="rey_dau" and obs.target_legendary==2
        and hp and hp<=.15 and obs.drawn==false and not in_reach and item_safe
        and recovery_frames and recovery_frames>=150 and not self:heal_item(obs,now,true)
        and not obs.ground_events and not obs.storm and not obs.beam_events
        and (obs.body_attack_shapes or 0)==0 and not (obs.enemy_intent and obs.enemy_intent.change_requested) then
        drink_range=14
    end
    local distant_heal = needs_heal and hp <= 0.60 and item_safe and obs.distance >= drink_range
        and self:heal_item(obs, now) ~= nil
    local recovering_target = plan and plan.kind == "recover" and obs.aim_reachable == true
    local punish = (down_window or recovering_target) and distance <= 12 and hp and hp >= .30 and not recovering_drink
        and (not number(obs.body_attack_distance) or obs.body_attack_distance > 5)
    if recovery_frames and recovery_frames>=95 and hp and hp>=.42 and distance<=14 then punish=true end
    if not in_reach and not punish and needs_heal and (has_heal or recovering_drink) and (urgent or recovering_drink or distant_heal)
        and not before_contact and not migrating[move] and number(obs.bearing_deg) then
        obs.hunt_mode="withdraw"
        -- A compromised hunter can take the established rescue orbit
        -- instead of running away on foot after a failed quick heal.
        if ctx.offense and urgent and hp<.30 and self.missed_on_foot and item_safe and item_on_foot
            and not recovering_drink and not obs.item_pending and obs.porter_call_enabled
            and obs.distance>=15 and obs.distance<34 and not self.rescue
            and not obs.ground_events and not obs.storm and not obs.beam_events
            and not obs.body_attack_read_error and (obs.body_attack_shapes or 0)==0
            and not ctx.interaction and now>=(self.next_mount or 0) and now>=(self.escape_ride_after or 0)
            and not (obs.enemy_intent and (obs.enemy_intent.next_name or obs.enemy_intent.change_requested)) then
            local a,b=self.missed_on_foot.max_potion,self.missed_on_foot.ancient_potion
            if a and a.after>now or b and b.after>now then
                self.rescue={requested=now,retreat=true}
                self.next_mount,self.escape_ride_after=now+3,now+32
                return self:emit(now,.20,"mount","recover in a short Seikret orbit")
            end
        end
        local away = obs.bearing_deg
        local direction = math.abs(away) < 45 and "back" or math.abs(away) > 135 and "forward"
            or (away > 0 and "left" or "right")
        if near_wall then
            local tangent = away + (self.side == "left" and -90 or 90)
            direction = draw_directions[math.floor((tangent+22.5)/45)%8 + 1]
        end
        local safe_walk = item_on_foot and item_safe and obs.distance >= drink_range
        local item
        if item_on_foot and item_safe and obs.distance >= 8 then
            item = self:heal_item(obs, now, not safe_walk)
        end
        local walking = safe_walk and (recovering_drink or (item and drinks[item]))
        if not near_wall then
            local arc=Pressure.retreat(obs,self.side,walking)
            if arc then direction=draw_directions[arc] end
        end
        local movement = {direction=direction, sprint=not walking, duration=0.36,
            move_yaw=not near_wall and obs.recovery_arc and obs.recovery_arc.yaw or nil}
        return self:emit(now, 0.19, "strafe", walking and "walk clear while drinking" or "retreat to heal",
            self:add_side_item(movement, obs, item, now))
    end
    if near_wall and not in_reach then
        return self:emit(now, .18, "strafe", "sidestep arena wall", {direction=self.side, duration=.28})
    end
end
return M
