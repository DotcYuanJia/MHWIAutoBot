-- Native next-action observations for the one tracked enemy. No callbacks,
-- control requests, behavior-tree traversal or retained game objects.
local Intent = {}
local slot=require("orange.em_slot").read
local watch
local conditions, signs
local interval, max_gap = 0.05, 0.20

local function call(obj, name)
    if not obj then return end
    local ok,v=pcall(function()return obj:call(name)end)
    if ok then return v end
end
local function field(obj, name)
    if not obj then return end
    local ok,v=pcall(function()return obj:get_field(name)end)
    if ok then return v end
end
local function id_pair(id)
    local category=call(id,"get_Category") or field(id,"_Category")
    local index=call(id,"get_Index") or field(id,"_Index")
    if type(category)=="number" and type(index)=="number" and category>=0 and index>=0 then
        return category,index
    end
end
local function action_name(action)
    if not action then return end
    local ok,name=pcall(function()return action:get_type_definition():get_full_name()end)
    if ok and type(name)=="string" and name~="" then return name end
end
local function same(record,name,category,index)
    return record and record.name==name and record.category==category and record.index==index
end
local function finish(w,kind,now)
    local p=w.pending
    w[kind]=w[kind]+1
    w.last={kind=kind,name=p.name,category=p.category,index=p.index,
            elapsed=now-p.since,at=now}
    w.pending=nil
end

function Intent.reset() watch,conditions=nil,nil end

local function sign_names()
    if signs then return signs end
    signs={}
    local t=sdk.find_type_definition("app.EnemyDef.STATE_SIGN_ACTION_TYPE")
    if not t then return signs end
    for k in ("NONE ANGRY_BEGIN ANGRY_END TIRED_BEGIN TIRED_RECOVER DEPLETION_BEGIN COMBAT_BEGIN "..
              "LEAD_BEGIN AREA_MOVE_BEGIN CAUTION_BEGIN CAUTION_END FLASH_END RETURN_CENTER_BEGIN "..
              "COMBAT_EM_REACTION_INTIMIDATE COMBAT_EM_END HUNT_BEGIN ENTRY_END EXIT_BEGIN "..
              "REACTION_GIMMICK_BEGIN REACTION_GIMMICK_END"):gmatch("%S+") do
        local f=t:get_field(k)
        local id=f and f:get_data(nil)
        if type(id)=="number" then signs[id]=k end
    end
    return signs
end

-- State-sign markers can govern several different actions. The samples are
-- kept separate from queued actions and only a witnessed transition is timed.
function Intent.conditions(browser,em,obs,now)
    local uid=obs.target_unique_index
    if not browser or type(uid)~="number" or uid<0 or not obs.target_object_address
        or not obs.distance or obs.distance>=75 or (obs.target_hp and obs.target_hp<=0)
        or obs.ending or obs.result or obs.success or obs.failed then conditions=nil;return end
    local w=conditions
    if not w or w.uid~=uid or w.owner~=obs.target_object_address or w.quest~=obs.quest_id
        or now-w.at>0.35 or now<w.at then
        w={uid=uid,owner=obs.target_object_address,quest=obs.quest_id,at=now}
        conditions=w
    end
    if w.snapshot and now-w.at<0.10 then obs.enemy_state=w.snapshot;return end
    local code=slot(em,"StateSignActionType")
    local angry=call(browser,"get_IsAngry")
    local combat=call(browser,"get_IsCombatPlNotDummy")
    local blinded=call(browser,"get_IsFlash")
    local name=type(code)=="number" and sign_names()[code] or nil
    if name and name~="NONE" and w.code~=nil and code~=w.code then
        w.edge={name=name,code=code,at=now}
    end
    if w.angry==false and angry==true then w.angry_at=now end
    if w.combat==false and combat==true then w.combat_at=now end
    if w.blinded==false and blinded==true then w.flash_at=now end
    local module=slot(em,"Conditions")
    local rage=slot(module,"Angry")
    local flash=slot(module,"Flash")
    local value={sample_at=now,sign_id=code,sign_name=name,last_sign_edge=w.edge,
        angry=angry,angry_started_at=w.angry_at,angry_value_rate=call(browser,"get_AngryValueRate"),
        angry_timer=call(browser,"get_AngryTimer"),angry_value=call(rage,"get_Value"),
        angry_limit=call(rage,"get_LimitValue"),angry_ready=call(rage,"get_IsReadyActivate"),
        angry_end_ready=call(rage,"get_IsReadyEnd"),angry_skip_sign=call(rage,"get_IsSkipStateSignStart"),
        combat_player=combat,combat_started_at=w.combat_at,
        flash_active=blinded,flash_started_at=w.flash_at,flash_accepted=call(browser,"get_IsAcceptFlash"),
        flash_resist_level=call(flash,"get_FlashResistLevel")}
    w.at,w.code,w.angry,w.combat,w.blinded,w.snapshot=now,code,angry,combat,blinded,value
    obs.enemy_state=value
end

function Intent.observe(enemy,em,obs,now)
    local uid=obs.target_unique_index
    if not enemy or type(uid)~="number" or uid<0 or not obs.target_object_address
        or type(obs.distance)~="number" or obs.distance>40 or type(obs.action_name)~="string"
        or (obs.target_hp~=nil and obs.target_hp<=0) or obs.ending or obs.result or obs.success or obs.failed then
        watch=nil
        return
    end
    if not watch or watch.uid~=uid or watch.mission~=obs.quest_id or watch.owner~=obs.target_object_address
        or now-watch.polled>max_gap or now<watch.polled then
        watch={uid=uid,mission=obs.quest_id,owner=obs.target_object_address,polled=now-interval,
               realized=0,replaced=0,cleared=0}
    end
    local w=watch
    if w.snapshot and now-w.polled<interval then
        -- If the current action changed between polls, never re-publish its
        -- old queued successor as a future attack.
        if w.current==obs.action_name then obs.enemy_intent=w.snapshot end
        return
    end
    w.polled,w.current=now,obs.action_name
    local controller=call(enemy,"get_BaseActionController")
    local c,i=id_pair(call(controller,"get_CurrentActionID"))
    local nc,ni=id_pair(call(controller,"get_NextActionID"))
    local changed=call(controller,"get_ActionChangeTrigger")
    local requested=field(controller,"_ChangeActionRequest")
    local ended=call(controller,"get_ActionEndTrigger")
    local ending=field(controller,"_EndActionRequest")
    -- ace.cActionController.ACTION_STATE from this game's TDB:
    -- STOP=0, UPDATE=1, AFTER_UPDATE=2. This is a scheduler phase.
    local phase=field(controller,"_ActionState")
    local data={sample_at=now,current_category=c,current_index=i,change_trigger=changed,
                change_requested=requested,end_trigger=ended,end_requested=ending,controller_phase=phase}
    local stopped=phase==0 or ended==true or ending==true
    local name
    if not stopped and c~=nil and nc~=nil and (c~=nc or i~=ni) then
        name=action_name(call(enemy,"getNextAction"))
    end
    local distinct=name and name~=obs.action_name
    if w.pending then
        if same(w.pending,obs.action_name,c,i) then finish(w,"realized",now)
        elseif not distinct then finish(w,"cleared",now)
        elseif not same(w.pending,name,nc,ni) then finish(w,"replaced",now) end
    end
    if distinct then
        if not w.pending then w.pending={name=name,category=nc,index=ni,since=now} end
        data.next_name,data.next_category,data.next_index=name,nc,ni
        data.first_seen=w.pending.since
        data.state=requested==true and "change_requested" or "next_entry"
        local args=slot(em,"ActionArgument")
        data.request_in_action=slot(args,"IsRequestActionInAction")
        if data.request_in_action then
            -- Request argument fields; not proof the named move will hit that hunter.
            data.argument_player_index=slot(args,"TargetPlIndex")
            data.argument_palico_index=slot(args,"TargetOtIndex")
        end
    elseif stopped then data.state="ending"
    elseif name==obs.action_name or (c~=nil and nc==c and i==ni) then data.state="same_action"
    elseif not controller or c==nil then data.state="controller_unavailable"
    elseif nc==nil then data.state="no_next_id"
    else data.state="no_distinct_next" end
    data.realized,data.replaced,data.cleared=w.realized,w.replaced,w.cleared
    data.last_transition=w.last
    w.snapshot=data
    obs.enemy_intent=data
end
return Intent
