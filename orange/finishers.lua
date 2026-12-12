-- Local wp00 guide rows 55/62, 76-86 and 137-147. Secondary from a
-- tackle is the leaping wide slash; Shift in focus attacks a wound.
local F={}
local Discharge=require("orange.discharge")
local leap={
    [217]={30,42,121},[279]={30,42,121},[280]={30,42,121},
    [532]={71,91,184},[533]={90,113,213},[534]={32,52,213},[535]={32,48,145},
    [536]={87,110,192},[537]={87,110,192},[538]={87,110,192},[541]={32,48,145},[547]={45,68,213}
}
local finish={[533]=16,[534]=4,[536]=16,[537]=16,[538]=16}
local first_focus={[213]=48,[217]=42,[279]=42,[280]=42,[237]=60,[248]=167,
    [218]=130,[281]=130,[282]=130,[214]=85,[476]=78}
local ready={cIdle=true,cAimIdle=true,cMove=true,cMoveStop=true,cAimWalk=true,
    cAttackToWalk=true,cAttackToWalkLater=true,cIdleTurn=true}
local weak={open_wound=true,active_head=true,active_weak_point=true}
local function short(v)return (v or ""):match("([%w_]+)$") or "" end
local function opening(o)
    if o.aim_candidate_uid~=o.target_unique_index or not o.bearing_deg or not o.facing_bearing_deg then return end
    local best
    for _,p in ipairs(o.aim_candidates or {}) do
        if weak[p.kind] and p.bearing_deg and p.distance and p.distance>0 and p.distance<=6
            and (p.age or 1)<=.18 and p.height and p.height>=-1 and p.height<=3.7 then
            local rel=(o.facing_bearing_deg+p.bearing_deg-o.bearing_deg+180)%360-180
            if math.abs(rel)<42 and math.abs(p.bearing_deg)<58 and (not best or p.distance<best.distance) then
                best=p
            end
        end
    end
    return best
end
local function belongs(kind,name)
    return kind=="leap" and name=="cSpiritSideSlash" or
        kind=="pierce" and name:match("^cPenetrateSlash")~=nil
end
function F.observe(c,o,now)
    o.finisher_result=nil
    local job=c.finisher
    if not job then return end
    local h=short(o.hunter_action_name)
    local m=short(o.action_name)
    local t=now-job.at
    local state=job.state or "requested"
    local lost=o.target_unique_index~=job.uid or not o.target_found or t<0 or now-job.last>.55 or o.loading
    if lost then c.finisher=nil;return end
    job.last=now
    if belongs(job.kind,h) then
        job.started=job.started or now
        if h:find("HitWeak",1,true) or h:find("FinishWeak",1,true) then job.weak_hit=true end
    end
    if job.started then state="animation" end
    if job.started and job.hits and o.hit_count and o.hit_count>job.hits and o.hit_tracking
        and belongs(job.kind,short(o.last_hit_action)) and o.last_hit_time and o.last_hit_time>=job.at then
        job.hit=job.hit or now
        job.confirmed=o.hit_count
    end
    if job.hit then state="contact" end
    if job.hit and now-job.hit<1.05 and m~=job.enemy and
        (o.weak_damage_action or m:match("^cDamageScar") or m=="cDamageMax" or m=="cDamageDown"
            or m=="cDamageStun" or m:match("^cToDamageFall")) then
        state="reaction"
        job.reaction=m
        c.counter_until=now+1.5
    elseif not job.started and t>1.15 then state="unconfirmed"
    elseif not job.hit and (o.damage_action or o.prone) then state="interrupted" end
    if state~=job.state then
        o.finisher_result={kind=job.kind,state=state,age=t,at=job.at,part=job.part,
            hunter=h,weak_hit=job.weak_hit,enemy=job.enemy,reaction=job.reaction,index=job.confirmed}
        job.state=state
    end
    if t>5 or state=="unconfirmed" or state=="interrupted" or state=="reaction"
        or (job.hit and now-job.hit>=1.05) then c.finisher=nil end
end
function F.request(c,o,now,kind,part)
    c.finisher={kind=kind,at=now,last=now,hits=o.hit_count,enemy=short(o.action_name),
        uid=o.target_unique_index,part=part}
    if kind=="pierce" then
        local entry=o.hunter_motion_bank_id==20 and first_focus[o.hunter_motion_id]
        local delay=entry and o.hunter_action_frame and math.max(0,entry-o.hunter_action_frame)/60 or 0
        local job=c.finisher
        job.from,job.clip,job.entry=short(o.hunter_action_name),o.hunter_motion_id,entry or nil
        -- eeec02 at 249.20: hit-stop held the slash at f39 when a
        -- second LMB edge replaced Shift before the authored f48 exit.
        job.hold=math.min(.53,delay+.13)
        job.expires=now+math.min(.82,delay+.41)
        return {focus_active=true,duration=job.hold}
    end
end

function F.step(c,o,now,h,move,part,recovery)
    if not h or not o.target_found or not o.target_unique_index or o.target_profile~="rey_dau"
        or o.quest_id~=450 or o.weapon_type~=0 or o.mounted~=false or not o.drawn
        or c.charge_until or o.damage_action or o.prone or o.wakeup or o.ground_escape
        or (o.health_ratio or 0)<=.25 or (o.body_attack_distance or 99)<4.5
        or (o.enemy_intent and o.enemy_intent.change_requested) then return end
    local id,f=o.hunter_motion_id,o.hunter_action_frame
    if o.hunter_motion_bank_id~=20 or not f or not id then return end
    local d=part and part.distance or o.aim_distance
    local yaw=part and part.bearing_deg or o.aim_bearing_deg
    local rel=part and part.relative or o.facing_bearing_deg
    local label=part and part.kind or o.aim_kind
    local pierce=h:match("^cPenetrateSlash")
    local job=c.finisher
    if job and job.kind=="pierce" and not job.started and now<job.expires and
        job.from==h and job.clip==id and (not job.entry or f<=job.entry+6) then
        o.focus_buffer={entry=job.entry,from=h,at=job.at,frame=f}
        return nil,"reserve buffered focus strike"
    end
    if pierce and finish[id] and f>=finish[id] and f<finish[id]+48
        and (h:find("HitWeak",1,true) or h:find("Hit",1,true) and c.finisher and c.finisher.weak_hit)
        and c.melee_focus and now>=(c.finish_after or 0) then
        c.finish_after=now+1.4
        return c:emit(now,.12,"focus_strike","finish confirmed weak point",
            {focus_active=true,wound_finish=true,duration=.09})
    end
    if (h=="cStealthAttack" or h=="cStealthJumpAttack") and (id==281 or id==282) then
        if f<101 then return nil,"wait for sneak recovery window" end
        if f<=150 and d and d<=4.8 and rel and math.abs(rel)<30 and not o.storm
            and c.sneak_follow~=c.hunter_since and (move=="cDamageMax" or move=="cDamageDown") then
            c.sneak_follow=c.hunter_since
            return c:emit(now,.28,"attack","follow confirmed sneak stagger",{duration=.16})
        end
    end
    if h=="cSpiritSideSlash" and (id==539 or id==540) then
        return nil,"complete leap transition from focus strike"
    end
    if h=="cSpiritSideSlash" and (id==218 or id==281 or id==282) then
        if f>=101 and f<=135 and d and d<=3.5 and rel and math.abs(rel)<28
            and c.leap_follow~=c.hunter_since and not o.storm and not o.rey_chain
            and (o.weak_damage_action or move=="cDamageDown" or move=="cDamageMax"
                 or (recovery or 0)>=65 or (c.counter_until and now<c.counter_until)) then
            c.leap_follow=c.hunter_since
            return c:emit(now,.25,"attack","flat strike after confirmed leaping stagger",
                {duration=.12,leap_follow=true})
        end
        if f<110 then return nil,"complete leaping wide slash" end
    end
    if not d or not yaw or not rel or (o.aim_age or 1)>.18 then return end
    local exposed=weak[label] and part and part.reachable and math.abs(rel)<35 and math.abs(yaw)<=26
    local opp=opening(o)
    -- 727f67: a confirmed head was 5.78 m away at draw f7.77. By
    -- vertical f37 its bearing had grown from 16 to 45 degrees. Prepare
    -- the camera while the blade is already drawn, then re-check reach
    -- at the actual focus-strike pre-input frame. Never aim the slinger.
    local buffer=opp and ((h=="cWpMoveOn" and id==221 and f>=5)
        or h=="cVerticalSlash" and (id==302 or id==213 and f<49)
        or h=="cStrongVerticalSlash" and id==237 and f<60
        or h=="cTackle" and (id==217 or id==279 or id==280) and f>=8 and f<42)
    if ((ready[h] and o.move_action_enabled~=false) or buffer) and not c.melee_focus and now>=(c.next_focus or 0)
        and now>=(c.next_focus_strike or 0) and o.focus_active==false and o.aim_active==false
        and (exposed or buffer or (move=="cToRailgunAttack" and recovery and recovery>72 and o.head_distance
            and o.head_distance<6 and math.abs(o.head_bearing_deg or 180)<18
            and c.checked_rail_head~=c.move_started)) then
        -- Check a possible horn exposure only once. Never send Shift
        -- on the basis of the cannon animation alone.
        c.checked_rail_head,c.next_focus=c.move_started,now+.85
        c.await_focus=now+.20
        return c:emit(now,.07,"focus",(exposed or buffer) and "focus exposed point" or "inspect horn after railgun")
    end
    if opp and (buffer or ready[h]) and (c.melee_focus or (c.await_focus or 0)>now)
        and math.abs(opp.bearing_deg)>10 and now>=(c.weak_adjust or 0)
        and now>=(c.next_focus_strike or 0) then
        c.weak_adjust=now+.16
        return c:emit(now,.06,"turn","align exposed point during startup",
            {degrees=math.max(-30,math.min(30,opp.bearing_deg*.82)),maintain_focus=true})
    end
    if c.await_focus and now<c.await_focus and not c.melee_focus then return nil,"await focus readback" end
    local trigger=ready[h] or (h=="cVerticalSlash" and id==213 and f>=32 and f<=145)
        or (h=="cStrongVerticalSlash" and id==237 and f>=54 and f<=175)
        or (h=="cTackle" and leap[id] and f>=30 and f<=121)
        or (h=="cSpiritSideSlash" and (id==218 or id==281 or id==282) and f>=110 and f<=171)
    if exposed and c.melee_focus and trigger and now>=(c.next_focus_strike or 0) then
        if not Discharge.commit(o,now,"pierce",((first_focus[id] or f)-f)/60) then
            return nil,"keep focus strike clear of live current"
        end
        c.next_focus_strike=now+1.55
        local keys=F.request(c,o,now,"pierce",label)
        return c:emit(now,.18,"focus_strike","pierce exposed target",keys)
    end
    local w=leap[id]
    -- 096685 at 150.75: the focus strike hit while the flying shot had
    -- only 24 frames left. LMB queued cStrongCharge. Hit-stop then held
    -- cStrongVerticalSlash near f49 until contact on the return glide.
    if pierce and recovery and recovery<54 and not (c.counter_until and now<c.counter_until)
        and not o.weak_damage_action and not h:find("HitWeak",1,true) then
        return nil,"leave focus recovery free for next attack"
    end
    local option=o.strike_plan and o.strike_plan.leap
    local fast=option and option.fit and not o.weak_damage_action and not o.ground_events and not o.beam_events
        and part and part.level and d<=5.9 and math.abs(rel)<=43 and math.abs(yaw)<=32
        and (o.health_ratio or 0)>=.45 and not o.rail_escape
    if (h=="cTackle" or pierce) and w and f>=w[1] and f<=w[3] and d<=7.6 and d>=1.45
        and not (option and option.late and not exposed and not o.weak_damage_action)
        and not (o.exchange and (o.exchange.reserve=="second_tail" or o.exchange.reserve=="opposite_hook"
            or o.exchange.reserve=="short_rail" or o.exchange.reserve=="glide"))
        and math.abs(rel)<=62 and math.abs(yaw)<=48 and (o.stamina_ratio or 0)>.20
        and not o.storm and not (o.rey_chain and o.rey_chain.kind and not recovery)
        and (o.aim_height or 0)>=-1 and (o.aim_height or 0)<=3.5
        and c.leap_from~=c.hunter_since and (c.chain_attempts or 0)==0
        and (not pierce or not h:find("HitWeak",1,true) or d>5.2)
        and (fast or not recovery or recovery<135 or d>5.3)
        and (fast or d>=3.6 or math.abs(rel)>22 or move=="cRoar" or move=="cRoarFly" or exposed) then
        if not Discharge.commit(o,now,"leap",(w[2]-f)/60) then
            return nil,"keep leap out of delayed current"
        end
        c.leap_from,c.next_chain,c.leap_request,c.leap_retry=c.hunter_since,now+.55,now,nil
        F.request(c,o,now,"leap",label)
        if option then o.strike_plan.choice=fast and "leap_before_recovery" or "leap_into_range" end
        return c:emit(now,.28,"secondary","leaping wide slash into reach",
            {leap=true,forward=math.abs(yaw)<=24,duration=.11,pre_frame=w[1],start_frame=w[2]})
    end
    if h=="cTackle" and c.leap_from==c.hunter_since and c.leap_request and not c.leap_retry
        and w and f>=w[2] and f<=107 and now-c.leap_request>=.25 and now-c.leap_request<=.42
        and not o.storm and not o.rey_chain and d<=7.1 and math.abs(rel)<52 then
        if not Discharge.commit(o,now,"leap",0) then return nil,"keep leap out of delayed current" end
        c.leap_retry=true
        return c:emit(now,.19,"secondary","retry unacknowledged leaping slash",{leap=true,duration=.115})
    end
    if c.leap_from and c.leap_from==c.hunter_since and now<c.next_chain then return nil,"await leaping slash" end
    if pierce and w and f<w[1] then return nil,"respect focus strike recovery" end
    if pierce and w and f>=w[1] and f<=w[3] and d<=5.3 and math.abs(rel)<32
        and c.pierce_follow~=c.hunter_since and (not h:find("HitWeak",1,true)
            or o.weak_damage_action or (c.counter_until and now<c.counter_until)) then
        if not Discharge.commit(o,now,"strong",(w[2]-f)/60) then return nil,"reserve defense after focus strike" end
        c.pierce_follow=c.hunter_since
        return c:emit(now,.3,"attack","chain out of focus strike",{duration=.12})
    end
end
return F
