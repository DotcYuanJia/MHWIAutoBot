-- UpdateBehavior interval and script costs in three-second windows.
-- No per-frame files. These are update intervals, not GPU presentation times.
local P={}
local current
local function fresh(id,now)
    return {id=id,at=now,last=now,hist={},n=0,slow=0,high=0,
        ticks=0,cost=0,peak=0,files=0,io=0,peak_write=0,encoded=0,bytes=0,split=0,
        renders=0,render_peak=0,render_slow=0,render_span=0}
end
function P.render()
    local a=current
    if not a then return end
    local t=os.clock()
    if a.render_at and t>=a.render_at then
        local dt=(t-a.render_at)*1000
        a.renders,a.render_span=a.renders+1,a.render_span+dt
        if dt>a.render_peak then a.render_peak=dt end
        if dt>33.5 then a.render_slow=a.render_slow+1 end
    end
    a.render_at=t
end
function P.frame(id,now)
    if not id then current=nil;return end
    local a=current
    if not a or a.id~=id or now<a.last then current=fresh(id,now);return end
    local dt=(now-a.last)*1000
    a.n,a.last=a.n+1,now
    if dt>33.5 then a.slow=a.slow+1 end
    local k=math.min(200,math.floor(dt+.5))
    a.hist[k]=(a.hist[k] or 0)+1
    if dt>a.high then a.high=dt end
end
function P.tick(ms)
    local a=current
    if a then a.ticks,a.cost,a.peak=a.ticks+1,a.cost+ms,math.max(a.peak,ms) end
end
function P.write(ms,encoded,bytes)
    local a=current
    if not a then return end
    a.files,a.io=a.files+1,a.io+ms
    a.peak_write=math.max(a.peak_write,ms)
    if encoded then
        a.split,a.encoded,a.bytes=a.split+1,a.encoded+encoded,a.bytes+bytes
    end
end
-- Same regular JSON file as the native publisher. Encode first so the
-- file is open for only one write. Old builds without Lua file access
-- keep using their native publisher.
local fallback=false
local function publish(file,s)
    local f=io.open(file,"wb")
    if not f then return false end
    local ok,result=pcall(f.write,f,s)
    local closed=f:close()
    return ok and result and closed
end
function P.publish(file,status,lean)
    local start=os.clock()
    if lean and not fallback then
        local ok,s=pcall(json.dump_string,status,-1)
        if ok and type(s)=="string" and #s>1 then
            local encoded=os.clock()
            local sent,complete=pcall(publish,file,s)
            if sent and complete then
                P.write((os.clock()-start)*1000,(encoded-start)*1000,#s)
                return
            end
        end
        fallback=true
    end
    json.dump_file(file,status,-1)
    P.write((os.clock()-start)*1000)
end
local function percentile(a,ratio)
    local n=0
    for k=0,200 do
        n=n+(a.hist[k] or 0)
        if n>=a.n*ratio then return k end
    end
end
local function round(v)return math.floor(v*100+.5)*.01 end
function P.sample(now)
    local a=current
    if not a or now-a.at<3 or a.n==0 then return end
    current=fresh(a.id,now)
    current.render_at=a.render_at
    return {seconds=round(now-a.at),updates=a.n,slow=a.slow,p50=percentile(a,.5),
        p95=percentile(a,.95),high=round(a.high),ticks=a.ticks,files=a.files,
        avg_tick=round(a.cost/math.max(1,a.ticks)),peak_tick=round(a.peak),
        avg_write=round(a.io/math.max(1,a.files)),peak_write=round(a.peak_write),
        encode=a.files>0 and a.files==a.split and round(a.encoded/a.files) or nil,
        bytes=a.split>0 and math.floor(a.bytes/a.split) or nil,
        renders=a.renders,render_peak=round(a.render_peak),render_slow=a.render_slow,render_span=round(a.render_span)}
end
return P
