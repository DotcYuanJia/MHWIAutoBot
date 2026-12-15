-- Snapshot of the local hunter and the large monster assigned by this quest.
-- The only retained game object is the matched manage-info during this quest.
local Sensors = {}
local Targets = require("orange.targets")
local items = require("orange.items")
local threats = require("orange.threats")
local perf = require("orange.perf")
local intent_sensor = require("orange.intent_sensor")
local rey_sensor = require("orange.rey_sensor")
local emslot = require("orange.em_slot").read
local sneak = require("orange.sneak")
local rail = require("orange.rail_sensor")
local rocks = require("orange.rock_sensor")
local exposure = require("orange.exposure")
local openings
local cancel_windows = require("orange.cancel_windows")
local gs_sensor=require("orange.gs_sensor")
local function enum(name, symbol)
    local t = sdk.find_type_definition(name)
    local f = t and t:get_field(symbol)
    return f and f:get_data(nil)
end
local rey = enum("app.EnemyDef.ID", "EM0156_00_0")
local rathalos = enum("app.EnemyDef.ID", "EM0002_00_0")
local raw_wound = enum("app.cEmModuleScar.cScarParts.STATE", "RAW")
local damage_attr = enum("app.HunterDef.ACTION_ATTR", "DAMAGE")
local prone_attr = enum("app.HunterDef.ACTION_ATTR", "PRONE")
local supine_attr = enum("app.HunterDef.ACTION_ATTR", "SUPINE")
local smash_land_attr = enum("app.HunterDef.ACTION_ATTR", "SMASH_DAMAGE_LAND")
local just_guard_attr = enum("app.HunterDef.ACTION_ATTR", "JUST_GUARD")
local parry_success = enum("app.HunterDef.PARRY_STATE", "SUCCESS")
local first_target = enum("app.cEmModuleTarget.TARGET_ORDER", "FIRST")
local player_category = enum("app.TARGET_ACCESS_KEY.CATEGORY", "PLAYER")
local point_attack = enum("app.HunterDef.AIM_TYPE", "POINT_ATTACK")
local aim_option = enum("app.Option.ID", "CAMERA_AIM_TYPE_MELEE")
local slinger_aim = enum("app.HunterDef.AIM_TYPE", "SLINGER")
local slinger_option_id = enum("app.Option.ID", "CAMERA_AIM_TYPE_SLINGER")
local option_type = sdk.find_type_definition("app.OptionUtil")
local get_option = option_type and option_type:get_method("getOptionValue(app.Option.ID)")
local focus_option, next_option_poll = nil, 0
local slinger_option, next_slinger_poll = nil, 0
local cached_info, next_scan, target_proof = nil, 0, nil
local candidates = {}
local bound_goal, locked_uid, locked_address
local projected, project_request
local inventory_at, inventory = 0, nil
local aim_at, aim, facing = 0, nil, nil
local part_set
local aim_entity
local access_util = sdk.find_type_definition("app.TargetAccessKeyUtil")
local key_for = access_util and access_util:get_method("makeTargetAccessKey(app.CharacterBase)")

local function call(object, method, ...)
    if type(object) ~= "userdata" and type(object) ~= "table" then return nil end
    local ok, v = pcall(object.call, object, method, ...)
    if ok then return v end
end

local function field(object, name)
    if type(object) ~= "userdata" and type(object) ~= "table" then return nil end
    local ok, v = pcall(object.get_field, object, name)
    if ok then return v end
end

local function number(v)
    if type(v) == "number" and v == v and math.abs(v) < math.huge then return v end
end

local function point(v)
    if v and number(v.x) and number(v.y) and number(v.z) then
        return {x = v.x, y = v.y, z = v.z}
    end
end

local function health(manager)
    return number(call(manager, "get_Health")), number(call(manager, "get_MaxHealth"))
end

-- Draw API is render-thread only. Sequence ties the returned point to the
-- monster and the game camera used by the previous render callback.
if re and re.on_frame then
    re.on_frame(function()
        perf.render()
        local p = project_request
        if not p then return end
        project_request = nil
        local ok, v = pcall(function()
            return draw.world_to_screen(Vector3f.new(p.x, p.y, p.z))
        end)
        projected = ok and v and {x = v.x, y = v.y, at = p.at} or nil
    end)
end

local function hunter_data(obs,lean)
    local player = call(sdk.get_managed_singleton("app.PlayerManager"), "getMasterPlayer")
    local hunter = call(player, "get_Character")
    obs.player_ready = hunter ~= nil
    if not hunter then return end
    local transform = call(call(player, "get_Object"), "get_Transform")
    obs.player_position = point(call(transform, "get_Position"))
    obs.weapon_type = number(call(hunter, "get_WeaponType"))
    obs.drawn = call(hunter, "get_IsWeaponOn")
    local hunter_ctx = call(hunter, "get_HunterContext")
    obs.aim_type = number(call(hunter_ctx, "get_AimType"))
    obs.aim_active = call(hunter_ctx, "get_IsAim")
    if obs.aim_active ~= nil and obs.aim_type ~= nil and point_attack then
        obs.focus_active = obs.aim_active == true and obs.aim_type == point_attack
    end
    local now = os.clock()
    if get_option and aim_option and now >= next_option_poll then
        local ok, value = pcall(get_option.call, get_option, nil, aim_option)
        focus_option = ok and number(value) or nil
        next_option_poll = now + 5
    end
    obs.melee_aim_option = focus_option
    local hunter_action = call(call(hunter, "get_BaseActionController"), "get_CurrentAction")
    if hunter_action then obs.hunter_action_name = hunter_action:get_type_definition():get_full_name() end
    local layer = call(call(hunter, "get_MotionComponent"), "getLayer", 0)
    obs.hunter_action_frame = number(call(layer, "get_Frame"))
    obs.hunter_motion_id = number(call(layer, "get_MotionID"))
    obs.hunter_motion_bank_id = number(call(layer, "get_MotionBankID"))
    local handling = call(hunter, "get_WeaponHandling")
    if obs.weapon_type == 0 then
        obs.charge_level = number(call(handling, "get_ChargeLevel"))
        obs.just_charge = call(handling, "isJustChargeTiming")
        obs.max_charge = call(handling, "isMaxCharge")
        obs.charge_time_rate = number(call(handling, "get_ChargeTimeRate"))
        obs.charge_type = number(call(handling, "get_ChargeType"))
        obs.charge_timer = number(field(handling, "_ChargeTimer"))
        obs.parry_state = number(call(handling, "get_ParryState"))
        if parry_success and obs.parry_state then
            obs.parry_success = obs.parry_state==parry_success
            if obs.parry_success or (obs.hunter_action_name or ""):find("ParrySlashHit",1,true) then
                local other=call(handling,"get_ParryTarget")
                if other then obs.parry_target_address=tostring(other:get_address()) end
            end
        end
        if obs.playing == true and obs.drawn == true then
            obs.cancel_pre_dodge = cancel_windows.pre(hunter, "dodge")
            obs.cancel_pre_guard = cancel_windows.pre(hunter, "guard")
        end
    end
    obs.mounted = call(hunter, "get_IsPorterRiding")
    if obs.drawn==true or (obs.hunter_motion_bank_id==20 and obs.weapon_type==0) then
        gs_sensor.sample(obs,hunter,false,lean)
    end
    obs.in_combat = call(hunter, "get_IsCombat")
    local status = call(hunter, "get_HunterStatus")
    local stamina = call(status, "get_Stamina")
    obs.stamina = number(call(stamina, "get_Stamina"))
    obs.max_stamina = number(call(stamina, "get_MaxStamina"))
    if obs.stamina and obs.max_stamina and obs.max_stamina > 0 then
        obs.stamina_ratio = obs.stamina / obs.max_stamina
    end
    local edge = call(handling, "get_Kireaji")
    obs.sharpness = number(call(edge, "get_CurrentValue"))
    obs.sharpness_color = number(call(edge, "get_CurrentType"))
    obs.sharpness_max_color = number(call(edge, "get_MaxKireajiType"))
    obs.sharpness_full = call(edge,"get_IsMaxKireaji")
    obs.guard_active = call(call(hunter, "get_GuardSafetySpace"), "get_IsGuard")
    obs.move_action_enabled = call(hunter, "checkEnableMoveAction")
    local attr = "isActionAttrCurrentAction(app.HunterDef.ACTION_ATTR)"
    if damage_attr then obs.damage_action = call(hunter, attr, damage_attr) end
    if just_guard_attr then obs.just_guard_action = call(hunter, attr, just_guard_attr) end
    if obs.playing == true and obs.mounted == false then
        obs.porter_call_enabled = call(hunter, "isEnablePorterCall()")
        local prone = prone_attr and call(hunter, attr, prone_attr)
        local supine = supine_attr and call(hunter, attr, supine_attr)
        local landed = smash_land_attr and call(hunter, attr, smash_land_attr)
        if prone == true or supine == true or landed == true then
            obs.prone = true
            obs.prone_source = prone == true and "PRONE" or supine == true and "SUPINE" or "SMASH_DAMAGE_LAND"
        elseif prone == false and supine == false and landed == false then
            obs.prone = false
        end
    end
    local hm = call(call(status, "get_Health"), "get_HealthMgr")
    obs.health, obs.max_health = health(hm)
    if obs.health and obs.max_health and obs.max_health > 0 then
        obs.health_ratio = obs.health / obs.max_health
    end
    return hunter
end

local function clear_target(keep_identity)
    part_set=nil
    openings=nil
    rail.reset()
    threats.reset()
    intent_sensor.reset()
    rey_sensor.reset()
    sneak.reset_readings()
    cached_info, target_proof = nil, nil
    if not keep_identity then locked_uid, locked_address = nil, nil end
    aim, aim_at, aim_entity, facing, candidates = nil, 0, nil, nil, {}
    projected, project_request, next_scan = nil, nil, 0
end

local function find_target(now, obs, goal, director)
    if cached_info and now < next_scan then
        local c,holder,em,b = Targets.inspect(cached_info)
        if Targets.compatible(c,goal) and Targets.matches_instance(c,locked_uid,locked_address) then
            return cached_info,holder,em,b,c
        end
        cached_info, next_scan = nil, 0
    end
    if now < next_scan then return end
    next_scan=now+2
    local seen,n
    cached_info,target_proof,seen,n=Targets.find(goal,locked_uid,locked_address,director)
    candidates=seen or {}
    obs.species_candidates_count=n
    if not cached_info then return end
    local c,holder,em,b=Targets.inspect(cached_info)
    if not Targets.compatible(c,goal) then cached_info=nil;return end
    if type(c.uid)=="number" and c.uid>=0 then locked_uid=c.uid end
    locked_address=c.address or locked_address
    next_scan=now+5
    return cached_info,holder,em,b,c
end

local function geometry(p, t, mat)
    local dx, dy, dz = t.x - p.x, t.y - p.y, t.z - p.z
    local distance = math.sqrt(dx * dx + dy * dy + dz * dz)
    if not mat then return distance end
    local fx, fz = -mat[2].x, -mat[2].z
    if fx*fx + fz*fz < 0.001 or dx*dx + dz*dz < 0.0001 then return distance end
    -- REFramework FreeCam uses local -Z forward and +X right.
    return distance, math.deg(math.atan(fx*dz - fz*dx, fx*dx + fz*dz))
end

local function project_root(obs, now)
    local t = obs.target_position
    project_request = {x = t.x, y = t.y, z = t.z, at = now}
    if projected and now - projected.at < 0.25 then
        obs.screen_x, obs.screen_y = projected.x, projected.y
    end
end

local function hunter_bearing(obs, hunter)
    local p, target = obs.player_position, obs.target_position
    if not p or not target then return end
    -- The same hunter transform's +Z was calibrated against forward travel
    -- in 3c3715, f7bbbb, c5a2e1 and de485c. Training uses this world basis too.
    local transform = call(call(hunter, "get_GameObject"), "get_Transform")
    local matrix = call(transform, "get_WorldMatrix")
    local axis = matrix and matrix[2] or call(transform, "get_AxisZ")
    if not axis or not number(axis.x) or not number(axis.z) then return end
    local ax, az = axis.x, axis.z
    local dx, dz = target.x-p.x, target.z-p.z
    if ax*ax+az*az < 0.001 or dx*dx+dz*dz < 0.0001 then return transform end
    obs.facing_bearing_deg = math.deg(math.atan(ax*dz-az*dx, ax*dx+az*dz))
    obs.hunter_forward_sign = 1
    return transform
end

local function joint_position(transform, name)
    return point(call(call(transform, "getJointByName", name), "get_Position"))
end

local function read_flight(browser, enemy)
    local fly,ground=call(browser,"get_IsFly"),call(browser,"get_IsGround")
    local char_fly,char_ground=call(enemy,"isStateFly"),call(enemy,"isStateGround")
    local function pair(f,g)
        if type(f)=="boolean" and type(g)=="boolean" and f~=g then return f end
    end
    local a,b=pair(fly,ground),pair(char_fly,char_ground)
    if (type(fly)=="boolean" and type(char_fly)=="boolean" and fly~=char_fly)
        or (type(ground)=="boolean" and type(char_ground)=="boolean" and ground~=char_ground) then return end
    if a~=nil then return a,b~=nil and "browser_and_character" or "browser" end
    if b~=nil then return b,"character" end
end

local function camera_angles(matrix, head)
    if not matrix or not head then return end
    local origin=point(matrix[3])
    if not origin then return end
    local x,y,z=head.x-origin.x,head.y-origin.y,head.z-origin.z
    if x*x+y*y+z*z<0.0001 then return end
    local function component(axis)
        local v=point(axis)
        if not v then return end
        local length=math.sqrt(v.x*v.x+v.y*v.y+v.z*v.z)
        if length>0.001 then return (x*v.x+y*v.y+z*v.z)/length end
    end
    local right,up,back=component(matrix[0]),component(matrix[1]),component(matrix[2])
    if not right or not up or not back then return end
    return math.deg(math.atan(right,-back)),math.deg(math.atan(up,math.sqrt(right*right+back*back))),back<0
end

local function observe_facing(info, em, browser, hunter, root, p, anatomy)
    local transform = call(call(info, "get_Object"), "get_Transform")
    local head = anatomy and joint_position(transform, "Head") or nil
    local neck = anatomy and joint_position(transform, anatomy=="rey_dau" and "Neck3" or "Neck2") or nil
    local observed = {head = head}
    if head and neck and geometry(root, head) < 30 and geometry(root, neck) < 30 then
        local fx, fz = head.x - neck.x, head.z - neck.z
        local dx, dz = p.x - head.x, p.z - head.z
        local length = math.sqrt(fx*fx + fz*fz)
        if length > 0.1 then
            observed.forward_x,observed.forward_z=fx/length,fz/length
            local along, across = (fx*dx + fz*dz) / length, (fx*dz - fz*dx) / length
            observed.angle = math.deg(math.atan(math.abs(across), along))
            observed.along, observed.offset = along, math.abs(across)
            observed.signed_offset = across
        end
    end
    if key_for and hunter then
        local key = call(browser, "get_HostilityTarget")
        if not call(key, "get_Valid") then key = call(browser, "getHighestHateTarget") end
        if call(key, "get_Valid") then
            local ok, player = pcall(key_for.call, key_for, nil, hunter)
            if ok and call(player, "get_Valid") then
                observed.hostile_to_player = call(key, "Equals(app.TARGET_ACCESS_KEY)", player)
            end
        end
    end
    local targeting = emslot(em, "Target")
    if call(targeting, "get_IsCharacterTarget") == true then
        local pos = point(call(targeting, "get_TargetPosition"))
        if pos then observed.target_error = geometry(p, pos) end
        if first_target then
            local key = call(targeting, "getTarget(System.Boolean, app.cEmModuleTarget.TARGET_ORDER)", false, first_target)
            if call(key, "get_Valid") then
                observed.target_category = number(emslot(key,"Category"))
                -- Inputs are restricted to the offline local hunter. Companion
                -- hunters and the Palico have distinct NPC and OTOMO keys.
                if observed.target_category and player_category then
                    observed.target_is_player = observed.target_category == player_category
                end
            end
        end
    end
    return observed, transform
end

local sword_committed = {
    ["app.Wp00Action.cIdleToCharge"]=true, ["app.Wp00Action.cCharge"]=true,
    ["app.Wp00Action.cStrongCharge"]=true, ["app.Wp00Action.cSpiritCharge"]=true,
    ["app.Wp00Action.cVerticalSlash"]=true, ["app.Wp00Action.cStrongVerticalSlash"]=true,
    ["app.Wp00Action.cSpiritVerticalSlash"]=true, ["app.Wp00Action.cSpiritVerticalSlash2"]=true,
}

local function aim_point(browser, p, root, transform, head, previous, now, anatomy, hunter_action,em,enemy,owner)
    local nearest, nearest_distance, nearest_reachable
    local retained, head_point, center_point
    local points={}
    local function consider(position, kind, index, alternative)
        local pos = point(position)
        if not pos or geometry(root, pos) > 30 then return end
        points[#points+1]={position=pos,kind=kind,index=index}
        if alternative then return end
        local d = geometry(p, pos)
        local height = pos.y - p.y
        local reachable = height >= -1 and height <= 3.7
        local candidate = {position = pos, kind = kind, index = index, distance = d, reachable = reachable}
        if previous and previous.kind == kind and previous.index == index then retained = candidate end
        if kind=="head" then head_point=candidate end
        if kind=="body_center" then center_point=candidate end
        if not nearest or (reachable and not nearest_reachable)
                or (reachable == nearest_reachable and d < nearest_distance) then
            nearest, nearest_distance, nearest_reachable = candidate, d, reachable
        end
    end
    local function pick()
        if nearest then
            local exposed=nearest.kind=="active_head" or nearest.kind=="active_weak_point" or nearest.kind=="open_wound"
            local committed=(anatomy=="rathalos" or anatomy=="rey_dau") and sword_committed[hunter_action]
            -- Re-read the moving joint on every sample. Only keep its identity
            -- while the joint is still in the vertically reachable band.
            if not exposed and committed and retained and retained.reachable and retained.distance<=6.5 then
                nearest=retained
            elseif not exposed and (anatomy=="rathalos" or anatomy=="rey_dau") and head_point and head_point.reachable
                    and head_point.distance<=5 and head_point.distance<=nearest.distance+(anatomy=="rey_dau" and 1.0 or 1.5) then
                nearest=head_point
            elseif not exposed and anatomy=="rathalos" and nearest.kind=="tail"
                    and center_point and center_point.reachable and center_point.distance<=5
                    and center_point.distance<=nearest.distance+0.9 then
                nearest=center_point
            elseif retained and retained.reachable and (not exposed or nearest.kind==retained.kind)
                    and retained.distance<=nearest.distance+(now-previous.since<0.45 and 2 or 0.8) then
                nearest=retained
            end
        end
        if nearest then
            local same = previous and nearest.kind == previous.kind and nearest.index == previous.index
            nearest.since = same and previous.since or now
        end
        return nearest
    end
    -- The sole weak-point definition in em0156_00_param_parts (patch 012)
    -- links to HEAD, GUID ccd93f03-0c35-4992-86dd-c92bb6a603f3.
    local ok,diag=pcall(exposure.read,em,browser,head,root,raw_wound,anatomy=="rey_dau",consider,enemy,owner)
    openings=ok and diag or {error=tostring(diag)}
    -- Keep the baseline selector observable, but collect every supported
    -- joint before returning. The chosen part is not the monster identity.
    local early=nearest_reachable and nearest_distance<=8
    if not anatomy then
        if not nearest then consider(call(browser, "get_ModelCenterPos"), "body_center") end
        if not nearest then consider(root, "body_root") end
        return pick(),points
    end
    -- Both checked species bind Head, L/R_IndexW2, and L/R_Foot0 in their
    -- own RCOL body sets. Other species use their game-reported points above.
    consider(head, "head",nil,early)
    consider(joint_position(transform, "L_IndexW2"), "left_wing",nil,early)
    consider(joint_position(transform, "R_IndexW2"), "right_wing",nil,early)
    -- EM0002_00 Tail request 6 binds Tail0,2,3,4,5,6. Include distal
    -- positions while hovering; the target/root and flight action are unchanged.
    if anatomy=="rathalos" then
        -- The game's body center was a usable short-range aim point on the
        -- ground in b054e0. At airborne height it must not displace a foot.
        local center=point(call(browser,"get_ModelCenterPos"))
        if center and center.y-p.y>=-1 and center.y-p.y<=3.7 and geometry(p,center)<=5 then
            consider(center,"body_center",nil,early)
        end
        consider(joint_position(transform, "Tail4"), "tail", 4,early)
        consider(joint_position(transform, "Tail6"), "tail", 6,early)
    end
    -- The LegLeft0/LegRight0 hit shapes bind to L_Foot0/R_Foot0 in the
    -- same Rey Dau body collider. Keep accessible head/wing meat first.
    local retain_foot=previous and (previous.kind=="left_foot" or previous.kind=="right_foot")
    local main,main_d,main_reachable=nearest,nearest_distance,nearest_reachable
    local collect_only=early or (nearest_reachable and nearest_distance<=5 and not retain_foot)
    consider(joint_position(transform,"L_Foot0"),"left_foot",nil,collect_only)
    consider(joint_position(transform,"R_Foot0"),"right_foot",nil,collect_only)
    if main_reachable and main_d<=5 then nearest=main end
    return pick(),points
end

local function monster_data(obs, now, hunter, goal, director, lean)
    local info, holder, em, browser, candidate = find_target(now, obs, goal, director)
    obs.target_found = info ~= nil
    if not info then
        threats.reset()
        rail.reset()
        intent_sensor.reset()
        rey_sensor.reset()
        obs.target_candidates = candidates
        aim, aim_at, facing = nil, 0, nil
        return
    end
    obs.target_id, obs.target_legendary, obs.target_role = candidate.species, candidate.legendary, candidate.role
    obs.target_unique_index = candidate.uid
    local is_rey = rey~=nil and obs.target_id==rey
    obs.target_profile = is_rey and "rey_dau" or "generic"
    local anatomy=is_rey and "rey_dau" or (rathalos~=nil and obs.target_id==rathalos and "rathalos" or nil)
    obs.target_anatomy=anatomy
    if obs.target_unique_index and obs.target_unique_index ~= aim_entity then
        aim_entity, aim, aim_at, facing = obs.target_unique_index, nil, 0, nil
    end
    obs.target_proof = target_proof
    obs.target_story_id = candidate.story
    obs.target_position = point(call(info, "get_Pos"))
    obs.target_hp, obs.target_max_hp = health(call(call(holder, "get_Chara"), "get_HealthManager"))
    local p, t = obs.player_position, obs.target_position
    local mat = call(sdk.get_primary_camera(), "get_WorldMatrix")
    local hunter_transform
    if p and t then
        obs.distance, obs.bearing_deg = geometry(p, t, mat)
        project_root(obs, now)
        hunter_transform=hunter_bearing(obs, hunter)
    end
    if call(info, "get_CharacterValid") ~= true or not p or not t then
        threats.reset()
        rail.reset()
        intent_sensor.reset()
        rey_sensor.reset()
        aim, aim_at, facing = nil, 0, nil
        return
    end
    local enemy = call(info, "get_Character")
    if obs.distance and obs.distance < 75 then
        -- The counter is owned by this monster. A rise confirms an activation
        -- on this instance. Use hunter action and hit records to assess attribution.
        obs.target_parry_activated_count = number(call(browser, "get_ParryActivatedCount"))
        obs.weak_damage_action=call(browser,"get_IsWeakDamageAction")
        if now >= aim_at then
            local ok, angles, transform = pcall(observe_facing, info, em, browser, hunter, t, p, anatomy)
            facing = ok and angles or nil
            if facing then facing.at = now end
            if facing and anatomy=="rey_dau" and transform and obs.distance<21
                and (call(browser,"get_IsSleep")==true or call(browser,"get_IsSleepSelf")==true) then
                facing.horns={}
                for _,name in ipairs({"L_Horn1","R_Horn1"}) do
                    local tip=joint_position(transform,name)
                    if tip and facing.head and geometry(facing.head,tip)<6 then
                        facing.horns[#facing.horns+1]={name=name,pos=tip}
                    end
                end
                -- The sleeping wing can fold over the head. The ordinary
                -- aim point tracks IndexW2 only. Keep both ends for wake-up.
                facing.wings={}
                for _,side in ipairs({"L_","R_"}) do
                    local a=joint_position(transform,side.."IndexW1")
                    local b=joint_position(transform,side.."IndexW2")
                    if a and b and facing.head and geometry(facing.head,a)<18 and geometry(a,b)<12 then
                        facing.wings[#facing.wings+1]={side=side,a=a,b=b}
                    end
                end
            end
            if facing and (anatomy=="rathalos" or anatomy=="rey_dau") then
                facing.airborne,facing.flight_source=read_flight(browser,enemy)
            end
            -- Real joints seen in this hunter's Tail2/Tail5 damage records.
            -- Keep them out of the default wound/head selector. The
            -- initiative planner alone can nominate a rear attack line.
            if facing and transform and anatomy=="rey_dau" and obs.quest_asset_id=="650002"
                and obs.distance<18 and obs.mounted==false then
                facing.tail2=joint_position(transform,"Tail2")
                facing.tail5=joint_position(transform,"Tail5")
            end
            if obs.distance < 25 then
                local read, best, points = pcall(aim_point, browser, p, t, transform, facing and facing.head, aim, now, anatomy,
                                         obs.hunter_action_name,em,enemy,call(info,"get_Object"))
                aim = read and best or nil
                part_set = read and points or nil
            else
                aim = nil
            end
            aim_at = now + 0.12
        end
        if facing then
            if now-facing.at<=.18 and (facing.tail2 or facing.tail5) then
                obs.tail_joints={base=facing.tail2,tip=facing.tail5,age=now-facing.at}
            end
            -- A sleeping wyvern can present its tail as the nearest part.
            -- Keep an independent, age-limited Head joint for wake-up spacing.
            if facing.head and now-facing.at <= .18 and geometry(t,facing.head) < 30 then
                obs.head_position, obs.head_age = facing.head, now-facing.at
                if facing.horns then obs.horn_points=facing.horns end
                if facing.wings then obs.sleep_wings=facing.wings end
                obs.head_distance, obs.head_bearing_deg = geometry(p, facing.head, mat)
                obs.head_height = facing.head.y-p.y
                if obs.facing_bearing_deg and obs.bearing_deg and obs.head_bearing_deg then
                    obs.head_facing_bearing_deg = (obs.facing_bearing_deg + obs.head_bearing_deg - obs.bearing_deg + 180)%360-180
                end
            end
            obs.head_facing_player_deg = facing.angle
            obs.head_axis_offset, obs.head_axis_along = facing.offset, facing.along
            if now-facing.at<=.18 then obs.head_axis_signed=facing.signed_offset end
            obs.hostile_target_is_player = facing.hostile_to_player
            obs.enemy_target_category = facing.target_category
            if facing.target_category then obs.enemy_target_age=now-facing.at end
            obs.targeting_player = facing.target_is_player
            obs.enemy_target_distance_to_player = facing.target_error
            if anatomy=="rathalos" or anatomy=="rey_dau" then
                obs.target_airborne,obs.target_airborne_source=facing.airborne,facing.flight_source
                if now-facing.at<=0.16 and facing.head and geometry(t,facing.head)<30 then
                    local yaw,pitch,in_front=camera_angles(mat,facing.head)
                    if yaw~=nil and pitch~=nil then
                        obs.flash_yaw_deg,obs.flash_pitch_deg=yaw,pitch
                        obs.flash_target_in_front,obs.flash_aim_source=in_front,"head_joint"
                        obs.flash_aim_age=now-facing.at
                    end
                end
            end
        end
        if anatomy=="rathalos" or anatomy=="rey_dau" then
            if type(obs.drawn)=="boolean" and type(obs.aim_active)=="boolean" and obs.aim_type~=nil and slinger_aim then
                obs.slinger_aim_active=not obs.drawn and obs.aim_active and obs.aim_type==slinger_aim
            end
            if now>=next_slinger_poll and get_option and slinger_option_id then
                local ok,v=pcall(get_option.call,get_option,nil,slinger_option_id)
                slinger_option=ok and (v==0 or v==1) and v or nil
                next_slinger_poll=now+5
            end
            obs.slinger_aim_option=slinger_option
        end
        if aim and obs.distance < 25 then
            obs.exposure=openings
            obs.aim_kind, obs.aim_position = aim.kind, aim.position
            obs.aim_reachable = aim.reachable
            obs.aim_index, obs.aim_since = aim.index, aim.since
            obs.aim_age = math.max(0,now - (aim_at - 0.12))
            obs.aim_distance, obs.aim_bearing_deg = geometry(p, aim.position, mat)
            obs.aim_height = aim.position.y - p.y
            if part_set and anatomy and obs.aim_age<=.20 then
                obs.aim_candidates,obs.aim_candidate_uid={},obs.target_unique_index
                for _,q in ipairs(part_set) do
                    local d,b=geometry(p,q.position,mat)
                    obs.aim_candidates[#obs.aim_candidates+1]={kind=q.kind,index=q.index,
                        distance=d,bearing_deg=b,height=q.position.y-p.y,age=obs.aim_age}
                end
            end
        end
    else
        aim, aim_at, facing = nil, 0, nil
    end
    local object = call(info, "get_Object")
    if object then obs.target_object_address = tostring(object:get_address()) end
    sneak.observe(browser,hunter,obs,facing,mat,now)
    intent_sensor.conditions(browser,em,obs,now)
    if is_rey then rocks.observe(obs,now,call,point,enum,mat,camera_angles,field) end
    local action = call(enemy, "getCurrentAction")
    if action then obs.action_name = action:get_type_definition():get_full_name() end
    if obs.action_name and obs.action_name:find("Sleep",1,true) then
        obs.sleep_active = call(browser,"get_IsSleep")
        obs.sleep_self = call(browser,"get_IsSleepSelf")
    end
    intent_sensor.observe(enemy,em,obs,now)
    rey_sensor.read(enemy,em,obs,now)
    local layer = call(call(enemy, "get_MotionComponent"), "getLayer", 0)
    obs.motion_id = number(call(layer, "get_MotionID"))
    obs.motion_bank_id = number(call(layer, "get_MotionBankID"))
    obs.action_frame = number(call(layer, "get_Frame"))
    if is_rey and obs.distance and obs.distance<=45 then
        local speed=number(call(layer,"get_Speed"))
        if speed and speed>=.45 and speed<=1.65 then obs.motion_speed=speed end
        if obs.motion_bank_id==50 and obs.motion_id then
            local node=call(layer,"get_HighestWeightMotionNode")
            if node then
                obs.motion_leaf={bank=number(call(node,"get_MotionBankID")),id=number(call(node,"get_MotionID")),
                    frame=number(call(node,"get_Frame")),motion_frame=number(call(node,"get_MotionFrame")),
                    weight=number(call(node,"get_Weight")),finish=number(call(node,"get_EndFrame")),
                    tree_end=number(call(layer,"get_EndFrame"))}
            end
        end
    end
    rail.sample(obs,now,lean)
    if obs.distance and (obs.distance<=40 or obs.beam_events and obs.distance<=70) then
        local ok,err=pcall(threats.sample,enemy,obs,now,hunter_transform,hunter,lean)
        if not ok then obs.body_attack_read_error=tostring(err) end
    else
        threats.reset()
    end
end

function Sensors.sample(combat_readings, goal, lean, prior)
    -- Q.resolve returns a fresh goal per controller session, including two
    -- successive runs of the same mission. Do not inherit the former UID.
    if goal ~= bound_goal then clear_target(); bound_goal=goal end
    local mission = sdk.get_managed_singleton("app.MissionManager")
    local flow = sdk.get_managed_singleton("app.GameFlowManager")
    local obs = {
        loading = call(flow, "get_Loading"),
        playing = call(mission, "get_IsPlayingQuest"),
        ending = call(mission, "get_IsQuestEndShowing"),
        result = call(mission, "get_IsQuestResult"),
        success = call(mission, "get_IsQuestSuccessFreePlayTime"),
        failed = call(mission, "get_IsFixQuestFailed"),
        quest_id = number(call(call(mission, "get_ActiveQuestData"), "get_MissionId")),
        accepted_quest_id = number(call(mission, "get_AcceptedQuestID")),
    }
    obs.selected_mission_id = goal and goal.mission_id or nil
    obs.quest_asset_id = goal and goal.asset_id or nil
    local same_assignment = goal and (obs.quest_id == goal.mission_id or obs.quest_id == nil or obs.quest_id < 0)
    if obs.loading then
        clear_target(same_assignment)
        inventory, inventory_at = nil, 0
        return obs
    end
    local hunter = hunter_data(obs,lean)
    if obs.player_ready and sdk.get_primary_camera then
        local mat=call(sdk.get_primary_camera(),"get_WorldMatrix")
        if mat and mat[2] then
            local x,z=-mat[2].x,-mat[2].z
            if x*x+z*z>.001 then obs.camera_yaw_deg=math.deg(math.atan(z,x)) end
        end
    end
    if combat_readings ~= false and goal and type(goal.mission_id)=="number" and obs.playing == true and obs.quest_id == goal.mission_id then
        local now = os.clock()
        -- Threat geometry runs before this tick's combat observation.
        if prior and prior.sheathe_rate and obs.weapon_type==0 then obs.sheathe_rate=prior.sheathe_rate end
        monster_data(obs, now, hunter, goal, call(mission,"get_QuestDirector"),lean)
        if now >= inventory_at then
            inventory, inventory_at = items.available(), now + 0.5
        end
        obs.inventory = inventory
        if obs.mounted then
            local porters = sdk.get_managed_singleton("app.PorterManager")
            local porter = call(call(porters, "getMasterPlayerPorter"), "get_Character")
            obs.mount_navigating = call(call(porter, "get_NaviController"), "get_IsNavigating")
            local result = call(call(porter, "get_Context"), "get_NavigationResult")
            obs.mount_destination = point(call(result, "get_NavigationPos"))
        end
    else
        clear_target(same_assignment and (combat_readings == false or obs.playing == nil))
        inventory, inventory_at = nil, 0
    end
    return obs
end

return Sensors
