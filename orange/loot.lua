local ReyTarget=require("orange.rey_target")
-- Selected quest post-clear interaction and result UI. Calls to receiveAll are the
-- same UI operation as the game's Receive All button. No inventory writes.
local Q = require("orange.quest")
local Targets = require("orange.targets")
local Loot = {}
Loot.__index = Loot

local function call(o, name, ...)
    if not o then return end
    local ok, v = pcall(o.call, o, name, ...)
    if ok then return v end
end
local function prop(o, getter, field_name)
    local v = call(o, getter)
    if v ~= nil or not o then return v end
    local ok, f = pcall(o.get_field, o, field_name)
    if ok then return f end
end
local function enum(t, k)
    local def = sdk.find_type_definition(t)
    local f = def and def:get_field(k)
    return f and f:get_data(nil)
end
local function named(t, keys)
    local out = {}
    for key in keys:gmatch("%S+") do
        local value = enum(t, key)
        if value ~= nil then out[value] = key end
    end
    return out
end
local clear = enum("app.cQuestDirector.QUEST_END_TYPE", "CLEAR")
local access = enum("app.cButtonInteractInfo.ICON_STATE", "ACCESS")
local reward_ui = enum("app.GUIID.ID", "UI070000")
local modes = named("app.cGUIPartsReward.MODE", "REWARD JUDGE")
local phases = named("app.GUIFlowQuestResult.STATE", "START SEAMLESS_REWARD SEAMLESS_JUDGE SEAMLESS_RESULT_LIST SEAMLESS_CONTRIBUTION FIX_REWARD FIX_JUDGE FIX_RESULT_LIST FIX_RESULT_CONTRIBUTION")
local notices = named("app.GUINotifyWindowDef.ID", "RefItem_0021_00_0 GUI070000_DLG00 GUI070000_DLG01 GUI070000_DLG02")

function Loot.new(goal,backend)
    return setmetatable({goal=goal,backend=backend,report={carve_requests=0, carve_animations=0, claims={}}, next_input=0,
        next_lookup=0, page_attempts=0}, Loot)
end

function Loot:observe(obs)
    if not self.goal or obs.quest_id ~= self.goal.mission_id or obs.playing ~= true then return end
    self.joined = true
    if obs.target_found and obs.target_id == self.goal.enemy_id and obs.target_proof then
        self.uid = obs.target_unique_index or self.uid
        self.address = obs.target_object_address or self.address
    end
end

local function same(a, b)
    return a ~= nil and b ~= nil and a:get_address() == b:get_address()
end
function Loot:body(now,director)
    if now < self.next_lookup then return self.info end
    self.next_lookup = now + 0.5
    self.info = Targets.find(self.goal,self.uid,self.address,director)
    return self.info
end

local function steer(p, q)
    if not p or not q then return end
    local x, y, z = q.x-p.x, q.y-p.y, q.z-p.z
    local flat=math.sqrt(x*x+z*z)
    local d = math.sqrt(flat*flat+y*y)
    local mat = call(sdk.get_primary_camera(), "get_WorldMatrix")
    if not mat then return d,nil,flat,y end
    local fx, fz = -mat[2].x, -mat[2].z
    return d, math.deg(math.atan(fx*z-fz*x, fx*x+fz*z)),flat,y
end

-- View is also the map key. Limit it to the verified post-clear timer
-- of our own offline hunt. Keep phase "loot" while holding, since the
-- quest_end transition deliberately neutralizes every controller input.
function Loot:skip(now,obs,done,available)
    local r=self.report
    local elapsed,limit=r.return_timer,r.return_limit
    if self.backend~="gamepad" or not ReyTarget.event(self.goal.asset_id)
        or not ReyTarget.mission(obs) or (self.goal.asset_id=="650002" and (obs.quest_asset_id~=self.goal.asset_id
            or self.goal.mission_id~=obs.quest_id)) or not (self.uid or self.address) or obs.playing~=false
        or obs.failed or obs.result or obs.ending or not elapsed or not limit
        or limit<40 or elapsed<0 or limit-elapsed<2.4 then return end
    if self.skip_until and now<self.skip_until then
        return "loot","Keep View held until post-clear transition"
    end
    if not r.camera_tap and elapsed>=.35 and elapsed<1.7 and available==false
        and r.carve_requests==0 and not done then
        r.camera_tap=elapsed
        return "loot","Skip the slaying camera",{action="quest_skip",mode="camera",duration=.095}
    end
    if obs.hunter_action_name~="app.PlayerCommonAction.cIdle" or obs.move_action_enabled~=true
        or obs.drawn~=false or obs.mounted~=false or elapsed<6 or now<self.next_input
        or not (done==true or available==false and r.carve_animations>=3 and r.carve_requests>=3)
        or r.carve_animations<1 then self.exhausted_at=nil;return end
    self.exhausted_at=self.exhausted_at or now
    if now-self.exhausted_at<.48 or (r.return_holds or 0)>=2
        or r.skip_at and elapsed-r.skip_at<3.25 then return end
    r.return_holds,r.skip_at=(r.return_holds or 0)+1,elapsed
    r.skip_proof=done and "exhausted" or "three_and_disabled"
    self.skip_until=now+1.79
    return "loot","Return after confirmed carving",
        {action="quest_skip",mode="return",duration=1.6,carved=r.carve_animations,proof=r.skip_proof}
end

function Loot:carve(now, obs, gui, director)
    local r = self.report
    if obs.success ~= true or obs.loading or call(gui, "isOpenFullScreenUI") ~= false then
        return "quest_end", "Waiting for the post-clear free-play window", nil, r
    end
    local timer = call(director, "get_QuestReturnTime")
    r.return_timer, r.return_limit = call(timer, "get_Timer"), call(timer, "get_Limit")
    if call(timer, "get_IsTimeOut") == true then return "quest_end", "Return countdown ended", nil, r end
    local info = self:body(now,director)
    local browser = call(info, "get_Browser")
    if not browser then return "quest_end", "Waiting for the assigned monster's post-clear state", nil, r end
    if call(browser, "get_IsCapture") == true then
        r.carving = "captured"
        return "quest_end", "Capture confirmed; waiting for quest rewards", nil, r
    end
    if call(browser, "get_IsCapture") ~= false or call(browser, "get_IsDie") ~= true then
        return "quest_end", "Waiting for a confirmed slain target", nil, r
    end
    local harvest = call(call(call(info, "get_Context"), "get_Em"), "get_Hagitori")
    local done = prop(harvest, "get__IsPopCompleted", "_IsPopCompleted")
    r.at_least_one_carve = call(harvest, "get_IsDoneHagirotiOnce")
    local available=call(browser,"get_IsEnableHagitori")
    local phase,detail,key=self:skip(now,obs,done,available)
    if phase then return phase,detail,key,r end
    if done == true then
        r.carving = "exhausted"
        return "quest_end", "Carving exhausted on the assigned carcass", nil, r
    end
    local carving = obs.hunter_action_name == "app.PlayerCommonAction.cHagitori"
    if carving then
        if not self.was_carving then r.carve_animations = r.carve_animations+1 end
        self.was_carving, self.prompt_attempts = true, 0
        return "loot", "Carving the assigned carcass", nil, r
    end
    self.was_carving = false
    if available ~= true or obs.move_action_enabled ~= true then
        return "quest_end", "Waiting for carving and hunter movement to become available", nil, r
    end
    local ctrl = call(call(harvest, "get_InteractManager"), "get_InteractController")
    local button = call(ctrl, "get_ButtonInfo")
    local obj, owner = call(info, "get_Object"), call(ctrl, "get_Owner")
    local trusted = same(obj, owner) or same(call(ctrl,"get_Enemy"),call(info,"get_Character"))
    local icon_state = call(button, "get_IconState")
    local prompt = trusted and call(ctrl, "isEnableAccess") == true and
        ((access ~= nil and icon_state == access) or call(button, "get_IsAccess") == true)
    r.carving, r.prompt = "available", prompt == true
    if now < self.next_input then return "loot", "Waiting for the current interaction", nil, r end
    if obs.mounted then
        self.next_input=now+1.2
        return "loot", "Dismounting at the carcass", {action="dismount"}, r
    end
    if obs.drawn then
        if obs.focus_active or (obs.aim_active and obs.aim_type == 3) then
            self.next_input=now+0.55
            return "loot","Leaving melee focus before sheathing",{action="focus"},r
        end
        self.next_input=now+0.85
        return "loot", "Sheathing for carving", {action="sheathe",duration=0.20}, r
    end
    local point = trusted and call(ctrl, "getObjectPosition") or nil
    -- via.Position is not always exposed as a Lua vector. The carcass origin
    -- remains a navigation fallback. In b054e0 the prompt was visible at
    -- 0.68 m and F entered cHagitori while the icon getter stayed false.
    local v = call(info, "get_Pos")
    if point then
        local ok, converted=pcall(function() if type(point.x)=="number" and type(point.y)=="number" and type(point.z)=="number" then return point end end)
        if ok and converted then v=converted end
    end
    local d,b,flat,dy=steer(obs.player_position,v)
    r.carcass_distance,r.horizontal,r.height_delta=d,flat,dy
    if flat then r.nearest_horizontal=math.min(r.nearest_horizontal or flat,flat) end
    local identified = (self.uid ~= nil or self.address ~= nil) and self.goal.quest_target_count ~= 4
    -- 0c9c62: the assigned corpse pivot was ~2 m below the floor.
    -- Horizontal error reached 3 cm, but 3D range never reached 1.25 m.
    -- Keep a height gate so a carcass on another ledge cannot qualify.
    local at_body = identified and flat and flat<=1.25 and math.abs(dy)<=2.8
        and obs.drawn==false and obs.mounted==false
    if prompt or at_body then
        if at_body and not prompt and (self.prompt_attempts or 0)>=2 and r.carve_requests<7
            and (r.repositions or 0)<2 then
            r.repositions=(r.repositions or 0)+1
            self.next_input,self.prompt_attempts=now+.65,0
            return "loot","Reposition beside the same carcass",
                {action="strafe",direction=r.repositions==1 and "right" or "left",duration=.22},r
        end
        if (self.prompt_attempts or 0)>=3 or r.carve_requests>=7 then
            return "loot","Waiting for a confirmed carve",nil,r
        end
        self.prompt_attempts=(self.prompt_attempts or 0)+1
        self.next_input=now+1.9
        r.carve_requests=r.carve_requests+1
        r.access_proof=prompt and "carve_prompt" or "tracked_dead_and_carvable"
        return "loot", "Interact with the assigned carcass", {action="confirm",duration=1.25}, r
    end
    if flat and b and flat>1.1 then
        self.next_input=now+0.15
        if math.abs(b)>30 then return "loot","Facing the carcass",{action="turn",degrees=b},r end
        return "loot","Approaching the carve prompt",{action="approach",move_yaw=b,
            stick=r.horizontal and r.horizontal<2.4 and .72 or 1,duration=0.205,steer_degrees=b},r
    end
    return "loot","Waiting for the carcass interaction prompt",nil,r
end

-- The authoritative per-entry flags survive the transition away from the
-- item grid on builds where its parts are torn down in the receive callback.
local function group_entries(group, entries)
    local count=call(group,"get_ItemInfoSize")
    if type(count)~="number" or count<0 or #entries+count>512 then return end
    for j=0,count-1 do
        local item=call(group,"getItemInfo",j)
        entries[#entries+1]={item_id=call(item,"get_ItemId"), quantity=call(item,"get_Num"),
            equipment_index=call(item,"get_equipIndex")}
    end
    return true
end

local function reward_entries(info)
    local groups=call(info,"get_RewardItems")
    local n=call(groups,"get_Count")
    if type(n)~="number" or n<0 or n>100 then return end
    local entries={}
    for i=0,n-1 do
        if not group_entries(call(groups,"get_Item",i),entries) then return end
    end
    return #entries,entries
end

local function screen(gui,id)
    if not id then return end
    local result=call(gui,"getGUI",id)
    if result then return result end
    local access=prop(gui,"get__AccessorForGUIFlow","_AccessorForGUIFlow")
    return call(access,"getGUI",id)
end

function Loot:notice(now,gui)
    local module=call(gui,"getNotifyWindowModule")
    local current=prop(module,"get__CurInfoApp","_CurInfoApp")
    local id=call(current,"get_NotifyWindowId")
    if id==nil or id<0 or call(module,"exists(app.GUINotifyWindowDef.ID)",id)~=true then
        self.notice_sent=nil
        return
    end
    local kind=notices[id]
    local r=self.report
    r.notice_id=id
    -- patch 015 notify data and its localized message GUIDs distinguish a
    -- receive-all question from the adjacent Sell All dialog. Receive All
    -- defaults to choice 0; the sent-to-box acknowledgement has one choice.
    local action,detail
    if kind=="GUI070000_DLG00" then
        action,detail="back","Dismissing the Sell All question"
    elseif kind=="GUI070000_DLG01" then
        r.sale_receipt=true
        return "blocked","The game reports that items were sold",nil,r
    elseif kind=="RefItem_0021_00_0" and self.last_claim_mode and call(current,"get_DefaultIndex")==0 then
        action,detail="confirm","Confirming Receive All for this quest"
    elseif kind=="GUI070000_DLG02" and self.last_claim_mode then
        local record=r.claims[self.last_claim_mode]
        record.sent_to_box,record.verified,record.remaining=true,true,0
        action,detail="confirm","Close the informational reward dialog"
    else
        return "rewards","Waiting for a recognized reward dialog",nil,r
    end
    if self.notice_sent~=id then
        self.notice_sent,self.notice_tries=id,0
    end
    if self.notice_tries<4 and now>=self.next_input then
        self.notice_tries,self.next_input=self.notice_tries+1,now+0.9
        return "rewards",detail,{action=action},r
    end
    return "rewards",detail,nil,r
end

function Loot:rewards(now, gui, info)
    local r=self.report
    self.result_seen=true
    if not clear or not info or call(info,"get_MissionId")~=self.goal.mission_id or call(info,"get_QuestEndType")~=clear then
        return "quest_end","Waiting for the assigned successful quest result",nil,r
    end
    local handle=prop(gui,"get__ResultFlowHandle","_ResultFlowHandle")
    local ctx=call(handle,"getContext")
    local state=phases[call(ctx,"getState") or call(ctx,"get_State")]
    if call(ctx,"get_IsView")==true then return "quest_end","Result history is open",nil,r end
    local np,nd,ni,nr=self:notice(now,gui)
    if np then return np,nd,ni,nr end
    r.result_phase=state
    local reward_stage=state=="FIX_REWARD" or state=="SEAMLESS_REWARD"
    local judge_stage=state=="FIX_JUDGE" or state=="SEAMLESS_JUDGE"
    local summary=state=="FIX_RESULT_LIST" or state=="SEAMLESS_RESULT_LIST"
        or state=="FIX_RESULT_CONTRIBUTION" or state=="SEAMLESS_CONTRIBUTION"
    if reward_stage or judge_stage or (not state and call(gui,"IsQuestReward")==true) then
        self.beyond_rewards=false
        local view=screen(gui,reward_ui)
        if not view or prop(view,"get__Visible","_Visible")~=true or call(view,"get_IsViewMode")~=false then
            return "rewards","Waiting for the reward item grid",nil,r
        end
        local part=prop(view,"get_PartsRewardItems","_PartsRewardItems")
        local panel=prop(part,"get__Info","_Info") or prop(view,"get__partsRewardInfo","_partsRewardInfo")
        local mode=modes[prop(part,"get__Mode","_Mode")]
        local count=call(panel,"getNotRecievedItemCount")
        if not mode or type(count)~="number" or count<0 or (reward_stage and mode~="REWARD") or (judge_stage and mode~="JUDGE") then
            return "rewards","Waiting for a verified receive-all panel",nil,r
        end
        local record=r.claims[mode]
        if not record then record={initial=count,requests=0}; r.claims[mode]=record end
        -- Some ten-star appraisals show a second non-empty grid after a
        -- sent-to-box receipt and a sampled zero. The cursor can be on
        -- Sell All here. Recheck the actual mode and count before another
        -- receiveAll call. Never send a generic confirm on a positive count.
        if count>0 and judge_stage and mode=="JUDGE" and record.empty_seen
            and record.requests>0 and (record.reopened or 0)<3 then
            record.empty_seen=nil
            record.pending_grid=true
            record.sent_to_box=nil
            record.continue_tries=0
        end
        record.remaining=count
        if count>0 then
            record.verified=false
            if record.pending_grid and count~=record.pending_count then
                record.pending_count,record.pending_since=count,now
            end
            local ready=record.pending_grid and now-record.pending_since>=.35 and now>=self.next_input
            if record.requests==0 or ready or (not record.pending_grid and record.after_count
                and count<record.after_count and now>=self.next_input) then
                if ready then
                    record.reopened=(record.reopened or 0)+1
                    record.pending_grid,record.pending_count,record.pending_since=nil,nil,nil
                end
                self.next_input=now+1.5
                self.last_claim_mode=mode
                record.requests=record.requests+1
                record.after_count=count
                local ok,err=pcall(part.call,part,"receiveAll()")
                if not ok then record.error=tostring(err) end
            end
            return "rewards","Waiting for Receive All to clear the reward grid",nil,r
        end
        record.empty_seen=true
        record.pending_grid,record.pending_count,record.pending_since=nil,nil,nil
        record.verified=true
        if now>=self.next_input and (record.continue_tries or 0)<4 then
            self.next_input=now+1.3
            record.continue_tries=(record.continue_tries or 0)+1
            return "rewards","Continue after zero unreceived items",{action="confirm"},r
        end
        return "rewards","Reward grid clear",nil,r
    end
    if not summary then return "quest_end","Waiting for a recognized result page",nil,r end
    -- Keep report metadata, but never wait on a separate inventory receipt.
    if not self.beyond_rewards then
        r.entry_total,r.materials=reward_entries(info)
    end
    self.beyond_rewards=true
    if self.last_summary~=state then self.last_summary,self.page_attempts=state,0 end
    -- First clear can show an additional unlock list under FIX_RESULT_LIST.
    if now>=self.next_input and self.page_attempts<10 then
        self.next_input,self.page_attempts=now+1.3,self.page_attempts+1
        return "rewards","Closing the quest summary",{action="confirm"},r
    end
    return "rewards","Waiting for the quest summary to close",nil,r
end

function Loot:step(now, obs)
    local r=self.report
    if not self.goal or not self.joined or obs.loading or not obs.player_ready then
        self.info=nil
        return "quest_end","Waiting for the local quest session",nil,r
    end
    if obs.playing and obs.quest_id~=self.goal.mission_id then return "blocked","Different quest is active",nil,r end
    local local_ok,offline=pcall(Q.offline)
    if not local_ok or offline~=true then return "blocked","Offline quest session unavailable",nil,r end
    local gui=sdk.get_managed_singleton("app.GUIManager")
    if obs.result or call(gui,"isQuestResultFlowActive")==true then
        self.info=nil
        local module=call(gui,"getQuestResult")
        return self:rewards(now,gui,call(module,"get_QuestResult"))
    end
    if obs.quest_id==self.goal.mission_id and obs.success==true then
        local mission=sdk.get_managed_singleton("app.MissionManager")
        return self:carve(now,obs,gui,call(mission,"get_QuestDirector"))
    end
    return "quest_end","Waiting for the quest result",nil,r
end

function Loot:settled()
    return self.result_seen==true and self.beyond_rewards==true
end
return Loot
