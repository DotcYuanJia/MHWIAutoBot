local ReyTarget=require("orange.rey_target")
-- One optional sneak on the assigned target. The gamepad may try the
-- ordinary interaction on the final rear approach before the icon appears.
local Sneak={}
Sneak.__index=Sneak

local function invoke(obj,name,...)
    if not obj then return nil,false end
    local ok,v=pcall(obj.call,obj,name,...)
    if ok then return v,true end
    return nil,false
end
local function finite(n)return type(n)=="number" and n==n and math.abs(n)<math.huge end
local function xyz(v)
    return v and finite(v.x) and finite(v.y) and finite(v.z)
end
local function direction(matrix,p,q)
    if not matrix or not xyz(p) or not xyz(q) then return end
    local x,z=q.x-p.x,q.z-p.z
    local axis=matrix[2]
    local fx,fz=-axis.x,-axis.z
    if fx*fx+fz*fz<0.001 then return end
    local distance=math.sqrt(x*x+z*z)
    return distance>0.05 and math.deg(math.atan(fx*z-fz*x,fx*x+fz*z)) or 0,distance
end
local probe, next_read
function Sneak.reset_readings() probe,next_read=nil,nil end

function Sneak.observe(browser,hunter,obs,facing,matrix,now)
    if not browser or not hunter or not finite(obs.target_unique_index) or obs.target_unique_index<0
        or not finite(obs.distance) or obs.distance>25 or obs.in_combat~=false or obs.ending or obs.success or obs.failed
        or (obs.hit_count or 0)>0 then Sneak.reset_readings();return end
    if not probe or probe.uid~=obs.target_unique_index or probe.mission~=obs.quest_id
        or not next_read or now>=next_read or now<probe.at then
        local player=invoke(hunter,"get_GameObject")
        local allowed
        if player then allowed=invoke(browser,"isEnableStealthAttack(via.GameObject)",player) end
        local ray,ray_ok=invoke(invoke(hunter,"get_SightController"),"get_RayHitEnemyStealthAttack")
        local ray_match
        if ray_ok then
            ray_match=false
            if ray then
                local target_id=invoke(ray,"get_EmID")
                local uid=invoke(ray,"get_UniqueIndex")
                ray_match=uid==obs.target_unique_index and target_id==obs.target_id
            end
        end
        local icon=invoke(browser,"get_StealthIconPos")
        local t=obs.target_position
        if not xyz(icon) or not xyz(t) or (icon.x-t.x)^2+(icon.y-t.y)^2+(icon.z-t.z)^2>625 then icon=nil end
        probe={at=now,uid=obs.target_unique_index,mission=obs.quest_id,eligible=allowed,
            sight_match=ray_match,other_target=ray and not ray_match or nil,combat_player=invoke(browser,"get_IsCombatPl"),
            combat_monster=invoke(browser,"get_IsCombatEm"),
            icon=icon and {x=icon.x,y=icon.y,z=icon.z} or nil}
        next_read=now+0.08
    end
    local p,t=obs.player_position,obs.target_position
    local s={uid=probe.uid,at=probe.at,eligible=probe.eligible,sight_match=probe.sight_match,
        combat_player=probe.combat_player,combat_monster=probe.combat_monster,other_target=probe.other_target}
    obs.sneak=s
    if not xyz(p) or not xyz(t) then return end
    s.target_bearing=direction(matrix,p,probe.icon or t)
    local fx,fz=facing and facing.forward_x,facing and facing.forward_z
    if not finite(fx) or not finite(fz) then return end
    local dx,dz=p.x-t.x,p.z-t.z
    local along,side=dx*fx+dz*fz,fx*dz-fz*dx
    -- Stay on the nearer flank while in front of the target. When behind
    -- it, close on a point three metres aft of its root, never across its face.
    local offset=along < -2 and 0 or (side<0 and -6 or 6)
    local rear={x=t.x-3*fx-fz*offset,y=t.y,z=t.z-3*fz+fx*offset}
    s.rear_bearing,s.rear_distance=direction(matrix,p,rear)
    s.behind=along < -1
end

function Sneak.new(config)
    return setmetatable({report={attempts=0},next_input=0,
        pad=config and config.input_backend=="gamepad"},Sneak)
end
local function stealth(name)
    return name=="app.Wp00Action.cStealthAttack" or name=="app.Wp00Action.cStealthJumpAttack"
end
-- These are sustained, on-ground ride actions observed in real hunts. Landing
-- and step-fall jumps may both report move_action_enabled=true.
local ride_ground={
    ["app.PlayerCommonAction.cPorterRideRun"]=true,
    ["app.PlayerCommonAction.cPorterRideDash"]=true,
    ["app.PlayerCommonAction.cPorterRideIdle"]=true,
}
local function dismounting(name)
    return type(name)=="string" and name:match("^app%.PlayerCommonAction%.cPorterDismount")~=nil
end
function Sneak:step(obs,now)
    local r=self.report
    local function result(handled,detail,intent)
        r.handled,r.state=handled,detail
        return intent,detail,r
    end
    local function stop(detail)
        self.finished=true
        return result(false,detail)
    end
    local function press(detail,action,duration)
        self.next_input=now+duration+0.07
        return result(true,detail,{action=action,duration=duration})
    end
    if self.finished then return result(false,r.state) end
    if obs.playing~=true or obs.loading or obs.ending or obs.success or obs.failed then return result(false,"outside_opening") end
    if self.uid and obs.target_unique_index~=self.uid then return stop("opening_target_lost") end
    if self.early_at and not self.sent_at and (stealth(obs.hunter_action_name)
        or stealth(obs.last_hit_action) and finite(obs.last_hit_time) and obs.last_hit_time>=self.early_at) then
        self.sent_at=self.early_at
        r.early_confirmed=true
    end
    if self.sent_at then
        if stealth(obs.hunter_action_name) then r.executed=true end
        if stealth(obs.last_hit_action) and finite(obs.last_hit_time) and obs.last_hit_time>=self.sent_at then
            r.hit_confirmed,r.damage=true,obs.last_hit_damage
            return stop("sneak_hit_confirmed")
        end
        if r.executed and not stealth(obs.hunter_action_name) then return stop("sneak_animation_observed") end
        if not r.executed and (obs.damage_action or obs.prone or (obs.health_ratio or 0)<0.75) then
            return stop("sneak_interrupted")
        end
        if now-self.sent_at>(r.executed and 5 or 1.2) then return stop("sneak_request_ended") end
        return result(true,"await_sneak_animation")
    end
    if (obs.hit_count or 0)>0 or obs.in_combat==true or obs.damage_action or obs.prone
        or (obs.enemy_state and (obs.enemy_state.combat_player or obs.enemy_state.combat_started_at)) then
        return stop("monster_engaged")
    end
    if not obs.target_found or not finite(obs.distance) or obs.distance>20 then return result(false,"outside_sneak_range") end
    local s=obs.sneak
    if not s or s.uid~=obs.target_unique_index or not finite(s.at) or now-s.at>0.20 or s.at>now then
        -- A stale sample between two fresh ones must not let ordinary travel
        -- dismount in mid-air or ordinary melee draw on the undetected target.
        if self.last_probe and now-self.last_probe<0.30 and obs.in_combat==false and
            (not s or s.uid==obs.target_unique_index) then
            return result(true,"await_fresh_opening_sample")
        end
        return result(false,"sneak_unobserved")
    end
    if s.combat_player or s.combat_monster then return stop("monster_engaged") end
    if s.combat_player~=false or s.combat_monster~=false or obs.in_combat~=false or obs.weapon_type~=0
        or obs.target_airborne==true or (obs.health_ratio or 0)<0.75 then return result(false,"sneak_gate_unavailable") end
    self.last_probe=now
    if not self.transit_deadline then self.transit_deadline,self.uid=now+12,s.uid end
    local pad=self.pad and ReyTarget.assigned(obs) and obs.target_id==23
        and obs.target_profile=="rey_dau" and obs.target_legendary==2
    local expired=now>=self.transit_deadline or self.deadline and now>=self.deadline
    -- 5732fa: already 6.1 m from the root and facing the rear, with a
    -- 140 ms wait for the sight accessor. Keep the left stick engaged.
    -- One early edge only, never on a different target. A later native
    -- confirmation may issue one retry if the animation did not begin.
    -- ca85c7: on the straight run-in the native prompt followed at 9.5 m.
    -- Only extend the estimate when following a walking, eligible back.
    local move=(obs.action_name or ""):match("([%w_]+)$")
    local tracking=(move=="cWalk" or move=="cSearch" or move=="cSmellSearchMin")
        and s.eligible==true and finite(obs.head_facing_player_deg) and obs.head_facing_player_deg>=150
        and finite(s.target_bearing) and math.abs(s.target_bearing)<=9
    if pad and not self.early_at and obs.mounted==false and obs.drawn==false
        and obs.move_action_enabled==true and not (obs.item_pending or obs.slinger_aim_active
            or obs.aim_active or s.other_target or s.sight_match==true or self.saw_foot_prompt)
        and s.behind==true and now-s.at<=.15 and (obs.head_age or 1)<=.16
        and finite(obs.head_facing_player_deg) and obs.head_facing_player_deg>=126
        and finite(s.target_bearing) and math.abs(s.target_bearing)<=20
        and finite(s.rear_distance) and s.rear_distance<=(tracking and 7.2 or 5.25) and obs.distance>=1.5
        and obs.distance<=(tracking and 9.95 or s.eligible and 7.8 or 5.8) and now<self.transit_deadline+5
        and xyz(obs.player_position) and xyz(obs.target_position)
        and math.abs(obs.player_position.y-obs.target_position.y)<3.2 then
        local h=(obs.hunter_action_name or ""):match("([%w_]+)$")
        if h=="cRun" or h=="cRunStop" or h=="cDash" or h=="cWalk" or h=="cIdle"
            or h=="cPorterDismountLandMoving" and obs.hunter_motion_bank_id==57
                and obs.hunter_motion_id==22 and (obs.hunter_action_frame or 0)>=11 then
            self.early_at,self.next_input=now,now+.107
            r.at,r.uid,r.attempts,r.early_distance=now,s.uid,1,obs.distance
            r.prompt_geometry="rear_approach"
            return result(true,"early_rear_sneak",{action="sneak_attack",duration=.09,
                rear_approach=true,move_yaw=s.target_bearing})
        end
    end
    if self.early_at and now-self.early_at<.125 then return result(true,"wait_for_sneak_input_edge") end
    -- e6c607 and a8f64d: ordinary travel overtook the walking target
    -- after the opener timed out. Keep listening for a real rear prompt
    -- during the run-in, without ever delaying the ordinary draw.
    if expired then
        if not pad or now>=self.transit_deadline+5 then return stop("opening_window_expired") end
        if obs.mounted~=false or obs.drawn~=false or obs.distance>8.4 or not s.eligible
            or not s.sight_match or not s.behind or now-s.at>.14 or obs.move_action_enabled~=true
            or dismounting(obs.hunter_action_name) then return result(false,"opening_window_expired") end
    end
    if obs.mounted==true then
        if not ride_ground[obs.hunter_action_name] then return result(true,"wait_for_grounded_ride") end
        -- 9530c4 dismounted from 19.77 m along the rear axis, then landed
        -- 9 m short of the intended point as the monster took off.
        if not self.last_dismount and obs.mount_navigating==true and obs.distance>14
            and s.eligible and s.behind and finite(s.rear_bearing) and math.abs(s.rear_bearing)<18 then
            self.ride_in=self.ride_in or now
            if now-self.ride_in<.70 then return result(true,"ride_to_rear_dismount") end
        end
        if self.last_dismount and now-self.last_dismount<1.4 then return result(true,"waiting_for_dismount") end
        if (r.dismount_requests or 0)>=2 then return stop("dismount_not_confirmed") end
        r.dismount_requests=(r.dismount_requests or 0)+1
        self.last_dismount=now
        return press("dismount_for_sneak","dismount",0.15)
    end
    if obs.mounted~=false then return result(false,"mount_unknown") end
    if dismounting(obs.hunter_action_name) then
        if obs.hunter_action_name:match("cPorterDismountLandMoving$") and obs.move_action_enabled==true
            and now>=self.next_input and s.eligible and s.behind and not s.sight_match
            and finite(s.rear_distance) and s.rear_distance>3 and finite(s.rear_bearing) and math.abs(s.rear_bearing)<15 then
            self.next_input=now+.18
            return result(true,"walk_out_of_landing",{action="approach",duration=.2,move_yaw=s.rear_bearing,steer_degrees=s.rear_bearing})
        end
        return result(true,"finish_dismount_before_sneak")
    end
    if not self.deadline then self.deadline=now+7.5 end
    if now<self.next_input and not (pad and s.eligible and s.sight_match and s.behind
        and obs.drawn==false and obs.move_action_enabled==true and now-s.at<=.14) then
        return result(true,"opening_input_settling")
    end
    if obs.drawn==true then
        if self.sheathed then return result(true,"waiting_for_sheathe") end
        self.sheathed=true
        return press("sheathe_for_sneak","sheathe",0.16)
    end
    if obs.drawn~=false or s.eligible==nil or s.sight_match==nil then return result(false,"eligibility_unreadable") end
    -- At the root of the large Rey Dau in c72561, the root-plane flag was
    -- false although the hunter was behind the moving head and the game
    -- explicitly offered a sneak on the matching UID. Keep both native gates.
    local head_rear=s.behind==false and obs.target_profile=="rey_dau" and obs.target_legendary==2
        and finite(s.uid) and s.uid>=0 and obs.distance>=0 and obs.distance<=3
        and finite(obs.head_distance) and obs.head_distance>0 and obs.head_distance<=5
        and finite(obs.head_facing_player_deg) and obs.head_facing_player_deg>=130
        and obs.head_facing_player_deg<=180 and finite(obs.head_age) and obs.head_age>=0
        and obs.head_age<=0.15 and now-s.at<=0.15
    local prompt=s.eligible==true and s.sight_match==true and (s.behind~=false or head_rear)
    if prompt then self.saw_foot_prompt=true end
    if self.saw_foot_prompt and s.eligible==false then return stop("sneak_eligibility_lost") end
    if prompt and obs.move_action_enabled==true then
        self.sent_at=now
        r.at,r.uid,r.attempts=now,s.uid,self.early_at and 2 or 1
        r.prompt_geometry=head_rear and "king_rey_close_head_rear" or (s.behind and "rear" or "native_only")
        return press("use_confirmed_sneak","sneak_attack",0.09)
    end
    if obs.move_action_enabled~=true then return result(true,"wait_for_opening_movement") end
    local face,dist=s.rear_bearing,s.rear_distance
    if s.behind and dist and (dist<1.0 or s.eligible) then
        face=s.target_bearing
        dist=obs.distance>2.5 and obs.distance or 0
    elseif not finite(face) and s.eligible and finite(s.target_bearing) then
        face,dist=s.target_bearing,0
    end
    if not finite(face) or not finite(dist) then return result(false,"rear_geometry_unavailable") end
    -- The .20 s pulses produced cWalkStop on consecutive controller
    -- samples. Refresh full LS during the run, then ease in at the hip.
    -- On a wide approach circle the flank while keeping the icon in view.
    if pad and dist>2.75 and math.abs(face)<=60 and not obs.item_pending then
        local look=finite(s.target_bearing) and s.target_bearing or face
        self.next_input=now+.117
        return result(true,"run_to_sneak_position",{action="approach",duration=.246,
            move_yaw=face,stick=1,steer_degrees=math.max(-21,math.min(21,look*.6))})
    end
    if math.abs(face)>16 then
        self.next_input=now+0.12
        return result(true,"turn_for_sneak",{action="turn",degrees=math.max(-50,math.min(50,face))})
    end
    if dist<0.75 then return result(true,"waiting_for_native_sneak_prompt") end
    self.next_input=now+0.24
    return result(true,"walk_to_sneak_position",{action="approach",duration=0.20,
        move_yaw=face,stick=dist<1.7 and .63 or .86,steer_degrees=face})
end
return Sneak
