-- Normal Slinger Flash Pods against the assigned Rathalos. The game owns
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

function Flash:step(o,now,allow)
    local g=self.goal
    if not g or g.enemy_symbol~="EM0002_00_0" then return nil end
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
        self.next_sample=now+0.08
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
    if not allow or o.in_combat~=true or o.mounted~=false or o.damage_action==true or o.ending or o.failed
        or not finite(o.health_ratio) or o.health_ratio<0.60
        or (finite(o.body_attack_shapes) and o.body_attack_shapes>0 and
            (not finite(o.body_attack_distance) or o.body_attack_distance<8)) then
        return result("combat_has_priority")
    end
    if self.owned_toggle and not self.pending and (self.used_flight or not self.air_since) then
        self.owned_toggle=false
        if o.slinger_aim_active==true and o.slinger_aim_option==1 then return result("close_slinger_aim",{action="focus"}) end
    end
    if not self.air_since or now-self.air_since<1.0 then return result("await_sustained_flight") end
    report.air_seconds=now-self.air_since
    if self.used_flight or self.attempts>=3 or now<self.next_shot then return result("shot_budget_or_cooldown") end
    if a.pouch<=0 and not (a.type==a.flash and a.loaded>0) then return result("no_flash_pods") end
    if not finite(o.distance) or o.distance<7 or o.distance>35 then return result("outside_trial_range") end
    if not finite(o.head_facing_player_deg) or o.head_facing_player_deg>65 then return result("monster_facing_away_or_unknown") end
    if o.flash_target_in_front~=true or o.flash_aim_source~="head_joint" or not finite(o.flash_aim_age)
        or o.flash_aim_age<0 or o.flash_aim_age>0.16 or not finite(o.flash_yaw_deg) or not finite(o.flash_pitch_deg) then
        return result("head_projection_unavailable")
    end
    report.yaw,report.pitch=o.flash_yaw_deg,o.flash_pitch_deg
    if math.abs(o.flash_yaw_deg)>7 or math.abs(o.flash_pitch_deg)>7 then return result("head_outside_reticle") end
    if now<self.next_input then return result("input_settling") end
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
    self.attempts,self.used_flight,self.next_shot=self.attempts+1,true,now+35
    self.pending={at=now,pouch=a.pouch,loaded=a.loaded,uid=self.enrolled}
    report.attempts=self.attempts
    return result("fire_loaded_flash",{action="slinger_shot",hold_aim=o.slinger_aim_option==0})
end

return Flash
