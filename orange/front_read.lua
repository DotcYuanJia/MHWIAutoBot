local ItemBusy=require("orange.policy.items").busy
local ReyTarget=require("orange.rey_target")
-- Prospective opening against the paired wing sweep and head thrust.
-- A prior can buy one short draw. It never starts a true charge or
-- assumes that a block, shoulder or counter has actually landed.
local P={}
local Life=require("orange.action_lifecycle")
local GS=require("orange.gs_planner")
local Sky=require("orange.sky_rail")
local Exchange=require("orange.exchange")
local Cost=require("orange.approach_cost")
local Evidence=require("orange.policy.evidence")
local priors=require("orange.front_priors")
local families=require("orange.rey_branches").family
local abs,min,max=math.abs,math.min,math.max
local function clamp(v,a,b)return max(a,min(b,v))end
local sweeps={cSlashLeftDouble=true,cSlashRightDouble=true}
local free={cMove=true,cIdle=true,cAimWalk=true,cAimIdle=true,cDash=true,cRun=true,
    cDashStop=true,cRunStop=true,cMoveStop=true,cWalk=true}
-- A cursor is a hint about direction. The command still needs an
-- independently supported sequence and a clear, reachable opening.
local function cursor(o,t,id)
    local a=o.rey_ai
    local p=a and a.main
    if not p or not a.at or t<a.at or t-a.at>.17 or a.state~=2 or a.table_id~=1
        or p.runtime~=342003122 or a.arg_index~=id or a.arg_category~=0 or a.move~=o.action_name
        or a.interrupt~=-1 or (a.next_interrupt or -1)~=-1 or a.attack_stay or a.update then return end
    return p.index,p.row,a.branch
end
local function pilot(c,o)
    return c.config and c.config.input_backend=="gamepad" and ReyTarget.assigned(o) and o.target_id==23
        and o.target_legendary==2 and o.target_profile=="rey_dau" and o.weapon_type==0 and o.in_combat
        and o.mounted==false and o.target_found and o.target_unique_index and o.target_object_address
        and o.distance and o.distance<28 and o.target_hp and o.target_hp>0 and o.rey_tempo
        and o.action_frame and o.motion_id and not (o.loading or o.ending or o.result
            or o.failed or o.prone or o.damage_action or o.wakeup or o.sleep_active)
end
local function predict(o,t,m)
    if o.quest_asset_id=="650002" then return end
    local id,b,f=o.motion_id,o.motion_bank_id,o.action_frame
    if m=="cDash" and b==50 and id>=19 and id<=22 and f>=6 and f<=24 then
        local index,row,branch=cursor(o,t,36)
        if index==64 and row==0 then return end
        local prev=o.rey_tempo.previous
        local known=priors[families[prev] or prev]
        if known then return "jab",known,"sequence" end
        if index==52 and row==8 and branch==0 then return "jab",nil,"52/8" end
        if index==3 and row==0 and branch==-1 then return "jab",nil,"3/0" end
    elseif m=="cStungun" and b==2 and (id==78 or id==79) and f>=12 and f<=30 then
        local index,row,branch=cursor(o,t,102)
        if index==53 and row==8 and branch==0 then return "sweep",nil,"53/8" end
        if index==53 and row==16 and branch==0 then return "sweep",nil,"53/16" end
    end
end
function P.observe(c,o,t,m)
    o.front_read=nil
    local p=c.front
    if not pilot(c,o) then c.front,c.jab_sweep,c.incoming_jab=nil,nil,nil;return end
    local j=c.incoming_jab
    if j and (t<j.at or t-j.at>2.05 or j.serial~=o.rey_tempo.serial or j.uid~=o.target_unique_index
        or j.owner~=o.target_object_address or m~="cStungun") then c.incoming_jab=nil end
    local s=c.jab_sweep
    if s and (t<s.at or t-s.at>.46 or s.uid~=o.target_unique_index or s.owner~=o.target_object_address
        or s.move~=m or s.serial~=o.rey_tempo.serial) then c.jab_sweep=nil end
    if p and (p.uid~=o.target_unique_index or p.owner~=o.target_object_address
        or t<p.at or t-p.last>.31 or t-p.at>2.28) then p=nil;c.front=nil end
    if not p then
        local k,evidence,why=predict(o,t,m)
        if not k then return end
        local row=evidence or {}
        p={uid=o.target_unique_index,owner=o.target_object_address,at=t,last=t,from=m,
            serial=o.rey_tempo.serial,expect=k,n=row.votes,total=row.count,sources=row.sources,why=why,
            supported=Evidence.supported(row.votes,row.count,row.sources)}
        c.front=p
    end
    p.last=t
    local read={from=p.from,expect=p.expect,n=p.n,total=p.total,sources=p.sources,
        supported=p.supported,why=p.why,age=t-p.at}
    o.front_read=read
    if m~=p.from or p.serial~=o.rey_tempo.serial then
        p.actual=p.actual or m
        p.right=p.expect=="jab" and p.actual=="cStungun" or p.expect=="sweep" and sweeps[p.actual] or false
        read.actual,read.correct=p.actual,p.right
        if p.right and p.expect=="jab" and m=="cStungun" and o.motion_bank_id==50
            and (o.motion_id==175 or o.motion_id==176) and o.action_frame<=18 and not c.incoming_jab then
            c.incoming_jab={at=t,uid=p.uid,owner=p.owner,serial=o.rey_tempo.serial}
        end
        if p.right and p.expect=="sweep" and not p.sent and not c.jab_sweep and sweeps[m]
            and o.rey_tempo.previous=="cStungun" and o.motion_bank_id==50 and o.action_frame<18 then
            c.jab_sweep={uid=p.uid,owner=p.owner,move=m,at=t,serial=o.rey_tempo.serial,why=p.why}
        end
        if not p.sent or m~=p.actual then
            if p.prepared then read.prepared=true end
            c.front=nil
            return
        end
    end
    if o.head_age and o.head_age<=.16 and o.head_distance then
        local stamp=t-o.head_age
        -- The same joint sample can have tiny roundoff differences
        -- across controller ticks. It must not create a velocity spike.
        if p.point and stamp-p.point>=.022 and stamp-p.point<.26 then
            p.speed=clamp((p.gap-o.head_distance)/(stamp-p.point),-16,16)
        elseif p.point and stamp-p.point>=.26 then p.speed=nil end
        if not p.point or stamp-p.point>=.022 then p.point,p.gap=stamp,o.head_distance end
    end
    read.closing=p.speed
end
local function clear(c,o,t)
    local e=o.enemy_intent
    return (o.health_ratio or 0)>=.53 and (o.stamina_ratio or 0)>=.36 and (o.stamina or 0)>=42
        and not (ItemBusy(o) or o.slinger_aim_active or o.guard_active or o.gs_sensor_error
            or o.guard_sensor_error or o.rail_escape or o.beam_events or o.storm
            or o.ground_escape or o.body_attack_read_error or (o.body_attack_shapes or 0)>0 or o.rey_spark_frame
            or o.rey_attention and o.rey_attention.source=="retargeting" or o.ground_sensor_error
            or c.offset_cast or c.tackle_setup or t<(c.guard_until or 0) or c.block_carry or c.rescue
            or e and (e.change_requested or e.next_name or e.end_requested or e.change_trigger))
end
local function close(o)
    return o.head_distance and o.head_distance<=6.1 and o.head_distance>=1.1
        and (o.head_age or 1)<.17 and abs(o.head_facing_bearing_deg or 180)<=45
        and o.head_height and o.head_height>=-1.25 and o.head_height<=3.4
end

-- ca85c7 L3469: after a running draw missed, the default recovery
-- roll delayed RT beyond contact. On clip 213, RT can be queued near
-- f64 for f80. A roll must enter first and cannot reach guard until f38.
function P.guard_after_cut(c,o,t,h,m)
    local j=c.incoming_jab
    if not j or m~="cStungun" or h~="cVerticalSlash" or not o.drawn or c.stroke_hit
        or c.offset_cast or c.tackle_setup or c.charge_until or c.guard_until and t<c.guard_until
        or o.hunter_motion_bank_id~=20 or o.hunter_motion_id~=213 or not o.hunter_action_frame
        or not o.rey_tempo or not o.rey_tempo.rate or not o.gs_flags or o.gs_flags.guard_locked
        or o.gs_sensor_error or o.guard_active or o.ground_events or o.storm or o.beam_events
        or (o.body_attack_shapes or 0)>0 or o.body_attack_read_error or not o.targeting_player
        or (o.stamina or 0)<44 or (o.stamina_ratio or 0)<.34 or (o.head_age or 1)>.17
        or abs(o.facing_bearing_deg or 180)>45 or (o.head_axis_offset or 99)>4.35
        or (o.head_axis_along or 0)<1 or (o.head_distance or 99)<6.2 then return end
    local f=o.hunter_action_frame
    local left,set=Exchange.charge_lead(o,m)
    if f<38 or f>84 or not left or set~=1 or left<4 or left>55 then return end
    local rate=clamp((o.gs_clock or {}).rate or 60,52,64)
    local start=max(3,(80-f)*60/rate)
    local roll=max(0,54-f)*60/rate+38
    if left<start+1 or left>start+19 or roll<left+2 then return end
    o.jab_recovery={guard=start,roll_guard=roll,lead=left}
    local delay=GS.guard(o,h)
    if f<63.4 or not delay then return nil,"keep the guard window for the returning jab" end
    if delay>left+1 then return end
    local hold=left/60+.29
    c.incoming_jab=nil
    c.guard_until,c.next_evade,c.evaded=t+hold,t+.25,true
    o.jab_recovery.pressed=true
    return c:emit(t,.11,"guard","guard predicted jab out of the missed draw",
        {duration=hold+.045,from_read=true})
end

-- 5732fa L9924: a correctly predicted jab still pulled the head from
-- 4.8 m to 9.5 m during the vertical cut. Keep Y in the actual charge
-- and let the existing shoulder scheduler absorb the returning horn.
local function incoming(c,o,t,p,h,m,a)
    if not p.right or p.expect~="jab" or m~="cStungun" or h~="cCharge"
        or not o.rey_tempo.rate or o.rey_tempo.rate<=0 or not o.drawn
        or not o.head_age or o.head_age>.17 or (o.health_ratio or 0)<.53
        or o.targeting_player~=true or (o.stamina_ratio or 0)<.35 or o.gs_sensor_error
        or o.storm or o.ground_events or o.beam_events or o.ground_escape or o.rail_escape
        or o.max_charge or (o.charge_level or 0)>=3 then return end
    local left,set=Exchange.charge_lead(o,m)
    if not left or set~=1 or left<=5 or left>81 then return end
    if not p.reserve and (p.speed or 0)< -2 and (o.head_distance or 0)>=3.7 and left>=25
        and t-p.sent<1.1 and t<c.charge_until and abs(o.facing_bearing_deg or 180)<66 then
        local keep=min(1.18,left/60+.11)
        c.charge_until=t+keep
        c.ordinary_charge.until_at=c.charge_until
        p.reserve=true
        a.choice,a.lead="reserve_shoulder",left
        return c:emit(t,.065,"charge","keep charge while the horn draws back",
            {duration=keep+.055,sustain=true,from_read=true})
    end
    if not p.reserve or t>=c.charge_until then return end
    a.choice,a.lead="wait_shoulder",left
    if left<=40 then
        local i,why=c:protect_combo(o,t,left,set,"body",m)
        if i then a.choice=i.action;i.from_read=true;c.front=nil end
        if why then return i,why end
    end
    if left>11 then return nil,"wait for the returning horn" end
end

local function finish(c,o,t,p,h,m)
    local a=o.front_read
    if not c.charge_until or not c.ordinary_charge or c.ordinary_charge.front~=p then c.front=nil;return end
    local ended=Life.charge_check(c,o,t,h)
    local wrong=p.actual and not p.right
    local late=t>=c.charge_until
    local ready=h=="cCharge"
    if ended then
        a.choice="ended"
        c.front,c.charge_until,c.charge_action=nil,nil,nil
        return c:emit(t,.09,"release","end unconfirmed anticipation")
    end
    local key,note=incoming(c,o,t,p,h,m,a)
    if note then return key,note end
    -- Cancel a wrong read only from a real charge, never during the draw.
    -- When the forecast was correct but the head passed through, the
    -- actual collision and native tackle tracks take precedence.
    local dangerous=wrong and m and (m:find("Slash",1,true) or m:find("Wing",1,true) or m:find("Bite",1,true)
        or m:find("Swing",1,true) or m=="cHook" or m=="cTailSlam" or m=="cStungun" or m=="cBladeSlam")
    if ready and (dangerous or late and not close(o)) then
        local delay,route=GS.shoulder(o,h)
        if route=="charge" and delay and delay<=11 and (o.stamina_ratio or 0)>.32
            and not (o.storm or o.ground_escape or o.beam_events or o.ground_events or o.body_attack_read_error)
            and o.distance<12.6 and not (m and m:match("^cDamage")) then
            c.front,c.charge_until,c.charge_action=nil,nil,nil
            a.choice=wrong and "change_tackle" or "lost_head_tackle"
            return c:emit(t,.16,"tackle","cancel speculative charge on changed target line",
                {confirmed_charge=true,duration=.11,from_read=true})
        end
    end
    if wrong and ready or late or h=="cCharge" and close(o) and (p.actual or t-p.sent>.57) then
        a.choice=wrong and "release_change" or "release"
        c.charge_until,c.charge_action=nil,nil
        c.front=nil
        return c:emit(t,.19,"release","commit only the first hit of the prediction",
            {track_blade=o.drawn and close(o) or nil,blade_yaw=clamp(o.head_bearing_deg or 0,-24,24),from_read=true})
    end
    a.choice="hold"
    return nil,"wait for the short draw or the next attack"
end
function P.step(c,o,t,h,m)
    local p,a=c.front,o.front_read
    if not p or not a or not h then return end
    if o.ground_events and (not o.head_distance or not o.head_bearing_deg or not o.bearing_deg
        or not o.player_position or not o.target_position
        or not Sky.corridor(o,t,{jaw=o.head_distance,yaw=o.head_bearing_deg})) then return end
    if p.sent then return finish(c,o,t,p,h,m) end
    if p.tapped then
        if t-p.tapped<.21 and free[h] then return nil,"confirm the first draw before another order" end
        return
    end
    if p.actual or t-p.at>.54 or not clear(c,o,t) or c.charge_until or not o.move_action_enabled
        or not free[h] or t<(c.read_again or 0) or t<(c.next_charge_allowed or 0)
        or not o.head_age or o.head_age<0 or o.head_age>.155 or not o.head_distance or not o.head_height
        or not o.head_facing_player_deg or abs(o.head_facing_player_deg)>65 or not o.head_bearing_deg
        or not o.head_facing_bearing_deg or not o.bearing_deg or not o.facing_bearing_deg
        or (o.head_axis_along or -1)<0 or o.head_distance<1.45 or o.head_distance>13
        or abs(o.head_bearing_deg)>58 or abs(o.head_facing_bearing_deg)>76 then return end
    -- 78/79 still carry the thrust until the active track closes.
    if p.expect=="sweep" and (o.motion_bank_id~=2 or o.action_frame<35 or o.action_frame>54) then return end
    if p.expect=="jab" and (o.motion_bank_id~=50 or o.action_frame>57) then return end
    local draw=o.drawn==false and (h=="cRun" or h=="cDash" or h=="cDashStop" or h=="cRunStop")
    local room=(p.speed or 0)>3.4 and o.head_distance<=(draw and 10.1 or 8.4) or o.head_distance<=6.2
    if not p.supported and o.head_distance<5.9 then
        -- At short range let a legal hit win over speculative movement.
        return
    end
    if not p.supported or not room or o.head_height< -1.35 or o.head_height>4.6
        or abs(o.head_bearing_deg)>(draw and 50 or 29) or abs(o.head_facing_bearing_deg)>(draw and 62 or 44)
        or (o.head_axis_offset or 99)>5.25 then
        if t<(p.facing or 0) or o.head_distance<5.9 or abs(o.head_bearing_deg)<6 then return end
        p.prepared,p.facing=true,t+.11
        a.choice="prepare"
        return c:emit(t,.072,"approach","line up for a probable frontal attack",
            {duration=.158,move_yaw=o.head_bearing_deg,steer_degrees=clamp(o.head_bearing_deg*.6,-17,17),
             sprint=not o.drawn and o.head_distance>=8.1,from_read=true})
    end
    -- Rank a moving cut by its Q3 contact time and the conservative
    -- recovery budget. Discount the closing rate as a dash can stop.
    -- A short Y tap is faster but loses the charge-to-tackle branch.
    local speed=clamp(p.speed or 0,-3,9)
    local eta=draw and Cost.draw_touch[3] or Cost.cut_touch[3]
    local remaining=o.head_distance-speed*min(.42,eta)
    local left=(p.expect=="jab" and 100 or 114)/clamp(o.rey_tempo.rate or 67,60,77)
    a.options={projected=remaining,touch=eta,budget=left}
    if draw and p.n/p.total>=.73 and speed>2.2 and remaining>1.7 and remaining<=Cost.draw_reach[3]
        and left>=eta+.57 and abs(o.head_bearing_deg)<=38 and abs(o.head_facing_bearing_deg)<=48
        and o.head_height<=3.7 and o.health_ratio>=.62 then
        p.tapped=t
        c.read_again=t+2.15
        a.choice="run_cut"
        return c:emit(t,.18,"attack","cut across the predicted approach before the horn arrives",
            {duration=.112,draw_yaw=o.head_bearing_deg,from_read=true})
    end
    if not draw and p.expect=="jab" and o.targeting_player==true and remaining>Cost.cut_reach[3]
        and o.health_ratio>=.71 and (o.head_axis_offset or 99)<2.7 and abs(o.head_bearing_deg)<=24
        and left<eta+.51 and t-p.at<.26 then
        -- Wait for actual 175/176 before the existing offset selector
        -- sends Y+B. A wrong read leaves the hunter free to guard.
        a.choice,p.prepared="intercept",true
        return c:emit(t,.07,"approach","hold an offset line for the predicted thrust",
            {duration=.125,move_yaw=o.head_bearing_deg,steer_degrees=clamp(o.head_bearing_deg*.5,-14,14),from_read=true})
    end
    local hold=o.drawn and .80 or .99
    p.sent=t
    a.choice="short_draw"
    c.charge_until,c.charge_action,c.read_again=t+hold,"cCharge",t+2.7
    Life.charge_request(c,o,t)
    c.ordinary_charge.front=p
    return c:emit(t,.09,"charge","preload a cancellable draw on a frontal read",
        {duration=hold+.06,draw_yaw=o.head_bearing_deg,track_blade=o.drawn or nil,
        blade_yaw=clamp(o.head_bearing_deg*.8,-22,22),from_read=true})
end
return P
