local Q = require("orange.quest")
local Items = require("orange.items")
local Sensors = require("orange.sensors")
local Combat = require("orange.combat")
local Hits = require("orange.hits")
local Supply = require("orange.supply")
local Loot = require("orange.loot")
local Flash = require("orange.flash")
local Pillar = require("orange.pillar")
local Barrels = require("orange.barrels")
local Wake = require("orange.wakeup")
local OfflineNotice = require("orange.offline_notice")
local Edge = require("orange.sharpness")
local RideSupply = require("orange.ride_supply")
local notice = {}
local M = {supports_restock = true, quest_protocol = 1}
local requested_operation, selector, goal
local session, policy, terminal, sent_at, next_menu, joined, outcome, settled
local next_sample, obs, sample_time = 0, {}, 0
local camp_note, supply_report, supply_done, pending_use, last_use, result_info
local encounter, target_key, arrived_at, pursuing_at, observed_at
local loot, loot_report, missing_at, reward_since
local flash
local camp_meal, opening_seed
local paused_at, transition_at, result_page_at
local barrel_sample
local barrel_selection
local function cancel_barrel(reason)
    if barrel_selection then
        barrel_selection.request.selection_cancelled=reason
        barrel_selection=nil
    end
end
local function observe_barrels(now)
    if not Wake.sleeping(obs) or not Wake.loop(obs) then
        barrel_sample=nil
        return
    end
    if not barrel_sample or now-barrel_sample.at>=.16 or barrel_sample.uid~=obs.target_unique_index then
        local b={at=now, uid=obs.target_unique_index, player_ready=obs.player_ready, loading=obs.loading}
        Barrels.sample(b)
        barrel_sample=b
    end
    for _,key in ipairs({"barrel_feedback","barrel_owned_count","barrel_can_place","barrel_entities"}) do
        obs[key]=barrel_sample[key]
    end
    obs.barrel_age=now-barrel_sample.at
end

local function state(phase, detail, intent)
    if barrel_selection and phase~="hunt" and phase~="travel" then cancel_barrel(phase) end
    local recent=last_use
    -- The controller drops supply on both hot phases. Keep it locally for
    -- departure and results instead of serializing the whole pouch again.
    local supply=supply_report
    if phase=="hunt" or phase=="travel" then supply=nil end
    if recent and policy and policy.config and policy.config.lean and observed_at and recent.at
        and observed_at-recent.at>7 and (phase=="hunt" or phase=="travel") then recent=nil end
    return {phase=phase, detail=detail, intent=intent, obs=obs, outcome=outcome, camp=camp_note, quest=goal,
        supply=supply, last_item=recent, result_info=result_info,
        encounter=encounter, arrived_at=arrived_at, observed_at=observed_at, loot=loot_report}
end

local barrel_idle={cIdle=true,cRunStop=true,cDashStop=true,cMoveStop=true,cWalkStop=true}
local function barrel_input(now,intent)
    local first=intent and intent.action=="use_item" and intent.item_mode=="place"
    if not first and not barrel_selection then return end
    local wake=obs.wakeup
    local request=wake and wake.request
    if barrel_selection and (barrel_selection.request~=request or (intent and not first)) then
        cancel_barrel("Interrupted by wake state or higher-priority action")
        if not first then return end
    end
    if first and not barrel_selection then
        if not request or request.kind~=intent.item or request.barrel_input_at or request.selection_cancelled or
            (intent.item~="mega_barrel_bomb" and intent.item~="large_barrel_bomb") then
            return state("hunt","Barrel request did not match the current sleep plan")
        end
        request.selection_started=now
        barrel_selection={name=intent.item,request=request,uid=wake.uid,deadline=now+7,next_read=now}
    end
    local job=barrel_selection
    local p,h=obs.player_position,obs.head_position
    local hunter=(obs.hunter_action_name or ""):match("([%w_]+)$")
    local allowed=wake and wake.stage=="verify" and not wake.done and wake.stable and wake.uid==job.uid
        and obs.target_unique_index==job.uid and obs.target_found==true and obs.playing==true
        and goal.enemy_id~=nil and obs.target_id==goal.enemy_id and obs.target_proof and
        obs.quest_id==goal.mission_id and Wake.sleeping(obs) and Wake.loop(obs)
        and wake.baseline~=nil and obs.hit_count==wake.baseline and wake.hp and obs.target_hp and obs.target_hp>=wake.hp-.1
        and obs.mounted==false and obs.drawn==false and obs.damage_action==false and not obs.prone
        and obs.move_action_enabled==true and barrel_idle[hunter] and not pending_use
        and obs.barrel_can_place==true and obs.barrel_age and obs.barrel_age<=.18
        and (obs.barrel_owned_count==nil or obs.barrel_owned_count<2)
        and obs.head_age and obs.head_age<=.18 and obs.head_height and obs.head_height>=-1 and obs.head_height<=3
        and p and h and (p.x-h.x)^2+(p.z-h.z)^2<=2.05^2
        and ((obs.inventory or {})[job.name] or 0)>0
    if not allowed or now>=job.deadline then
        cancel_barrel(not allowed and "Placement conditions changed" or "Barrel cursor timed out")
        return state("hunt","Cancelled barrel selection")
    end
    if now<job.next_read then return state("hunt","Reading barrel selection") end
    local ok,selected,wanted,usable=pcall(Items.cursor,job.name)
    if not ok or type(selected)~="number" or type(wanted)~="number" or (job.wanted and job.wanted~=wanted) then
        cancel_barrel("Barrel cursor unreadable")
        return state("hunt","Cancelled unreadable barrel selection")
    end
    job.wanted=wanted
    obs.selected_item_id,obs.wanted_item_id=selected,wanted
    if selected~=wanted then
        job.matched,job.next_read=nil,now+.20
        return state("hunt","Select barrel for sleeping target", {action="next_item"})
    end
    if usable~=true then
        job.matched,job.next_read=nil,now+.09
        return state("hunt","Waiting for selected barrel to be usable")
    end
    if not job.matched or (p.x-job.matched.x)^2+(p.z-job.matched.z)^2>.15^2 then
        job.matched={sample=observed_at,x=p.x,z=p.z}
        job.next_read=now+.09
        if policy.config and policy.config.input_backend=="gamepad" then
            job.next_read=now+.136
            return state("hunt","Release item selector before barrel",{action="release"})
        end
        return state("hunt","Verifying stationary barrel selection")
    end
    if observed_at<=job.matched.sample then return state("hunt","Waiting for a fresh placement sample") end
    -- UID/stock feedback is measured against the moment E is requested, after
    -- scrolling. The Windows dispatch receipt separately confirms physical input.
    request.barrel_input_at=now
    request.before=obs.inventory[job.name]
    request.known={}
    for _,e in ipairs(obs.barrel_entities or {}) do if e.uid then request.known[tostring(e.uid)]=true end end
    barrel_selection=nil
    pending_use={name=job.name,count=request.before,at=now,path="barrel_selected",primary="use_item",
        hp=obs.health,max_health=obs.max_health,mounted=false,position=p,hunter_action=obs.hunter_action_name}
    policy:item_dispatched(job.name,now)
    local out=state("hunt","Place verified barrel with selected item",{action="use_selected",item=job.name,duration=.164})
    out.item_request={name=job.name,at=now,path="barrel_selected",accepted=true,primary="use_item",
        mode="place",target_uid=job.uid,selected_id=selected,wanted_id=wanted}
    return out
end

local function observe_encounter(now, sample)
    local uid = sample.target_unique_index
    if uid and uid >= 0 and target_key ~= uid then
        if target_key then arrived_at, pursuing_at = nil, nil end
        target_key = uid
    end
    if not sample.target_found or not sample.distance then
        pursuing_at = nil
        return
    end
    if sample.distance <= 16 and sample.mounted == false and sample.health_ratio and sample.health_ratio > 0 then
        if not arrived_at then
            encounter = encounter + 1
            arrived_at = now
        end
    end
    if sample.distance >= 55 or (sample.health_ratio and sample.health_ratio <= 0) then
        pursuing_at = pursuing_at or now
        if now - pursuing_at >= 1.2 or sample.health_ratio == 0 then arrived_at = nil end
    else
        pursuing_at = nil
    end
end
local group = {demon_powder="powder", might_seed="seed", mega_demondrug="drug", demondrug="drug"}
local function verify_use(now)
    local job = pending_use
    if not job then return end
    local left = (obs.inventory or {})[job.name]
    local timer = (obs.buffs or {})[group[job.name]]
    local consumed = left and job.count and left < job.count
    local refreshed = timer and job.timer and timer > job.timer + 2
    local interrupted = obs.loading or not obs.playing or obs.health_ratio == 0
    local meal = job.name == "well_done_steak"
    local raised = meal and obs.max_health and job.max_health and obs.max_health > job.max_health
    local timeout = (meal or group[job.name] == "drug") and 6 or 4
    if consumed or refreshed or raised or interrupted or now-job.at > timeout then
        local distance
        local p, start = obs.player_position, job.position
        if p and start and not interrupted then
            distance = math.sqrt((p.x-start.x)^2 + (p.z-start.z)^2)
        end
        last_use = {name=job.name, verified=not not (consumed or refreshed or raised), before=job.count,
            max_hp_before=job.max_health, max_hp_after=obs.max_health,
            after=left, hp_before=job.hp, hp_after=obs.health, buff_seconds=timer,
            elapsed=now-job.at, at=job.at, path=job.path,
            primary=job.primary, start_action=job.hunter_action, end_action=obs.hunter_action_name,
            mounted=job.mounted, distance_m=distance}
        if not interrupted and obs.target_profile=="rey_dau" and policy and policy.powder_receipt then
            policy:powder_receipt(job,left,consumed or refreshed)
        end
        pending_use = nil
    end
end
local function meal_input(now)
    -- The GUI request for steak left both count and HP unchanged in d9dcf3.
    -- Only select it at the initial safe spawn. The hunt never waits on the
    -- item bar after contact, even if combat begins during selection.
    local job = camp_meal
    local name = job.name
    local seed = name == "might_seed"
    if encounter > 0 or obs.in_combat ~= false or obs.mounted ~= false or obs.drawn ~= false
        or not obs.distance or obs.distance < 45 or obs.damage_action or now >= job.deadline
        or ((obs.inventory or {})[name] or 0) < 1
        or (not seed and (not obs.max_health or obs.max_health >= 150))
        or (seed and ((obs.buffs or {}).seed~=0 or obs.move_action_enabled~=true
            or obs.hunter_action_name~="app.PlayerCommonAction.cIdle")) then
        camp_meal = nil
        return nil
    end
    if now < job.next_read then return state("travel", "Reading camp item selection") end
    local ok, selected, wanted, usable = pcall(Items.cursor, name)
    if not ok or not selected or not wanted then
        camp_meal = nil
        return nil
    end
    obs.selected_item_id,obs.wanted_item_id,obs.selected_item_usable=selected,wanted,usable
    if selected ~= wanted then
        job.next_read, job.matched = now + .20, false
        local reverse=policy.config and policy.config.input_backend=="gamepad" and seed
            and policy.meal_attempted and not job.wrapped
        if reverse and not job.first then job.first=selected;job.presses=0 end
        if reverse then
            job.presses=job.presses+1
            if job.presses>6 and job.first==selected then job.wrapped=true end
        end
        return state("travel", "Select " .. name .. " before leaving camp", {action="next_item",reverse=reverse or nil})
    end
    if not job.matched or usable~=true then
        job.matched, job.next_read = usable==true, now + .09
        return state("travel", "Confirming camp meal selection")
    end
    camp_meal = nil
    local task = {name=name, at=now, path="camp_selected", primary="use_item",
        hp=obs.health, max_health=obs.max_health, mounted=false, position=obs.player_position,
        hunter_action=obs.hunter_action_name, count=obs.inventory[name], timer=seed and obs.buffs.seed or nil}
    pending_use = task
    policy:item_dispatched(task.name, now)
    local out = state("travel", "Use selected " .. name .. " at camp", {action="use_selected", item=name})
    out.item_request = {name=task.name, at=now, path=task.path, accepted=true, primary=task.primary}
    return out
end

local function combat_input(now, intent, detail)
    local phase = arrived_at and "hunt" or "travel"
    if not intent then return state(phase, detail) end
    local primary = intent.action
    local stationary = primary == "use_item"
    local moving = primary == "approach" or primary == "strafe" or primary == "sprint"
    local name = stationary and intent.item or moving and intent.side_item
    if not name then return state(phase, detail, intent) end
    if name=="mega_barrel_bomb" or name=="large_barrel_bomb" then
        return state(phase,"Barrel use requires a live sleep placement request",not stationary and intent or nil)
    end
    if name == "well_done_steak" then
        camp_meal = {name=name, deadline=now+7, next_read=now}
        return meal_input(now) or state(phase, "Continuing to target")
    end

    -- Publish the original movement even when the item is refused or awaiting
    -- feedback. An attack, guard or dodge never enters the item path.
    local out = state(phase, detail, not stationary and intent or nil)
    if pending_use then return out end
    if name=="whetstone" then return out end -- only Edge.selection may issue E
    local ok, message, evidence = Items.quick_use(name)
    local path = evidence and evidence.route
    out.item_request = {name=name, accepted=ok, path=path, detail=message, evidence=evidence, at=now, primary=primary,
        mode=intent.item_mode, mounted=obs.mounted, hunter_action=obs.hunter_action_name}
    if ok then
        pending_use = {name=name, count=(obs.inventory or {})[name], timer=(obs.buffs or {})[group[name]],
            at=now, path=path, primary=primary, hp=obs.health, max_health=obs.max_health,
            mounted=obs.mounted, position=obs.player_position,
            hunter_action=obs.hunter_action_name}
        policy:item_dispatched(name, now)
    else
        policy:item_rejected(name, now)
    end
    return out
end
local function finish(phase, detail)
    terminal = state(phase, detail)
    return terminal
end
local function collect_loot(now)
    local phase, detail, intent, report = loot:step(now, obs)
    loot_report = report
    if reward_since and now - reward_since > 45 then
        return finish("unconfirmed", "The quest cleared but rewards are unconfirmed: " .. detail)
    end
    return state(phase, detail, intent)
end
local function menu(now, action, reason)
    if now < next_menu then return state("menu", reason) end
    next_menu = now + 0.85
    return state("menu", reason, {action=action})
end
local function idle(now,cmd)
    cancel_barrel("Controller paused")
    camp_meal = nil
    if joined then opening_seed=false end
    paused_at = paused_at or now
    Supply.stop()
    if now >= sample_time then
        sample_time = now + 1
        obs = Sensors.sample(false, joined and not terminal and goal or nil)
        if joined and not terminal then Hits.suspend() else Hits.observe(obs) end
        if obs.player_ready then
            local ok, offline = pcall(Q.offline)
            if ok then obs.offline = offline end
        end
        -- A focus change during the return loading screen should not
        -- strand a completed controller. This path never sends input.
        if cmd and session==cmd.session and joined and not terminal and settled and result_info and goal
            and result_info.mission_id==goal.mission_id and obs.player_ready and not obs.loading
            and obs.offline==true and obs.playing==false and not obs.result then
            local ok,closed=pcall(function()
                return sdk.get_managed_singleton("app.MissionManager"):call("get_IsActiveQuest")==false
                    and sdk.get_managed_singleton("app.GUIManager"):call("isQuestResultFlowActive")==false
            end)
            if ok and closed then
                if outcome=="success" and loot and loot:settled() then
                    return finish("complete","Verified closed quest and rewards after return")
                end
                if outcome=="failed" then return finish("failed","The game reported quest failure") end
            end
        end
    end
    return state("idle", "Waiting for the local controller")
end
function M.tick(now, enabled, cmd)
    if not enabled then return idle(now,cmd) end
    if paused_at then
        if session == cmd.session then
            if reward_since then reward_since = reward_since + now - paused_at end
            if transition_at then transition_at = transition_at + now - paused_at end
            if sent_at and not joined then sent_at = sent_at + now - paused_at end
            next_sample = 0
            if policy then
                -- The foreground worker has lifted all held buttons.
                if policy.invalidate then policy:invalidate() end
                policy.charge_until, policy.tackle_setup, policy.offset_cast, policy.guard_until = nil, nil, nil, nil
                policy.expected_defense,policy.combo_request,policy.early_roll=nil,nil,nil
                policy.lane,policy.escape_step,policy.ride_lane=nil,nil,nil
                if policy.wake then policy.wake.run=nil end
            end
        end
        paused_at = nil
    end
    if session ~= cmd.session then
        notice = {}
        cancel_barrel("Controller session changed")
        session, sent_at, joined, outcome, settled, terminal = cmd.session, nil, false, nil, false, nil
        requested_operation, selector, goal = cmd.operation or "hunt", cmd.quest, nil
        transition_at,result_page_at = nil,nil
        camp_meal, opening_seed = nil, false
        camp_note, supply_report, supply_done, pending_use, last_use, result_info = nil, nil, false, nil, nil, nil
        encounter, target_key, arrived_at, pursuing_at = 0, nil, nil, nil
        loot, loot_report, missing_at, reward_since, observed_at = nil, nil, nil, nil, nil
        policy, next_menu, next_sample = Combat.new(cmd.config or {}), 0, 0
        if requested_operation == "hunt" or requested_operation == "check" or requested_operation == "drill"
            or requested_operation=="shadow" then
            Hits.reset()
            local selected, reason = Q.resolve(selector)
            if not selected then return finish("blocked", reason) end
            if selected.training_only and requested_operation == "hunt" then
                return finish("blocked", "Training only: use drill")
            end
            if requested_operation == "drill" and selected.stage_symbol ~= "ST401" then
                return finish("blocked", "Drill requires Wounded Hollow")
            end
            goal = selected
            loot, flash = Loot.new(goal,cmd.config and cmd.config.input_backend), Flash.new(goal)
        elseif requested_operation ~= "restock" then
            return finish("blocked", "Unknown controller operation")
        end
    end
    if terminal then return terminal end
    if (cmd.operation or "hunt") ~= requested_operation or cmd.quest ~= selector then
        return finish("blocked", "Controller operation or quest changed during the same session")
    end
    if requested_operation=="shadow" then
        -- A separate, read-only branch. Never pass a recommendation to
        -- combat_input, native item, mission or reward requests.
        if not Q.offline() then return finish("blocked","Offline mode required") end
        obs=Sensors.sample(true,goal)
        observed_at=now
        if obs.loading then return state("loading","Waiting for observation") end
        if not obs.playing then
            if joined then return finish("complete","Observation ended") end
            return state("waiting","Waiting for manually started quest")
        end
        if obs.quest_id~=goal.mission_id then return finish("blocked","A different quest is active") end
        joined=true
        if not obs.player_ready or not obs.target_found or obs.ending or obs.result then
            if policy.invalidate then policy:invalidate() end
            return state("waiting","No current opportunity to observe")
        end
        Hits.observe(obs)
        observe_encounter(now,obs)
        obs.arena,obs.encounter_active=goal.stage_symbol=="ST401",arrived_at~=nil
        local suggestion,why=policy:step(obs,now)
        local out=state("shadow",why)
        out.proposed_intent=suggestion
        return out
    end
    if requested_operation == "check" then
        obs = Sensors.sample(false)
        if obs.loading or not obs.player_ready then return state("waiting", "Waiting for the hunter") end
        if not Q.offline() then return finish("blocked", "Offline mode required") end
        if selector=="600100" then
            local ok,ready=pcall(require("orange.rail_sensor").probe)
            obs.rail_observer_api=ok and ready==true
        end
        local ok, detail = Q.available(goal)
        return finish(ok and "complete" or "blocked", detail or goal.title)
    end
    if requested_operation == "restock" then
        obs = Sensors.sample(false)
        if obs.loading then return state("loading", "Waiting for the camp to load") end
        if not obs.player_ready then return state("waiting", "Hunter unavailable") end
        if not Q.offline() then return finish("blocked", "Offline mode required for restock") end
        local mission = sdk.get_managed_singleton("app.MissionManager")
        if not mission or mission:call("get_IsActiveQuest") ~= false or obs.playing ~= false
            or obs.accepted_quest_id ~= -1 or obs.result ~= false or obs.ending ~= false
            or obs.failed == true or obs.success == true then
            return finish("blocked", "Restock requires an idle camp with no accepted quest or results")
        end
        local phase, report, intent = Supply.step(session,selector)
        supply_report = report
        if phase == "waiting" then return state("supply", report.detail or "Checking camp inventory", intent) end
        if phase == "partial" then return finish("blocked", report.detail) end
        return finish(phase == "done" and "complete" or phase, report.detail or phase)
    end
    if now >= next_sample then
        next_sample = now + 0.035
        obs = Sensors.sample(true, goal, cmd.config and cmd.config.lean)
        observed_at = now
        loot:observe(obs)
        Hits.observe(obs)
        observe_barrels(now)
        verify_use(now)
        if cmd.config and cmd.config.lean and obs.sleep_first_hit and obs.sleep_first_hit.at
            and now-obs.sleep_first_hit.at>1.2 and not Wake.sleeping(obs) then obs.sleep_first_hit=nil end
    end
    if obs.loading then
        arrived_at, pursuing_at = nil, nil
        return state("loading", "Changing scene")
    end
    if not obs.player_ready then return state("waiting", "Hunter unavailable") end
    if not Q.offline() then return finish("blocked", "Offline mode is required for this pilot") end
    local mission = sdk.get_managed_singleton("app.MissionManager")
    local gui = sdk.get_managed_singleton("app.GUIManager")
    local active = mission:call("get_IsActiveQuest")
    local id = goal.mission_id
    if cmd.resume and not joined and not (obs.playing and obs.quest_id == id) then
        return finish("blocked", "No matching hunt to resume")
    end
    if (active or obs.playing) and obs.quest_id and obs.quest_id ~= id then
        return finish("blocked", "Another quest is active: " .. tostring(obs.quest_id))
    end
    if not joined and obs.accepted_quest_id and obs.accepted_quest_id >= 0 and obs.accepted_quest_id ~= id then
        return finish("blocked", "A different quest has already been accepted")
    end
    if not joined and (obs.ending or obs.result) then return finish("blocked", "A previous quest is ending") end
    if joined then
        if obs.failed and outcome~="success" then outcome = "failed" end
        local director = mission:call("get_QuestDirector")
        if obs.success or (director and director:call("isQuestClearShowing")) then outcome = "success" end
        if obs.result or gui:call("isQuestResultFlowActive") then
            settled = true
            result_page_at=result_page_at or now
            local module = gui:call("getQuestResult")
            local info = module and module:call("get_QuestResult")
            if info and info:call("get_MissionId") == id then
                local ending = info:call("get_QuestEndType")
                local enums = sdk.find_type_definition("app.cQuestDirector.QUEST_END_TYPE")
                local result
                if ending == enums:get_field("CLEAR"):get_data(nil) then result = "success" end
                if ending == enums:get_field("FAILED"):get_data(nil) then result = "failed" end
                -- 0c9c62: for 0.41 s the same mission ID still carried
                -- ab5b83's failed record (1682420 ms). Never operate
                -- that stale result grid or replace the live verdict.
                if not result or now-result_page_at<.65 or (outcome and outcome~=result) then
                    if now-result_page_at>15 then return finish("unconfirmed","Conflicting quest results") end
                    return state("quest_end","Waiting for this hunt's result record")
                end
                outcome=result
                result_info = {mission_id=id, end_type=ending, clear_time_ms=info:call("get_ClearTime"),
                    members=info:call("get_JoinMemberNum"), weapon_type=info:call("get_MainWeaponType"),
                    failed_type=info:call("get_QuestFailedType")}
            end
            if outcome == "success" then
                reward_since = reward_since or now
                return collect_loot(now)
            end
            if outcome=="failed" and result_info and result_info.mission_id==id then
                return menu(now, "confirm", "Closing failed quest summary")
            end
            return state("quest_end", "Waiting for the game to identify the quest result")
        end
        -- e04d54 reached zero HP, then playing cleared before the success
        -- flag appeared. Once joined we must never re-enter departure logic.
        if not obs.playing and not settled and not outcome then
            transition_at = transition_at or now
            if now-transition_at > 20 then
                return finish("unconfirmed", "No final quest state after combat ended")
            end
            return state("quest_end", "Waiting for the game to confirm the outcome")
        end
        if not active and not obs.playing and (settled or not obs.success) then
            if outcome == "success" and settled and loot:settled() then
                return finish("complete", "Quest cleared, rewards received and results closed")
            end
            if outcome == "failed" then return finish("failed", "The game reported quest failure") end
            return finish("unconfirmed", "Quest ended without a verified clear and settlement")
        end
        if outcome == "success" or obs.success then return collect_loot(now) end
        if outcome or obs.ending or settled then return state("quest_end", "Waiting for quest results") end
    end
    if obs.playing and obs.quest_id == id then
        joined, transition_at, sent_at = true, nil, nil
        obs.arena = goal.stage_symbol == "ST401"
        observe_encounter(now, obs)
        obs.encounter_active = arrived_at ~= nil
        if obs.weapon_type ~= 0 then return finish("blocked", "Equip the Great Sword for this pilot") end
        if requested_operation=="hunt" and goal.asset_id=="600100" then
            local blocked,button=OfflineNotice.step(notice,gui,obs,now)
            if blocked then
                if policy.invalidate then policy:invalidate() end
                return state(button and "menu" or "waiting","Single-choice offline notification",button)
            end
        end
        if gui:call("isOpenFullScreenUI") then
            camp_meal = nil
            return state("waiting", "A game menu is open")
        end
        if not obs.target_found then
            if policy.invalidate then policy:invalidate() end
            camp_meal = nil
            missing_at = missing_at or now
            if arrived_at and now - missing_at < 5 then
                policy.charge_until = nil
                if policy.wake and policy.wake.run then
                    policy.wake.run = nil
                    return state("target_gap", "Release interrupted wake-up", {action="release"})
                end
                return state("target_gap", "Holding engagement while live target data returns")
            end
            arrived_at = nil
            if obs.mounted == false and now >= next_menu then
                next_menu = now + 5
                return state("travel", "Seikret tracking quest objective", {action="mount"})
            end
            return state("travel", "Waiting for assigned " .. goal.enemy_name)
        end
        missing_at = nil
        if camp_meal then
            local step = meal_input(now)
            if step then return step end
        end
        local safe_spawn = encounter==0 and obs.in_combat==false and obs.mounted==false
            and obs.drawn==false and not obs.damage_action and obs.distance and obs.distance>=45
        if opening_seed then
            if not safe_spawn or (obs.buffs and obs.buffs.seed and obs.buffs.seed>0) then
                opening_seed=false
            elseif not pending_use and obs.move_action_enabled==true
                and obs.hunter_action_name=="app.PlayerCommonAction.cIdle" then
                local bag=obs.inventory or {}
                -- Let the combat policy do its existing steak preparation first.
                local wants_meal=obs.max_health and obs.max_health<150 and (bag.well_done_steak or 0)>0
                    and not policy.meal_attempted
                    and not (cmd.config and cmd.config.items and cmd.config.items.well_done_steak==false)
                if not wants_meal then
                    opening_seed=false
                    if (obs.buffs or {}).seed==0 and (bag.might_seed or 0)>0 then
                        camp_meal={name="might_seed",deadline=now+7,next_read=now}
                        local step=meal_input(now)
                        if step then return step end
                    end
                end
            end
        end
        if safe_spawn and pending_use and pending_use.name=="might_seed" and pending_use.path=="camp_selected" then
            return state("travel","Waiting for the opening seed to take effect")
        end
        obs.item_pending = pending_use ~= nil
        obs.pending_item_name = pending_use and pending_use.name
        local intent, detail = policy:step(obs, now)
        local seed,key_,stage_=RideSupply.step(policy,obs,now,Items.cursor,intent,detail)
        if seed then
            local out=state("travel","Auto-route seed "..stage_,key_)
            if stage_=="use" then
                pending_use={name="might_seed",at=now,path="ride_selected",primary="use_selected",
                    hp=obs.health,max_health=obs.max_health,mounted=true,position=obs.player_position,
                    hunter_action=obs.hunter_action_name,count=obs.inventory.might_seed,timer=obs.buffs.seed}
                policy:reserve_item(obs,"might_seed",now)
                policy:item_dispatched("might_seed",now)
                out.item_request={name="might_seed",at=now,path="ride_selected",accepted=true,
                    primary="use_selected",mounted=true}
            end
            return out
        end
        if intent and intent.riding_seed then intent,detail=nil,"riding to target" end
        local selecting,key,stage=Edge.selection(policy,obs,now,Items.cursor,intent,detail)
        if selecting then
            local result=state("travel","Mounted whetstone "..(stage or "selection"),key)
            if stage=="use" then
                result.item_request={name="whetstone",at=now,path="mounted_selected",primary="use_selected",
                    mode="mounted",mounted=true,hunter_action=obs.hunter_action_name}
            end
            return result
        end
        local placing=barrel_input(now,intent)
        if placing then return placing end
        local rey_pad=goal.asset_id=="600100" and cmd.config and cmd.config.input_backend=="gamepad"
        if goal.enemy_symbol == "EM0002_00_0" or rey_pad then
            -- A flash can replace an ordinary approach during sustained flight.
            -- Leave the policy's attacks, emergency responses and heals alone.
            local allowed = not pending_use and not policy.charge_until and not obs.roar_frames_left
                and not obs.wakeup and not (obs.sneak_report and obs.sneak_report.handled)
                and not (obs.combat_plan and obs.combat_plan.prepare) and
                ((intent and not intent.side_item and (intent.action == "approach" or intent.action == "turn"))
                    or (detail == "input settling" and obs.slinger_aim_active == true))
            if rey_pad then
                local motion=intent and not intent.side_item and
                    (intent.action=="approach" or intent.action=="turn" or intent.action=="strafe")
                allowed=not pending_use and not policy.charge_until and not policy.offset_cast
                    and not (obs.air_rail and obs.air_rail.control)
                    and not obs.wakeup and not obs.roar_frames_left and not policy.sharpen_select
                    and not policy.sharpening and not (obs.sneak_report and obs.sneak_report.handled)
                    and (motion or not intent and (detail=="riding to target" or detail=="defending"
                         or detail=="input settling" or obs.slinger_aim_active==true))
            end
            if rey_pad and detail~="defending" and (not intent or intent.action~="strafe") then
                local hook,why=Pillar.step(policy,obs,now,allowed==true)
                if hook then return state("hunt",why,hook) end
            end
            local action, stage, report = flash:step(obs, now, allowed == true)
            obs.flash = report
            if rey_pad and report and report.keep_aim and allowed then
                return state(arrived_at and "hunt" or "travel",stage)
            end
            if action then return state(arrived_at and "hunt" or "travel", stage, action) end
        end
        return combat_input(now, intent, detail)
    end
    if joined then return state("quest_end", "Waiting for the assigned quest session") end
    if active or sent_at or obs.accepted_quest_id == id then
        sent_at = sent_at or now
        if sent_at and now - sent_at > 100 then return finish("blocked", "Departure did not reach the hunt") end
        return state("departing", "Waiting for quest " .. goal.asset_id .. " to start")
    end
    if not supply_done then
        local phase, report, intent = Supply.step(session,goal.asset_id)
        supply_report = report
        if phase == "waiting" then return state("supply", report.detail or "Checking pouch before departure", intent) end
        if phase == "blocked" then return finish("blocked", report.detail) end
        supply_done = true
    end
    local talking = (obs.hunter_action_name or ""):find("Talk", 1, true)
    if talking or gui:call("isOpenFullScreenUI") then
        return menu(now, "back", "Returning from quest counter to field")
    end
    if obs.weapon_type ~= 0 then return finish("blocked", "Equip the Great Sword for this pilot") end
    local ready, detail = Q.prepare(goal, requested_operation)
    if not ready then return finish("blocked", detail) end
    sent_at = now
    camp_note = Q.depart(goal, requested_operation)
    opening_seed = goal.asset_id=="600100" and requested_operation=="hunt"
        and not (cmd.config and cmd.config.input_backend=="gamepad")
        and not (cmd.config and cmd.config.items and cmd.config.items.might_seed==false)
    return state("departing", tostring(detail) .. " / " .. camp_note)
end
return M
