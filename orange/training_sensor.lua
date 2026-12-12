-- Read-only. The explicit training controller owns the sample cadence; this
-- module does not register callbacks, press inputs, or retain character refs.
local Training = {}
local cancel_windows = require("orange.cancel_windows")
local gs_sensor=require("orange.gs_sensor")

local function call(o, method, ...)
    if o == nil then return nil end
    local ok, value = pcall(o.call, o, method, ...)
    if ok then return value end
end
local function field(o, name)
    if not o then return nil end
    local ok, value = pcall(o.get_field, o, name)
    if ok then return value end
end
local function symbol(type_name, field_name)
    local t = sdk.find_type_definition(type_name)
    local f = t and t:get_field(field_name)
    return f and f:get_data(nil)
end
local common = symbol("app.HunterDef.CANCEL_MOTION_SEQUENCE", "COMMON")
local weapon = symbol("app.HunterDef.CANCEL_MOTION_SEQUENCE", "WP")
local dmg = symbol("app.HunterDef.ACTION_ATTR", "DAMAGE")
local dodge = symbol("app.HunterDef.ACTION_ATTR", "DODGE")
local perfect_guard = symbol("app.HunterDef.ACTION_ATTR", "JUST_GUARD")
local aim_option_id = symbol("app.Option.ID", "CAMERA_AIM_TYPE_MELEE")
local combo_now = symbol("app.cGUIActionGuideController.COMBO_HISTORY", "NOW")
local combo_before = symbol("app.cGUIActionGuideController.COMBO_HISTORY", "BEFORE")
local barrel = symbol("app.EnemyDef.ID", "EM0165_00_0")
local option_t = sdk.find_type_definition("app.OptionUtil")
local option_get = option_t and option_t:get_method("getOptionValue(app.Option.ID)")
local porter_util = sdk.find_type_definition("app.PorterUtil")
local training_get = porter_util and porter_util:get_method("isInTrainingArea()")
local next_option_at, focus_option = 0, nil
local cached_barrel, next_barrel_poll = nil, 0
local cancel_specs = {
    dodge = {named = "CancelIndex_Dodge"},
    guard = {named = "CancelIndex_Guard"},
    tackle = {action = "TACKLE"},
    strong_slash = {action = "STRONG_VERTICAL_SLASH"},
    true_slash = {action = "SPIRIT_VERTICAL_SLASH"},
    strong_charge = {action = "STORNG_CHARGE"},
    true_charge = {action = "SPIRIT_CHARGE"},
}
local cancel_cache, cancel_origins = {}, {}
local track_slots, track_owner, next_track_poll = nil, nil, 0

local function static_value(type_name, member)
    local t = sdk.find_type_definition(type_name)
    if not t then return end
    local f = t:get_field(member)
    if f then return f:get_data(nil) end
    local m = t:get_method("get_" .. member)
    if m then return m:call(nil) end
end

local function part(v, name)
    return call(v, "get_" .. name) or field(v, name)
end
local function action_pair(v)
    return part(v, "Category") or field(v, "_Category"), part(v, "Index") or field(v, "_Index")
end

local function resolve_cancel(name)
    local spec = cancel_specs[name]
    if spec.named then
        local value = cancel_windows.record(name)
        if value then return value, "named_common_track" end
        return nil, "named_common_track_unavailable"
    end
    -- Match the actual target ACTION_ID, independent of enum size/order.
    local wanted = static_value("app.Wp00Action.SetID", spec.action)
    local cat, index = action_pair(wanted)
    local track_id = symbol("app.motion_track.Wp00Cancel.WP00", spec.action)
    local sequence = symbol("app.HunterDef.CANCEL_MOTION_SEQUENCE", "WP")
    local tracks = static_value("app.motion_track.Wp00Cancel", "ActionToCancelIndexTable_Wp00")
    if not tracks then return nil, "weapon_table_unavailable" end
    local n = tracks:get_size()
    if n > 128 then return nil, "weapon_table_unexpected_size" end
    local found, by_track, action_matches, track_matches, valid = nil, nil, 0, 0, 0
    for i=0,n-1 do
        local record = tracks:get_element(i)
        if call(record, "get_Valid") == true then
            valid = valid + 1
            local c, k = action_pair(part(record, "_ActionID"))
            if c ~= nil and k ~= nil and cat ~= nil and index ~= nil and c == cat and k == index then
                action_matches, found = action_matches + 1, record
            end
            -- A track may describe several action variants, so its ActionID
            -- can legitimately be (-1,-1). Its named cancel index and WP
            -- sequence remain independent, verifiable identifiers.
            if track_id and sequence and part(record, "_CancelIndex") == track_id
                and part(record, "_MotionSequenceID") == sequence then
                track_matches, by_track = track_matches + 1, record
            end
        end
    end
    if action_matches == 1 then return found, "matched_destination_action_id" end
    if track_matches == 1 then return by_track, "matched_named_weapon_track" end
    return nil, string.format("weapon_table_%d_valid_%d_action_matches_%d_track_matches_%d",
                              n, valid, action_matches, track_matches)
end

local function live_cancel(obs, hunter, name)
    local supporter = part(hunter, "_HunterMotionSupporter")
    local tracks = part(supporter, "_WeaponCancelMotionSeq")
    if not tracks then return end
    local owner = hunter:get_address()
    if owner ~= track_owner then track_slots, track_owner, next_track_poll = nil, owner, 0 end
    if not track_slots then
        local now = os.clock()
        if now < next_track_poll then return end
        next_track_poll = now + 2
        local n = tracks:get_size()
        if n > 32 then return end
        local slots = {}
        for i=0,n-1 do
            local track = tracks:get_element(i)
            if track and track:get_type_definition():get_full_name() == "app.motion_track.Wp00Cancel" then
                slots[#slots+1] = i
            end
        end
        if #slots > 0 then track_slots = slots end
    end
    if not track_slots or #track_slots > 3 then return end
    local spec = cancel_specs[name]
    local open = spec.action and ("_" .. spec.action) or (name == "dodge" and "_Dodge" or "_Guard")
    local pre = spec.action and ("_Pre_" .. spec.action) or (name == "dodge" and "_PreDodge" or "_Pre_Guard")
    for _, i in ipairs(track_slots) do
        local track = tracks:get_element(i)
        if track then
            local p, o = part(track, pre), part(track, open)
            if type(p) == "boolean" and type(o) == "boolean" then
                if #track_slots == 1 then
                    obs.cancel_live_slot, obs.cancel_live_pre, obs.cancel_live_open = i, p, o
                else
                    obs.cancel_live_slots = obs.cancel_live_slots or {}
                    obs.cancel_live_slots[#obs.cancel_live_slots+1] = {slot=i, pre=p, open=o}
                end
            end
        end
    end
end

local function specific_cancel(obs, hunter, name)
    if not cancel_specs[name] then return end
    local read, err = pcall(live_cancel, obs, hunter, name)
    if not read then obs.cancel_live_error = tostring(err) end
    if cancel_cache[name] == nil then
        local ok, value, origin = pcall(resolve_cancel, name)
        cancel_cache[name] = ok and value or false
        cancel_origins[name] = ok and origin or "cancel_table_read_error"
    end
    local value = cancel_cache[name]
    obs.cancel_probe, obs.cancel_probe_bound = name, value ~= false
    obs.cancel_probe_source = cancel_origins[name]
    if not value then return end
    obs.cancel_target_category, obs.cancel_target_action = action_pair(part(value, "_ActionID"))
    obs.cancel_track_index = part(value, "_CancelIndex")
    obs.cancel_track_layer = part(value, "_ActionLayer")
    obs.cancel_track_sequence = part(value, "_MotionSequenceID")
    obs.cancel_pre = call(hunter, "checkPreCancelMotion(app.ACTION_CANCEL_INDEX)", value)
    -- The TDB does not document the Boolean argument of checkCancelMotion.
    -- Actual execution/cancel acceptance comes from the observed transition.
end

local function action(obs, controller, prefix)
    local a = call(controller, "get_CurrentAction")
    if a then obs[prefix .. "_action"] = a:get_type_definition():get_full_name() end
    local id = call(controller, "get_CurrentActionID")
    obs[prefix .. "_category"] = call(id, "get_Category")
    obs[prefix .. "_index"] = call(id, "get_Index")
end

local function layer(obs, motion, index, prefix)
    local l = call(motion, "getLayer", index)
    obs[prefix .. "motion_id"] = call(l, "get_MotionID")
    obs[prefix .. "motion_bank_id"] = call(l, "get_MotionBankID")
    obs[prefix .. "motion_frame"] = call(l, "get_Frame")
    obs[prefix .. "motion_end_frame"] = call(l, "get_EndFrame")
    obs[prefix .. "motion_speed"] = call(l, "get_Speed")
end

local function combo(obs, history, index, prefix)
    if not history or index == nil then return end
    local ok, data = pcall(function()
        if index < history:get_size() then return history:get_element(index) end
    end)
    if ok and data then
        obs[prefix .. "_hits"] = call(data, "get_HitCnt") or field(data, "HitCnt")
        obs[prefix .. "_damage"] = call(data, "get_DamageValue") or field(data, "DamageValue")
    end
end

local function point(v)
    if v and type(v.x) == "number" and type(v.y) == "number" and type(v.z) == "number" then
        return {x = v.x, y = v.y, z = v.z}
    end
end
local function bearing(x, z, dx, dz)
    if x*x+z*z > 0.001 and dx*dx+dz*dz > 0.001 then
        return math.deg(math.atan(x*dz-z*dx, x*dx+z*dz))
    end
end

local function target(obs, player, now)
    local transform = call(call(player, "get_Object"), "get_Transform")
    obs.player_position = point(call(transform, "get_Position"))
    if not barrel then return end
    if now >= next_barrel_poll then
        next_barrel_poll, cached_barrel = now+2, nil
        local enemies = sdk.get_managed_singleton("app.EnemyManager")
        local only = call(enemies, "findEnemyList_EmID(app.EnemyDef.ID)", barrel)
        if only and only:get_size() == 1 then cached_barrel = only:get_element(0) end
    end
    local em = call(call(cached_barrel, "get_Context"), "get_Em")
    if call(em, "get_EmID") ~= barrel or call(cached_barrel, "get_CharacterValid") ~= true then return end
    obs.dummy_id = barrel
    obs.dummy_position = point(call(cached_barrel, "get_Pos"))
    local p, q = obs.player_position, obs.dummy_position
    if not p or not q then return end
    local dx, dy, dz = q.x-p.x, q.y-p.y, q.z-p.z
    obs.dummy_distance = math.sqrt(dx*dx+dy*dy+dz*dz)
    local cam = call(sdk.get_primary_camera(), "get_WorldMatrix")
    if cam then obs.dummy_bearing_deg = bearing(-cam[2].x, -cam[2].z, dx, dz) end
    local mat = call(transform, "get_WorldMatrix")
    if mat then obs.dummy_hunter_bearing_deg = bearing(mat[2].x, mat[2].z, dx, dz) end
    local enemy = call(cached_barrel, "get_Character")
    local current = call(enemy, "getCurrentAction")
    if current then obs.dummy_action = current:get_type_definition():get_full_name() end
end

function Training.sample(cancel_target)
    local flow = sdk.get_managed_singleton("app.GameFlowManager")
    local obs = {loading = call(flow, "get_Loading")}
    if obs.loading then
        cached_barrel, next_barrel_poll = nil, 0
        return obs
    end
    local pm = sdk.get_managed_singleton("app.PorterManager")
    local cache = call(call(pm, "get_CacheHolder"), "get_IsInTrainingArea")
    obs.training_cache = call(cache, "get_Value")
    local guide = call(sdk.get_managed_singleton("app.GUIManager"), "get_ActionGuide")
    obs.training_hud = call(guide, "get_IsTrainingArea")
    obs.in_training = obs.training_cache
    if obs.training_cache == nil and guide and training_get then
        local ok, value = pcall(training_get.call, training_get, nil)
        if ok and type(value) == "boolean" and value == obs.training_hud then
            obs.in_training = value
        end
    end
    if obs.in_training ~= true then
        cached_barrel, next_barrel_poll = nil, 0
        return obs
    end
    local players = sdk.get_managed_singleton("app.PlayerManager")
    local info = call(players, "getMasterPlayer")
    local hunter = call(info, "get_Character")
    obs.player_ready = hunter ~= nil
    if not hunter then return obs end
    local now = os.clock()
    local ok, err = pcall(target, obs, info, now)
    if not ok then obs.dummy_read_error = tostring(err) end
    if option_get and aim_option_id and now >= next_option_at then
        local ok, value = pcall(option_get.call, option_get, nil, aim_option_id)
        focus_option, next_option_at = ok and value or nil, now + 5
    end
    obs.melee_aim_option = focus_option
    local ctx = call(hunter, "get_HunterContext")
    obs.aim_type, obs.aim_active = call(ctx, "get_AimType"), call(ctx, "get_IsAim")
    obs.weapon_type = call(hunter, "get_WeaponType")
    obs.drawn = call(hunter, "get_IsWeaponOn")
    action(obs, call(hunter, "get_BaseActionController"), "base")
    action(obs, call(hunter, "get_SubActionController"), "sub")
    local motion = call(hunter, "get_MotionComponent")
    obs.layer_count = call(motion, "getLayerCount")
    if type(obs.layer_count) == "number" then
        if obs.layer_count >= 1 then layer(obs, motion, 0, "") end
        if obs.layer_count >= 2 then layer(obs, motion, 1, "sub_") end
    end
    local handling = call(hunter, "get_WeaponHandling")
    if obs.weapon_type == 0 then
        obs.charge_level = call(handling, "get_ChargeLevel")
        obs.charge_type = call(handling, "get_ChargeType")
        obs.charge_timer = call(handling, "get__ChargeTimer") or field(handling, "_ChargeTimer")
        obs.charge_time_rate = call(handling, "get_ChargeTimeRate")
        obs.just_charge = call(handling, "isJustChargeTiming")
        obs.max_charge = call(handling, "isMaxCharge")
        if type(cancel_target) == "string" then specific_cancel(obs, hunter, cancel_target) end
        gs_sensor.sample(obs,hunter,true)
    end
    local stamina = call(hunter, "get_HunterStamina")
    obs.stamina, obs.max_stamina = call(stamina, "get_Stamina"), call(stamina, "get_MaxStamina")
    local guard = call(hunter, "get_GuardSafetySpace")
    obs.guard_active = call(guard, "get_IsGuard")
    obs.active_guard = call(guard, "get_IsActiveGuard")
    obs.move_action_enabled = call(hunter, "checkEnableMoveAction")
    if common then obs.cancel_common = call(hunter, "isAnyCancel", common) end
    if weapon then obs.cancel_weapon = call(hunter, "isAnyCancel", weapon) end
    local attr = "isActionAttrCurrentAction(app.HunterDef.ACTION_ATTR)"
    if dmg then obs.damage_action = call(hunter, attr, dmg) end
    if dodge then obs.dodge_action = call(hunter, attr, dodge) end
    if perfect_guard then obs.just_guard_action = call(hunter, attr, perfect_guard) end
    -- This is the training HUD's own combo readout. Its NOW counter rolls
    -- into BEFORE at combo end; neither value is a session-wide hit total.
    obs.combo_state = call(guide, "get_ComboHistoryState")
    obs.combo_displayed = call(guide, "get_IsTrainingComboDisplay")
    local history = call(guide, "get_ComboHistoryData") or field(guide, "_ComboHistoryData")
    if history then
        local ok_count, count = pcall(function() return history:get_size() end)
        if ok_count then obs.combo_history_slots = count end
    end
    combo(obs, history, combo_now, "combo")
    combo(obs, history, combo_before, "previous_combo")
    return obs
end

return Training
