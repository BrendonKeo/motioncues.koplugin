-- Deterministic desktop workload. Reports requested pixels (sum of rectangle
-- areas), requests, task wakeups, margin probes and sensor reads, not power.
-- Set MOTIONCUES_PLUGIN_DIR to an extracted older plugin to compare it.
local dir=os.getenv("MOTIONCUES_PLUGIN_DIR") or "motioncues.koplugin"
local pattern=os.getenv("MOTIONCUES_PATTERN") or "dynamic"
local keep_margins=os.getenv("MOTIONCUES_KEEP_IN_MARGINS")~="off"
assert(pattern=="simple" or pattern=="dynamic","MOTIONCUES_PATTERN must be simple or dynamic")
package.path=dir.."/?.lua;"..package.path
local clock=0
local reader={}
local task,due
local stats={}
local function reset()
    stats={reads=0,ticks=0,layouts=0,requests=0,pixels=0,frames=0}
end
reset()
local manager={}
function manager:getElapsedTimeSinceBoot() return clock end
function manager:getTopmostVisibleWidget() return reader end
function manager:isWidgetShown(w) return w==reader end
function manager:scheduleIn(delay,fn) task,due=fn,clock+delay end
function manager:unschedule(fn) if task==fn then task,due=nil,nil end end
function manager:preventStandby() end
function manager:allowStandby() end
function manager:show() end
function manager:close() end
function manager:setDirty(w,mode,r)
    stats.requests=stats.requests+1
    stats.pixels=stats.pixels+r.w*r.h
end
local screen={getWidth=function()return 1264 end,getHeight=function()return 1680 end,getRotationMode=function()return 0 end}
local function module(name,value) package.preload[name]=function() return value end end
module("device",{model="Kobo_monza",screen=screen})
module("ui/uimanager",manager)
module("ui/geometry",{new=function(_,r)return r end})
module("ffi/blitbuffer",{COLOR_BLACK=0})
module("ui/time",{to_number=function(t)return t end})
module("logger",{warn=function(...)error(table.concat({...}," ")) end})
module("gettext",function(s)return s end)
module("ui/widget/notification",{new=function(_,d)return d end})
module("ui/widget/container/widgetcontainer",{extend=function(_,class)
    class.__index=class
    function class:new(o) setmetatable(o,class);o:init();return o end
    return class
end})
reader.dialog=reader
reader.rolling={}
reader.document={getPageMargins=function()
    stats.layouts=stats.layouts+1
    return {left=45,right=45}
end}
reader.view={registerViewModule=function()end}
reader.menu={registerToMainMenu=function()end}
local S=require("motioncues_sources")
S.findLocal=function()return "/mock" end
local movement=false
S.readLocal=function()
    stats.reads=stats.reads+1
    if movement then
        return 10+120*math.sin(clock*2.1),30+85*math.sin(clock*1.3),1024+55*math.cos(clock*.9)
    end
    return 10,30,1024
end
local Plugin=dofile(dir.."/main.lua")
local function advance(seconds,p)
    local finish=clock+seconds
    while task and due<=finish+1e-8 do
        clock=due
        local fn=task
        task,due=nil,nil
        stats.ticks=stats.ticks+1
        local old=p.points
        fn()
        if old~=p.points then stats.frames=stats.frames+1 end
    end
    clock=finish
end
print("rate,trace,seconds,sensor_reads,task_wakes,margin_reads,changed_frames,region_requests,requested_pixels")
for _,fps in ipairs({4,10,20}) do
    G_reader_settings={
        readSetting=function() return {enabled=true,source="local",fps=fps,size=5,gain=1,count=4,pattern=pattern,keep_in_margins=keep_margins} end,
        saveSetting=function()end,
    }
    local p=Plugin:new{ui=reader}
    clock=0;movement=false
    p:onReaderReady()
    advance(8,p) -- warm up calibration and quiet policy
    for _,trace in ipairs({"quiet","moving"}) do
        movement=trace=="moving"
        reset()
        advance(10,p)
        print(table.concat({fps,trace,10,stats.reads,stats.ticks,stats.layouts,stats.frames,stats.requests,stats.pixels},","))
    end
    p:onCloseDocument()
end
