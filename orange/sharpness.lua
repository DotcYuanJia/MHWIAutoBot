local ReyTarget=require("orange.rey_target")
-- Compare color before remaining units. On ab5b83 25 white became
-- 695 blue: a larger raw value alone need not mean an improvement.
local Edge={}
local migrating=require("orange.rider").travel

function Edge.travel(o,selecting)
    if o.mounted~=true or o.mount_navigating~=true or o.drawn~=false or (o.distance or 0)<(selecting and 68 or 90) then return false end
    if o.in_combat==false then return true end
    -- In 0c9c62, get_IsCombat stayed high throughout a 130 m zone
    -- change. Only recognize the assigned Rey's known migration clips.
    local move=(o.action_name or ""):match("^app%.Em0156_00Action[%.%+](c[%w_]+)$")
    return o.in_combat==true and o.target_found and o.target_profile=="rey_dau"
        and ReyTarget.assigned(o) and migrating[move]
        and not (o.enemy_intent and o.enemy_intent.change_requested)
end

function Edge.observe(c,o,now)
    local color,top,value=o.sharpness_color,o.sharpness_max_color,o.sharpness
    if o.mounted==false then c.sharpen_attempts=0 end
    if top~=nil and color==top and value and o.sharpness_full then
        c.full_edge=value
    end
    local job=c.sharpening
    if not job then return end
    local lost=not o.playing or o.loading or o.target_unique_index~=job.uid
        or (o.health_ratio or 0)<=0 or now<job.at
    local changed=not lost and color and (color>job.color or
        color==job.color and value and value>job.value and o.sharpness_full==true)
    local name=(o.hunter_action_name or ""):match("([%w_]+)$")
    if name=="cUseItemToishi" then job.started=true end
    local done=changed or lost or now-job.at>8 or not o.mounted
    o.sharpening={before=job.color,units_before=job.value,elapsed=now-job.at,
        started=job.started,after=color,units_after=value,
        state=changed and "confirmed" or done and "unconfirmed" or "pending"}
    if done then
        c.sharpening=nil
        c.sharpen_after=now+(changed and 30 or 18)
    end
end

function Edge.request(c,o,now,h)
    if not o.playing or not o.target_found or not o.target_unique_index or o.weapon_type~=0
        or not Edge.travel(o) or (o.health_ratio or 0)<.50 or o.item_pending or c.rescue
        or o.damage_action or o.loading or (o.body_attack_shapes or 0)>0
        or (h~="cPorterRideRun" and h~="cPorterRideDash")
        or c.sharpening or (c.sharpen_attempts or 0)>=2 or now<(c.sharpen_after or 0) or now<(c.next_item or 0)
        or (c.config.items and c.config.items.whetstone==false) then return end
    local color,top,value=o.sharpness_color,o.sharpness_max_color,o.sharpness
    if not color or not top or not value or color<0 or top<0 or value<0 or o.sharpness_full then return end
    if not (color<top or color==top and c.full_edge and c.full_edge>0 and value<=.45*c.full_edge) then return end
    c.sharpen_after=now+12
    c.sharpen_attempts=(c.sharpen_attempts or 0)+1
    return {action="use_item",item="whetstone",item_mode="mounted",riding_maintenance=true}
end

function Edge.sent(c,o,now)
    c.sharpening={at=now,uid=o.target_unique_index,color=o.sharpness_color,value=o.sharpness}
end

return Edge
