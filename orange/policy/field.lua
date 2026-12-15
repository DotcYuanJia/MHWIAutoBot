-- Lingering electricity and its interactions with simultaneous physical threats.
local Pressure=require("orange.pressure")
local Stow=require("orange.stow")
local Exchange=require("orange.exchange")
local Duel=require("orange.duel")
local Wing=require("orange.wing_intercept")
local Front=require("orange.front_read")
local Flow=require("orange.policy.flow")
local Rules=require("orange.policy.rules")
local number,draw_directions=Rules.number,Rules.draw_directions
local Hunter=require("orange.policy.hunter")
local charging,input_ready,guard_delay=Hunter.charging,Hunter.input_ready,Hunter.guard_delay
local Contact=require("orange.policy.contact")
local sweep_leaf=Contact.sweep_leaf
local M={}

function M.step(self,obs,now,ctx)
    local move,category,body_eta,close_beam=ctx.move,ctx.category,ctx.body_eta,ctx.close_beam
    local fireball,ground,hit,king=ctx.fireball,ctx.ground,ctx.hit,ctx.king
    local nearby_shape,reach,spark,timed_shot=ctx.nearby_shape,ctx.reach,ctx.spark,ctx.timed_shot
    if ground and not nearby_shape and not timed_shot and not close_beam
        and not (body_eta and body_eta<=.35) and not (king=="wing_entry" or king=="thrust")
        and not charging[self.hunter_move] and not self.offset_cast then
        local dir=draw_directions[ground.sector+1]
        if self.ground_guard and now<self.ground_guard and
            (obs.guard_active or now-self.ground_input<.20 or (self.hunter_move or ""):match("^cGuard")) then
            return nil,"cover residual discharge"
        end
        -- 998c5a L394: straight-line drift intersects the pulse, but
        -- the new diagonal retains .716 m lower-bound clearance. Replace
        -- the still-held movement immediately, without spending the roll.
        if ground.onward and ground.clear and ground.lower>.28 and ground.margin>.4
            and obs.move_action_enabled and obs.drawn==false and not obs.storm
            and (self.hunter_move=="cDash" or self.hunter_move=="cRun")
            and (obs.stamina_ratio or 0)>.26 then
            if self.drift_step and now-self.drift_step<.064 then return nil,"hold clear running line" end
            self.drift_step=now
            return self:emit(now,.079,"strafe","redirect run around active discharge",
                {direction=dir,sprint=true,duration=.165})
        end
        local delay=obs.drawn and guard_delay(obs,self.hunter_move)
        if delay and ground.lead>=delay+.01 and ground.lead<=delay+.20 and ground.margin<0
            and (obs.stamina_ratio or 0)>.28 and now>=(self.ground_guard or 0)
            and input_ready(obs,self.hunter_move,"guard") and math.abs(obs.facing_bearing_deg or 180)<60 then
            self.ground_input,self.ground_guard=now,now+ground.lead+.32
            self.guard_until=self.ground_guard
            return self:emit(now,.11,"guard","hold against observed ground current",{duration=ground.lead+.39})
        end
        local lock=Stow.lock(obs,self.hunter_move)
        local delay=lock or 0
        local clear_step=lock and ground.clear and (ground.lower or 0)>.30
            and (ground.margin or 0)>.35 and not spark and not obs.storm
        -- A walking route is not a roll route. 41c2f8 had +0.80 m
        -- while walking but a roll in that direction crossed a second
        -- pulse. Stop the old input even during 345/346 movement lock.
        if ground.source=="volume" and ground.clear and ground.onward and (ground.lower or 0)>.4
            and ground.margin>.55 and ground.drift>.3 and not spark and not obs.storm
            and not nearby_shape and not body_eta and obs.drawn and not obs.guard_active
            and (obs.move_action_enabled or self.hunter_move=="cAttackToWalkLater"
                or self.hunter_move=="cAttackToWalk") then
            if obs.move_action_enabled==false then
                return self:emit(now,.05,"release","brake instead of rolling through a second pulse")
            end
            return self:emit(now,.07,"strafe","walk between measured discharge points",
                {direction=dir,duration=.12})
        end
        if not clear_step and now>=self.next_evade and ground.lead<=delay+.15
            and ground.lead>=(delay>0 and delay or -.055)
            and input_ready(obs,self.hunter_move,"dodge") and (obs.stamina_ratio or 0)>.22 then
            if lock then ground.stow_delay=lock end
            self.next_evade=now+.50
            if spark and self.spark then self.spark.rolled=true end
            return self:emit(now,.20,"dodge","evade observed ground current",{direction=dir})
        end
        if now>=self.next_input then
            return self:emit(now,.11,"strafe","clear observed ground current",
                {direction=dir,sprint=obs.drawn==false and (obs.stamina_ratio or 0)>.25,duration=.19})
        end
        return nil,"avoid observed ground current"
    end
    if spark and not (ground or nearby_shape or body_eta) and Wing.clear_trail(self,obs,now,move) then
        self.spark,spark,obs.rey_spark_frame,obs.rey_spark_second=nil,nil,nil,nil
    end
    if spark and Pressure.route(self,obs,now,move,category,timed_shot,close_beam,nearby_shape,
        body_eta,ground,spark)=="press" then
        self.spark,spark=nil,nil
    end
    if spark and not nearby_shape and not timed_shot and not close_beam and
        (sweep_leaf[move] or not reach) and number(obs.bearing_deg) then
        local edge,note=Duel.sweep_edge(self,obs,now,move,spark)
        if note then return edge,note end
        -- Do not reverse into the old trail solely because the second
        -- wing animation began (0c9c62, 106.84 -> 106.98).
        local angle=obs.bearing_deg+(self.spark.side=="left" and -1 or 1)*100
        local dir=draw_directions[math.floor((angle+22.5)/45)%8+1]
        -- Residual damage around f180 (first) and f192-197 (second)
        -- outlasted the old single roll at f164 in ab5b83.
        local roll_at=self.spark.second and 184 or 172
        if not self.spark.rolled and spark>=roll_at and spark<=200 and now>=self.next_evade
            and input_ready(obs,self.hunter_move,"dodge") and not charging[self.hunter_move]
            and (obs.stamina_ratio or 1)>.22 then
            self.spark.rolled=true
            self.next_evade=now+.5
            return self:emit(now,.21,"dodge","roll clear of delayed double sweep",{direction=dir})
        end
        if now>=self.next_input then
            return self:emit(now,.12,"strafe","clear delayed double sweep",{direction=dir,duration=.22})
        end
        return nil,"clearing delayed double sweep"
    end
    if not ground and not spark and not nearby_shape and not timed_shot and not close_beam
        and not (hit and hit.entry and hit.entry<=.25) then
        local brace,reason=Front.guard_after_cut(self,obs,now,self.hunter_move,move)
        if reason then return brace,reason end
        if self.front and not body_eta and not fireball and not obs.beam_events and not obs.storm
            and not self.tackle_setup and not self.offset_cast then
            local i,why=Front.step(self,obs,now,self.hunter_move,move)
            if why then return i,why end
        end
        local input,note=Exchange.bridge(self,obs,now,move)
        if note then return input,note end
    end
    ctx.spark=spark
    return Flow.next
end

return M
