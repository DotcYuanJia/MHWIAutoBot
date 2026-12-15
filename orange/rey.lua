local ReyTarget=require("orange.rey_target")
-- Rey Dau only. Inputs use the live action, bank and clip together.
-- Distances are from the root unless the field explicitly names a joint.
local Rey={}
function Rey.wing(m)
    return m=="cBladeSwing" or m=="cBladeSwingFly" or m=="cBladeSwingFromGlide"
end
local function active(o)
    return o.target_profile=="rey_dau" and type(o.action_name)=="string"
        and o.action_name:match("^app%.Em0156_00Action[%.%+]") and type(o.action_frame)=="number"
end

-- A forecast of the recovery, not a guarantee the monster stays in it.
-- Do not extend a commitment on the basis of a previous clip.
function Rey.recovery(o,m)
    if not active(o) then return end
    local b,i,f=o.motion_bank_id,o.motion_id,o.action_frame
    -- The three full staggers on c72561 ended at 212/212/215.
    if m=="cDamageMax" and b==3 and i==6 then return 212-f end
    if b==50 and i then
        -- All five observed long shots advanced into 2/46 or 47 (242f).
        -- Middle shots, by contrast, have branched as early as f175.
        if m=="cToRailgunAttack" and i>=163 and i<=166 and f>140 then return 434-f+230 end
        if m=="cRailgunMiddle" and (i==246 or i==247) and f>134 then return 175-f end
    elseif b==2 then
        if (m=="cToSlashLeftDoubleSecond" or m=="cToSlashRightDoubleSecond")
            and (i==86 or i==87) and f>207 then return 328-f end
        if m=="cToRailgunAttack" and (i==46 or i==47) then return 242-f end
        if m=="cToRailgunBackStepAttack" and (i==248 or i==249) and f>=35 then return 327-f end
        if m=="cToRailgunFly" and (i==64 or i==65) and f>=44 then return 327-f end
        if Rey.wing(m) and (i==96 or i==99) and f>=125 then return 369-f end
        if m=="cTailSlam" and (i==256 or i==257) and f>=154 then return 269-f end
    end
end

function Rey.heal_in_stride(o,frames)
    -- d01940 f284 after the SECOND sweep: 79/150 HP while already
    -- sprinting to re-engage, all three powders still in the pouch.
    -- Only add a quick item to movement the policy already chose.
    return active(o) and frames and frames>=42 and o.distance>=10 and o.distance<=24
        and o.mounted==false and o.drawn==false and o.move_action_enabled==true
        and (o.health_ratio or 1) <= .55 and (o.body_attack_distance or 99)>7
        and not (o.enemy_intent and o.enemy_intent.change_requested)
end

function Rey.charge_exit(o,m,delay)
    -- Use a tackle to leave the charge *before* the attack. At least a
    -- full tackle-to-dodge transition (58 frames plus the input margin)
    -- must fit, never use shoulder armour to trade with the discharge.
    if not active(o) or m~="cRailgunShortRange" or not delay or o.motion_bank_id~=50
        or (o.motion_id~=355 and o.motion_id~=356) or o.action_frame>44 then return false end
    return 56+60+11-o.action_frame-delay>=65 and (o.stamina_ratio or 1)>.35
end

-- Don't dismount straight into a pass. 203.38s in c72561: 12.3 m to
-- the root, active set 7, the hunter was hit while getting off.
function Rey.ride_through(o,m,category)
    if not active(o) or not o.mounted then return false end
    if o.body_attack_set==7 and (o.body_attack_shapes or 0)>0 then return true end
    if category=="glide" or m=="cRailgunShortRange" or m=="cToRailgunShortRangeTakeOff" then return true end
    if Rey.wing(m) then return o.motion_bank_id==50 or o.action_frame<24 end
    return category=="beam" and o.motion_bank_id==50 and o.action_frame<132
end

function Rey.land_for_opening(o,m,frames)
    if not active(o) or m~="cToRailgunAttack" or not frames or frames<205
        or not o.mounted or (o.health_ratio or 0)<.55 or (o.body_attack_shapes or 0)>0
        or o.distance>19 or not o.aim_reachable or (o.aim_distance or 99)>12
        or (o.aim_age or 1)>.18 or math.abs(o.aim_bearing_deg or 180)>28
        or (o.enemy_intent and o.enemy_intent.change_requested) then return false end
    -- 4ab79d 173.49s: 11.6 m to the near wing, 17.7 m to root,
    -- ~350 recovery frames. Waiting for the root wasted the entire opening.
    local h=(o.hunter_action_name or ""):match("([%w_]+)$")
    return h=="cPorterRideRun" or h=="cPorterRideDash"
end

-- Dispatch candidates are the eight actual keyboard headings. Compare
-- where each will carry the hunter relative to the root and a terrain
-- contact, not just which side of the head currently faces the camera.
function Rey.escape_step(state,o,now,preferred)
    if not active(o) or not o.bearing_deg or not o.player_position or not o.target_position then return end
    local h,t=o.player_position,o.target_position
    if not (h.x and h.z and t.x and t.z) then return end
    local rx,rz=t.x-h.x,t.z-h.z
    local d=math.sqrt(rx*rx+rz*rz)
    if d<.1 then return end
    local root=math.atan(rz,rx)
    local cam=root-math.rad(o.bearing_deg)
    local b,i,f=o.motion_bank_id,o.motion_id,o.action_frame
    local lead
    if b==50 and (i==355 or i==356) then lead=127-f
    elseif b==2 and (i==363 or i==364) then lead=71-f
    elseif b==2 and (i==365 or i==366) then lead=11-f
    elseif b==2 and (i==367 or i==368) then lead=-11-f end
    if not lead then return end
    local prev=state.escape_step
    if not prev or prev.uid~=o.target_unique_index or now-prev.at>.35 or now<prev.at then prev=nil end
    local speed=o.drawn and 2.2 or 5.5
    if prev and now-prev.at>=.025 then
        local v=math.sqrt((h.x-prev.x)^2+(h.z-prev.z)^2)/(now-prev.at)
        speed=math.max(1.5,math.min(8,v))
    end
    local stride=math.max(.6,math.min(4,speed*math.min(.65,math.max(.12,lead/60))))
    local source=o.rail_point_source
    local p=o.rail_point
    local weight=source=="beam" and 2.8 or source=="warning" and 1.45 or 0
    local dx,dz,gap
    if weight>0 and p and p.x and p.y and p.z and h.y and math.abs(p.y-h.y)<5
        and (o.rail_point_age or 2)<=(source=="beam" and .45 or 1.05) then
        dx,dz=p.x-h.x,p.z-h.z
        gap=math.sqrt(dx*dx+dz*dz)
        if gap>18 then gap=nil end
    end
    -- Both local RCOL versions bind request 14 to a 6.5 m sphere.
    -- This is a risk score; the body and warning-to-beam drift can
    -- both change the effective edge of that sphere.
    local margin=gap and gap-6.5
    if margin and margin<1.5 then weight=source=="beam" and 6 or 4 end
    local best,score
    -- All 17 losses in the first 28 takeoff windows occurred at root
    -- range <=12.5 m. Use it as a risk weight, never a safe boundary.
    local radial=math.max(.15,math.min(1.45,(15-d)/4))
    for sector=0,7 do
        local angle=math.rad(sector*45)
        local x,z=math.cos(cam+angle)*stride,math.sin(cam+angle)*stride
        local gain=(math.sqrt((rx-x)^2+(rz-z)^2)-d)/stride
        local value=radial*gain+math.cos(angle-math.rad(preferred))
        if gap then
            local escape=(math.sqrt((dx-x)^2+(dz-z)^2)-gap)/stride
            value=value+weight*escape
        end
        if prev then value=value+.16*math.cos(cam+angle-prev.heading) end
        if not score or value>score then best,score=sector,value end
    end
    state.escape_step={uid=o.target_unique_index,x=h.x,z=h.z,at=now,heading=cam+math.rad(best*45)}
    local face=gap and gap>.05 and o.facing_bearing_deg and
        (o.facing_bearing_deg+math.deg(math.atan(dz,dx)-root)+180)%360-180 or nil
    o.rail_escape={sector=best,lead=lead,range=d,ground_gap=gap,margin=margin,
        ground_facing=face,source=gap and source or "geometry"}
    return best*45
end

function Rey.burst_response(o,m,h,delay)
    local e=o.rail_escape
    if not e or o.mounted or o.damage_action or o.prone
        or not active(o) or not ReyTarget.assigned(o) or o.target_legendary~=2 or o.weapon_type~=0
        or o.motion_bank_id~=2 or not o.target_found then return end
    -- eeec02 L~3800: releasing a prior storm guard during 2/363 or
    -- 364 stranded the hunter in GuardEnd for the fresh ground burst.
    if o.drawn and o.guard_active and h=="cGuard" and m=="cRailgunShortRange"
        and (o.motion_id==363 or o.motion_id==364) and o.distance<=14
        and e.lead>0 and e.lead<=61 and (o.stamina_ratio or 0)>.35
        and (not e.ground_gap or e.ground_gap<8.2) then
        return "hold",e.lead/60+.50
    end
    -- The recovery out of 217 can open RT just as the short shot
    -- changes to its takeoff clip, before its floor marker is available.
    local guard=o.gs_tracks and o.gs_tracks.guard
    if h=="cTackle" and o.drawn and o.hunter_motion_bank_id==20 and o.hunter_motion_id==217
        and (o.hunter_action_frame or 0)>=58 and o.quest_asset_id=="650002"
        and (m=="cRailgunShortRange" and (o.motion_id==363 or o.motion_id==364)
          or m=="cToRailgunShortRangeTakeOff" and (o.motion_id==365 or o.motion_id==366))
        and guard and guard.source=="bits" and guard.index==8 and guard.open and delay and delay<=.1
        and e.source=="geometry" and (e.range or 99)<7.5 and e.lead and e.lead>=2 and e.lead<=14
        and math.abs(o.facing_bearing_deg or 180)<57 and (o.stamina_ratio or 0)>.36 then
        return "hold",e.lead/60+.51
    end
    if not e.ground_gap or e.ground_gap>8.2 then return end
    -- Local Hit.GUARD_TYPE=ALL_RANGE on this specific burst and beam.
    -- 096685 lost 90 HP rolling inside a 6.5 m sphere, while a confirmed
    -- held guard had a large reaction and 13.3 HP loss. Reserve this
    -- option for deep overlaps when the hunter cannot walk out in time.
    if o.drawn and delay and delay<=.22 and m=="cRailgunShortRange"
        and (o.motion_id==363 or o.motion_id==364) and e.ground_gap<4.75
        and e.lead>=delay*60+2 and e.lead<=delay*60+26
        and (o.stamina_ratio or 0)>.55 and (o.health_ratio or 0)>.22 then
        return "hold",e.lead/60+.55
    end
    -- 95fea6 at 428.23 and 565.53: recovery opened during the first
    -- takeoff leaf. A roll cleared the line but remained in the 6.5 m
    -- child sphere as the hurt capsules came back on. Cover both phases
    -- when already facing the attacker and a guard can still start.
    if o.drawn and delay and delay<=.145 and m=="cToRailgunShortRangeTakeOff"
        and (o.motion_id==365 or o.motion_id==366) and o.action_frame<=12
        and (h=="cAttackToWalk" or h=="cAttackToWalkLater" or h=="cIdle" or h=="cMove")
        and (o.stamina_ratio or 0)>.42 and (o.health_ratio or 0)>.25
        and math.abs(o.facing_bearing_deg or 180)<=77 and e.ground_gap<6.9
        and e.lead+6>=delay*60 then
        return "hold",math.max(.56,e.lead/60+.53)
    end
    if o.drawn and delay and m=="cRailgunShortRange" and (o.motion_id==363 or o.motion_id==364)
        and e.lead>=delay*60+5 and e.lead<=delay*60+21 and e.ground_facing
        and math.abs(o.facing_bearing_deg or 180)<=83 and math.abs(e.ground_facing)<=115
        and (o.stamina_ratio or 0)>=.45 and (o.health_ratio or 0)>.18 then
        -- Requests 13/14 carry IsTechGuardBreak and IsParryBreak. Do
        -- not plan a perfect counter; try a held guard through both.
        -- 727f67: the blast is centered off the hunter's forward
        -- axis even at 3.45 m. Both request sets are ALL_RANGE.
        return "hold",e.lead/60+.53
    end
    if o.drawn==false and m=="cToRailgunShortRangeTakeOff" and (o.motion_id==365 or o.motion_id==366)
        and o.in_combat and o.move_action_enabled==true and (o.stamina_ratio or 0)>.30
        and (h=="cDash" or h=="cDodgeToDash" or (h=="cWpMoveOff" and o.hunter_motion_bank_id==20
            and o.hunter_motion_id==3 and (o.hunter_action_frame or 0)>=55))
        and math.abs(o.facing_bearing_deg or 0)>112
        and math.abs((e.sector*45-o.bearing_deg+180)%360-180)>106 then return "dive" end
end

-- Don't just stay aboard during a pass. In 4ab79d the mount ran
-- straight into set 7 twice and was still in RideRun on 50/242 f56.
function Rey.ride_crossing(o,m,category)
    if not active(o) or not o.mounted or not o.bearing_deg or o.distance>38 then return end
    local action=(o.hunter_action_name or ""):match("([%w_]+)$")
    if action~="cPorterRideRun" and action~="cPorterRideDash" and action~="cPorterRideSplint"
        and action~="cPorterRideTurn90" and action~="cPorterRideTurn180" then return end
    local b,i,f=o.motion_bank_id,o.motion_id,o.action_frame
    if Rey.wing(m) and ((b==50 and (i==242 or i==243))
        or (b==2 and (i==95 or i==98 or ((i==96 or i==99) and f<10)))) then return "wing" end
    if category=="glide" and o.distance<=28 and ((o.body_attack_set==7 and (o.body_attack_shapes or 0)>0)
        or (b==50 and i and i>=212 and i<=218)) then return "glide" end
    if m=="cRailgunShortRange" or m=="cToRailgunShortRangeTakeOff" then return "short" end
    if b==50 and i and ((m=="cToRailgunAttack" and i>=163 and i<=166 and f<128)
        or (m=="cRailgunMiddle" and (i==246 or i==247) and f<120)
        or (m=="cToRailgunFly" and i>=169 and i<=172 and f<125)
        or (m=="cToRailgunBackStepAttack" and i>=274 and i<=277 and f<98)) then return "shot" end
end

-- The ground impact is wider than the beam. Transverse distance alone
-- did not protect the hunter at 210.78s. Begin opening radial distance
-- early, then keep the chosen side for the release.
function Rey.short_clearance(o,yaw)
    if not active(o) or not o.head_axis_signed or not o.bearing_deg or o.distance>13 then return yaw end
    local delta=(yaw-o.bearing_deg+180)%360-180
    local sign=delta<0 and -1 or 1
    if math.abs(delta)<55 then return yaw end
    return o.bearing_deg+sign*math.max(115,math.min(135,math.abs(delta)))
end

-- Right of the head's forward axis is positive. The hunter looking
-- toward its origin has the opposite right vector. Preserve the chosen
-- side through the release instead of oscillating when the jaw turns.
function Rey.escape_angle(self,o,now)
    local d=o.head_axis_signed
    local along=o.head_axis_along
    if not active(o) or not d or not along or not o.head_bearing_deg or not o.bearing_deg
        or along< -1.5 or (along<.4 and math.abs(d)<1.4)
        or (o.head_age or 1)>.18 or math.abs(d)>8 then return end
    local locked=self.lane
    if not locked or locked.uid~=o.target_unique_index or now-locked.at>.38 then
        if math.abs(d)<.65 then return end
        locked={uid=o.target_unique_index,sign=d>0 and 1 or -1}
    elseif o.motion_bank_id==50 and o.motion_id and o.motion_id>=274 and o.motion_id<=277
        and o.action_name:match("cToRailgunBackStepAttack$") and o.action_frame>=58 and o.action_frame<78
        and along>=6 and d*locked.sign<=-1.4 and o.head_age<=.12 and not locked.final_adjust then
        -- 4ab79d 117.44s: right before release the jaw changed sides
        -- at 11 m along the axis. One fresh correction avoids rolling
        -- toward the centre. Ignore later jitter on the same shot.
        locked.sign,locked.final_adjust,locked.revised=-locked.sign,true,true
    elseif d*locked.sign < -3.5 and (o.motion_id==363 or o.motion_id==364)
        and o.action_frame<40 then
        locked.sign=-locked.sign
    elseif d*locked.sign < -1 and o.motion_bank_id==50 and o.action_frame<103
        and along>12 and now-locked.at>=.08 and not locked.revised then
        -- d01940: after standing up the hunter was on the other side
        -- of the long beam. Correct once, not on tiny oscillations.
        locked.sign,locked.revised=-locked.sign,true
    end
    locked.at=now
    self.lane=locked
    local facing=o.head_bearing_deg+180-math.deg(math.atan(d,along))
    local angle=(facing+90*locked.sign+180)%360-180
    -- If the moving jaw has swung right past us, avoid running into it.
    if math.abs((angle-o.bearing_deg+180)%360-180)<55 then return end
    o.rey_lane_yaw=angle
    return angle
end

function Rey.impact(o,m)
    if not active(o) then return end
    local b,i,f=o.motion_bank_id,o.motion_id,o.action_frame
    -- 15/15 recorded 214 or 215 clips before t=1417 s in ab5b83
    -- continued into a return pass. Starting Shift on the departing
    -- wing locked the player in cWpMoveOff on both 544.91 and 1232.20.
    if (m=="cBladeGlideFromGroundToGround" or m=="cBladeGlideFromGround")
        and b==50 and (i==214 or i==215)
        or (m=="cToBladeGlideFromGroundToGroundAttack" or m=="cToBladeGlideFromGroundAttack")
        and b==2 and (i==166 or i==167) then
        return "glide_return",math.huge,math.huge
    end
    if (m=="cTailAttackBackStep" or m=="cTailAttackBackStepToFly") and o.exchange then
        if b==50 and (i==187 or i==188) then return "tail_step_aim",math.huge,math.huge end
        if b==2 and (i==106 or i==107 or i==108 or i==110) then return "tail_step",20,54 end
    end
    if m=="cTailSwing" and b==2 and (i==187 or i==188) and o.exchange then
        -- Do not conflate the first arc (request 3) with the return (15).
        if f<136 then return "tail_arc_first",92,123 end
        if f<=230 then return "tail_arc_return",165,217 end
    end
    -- 2/236 and 237 are the 50-frame backstep, not the launch.
    -- Save the roll for 50/274-277; a real body contact still overrides.
    if m=="cRailgunBackStep" and ((b==2 and (i==236 or i==237))
        or (b==50 and i and i>=270 and i<=273)) then
        return "rail_backstep",math.huge,math.huge
    end
    -- A 13-frame approach into an active-at-entry blade. In c72561
    -- 2/98 f8 -> 2/99 f2 closed from 8.5 to 2.2 m in 110 ms.
    if Rey.wing(m) then
        if b==2 and (i==95 or i==98) then
            -- 2/98 f2 at 12.35 m was too early in d01940. The blade
            -- only becomes active at the next clip, which starts at f13.
            return "wing_entry",o.distance>10 and 6 or 2,13
        end
        if b==50 and (i==183 or i==184 or i==242 or i==243) then
            return "wing_windup",math.huge,math.huge
        end
    end
    -- These clips precede the physical contacts in bank 2. ab5b83
    -- L6002 fired at 50/202 f46, then L6010/L6013 tried to roll
    -- during the same locked left roll as the actual bite approached.
    if b==50 then
        if m=="cTurningBite" and (i==201 or i==202) then
            return "bite_windup",math.huge,math.huge
        end
        if (i==179 and (m=="cSlashLeftDouble" or m=="cToSlashRightDoubleSecond"))
            or (i==180 and (m=="cSlashRightDouble" or m=="cToSlashLeftDoubleSecond")) then
            return "sweep_windup",math.huge,math.huge
        end
    end
    -- d01940: the old 1.2 s fallback expired at f74. A slash at
    -- f85 was still in recovery when the next leaf fired. Both
    -- 50/151 and 152 can run to f92. Leave on action change.
    if m=="cRailgun" and b==50 and (i==151 or i==152) then
        return "rail_aim",math.huge,math.huge
    end
    -- The short electric thrust has a 71-frame windup followed
    -- by contact request 1 at f32-43 and a discharge at f33.
    if m=="cStungun" then
        if b==50 and (i==175 or i==176) then return "thrust_windup",math.huge,math.huge end
        if b==2 and (i==78 or i==79) then return "thrust",23,47 end
    end
    if m=="cBladeSlam" and b==50 and (i==315 or i==316) then
        -- 315/316 blend into 301/302 near f120. Request 9 is
        -- active on entry f3-11. In c72561 a roll at f84 was
        -- already over at contact. Don't start a new slash mid-tree.
        local n=o.motion_leaf
        if n and n.bank==2 and n.tree_end and n.tree_end>=114 and n.tree_end<=141
            and (n.id==295 or n.id==297 or n.id==298 or n.id==300) then
            return "slam_windup",n.tree_end-5,n.tree_end+12
        end
        if n and n.bank==2 and n.weight and n.weight>=.68 and n.frame and n.finish
            and (n.id==295 and math.abs(n.finish-115)<1 or
                (n.id==297 or n.id==298 or n.id==300) and math.abs(n.finish-140)<1)
            and n.frame>=0 and n.frame<=n.finish then
            local predicted=f+(n.finish-n.frame)
            if predicted>=110 and predicted<=145 then return "slam_windup",predicted-5,predicted+12 end
        end
        return "slam_windup",109,145
    end
    if m=="cTailSlam" then
        if b==50 and (i==280 or i==281) then return "tail_windup",math.huge,math.huge end
        if b==2 and (i==256 or i==257) then
            -- Native tail request 8 at f61-70. Electrical warnings
            -- spawned at f68-78 expire a second later.
            if f<=82 then return "tail_contact",52,72 end
            return "tail_spark",116,145
        end
    end
    -- c72561: f100 roll left the hunter in the blast at f117. Delay
    -- only for close, on-axis hunters who can start rolling now.
    if b==50 and i and i>=163 and i<=166 and m=="cToRailgunAttack" and o.distance<=14
        and o.head_axis_offset and o.head_axis_offset<2.8 and (o.head_axis_along or -1)>0
        and o.move_action_enabled==true then return "rail_close",105,132 end
    if o.head_axis_signed and o.head_age and o.head_age<=.18 then
        -- The 50/169 roll at f94.7 was already at f8 by f104 and
        -- failed at f114. For 2/366 the f6 roll failed at 2/368 f4.
        if o.move_action_enabled==true and m=="cToRailgunFly" and b==50 and i and i>=169 and i<=172
            and math.abs(o.head_axis_signed)<4 then return "rail_air",101,132 end
        if m=="cToRailgunShortRangeTakeOff" and b==2 and (i==365 or i==366) then
            -- Five actual rolls in 4ab79d ended in a terrain impact on
            -- 367/368. Leave a slightly later roll for a mobile hunter,
            -- but keep the existing buffer for a committed action.
            local a=(o.hunter_action_name or ""):match("([%w_]+)$")
            local free=a=="cDash" or a=="cRun" or a=="cMove" or a=="cIdle"
            return "rail_takeoff",free and o.distance<=13 and 12 or 9,24
        end
    end
end

-- Two different clocks: the body sweep ends at f121 but the last
-- warning laid at f140 can still discharge in the NEXT action.
function Rey.spark(self,o,now,m)
    if not active(o) or not o.player_position or not o.target_unique_index then self.spark=nil;return end
    local f,i=o.action_frame,o.motion_id
    local p=o.player_position
    if not p.x or not p.z then return end
    if o.motion_bank_id==2 and (i==86 or i==87) and m and m:find("Slash") and m:find("Double")
        and f>=106 and f<=140 and o.distance<=12 then
        local previous=self.spark
        if not previous or previous.uid~=o.target_unique_index or previous.move~=m
            or math.abs(previous.at-(now-f/60))>.42 then
            self.spark={x=p.x,z=p.z,uid=o.target_unique_index,at=now-f/60,move=m,side=self.side,
                second=m:match("DoubleSecond$")~=nil}
        else previous.at=now-f/60 end
    end
    local s=self.spark
    if not s then return end
    local frame=(now-s.at)*60
    if frame>207 or s.uid~=o.target_unique_index or (p.x-s.x)^2+(p.z-s.z)^2>=25
        or o.mounted or o.distance>18 then self.spark=nil;return end
    -- ab5b83 L4255: a counter at f135 entered cCharge, leaving no
    -- available roll against the first residual pulse at estimated f180.
    if frame>=131 then
        o.rey_spark_frame=frame
        o.rey_spark_second=s.second
        return frame
    end
end
return Rey
