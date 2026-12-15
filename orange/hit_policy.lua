local Attention=require("orange.rey_target")
-- Consume geometric evidence only for the assigned on-foot hunt. The
-- motion fallback remains available for incomplete or out-of-date frames.
local P={}
P.route=require("orange.hit_forecast").route
local guardable={[0]=true,[1]=true,[2]=true,[6]=true,[7]=true,[8]=true,[12]=true}
local sweep={[86]=true,[87]=true}
local permits={[225]=true,[226]=true,[86]=true,[87]=true,[128]=true,[129]=true,
    [78]=true,[79]=true,[256]=true,[257]=true,[96]=true,[99]=true}
function P.read(o,now)
    local q=o.hit_forecast
    if not q or not q.at or now<q.at or now-q.at>.08 or not o.target_unique_index
        or q.uid~=o.target_unique_index or not Attention.assigned(o) or o.target_profile~="rey_dau"
        or o.target_legendary~=2 or o.weapon_type~=0 or o.target_found~=true
        or o.mounted or o.damage_action or o.prone or o.loading or o.ending or o.result or o.wakeup
        or q.state=="disabled" or q.state=="stale" or o.body_attack_read_error then return end
    if q.source=="active" then
        if o.body_attack_at~=q.at or (o.body_attack_shapes or 0)<1 or (q.total or 0)>o.body_attack_shapes then return end
    elseif q.source=="joints" then
        local slam=o.motion_bank_id==50 and (o.motion_id==315 or o.motion_id==316)
            and q.from==o.motion_id and q.destination==o.motion_id-14 and q.request==9 and q.danger_set==9
            and q.total==24 and (o.action_name or ""):match("[%.%+]cBladeSlam$")
        if q.state~="preview_risk" or q.tracks~=q.total or (q.total or 0)<1 or not q.entry
            or (o.body_attack_shapes or 0)>0 or o.motion_bank_id~=2 and not slam then return end
    else return end
    return q
end
function P.guardable(q) return q and guardable[q.danger_set] end
function P.threat(q)
    if not q then return end
    if q.eta then
        -- A modelled pre-key is a warning, never a confirmed contact.
        if q.source=="joints" then
            local early_slam=q.danger_set==9 and (q.from==315 or q.from==316)
            return q.eta<=(early_slam and .127 or .17),q.eta
        end
        return true,q.eta
    end
    if q.state=="separated" and q.complete then return false end
    if q.overlap or q.source=="active" and q.gap and q.gap<=.12 then return true,0 end
end
local function mobile(o,h)
    if o.move_action_enabled~=true or o.guard_active then return false end
    return h=="cIdle" or h=="cRun" or h=="cMove" or h=="cDash" or h=="cWalk" or h=="cRunStop"
        or h=="cAimIdle" or h=="cAimWalk" or h=="cMoveStop" or h=="cAttackToWalk" or h=="cAttackToWalkLater"
end
function P.choose(o,q,h,delay,locked)
    if not q or locked or o.guard_active or o.enemy_intent and o.enemy_intent.change_requested then return end
    if q.source=="active" and q.complete and q.state=="separated" then
        -- At most return an attack at the end of a single physical
        -- window. Never use separation to dismiss a future return pass.
        if q.advance_clear and permits[o.motion_id] and q.window_end and q.window_end<=.115
            and (o.aim_decision or {}).ready and not o.storm and not o.ground_events
            and not o.rey_chain and not sweep[o.motion_id] and o.motion_id~=96 and o.motion_id~=99
            and (o.health_ratio or 0)>.40 then return "press" end
        if mobile(o,h) and P.route(q,"walk") and q.walk.clear then return "walk" end
        -- No move is needed to avoid a high or receding pass. Save the
        -- roll and keep a legal buffered action alive for the next tick.
        return "watch"
    end
    if not q.eta then return end
    if q.source=="active" and q.eta>=.14 and mobile(o,h) and P.route(q,"walk")
        and q.walk.clear and (q.walk.margin or 1)>.24 then return "walk" end
    local behind=math.abs(o.facing_bearing_deg or 180)>80
    if q.source=="active" and q.entry and delay and o.drawn and guardable[q.danger_set]
        and not behind and not q.flank and math.abs(q.impact_angle or q.angle or o.facing_bearing_deg or 180)<46
        and (o.stamina_ratio or 0)>.23 and q.entry>=delay-.035 then
        if q.entry>delay+.085 and q.complete and mobile(o,h) then return "wait_guard" end
        if q.entry<=delay+.085 then return "guard" end
    end
    if q.tracks and q.tracks>0 and P.route(q,"roll") then return "roll" end
end
return P
