-- Roar timing and interrupt handling.
local Rules=require("orange.policy.rules")
local number=Rules.number
local Hunter=require("orange.policy.hunter")
local slash_chain,charging,finishing_swing=Hunter.slash_chain,Hunter.charging,Hunter.finishing_swing
local gs_window,input_ready,offset_neutral=Hunter.gs_window,Hunter.input_ready,Hunter.offset_neutral
local shoulder_delay=Hunter.shoulder_delay
local M={}

-- Bank 4 voice shells last 0.15 s. The animation number is shared across
-- species, but the release frame differs. The bank 50 lead-in is only for
-- positioning and buffering a charge. Final timing uses the actual leaf.
local function roar_lead(obs, move)
    local bank, id, frame = obs.motion_bank_id, obs.motion_id, obs.action_frame
    if not number(frame) then return end
    if obs.target_anatomy == "rathalos" then
        if move == "generic.cRoarDiscover" then
            if bank == 50 and (id == 140 or id == 141) then return 115 - frame end
            if bank == 4 and id == 1 then return 35 - frame end
        elseif move == "generic.cRoarDiscoverFly" then
            if bank == 50 and (id == 145 or id == 146) then return 85 - frame end
            if bank == 4 and id == 101 then return 20 - frame end
        end
    elseif bank == 4 then
        if move == "cRoar" and id == 1 then return 119 - frame end
        if move == "cRoarFly" and id == 101 then return 87 - frame end
    end
end

local function frame_ready(obs, hunter, route)
    local w = gs_window(obs, hunter, route)
    if w and number(obs.hunter_action_frame) then
        return input_ready(obs, hunter, route) and obs.hunter_action_frame + 7 >= w[2]
    end
    return not finishing_swing(hunter) and not slash_chain[hunter] and obs.move_action_enabled ~= false
end

function M:answer_roar(obs, now, move)
    local left = roar_lead(obs, move)
    if not left or left < -10 or obs.distance > 24 or obs.mounted or obs.weapon_type ~= 0 then
        self.roar_answer, self.roar_input_at, self.roar_retried, self.roar_prepared = nil, nil, nil, nil
        return
    end
    obs.roar_frames_left = left
    local hunter = self.hunter_move
    if self.roar_answer then
        obs.roar_response = self.roar_answer
        if self.roar_answer=="tackle" and charging[hunter] and not self.roar_retried
            and self.roar_input_at and now-self.roar_input_at>=.13 then
            local delay = shoulder_delay(obs,hunter)
            if delay and left >= delay and left <= 12 then
                self.roar_retried = true
                return self:emit(now,.1,"tackle","retry unacknowledged roar tackle",{confirmed_charge=true})
            end
        end
        return nil, "hold through roar"
    end
    if left < -2 then return nil, "roar still active" end
    if obs.target_profile=="rey_dau" then
        local key,why=self:protect_combo(obs,now,left,4,"roar",move)
        if why then return key,why end
    end
    local face = obs.facing_bearing_deg
    local aimed = number(face) and math.abs(face) <= 54
    -- 727f67 at 104.8 s: the monster pivot swept through the hunter
    -- from +1.10 m to behind them during an otherwise timely guard.
    local under=obs.target_profile=="rey_dau" and obs.distance<=5.5
        and (obs.head_age or 1)<=.16 and math.abs(obs.head_facing_bearing_deg or 0)>=78
    if under and obs.distance<2.5 then aimed=false end
    local stamina = not number(obs.stamina_ratio) or obs.stamina_ratio > .18
    -- Hold an existing charge through the tell. Tackle requires the actual
    -- charge action, not just a queued LMB or the preceding swing's level.
    if charging[hunter] then
        local delay = shoulder_delay(obs,hunter)
        if delay and left <= math.max(18,delay+3) and left >= delay-1 then
            self.roar_answer, self.charge_until, self.roar_input_at = "tackle", nil, now
            obs.tackle_lead_frames = delay
            return self:emit(now, .22, "tackle", "shoulder through roar", {confirmed_charge=true})
        end
        if not self.charge_until and left > 18 then
            local hold = math.min(2.2, left / 60 + .12)
            self.charge_until, self.charge_action = now + hold, hunter
            return self:emit(now, .08, "charge", "sustain charge for roar", {duration=hold+.08,sustain=true})
        end
        return nil, "waiting for roar tackle"
    end
    local guard = gs_window(obs,hunter,"guard")
    local queue_guard = guard and number(obs.hunter_action_frame) and input_ready(obs,hunter,"guard")
        and obs.hunter_action_frame < guard[2] and left >= guard[2]-obs.hunter_action_frame
        and left <= guard[2]-obs.hunter_action_frame+8
    if queue_guard and aimed and stamina then
        self.roar_answer, self.charge_until = "guard", nil
        return self:emit(now,.18,"guard","buffer roar guard through swing recovery",
            {duration=left/60+.25})
    end
    if obs.gs_flags and obs.hunter_motion_bank_id==20 and obs.hunter_motion_id==248
        and (hunter=="cSpiritVerticalSlash" or hunter=="cSpiritVerticalSlash2")
        and number(obs.hunter_action_frame) and stamina and input_ready(obs,hunter,"dodge") then
        local pending=167-obs.hunter_action_frame
        if pending>2 and left>=pending-2 and left<=pending+7 then
            self.roar_answer,self.charge_until="dodge",nil
            return self:emit(now,.13,"dodge","buffer true-slash roll before roar",{direction=self.side})
        end
    end
    if left > 17 then
        if self.charge_until then return nil, "waiting for queued roar charge" end
        -- 4ab79d 224.12/529.25: a true charge starting with 117
        -- roar frames left reached only 20/326 f95-96 at impact.
        -- Recover the blade and face the roar instead. Hold an existing
        -- charge through its real shoulder window in the branch above.
        if obs.target_profile=="rey_dau" and hunter=="cStrongVerticalSlash"
            and obs.hunter_motion_id==237 and obs.hunter_motion_bank_id==20
            and number(obs.hunter_action_frame) then
            if obs.hunter_action_frame>=81 and now>=self.next_input and left>=24
                and number(obs.bearing_deg) and math.abs(obs.bearing_deg)<=38 then
                return self:emit(now,.14,"approach","recover strong slash to face roar",{duration=.12})
            end
            return nil,"reserve strong slash recovery for roar"
        end
        -- Queue a stronger charge only when its own shoulder route will
        -- open in time. 326 still had no shoulder at f30 in e04d54.
        local route = hunter == "cVerticalSlash" and "strong" or hunter == "cStrongVerticalSlash" and "spirit"
        if route and left >= (route == "strong" and 55 or 110) and gs_window(obs,hunter,route)
            and input_ready(obs,hunter,route) and obs.distance <= 10 then
            local hold = left / 60 + .15
            self.charge_until = now + hold
            self.charge_action = route == "strong" and "cStrongCharge" or "cSpiritCharge"
            return self:emit(now, .1, "charge", "buffer charge for roar tackle", {duration=hold+.08})
        end
        if (not aimed or under) and left>=61 and left<=110 and obs.drawn==true and offset_neutral[hunter]
            and obs.move_action_enabled==true and number(obs.health_ratio) and obs.health_ratio>=.55
            and not self.roar_prepared and not self.charge_until and obs.distance<=14 then
            -- 3319f3: idle -> cCharge -> cTackle in .783s. Avoid turning a
            -- drawn blade across the roar once its release is imminent.
            local hold = left/60+.15
            self.roar_prepared, self.charge_until, self.charge_action = true, now+hold, "cCharge"
            return self:emit(now,.10,"charge","prepare shoulder for off-angle roar",{duration=hold+.08})
        end
        if now >= self.next_input and not charging[hunter] and not finishing_swing(hunter)
            and not slash_chain[hunter] and obs.move_action_enabled ~= false and number(obs.bearing_deg) then
            if math.abs(obs.bearing_deg) > 26 and not aimed then
                return self:emit(now,.09,"turn","face roar source",{degrees=math.max(-65,math.min(65,obs.bearing_deg))})
            end
            if obs.distance > 8 or not aimed then
                return self:emit(now,.11,"approach","line up roar defense",{duration=.14})
            end
        end
        return nil, "reserve roar response"
    end
    if left > 11 then return nil, "time the roar guard" end
    self.charge_until = nil
    if aimed and stamina and frame_ready(obs,hunter,"guard") then
        self.roar_answer = "guard"
        return self:emit(now,.20,"guard","time guard against roar",{duration=.43})
    end
    if left <= 6 and stamina and frame_ready(obs,hunter,"dodge") then
        self.roar_answer = "dodge"
        return self:emit(now,.17,"dodge","roll through unguardable roar window",{direction=self.side})
    end
    return nil, "waiting for roar cancel"
end

return M
