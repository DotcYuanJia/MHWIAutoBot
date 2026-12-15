-- Continue an active shoulder or offset sequence. Confirm that defense owns the current sample.
local Attention=require("orange.rey_target")
local Offset=require("orange.offset")
local Wing=require("orange.wing_intercept")
local Flow=require("orange.policy.flow")
local Rules=require("orange.policy.rules")
local number=Rules.number
local Rathalos=require("orange.policy.rathalos")
local distant_volley=Rathalos.distant_volley
local Hunter=require("orange.policy.hunter")
local charging,input_ready,offset_delay=Hunter.charging,Hunter.input_ready,Hunter.offset_delay
local Contact=require("orange.policy.contact")
local tackle_contact=Contact.tackle_contact
local M={}

function M.step(self,obs,now,ctx)
    local move,category,body_eta,close_beam=ctx.move,ctx.category,ctx.body_eta,ctx.close_beam
    local fireball,glide_contact,ground,hit=ctx.fireball,ctx.glide_contact,ctx.ground,ctx.hit
    local king,nearby_shape,reach,spark=ctx.king,ctx.nearby_shape,ctx.reach,ctx.spark
    local timed_shot,timeline=ctx.timed_shot,ctx.timeline
    local prep = self.tackle_setup
    if prep then
        local posture = self.hunter_move
        local started = posture == "cIdleToCharge" or charging[posture]
        local still_safe = self.charge_until and now < prep.deadline and move == prep.move
            and number(obs.health_ratio) and obs.health_ratio >= 0.50
            and number(obs.facing_bearing_deg) and math.abs(obs.facing_bearing_deg) <= 65
            and obs.distance <= 12
        local phase = tackle_contact(obs, move, nearby_shape)
        if still_safe and phase and (
            (phase == "windup" and (started or now < prep.ack))
            or (phase == "contact" and charging[posture] and not input_ready(obs, posture, "tackle"))) then
            return nil, "preparing shoulder tackle for wing hook"
        end
        self.tackle_setup = nil
        if not (still_safe and phase == "contact" and charging[posture]) then
            self.charge_until = nil
            if not nearby_shape then return self:emit(now, 0.07, "release", "tackle setup interrupted") end
        end
    end
    local cast = self.offset_cast
    if cast then
        local hunter = self.hunter_move
        if cast.wing and not (ground or spark or timed_shot or close_beam) then
            local key,note=Wing.tighten(self,obs,now,hunter,move,cast)
            if key then return key,note end
        end
        if not nearby_shape and not (ground or spark or timed_shot or close_beam) then
            local input,why=Offset.release_bite(self,obs,now,hunter,move,cast)
            if input then return input,why end
            input,why=Offset.correct_charge(self,obs,now,hunter,move,cast)
            if input then return input,why end
        end
        local winding = hunter == "cIdleToParryCharge" or hunter == "cParryCharge"
        local striking = hunter == "cParrySlash" or hunter == "cParrySlashForward"
        local blade_ready = striking and obs.hunter_motion_id == 476 and number(obs.hunter_action_frame)
            and obs.hunter_action_frame >= 24 and obs.hunter_action_frame < 57
        local fits=false
        if hit and hit.entry and hit.danger_set==cast.set and (cast.set==6 or cast.set==2 or cast.set==12
            or cast.uid==obs.target_unique_index and (cast.set==0 or cast.set==7 or cast.set==8 or cast.set==1 or cast.set==3)) then
            local to_blade=winding and math.max(0,cast.release-now)+.40 or
                striking and number(obs.hunter_action_frame) and math.max(0,24-obs.hunter_action_frame)/60
            if winding and obs.hunter_motion_id==338 and number(obs.hunter_action_frame) then
                to_blade=math.max(to_blade,math.max(0,72-obs.hunter_action_frame)/60+.40)
            end
            fits=to_blade and hit.entry+.045>=to_blade and hit.entry<=to_blade+.40
        end
        if Offset.same_cast(obs,move,cast) and now < cast.finish and (not nearby_shape or fits or (obs.body_attack_set == cast.set and blade_ready))
            and (winding or striking
            or (now < cast.ack and not nearby_shape)) then
            return nil, now < cast.release and "holding offset input" or "offset swing in progress"
        end
        self.offset_cast = nil
        if now < cast.release and not nearby_shape then
            return self:emit(now, 0.07, "release", "offset opportunity ended")
        end
    end
    if nearby_shape then
        category = (category == "area" and "area") or "swing"
        reach = math.huge
        move = move or "active monster hitbox"
    end
    if not nearby_shape and (obs.distance>40 or self.volley) then
        local step,why=distant_volley(self,obs,now,move)
        if why then return step,why end
    end
    if not (nearby_shape or body_eta or ground or spark or timed_shot or close_beam or fireball)
        and Wing.owns(self,obs,move) then
        local step,why=Wing.return_stance(self,obs,now,move,self.hunter_move)
        if why then return step,why end
        local key,note=Wing.route(self,obs,now,move,self.hunter_move,offset_delay(obs,self.hunter_move))
        if note then return key,note end
    end
    if not (nearby_shape or body_eta or ground or spark or timed_shot or close_beam or fireball)
        and obs.distance>=24 and glide_contact then
        local key,note=Wing.return_line(self,obs,now,self.hunter_move,move)
        if note then return key,note end
    end
    -- Own the wind-up while 474 is still available. A normal guard can
    -- turn the identical button chord into the much slower 338 branch.
    if self.config.input_backend=="gamepad" and Offset.body_tell(move,obs)
        and Offset.initiative(obs,move)
        and not (nearby_shape or body_eta or ground or spark or timed_shot or close_beam or fireball) then
        ctx.offset_checked=true
        local key,note=self:plan_offset(obs,now,move,false,true)
        if key then return key,note end
    end
    if not reach or obs.distance > reach or obs.mounted == true then return nil end
    if not obs.exchange and not fireball and not nearby_shape and not timed_shot and not close_beam and not king
        and category ~= "area" and obs.targeting_player == false then return nil end
    -- A narrowly aimed shot at the Palico can be punished from the far flank.
    if not fireball and not (timeline and timeline.phase) and (category == "beam" or category == "aim") and Attention.player(obs) == false
        and number(obs.head_facing_player_deg) and obs.head_facing_player_deg >= 65
        and number(obs.head_axis_offset) and obs.head_axis_offset > 7 then return nil end
    ctx.move,ctx.category=move,category
    return Flow.next
end

return M
