package.path = "motioncues.koplugin/?.lua;"..package.path
local F=require("motioncues_filter")
local S=require("motioncues_sources")
local O=require("motioncues_overlay")
local checks=0
local function check(condition, message)
    checks=checks+1
    assert(condition,message)
end
local function eq(a,b,message) check(a==b,(message or ("values differ at "..debug.getinfo(2,"l").currentline))..": "..tostring(a).." ~= "..tostring(b)) end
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
local modal_stack={}
local actions={}
local manager={}
function manager:getElapsedTimeSinceBoot() return clock end
function manager:getTopmostVisibleWidget()
    if toast and clock>=toast_until then toast=nil end
    return visible==reader and toast or visible
end
function manager:isWidgetShown(w)
    if toast and clock>=toast_until then toast=nil end
    if w==reader or (toast~=nil and w==toast) then return true end
    for _,v in ipairs(modal_stack) do if v==w then return true end end
    return false
end
function manager:scheduleIn(delay,task) scheduled,scheduled_due=task,clock+delay;check(delay>0) end
function manager:unschedule(task) if scheduled==task then scheduled,scheduled_due=nil,nil end end
function manager:preventStandby() standby=standby+1 end
function manager:allowStandby() standby=standby-1;check(standby>=0,"standby mismatch") end
function manager:setDirty(widget,mode,geom)
    check(geom.w>0)
    if widget==reader then dirty[#dirty+1]=geom end
end
function manager:show(widget)
    self.shown_widget=widget
    self.message=widget.text
    if widget.toast then
        toast=widget
        toast_until=clock+widget.timeout
        if widget.text=="Motion Cues: calibration complete" then completion_count=completion_count+1 end
    elseif widget.modal then
        modal_stack[#modal_stack+1]=widget
        visible=widget
        if widget.onShow then widget:onShow() end
    end
end
function manager:close(widget)
    if widget==toast then toast=nil end
    for i,v in ipairs(modal_stack) do
        if v==widget then
            table.remove(modal_stack,i)
            visible=modal_stack[#modal_stack] or reader
            if widget.onCloseWidget then widget:onCloseWidget() end
            break
        end
    end
end
function manager:nextTick(fn) fn() end
local screen={rotation=0,w=1264,h=1680}
function screen:getWidth() return self.w end
function screen:getHeight() return self.h end
function screen:getRotationMode() return self.rotation end
function screen:scaleBySize(n) return n*2 end
local device={model="Kobo_monza",screen=screen}
package.preload["device"]=function() return device end
package.preload["ui/uimanager"]=function() return manager end
package.preload["ui/geometry"]=function() return {new=function(_,r)return r end} end
package.preload["ffi/blitbuffer"]=function() return {COLOR_BLACK=0,COLOR_WHITE=255,COLOR_LIGHT_GRAY=180} end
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
package.preload["ui/widget/container/inputcontainer"]=function()
    return require("ui/widget/container/widgetcontainer")
end
package.preload["ui/gesturerange"]=function() return {new=function(_,d)return d end} end
package.preload["ui/font"]=function() return {getFace=function(_,_,n)return {size=n*2} end} end
package.preload["ui/widget/textwidget"]=function()
    return {new=function(_,w)
        function w:getSize() return {w=math.min(self.max_width or 10000,math.floor(#self.text*self.face.size*0.48)),h=self.face.size+3} end
        function w:paintTo(bb,x,y)
            local d=self:getSize()
            check(x>=0 and y>=0 and x+d.w<=screen:getWidth() and y+d.h<=screen:getHeight(),"text within screen")
        end
        function w:free() end
        return w
    end}
end
package.preload["dispatcher"]=function() return {registerAction=function(_,name,a) actions[name]=a end} end
package.preload["ui/widget/buttondialog"]=function() return {new=function(_,d)d.kind="buttons";return d end} end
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
eq(items.motioncues.text,"Motion Cues")
eq(items.motioncues.sub_item_table,nil,"wrench opens direct popup")
eq(plugin.config.fps,4,"default refresh")
eq(actions.motioncues_toggle.event,"ToggleMotionKues")
eq(actions.motioncues_menu.event,"ShowMotionKues")
check(actions.motioncues_toggle.reader and actions.motioncues_menu.reader,"reader gesture actions")
items.motioncues.callback()
local popup=assert(plugin.popup)
eq(visible,popup)
local function tap(rect,x)
    popup:onKuesTap(nil,{pos={x=x or rect.x+math.floor(rect.w/2),y=rect.y+math.floor(rect.h/2)}})
end
local canvas={paintRect=function(_,x,y,w,h)
    check(x>=0 and y>=0 and x+w<=screen:getWidth() and y+h<=screen:getHeight(),"popup rect within screen")
end,paintCircle=function(_,x,y,r)
    check(x-r>=0 and y-r>=0 and x+r<screen:getWidth() and y+r<screen:getHeight(),"popup circle within screen")
end}
popup:paintTo(canvas,0,0)
local controls=require("motioncues_controls")
local l=popup.layout_data
for _,row in ipairs(l.sliders) do
    for i,v in ipairs(row.spec.values) do
        tap(row.hit,controls.tick(row.spec,i,row.left,row.right))
        eq(plugin.config[row.spec.key],v,"slider snaps to preset")
    end
    eq(controls.snap(row.spec,row.left-100,row.left,row.right),row.spec.values[1])
    eq(controls.snap(row.spec,row.right+100,row.left,row.right),row.spec.values[#row.spec.values])
end
local fps=l.sliders[1]
popup:onKuesTouch(nil,{pos={x=fps.left,y=fps.track_y}})
popup:onKuesPan(nil,{pos={x=fps.right,y=fps.track_y}})
popup:onKuesPanRelease(nil,{pos={x=fps.right,y=fps.track_y}})
eq(plugin.config.fps,20,"drag to rightmost stop")
popup:onKuesTouch(nil,{pos={x=fps.right,y=fps.track_y}})
popup:onKuesSwipe(nil,{pos={x=fps.right,y=fps.track_y},direction="west",distance=fps.right-fps.left})
eq(plugin.config.fps,2,"quick swipe left")
tap(fps.hit,controls.tick(fps.spec,2,fps.left,fps.right))
eq(plugin.config.fps,4)
local sizes=l.sliders[2]
tap(sizes.hit,controls.tick(sizes.spec,2,sizes.left,sizes.right))
local gains=l.sliders[3]
tap(gains.hit,controls.tick(gains.spec,2,gains.left,gains.right))
eq(plugin:_setQuickValue("fps",7),false,"reject invented rate")
eq(plugin:_setQuickValue("size",6),false,"reject invented size")
eq(plugin:_setQuickValue("gain",0.9),false,"reject invented sensitivity")
tap(l.warning)
check(manager.message:find("power source",1,true)~=nil,"charging recommendation")
tap(l.advanced)
local advanced=assert(plugin.advanced_dialog)
eq(popup.page,advanced)
eq(visible,popup,"advanced stays in original popup")
popup:paintTo(canvas,0,0)
check(l.warning.y>=l.sliders[1].region.y+l.sliders[1].region.h-1)
check(l.warning.y+l.warning.h<=l.sliders[2].region.y+1)
local function button(dialog,phrase)
    for _,row in ipairs(dialog.buttons) do for _,v in ipairs(row) do
        if v.text:find(phrase,1,true) then return v end
    end end
    error("missing button "..phrase)
end
button(advanced,"Direction / phone mounting").callback()
button(plugin.advanced_dialog,"Invert horizontal").callback()
eq(plugin.config.invert_x,true)
button(plugin.advanced_dialog,"Invert horizontal").callback()
eq(plugin.config.invert_x,false)
button(plugin.advanced_dialog,"Back").callback()
button(plugin.advanced_dialog,"Phone setup / download").callback()
eq(visible,popup)
local all={}
while true do
    local guide=popup.page
    for _,line in ipairs(guide.lines) do all[#all+1]=line end
    popup:paintTo(canvas,0,0)
    local ok,nextbutton=pcall(button,guide,"Next →")
    if not ok then break end
    nextbutton.callback()
end
local guide_text=table.concat(all," ")
for _,phrase in ipairs({"Acceleration with g","Remote Access","Phone address","calibration-complete","personal hotspot","trusted network","foreground"}) do
    check(guide_text:find(phrase,1,true)~=nil,"phone guide missing "..phrase)
end
button(popup.page,"Download phyphox (QR code)").callback()
eq(popup.page.qr,true);eq(visible,popup)
popup:paintTo(canvas,0,0)
button(popup.page,"Back to phone setup").callback()
button(popup.page,"Back").callback()
local original_address=plugin.config.address
button(popup.page,"Phone address").callback()
button(popup.page,"Clear").callback()
button(popup.page,"Save").callback()
check(popup.page.lines[2]:find("Invalid",1,true)~=nil)
for digit in ("192.168.1.20:8080"):gmatch(".") do
    for _,row in ipairs(popup.page.buttons) do
        local found=false
        for _,v in ipairs(row) do if v.text==digit then v.callback();found=true;break end end
        if found then break end
    end
end
popup:paintTo(canvas,0,0)
button(popup.page,"Save").callback()
eq(plugin.config.address,"http://192.168.1.20:8080")
plugin:_setAdvanced("address",original_address,false)
button(popup.page,"About / setup").callback()
eq(visible,popup);popup:paintTo(canvas,0,0)
button(popup.page,"Back").callback()
eq(plugin.enabled,false,"opening help must not change enabling")
button(plugin.advanced_dialog,"Back to quick settings").callback()
eq(visible,popup)
eq(popup.page,nil)
tap(l.close);eq(plugin.popup,nil);eq(visible,reader)
-- Test direct gesture popup does not duplicate, and outside tap dismisses.
plugin:onShowMotionKues();local opened=plugin.popup
plugin:onShowMotionKues();eq(plugin.popup,opened)
opened:onKuesTap(nil,{pos={x=0,y=0}});eq(plugin.popup,nil)
-- Keep regression tests using the same production control methods.
local enable={callback=function() plugin:_toggle() end,checked_func=function() return plugin.enabled end}
local simulation={callback=function() plugin:_preview() end,checked_func=function() return plugin.enabled and plugin.preview end}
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
local draws=0
local orig_tick=plugin._tick
plugin._tick=function(self)
    local old=self.last_draw
    orig_tick(self)
    if self.last_draw and self.last_draw~=old then draws=draws+1 end
end
for _,fps in ipairs({2,4,6,8,10,12,15,20}) do
    plugin:_setQuickValue("fps",fps)
    eq(plugin.config.fps,fps)
    plugin.last_draw=nil;draws=0
    advance(2)
    check(draws>=fps*2-2 and draws<=fps*2+1,"unexpected scheduling at "..fps.." Hz: "..draws)
end
plugin:_setQuickValue("size",12);eq(plugin.config.size,12)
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
-- Explicit gesture toggle and popup while reading, with persistence.
device.model="Kobo_monza"
saved.motioncues_v1={enabled=false,source="local",fps=12,size=7,gain=1.6}
local gest=Plugin:new{ui=reader}
eq(gest.config.fps,12,"upgrade preserves explicit rate")
eq(gest.config.size,7);eq(gest.config.gain,1.6)
gest:onToggleMotionKues();check(gest.enabled and gest.running)
eq(manager.message,"Motion Cues enabled")
advance(3)
gest:onShowMotionKues()
local gp=gest.popup;check(gp~=nil);eq(gest.points,nil)
local reads_before=native_reads
advance(1.5);eq(native_reads,reads_before,"no sampling with popup visible")
local row=gp.layout_data.sliders[1]
gp:onKuesTap(nil,{pos={x=controls.tick(row.spec,2,row.left,row.right),y=row.track_y}})
eq(gest.config.fps,4)
gp:onClose();eq(gest.popup,nil);advance(2);check(gest.points~=nil)
gest:onToggleMotionKues();eq(gest.enabled,false);eq(gest.points,nil);eq(standby,0)
gest:onShowMotionKues();gest:onSuspend();eq(gest.popup,nil);eq(standby,0)
gest:onResume();gest:onCloseDocument()
-- Layout bounds and all slider stops at both target sizes/orientations.
for _,dim in ipairs({{1072,1448},{1264,1680},{1448,1072},{1680,1264}}) do
    screen.w,screen.h=dim[1],dim[2]
    local mock=assert(require("motioncues_popup"):new{plugin=gest})
    mock:paintTo(canvas,0,0)
    local lay=mock.layout_data
    check(lay.panel.x>=0 and lay.panel.y>=0 and lay.panel.x+lay.panel.w<=dim[1] and lay.panel.y+lay.panel.h<=dim[2])
    for _,r in ipairs(lay.sliders) do
        for i,v in ipairs(r.spec.values) do
            eq(controls.snap(r.spec,controls.tick(r.spec,i,r.left,r.right),r.left,r.right),v)
        end
    end
end
screen.w,screen.h=1264,1680
saved.motioncues_v1={enabled=false,source="local",fps=4}
local pm=Plugin:new{ui=reader}
pm:onShowMotionKues()
local pmp=assert(pm.popup)
local t=pmp.layout_data.toggle
local event={pos={x=t.x+math.floor(t.w/2),y=t.y+math.floor(t.h/2)}}
pmp:onKuesTap(nil,event);eq(pm.enabled,true);check(pm.running)
advance(.5);eq(pm.points,nil);eq(standby,0)
pmp:onKuesTap(nil,event);eq(pm.enabled,false);eq(pm.running,false)
eq(saved.motioncues_v1.enabled,false)
pmp:onClose();eq(pm.popup,nil)
pm:onCloseDocument()
S.findLocal,S.readLocal=old_find,old_read
print("PASS: "..checks.." assertions across filter, sensor parsing, HTTP, geometry, phone transport, calibration toast, slider stops, popup menu pause, gestures, and persistent lifecycle.")
