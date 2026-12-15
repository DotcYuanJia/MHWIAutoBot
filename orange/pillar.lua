local ReyTarget=require("orange.rey_target")
-- Field interaction only. Do not change a gimmick, monster or damage
-- value. A live selected GameObject must verify the LT+B hook.
local P={}
local abs=math.abs
local free={cIdle=true,cRun=true,cDash=true,cDashStop=true,cRunStop=true,cWalk=true,
    cWalkStop=true,cSlingerAim=true,cSlingerAimWalk=true,cAimIdle=true}
function P.step(c,o,t,allow)
    local q=o.rock_scan
    if not c or not allow or c.pillar_fired or not q or q.status~="loaded"
        or not q.uid or q.uid_target~=o.target_unique_index or not o.target_found
        or not ReyTarget.assigned(o) or o.target_id~=23 or o.target_legendary~=2 or not o.playing
        or o.drawn~=false or o.mounted~=false or not o.in_combat or o.weapon_type~=0
        or o.damage_action or o.prone or o.wakeup or o.item_pending or o.ending or o.loading
        or q.launched or q.slinger==false or not q.at or t<q.at or t-q.at>.105
        or not (q.slinger==true and q.break_component or q.id==242 and q.pos
            and (q.source=="icon" or q.source=="live") and (q.nearest or 99)<.25
            and o.target_airborne==false)
        or q.gap>5.8 or q.above< -4.5 or q.above>8 or q.distance<9 or q.distance>26
        or (o.health_ratio or 0)<.5 or o.storm or o.rail_escape or o.ground_escape
        or o.beam_risk or o.ground_events or (o.body_attack_shapes or 0)>0 or o.body_attack_read_error
        or o.hit_forecast and (o.hit_forecast.eta or o.hit_forecast.entry)
        or o.slinger_aim_option~=0 or not q.in_front or not q.yaw or not q.pitch
        or abs(q.yaw)>58 or abs(q.pitch)>78 then return end
    local h=(o.hunter_action_name or ""):match("([%w_]+)$")
    if not free[h] and not o.slinger_aim_active then return end
    local s=c.pillar_plan
    if not s or s.uid~=q.uid or s.enemy~=q.uid_target or t<s.last or t-s.last>.18 then
        if t<(c.pillar_after or 0) then return end
        c.pillar_plan={at=t,last=t,uid=q.uid,enemy=q.uid_target,gap=q.gap}
        return
    end
    local dt=t-s.last
    if dt<=0 then return end
    local away=(q.gap-s.gap)/dt
    s.gap,s.last=q.gap,t
    if t-s.at>1.04 or away>4.5 or q.gap+math.max(0,away)*.75>6.6 then
        c.pillar_after,c.pillar_plan=t+6,nil
        return
    end
    if o.slinger_aim_active and q.targeted and q.slinger==true and abs(q.yaw)<12 and abs(q.pitch)<13 then
        c.pillar_fired=true
        o.pillar_response={state="requested",uid=q.uid,gap=q.gap}
        return {action="hook_pillar",duration=.124},"hook selected grounding pillar"
    end
    o.pillar_response={state="align",uid=q.uid,gap=q.gap}
    return {action="slinger_aim",degrees=q.yaw*.7,pitch=q.pitch*.82},"aim at measured grounding pillar"
end
return P
