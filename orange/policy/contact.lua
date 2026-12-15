-- Contact tracking and the guard, tackle and offset windows of a committed action.
local GSDefense=require("orange.gs_defense")
local Attention=require("orange.rey_target")
local GSPlan=require("orange.gs_planner")
local Stow=require("orange.stow")
local Offset=require("orange.offset")
local HitPolicy=require("orange.hit_policy")
local Duel=require("orange.duel")
local Wing=require("orange.wing_intercept")
local Rules=require("orange.policy.rules")
local number,draw_directions=Rules.number,Rules.draw_directions
local Rathalos=require("orange.policy.rathalos")
local rathalos_names,fire_window=Rathalos.rathalos_names,Rathalos.fire_window
local Hunter=require("orange.policy.hunter")
local charging,offset_delay,guard_delay=Hunter.charging,Hunter.offset_delay,Hunter.guard_delay
local M={}

function M:body_threat(obs, now)
    local hit=HitPolicy.read(obs,now)
    local urgent,eta=HitPolicy.threat(hit)
    if urgent~=nil then
        local key=table.concat({hit.uid,hit.danger_activation,hit.danger_set},"/")
        if self.body_key~=key then self.body_reacted=nil end
        self.body_key,self.body_sample=key,nil
        return urgent,eta
    end
    local distance = obs.body_attack_distance
    local at=obs.body_attack_at or now
    if not (number(obs.body_attack_shapes) and obs.body_attack_shapes > 0 and number(distance))
        or not number(at) or now-at>.12 or now<at then
        self.body_sample, self.body_reacted = nil, nil
        return false
    end
    local before = self.body_sample
    local shape=table.concat({tostring(obs.target_unique_index),tostring(obs.body_attack_resource),
        tostring(obs.body_attack_set),tostring(obs.body_attack_index),tostring(obs.body_attack_activation),
        tostring(obs.body_attack_shape)},"/")
    local usable=not obs.body_attack_ambiguous and (not obs.body_attack_at
        or (obs.body_attack_index~=nil and obs.body_attack_activation~=nil and obs.body_attack_resource~=nil))
    local predicted = distance
    local seconds_to_body
    local fast_glide = obs.body_attack_set == 7 and (obs.target_profile == "rey_dau"
        or type(obs.action_name) == "string" and obs.action_name:match("^app%.Em0156_00Action[%.%+]") ~= nil)
    if usable and before and before.shape==shape and at==before.at then
        return before.danger,before.eta and math.max(0,before.eta-(now-at))
    end
    if usable and before and before.shape == shape and at > before.at and at - before.at < 0.3 then
        local closing = math.max(0, math.min(fast_glide and 32 or 20, (before.distance - distance) / (at - before.at)))
        if closing >= 3 then seconds_to_body = math.max(0, distance - 0.5) / closing end
        -- 24ae01: set 7 closed from 7.5 to 5.4 to 0.4 m in 0.38s.
        -- A fixed 4.5m cutoff threw away the first useful approach sample.
        predicted = distance - closing * (fast_glide and 0.25 or 0.18)
    else
        self.body_reacted = nil
    end
    local danger=distance < (fast_glide and 7.5 or 4.5) and predicted < (fast_glide and 2.4 or 2)
    self.body_sample=usable and {at=at,shape=shape,distance=distance,danger=danger,eta=seconds_to_body} or nil
    return danger,seconds_to_body and math.max(0,seconds_to_body-(now-at))
end

local sweep_leaf = {
    cSlashLeftDouble = 86, cToSlashRightDoubleSecond = 86,
    cSlashRightDouble = 87, cToSlashLeftDoubleSecond = 87,
}

function M:plan_offset(obs, now, move, nearby, first)
    -- The controller plans both wings from a single activation. Never
    -- let the older fixed-delay input bypass a rejected intercept.
    if Wing.selected(self,obs,move) then return end
    local leaf = sweep_leaf[move]
    if Duel.after_parry(self,obs,now,move) then return end
    local pad=self.config.input_backend=="gamepad" and obs.target_profile=="rey_dau"
    -- A movement transition can appear for one observation after a
    -- primary tap. Y+B on that frame became a normal draw, not 474.
    if pad and self.order_pending and self.order_pending.action=="attack"
        and now>=self.order_pending.at and now-self.order_pending.at<.18 then return end
    if obs.quest_asset_id=="650002" and not leaf and not first then return end
    if obs.quest_asset_id=="650002" and pad and not Attention.assigned(obs) then return end
    local delay = offset_delay(obs, self.hunter_move)
    if pad and not delay and (self.hunter_move=="cAimWalk" or first and self.hunter_move=="cAimWalkStop"
        and obs.aim_type==3) and obs.hunter_motion_bank_id==21
        and obs.focus_active and obs.move_action_enabled and obs.gs_flags and not obs.gs_flags.guard_locked then
        delay=.06
    end
    local initiative=first==true
    if pad and Offset.body_tell(move,obs) and Attention.assigned(obs) then
        local id=obs.hunter_motion_id
        local bit=GSPlan.measured(obs,"offset")
        local h=self.hunter_move or ""
        if not Offset.clear_for_body(self,obs,now) or obs.guard_active or h:match("^cGuard")
            or obs.hunter_motion_bank_id==20 and (id==338 or id==345 or id==346)
            or ((obs.gs_clock or {}).frozen or 0)>.07
            or (Hunter.slash_chain[h] or GSPlan.roll(h,id)) and bit and not (bit.pre or bit.open) then return end
    elseif initiative then
        return
    end
    if pad and not nearby and self.offset_tried_at~=self.move_started and not self.offset_cast then
        local hold,set,lead,follow=Offset.intercept(self,obs,now,move,delay,initiative)
        if hold then
            self.offset_tried_at=self.move_started
            self.offset_cast={move=move,follow=follow,windup=obs.motion_id,bank=obs.motion_bank_id,
                ack=now+delay+.38,release=now+hold,finish=now+hold+1.02,set=set,
                uid=obs.target_unique_index,owner=obs.target_object_address}
            Offset.begin(self,obs,now,move,hold,set,lead)
            obs.duel={choice="intercept",set=set,hold=hold,lead=lead}
            return self:emit(now,.08,"offset","meet advancing body with rising slash",{duration=hold})
        end
    end
    if nearby or self.offset_tried_at == self.move_started or self.charge_until
        or obs.weapon_type ~= 0 or obs.drawn ~= true or obs.distance > 11
        or not number(obs.health_ratio) or obs.health_ratio < (initiative and .53 or .60)
        or not number(obs.stamina_ratio) or obs.stamina_ratio < 0.25
        or not number(obs.facing_bearing_deg) or math.abs(obs.facing_bearing_deg) > 52
        or not number(obs.aim_distance) or obs.aim_distance > 8 then return nil end
    local frame = obs.action_frame
    if not number(frame) then return nil end
    if not delay or delay > 0.53 then return nil end
    local guarded=(self.hunter_move=="cGuardReaction_Tech" and obs.hunter_motion_id==129
        or self.hunter_move=="cGuardReaction_TechMiddle" and obs.hunter_motion_id==131
        or (self.hunter_move=="cAttackToWalk" or self.hunter_move=="cAttackToWalkLater")
            and obs.hunter_motion_id==346 and self.post_tech and now-self.post_tech<1.6)
        and obs.hunter_motion_bank_id==20
    -- e67c96 L4003/L7955. Even after the first recovery step, 346
    -- still chose parry-charge 338 (f72), not the f30 release on 474.
    if guarded and (not leaf or self.hunter_move~="cGuardReaction_Tech") then
        obs.offset_declined={source=obs.hunter_motion_id,charge=338,earliest=delay*60+96}
        return
    end
    if not leaf then
        local hold,set,lead=Offset.short_tell(obs,move,delay,initiative)
        if not hold then return end
        if set==6 and self.hunter_move=="cVerticalSlash" and obs.hunter_motion_bank_id==20
            and obs.hunter_motion_id==213 and (obs.hunter_action_frame or 0)>=39 and obs.exchange
            and obs.distance<=5 and math.abs(obs.facing_bearing_deg)<=42 then
            -- Actual 476 frames 20.7 and 21.3 just before two hook
            -- contacts. Start the arc 4f sooner, preserving the f30
            -- release plus input allowance on the preceding 474.
            local old=hold
            hold=math.min(old,math.max(Offset.charge_floor(obs,delay),delay+.57,old-4/60))
            obs.exchange.arc_lead=(old-hold)*60
        end
        self.offset_tried_at=self.move_started
        self.offset_cast={move=move,windup=obs.motion_id,bank=obs.motion_bank_id,
            ack=now+delay+.38,release=now+hold,finish=now+hold+1.02,set=set,
            uid=obs.target_unique_index,owner=obs.target_object_address}
        Offset.begin(self,obs,now,move,hold,set,lead)
        return self:emit(now,.09,"offset","offset incoming "..move,{duration=hold})
    end
    -- Only request 2's physical double sweep. Its leaf is active at frames
    -- 44–121, with near passes observed at 68–116. In de485c the preceding
    -- tree (179/180) ended around frame 38. Never reinterpret other bank IDs.
    local remaining
    if obs.motion_bank_id == 50 and obs.motion_id == leaf + 93 and frame <= 39 then
        remaining = 38 - frame
    elseif obs.motion_bank_id == 2 and obs.motion_id == leaf and frame <= 18 then
        remaining = -frame
    else
        return nil
    end
    local from_guard=self.hunter_move=="cGuardReaction_Tech" and obs.hunter_motion_bank_id==20
        and obs.hunter_motion_id==129
    local contact = (delay + (from_guard and 1.65 or 1.267))*60
    if from_guard and contact>remaining+80 then
        obs.offset_declined={source=129,charge=338,earliest=contact,target=remaining+80}
        return nil
    end
    if contact < remaining + 60 or contact > remaining + 115 then return nil end
    self.offset_tried_at = self.move_started
    local hold = pad and Offset.sweep_hold(obs,move,delay,remaining) or 0.90 + delay
    self.offset_cast = {move=move, ack=now+delay+0.38, release=now+hold, finish=now+hold+1.02,set=2}
    Offset.begin(self,obs,now,move,hold,2,remaining+85)
    return self:emit(now, 0.09, "offset", "offset approaching double wing sweep", {duration=hold})
end

local hook_lead = {
    cHook = {[261]=true, [262]=true},
    cHookLeftWing = {[263]=true, [264]=true},
    cHookRightWing = {[265]=true, [266]=true},
}

function M:protect_combo(o,now,left,set,source,move)
    if self.offset_cast or self.tackle_setup or not o.gs_flags or not o.gs_tracks then return end
    local h=self.hunter_move
    local old=self.route_pending
    if old and (old.uid~=o.target_unique_index or now<old.at or now>old.expires
        or old.source~=source or old.move~=move or old.set~=set) then old=nil;self.route_pending=nil end
    -- An RT buffered into the tail of 213 or 237 may still need more
    -- than .18 s. Let it reach the observed guard animation. A fresh
    -- hit or another action owns the next decision as usual.
    if old and old.route=="guard" and old.wait and now<=old.wait and now<(self.guard_until or 0)
        and not o.guard_active and not o.just_guard_action and not (o.damage_action or o.prone)
        and self.expected_defense and self.expected_defense.action=="guard" then
        return nil,"await buffered guard until the physical cancel opens"
    end
    local route,start=GSPlan.decide(o,h,left,set,source)
    if not route then return end
    if old then
        if old.route=="step" then
            if h=="cAttackToWalk" or h=="cAttackToWalkLater" then
                self.route_pending=nil
                if route~="guard" and left>=9 then return nil,"confirm recovery before timed guard" end
            elseif now-old.at<.13 and left>=7 then return nil,"await recovery step" end
        elseif now-old.at<.18 and route~="covered" and route~="holding" then
            return nil,"await defensive action"
        end
    end
    if route=="covered" or route=="holding" or route=="evading" then
        return nil,"preserve active protection"
    end
    if route=="reserve" then return nil,"keep defensive cancel available" end
    if route=="prepare" then
        if charging[h] and not self.charge_until and (o.charge_level or 0)<3 and not o.max_charge
            and self.armor_hold~=self.hunter_since then
            self.armor_hold=self.hunter_since
            self.charge_until,self.charge_action=now+left/60+.08,h
            return self:emit(now,.06,"charge","hold for timed shoulder",{duration=left/60+.12,sustain=true})
        end
        if self.charge_until then return nil,"keep charge until shoulder" end
        return
    end
    if route=="roll" then
        local lock=Stow.lock(o,h)
        if lock and source=="body" and lock>0 and left>=start and left<=start+8
            and now>=self.next_evade and not (o.ground_escape or o.storm or o.beam_risk or o.rail_escape)
            and (self.guard_until or 0)<=now then
            local hit=o.hit_forecast
            local bit=GSPlan.measured(o,"dodge")
            local line=hit and hit.entry and hit.source=="active" and hit.uid==o.target_unique_index
                and hit.at==o.body_attack_at and hit.danger_set==set and HitPolicy.route(hit,"roll")
            if line and line.clear and line.sector and bit and bit.index==3 and (bit.pre or bit.open) then
                self.evaded,self.next_evade=true,now+lock+.52
                o.combo_defense={route="roll",from=h,lead=left,start=start,request=set,source=source}
                return self:emit(now,.12,"dodge","buffer roll from measured sheathing motion",
                    {direction=draw_directions[line.sector+1],duration=.14})
            end
        end
        -- Do not throw away the only usable pre-roll on a strong cut.
        -- On 0f370c L6337 the solver chose roll at 20/237 f60.75 but
        -- fell through to a strafe. The next sample already had 4f left.
        if source=="body" and o.exchange and h=="cStrongVerticalSlash" and o.hunter_motion_id==237
            and (set==6 or set==3 or set==1 or set==12) and (o.hunter_action_frame or 0)>=60
            and (o.hunter_action_frame or 99)<70 and left>=start-1 and left<=start+7
            and now>=self.next_evade and not (o.ground_escape or o.storm or o.beam_risk)
            and not (self.guard_until and now<self.guard_until) then
            local q=o.hit_forecast
            local dir=q and HitPolicy.route(q,"roll") and q.roll.sector and draw_directions[q.roll.sector+1] or self.side
            self.evaded,self.next_evade,self.charge_until=true,now+.54,nil
            o.combo_defense={route="roll",from=h,lead=left,start=start,request=set,source=source}
            return self:emit(now,.126,"dodge","buffer roll on last strong cancel",{direction=dir,duration=.14})
        end
        return
    end
    if route=="step" and (old or o.ground_escape or source=="field") then return end
    if self.guard_until and now<self.guard_until and not (h=="cGuardEnd" or h=="cGuardReaction_Tech") then return end
    if self.expected_defense and now-self.expected_defense.at<.14 then return end
    self.route_pending={at=now,uid=o.target_unique_index,move=move,set=set,source=source,
        route=route,expires=now+math.min(.69,math.max(.19,start/60+.10))}
    o.combo_defense={route=route,from=h,lead=left,start=start,request=set,source=source}
    if route=="step" then
        return self:emit(now,.055,"approach","step into verified guard recovery",{duration=.14})
    end
    if source=="roar" then self.roar_answer,self.roar_input_at=route=="guard" and "guard" or "tackle",now end
    self.charge_until=nil
    self.evaded,self.next_evade=true,now+.33
    if route=="guard" then
        local hold=math.min(1.22,math.max(.34,left/60+.22))
        self.route_pending.wait=math.min(self.route_pending.expires,now+left/60+.045)
        self.guard_until=now+hold
        o.guard_contact_eta=left/60
        return self:emit(now,.09,"guard","guard at combo contact",{duration=hold+.045,combo_source=source})
    end
    local key={duration=.11,combo_source=source}
    if route=="charge" then key.confirmed_charge=true else key.tackle_source=route end
    o.tackle_lead_frames=start
    return self:emit(now,.13,"tackle","shoulder at combo contact",key)
end

function M:combo_defense(o,now,move,eta)
    if o.target_profile~="rey_dau" or self.charge_until or self.offset_cast then return end
    local left,light,set=GSDefense.contact(o,move,eta)
    local h=self.hunter_move
    if not left or not h then self.combo_request=nil;return end
    local prior=self.combo_request
    if prior and (prior.uid~=o.target_unique_index or prior.move~=self.move_started
        or now-prior.at>.38 or prior.set~=set) then prior=nil; self.combo_request=nil end
    if prior and prior.route~="step" then
        if h=="cTackle" or o.guard_active or h:match("^cGuard") then
            o.combo_ack=prior.route
        end
        if now-prior.at<.22 then return nil,"await combo defense" end
        return
    end
    local delay=guard_delay(o,h)
    local route,start=GSDefense.choose(o,h,left,light,delay)
    if prior and prior.route=="step" and route~="guard" then
        if left>9 and now-prior.at<.20 then return nil,"await guardable recovery" end
        return
    end
    if not route then return end
    if self.evaded and (h=="cTackle" or h:match("^cAttackToWalk")) and now<self.next_evade then return end
    self.combo_request={uid=o.target_unique_index,at=now,set=set,move=self.move_started,route=route}
    o.combo_defense={route=route,from=h,lead=left,start=start,request=set}
    if route=="step" then
        return self:emit(now,.07,"approach","step out of swing for guard",{duration=.11})
    end
    self.evaded,self.next_evade=true,now+.42
    if route=="guard" then
        local hold=math.min(.88,left/60+.23)
        self.guard_until=now+hold
        return self:emit(now,.10,"guard","buffer guard during combo",{duration=hold+.06})
    end
    return self:emit(now,.17,"tackle","shoulder from combo recovery",
        {tackle_source=route,duration=.09})
end

local function close_set(obs, max_gap, a, b)
    return number(obs.body_attack_shapes) and obs.body_attack_shapes>0 and number(obs.body_attack_distance)
        and obs.body_attack_distance<=max_gap and (obs.body_attack_set==a or (b~=nil and obs.body_attack_set==b))
end

local rath_guard_sets = {[0]=true,[1]=true,[2]=true,[5]=true,[6]=true,[8]=true,[9]=true,[10]=true,
    [13]=true,[15]=true,[20]=true,[21]=true}
local rey_guard_sets = {[0]=true,[1]=true,[2]=true,[6]=true,[7]=true,[8]=true,[12]=true}
local function body_guard_set(obs)
    if obs.target_anatomy=="rathalos" then return rath_guard_sets[obs.body_attack_set] end
    if obs.target_profile=="rey_dau" or (type(obs.action_name)=="string" and obs.action_name:match("^app%.Em0156_00Action[%.%+]")) then
        return rey_guard_sets[obs.body_attack_set]
    end
end

local function tackle_contact(obs, move, nearby)
    local bank, id, frame = obs.motion_bank_id, obs.motion_id, obs.action_frame
    if not number(frame) then return nil end
    if type(move) == "string" and move:match("^generic%.") and type(obs.action_name) == "string"
        and obs.action_name:match("^app%.Em0002_00Action[%.%+]") then
        -- e04d54 151.51s: set 20 was already 4.7m away while the true charge
        -- was on 20/326 frame 91. Set 15 followed and damaged the hunter.
        if bank==2 and id==211 and move=="generic.cKickFly" and frame<=78 and close_set(obs,5.3,15,20) then
            return "contact", math.max(6,(frame<44 and 42 or 84)-frame)
        end
        if bank==2 and id==191 and move=="generic.cBiteFly" and frame<=24 and close_set(obs,4.8,6) then
            return "contact", math.max(5,27-frame)
        end
        if bank==2 and (id==277 or id==292) and move:find("MultiBite",1,true) and frame<=11
            and close_set(obs,4,13,21) then return "contact", math.max(5,13-frame) end
        local light = move == "generic.cBite" or move == "generic.cScratchFly" or move:find("ForwardShortKick",1,true)
        if not light then return nil end
        if bank == 50 and not nearby and fire_window(obs,move) then return "windup" end
        if bank ~= 2 or not rathalos_names[id] or not move:find(rathalos_names[id],1,true) then return nil end
        local req = obs.body_attack_set
        if id == 1 and (not nearby or req == 0 or req == 1) and frame <= 22 then return "contact" end
        if id == 141 and (not nearby or req == 5) and frame <= 22 then return "contact" end
        if (id == 108 or id == 115 or id == 139 or id == 140) and (not nearby or req == 8) then
            if (id == 108 or id == 115) and frame < 6 and not nearby then return "windup" end
            if frame <= ((id == 108 or id == 115) and 27 or 10) then return "contact" end
        end
        return nil
    end
    local hook = move == "cHook" or move == "cHookLeftWing" or move == "cHookRightWing"
    if bank == 50 and (hook or sweep_leaf[move]) and not nearby then return "windup" end
    if bank ~= 2 then return nil end
    -- Rey Dau bite request 12 is a light physical hit (9, guard power 15).
    -- Its timed ground discharge is a separate threat and never selects this route.
    if move=="cTurningBite" and (id==128 or id==129) and frame<=26 and close_set(obs,4.6,12) then
        return "contact", math.max(5,26-frame)
    end
    -- Request 6: left/right wing hook (20–44), hit sampled near 30.
    if hook and (id == 225 or id == 226) then
        if nearby and obs.body_attack_set ~= 6 then return nil end
        if frame < 11 and not nearby then return "windup" end
        if frame <= 34 then return "contact" end
    end
    -- Request 2 sweeps have a broad active phase. Prefer observed proximity
    -- or the portion where real close contacts occurred. Neither covers shells.
    if sweep_leaf[move] == id then
        if nearby and obs.body_attack_set ~= 2 then return nil end
        if frame < 57 and not nearby then return "windup" end
        if (nearby and frame >= 44 and frame <= 121) or (frame >= 57 and frame <= 103) then return "contact" end
    end
end

M.sweep_leaf=sweep_leaf
M.hook_lead=hook_lead
M.body_guard_set=body_guard_set
M.tackle_contact=tackle_contact
return M
