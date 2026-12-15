local ReyTarget=require("orange.rey_target")
-- ST101, GM019_001_00. Read only. A successful hook requires the
-- live game UI to select the same GameObject as the local stage actor.
local R={}
local last,next_at=nil,0
local id
local function horizontal(a,b)
    return math.sqrt((a.x-b.x)^2+(a.z-b.z)^2)
end
-- Point graph provides separate ceiling and ground anchors, 39.2 m apart.
local ceiling={x=-403.256,y=18.996,z=1639.833}
local ground={x=-403.184,y=-20.225,z=1639.849}
local function scan(o,now,call,point,enum,matrix,angles,rec,field)
    id=id or enum("app.GimmickDef.ID","GM019_001_00")
    if type(id)~="number" or id<0 then rec.status="no_id";return end
    rec.id=id
    local manager=sdk.get_managed_singleton("app.GimmickManager")
    if not manager then rec.status="no_manager";return end
    local list=call(manager,"findGimmick_ID(app.GimmickDef.ID)",id) or call(manager,"findGimmick_ID",id)
    if not list then rec.status="not_loaded";return end
    local count=call(list,"get_Count")
    if not count then
        local ok,v=pcall(function()return #list end)
        if ok then count=v end
    end
    if type(count)~="number" or count<0 or count>256 then rec.status="no_count";return end
    rec.count=count
    rec.status=count==0 and "not_loaded" or "no_match"
    for i=0,math.min(11,count-1) do
        local gm=call(list,"get_Item",i)
        if not gm then
            local ok,v=pcall(function()return list[i] end)
            if ok then gm=v end
        end
        local actual=call(gm,"get_ID")
        local object=call(gm,"get_GameObject")
        local pos=point(call(call(object,"get_Transform"),"get_Position"))
        if pos then rec.nearest=math.min(rec.nearest or 1e6,horizontal(pos,ceiling)) end
        if pos and actual==id and horizontal(pos,ceiling)<2 and math.abs(pos.y-ceiling.y)<4 then
            rec.uid,rec.pos,rec.status=call(gm,"get_UniqueIndex"),pos,"loaded"
            local ok,cls=pcall(function()return gm:get_type_definition():get_full_name()end)
            if ok then rec.class=cls end
            rec.break_component=not not (call(gm,"get__BreakMiniComponent")
                or field and field(gm,"_BreakMiniComponent"))
            rec.launched=call(gm,"get__AttackShell")~=nil or call(gm,"get__BlastShell")~=nil
            local access=call(gm,"get_Interact") or call(gm,"get__Interact") or field and field(gm,"_Interact")
            local interact=call(access,"get__InteractController") or field and field(access,"_InteractController")
            local info=call(interact,"get_SlingerTargetInfo") or call(interact,"get__SlingerTargetInfo")
            rec.has_access,rec.has_interact,rec.has_info=not not access,not not interact,not not info
            local enabled=call(interact,"getEnableSlingerTarget")
            local declared=call(info,"get_IsEnableSlingerTarget")
            if enabled==false or declared==false then rec.slinger=false
            elseif enabled==true or declared==true then rec.slinger=true end
            local gui=sdk.get_managed_singleton("app.GUIManager")
            local ui=call(gui,"get_AccessIconControl")
            local target=call(ui,"get_SlingerTarget")
            rec.targeted=target and target:get_address()==object:get_address() or false
            -- A missing component is common on the point proxy. Only
            -- a real matching reticle can supply the missing approval.
            if rec.slinger==nil and rec.targeted and o.slinger_aim_active then rec.slinger=true end
            local spot=point(call(info,"get_TargetPos"))
            if spot and horizontal(spot,pos)<4 and spot.y>ground.y+10 and spot.y<ceiling.y+2 then
                rec.aim,rec.source=spot,"live"
            else
                rec.aim,rec.source={x=pos.x-.5,y=pos.y-14,z=pos.z+.5},"icon"
            end
            rec.yaw,rec.pitch,rec.in_front=angles(matrix,rec.aim)
            return
        end
    end
end

function R.observe(o,now,call,point,enum,mat,angles,field)
    if not o.playing or not o.target_found or not ReyTarget.assigned(o) or o.target_id~=23
        or o.target_legendary~=2 or not o.player_position or not o.target_position
        or o.loading or not o.target_unique_index or not mat then return end
    local p,t=o.player_position,o.target_position
    local hunter,flat=horizontal(p,ground),horizontal(t,ground)
    if hunter>65 or flat>60 then return end
    if last~=o.target_unique_index then last,next_at=o.target_unique_index,0 end
    if now<next_at then return end
    next_at=now+((hunter<29 and flat<9) and .031 or .35)
    local rec={at=now,uid_target=o.target_unique_index,distance=hunter,gap=flat,above=t.y-ground.y}
    local ok,err=pcall(scan,o,now,call,point,enum,mat,angles,rec,field)
    if not ok then o.rock_read_error=tostring(err);next_at=now+6;return end
    o.rock_scan=rec
end
return R
