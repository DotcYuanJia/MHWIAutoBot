local M=require("orange.hit_motion")
local paths=require("orange.rey_body_paths")
local G=require("orange.hit_geometry")
local F=require("orange.hit_forecast")
local P=require("orange.hit_preview")
local function test(id,request,phase,scale)
    local model=paths[id*100+request]
    local path=model.path
    local f={at=14,shapes={},radius_scale=scale,origin={x=401,y=14,z=-670},forward={x=0,z=1},
        hunter={{401,15.5,-670,401,15,-670,.27},{401,14.25,-670,401,14.60,-670,.27}},hunter_source="live"}
    local function pose(frame)
        local idx=1+(frame-path.start)//path.step
        local p=path.frames[idx]
        local result={}
        for i=1,model.map and #model.map or (request==0 and 23 or #path.radii) do
            local slot=model.map and model.map[i] or i-1
            local s={}
            for k=1,4,3 do
                local x,y,z=table.unpack(p,6*slot+k,6*slot+k+2)
                s[k]=401-scale*z
                s[k+1]=14+scale*y
                s[k+2]=-670+scale*x*model.sign
            end
            s[7],s.kind,s.activation,s.request,s.index,s.key=path.radii[slot+1]*scale,3,7,request,i-1+model.offset,i
            result[i]=s
        end
        return result
    end
    phase=path.start+math.floor((phase-path.start)/path.step)*path.step
    f.shapes=pose(phase);f.active=#f.shapes
    local o={motion_id=id,action_frame=phase,motion_bank_id=2,target_profile="rey_dau",quest_id=450,
        target_legendary=2,target_found=true,target_unique_index=5,distance=10,player_position=f.origin,
        target_position={x=402,y=14,z=-660},motion_speed=1.1}
    if phase<0 then
        f.preview={from=id-1,id=id,set=request,start=14-phase/66}
        f.active=0
        o.motion_id,o.action_frame,o.action_name=id-1,phase+13,"app.Em0156_00Action.cBladeSwingFly"
    end
    F.track(f,nil)
    local m=assert(M.solve(f,o,14))
    assert(m.error<1e-5 and m.high<1e-5)
    local dt=path.step*3/66
    local expected=pose(phase+path.step*3)
    local projected=M.project(f,m,dt)
    assert(#projected==#expected)
    for i,s in ipairs(expected) do
        for k=1,6 do assert(math.abs(projected[i][k]-s[k])<.0001) end
    end
    local pieces=M.segments(f,m,0,dt)
    assert(#pieces>=#expected)
    for i=1,#pieces-#expected do
        local a,b=pieces[i],pieces[i+#expected]
        assert(a.b==b.a and a.original.index==b.original.index)
        for k=1,6 do assert(math.abs(a[k]+a.v[k]*a.b-b[k]-b.v[k]*b.a)<1e-6) end
    end
    local q=F.predict(f,o,14,P.hint(o,14))
    assert(q and q.motion and q.motion.id==id and q.motion.error<1e-5)
    o.target_legendary=1
    assert(not M.solve(f,o,14))
    o.target_legendary=2
    f.shapes[1].activation=4
    assert(not M.solve(f,o,14))
end
for _,case in ipairs({{26,0,8},{27,7,12},{86,2,78},{87,2,83},{225,6,16},{226,6,21},
    {128,12,18},{129,12,7},{96,5,-7},{99,5,-8},{107,3,31},{188,15,200},{301,9,6},{302,9,6}}) do
    test(case[1],case[2],case[3],1.15)
end
local count=0
for key,b in pairs(paths) do
    count=count+1
    for _,p in ipairs(b.path.frames)do assert(#p==#b.path.radii*6)end
end
assert(count==28)
print("Native 3D motion: 14 poses, mirrored extra slot, 28 tracks, seam, clock and activation isolation passed")
