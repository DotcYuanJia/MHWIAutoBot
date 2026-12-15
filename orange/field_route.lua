local ItemBusy=require("orange.policy.items").busy
local ReyTarget=require("orange.rey_target")
-- Short route corrections on ST101. Nodes are on-foot recordings, not
-- a complete collision map. Missing cells do not imply obstacles.
local grid=require("orange.rey_floor")
local Defense=require("orange.gs_defense")
local Stow=require("orange.stow")
local F={}
local abs,min,max,sqrt=math.abs,math.min,math.max,math.sqrt
local step={2048,2049,1,-2047,-2048,-2049,-1,2047}
local headings={forward=0,forward_right=45,right=90,back_right=135,back=180,back_left=-135,left=-90,forward_left=-45}
local free={cRun=true,cDash=true,cMove=true,cWalk=true,cAimWalk=true,cIdle=true,cAimIdle=true,
    cRunStop=true,cDashStop=true,cMoveStop=true,cWpMoveOff=true,cDodgeToDash=true,cDodgeToRun=true}
local function len(x,z)return sqrt(x*x+z*z)end
local function key(x,z)return math.floor(x/4)*2048+math.floor(z/4)end
local function wrap(x)return (x+180)%360-180 end
local function valid(p)return p and p.x and p.y and p.z end
local function origin(p)
    local n=key(p.x,p.z)
    local a=grid[n]
    if a and abs(a[2]-p.y)<=2.1 then return n,a end
    local best,dist=nil,3.3
    for _,e in ipairs(step) do
        local v=grid[n+e]
        if v and abs(v[2]-p.y)<1.25 then
            local d=len(v[1]-p.x,v[3]-p.z)
            if d<dist then best,dist=n+e,d end
        end
    end
    return best,grid[best]
end
local function samples(o,yaw,span)
    local p,r=o.player_position,o.target_position
    if not valid(p) or not valid(r) or not o.bearing_deg then return -1 end
    local cam=math.atan(r.z-p.z,r.x-p.x)-math.rad(o.bearing_deg)
    local dx,dz=math.cos(cam+math.rad(yaw)),math.sin(cam+math.rad(yaw))
    local count,peak=0,0
    for i=1,3 do
        local d=i*span/3
        local v=grid[key(p.x+dx*d,p.z+dz*d)]
        if v then
            local dy=abs(v[2]-p.y)
            if v[6]==1 or dy>1.3+.26*d then return -1 end
            peak=max(peak,dy)
            count=count+1
        end
    end
    return count,peak
end
function F.can_roll(o,yaw,span)
    return samples(o,yaw,span or 4.5)>=2
end

-- A is an edge, but the stick is sampled at the actual transition.
-- A guard exit at f4 needs another 11 frames to enter the roll. Keep
-- the chosen world heading until that transition, without pressing A
-- again or blocking a new attack/defence from the game-side planner.
local steering={turn=true,approach=true,strafe=true,blade_aim=true,sprint=true}
function F.roll_input(c,o,t,h,i,note)
    o.roll_buffer=nil
    local held=c.roll_heading
    if not c.config or c.config.input_backend~="gamepad" or not ReyTarget.assigned(o)
        or o.quest_asset_id~="650002" or o.mounted~=false or not o.target_unique_index
        or not o.target_object_address or o.prone or o.damage_action or o.slinger_aim_active
        or o.hunter_motion_bank_id~=20 or not o.hunter_action_frame or o.gs_sensor_error
        or o.weapon_type~=0 then c.roll_heading=nil;return i,note end
    local id,frame=o.hunter_motion_id,o.hunter_action_frame
    local a=i and i.action
    if held then
        local valid=t>=held.at and t<held.stop and held.owner==o.target_object_address
            and held.uid==o.target_unique_index and held.id==id and held.h==h
            and frame>=held.frame-1 and not (o.gs_response and o.gs_response.result=="observed")
        if valid and (not a or steering[a] and not (i.side_item or i.use_selected)) then
            local delta=held.cam and o.camera_yaw_deg and wrap(o.camera_yaw_deg-held.cam) or 0
            o.roll_buffer={stage="stick",from=h,left=held.stop-t,yaw=wrap(held.yaw-delta)}
            if i then c.next_input=min(c.next_input or t,t+.034) end
            if t-held.at>=.12 and abs(delta-held.delta)>7 then
                held.delta=delta
                return {action="strafe",move_yaw=o.roll_buffer.yaw,duration=max(.05,held.stop-t)},
                    "retain buffered roll heading as the view turns"
            end
            return nil,"keep the buffered roll stick until the cancel opens"
        end
        c.roll_heading=nil
    end
    if a~="dodge" or i.dive or not h then return i,note end
    local w=Defense.window(h,id,"dodge")
    local tr=o.gs_tracks
    local bit=tr and tr.slot==0 and (tr.dodge_bits or tr.dodge)
    local yaw=i.move_yaw or headings[i.direction]
    if not yaw or not w or frame<w[1] or frame>=w[2] or not bit or bit.index~=3
        or bit.source~="bits" or not bit.pre or bit.open then return i,note end
    local delay=Stow.lock(o,h) or (w[2]-frame)/60
    local span=min(.49,delay+.105)
    if span<=(i.duration or .16) then return i,note end
    i.duration=span
    c.roll_heading={h=h,id=id,frame=frame,at=t,stop=t+span,yaw=yaw,cam=o.camera_yaw_deg,
        delta=0,owner=o.target_object_address,uid=o.target_unique_index}
    o.roll_buffer={stage="pre",from=h,left=span,yaw=yaw}
    return i,note
end

-- Preserve an actual solved escape. For a left/right fallback, check
-- the height change along the whole roll. In 41c2f8 a "walked" cell
-- was still 1.88 m below the hunter and A turned into cJump.
function F.roll_lane(c,o,t,h,i)
    o.roll_terrain=nil
    local prior=c.roll_probe
    if prior and (prior.uid~=o.target_unique_index or prior.owner~=o.target_object_address
        or t<prior.at or t-prior.at>.64 or o.mounted) then c.roll_probe=nil;prior=nil end
    if prior then
        if h and h:find("^cDodge") then prior.rolled=true end
        if prior.rolled and h=="cJump" then
            o.roll_terrain={result="jump",elapsed=t-prior.at,attempt=prior.direction}
            c.roll_probe=nil
        end
    end
    if not i or i.action~="dodge" or o.quest_asset_id~="650002" or o.target_id~=23
        or o.mounted or not ReyTarget.assigned(o) or not valid(o.player_position)
        or not valid(o.target_position) or not o.bearing_deg then return end
    local q=o.hit_forecast
    if (i.direction=="right" or i.direction=="left") and not i.move_yaw and not i.dive
        and not i.instinct and not i.close_route and not o.ground_events and not o.beam_events
        and not (o.storm or o.ground_escape or o.beam_risk or o.rail_escape or o.rey_spark_frame)
        and not (q and (q.entry or q.eta or q.overlap or q.roll or q.source=="active"))
        and not (o.exchange and o.exchange.slam_source) then
        local yaw=headings[i.direction]
        local n,dy=samples(o,yaw,4.4)
        if n<0 or n>=2 and dy>1.32 then
            local k,other=samples(o,-yaw,4.4)
            if k==3 and other<.72 then
                local alt=i.direction=="left" and "right" or "left"
                o.roll_terrain={from=i.direction,to=alt,drop=dy,other=other}
                i.direction=alt
            end
        end
    end
    c.roll_probe={uid=o.target_unique_index,owner=o.target_object_address,at=t,
        direction=i.direction or i.move_yaw}
end

-- In a confirmed long knockdown an unmapped patch is not a wall.
-- Keep the distinction explicit and still reject any observed edge.
function F.opening_roll(o,yaw)
    local n,dy=samples(o,yaw,4.3)
    if n<0 then return end
    if n>=2 then return "walked" end
    if dy<=1.3 and math.abs(o.player_position.y-o.target_position.y)<=1
        and not (o.pursuit and o.pursuit.block) then return "level_unmapped" end
end

-- A missing floor cell is unknown. Prefer an actually walked, flatter
-- alternative only when all three samples on it agree. Keep some inward
-- velocity. Do not oscillate or cross back during the targeting phase.
function F.approach_lane(o,dir,span,side)
    if not o.bearing_deg or span<=0 then return end
    if side then
        local heading=wrap(o.bearing_deg+side)
        local n,dy=samples(o,heading,span)
        if n>=2 and dy<=1.3 then return heading,side end
        return
    end
    if span<4.5 or F.can_roll(o,dir,span) then return end
    local turn,best
    for offset=-60,60,120 do
        local n,dy=samples(o,o.bearing_deg+offset,span)
        if n==3 and dy<=1.3 and (not best or dy<best) then turn,best=offset,dy end
    end
    if turn then return wrap(o.bearing_deg+turn),turn end
end
-- Search only links that were actually walked. Reward wider, level
-- patches and avoid crossing the monster or increasing its leash.
function F.route(p,r,mode,avoid,heading)
    local n,a=origin(p)
    if not a then return end
    local d=len(r.x-p.x,r.z-p.z)
    local queue,seen={{id=n,depth=0}},{[n]=true}
    local index,best,top=1,nil,-1000
    while index<=#queue and index<=96 do
        local q=queue[index];index=index+1
        local cur=grid[q.id]
        if q.depth<6 then
            for k,s in ipairs(step) do
                local id=q.id+s
                local v=grid[id]
                if (cur[5] & (1<<(k-1)))~=0 and v and not seen[id] and v[6]==0 and id~=avoid then
                    local dx,dz=v[1]-p.x,v[3]-p.z
                    local travel=len(dx,dz)
                    local gap=len(r.x-v[1],r.z-v[3])
                    local legal=not heading or q.depth>0 or dx*math.cos(heading)+dz*math.sin(heading)>.44*travel
                    if legal and travel<=17.5 and abs(p.y-v[2])<5.3 and gap>=3.1 and gap<min(33,d+12.5) then
                        local child={id=id,prev=q,depth=q.depth+1}
                        queue[#queue+1],seen[id]=child,true
                        local score=v[4]-.80*travel-1.9*child.depth-1.85*abs(v[2]-p.y)
                            -max(0,gap-16)*2.4+min(6,d-gap)*.5
                        if mode=="bypass" then score=score+2.8*(d-gap) end
                        if score>top and travel>=4.1 and (mode~="lure" or gap>6.2 and v[4]>=max(a[4]+17,58)) then
                            best,top=child,score
                        end
                    end
                end
            end
        end
    end
    if not best then return end
    local route={}
    while best.prev do table.insert(route,1,best.id);best=best.prev end
    return route
end

local function tracked(c,o)
    return c.config and c.config.input_backend=="gamepad" and o.target_profile=="rey_dau"
        and ReyTarget.assigned(o) and o.target_id==23 and o.target_legendary==2 and o.weapon_type==0
        and o.target_found and o.target_object_address and o.target_unique_index and o.in_combat
        and o.mounted==false and valid(o.player_position) and valid(o.target_position)
        and o.bearing_deg and (o.distance or 99)<34 and (o.target_hp or 0)>0 and (o.health_ratio or 0)>0
        and not (o.ending or o.loading or o.failed or o.result or o.wakeup)
end
local function locks(o)
    local a=o.rey_attention
    return o.targeting_player==true and (o.enemy_target_age or 1)<=.18
        and (a and a.player==true or not a and o.hostile_target_is_player==true)
end
local function clear(c,o,t)
    local live=o.hit_forecast
    return not (o.rail_escape or o.beam_risk or o.beam_events or o.ground_events or o.ground_escape
        or o.storm or o.rey_spark_frame or o.body_attack_read_error or o.ground_sensor_error
        or live and (live.entry or live.eta) or (o.body_attack_shapes or 0)>0
        or o.guard_active or o.prone or o.damage_action or ItemBusy(o) or o.roar_frames_left
        or c.charge_until or c.tackle_setup or c.offset_cast or c.block_carry or c.rescue
        or o.wing_plan or c.wing_plan and c.wing_plan.last and o.rey_tempo and c.wing_plan.serial==o.rey_tempo.serial
            and t>=c.wing_plan.last and t-c.wing_plan.last<.25
        or c.wake and c.wake.run or (c.guard_until or 0)>t or o.air_rail
        or o.weak_damage_action or o.aim_kind=="active_head" or o.aim_kind=="open_wound"
        or o.aim_kind=="active_weak_point" or o.combat_plan and o.combat_plan.prepare
        or o.exchange and (o.exchange.reserve or o.exchange.stage=="topple" or o.exchange.stage=="stagger")
        or o.threat_timeline and o.threat_timeline.phase)
end
local function progress(s,o,t,h,move)
    local p=o.player_position
    if h and h:find("Wall",1,true) then
        if not s.wall or t-s.wall>1 then s.strikes=(s.wall and t-s.wall<12) and (s.strikes or 1)+1 or 1 end
        s.wall=t
    end
    local push=s.push
    if not free[h] or not o.move_action_enabled or o.damage_action or o.prone then
        s.push=nil
    elseif move then
        if not push or t-push.last>.40 then
            s.push={at=t,x=p.x,z=p.z,last=t,n=1}
        else
            push.n,push.last=push.n+1,t
            if t-push.at>.65 and push.n>=3 then
                if len(p.x-push.x,p.z-push.z)<.52 then
                    s.stall=t
                    if s.path then s.avoid=s.path[1];s.path=nil end
                end
                s.push=nil
            end
        end
    end
end
function F.guide(c,o,t,h,i,note)
    o.field_route=nil
    if not tracked(c,o) then c.foothold=nil;return i,note end
    local s=c.foothold
    if not s or s.uid~=o.target_unique_index or s.owner~=o.target_object_address or t<s.last or t-s.last>.41 then
        s={uid=o.target_unique_index,owner=o.target_object_address}
        c.foothold=s
    end
    s.last=t
    local p,r=o.player_position,o.target_position
    if locks(o) then s.lock=s.lock or t else s.lock=nil end
    -- Flash aiming may replace an approach after the decision step.
    -- The stationary interval while LT is held is intentional.
    if o.slinger_aim_active or ItemBusy(o) or o.sharpening or i and (i.use_selected or i.side_item or i.rear_step) then
        s.path,s.push,s.stall=nil,nil,nil
        return i,note
    end
    local move=i and (i.action=="approach" or i.action=="strafe")
    progress(s,o,t,h,move)
    if not move then
        if i and i.action~="turn" then s.path,s.push=nil,nil end
        return i,note
    end
    if not free[h] or not o.move_action_enabled or not clear(c,o,t) or i.exit_focus or i.face_step
        or i.air_rail or i.track_blade or i.wing_offset or i.wing_step or i.from_read
        or (o.health_ratio or 0)<.37 or (o.stamina_ratio or 0)<.20 then
        s.path=nil
        return i,note
    end
    local d=len(p.x-r.x,p.z-r.z)
    local cam=math.atan(r.z-p.z,r.x-p.x)-math.rad(o.bearing_deg)
    local blocked=s.stall and t-s.stall<1.1 or o.pursuit and o.pursuit.block=="stationary"
    local wall=s.wall and t-s.wall<4.0
    if d<3.5 or d>29 or (o.aim_reachable and (o.aim_distance or 99)<5.8)
        or (o.rey_recovery_frames or 0)>65 and not (blocked or wall) then
        s.path=nil
        return i,note
    end
    local id,node=origin(p)
    local tight=node and node[4]<=58 and node[6]==0
    local cliff=abs(r.y-p.y)>4.6 and o.target_airborne==false and d<14
    local caught=blocked or wall or node and node[6]==1 or cliff
    -- 5732fa L4301: taking a long detour during a short roar cost
    -- the first punish. Only the escape from a real obstacle survives.
    local soft=(o.action_name or ""):match("[.+]cRoar") or (o.action_name or ""):match("[.+]cDamage")
    if soft and not blocked and not cliff then s.path=nil;return i,note end
    local lure=s.lock and t-s.lock>.18 and (o.health_ratio or 0)>=.45 and d<22 and not soft
    local direct=i.move_yaw or headings[i.direction or "forward"] or 0
    local m=cam+math.rad(direct)
    local dest=grid[key(p.x+math.cos(m)*4.2,p.z+math.sin(m)*4.2)]
    local edge=dest and (dest[6]==1 or abs(dest[2]-p.y)>3.85) or false
    if not s.path or t>=s.until_at or (s.mode=="lure" and not lure) then
        s.path=nil
        if t<(s.next_try or 0) and not (blocked and s.stall~=s.handled) then return i,note end
        local mode=lure and (tight or caught or edge) and "lure" or (caught or edge) and "bypass"
        if not mode then return i,note end
        s.handled=s.stall
        s.next_try=t+.58
        local path=F.route(p,r,mode,s.avoid,i.action=="strafe" and not blocked and m or nil)
        s.avoid=nil
        if path then
            s.mode,s.path,s.until_at=mode,path,t+(mode=="lure" and 1.85 or 1.1)
            s.next_try=t+(mode=="lure" and 4.7 or 2.1)
        elseif blocked and s.escape_at~=s.stall then
            s.escape_at,s.reverse=s.stall,not s.reverse
            i.move_yaw=wrap(direct+(s.reverse and 81 or -81))
            i.duration=.26
            o.field_route={mode="unstick",yaw=i.move_yaw}
            return i,"sidestep after measured loss of movement"
        else return i,note end
    end
    local path=s.path
    while path[1] and len(grid[path[1]][1]-p.x,grid[path[1]][3]-p.z)<1.75 do table.remove(path,1) end
    if not path[1] then s.path=nil;return i,note end
    local next_=grid[path[1]]
    local dx,dz=next_[1]-p.x,next_[3]-p.z
    if len(dx,dz)>8.5 or abs(next_[2]-p.y)>2.95 then s.path=nil;return i,note end
    local dir=wrap(math.deg(math.atan(dz,dx)-cam))
    if s.mode=="lure" and o.drawn and not blocked and d<11 and abs(wrap(dir-direct))>102 then
        s.path=nil
        return i,note
    end
    if i.action=="strafe" and not blocked and abs(wrap(dir-direct))>64 then return i,note end
    if i.action=="approach" and d<8.5 and math.cos(math.rad(dir-o.bearing_deg))>.68 then return i,note end
    i.move_yaw=dir
    i.steer_degrees=max(-16,min(16,o.bearing_deg*.46))
    i.duration=min(.24,max(.155,i.duration or .17))
    o.field_route={mode=s.mode,cell=id,score=node and node[4],goal=grid[path[#path]][4],next=path[1],
        yaw=dir,original=direct,lock=lure and true or false,blocked=blocked or nil,edge=edge or nil}
    return i,s.mode=="lure" and "lead tracked monster into open ground" or "take a recorded exit around terrain"
end
return F
