local Perf=require("orange.perf")
Perf.frame("a",0)
local clock=os.clock
local frame_time=0
os.clock=function() return frame_time end
Perf.render()
frame_time=.018
Perf.render()
frame_time=.069
Perf.render()
os.clock=clock
for i=1,200 do
    Perf.frame("a",.016*i)
    if i%2==0 then Perf.tick(2);Perf.write(1) end
end
local p=Perf.sample(3.20)
assert(p.updates==200 and p.ticks==100 and p.p95==16 and p.slow==0)
assert(p.avg_tick==2 and p.avg_write==1 and p.high==16)
assert(p.renders==2 and p.render_peak==51 and p.render_slow==1 and p.render_span==69)
assert(not Perf.sample(3.3))
Perf.frame("a",3.4);Perf.frame(nil,3.5)
Perf.frame("a",6.6)
assert(not Perf.sample(6.7),"do not include a disabled period")
Perf.frame("b",7)
for i=1,60 do Perf.frame("b",7+.05*i) end
assert(Perf.sample(10).slow==60)
local native,encoded,closed=0,0,0
json={dump_file=function(file,data,align)
    assert(file=="status" and data.sequence==42 and align==-1)
    native=native+1
end,dump_string=function(data,align)
    assert(data.sequence==42 and align==-1)
    encoded=encoded+1
    return '{"sequence":42}'
end}
local open=io.open
io.open=function(file,mode)
    assert(file=="status" and mode=="wb")
    return {write=function(f,data)assert(data=='{"sequence":42}');return f end,
        close=function()closed=closed+1;return true end}
end
local s={sequence=42}
Perf.frame("test",0)
Perf.publish("status",s,true)
Perf.frame("test",3.1)
assert(native==0 and encoded==1 and closed==1 and Perf.sample(3.1).bytes==15)
Perf.publish("status",s,false)
assert(native==1 and encoded==1)
io.open=function()return nil,"busy" end
Perf.publish("status",s,true)
Perf.publish("status",s,true)
assert(native==3 and encoded==2,"switch back if streaming IO is unavailable")
io.open=open
print("UpdateBehavior window: sessions, pauses, ticks and exports passed")
