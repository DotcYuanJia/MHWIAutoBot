local Attention=require("orange.rey_target")
-- A plan is scoped to the current target and current clip. Recompute it from
-- the latest sample so a flinch, knockdown or replaced request cancels it.
local routes = require("orange.attack_routes")
local Plan = {}
local namespaces = {rathalos="Em0002_00Action", rey_dau="Em0156_00Action"}

local function short_name(full, namespace)
    if type(full) ~= "string" then return end
    return full:match("^app%." .. namespace .. "[%.%+](c[%w_]+)$")
end

local function fresh(now, sample, age)
    return type(sample) == "number" and sample <= now and now-sample <= age
end

local function next_kind(name)
    if name == "cRoar" or name == "cRoarFly" or name == "cRoarDiscover" or name == "cRoarDiscoverFly" then
        return "roar"
    end
    if name:find("Breath") or name:find("Burner") or name:find("Railgun") then return "follow_shot" end
    if name:find("Bite") or name:find("Scratch") or name:find("Kick") or name:find("Blade")
        or name:find("Slash") or name:find("TailAttack") then return "follow_melee" end
end

local function native_cue(obs, now, namespace, action)
    local q = obs.enemy_intent
    if q and q.change_requested and fresh(now,q.sample_at,.11) and fresh(now,q.first_seen,.35) then
        local next_name = short_name(q.next_name, namespace)
        if next_name and next_name ~= action then
            local kind = next_kind(next_name)
            if kind then return {source="queued", kind=kind, next=next_name} end
            -- A live request for a reaction supersedes a statistical attack.
            return nil, true
        end
    end
    local state = obs.enemy_state
    -- e04d54: the browser reported combat during cQuickTurn, about one
    -- second before cRoarDiscover. Waking from sleep also toggles combat:
    -- never treat the boolean transition alone as a committed roar.
    if state and state.combat_player and fresh(now,state.combat_started_at,1.15)
        and (action=="cQuickTurn" or action=="cTurnQuick") then
        local branch = routes[obs.target_anatomy].COMBAT_BEGIN
        return {source="combat_turn",kind="roar",sign="COMBAT_BEGIN",
            next=obs.target_airborne and branch.air or branch.ground}
    end
    local edge = state and state.last_sign_edge
    if not edge or not fresh(now, edge.at, .35) or state.sign_name ~= edge.name then return end
    -- Native StateSignParam chooses the long roar for these two events.
    -- No early block on ANGRY_END/TIRED_RECOVER/AREA_MOVE_BEGIN (short roar).
    if (edge.name == "ANGRY_BEGIN" and state.angry and not state.angry_skip_sign)
        or (edge.name == "COMBAT_BEGIN" and state.combat_player) then
        local branch = routes[obs.target_anatomy][edge.name]
        local predicted
        if obs.target_airborne ~= nil then predicted = obs.target_airborne and branch.air or branch.ground end
        return {source="state_sign", kind="roar", sign=edge.name, next=predicted}
    end
end

function Plan.read(obs, now)
    local species = obs.target_anatomy
    local namespace = namespaces[species]
    if not namespace or not obs.target_found or not obs.target_unique_index or obs.target_unique_index < 0
        or obs.mounted or not obs.distance or obs.distance > 45 or obs.ending or obs.result
        or (obs.target_hp and obs.target_hp <= 0) then return end
    local action = short_name(obs.action_name, namespace)
    if not action or action:find("^cDie") or action:find("Roar") then return end
    local frame = obs.action_frame
    if type(frame) ~= "number" or frame < 0 then return end
    local bank, id = math.tointeger(obs.motion_bank_id), math.tointeger(obs.motion_id)
    local rule = bank and id and routes[species][action .. "/" .. bank .. "/" .. id]
    local native, replaced = native_cue(obs,now,namespace,action)
    if replaced then return end
    if native and not action:find("Damage") and (not rule or native.next ~= rule.next) then
        return native
    end
    if rule and frame <= rule.boundary + math.max(6, 2*rule.mad) then
        local remaining = math.max(0, rule.boundary-frame)
        local plan = {source=native and "queue_and_route" or "route", kind=rule.kind,
            next=rule.next, bank=rule.bank, motion=rule.motion, transition_frames=remaining,
            event_frames=remaining+rule.trigger, matches=rule.matches, total=rule.total}
        if action=="cDoubleKickTurnBackFly" and species=="rathalos" then
            local params = routes.rathalos.double_kick
            plan.kick_speed = obs.distance >= params.range and params.fast or params.slow
        end
        return plan
    end
    -- Both ground and aerial approaches use Rathalos's long landing stream.
    -- Its attack track fires at 143. Do not re-enter during the windup.
    if species=="rathalos" and (action=="cFireBurnerLandingStartFly" or action=="cFireBurnerLandingStart")
        and obs.motion_bank_id==2 and obs.motion_id==306 and frame<143 then
        return {source="motion",kind="projectile",motion=306,event_frames=143-frame}
    end
end

-- Turn an early cue into a reversible choice. Roll/guard release timing stays
-- with the existing contact solver. No guard is sent just for a likely branch.
function Plan.prepare(obs, plan)
    if not plan or not obs.bearing_deg or obs.damage_action then return end
    if plan.kind=="recover" or plan.kind=="topple" then return end
    if plan.kind=="roar" then return obs.distance<=20 and "align" or nil end
    local close = plan.kind=="melee" or plan.kind=="follow_melee"
    -- Reserve half a second of lateral clearance at the kick's native speed.
    local reach = plan.kick_speed and (5 + .5 * plan.kick_speed) or (close and 13 or 36)
    if obs.distance > reach then return end
    if obs.targeting_player == false or (Attention.player(obs)==false
        and obs.head_facing_player_deg and obs.head_facing_player_deg > 55) then return end
    if plan.event_frames and plan.event_frames > 85 and plan.motion ~= 306 then return end
    if plan.kind == "follow_melee" or plan.kind=="follow_shot" then
        -- A previous move predicts a family, not a hit. A short cut remains
        -- possible from the flank while the next swing is still undecided.
        if obs.head_facing_player_deg and obs.head_facing_player_deg > 75 then return end
        if plan.transition_frames and plan.transition_frames > 42 then return end
    end
    return close and "sidestep" or "cross"
end

return Plan
