-- Input selection, observed startup, and a hunter damage callback are
-- different events. The Python worker adds the dispatch receipt.
local L={}
local starts={cIdleToCharge=true,cWpMoveOn=true,cCharge=true,cStrongCharge=true,
    cSpiritCharge=true,cVerticalSlash=true,cStrongVerticalSlash=true,cSpiritVerticalSlash=true,
    cSideSlash=true,cTackle=true,cParryCharge=true,cIdleToParryCharge=true,cUpSlash=true,
    cPenetrateSlashHigh=true,cStealthAttack=true,cStealthJumpAttack=true,
    cParrySlash=true,cParrySlashForward=true,cCloseMove=true,cCloseSlash=true,
    cSpiritSideSlash=true,cStrongSideSlash=true,cStrike=true,cPenetrateSlash=true,cPenetrateSlashR=true,
    cPenetrateSlashHit=true,cPenetrateSlashHitWeak=true,cPenetrateSlashFinishWeak=true}
local attack={attack=true,charge=true,focus_strike=true,offset=true,secondary=true,sneak_attack=true}
local defensive={dodge=true,guard=true,tackle=true}
local function short(s)return type(s)=="string" and s:match("([%w_]+)$") or nil end

function L.reset(c)
    c.order_pending,c.ordinary_charge,c.pursuit,c.expected_defense,c.timeline=nil,nil,nil,nil,nil
    c.charge_until,c.charge_action,c.body_sample,c.combo_request=nil,nil,nil,nil
end

function L.observe(c,o,now)
    o.order_result,o.gs_response=nil,nil
    local p=c.order_pending
    if not p then return end
    local h=short(o.hunter_action_name)
    local state
    if o.target_unique_index~=p.uid or not o.target_found or o.loading or now<p.at
        or now-p.last>.5 then state="gap"
    elseif o.damage_action or o.prone or (o.health_ratio or 1)<=0 then state="interrupted"
    elseif p.sustain and h==p.hunter and h==p.expected and now-p.at>=.15 then
        state="continuing"
    elseif h and h~=p.hunter and (starts[h] or h:match("^cPenetrateSlash")) then
        if p.action=="offset" then
            if h=="cParryCharge" or h=="cIdleToParryCharge" or h=="cParrySlash"
                or h=="cParrySlashForward" then state="observed"
            else state="other_branch" end
        elseif p.quick_rise then
            if h=="cUpSlash" then state="observed"
            elseif h~="cParryCharge" and h~="cIdleToParryCharge" then state="other_branch" end
        elseif p.action=="focus_strike" and not h:match("^cPenetrateSlash") then state="other_branch"
        elseif p.action=="charge" and p.expected and h~=p.expected then
            if h=="cIdleToCharge" or h=="cWpMoveOn" then p.transition=h
            elseif h=="cTackle" or h:find("Slash",1,true) then state="other_branch" end
        else state="observed" end
    end
    if not state and now-p.at>(p.transition and 1.35 or .95) then state="unconfirmed" end
    if state then
        o.order_result={id=p.id,action=p.action,state=state,elapsed=now-p.at,from=p.hunter,observed=h,
            quick_rise=p.quick_rise}
        c.order_pending=nil
    else p.last=now end
end

function L.charge_request(c,o,now)
    if not o.hunter_action_name then c.ordinary_charge=nil;return end
    c.ordinary_charge={at=now,last=now,expected=c.charge_action,uid=o.target_unique_index,
        from=short(o.hunter_action_name),samples=0,until_at=c.charge_until}
end

function L.charge_check(c,o,now,h)
    local p=c.ordinary_charge
    if not p or p.until_at~=c.charge_until then return end
    local age=now-p.at
    local status={expected=p.expected,age=age,from=p.from}
    o.charge_request=status
    if o.target_unique_index~=p.uid or now<p.at then status.state="lost_target";return true end
    if h==p.expected then
        p.entered=p.entered or now
        status.state,status.start_delay="confirmed",p.entered-p.at
        return
    end
    if p.entered then status.state="exited";return true end
    if h=="cIdleToCharge" or h=="cWpMoveOn" then p.startup=true end
    if now>p.last then p.samples=p.samples+1;p.last=now end
    local limit=p.startup and 1.25 or (p.critical or p.from=="cVerticalSlash" or p.from=="cStrongVerticalSlash") and .82 or .48
    status.state=p.startup and "startup" or "pending"
    if h=="cTackle" or (h and h~=p.from and h:match("Slash$"))
        or age>=limit and p.samples>=3 then
        status.state="unconfirmed"
        c.next_charge_allowed=now+.9
        return true
    end
end

function L.record(c,o,now,intent,detail)
    if not c.charge_until then c.ordinary_charge=nil end
    if not o.target_found or not o.target_unique_index then return end
    local a=intent and intent.action
    local kind=not a and "waiting" or attack[a] and "attack" or defensive[a] and "defense" or "movement"
    if detail=="hunter recovering from hit" then kind="recovering"
    elseif o.wakeup and not o.wakeup.done then kind="wake"
    elseif o.sneak_report and o.sneak_report.handled then kind="opening"
    elseif o.charge_request then kind="charge"
    elseif a=="strafe" and (o.rey_response or o.rail_escape or o.ride_crossing or o.body_attack_set or o.rey_spark_frame)
        then kind="evade"
    elseif a=="strafe" and o.combat_plan and o.combat_plan.prepare then kind="anticipate"
    elseif a=="use_item" then kind="item" end
    o.decision_owner=a=="blade_aim" and "tracking" or kind
    if not intent then return end
    c.order_id=(c.order_id or 0)+1
    intent.request_id=c.order_id
    if c.expected_defense and defensive[a] then c.expected_defense.id=c.order_id end
    if c.order_pending and (attack[a] or defensive[a] or a=="release") then
        local p=c.order_pending
        o.order_result={id=p.id,action=p.action,state="superseded",elapsed=now-p.at,by=c.order_id}
        c.order_pending=nil
    end
    if attack[a] then
        c.order_pending={id=c.order_id,at=now,last=now,hunter=short(o.hunter_action_name),sustain=intent.sustain,
            action=a,uid=o.target_unique_index,expected=a=="charge" and c.charge_action or nil,
            quick_rise=intent.quick_rise}
    end
end
return L
