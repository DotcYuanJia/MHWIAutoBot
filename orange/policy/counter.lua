-- Hand safe windows back to offense, otherwise consider a counter or charge cancel.
local Attention=require("orange.rey_target")
local Rey=require("orange.rey")
local Pressure=require("orange.pressure")
local Exchange=require("orange.exchange")
local Duel=require("orange.duel")
local Sky=require("orange.sky_rail")
local Flow=require("orange.policy.flow")
local Rules=require("orange.policy.rules")
local number=Rules.number
local Hunter=require("orange.policy.hunter")
local slash_chain,charging,gs_window=Hunter.slash_chain,Hunter.charging,Hunter.gs_window
local input_ready,offset_neutral,shoulder_delay=Hunter.input_ready,Hunter.offset_neutral,Hunter.shoulder_delay
local guard_delay=Hunter.guard_delay
local Contact=require("orange.policy.contact")
local hook_lead,tackle_contact=Contact.hook_lead,Contact.tackle_contact
local M={}

function M.step(self,obs,now,ctx)
    local move,category,body_eta,close_beam=ctx.move,ctx.category,ctx.body_eta,ctx.close_beam
    local ground,hit,nearby_shape,spark=ctx.ground,ctx.hit,ctx.nearby_shape,ctx.spark
    local timed_shot,direction=ctx.timed_shot,ctx.direction
    local space=Pressure.route(self,obs,now,move,category,timed_shot,close_beam,nearby_shape,
        body_eta,ground,spark)
    if space=="press" then return end
    if Exchange.press(self,obs,now,move,timed_shot,close_beam,nearby_shape,body_eta,ground,spark) then return end
    local combo,note=self:combo_defense(obs,now,move,body_eta)
    if note then return combo,note end
    if not ctx.offset_checked then
        local offset,offset_reason=self:plan_offset(obs,now,move,nearby_shape)
        if offset then return offset,offset_reason end
    end
    if not timed_shot and not close_beam and not ground and not spark then
        local block,why=Duel.frontal(self,obs,now,self.hunter_move,move,hit,guard_delay(obs,self.hunter_move))
        if why then return block,why end
    end
    local hunter = self.hunter_move
    if close_beam and self.early_roll and self.early_roll.started==self.move_started then
        local elapsed=now-self.early_roll.at
        if (hunter or ""):match("^cDodge") then
            self.early_roll.ack=true
        elseif not self.early_roll.ack and not self.early_roll.retried and elapsed>=.18 and elapsed<=.43
            and move=="cRailgunShortRange" and obs.motion_bank_id==50 and obs.action_frame<=48
            and obs.drawn and (obs.stamina_ratio or 0)>.35 and
            ((slash_chain[hunter] and gs_window(obs,hunter,"dodge") and input_ready(obs,hunter,"dodge")
                and obs.cancel_pre_dodge==true)
            or (hunter=="cAttackToWalk" and obs.hunter_motion_id==341 and obs.move_action_enabled)) then
            self.early_roll.retried=true
            return self:emit(now,.17,"dodge","retry missed recovery roll before takeoff",{direction=direction})
        end
    end
    local exit_lead=close_beam and (shoulder_delay(obs,hunter) or Sky.leave_charge(self,obs,hunter,move))
    if close_beam and self.early_clear~=self.move_started and now>=self.next_evade
        and Rey.charge_exit(obs,move,exit_lead) then
        obs.tackle_lead_frames=exit_lead
        self.early_clear,self.charge_until,self.next_evade=self.move_started,nil,now+.6
        return self:emit(now,.18,"tackle","leave charge ahead of short railgun",{confirmed_charge=true})
    end
    if close_beam and obs.target_profile=="rey_dau" and move=="cRailgunShortRange"
        and obs.motion_bank_id==50 and (obs.motion_id==355 or obs.motion_id==356)
        and obs.action_frame<=36 and obs.drawn and self.early_clear~=self.move_started
        and now>=self.next_evade and (obs.stamina_ratio or 1)>.35
        and slash_chain[hunter] and gs_window(obs,hunter,"dodge") and input_ready(obs,hunter,"dodge")
        and obs.cancel_pre_dodge~=false then
        -- c72561: a Shift queued out of 20/237 f74 only started sheathing
        -- in 2/363 f40, blocking the roll at takeoff. Cancel before that.
        self.early_clear,self.next_evade=self.move_started,now+.65
        self.early_roll={started=self.move_started,at=now}
        self.charge_until=nil
        return self:emit(now,.24,"dodge","cancel slash for short railgun",{direction=direction})
    end
    -- de485c: first wing-hook preparatory frames preceded the 2/225,226
    -- body attack by about one second. A real charge reached tackle eligibility
    -- at about 0.70s in 3319f3. Too late, off-angle or low health: use defense.
    local lead = hook_lead[move]
    if not self.charge_until and not nearby_shape and self.tackle_tried_at ~= self.move_started
        and lead and obs.motion_bank_id == 50 and lead[obs.motion_id]
        and number(obs.action_frame) and obs.action_frame >= 0 and obs.action_frame <= 10
        and obs.weapon_type == 0 and obs.drawn == true and obs.move_action_enabled == true
        and offset_neutral[hunter] and obs.distance <= 11
        and number(obs.health_ratio) and obs.health_ratio >= 0.65
        and number(obs.stamina_ratio) and obs.stamina_ratio >= 0.25
        and number(obs.facing_bearing_deg) and math.abs(obs.facing_bearing_deg) <= 50 then
        self.tackle_tried_at = self.move_started
        self.tackle_setup = {move=move, ack=now+0.48, deadline=now+1.40}
        self.charge_until = self.tackle_setup.deadline
        return self:emit(now, 0.09, "charge", "prepare shoulder tackle for wing hook", {duration=1.50})
    end
    -- Tap-buffered strong/true charges can be active after LMB was lifted.
    -- A confirmed charge on a light claw is still a legal shoulder route.
    local live_charge = charging[hunter] and (shoulder_delay(obs,hunter) ~= nil or (self.charge_until and now < self.charge_until))
    local attack_angle = number(obs.body_attack_facing_deg) and obs.body_attack_facing_deg or obs.facing_bearing_deg
    if live_charge and obs.weapon_type == 0 and obs.drawn == true
        and number(obs.health_ratio) and obs.health_ratio >= 0.50
        and number(attack_angle) and math.abs(attack_angle) <= 65 and obs.distance <= 12 then
        local phase, budget = tackle_contact(obs, move, nearby_shape)
        if phase == "windup" then
            -- 0c9c62 at 608.77: the tap that entered StrongCharge
            -- had already ended. Doing nothing released the blade at
            -- 609.45, leaving no shoulder window at hook contact.
            if not self.charge_until and obs.target_profile=="rey_dau" and obs.target_found
                and obs.target_unique_index and Attention.player(obs)==true and not nearby_shape
                and obs.motion_bank_id==50 and lead and lead[obs.motion_id]
                and self.tackle_tried_at~=self.move_started and (obs.action_frame or 99)<=37
                and obs.max_charge~=true and (obs.charge_level or 0)<3
                and (obs.stamina_ratio or 0)>=.25 and (obs.health_ratio or 0)>=.60 then
                local hold=math.min(1.42,(86-obs.action_frame)/60)
                self.tackle_tried_at=self.move_started
                self.tackle_setup={move=move,ack=now+.20,deadline=now+hold}
                self.charge_action,self.charge_until=hunter,now+hold
                return self:emit(now,.09,"charge","sustain charge for incoming hook",
                    {duration=hold+.05,sustain=true})
            end
            return nil,"watch charge for physical contact"
        end
        if phase == "contact" then
            local delay = shoulder_delay(obs,hunter)
            if delay and delay <= (budget or 30) then
                local prior = self.shoulder_request
                if prior and prior.started == self.move_started and now < prior.at + .24 then
                    return nil, "waiting for shoulder input response"
                end
                if prior and prior.started == self.move_started and prior.retry then
                    self.charge_until = nil
                else
                    self.shoulder_request = {started=self.move_started, at=now, retry=prior~=nil and prior.started==self.move_started}
                    self.charge_until = nil
                    self.evaded, self.next_evade = true, now + 0.48
                    obs.tackle_lead_frames = delay
                    return self:emit(now, 0.22, "tackle", "interrupt great sword charge for " .. move,
                        {confirmed_charge=true})
                end
            elseif hunter=="cCharge" and obs.hunter_motion_bank_id==20 and obs.hunter_motion_id==212
                and number(obs.hunter_action_frame) and obs.hunter_action_frame<8 and not nearby_shape then
                return nil, "waiting for tackle cancel"
            end
        end
    end
    ctx.space,ctx.hunter=space,hunter
    return Flow.next
end

return M
