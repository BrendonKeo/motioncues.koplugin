package.path = "motioncues.koplugin/?.lua;"..package.path
local F=require("motioncues_filter")
local S=require("motioncues_sources")
local O=require("motioncues_overlay")
local checks=0
local function check(condition, message)
    checks=checks+1
    assert(condition,message)
end
local function eq(a,b,message) check(a==b,(message or "values differ")..": "..tostring(a).." ~= "..tostring(b)) end
local function near(a,b,eps) check(math.abs(a-b)<eps,"unexpected numeric value: "..a.." vs "..b) end
-- Driver format, malformed input, and networking scope.
local x,y,z=S.parseXYZ("x: -215, y: +4, z: 1040\n")
eq(x,-215); eq(y,4); eq(z,1040)
eq(S.parseXYZ("garbage"),nil); eq(S.parseXYZ(nil),nil)
local ip,port=S.address(" http://172.20.10.1/ ")
eq(ip,"172.20.10.1");eq(port,80)
ip,port=S.address("192.168.0.32:8080");eq(ip,"192.168.0.32");eq(port,8080)
for _,bad in ipairs({"https://192.168.0.1","example.com","8.8.8.8","192.168.999.1","10.1.2.3:0","10.1.2.3:65536","10.1.2.3/get","10.1.2.3\r\nGET"}) do eq(S.address(bad),nil,bad) end
-- HTTP response boundaries and invalid HTTP.
local body='{"buffer":{}}'
local h="HTTP/1.1 200 OK\r\nContent-Length: "..#body.."\r\n\r\n"
eq(S.httpBody(h..body:sub(1,5),false),nil)
eq(S.httpBody(h..body,false),body)
eq(S.httpBody(h..body:sub(1,5),true),false)
eq(S.httpBody("HTTP/1.0 404 Not Found\r\n\r\n",true),false)
eq(S.httpBody("HTTP/1.0 200 OK\r\n\r\n"..body,true),body)
local chunk="HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n"
eq(S.httpBody(chunk.."3\r\nabc\r\n2\r\nde\r\n0\r\n\r\n",false),"abcde")
eq(S.httpBody(chunk.."garbage\r\n",true),false)
eq(S.httpBody(chunk.."3\r\na",false),nil)
-- Snapshot format from the documented phyphox API.
local function snapshot(t,measuring)
    return {status={measuring=measuring,session="trip"},buffer={
        accX={buffer={1.2}},accY={buffer={-0.3}},accZ={buffer={9.8}},acc_time={buffer={t}},
    }}
end
local sm=S.parseSample(snapshot(4.2,true))
near(sm.x,1.2,.001);near(sm.t,4.2,.001)
eq(S.parseSample(snapshot(4.2,false)),nil);eq(S.parseSample({}),nil)
local d=snapshot(4,true);d.buffer.accY.buffer={};eq(S.parseSample(d),nil)
-- Gravity normalization, quiet calibration, sustained acceleration, eventual rest.
local f=F.new()
for i=0,24 do eq(f:sample(0,0,1024,i*.05),nil) end
local v=f:sample(0,0,1024,1.25);check(v~=nil,"calibration completes");near(v[1],0,.001)
for i=26,40 do v=f:sample(200,0,1024,i*.05) end
check(v[1]>.10 and v[1]<.22,"respond to x acceleration");near(v[2],0,.001)
for i=41,300 do v=f:sample(0,0,1024,i*.05) end
near(v[1],0,.04)
eq(f:sample(0,0,1024,20),nil,"gap recalibrates")
eq(f:sample(0/0,1,2,20.1),nil)
x,y,z=F.rotate(2,3,4,1);eq(x,3);eq(y,-2);eq(z,4)
x,y,z=F.rotate(2,3,4,3);eq(x,-3);eq(y,2)
-- Layout safe at resolution of both devices, including narrow margins.
for _,dim in ipairs({{1264,1680},{1072,1448},{1448,1072}}) do
    local w,h=dim[1],dim[2]
    for _,margin in ipairs({12,30,80}) do
        local l=O.layout(w,h,margin,margin,7,4)
        for _,a in ipairs({-3,0,3}) do
            local p=O.points(l,a,a,a,1.6)
            eq(#p,8)
            for i,dot in ipairs(p) do
                check(dot.y-dot.r>=0 and dot.y+dot.r<h,"y bounds")
                if i<=4 then check(dot.x-dot.r>=0 and dot.x+dot.r<margin,"left margin")
                else check(dot.x-dot.r>=w-margin and dot.x+dot.r<w,"right margin") end
            end
        end
    end
end
eq(O.layout(1072,1448,5,30,5,4),nil)
local extra=O.layout(1072,1448,30,30,12,4)
eq(extra.r,12,"extra large fits 30px margins")
eq(O.layout(1072,1448,45,45,7,4).r,7)
check(O.layout(1072,1448,12,12,12,4).r<12,"xl shrinks safely in tight margins")
for _,m in ipairs({12,13,20,24,30,31,45,80}) do
    for _,a in ipairs({-4,0,4}) do
        local pts=O.points(O.layout(1072,1448,m,m,12,4),a,a,a,1.6)
        for i,p in ipairs(pts) do
            if i<=4 then check(p.x-p.r>=0 and p.x+p.r<m,"XL left bound")
            else check(p.x-p.r>=1072-m and p.x+p.r<1072,"XL right bound") end
        end
    end
end
local l=O.layout(1072,1448,30,30,5,4)
local p,q=O.points(l,0,0,0,1),O.points(l,.15,.1,-.1,1)
check(O.same(p,O.points(l,0,0,0,1)));check(not O.same(p,q))
local regions=O.regions(p,q,1072,1448);eq(#regions,2)
for _,r in ipairs(regions) do check(r.w<40 and r.h<1448 and r.x+r.w<=1072,"dirty strips") end

-- Nonblocking phone client simulation, including partial receive, fresh sample,
-- frozen timestamp, timeouts and a disconnect.
local tcp_open,close_count=0,0
local response_doc=snapshot(1,true)
local response_json="{}"
local raw="HTTP/1.0 200 OK\r\nContent-Length: "..#response_json.."\r\n\r\n"..response_json
local mode="normal"
package.preload["rapidjson"]=function() return {decode=function()return response_doc end} end
package.preload["socket"]=function()
    return {
        tcp=function()
            tcp_open=tcp_open+1
            local con={reads=0}
            function con:settimeout(t) eq(t,0) end
            function con:connect(ip,port) eq(ip,"172.20.10.1");eq(port,80); return nil,"timeout" end
            function con:send(request,start)
                check(request:find("GET /get?accX&accY&accZ&acc_time",1,true)~=nil)
                return #request
            end
            function con:receive()
                self.reads=self.reads+1
                if mode=="stall" then return nil,"timeout","" end
                if self.reads==1 then return nil,"timeout",raw:sub(1,10) end
                return nil,"closed",raw:sub(11)
            end
            function con:close() close_count=close_count+1 end
            return con
        end,
        select=function(_,w,timeout) eq(timeout,0);return {},w end
    }
end
local phone=assert(S.phone("172.20.10.1"))
eq(phone:tick(0),nil)
local sample=phone:tick(.05);check(sample and sample.t==1,"phone sample received")
eq(phone:tick(.20),nil)
local sample2,why=phone:tick(.25);eq(sample2,nil);eq(why,"Waiting for fresh phone data")
response_doc=snapshot(2,true)
eq(phone:tick(.40),nil);sample=phone:tick(.45);eq(sample.t,2)
mode="stall"
eq(phone:tick(.60),nil);local missed,error=phone:tick(2.20);eq(missed,nil);eq(error,"Phone connection timed out")
eq(phone.conn,nil);eq(tcp_open,close_count)
mode="normal"

-- Exercise plugin lifecycle with mocked KOReader modules. Real framebuffer and
-- device APIs still require physical hardware validation.
local clock=0
local reader={}
local visible=reader
local standby,dirty,scheduled,scheduled_due=0,{},nil,nil
local toast,toast_until,completion_count=nil,nil,0
local manager={}
function manager:getElapsedTimeSinceBoot() return clock end
function manager:getTopmostVisibleWidget()
    if toast and clock>=toast_until then toast=nil end
    return visible==reader and toast or visible
end
function manager:isWidgetShown(w)
    if toast and clock>=toast_until then toast=nil end
    return w==reader or (toast~=nil and w==toast)
end
function manager:scheduleIn(delay,task) scheduled,scheduled_due=task,clock+delay;check(delay>0) end
function manager:unschedule(task) if scheduled==task then scheduled,scheduled_due=nil,nil end end
function manager:preventStandby() standby=standby+1 end
function manager:allowStandby() standby=standby-1;check(standby>=0,"standby mismatch") end
function manager:setDirty(widget,mode,geom) eq(widget,reader);check(geom.w>0);dirty[#dirty+1]=geom end
function manager:show(widget)
    self.shown_widget=widget
    self.message=widget.text
    if widget.toast then
        toast=widget
        toast_until=clock+widget.timeout
        completion_count=completion_count+1
    end
end
function manager:close(widget) if widget==toast then toast=nil end end
local screen={rotation=0}
function screen:getWidth() return 1264 end
function screen:getHeight() return 1680 end
function screen:getRotationMode() return self.rotation end
local device={model="Kobo_monza",screen=screen}
package.preload["device"]=function() return device end
package.preload["ui/uimanager"]=function() return manager end
package.preload["ui/geometry"]=function() return {new=function(_,r)return r end} end
package.preload["ffi/blitbuffer"]=function() return {COLOR_BLACK=0} end
package.preload["ui/time"]=function() return {to_number=function(n)return n end} end
package.preload["logger"]=function() return {warn=function(...) error(table.concat({...}," ")) end} end
package.preload["gettext"]=function() return function(s)return s end end
package.preload["ui/widget/infomessage"]=function() return {new=function(_,data)return data end} end
package.preload["ui/widget/notification"]=function() return {new=function(_,data)return data end} end
package.preload["ui/widget/textviewer"]=function() return {new=function(_,data)data.kind="guide";return data end} end
package.preload["ui/widget/imageviewer"]=function() return {new=function(_,data)data.kind="qr-image";return data end} end
package.preload["ui/widget/qrmessage"]=function() return {new=function(_,data)data.kind="native-qr";return data end} end
package.preload["ui/widget/container/widgetcontainer"]=function()
    return {extend=function(_,class)
        class.__index=class
        function class:new(o) setmetatable(o,class);o:init();return o end
        return class
    end}
end
local saved={}
local function copy(t)
    local out={}
    for k,v in pairs(t) do out[k]=v end
    return out
end
G_reader_settings={
    readSetting=function(_,k,d) return saved[k] and copy(saved[k]) or d end,
    saveSetting=function(_,k,v) saved[k]=copy(v) end,
    flush=function() end,
}
reader.dialog=reader
reader.rolling={}
reader.document={getPageMargins=function()return {left=45,right=45} end}
reader.view={view_modules={},registerViewModule=function(self,n,v)self.view_modules[n]=v end}
reader.menu={registerToMainMenu=function()end}
local old_find,old_read=S.findLocal,S.readLocal
S.findLocal=function()return "/mock" end
local native_reads=0
S.readLocal=function()native_reads=native_reads+1;return 10,30,1024 end
local Plugin=dofile("motioncues.koplugin/main.lua")
Plugin.path="motioncues.koplugin" -- matches the class path supplied by PluginLoader
local plugin=Plugin:new{ui=reader}
eq(plugin.config.source,"local")
local items={};plugin:addToMainMenu(items);check(items.motioncues~=nil)
eq(items.motioncues.sorting_hint,"tools","wrench menu")
local function find_item(list,text)
    for _,it in ipairs(list) do
        if it.text==text then return it end
        if it.sub_item_table then local found=find_item(it.sub_item_table,text); if found then return found end end
    end
end
local function item(text)
    return assert(find_item(items.motioncues.sub_item_table,text),"Missing menu item "..text)
end
local enable=item("Enable motion cues")
local simulation=item("Simulated movement (test mode)")
local advanced=item("Advanced options")
check(find_item(advanced.sub_item_table,"Simulated movement (test mode)")==simulation)
check(find_item(advanced.sub_item_table,"Direction / phone mounting")~=nil)
local warning=item("High rates drain more battery")
eq(#item("Refresh limit").sub_item_table,9,"one warning plus eight refresh limits")
check(find_item(item("Refresh limit").sub_item_table,"Plug in for longer sessions")==nil,"no duplicate warning")
warning.callback()
check(manager.message:find("power source",1,true)~=nil,"charging recommendation")
local phone_setup=item("Phone setup / download")
check(find_item(advanced.sub_item_table,"Phone setup / download")==phone_setup)
phone_setup.callback()
local guide=manager.shown_widget
eq(guide.kind,"guide")
for _,phrase in ipairs({"Acceleration with g","Remote Access","Phone address","calibration-complete","personal hotspot","trusted network","foreground"}) do
    check(guide.text:find(phrase,1,true)~=nil,"phone guide missing "..phrase)
end
eq(guide.buttons_table[1][1].text,"Download phyphox (QR code)")
guide.buttons_table[1][1].callback()
local qrviewer=manager.shown_widget
eq(qrviewer.kind,"qr-image")
eq(qrviewer.file,"motioncues.koplugin/phyphox-download.png")
eq(qrviewer.caption,"https://phyphox.org/download/")
local qrfile=assert(io.open(qrviewer.file,"rb"))
eq(qrfile:read(8),"\137PNG\r\n\26\n")
qrfile:close()
-- Legacy fallback generates an equivalent QR from the same official URL.
plugin.path="missing-dir"
guide.buttons_table[1][1].callback()
eq(manager.shown_widget.kind,"native-qr")
eq(manager.shown_widget.text,"https://phyphox.org/download/")
plugin.path=Plugin.path
guide.buttons_table[2][1].callback()
eq(plugin.enabled,false,"opening help must not change enabling")
local function advance(seconds)
    local finish=clock+seconds
    while scheduled and scheduled_due<=finish+0.0000001 do
        clock=scheduled_due
        local task=scheduled
        scheduled,scheduled_due=nil,nil
        task()
    end
    clock=finish
end
local function step(n) advance(n*.05) end
plugin:onReaderReady()
eq(plugin.running,false)
enable.callback();check(plugin.enabled and plugin.running);eq(standby,1)
eq(saved.motioncues_v1.enabled,true)
step(40);check(plugin.points~=nil,"native simulation draws")
eq(completion_count,1,"one initial calibration toast")
eq(manager.message,"Motion Cues: calibration complete")
advance(4);eq(completion_count,1,"dismissal must not trigger toast loop")
local drawer={count=0,paintCircle=function(self,...)self.count=self.count+1 end}
reader.view.view_modules.motioncues:paintTo(drawer,0,0);eq(drawer.count,8)
visible={};advance(.25);eq(plugin.points,nil);eq(standby,0)
local count=#dirty;local reads=native_reads
advance(1.25);eq(#dirty,count,"no animation refresh with menu open");eq(native_reads,reads,"no sensor reads in menu")
visible=reader;advance(2);check(plugin.points~=nil,"returns to reader")
eq(completion_count,2,"long menu pause causes one new calibration")
advance(3);eq(completion_count,2,"no notification loop")
local before_manual=completion_count
plugin:_calibrate();advance(2);eq(completion_count,before_manual+1,"manual calibration completion")
plugin:onSuspend();eq(standby,0);eq(scheduled,nil);eq(plugin.points,nil)
plugin:onResume();eq(standby,1);step(40);check(plugin.points~=nil)

-- Regression: activating simulation with real cues enabled must leave master
-- enabled and must not turn itself off after the old 12-second timeout.
local before_simulation=completion_count
simulation.callback()
check(enable.checked_func() and simulation.checked_func(),"simulation leaves master enabled")
eq(standby,1);advance(15);check(plugin.points~=nil)
check(plugin.enabled and plugin.preview and plugin.running,"simulation remains enabled")
eq(completion_count,before_simulation,"simulation never claims calibration completed")
-- Higher refresh choices must be accepted and the scheduler must honor
-- their deadline, not quantize every choice to 50ms.
local refresh=item("Refresh limit").sub_item_table
local draws=0
local orig_tick=plugin._tick
plugin._tick=function(self)
    local old=self.last_draw
    orig_tick(self)
    if self.last_draw and self.last_draw~=old then draws=draws+1 end
end
for _,fps in ipairs({2,4,6,8,10,12,15,20}) do
    local selected
    for _,it in ipairs(refresh) do if it.text:match("^"..fps.." Hz") then selected=it end end
    check(selected~=nil,"refresh choice "..fps)
    selected.callback();eq(plugin.config.fps,fps);check(selected.checked_func())
    plugin.last_draw=nil;draws=0
    advance(2)
    check(draws>=fps*2-2 and draws<=fps*2+1,"unexpected scheduling at "..fps.." Hz: "..draws)
end
local sizes=item("Dot size").sub_item_table
sizes[4].callback();eq(plugin.config.size,12)
advance(.5);eq(plugin.points[1].r,12)
plugin:onSuspend();eq(standby,0);check(plugin.enabled and plugin.preview)
plugin:onResume();eq(standby,1);advance(.5);check(plugin.points~=nil and simulation.checked_func())
simulation.callback()
check(enable.checked_func() and not simulation.checked_func(),"stop simulation returns to real source")
eq(standby,1)
local native_before=native_reads
advance(2);check(plugin.points~=nil);check(native_reads-native_before<=41,"native sampling stays near 20 Hz")
enable.callback();eq(standby,0);eq(plugin.points,nil);eq(scheduled,nil)
-- Starting test mode from entirely off must switch master on too.
simulation.callback();check(enable.checked_func() and simulation.checked_func())
advance(1);check(plugin.points~=nil);enable.callback()
eq(standby,0);eq(plugin.points,nil);eq(scheduled,nil)
plugin:onCloseDocument();plugin:onCloseWidget();eq(standby,0);eq(reader.view.view_modules.motioncues,nil)
-- Clara chooses phone mode, network session starts without native sensor.
device.model="Kobo_spaColour"
local clara=Plugin:new{ui=reader}
eq(clara.config.source,"phone")
clara:_preview();advance(1);check(clara.enabled and clara.preview and clara.points~=nil,"Clara simulation requires no phone");clara:_toggle();eq(standby,0)
clara:_toggle();eq(clara.enabled,true);eq(clara.running,false);eq(standby,0)
clara.config.address="http://172.20.10.1"
clara:save();clara:_restart();eq(standby,1);check(clara.phone~=nil)
for i=1,55 do response_doc=snapshot(i*.05,true);step(1) end
check(clara.points~=nil,"phone mock produces cues")
clara:onCloseDocument();eq(standby,0);eq(scheduled,nil)
S.findLocal,S.readLocal=old_find,old_read
print("PASS: "..checks.." assertions across filter, sensor parsing, HTTP, geometry, phone transport, calibration toast, menu pause, and persistent lifecycle.")
