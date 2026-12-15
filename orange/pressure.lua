local Attention=require("orange.rey_target")
-- Use observed chains to keep the next response available. Only
-- physical clearance can hand a live attack window back to offense.
local chains=require("orange.rey_chains")
local Evidence=require("orange.policy.evidence")
local P={}
local function pilot(o)
    return Attention.assigned(o) and o.target_legendary==2 and o.target_profile=="rey_dau"
        and o.target_found and o.target_unique_index and o.weapon_type==0
end
local prepared={
    cToSlashLeftDoubleSecond="sweep",cToSlashRightDoubleSecond="sweep",
    cToBladeGlideFromGroundToGroundAttack="return_pass",cToBladeGlideFromGlideEnd="glide_end",
    cBladeGlideFromGlide="return_pass",cBladeSwingFly="wing",cStungun="thrust",
    cHookLeftWing="hook",cToRailgunAttack="shot",cToRailgunFly="shot",
    cToRailgunBackStepAttack="shot",cToRailgunShortRangeTakeOff="burst",
    cRailgunShortRange="burst",cRailgun="shot",cBladeGlideFromGroundToGround="return_pass",
}
function P.observe(c,o,now,move)
    o.chain_hint=nil
    o.rey_chain,o.pressure,o.early_draw,o.approach_prediction=nil,nil,nil,nil
    if not pilot(o) or not move or o.mounted then c.chain_state=nil;return end
    local s=c.chain_state
    if not s or s.uid~=o.target_unique_index or s.owner~=o.target_object_address or now<s.at or now-s.at>.42 then
        s={uid=o.target_unique_index,owner=o.target_object_address,move=move}
        c.chain_state=s
    end
    if s.move~=move then s.prev,s.move=s.move,move end
    s.at=now
    local key=s.prev and s.prev.."/"..move
    local row=o.quest_asset_id~="650002" and ((key and chains[key]) or chains[move])
    local q=o.enemy_intent
    if Evidence.changing(q) then
        local live=Evidence.request(q,now)
        if not live then return end
        o.rey_chain={next=live,kind=prepared[live],source="queued",previous=s.prev}
    elseif row and prepared[row.next] then
        local hint={next=row.next,kind=prepared[row.next],matches=row.matches,total=row.total,sources=row.sources,
            source=key and chains[key] and "pair" or "move",previous=s.prev}
        if Evidence.supported(row.matches,row.total,row.sources) then o.rey_chain=hint
        else o.chain_hint=hint end
    end
end

local function measured_clear(o,now)
    if o.ground_uid~=o.target_unique_index or not o.ground_events or o.ground_sensor_error then return end
    local p=o.player_position
    if not p then return end
    local n=0
    for _,e in ipairs(o.ground_events) do
        if e.at-now<=.75 and e.at-now>=-.25 then
            local gap=math.sqrt((p.x-e.x)^2+(p.z-e.z)^2)-e.radius
            if gap<1.25 then return false end
            n=n+1
        end
    end
    return n>=2
end

local function outside_axis(c,o,now,m,limit)
    local across,along,age=o.head_axis_signed,o.head_axis_along,o.head_age
    if not across or not along or not age or age<0 or age>.16 then return false end
    local s=c.chain_state
    if not s then return false end
    local at=now-age
    local prev=s.line
    if not prev or prev.move~=m or at<prev.at or at-prev.at>.26 then
        s.line={move=m,at=at,cross=across,along=along}
        return false
    end
    if at-prev.at>.03 then
        local dt=at-prev.at
        local rate=(math.abs(across)-math.abs(prev.cross))/dt
        local projected=math.abs(across)+math.min(0,rate)*(.16+age)
        local flank=across*prev.cross>0 and math.min(math.abs(prev.cross),projected)>limit
        local behind=along< -3 and prev.along< -3 and o.distance>=8
        prev={move=m,at=at,cross=across,along=along,clear=flank or behind}
        s.line=prev
    end
    return prev.clear
end

-- Returns 'press' for a genuine opening and 'step' for a live threat
-- that needs movement but no invulnerability. Never infer safety just
-- from a predicted action, missing hitbox, or Palico targeting.
function P.route(c,o,now,m,category,shot,close,near,eta,ground,spark)
    if o.beam_risk and o.beam_risk.sector and o.beam_risk.gap<=2.2 then return end
    if not pilot(o) or not c.chain_state or ground or near or (eta and eta<=.36) or o.damage_action
        or o.prone or o.mounted or o.wakeup or o.ending or o.result or o.guard_active
        or (o.body_attack_distance or 99)<4.8 or (o.health_ratio or 0)<=0
        or o.enemy_intent and o.enemy_intent.change_requested then return end
    local f,i,b=o.action_frame,o.motion_id,o.motion_bank_id
    if not (f and i and b and o.bearing_deg) then return end
    local ready=(o.aim_decision or {}).ready
    local function allow(why,step)
        o.pressure={reason=why,mode=step and "step" or "press",ready=ready or false}
        return o.pressure.mode
    end
    local safe=measured_clear(o,now)
    if spark then
        if safe then return allow("outside measured current",f<120 and b==2) end
        return
    end
    if close then
        local p=o.rail_escape
        if (i==367 or i==368) and b==2 and f>12 and (o.body_attack_shapes or 0)==0 then
            return allow("follow after burst",f<26)
        end
        if p and p.ground_gap and p.ground_gap>=9 and p.lead<=18 and (o.head_axis_offset or 0)>3 then
            return allow("outside burst and beam",true)
        end
        return
    end
    if shot then
        local small=m=="cRailgunPetitFly" or m=="cRailgunPetitDouble"
        local threshold=small and 4.6 or m=="cRailgunMiddle" and 5.8 or 8
        if (o.head_age or 1)<=.12 and Attention.player(o)==false and
            (o.head_axis_offset or 0)>threshold+1.25 and o.distance>=12 and (o.body_attack_shapes or 0)==0 then
            return allow("off-axis pass",true)
        end
        if outside_axis(c,o,now,m,threshold) then
            local clear=ready and (o.head_axis_along or 0)<-3 and not (o.threat_timeline or {}).phase
            return allow("outside firing line",not clear)
        end
        if small and Attention.player(o)==false and o.distance>16 and (o.head_age or 1)<.12
            and (o.head_axis_offset or 0)>6.5 and (o.head_facing_player_deg or 0)>32 then
            return allow("small shot crossing flank",true)
        end
        return
    end
    local flank=Attention.player(o)==false and (o.head_age or 1)<=.14
        and (o.head_facing_player_deg or 0)>=70 and (o.body_attack_shapes or 0)==0
    -- Get a running cut into the blind side of a frontal tell.
    -- Do not trade a two-second combo into a pending follow-up.
    if flank and ready and o.drawn==false and (o.health_ratio or 0)>=.5
        and o.move_action_enabled and b==50 and (o.head_axis_along or 99)<-1
        and ((m=="cStungun" and (i==175 or i==176) and f<=30)
            or (m=="cTurningBite" and (i==201 or i==202) and f<=24)
            or (m=="cRailgun" and (i==151 or i==152))) then
        return allow("draw across blind side")
    end
    if category=="glide" and o.glide_path and math.abs(o.glide_path.across)>7.5
        and o.distance>=10 and (o.body_attack_shapes or 0)==0 then
        return allow("outside projected glide",true)
    end
    if b~=2 then return end
    local hook=(m=="cHookLeftWing" or m=="cHookRightWing" or m=="cHook") and (i==225 or i==226)
    local sweep=(i==86 or i==87) and m:find("Slash",1,true) and m:find("Double",1,true)
    local bite=m=="cTurningBite" and (i==128 or i==129)
    local wing=(m=="cBladeSwingFly" or m=="cBladeSwing" or m=="cBladeSwingFromGlide") and (i==96 or i==99)
    if (sweep or hook or bite) and (o.body_attack_shapes or 0)>0 and o.body_attack_distance
        and o.body_attack_at and now>=o.body_attack_at and now-o.body_attack_at<=.09
        and not o.body_attack_ambiguous and o.body_attack_distance>=5.5 and o.distance>=7 then
        return allow("physical contact still distant",true)
    end
    if (o.body_attack_shapes or 0)>0 then return end
    if hook and f>47 then return allow("hook passed") end
    if bite and f>30 and (o.head_age or 1)<.13 and (o.head_distance or 0)>9
        and (o.head_axis_along or 99)<-2 and not o.ground_events then
        return allow("behind bite and beyond jaw")
    end
    if (wing and f>25 or bite and f>36) and safe then return allow("clear of delayed current") end
    if wing and f>24 and (not c.spark_start or c.spark_start.at~=c.move_started)
        and o.distance>12 then return allow("outside wing trail") end
    if (m=="cStungun" and (i==78 or i==79) and f>53) or
        (m=="cBladeSlam" and (i==301 or i==302) and f>32 and safe) then
        return allow("past active contact")
    end
    if (i==138 or i==139) and m=="cRailgunPetitFly" and f>=16 and o.distance>15 then
        return allow("close after second shot")
    end
end

-- Retreat diagonally while in striking range, then turn back along
-- the flank. Continuing straight away at 24+ m costs the next opening.
function P.retreat(o,side,walking)
    if not pilot(o) or not o.bearing_deg or not o.distance then return end
    local d=o.distance
    local angle=d<9 and 122 or d<16 and 110 or d<24 and 96 or d<30 and 62 or 35
    if (o.health_ratio or 1)<.43 and not walking and d<24 then angle=116 end
    if walking and d>=24 then angle=d>=32 and 38 or 70 end
    local yaw=o.bearing_deg+(side=="left" and -angle or angle)
    local sector=math.floor((yaw+22.5)/45)%8
    o.recovery_arc={sector=sector,range=d,angle=angle,yaw=yaw}
    return sector+1
end

function P.move(o,side)
    if not o.bearing_deg then return end
    local yaw=o.bearing_deg+(side=="left" and -1 or 1)*(o.distance>=12 and 42 or 72)
    return math.floor((yaw+22.5)/45)%8+1
end
return P
