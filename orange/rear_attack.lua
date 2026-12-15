local ReyTarget=require("orange.rey_target")
-- The head alone can swing across a stationary hunter. Use two separate
-- joint reads, the body-to-head basis and actual collision evidence.
local R={}
local Ground=require("orange.discharge")
local Air=require("orange.sky_rail")
local Geo=require("orange.hit_geometry")
local abs,min,max,sqrt=math.abs,math.min,math.max,math.sqrt
local function angle(x)return (x+180)%360-180 end
local function limit(x,s)return max(-s,min(s,x))end
local mobile={cIdle=true,cWalk=true,cWalkStop=true,cMove=true,cMoveStop=true,
    cAimWalk=true,cAimIdle=true,cAimWalkStop=true,cRun=true,cDash=true,cRunStop=true,cDashStop=true}
local frontal={cStungun=true,cBladeSlam=true,cRailgun=true,cRailgunMiddle=true,cToRailgunAttack=true,
    cHookRightWing=true,cHookLeftWing=true,cHook=true,cTurningBite=true,cToRailgunBackStepAttack=true,
    cToSlashLeftDoubleSecond=true,cToSlashRightDoubleSecond=true,cRailgunPetitFly=true,
    cSlashLeftDouble=true,cSlashRightDouble=true,cBladeGlideFromGlide=true,
    cToBladeGlideFromGroundToGroundAttack=true,cBladeGlideToGround=true,cBladeSwingFly=true}
local hook={cHookLeftWing=true,cHookRightWing=true,cHook=true}
local single={[225]=true,[226]=true,[78]=true,[79]=true,[128]=true,[129]=true}
local function pilot(c,o)
    return c.config and c.config.input_backend=="gamepad" and ReyTarget.assigned(o) and o.target_id==23
        and o.target_legendary==2 and o.target_profile=="rey_dau" and o.target_found and o.target_unique_index
        and o.target_object_address and o.in_combat and o.mounted==false and o.weapon_type==0
        and o.bearing_deg and o.facing_bearing_deg and o.distance and o.distance<=20
        and (o.target_hp or 0)>0 and (o.health_ratio or 0)>=.43 and (o.stamina_ratio or 0)>=.22
        and not (o.prone or o.damage_action or o.loading or o.ending or o.result or o.wakeup
            or o.sleep_active or o.sleep_self or o.slinger_aim_active or o.guard_sensor_error
            or o.body_attack_read_error or o.ground_sensor_error or o.gs_sensor_error)
end
local function part(o,kind)
    if not o.aim_candidates or o.aim_candidate_uid~=o.target_unique_index then return end
    local best
    for _,p in ipairs(o.aim_candidates) do
        if (not kind or p.kind==kind) and p.distance and p.height and p.bearing_deg and p.distance>=.8 and p.distance<=10.5
            and p.height>=-1.36 and p.height<=3.1 and p.age and p.age>=0 and p.age<=.18 then
            local rel=angle(o.facing_bearing_deg+p.bearing_deg-o.bearing_deg)
            local d=sqrt(max(0,p.distance^2-p.height^2))
            local weak=p.kind=="active_weak_point" or p.kind=="open_wound" or p.kind=="active_head"
            local score=d+abs(rel)*.030+abs(p.bearing_deg)*.018-(weak and 1.1 or 0)
            if not best or score<best.score then best={d=d,rel=rel,yaw=p.bearing_deg,
                kind=p.kind,weak=weak,score=score} end
        end
    end
    return best
end
local function basis(o)
    local p,r,h=o.player_position,o.target_position,o.head_position
    if not Geo.valid(p) or not Geo.valid(h) or not Geo.valid(r) or not o.head_age
        or o.head_age<0 or o.head_age>.17 or not o.head_facing_player_deg or not o.head_axis_along then return end
    local x,z=h.x-r.x,h.z-r.z
    local n=sqrt(x*x+z*z)
    if n<2 or n>10 then return end
    x,z=x/n,z/n
    return (p.x-r.x)*x+(p.z-r.z)*z,(p.z-r.z)*x-(p.x-r.x)*z,x,z
end
function R.observe(c,o,t,m)
    o.rear_attack=nil
    if not pilot(c,o) then c.rear_line=nil;return end
    local back,side,x,z=basis(o)
    if not back then c.rear_line=nil;return end
    local at=t-o.head_age
    local prev=c.rear_line
    local frame=o.action_frame
    local deep=back<=-1.30 and o.head_facing_player_deg>=117 and o.head_axis_along< -3.15
    if not frame or not prev or prev.uid~=o.target_unique_index
        or prev.owner~=o.target_object_address or at-prev.at>.26 or at<prev.at-.001 then
        c.rear_line={m=m,uid=o.target_unique_index,owner=o.target_object_address,at=at,
            back=back,deep=deep,x=x,z=z}
        return
    end
    if at-prev.at>.024 then
        local projected=back+max(0,(back-prev.back)/(at-prev.at))*.17
        prev.stable=prev.deep and deep and x*prev.x+z*prev.z>.84 and projected<-.65
        if prev.m~=m then prev.turns=nil end
        prev.m=m
        prev.back,prev.x,prev.z,prev.deep,prev.at=back,x,z,deep,at
    end
    if frontal[m] and prev.m==m and deep and prev.stable then
        o.rear_attack={behind=back,side=side,confirmed=true}
    end
end
local function forecast(o,t)
    local r=o.hit_forecast
    if not r or r.uid~=o.target_unique_index or not r.at or t<r.at or t-r.at>.08
        or r.entry or r.eta or r.overlap or (r.tracks or 0)<1 or r.tracks~=r.total then return end
    if r.source=="active" and r.state=="separated" and r.complete and r.advance_clear
        and o.body_attack_at==r.at and o.body_attack_shapes==r.total and o.motion_bank_id==2
        and single[o.motion_id] and r.window_end and r.window_end<.35 then
        -- A completed broad-phase may reject every capsule pair. In that
        -- case there is no numeric lower bound in the narrow-phase output.
        if r.pairs==0 and (r.gap or 0)>5.3 then return "live",r.gap end
        local gap=min(r.lower or 0,r.stay or 0,r.advance_gap or 0)
        if gap>2.45 then return "live",gap end
    end
    if r.source=="joints" and r.state=="preview" and r.tracks==24 and r.request==9
        and r.danger_set==9 and r.from==o.motion_id and r.destination==o.motion_id-14
        and o.motion_bank_id==50 and (o.motion_id==315 or o.motion_id==316)
        and (o.body_attack_shapes or 0)==0 and (r.stay or 0)>2.45 and (r.lower or 0)>2.45 then
        return "preview",r.lower
    end
end

-- Earliest possible attack from this sample. A close tip is not enough
-- for a body turn. The landing of a slam can also create ground current.
local function opening(o,t,m,a,far)
    local b,i,f=o.motion_bank_id,o.motion_id,o.action_frame
    if not i or not b or not f then return end
    local read,gap=forecast(o,t)
    if read=="live" and (a or gap>3.4 and o.hit_forecast.window_end<=.16 and not o.rey_chain)
        or read=="preview" and m=="cBladeSlam" and (o.head_age or 1)<.13
        and (o.head_axis_along or 0)<-2.3 and (o.head_facing_player_deg or 0)>130
        and (o.hit_forecast.continue or 0)>2.1 then return read end
    if o.hit_forecast or (o.body_attack_shapes or 0)>0 or not a then return end
    local away=o.targeting_player==false and (o.enemy_target_age or 1)<=.18
    if hook[m] and away and a.behind< -3.3 and abs(a.side)<3.7 and o.head_facing_player_deg>135 then
        if b==50 and i>=261 and i<=266 and f<48 then return "away_hook" end
        if b==2 and (i==225 or i==226) and f<15 then return "away_hook" end
    end
    if m=="cToRailgunAttack" and b==50 and i>=163 and i<=166 and f<55 and a.behind< -3.5
        and away and not (o.threat_timeline and o.threat_timeline.phase) then return "away_rail" end
    if b==2 and (i==86 or i==87) and f>=226 and a.behind< -2.6
        and (m=="cToSlashLeftDoubleSecond" or m=="cToSlashRightDoubleSecond")
        and not (o.ground_events or o.rey_chain) then return "spent_double" end
    if m=="cBladeSlam" and b==50 and (i==315 or i==316) and (o.motion_leaf or {}).tree_end then
        local left=o.motion_leaf.tree_end-f
        if left>=(o.drawn and 85 or 54) and o.motion_leaf.tree_end>=114 and o.motion_leaf.tree_end<142 then
            return "before_slam"
        end
        if away and left>=28 and a.behind< -3.4 then return "away_slam" end
    elseif m=="cStungun" and b==50 and (i==175 or i==176) and f<=43 and a.behind< -2.4 then
        if away or f<15 and a.behind< -4 then return "behind_jab" end
    elseif m=="cRailgun" and b==50 and (i==151 or i==152) and f<79 and a.behind< -2.4 then
        return "behind_aim"
    elseif m=="cRailgunMiddle" and b==50 and (i==246 or i==247) and f<50
        and a.behind< -3.2 and (away or f<=14) then return "behind_middle" end
    if b==2 and not far then
        if (m=="cHookRightWing" or m=="cHookLeftWing" or m=="cHook")
            and (i==225 or i==226) and f>=48 and not (o.exchange and o.exchange.reserve) then return "spent_hook" end
        if m=="cTurningBite" and (i==128 or i==129) and f>=46 and away then return "spent_bite" end
        if m=="cBladeSlam" and (i==301 or i==302) and f>=30 then return "spent_slam" end
    end
end

-- The cost of a roll includes the time to reverse and close again.
-- A clear step can be re-evaluated next tick. It never authorizes a
-- committed attack until the usual opening tests pass independently.
local function lane(o,t,m,a)
    local q=o.hit_forecast
    local i,f=o.motion_id,o.action_frame
    local away=o.targeting_player==false and (o.enemy_target_age or 1)<=.18
    if not i or not f or not o.motion_bank_id or o.ground_events or o.distance<6.6 then return end
    if q then
        if not q.at or t<q.at or t-q.at>.08 or q.uid~=o.target_unique_index or q.entry or q.eta
            or q.overlap or not q.total or q.total<1 or q.total~=q.tracks or (q.gap or 0)<5.5 then return end
        if q.source=="active" and q.state=="separated" and q.complete and q.advance_clear
            and q.at==o.body_attack_at and q.total==o.body_attack_shapes and o.motion_bank_id==2
            and (q.pairs==0 or min(q.advance_gap or 0,q.lower or 0)>2.7)
            and q.window_end and (q.window_end<.16 or (q.closing_speed or 1)<=-1.5) then
            if m=="cStungun" and (i==78 or i==79) and q.danger_set==1
                or hook[m] and (i==225 or i==226) and q.danger_set==6
                or (i==86 or i==87) and q.danger_set==2 and f>85 and not o.rey_spark_frame
                or (i==26 or i==27 or i==151 or i==152) and m:find("Glide",1,true) then
                return "clear_path"
            end
        end
        -- be0595 L7382: all four stab capsules were 12.5 m away, the
        -- hunter was behind, and a backward roll lost another 4.6 m.
        if q.source=="joints" and q.state=="preview" and q.pairs==0 and q.gap>=7.5
            and q.destination==i and q.request==q.danger_set and o.motion_bank_id==2
            and (o.body_attack_shapes or 0)==0 and a and a.behind< -3.5 and away
            and (m=="cStungun" and (i==78 or i==79) and q.request==1 and q.total==4
                or hook[m] and (i==225 or i==226) and q.request==6 and q.total==2) then
            return "distant_preview"
        end
        return
    end
    if not a or (o.body_attack_shapes or 0)>0 then return end
    if m=="cStungun" and a.behind< -3.5 and away and o.head_facing_player_deg>121
        and (o.motion_bank_id==50 and (i==175 or i==176)
            or o.motion_bank_id==2 and (i==78 or i==79) and (f<=18 or f>=48)) then
        return "passing_jab"
    end
    if m=="cRailgunPetitFly" and o.motion_bank_id==2 and (i==136 or i==137)
        and o.drawn==false and a.behind< -2.2 and o.head_facing_player_deg>130
        and (o.head_axis_along or 0)<-5 and f>=93 and f<=132 and o.threat_timeline
        and (o.threat_timeline.between or (o.threat_timeline.remaining or 0)>20) then
        return "between_shots"
    end
end

local function chase(c,o,t,m,p)
    if t<(c.next_input or 0) and not (c.last_input=="strafe" or c.last_input=="approach"
        or c.last_input=="turn") then return end
    local route=lane(o,t,m,o.rear_attack)
    if not route then return end
    local yaw,d,point=o.bearing_deg,o.distance,"root"
    if p and p.d<=5.2 then return end
    if p and route~="clear_path" and abs(p.yaw)<=62 then yaw,d,point=p.yaw,p.d,p.kind end
    if abs(yaw)>85 or not Air.corridor(o,t,{jaw=d,yaw=yaw}) then return end
    local z=o.rear_attack or {}
    o.rear_attack=z
    z.opening,z.choice,z.yaw,z.range,z.point=route,"chase",yaw,d,point
    return c:emit(t,.070,"approach","close outside the measured attack path",
        {move_yaw=yaw,steer_degrees=limit(yaw*.48,20),sprint=o.drawn==false,duration=.142,rear_step=true})
end

-- 32add4 L1339: the live strong transition was open for 341, but a
-- generic retreat started sheathing while the back foot was within 3 m.
local function strong_link(o,h,m)
    local x=o.exchange
    local bit=(o.gs_tracks or {}).strong
    return h=="cAttackToWalk" and o.hunter_motion_bank_id==20 and o.hunter_motion_id==341
        and o.drawn and (o.hunter_action_frame or 100)<60 and o.rear_attack and o.rear_attack.confirmed
        and x and x.from=="cVerticalSlash" and x.link=="strong" and (x.frames or 0)>=112
        and bit and bit.source=="bits" and bit.index==20 and bit.open and o.targeting_player==false
        and (o.enemy_target_age or 1)<.18 and (m=="cRailgun" or m=="cBladeSlam")
end

local function clear_cut(o,t,m)
    local a=o.rear_attack
    if not a or not a.confirmed or a.behind> -2.85 or not o.action_frame
        or not (o.targeting_player==false and (o.enemy_target_age or 1)<=.19) then return end
    local q=o.hit_forecast
    if not q then return opening(o,t,m,a,false) end
    if o.motion_bank_id~=2 or q.uid~=o.target_unique_index or not q.at or t<q.at or t-q.at>.08
        or q.entry or q.eta or q.overlap or (q.gap or 0)<6.3 or q.request~=q.danger_set or q.total~=q.tracks
        or q.pairs~=0 or not (hook[m] and (o.motion_id==225 or o.motion_id==226)
            and q.request==6 and q.total==2 or m=="cStungun" and (o.motion_id==78 or o.motion_id==79)
            and q.request==1 and q.total==4) then return end
    if q.source=="joints" and q.state=="preview" and q.destination==o.motion_id
        and (o.body_attack_shapes or 0)==0 then return "wide_preview" end
    if q.source=="active" and q.state=="separated" and q.complete and o.body_attack_at==q.at
        and o.body_attack_shapes==q.total then return "wide_active" end
end

-- Continue steering a started cut when a far hook winds up. This does
-- not hold Y or extend the animation. Contact/field readers run first.
function R.track(c,o,t,h,m)
    local s=c.rear_cut
    if not s then return end
    if s.uid~=o.target_unique_index or s.owner~=o.target_object_address or s.m~=m or t<s.at
        or t-s.at>(s.link and 1.75 or 1.08) or not pilot(c,o) or o.guard_active or o.item_pending
        or c.charge_until or c.tackle_setup or c.offset_cast or c.block_carry or (c.guard_until or 0)>t
        or o.storm or o.ground_escape or o.beam_risk or o.beam_events or o.rail_escape
        or o.enemy_intent and (o.enemy_intent.next_name or o.enemy_intent.change_requested) then
        c.rear_cut=nil
        return
    end
    -- 1c9c96 L2460..61. All 24 tracks moved clear after the Y
    -- press. The nominal slam dodge cancelled that input 74 ms later.
    -- Keep the existing edge only while the new full preview agrees.
    local q=o.hit_forecast
    if s.preview and o.drawn and mobile[h] and t-s.at<.15 and c.last_input=="attack"
        and not o.ground_events and (o.body_attack_shapes or 0)==0 and m=="cBladeSlam"
        and o.motion_bank_id==50 and o.motion_id==s.id and (o.head_age or 1)<=.15
        and (o.head_axis_along or 0)< -2.3 and (o.head_facing_player_deg or 0)>130
        and q and q.at and t>=q.at and t-q.at<.067 and q.uid==s.uid and q.source=="joints"
        and q.state=="preview" and q.from==s.id and q.destination==s.id-14 and q.request==9
        and q.danger_set==9 and q.tracks==24 and q.total==24 and not q.eta and not q.entry and not q.overlap
        and (q.pairs==0 and (q.gap or 0)>4.5 or (q.lower or 0)>2.5) then
        return nil,"keep rear cut through confirmed slam separation"
    end
    if not o.drawn or not (h=="cWpMoveOn" or h=="cVerticalSlash" and (o.hunter_motion_id==213 or o.hunter_motion_id==302)
        and (o.hunter_action_frame or 99)<51 or s.link and h=="cStrongVerticalSlash"
        and o.hunter_motion_id==237 and (o.hunter_action_frame or 99)<62) then return end
    local reason=clear_cut(o,t,m)
    local p=reason and part(o,s.point)
    if not p or p.d>6.35 or abs(p.yaw)>70 or not Air.corridor(o,t,{jaw=p.d,yaw=p.yaw})
        or not Ground.commit(o,t,"cut",0) then return end
    local lead=0
    if o.camera_yaw_deg then
        local yaw=angle(o.camera_yaw_deg+p.yaw)
        if s.yaw and t-s.prev>.025 and t-s.prev<.17 then
            lead=limit(angle(yaw-s.yaw)*.12/(t-s.prev),12)
        end
        s.yaw,s.prev=yaw,t
    end
    o.rear_attack.choice,o.rear_attack.opening,o.rear_attack.point="track",reason,p.kind
    return {action="blade_aim",track_blade=true,blade_yaw=limit(p.yaw*.92+lead,34),
        rear_step=true},"keep tracking the rear cut past a distant collider"
end

function R.press(c,o,t,h,m,near,eta,ground,spark)
    local link=strong_link(o,h,m)
    if not pilot(c,o) or not frontal[m] or not (mobile[h] or link) or not o.move_action_enabled
        or o.guard_active or o.item_pending or not o.action_frame or o.rail_escape
        or c.charge_until or c.offset_cast or c.tackle_setup or c.block_carry or c.rescue
        or c.closing_path or (c.guard_until or 0)>t or t<(c.rear_after or 0)
        or o.front_read and o.front_read.choice or near or eta or ground or spark
        or o.ground_escape or o.storm or o.rey_spark_frame or o.beam_events or o.beam_risk
        or o.enemy_intent and (o.enemy_intent.next_name or o.enemy_intent.change_requested
            or o.enemy_intent.end_requested) then return end
    local p=part(o)
    if not link then
        local input,note=chase(c,o,t,m,p)
        if note then return input,note end
    end
    if not p or o.exchange and o.exchange.reserve then return end
    if link and (p.d>4.6 or abs(p.yaw)>26 or abs(p.rel)>32) then return end
    local far=p.d>(o.drawn and 5.25 or 6.25)
    local mode=opening(o,t,m,o.rear_attack,far)
    if not mode or not Air.corridor(o,t,{jaw=p.d,yaw=p.yaw}) or not Ground.commit(o,t,"cut",0) then return end
    local z=o.rear_attack or {}
    o.rear_attack=z
    z.opening,z.point,z.range,z.yaw=mode,p.kind,p.d,p.yaw
    -- An outgoing button cannot erase a guard, charge, or an attack
    -- which is still waiting for its game-side animation.
    if t<(c.next_input or 0) and not (c.last_input=="approach" or c.last_input=="turn"
        or c.last_input=="strafe") then return end
    if abs(p.yaw)>32 or o.drawn and abs(p.rel)>(o.focus_active and 53 or 35) then
        if abs(p.yaw)>115 or mode=="live" or mode=="preview" then return end
        local line=c.rear_line
        if not line or (line.turns or 0)>=3 then return end
        line.turns=(line.turns or 0)+1
        z.choice="face"
        c.rear_after=t+.088
        return c:emit(t,.07,"turn","turn to the exposed hind limb",
            {degrees=limit(p.yaw*.84,44),track_blade=o.drawn,blade_yaw=limit(p.yaw*.84,38),rear_step=true})
    end
    if far then
        if mode=="live" or mode=="preview" or p.d>9 or not z.confirmed then return end
        z.choice="press"
        c.rear_after=t+.11
        return c:emit(t,.083,"approach","advance along the back of the attack",
            {move_yaw=p.yaw,steer_degrees=limit(p.yaw*.45,13),duration=.17,rear_step=true})
    end
    if (mode=="preview" or mode=="live") and (p.d>4.9 or abs(p.rel)>33) then return end
    z.choice="strike"
    z.link=link and "strong" or nil
    c.rear_cut={at=t,m=m,uid=o.target_unique_index,owner=o.target_object_address,point=p.kind,link=link,
        preview=mode=="preview",id=o.motion_id}
    c.rear_after=t+.62
    o.pressure={mode="press",reason=mode,ready=true}
    return c:emit(t,.26,"attack","cut across a clear rear opening",
        {duration=.113,draw_yaw=not o.drawn and p.yaw or nil,rear_strike=true,rear_link=z.link,
         track_blade=o.drawn,blade_yaw=limit(p.yaw*.77,23)})
end
return R
