-- Normal Slinger Flash Pods against Rathalos or the designated Rey Dau. The game owns
-- loading, ammo consumption and the monster's response to a flash.
local Flash = {}
Flash.__index = Flash

local function symbol(t,key)
    return sdk.find_type_definition(t):get_field(key):get_data(nil)
end

local function read_ammo()
    local manager=sdk.get_managed_singleton("app.PlayerManager")
    local player=manager and manager:call("getMasterPlayer")
    local hunter=player and player:call("get_Character")
    local slinger=hunter and hunter:call("get_SlingerAmmo")
    if not slinger then return nil end
    local id=symbol("app.ItemDef.ID","ITEM_0014")
    local num=sdk.find_type_definition("app.ItemUtil"):get_method("getItemNum(app.ItemDef.ID, app.ItemUtil.STOCK_TYPE)")
    return {type=slinger:call("get_AmmoType"),loaded=slinger:call("get_AmmoNum"),
        pouch=num:call(nil,id,symbol("app.ItemUtil.STOCK_TYPE","POUCH")),
        flash=symbol("app.HunterDef.SLINGER_AMMO_TYPE","FLASH"), item=id}
end

local function equip(id)
    local player=sdk.get_managed_singleton("app.PlayerManager"):call("getMasterPlayer")
    local hunter=player and player:call("get_Character")
    if not hunter or hunter:call("canUseItem(app.ItemDef.ID)",id)~=true then return false end
    local gui=sdk.get_managed_singleton("app.GUIManager")
    if not gui then return false end
    gui:call("requestUseItem(app.ItemDef.ID)",id)
    return true
end

local function finite(v)
    return type(v)=="number" and v==v and math.abs(v)<math.huge
end

function Flash.new(goal, source)
    return setmetatable({goal=goal, source=source or {read=read_ammo,equip=equip},
        next_sample=0,next_input=0,next_shot=0,attempts=0,verified=0},Flash)
end

-- Only the on-foot Xbox pilot selects offensive flash windows for 600100.
-- Never hold aim through a physical contact or the end of beam tracking.
local function nearby_current(o,now)
    if not o.ground_events then return false end
    if not o.player_position or o.ground_uid~=o.target_unique_index or o.ground_sensor_error then return true end
    local p=o.player_position
    for _,e in ipairs(o.ground_events) do
        if not (e.at and e.x and e.z and e.radius) then return true end
        if e.at>now-.32 and e.at<now+1.06 and (p.x-e.x)^2+(p.z-e.z)^2<(e.radius+2.9)^2 then
            return true
        end
    end
    return false
end
local function king_window(o,now)
    local m=(o.action_name or ""):match("([%w_]+)$")
    local h=(o.hunter_action_name or ""):match("([%w_]+)$")
    if h and (h:find("^cEscapeDodge") or h:find("^cDownFace") or h:find("^cDamage") or h=="cDodge"
        or h:find("^cPorter") or h:find("^cWpMoveOff") or h:find("^cWpDodgeOff")
        or h:find("^cLandSmash") or h:find("^cSmash") or h:find("^cUseItem")) then return end
    local i,b,f=o.motion_id,o.motion_bank_id,o.action_frame
    if not i or not f or o.drawn~=false or o.ground_escape or o.storm or o.beam_risk
        or o.rail_escape or o.rey_spark_frame or nearby_current(o,now) or o.gs_sensor_error
        or o.body_attack_read_error or (o.body_attack_shapes or 0)>0
        or o.hit_forecast and (o.hit_forecast.entry or o.hit_forecast.eta)
        or o.enemy_intent and (o.enemy_intent.change_requested or o.enemy_intent.end_requested)
        then return end
    if m=="cRailgunFly" or m=="cTakeOffDash" or m=="cTakeOff" or m=="cFly"
        or m=="cFlyMove" or m=="cFlyMoveStart" or m=="cHovering" then return true end
    if m=="cToRailgunFly" and b==50 and i>=169 and i<=172 then return f<=49 end
    if m=="cToRailgunFly" and b==2 and (i==64 or i==65) then return f>=36 and f<144 end
    if m=="cRailgunPetitFly" and b==2 and (i==138 or i==139) and f>12 then return true end
    if m=="cRailgunPetitFly" and b==50 and (i==205 or i==206) and o.distance>10 then return true end
    if m=="cRailgunPetitFly" and b==2 and (i==136 or i==137) and f<23
        and o.distance>=15 then return true end
    if m=="cBladeSwingFly" and b==50 and o.distance>=12 then
        return (i==183 or i==184) or (i==242 or i==243) and f<=20
    end
end

-- Select once while the bird follows the game's own path. No assumptions
-- about pouch order. One X only after two consistent, usable readings.
local function prepare(self,o,now,a,result)
    if self.prepared or (a.type==a.flash and a.loaded>0) then return end
    if not self.started_bar then self.started_bar=now end
    if now-self.started_bar>7.8 then self.prepared=true;return result("ride_bar_timeout") end
    if now<(self.bar_at or 0) then return result("ride_cursor_wait") end
    local cursor=self.source.cursor or require("orange.items").cursor
    local ok,selected,wanted,can=pcall(cursor,"flash_pod")
    if not ok or not finite(selected) or wanted~=a.item then return result("ride_cursor_unavailable") end
    o.selected_item_id,o.wanted_item_id,o.selected_item_usable=selected,wanted,can
    if selected~=wanted then
        self.matched,self.bar_at=false,now+.185
        return result("ride_select_flash",{action="next_item"})
    end
    if not self.matched or not can then
        self.matched,self.bar_at=can==true,now+.135
        return result("ride_verify_flash",{action="release"})
    end
    self.prepared,self.bar_at=true,now
    return result("ride_load_flash",{action="use_selected",item="flash_pod",duration=.14})
end

function Flash:step(o,now,allow)
    local g=self.goal
    local king=g and g.enemy_symbol=="EM0156_00_0" and g.asset_id=="600100" and g.mission_id==450
        and g.enemy_id==23 and g.legendary_id==2
    if not g or (not king and g.enemy_symbol~="EM0002_00_0") then return nil end
    local report={attempts=self.attempts,verified=self.verified,last=self.last}
    local function result(phase,intent)
        report.phase=phase
        return intent,phase,report
    end
    if not o or o.playing~=true or o.loading or o.quest_id~=g.mission_id then
        self.air_since,self.ground_since,self.enrolled,self.pending=nil,nil,nil,nil
        return result("outside_selected_quest")
    end
    if now>=self.next_sample then
        local ok,a=pcall(self.source.read)
        self.ammo=ok and a or nil
        self.next_sample=now+(king and not o.target_airborne and not self.pending and .45 or .08)
        if not ok then report.read_error=tostring(a) end
    end
    local a=self.ammo
    report.ammo=a
    if not a or not finite(a.type) or not finite(a.loaded) or not finite(a.pouch)
        or not finite(a.item) or not finite(a.flash) then
        return result("ammo_unreadable")
    end
    local shot=self.pending
    if shot then
        local d=shot.pouch-a.pouch
        if (a.type==a.flash and shot.loaded-a.loaded==1) or d==1
            or (shot.loaded==1 and a.loaded==0 and a.type==0) then
            self.verified=self.verified+1
            self.last={sent=shot.at,verified=now,uid=shot.uid,pouch_before=shot.pouch,pouch_after=a.pouch,
                loaded_before=shot.loaded,loaded_after=a.loaded}
            self.pending=nil
        elseif now-shot.at>2.0 then
            self.last={sent=shot.at,verified=false,uid=shot.uid,detail="No matching ammo decrease"}
            self.pending=nil
        end
        report.verified,report.last=self.verified,self.last
    end
    if o.target_found~=true or o.target_id~=g.enemy_id or o.target_legendary~=g.legendary_id
        or not o.target_proof or not finite(o.target_unique_index) or o.target_unique_index<0 then
        self.air_since=nil
        return result("target_identity_unavailable")
    end
    if self.enrolled~=o.target_unique_index then
        self.enrolled=o.target_unique_index
        self.air_since,self.ground_since,self.used_flight,self.load_try,self.aim_try=nil,nil,false,nil,nil
    end
    if king and self.last and self.last.uid==self.enrolled and now-self.last.sent<=4
        and o.enemy_state and o.enemy_state.flash_active and o.enemy_state.flash_started_at
        and o.enemy_state.flash_started_at>=self.last.sent and not self.last.blinded_at then
        self.last.blinded_at=o.enemy_state.flash_started_at
    end
    if o.target_airborne==false then
        self.air_since=nil
        self.ground_since=self.ground_since or now
        if now-self.ground_since>=0.6 then
            self.used_flight,self.load_try,self.aim_try=false,nil,nil
            if self.last and self.last.uid==self.enrolled and now-self.last.sent<=5
                and not self.last.grounded_at then self.last.grounded_at=now end
        end
    elseif o.target_airborne==true and o.target_airborne_source then
        self.ground_since=nil
        self.air_since=self.air_since or now
    else
        self.air_since,self.ground_since=nil,nil
    end
    if king and allow and o.mounted and o.mount_navigating==true and o.in_combat==false
        and (o.distance or 0)>86 and o.drawn==false and o.weapon_type==0
        and not self.prepared and not o.item_pending and not o.damage_action and not o.ending
        and a.pouch>0 and (a.type~=a.flash or a.loaded<=0) then
        return prepare(self,o,now,a,result)
    end
    if king and allow and self.pending and now>=self.pending.at and now-self.pending.at<.127 then
        report.keep_aim=true
        return result("finish_flash_trigger")
    end
    if not allow or o.in_combat~=true or o.mounted~=false or o.damage_action==true or o.ending or o.failed
        or not finite(o.health_ratio) or o.health_ratio<(king and .43 or .60)
        or (finite(o.body_attack_shapes) and o.body_attack_shapes>0 and
            (not finite(o.body_attack_distance) or o.body_attack_distance<8)) then
        return result("combat_has_priority")
    end
    if self.owned_toggle and not self.pending and (self.used_flight or not self.air_since) then
        self.owned_toggle=false
        if o.slinger_aim_active==true and o.slinger_aim_option==1 then return result("close_slinger_aim",{action="focus"}) end
    end
    if not self.air_since or now-self.air_since<(king and .19 or 1.0) then return result("await_sustained_flight") end
    report.air_seconds=now-self.air_since
    if king then
        local state=o.enemy_state
        if not state or state.flash_accepted~=true or state.flash_active~=false or not state.sample_at
            or now<state.sample_at or now-state.sample_at>.19 or not o.target_object_address
            or o.target_profile~="rey_dau" or o.weapon_type~=0 or o.prone or o.item_pending
            or not finite(o.distance) or not king_window(o,now) then return result("no_clear_air_window") end
    end
    if self.used_flight or self.attempts>=3 or now<self.next_shot then return result("shot_budget_or_cooldown") end
    if a.pouch<=0 and not (a.type==a.flash and a.loaded>0) then return result("no_flash_pods") end
    if not finite(o.distance) or o.distance<7 or o.distance>35 then return result("outside_trial_range") end
    if not finite(o.head_facing_player_deg) or o.head_facing_player_deg>65 then return result("monster_facing_away_or_unknown") end
    if o.flash_target_in_front~=true or o.flash_aim_source~="head_joint" or not finite(o.flash_aim_age)
        or o.flash_aim_age<0 or o.flash_aim_age>0.16 or not finite(o.flash_yaw_deg) or not finite(o.flash_pitch_deg) then
        return result("head_projection_unavailable")
    end
    report.yaw,report.pitch=o.flash_yaw_deg,o.flash_pitch_deg
    if king then
        if math.abs(o.flash_yaw_deg)>49 or math.abs(o.flash_pitch_deg)>34 or o.distance>31
            or o.distance<9 or o.slinger_aim_option~=0 then return result("outside_aim_cone") end
    elseif math.abs(o.flash_yaw_deg)>7 or math.abs(o.flash_pitch_deg)>7 then return result("head_outside_reticle") end
    if now<self.next_input then
        -- 7d5a01 L706.76: on the tick after LT the ordinary strafe
        -- removed the trigger before focus settled. Preserve only this
        -- aim pulse; a real defense or attack always supersedes it.
        if king and self.aim_try and now-self.aim_try<.83 and a.type==a.flash and a.loaded>0 then
            report.keep_aim=true
        end
        return result("input_settling")
    end
    if o.drawn==true then
        self.next_input=now+1.2
        return result("sheathe_for_flash",{action="sheathe"})
    end
    if o.drawn~=false then return result("weapon_state_unknown") end
    if a.type~=a.flash or a.loaded<=0 then
        if a.pouch<=0 then return result("no_flash_pods") end
        if self.load_try then return result("await_game_loaded_flash") end
        self.load_try=now
        local ok,sent=pcall(self.source.equip,a.item)
        self.next_input=now+0.25
        return result(ok and sent and "requested_flash_load" or "flash_load_rejected")
    end
    if king and o.slinger_aim_active~=nil and (not o.slinger_aim_active or
            math.abs(o.flash_yaw_deg)>8 or math.abs(o.flash_pitch_deg)>8) then
        if not self.aim_try or now-self.aim_try>1.38 or (self.aim_action~=o.action_name
            and now-self.aim_try>.56) then self.aim_try,self.aim_action=now,o.action_name end
        if now-self.aim_try>.78 then return result("aim_timeout") end
        self.next_input=now+.061
        return result("align_flying_flash",{action="slinger_aim",
            degrees=o.flash_yaw_deg*.69,pitch=o.flash_pitch_deg*.81})
    end
    if o.slinger_aim_active==false then
        if o.slinger_aim_option~=0 and o.slinger_aim_option~=1 then return result("aim_setting_unknown") end
        if self.aim_try and now-self.aim_try<1.5 then return result("await_slinger_aim") end
        self.aim_try=now
        self.owned_toggle=o.slinger_aim_option==1
        return result("aim_loaded_flash",{action="focus",duration=o.slinger_aim_option==0 and 0.40 or 0.085})
    end
    if o.slinger_aim_active~=true or (o.slinger_aim_option~=0 and o.slinger_aim_option~=1) then
        return result("aim_not_verified")
    end
    self.attempts,self.used_flight,self.next_shot=self.attempts+1,true,now+(king and 55 or 35)
    self.pending={at=now,pouch=a.pouch,loaded=a.loaded,uid=self.enrolled}
    report.attempts=self.attempts
    return result("fire_loaded_flash",{action="slinger_shot",hold_aim=o.slinger_aim_option==0})
end

return Flash
