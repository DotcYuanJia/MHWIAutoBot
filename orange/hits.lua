-- Count damage notifications from the local hunter to the matching quest target.
-- playHitMarkEffect receives the calculated damage and HitInfo together.
local Hits = {}
local ReyTarget = require("orange.rey_target")
local Wake = require("orange.wakeup")
local mission_id, species, rank, record_parts
local installed, hook_error = false, nil
local tracking, unique, sample_time, inside = nil, nil, 0, false
local count, total, last_time, last_damage, last_action = 0, 0, nil, nil, nil
local events = {}
local sleep_target, sleep_hit, sleep_anatomy
local recent={}

-- Record the first callback, even when two contacts fall between samples.
-- A joint match is evidence about the struck collider. Camera aim alone
-- never identifies which part took the damage.
local function contact(hit, proof)
    local owner = hit:call("get_DamageOwner")
    local head = owner:call("get_Transform"):call("getJointByName", "Head")
    if not head then return end
    local p, h = hit:call("get_Position"), head:call("get_Position")
    if p and h then
        proof.head_error = math.sqrt((p.x-h.x)^2+(p.y-h.y)^2+(p.z-h.z)^2)
        if sleep_hit==proof and proof.head_error<60 then
            proof.contact_from_head={x=p.x-h.x,y=p.y-h.y,z=p.z-h.z}
        end
    end
    for _,method in ipairs({"get_DamageJointA","get_DamageJointB"}) do
        local joint = hit:call(method)
        if joint then
            local ok,name=pcall(joint.call,joint,"get_Name")
            if ok and type(name)=="string" then
                proof[method=="get_DamageJointA" and "joint_a" or "joint_b"]=name
            end
        end
        if joint and joint:get_address() == head:get_address() then
            proof.head_joint = true
            return
        end
    end
end

local function is_target(owner)
    if not owner then return false end
    if tostring(owner:get_address()) == tracking then return true end
    if type(unique) ~= "number" or unique < 0 then return false end
    local enemy = owner:call("getComponent(System.Type)", sdk.typeof("app.EnemyCharacter"))
    local holder = enemy and enemy:get_field("_Context")
    local em = holder and holder:call("get_Em")
    return em and em:call("get_EmID") == species and (rank==nil or em:call("get_LegendaryID")==rank)
        and em:call("get_UniqueIndex") == unique
end

local function record(args)
    events.mark = events.mark+1
    if not tracking or os.clock()-sample_time > 0.8 then return end
    local calc = sdk.to_managed_object(args[3])
    local hit = sdk.to_managed_object(args[4])
    if not calc or not hit then return end
    local amount = calc.FinalDamage
    if type(amount) ~= "number" then amount = calc:call("get_FinalDamage") end
    if type(amount) ~= "number" or not (amount > 0 and amount < math.huge) then return end
    events.positive = events.positive+1
    local attacker = hit:call("getActualAttackOwner")
    local player = sdk.get_managed_singleton("app.PlayerManager"):call("getMasterPlayer")
    local hunter = player and player:call("get_Character")
    local master = hunter and hunter:call("get_GameObject")
    if not attacker or not master or master:get_address() ~= attacker:get_address() then return end
    events.master = events.master+1
    if not is_target(hit:call("get_DamageOwner")) then return end
    events.target = events.target+1
    local manager = sdk.get_managed_singleton("app.MissionManager")
    local quest = manager and manager:call("get_ActiveQuestData")
    if not quest or quest:call("get_MissionId") ~= mission_id or not manager:call("get_IsPlayingQuest") then return end

    local controller = hunter:call("get_BaseActionController")
    local action = controller and controller:call("get_CurrentAction")
    last_action = action and action:get_type_definition():get_full_name() or nil
    count, total = count+1, total+amount
    last_time, last_damage = os.clock(), amount
    local sleeper=sleep_target and sleep_target==tracking and not sleep_hit
    if sleeper or record_parts then
        local proof={index=count, action=last_action, damage=amount, at=last_time,uid=unique}
        if sleeper then sleep_hit=proof end
        pcall(function()
            local data=hit:call("get_DamageData")
            if data then proof.part_index=data:call("get_PartsIndex") end
        end)
        pcall(function()
            local col=hit:call("get_DamageCollidable")
            local data=col and col:call("get_UserData")
            if data and data:get_type_definition():get_full_name()~="app.col_user_data.DamageParamEm" then
                data=data:call("get_ParentUserData")
            end
            if not data or data:get_type_definition():get_full_name()~="app.col_user_data.DamageParamEm" then return end
            local runtime=data:call("get_RuntimeData")
            if runtime then proof.collider_part=runtime:get_field("_PartsIndex") end
            local parts=data:call("get_Parts")
            if parts then proof.part_category=parts:call("get_Category") end
        end)
        -- The local EmParamParts arrays for em0002_00 and em0156_00 both
        -- identify index 0 as HEAD. Hitbox request IDs differ by species.
        -- INDEX_CATEGORY.PARTS=0; WEAK_POINT=1 uses a separate index space.
        if (sleeper and sleep_anatomy=="rathalos" or species==23)
            and proof.part_category==0 and proof.part_index==0
            and (proof.collider_part==nil or proof.collider_part==0) then
            proof.head_part=true
        end
        pcall(function()
            local direct=hit:call("get_AttackOwner")
            if direct then proof.direct_hunter=direct:get_address()==master:get_address() end
            local data=hit:call("get_AttackData")
            if data then proof.attack_type=data:get_type_definition():get_full_name() end
        end)
        pcall(contact,hit,proof)
        if record_parts then
            if #recent>=8 then table.remove(recent,1) end
            recent[#recent+1]=proof
        end
    end
end

local function install()
    local marks = sdk.find_type_definition("app.cEnemyStockDamage.mcEnemyHitMarkManager")
    local method = assert(marks:get_method("playHitMarkEffect(app.cEnemyStockDamage.cCalcDamage, app.HitInfo)"))
    sdk.hook(method, function(args)
        if inside then
            local ok, err = pcall(record, args)
            if not ok then hook_error = tostring(err) end
        end
        -- Returning nil runs the original. No argument or object is changed.
    end, function(retval) return retval end)
    installed = true
end

local tried = false
function Hits.suspend()
    recent={}
    -- Losing foreground briefly pauses input, but the same controller still
    -- owns this hunt. Disconnect the callback without resetting its counters.
    tracking, unique, sample_time = nil, nil, 0
    sleep_target, sleep_hit = nil, nil
end

function Hits.reset()
    Hits.suspend()
    inside = false
end

function Hits.observe(obs)
    record_parts=ReyTarget.assigned(obs)
    if not tried then
        tried = true
        local ok, err = pcall(install)
        if not ok then hook_error = tostring(err) end
    end
    obs.hit_hook_ready = installed
    obs.hit_hook_error = hook_error
    tracking, unique = nil, nil
    if obs.playing ~= true or type(obs.selected_mission_id)~="number" or obs.quest_id ~= obs.selected_mission_id then
        inside = false
        return
    end
    if not inside or mission_id~=obs.selected_mission_id then
        recent={}
        mission_id = obs.selected_mission_id
        inside = true
        count, total, last_time, last_damage, last_action = 0, 0, nil, nil, nil
        events = {mark=0, positive=0, master=0, target=0}
    end
    sample_time = os.clock()
    if installed and not obs.loading and obs.target_found and type(obs.target_id)=="number"
        and obs.target_proof and type(obs.target_object_address) == "string" then
        species,rank = obs.target_id,obs.target_legendary
        tracking = obs.target_object_address
        unique = obs.target_unique_index
    end
    obs.hit_tracking = tracking ~= nil
    if tracking and Wake.loop(obs) and Wake.sleeping(obs) then
        if sleep_target ~= tracking then sleep_hit = nil end
        sleep_target, sleep_anatomy = tracking, obs.target_anatomy
    else
        sleep_target = nil
    end
    obs.sleep_first_hit = sleep_hit
    if tracking and record_parts then
        for i=#recent,1,-1 do
            local q=recent[i]
            if q.uid~=unique or sample_time<q.at or sample_time-q.at>.42 then table.remove(recent,i) end
        end
        if #recent>0 then obs.hit_parts=recent end
    end
    if installed then
        obs.hit_count, obs.hit_damage = count, total
        obs.hit_events = events
        obs.last_hit_time, obs.last_hit_damage, obs.last_hit_action = last_time, last_damage, last_action
        obs.last_hit_age = last_time and sample_time-last_time or nil
    end
end

return Hits
