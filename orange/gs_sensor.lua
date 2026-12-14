-- Read-only Great Sword combat receipts. A named pre-cancel result, a
-- motion track, the guard flag, and a game-confirmed contact are distinct.
local S={}
local Cancel=require("orange.cancel_windows")
local enums={}
local function value(t,k)
    local key=t.."/"..k
    if enums[key]==nil then
        local ok,x=pcall(function()
            local def=sdk.find_type_definition(t)
            local field=def and def:get_field(k)
            return field and field:get_data(nil)
        end)
        enums[key]=ok and type(x)=="number" and x or false
    end
    return enums[key] or nil
end
local function call(o,k,...)
    if not o then return nil end
    local ok,v=pcall(o.call,o,k,...)
    if ok then return v end
    return nil
end
local function data(o,k)
    local v=call(o,"get_"..k)
    if v~=nil then return v end
    if not o then return nil end
    local ok,x=pcall(o.get_field,o,k)
    if ok then return x end
    return nil
end
local function sequence(storage)
    if not storage then return end
    local ok,n=pcall(function()return storage:get_size()end)
    if not ok then n=call(storage,"get_Length") or call(storage,"get_Count") end
    if type(n)=="number" and n>=0 and n<=512 then return n end
end
local function slot(t,i)
    local ok,v=pcall(function()return t:get_element(i)end)
    if ok and v~=nil then return v end
    return call(t,"get_Item",i)
end
local function number(n)
    if type(n)=="number" and math.abs(n)<100000 then return n end
end

local state={hyper="HYPER_ARMOR",super="SUPER_ARMOR",guard="GUARD",guard_point="GUARD_POINT",
    laser="LASER_GUARD",dodge="DODGE",no_damage="NO_DAMAGE",no_reaction="NO_DAMAGE_REACTION"}
local timers={hyper="HYPER_ARMOR",super="SUPER_ARMOR",no_hit="NO_HIT"}
local commands={lmb="ATTACK_00",rmb="ATTACK_01",guard="ATTACK_SP",dodge="DODGE",offset="ATTACK_00_01",
    hold_guard="KEEP_ATTACK_SP",hold_lmb="KEEP_ATTACK_00",late_lmb="ATTACK_00_DELAY",special="ATTACK_SP_B"}
local routes={guard={"_Pre_Guard","_Guard"},dodge={"_PreDodge","_Dodge"},
    tackle={"_Pre_TACKLE","_TACKLE"},strong_tackle={"_Pre_STRONG_TACKLE","_STRONG_TACKLE"},
    leap={"_Pre_SPIRIT_SIDE_SLASH","_SPIRIT_SIDE_SLASH"},
    offset={"_Pre_PARRY_CHARGE","_PARRY_CHARGE"},focus_strike={"_Pre_PENETRATE_SLASH","_PENETRATE_SLASH"},
    strong={"_Pre_STORNG_CHARGE","_STORNG_CHARGE"},spirit={"_Pre_SPIRIT_CHARGE","_SPIRIT_CHARGE"},
    sheathe={"_PreWpOff","_WpOff"}}
local function type_name(o)
    return o:get_type_definition():get_full_name()
end

local wp_keys={tackle="TACKLE",strong_tackle="STRONG_TACKLE",strong="STORNG_CHARGE",
    spirit="SPIRIT_CHARGE",leap="SPIRIT_SIDE_SLASH",offset="PARRY_CHARGE",focus_strike="PENETRATE_SLASH"}
local cached={}
local function action_id(id)
    if id then
        local c,i=call(id,"get_Category"),call(id,"get_Index")
        if c and i then return tostring(c).."/"..tostring(i) end
    end
end
local function static_id(name)
    local t=sdk.find_type_definition("app.Wp00Action.SetID")
    local f=t and t:get_field(name)
    local v=f and f:get_data(nil)
    if not v and t then
        local method=t:get_method("get_"..name)
        if method then v=method:call(nil) end
    end
    return action_id(v)
end
local function indexes()
    local t=sdk.find_type_definition("app.motion_track.Wp00Cancel")
    local fn=t and t:get_method("get_ActionToCancelIndexTable_Wp00")
    local list=fn and fn:call(nil)
    if not list and t then
        local field=t:get_field("ActionToCancelIndexTable_Wp00")
        list=field and field:get_data(nil)
    end
    local limit=sequence(list)
    if not limit then return {},list and -2 or -1 end
    local by_action,ambiguous,summary={},{},{}
    local by_index={}
    local wp=value("app.HunterDef.CANCEL_MOTION_SEQUENCE","WP")
    local base=value("app.HunterDef.MOTION_SEQUENCE_LAYER","BASE")
    for i=0,limit-1 do
        local record=slot(list,i)
        if wp and base and call(record,"get_Valid")==true
            and data(record,"_MotionSequenceID")==wp and data(record,"_ActionLayer")==base then
            local j=data(record,"_CancelIndex")
            if type(j)=="number" and j>=0 then
                local id=action_id(data(record,"_ActionID"))
                local desc={slot=i,index=j,id=id,sequence=wp,layer=base}
                if id and not id:find("-",1,true) then
                    if by_action[id] then ambiguous[id]=true else by_action[id]=desc end
                end
                if by_index[j] then ambiguous[j]=true else by_index[j]=desc end
                summary[#summary+1]={i,j,id or "?"}
            end
        end
    end
    local found,ids={},{}
    for key,name in pairs(wp_keys) do
        local ok,id=pcall(static_id,name)
        if ok and id then
            ids[key]=id
            if not ambiguous[id] then found[key]=by_action[id] end
        end
        local j=value("app.motion_track.Wp00Cancel.WP00",name)
        if not found[key] and j and not ambiguous[j] then found[key]=by_index[j] end
    end
    return found,limit,{entries=summary,ids=ids},list
end
local function read_index(d)
    if not d or not cached.list then return end
    local r=slot(cached.list,d.slot)
    if call(r,"get_Valid")==true and data(r,"_CancelIndex")==d.index and
        data(r,"_ActionLayer")==d.layer and data(r,"_MotionSequenceID")==d.sequence
        and action_id(data(r,"_ActionID"))==d.id then return r end
end

local function read_tracks(hunter,out,full,lean)
    local supporter=data(hunter,"_HunterMotionSupporter")
    local tracks=data(supporter,"_WeaponCancelMotionSeq")
    out.supporter=supporter~=nil
    local n=sequence(tracks)
    out.slots=n
    if not n or n>32 then return end
    local count,first,idx=0
    local base=value("app.HunterDef.MOTION_SEQUENCE_LAYER","BASE")
    local size=value("app.HunterDef.MOTION_SEQUENCE_LAYER","MAX")
    for j=0,n-1 do
        local tr=slot(tracks,j)
        if tr then
            local ok,name=pcall(type_name,tr)
            if ok and name=="app.motion_track.Wp00Cancel" then
                count=count+1
                if base==j and size==n then first,idx=tr,j
                elseif full then
                    out.aux=out.aux or {}
                    out.aux[#out.aux+1]={slot=j,guard=data(tr,"_Guard"),pre_guard=data(tr,"_Pre_Guard"),
                        dodge=data(tr,"_Dodge"),tackle=data(tr,"_TACKLE"),strong=data(tr,"_STRONG_TACKLE")}
                end
            elseif ok and full then out.other_track=out.other_track or name end
        end
    end
    out.wp=count
    if not first then return end
    out.slot=idx
    out.pre_disabled=call(first,"isDisablePreCancel()")
    out.all=data(first,"_All")
    out.pre_all=data(first,"_PreAll")
    out.all_no_move=data(first,"_All_IgnoreMove")
    if not cached.loaded then
        local ok,found,limit,lookup,list=pcall(indexes)
        cached={loaded=true,records=ok and found or {},length=limit,lookup=lookup,list=list,
            error=not ok and tostring(found) or nil}
    end
    out.records,out.record_error=cached.length,cached.error
    if full and cached.lookup then
        out.lookup=cached.lookup
    end
    local active=data(first,"_CancelFlags")
    local pending=data(first,"_PreCancelFlags")
    local n1,n2=sequence(active),sequence(pending)
    out.flag_count=n1
    local function bits(id)
        if not id or not n1 or not n2 or id<0 or id>=n1 or id>=n2 then return end
        local a,b=call(active,"get_Item",id),call(pending,"get_Item",id)
        if type(a)=="boolean" and type(b)=="boolean" then return {pre=b,open=a,source="bits"} end
    end
    for k,names in pairs(routes) do
        if full or k=="tackle" or k=="strong_tackle" or k=="guard" or k=="dodge"
            or k=="strong" or k=="spirit" or k=="sheathe" or k=="offset" or k=="focus_strike" then
            -- The type's static cancel table was validated in indexes().
            -- Reuse its numeric column only. Both bit arrays are sampled
            -- from the current base layer on every single decision.
            local desc=lean and not full and cached.records[k]
            local live=desc and bits(desc.index)
            local record
            if live then
                live.index=desc.index
                out[k]=live
            else
                record=read_index(cached.records[k]) or Cancel.record(k)
            end
            if record then
                local idx=data(record,"_CancelIndex")
                local flags=bits(idx)
                -- 8f83f3: the ten explicit bit pairs match all 17,160
                -- authored observations. isCancel alone can reflect a
                -- general release state unrelated to the requested branch.
                if flags then flags.index=idx;out[k]=flags end
                if full or not flags and (k=="guard" or k=="dodge") then
                    local open=call(first,"isCancel(app.ACTION_CANCEL_INDEX)",record)
                    local pre=call(first,"isPreCancel(app.ACTION_CANCEL_INDEX)",record)
                    if type(pre)=="boolean" and type(open)=="boolean" then
                        local route={pre=pre,open=open,source="index",index=idx}
                        if full then out[k.."_general"]=route end
                        if not flags then out[k]=route end
                    end
                end
                if full then out[k.."_bits"]=flags end
            elseif not live and wp_keys[k] then
                out[k]=bits(value("app.motion_track.Wp00Cancel.WP00",wp_keys[k]))
            end
            if not out[k] and full then
                -- The direct booleans stayed false throughout e8a7e9.
                -- They are diagnostics only, never a hard action veto.
                local pre,open=data(first,names[1]),data(first,names[2])
                if type(pre)=="boolean" and type(open)=="boolean" then
                    out[k]={pre=pre,open=open,source="field"}
                end
            end
        end
    end
end

function S.protection(hunter)
    local out={}
    local basic=call(data(hunter,"_HunterMotionSupporter"),"get_BaseBasicMotionSeq")
    if basic then
        out.base_hyper=call(basic,"get_HyperArmor")
        out.base_super=call(basic,"get_SuperArmor")
        out.base_no_hit=call(basic,"get_NoHit")
        out.tech_window=call(basic,"get_TechnicalGuradFlag")
    end
    for k,name in pairs(state) do
        local id=value("app.HunterDef.STATUS_FLAG",name)
        if id then out[k]=call(hunter,"checkHunterStatusFlag(app.HunterDef.STATUS_FLAG)",id) end
    end
    local t=call(hunter,"get_FlagTimer")
    if t then
        for k,name in pairs(timers) do
            local id=value("app.mcHunterFlagTimer.TYPE",name)
            if id then out[k.."_timer"]=number(call(t,"getTimer(app.mcHunterFlagTimer.TYPE)",id)) end
        end
    end
    local k=value("app.HunterDef.BTABLE_COMMAND_FLAG","DISABLE_GUARD_START")
    if k then out.guard_locked=call(hunter,"checkHunterBTableCommandFlag(app.HunterDef.BTABLE_COMMAND_FLAG)",k) end
    return out
end

local function observe(o,hunter,training,lean)
    local out=S.protection(hunter)
    o.gs_flags=out
    local name=o.hunter_action_name or o.base_action
    if name=="app.Wp00Action.cTackle" then
        local ctrl=call(hunter,"get_BaseActionController")
        local a=call(ctrl,"get_CurrentAction")
        local id=call(ctrl,"get_CurrentActionID")
        out.tackle_index=call(id,"get_Index")
        out.tackle_category=call(id,"get_Category")
        out.tackle_justed=call(a,"get__IsJusted")
    end
    local track={}
    read_tracks(hunter,track,training,lean)
    o.gs_tracks=track
    if training then
        o.cancel_pre_guard=Cancel.pre(hunter,"guard")
        o.cancel_pre_dodge=Cancel.pre(hunter,"dodge")
        local cmd=call(call(hunter,"get_HunterContext"),"get_CommandResult")
        if not cmd then return end
        o.gs_commands={}
        for k,name in pairs(commands) do
            local id=value("app.PlayerCommand.TYPE",name)
            if id then
                local a=call(cmd,"checkNormalCommand(System.Int32)",id)
                local b=call(cmd,"checkCancelCommand(System.Int32)",id)
                local c=call(cmd,"checkKeepCommand(System.Int32)",id)
                if a~=nil or b~=nil or c~=nil then
                    o.gs_commands[k]=(a and 1 or 0)+(b and 2 or 0)+(c and 4 or 0)
                end
            end
        end
    end
end
function S.sample(o,hunter,training,lean)
    if not hunter or o.weapon_type~=0 or o.mounted or (not training and not o.playing) then return end
    local ok,err=pcall(observe,o,hunter,training,lean)
    if not ok then o.gs_sensor_error=tostring(err) end
end
return S
