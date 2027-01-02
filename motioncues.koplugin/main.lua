local Device = require("device")
local Screen = Device.screen
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local Geom = require("ui/geometry")
local BB = require("ffi/blitbuffer")
local time = require("ui/time")
local logger = require("logger")
local _ = require("gettext")
local Filter = require("motioncues_filter")
local Sources = require("motioncues_sources")
local Overlay = require("motioncues_overlay")
local Controls = require("motioncues_controls")
local Power = require("motioncues_power")

local MotionCues = WidgetContainer:extend{
    name = "motioncues",
    version = "0.6.1",
    is_doc_only = true,
}
local KEY = "motioncues_v1"
local function validChoice(value, choices, default)
    for _,v in ipairs(choices) do if v == value then return value end end
    return default
end
local function now()
    return time.to_number(UIManager:getElapsedTimeSinceBoot())
end
local function notify(message)
    UIManager:show(require("ui/widget/infomessage"):new{text=message})
end
function MotionCues:init()
    self.supported = Device.model == "Kobo_monza" or Device.model == "Kobo_spaColour"
    self.libra = Device.model == "Kobo_monza"
    local settings = G_reader_settings:readSetting(KEY, {})
    if type(settings) ~= "table" then settings = {} end
    self.config = {
        enabled=settings.enabled==true,
        pattern=validChoice(settings.pattern,{"simple","dynamic"},"dynamic"),
        keep_in_margins=settings.keep_in_margins~=false,
        source=validChoice(settings.source,{"local","phone"},self.libra and "local" or "phone"),
        address=type(settings.address)=="string" and settings.address or "",
        fps=Controls.value(Controls.by_key.fps,settings.fps),
        size=Controls.value(Controls.by_key.size,settings.size),
        gain=Controls.value(Controls.by_key.gain,settings.gain),
        count=validChoice(settings.count,{3,4,5},4),
        waveform=validChoice(settings.waveform,{"fast","ui"},"fast"),
        invert_x=settings.invert_x==true,
        invert_y=settings.invert_y==true,
        invert_z=settings.invert_z==true,
        phone_rotation=validChoice(settings.phone_rotation,{0,1,2,3},0),
    }
    if not self.libra then self.config.source="phone" end
    self.filter = Filter.new()
    self.power = Power.new()
    self.enabled, self.running, self.closed, self.suspended = self.config.enabled,false,false,false
    self.status = self.enabled and "Enabled; waiting for book" or "Off"
    self.task = function()
        if not self.running then return end
        local ok,err = pcall(self._tick,self)
        if not ok then
            logger.warn("Motion Cues stopped:", tostring(err))
            self:_stop(true)
            self.status="Enabled; stopped after error (see crash.log)"
        end
        if self.running then self:_schedule() end
    end
    -- ReaderView paints the overlay after the page and footer, so it survives a
    -- page turn and ordinary redraw. No hooks into kernel orientation events.
    if self.ui.view and self.ui.view.registerViewModule then
        self.ui.view:registerViewModule("motioncues",{
            paintTo=function(_,bb,x,y)
                if self.points then
                    for _,p in ipairs(self.points) do
                        bb:paintCircle((x or 0)+p.x,(y or 0)+p.y,p.r,BB.COLOR_BLACK)
                    end
                end
            end,
        })
    else
        self.supported=false
        self.status="ReaderView API unavailable"
    end
    self.ui.menu:registerToMainMenu(self)
    self:onDispatcherRegisterActions()
end
function MotionCues:save()
    G_reader_settings:saveSetting(KEY,self.config)
end
function MotionCues:_setEnabled(enabled)
    -- A KOReader-global preference, not a per-document setting. Book teardown
    -- and unsupported documents never overwrite the user's requested state.
    self.enabled=enabled
    self.config.enabled=enabled
    self:save()
    if G_reader_settings.flush then G_reader_settings:flush() end
end
function MotionCues:_reader()
    return self.ui.dialog or self.ui
end
function MotionCues:_foreground()
    local top=UIManager:getTopmostVisibleWidget()
    -- Our own nonmodal completion toast must not count as a menu. Otherwise
    -- it would force another calibration on dismissal, causing a toast loop.
    return top==self:_reader() or
        (self.calibration_toast and top==self.calibration_toast and UIManager:isWidgetShown(self:_reader())) or false
end
function MotionCues:_clearCalibrationToast()
    local toast=self.calibration_toast
    self.calibration_toast=nil
    if toast and UIManager:isWidgetShown(toast) then UIManager:close(toast) end
end
function MotionCues:_resetCalibration()
    self.filter:reset()
    self.sample,self.last_sample,self.last_native_poll,self.last_draw=nil,nil,nil,nil
    self.calibration_pending=true
    self.render_pending=false
    self.power:reset()
end
function MotionCues:_calibrationComplete()
    if not self.calibration_pending then return end
    self.calibration_pending=false
    self:_clearCalibrationToast()
    local Notification=require("ui/widget/notification")
    local toast=Notification:new{
        text="Motion Cues: calibration complete",
        timeout=2,
        toast=true,
    }
    self.calibration_toast=toast
    UIManager:show(toast)
end
-- Independent sensor and render deadlines. Only the latest sample is used;
-- no catch-up frames after a delayed UI task. Idle native polling is 10 Hz.
function MotionCues:_schedule()
    local t=now()
    local delay=0.20 -- still detect menus and foreground changes promptly
    if self:_foreground() then
        if self.paused_for_menu then
            delay=0.05
        elseif self.waiting_wifi then
            delay=math.max(0.05,(self.next_wifi_check or t+1)-t)
        elseif self.layout then
            if self.phone then
                delay=0.05 -- preserve the nonblocking phone transport cadence
                if not self.phone.conn and self.phone.next-t>0.20 then
                    delay=0.20 -- no socket work during connection backoff
                end
            else
                delay=self.last_native_poll and
                    math.max(0.005,self.last_native_poll+self.power:interval()-t) or 0.05
            end
            if self.render_pending then
                local due=self.last_draw and self.last_draw+1/self.config.fps or t+0.005
                due=math.max(due,self.page_guard_until or 0)
                delay=math.min(delay,math.max(0.005,due-t))
            end
        end
        if not self.waiting_wifi and self.next_layout_check and self.next_layout_check>t then
            delay=math.min(delay,self.next_layout_check-t)
        end
    end
    UIManager:scheduleIn(math.max(0.005,delay),self.task)
end
function MotionCues:_layout()
    -- Only reflowable books remain supported. The explicit margin override
    -- is not a change to supported document formats.
    local doc=self.ui.document
    if not self.ui.rolling or not doc then
        return nil,"Open an EPUB or another reflowable book"
    end
    local m
    if self.config.keep_in_margins then
        if not doc.getPageMargins then return nil,"Book margins unavailable" end
        local ok,value=pcall(doc.getPageMargins,doc)
        if not ok or type(value)~="table" then return nil,"Book margins unavailable" end
        m=value
    end
    local l=Overlay.layout(Screen:getWidth(),Screen:getHeight(),m and m.left,m and m.right,
        self.config.size,self.config.count,self.config.pattern,self.config.keep_in_margins)
    if not l then return nil,self.config.keep_in_margins and "Increase both horizontal book margins or turn off Keep in Margins" or "Display dimensions unavailable" end
    return l
end
function MotionCues:_setPoints(points,quality)
    if not points then self.points_layout=nil end
    if Overlay.same(self.points,points) then return end
    local old=self.points
    self.points=points
    local reader=self:_reader()
    if not UIManager:isWidgetShown(reader) then return end
    -- Bound animation requests to the original peak of 2 strips * 20 Hz.
    -- At high rates prefer fewer rectangles even when that covers more pixels.
    local budget=math.max(2,math.min(4,math.floor(40/self.config.fps)))
    local regions=Overlay.regions(old,points,Screen:getWidth(),Screen:getHeight(),budget)
    -- Repaint through KOReader; only changed dot rectangles are submitted
    -- to its refresh queue. Do not bypass its waveform or refresh policy.
    for _,r in ipairs(regions) do
        UIManager:setDirty(reader,quality or self.config.waveform,Geom:new(r))
    end
end
function MotionCues:_stop(clean)
    self.running=false
    UIManager:unschedule(self.task)
    if self.phone then self.phone:close(); self.phone=nil end
    self.waiting_wifi,self.next_wifi_check,self.phone_session=false,nil,nil
    if self.standby_lock then
        UIManager:allowStandby()
        self.standby_lock=false
    end
    self:_clearCalibrationToast()
    self.filter:reset()
    self.calibration_pending=false
    self.sample,self.last_sample,self.last_draw,self.last_rotation,self.last_native_poll=nil,nil,nil,nil,nil
    self.paused_for_menu=false
    self.power:reset()
    self.render_pending=false
    self.layout,self.next_layout_check,self.page_guard_until,self.points_layout=nil,nil,nil,nil
    if clean then self:_setPoints(nil,"ui") else self.points=nil end
end
-- Only phone mode touches KOReader's network manager. Check the local
-- link, not Internet reachability: phyphox works on offline hotspots.
local function networkManager()
    local ok,manager=pcall(require,"ui/network/manager")
    if ok and type(manager)=="table" then return manager end
end
local function networkFlag(manager,key)
    if manager and type(manager[key])=="function" then
        local ok,value=pcall(manager[key],manager)
        if ok and type(value)=="boolean" then return value end
    end
    return nil
end
function MotionCues:_promptPhoneWifi()
    if self.closed or self.suspended or self.config.source~="phone" then return end
    local manager=networkManager()
    if networkFlag(manager,"isWifiOn")==false and networkFlag(manager,"isConnected")~=true then
        -- User-initiated only, never called from the polling task or resume.
        if manager and type(manager.promptWifiOn)=="function" then
            local ok=pcall(manager.promptWifiOn,manager)
            if ok then return end
        end
        notify("Phone motion requires Wi-Fi. Enable it in KOReader network settings.")
    end
end
function MotionCues:_checkPhoneWifi(t)
    if not self.phone then return true end
    if self.next_wifi_check and t<self.next_wifi_check-0.00001 then
        return not self.waiting_wifi
    end
    self.next_wifi_check=t+1
    local manager=networkManager()
    local connected=networkFlag(manager,"isConnected")
    -- On versions without the network-state API, preserve the existing
    -- nonblocking transport as a compatibility fallback.
    if connected==false or (connected~=true and networkFlag(manager,"isWifiOn")==false) then
        if not self.waiting_wifi then
            self.waiting_wifi=true
            self.phone:close()
            self.phone.next=0
            self:_resetCalibration()
            self:_setPoints(nil,"ui")
            if self.standby_lock then UIManager:allowStandby(); self.standby_lock=false end
        end
        self.status="Waiting for Wi-Fi connection"
        return false
    end
    if self.waiting_wifi then
        self.waiting_wifi=false
        self.phone.next=0
        self:_resetCalibration()
        self.next_layout_check=0
        self.status="Calibrating / connecting"
    end
    return true
end
function MotionCues:_start(interactive)
    if self.closed or self.suspended or self.running or not self.enabled then return end
    if not self.supported then
        self.status="Enabled; unsupported device or KOReader version"
        if interactive then notify(self.status) end
        return
    end
    local layout,msg=self:_layout()
    if not layout then
        self.status="Enabled; paused: "..msg
        if interactive then notify(msg) end
        return
    end
    if self.config.source=="local" then
        self.accel_path=Sources.findLocal()
        if not self.accel_path then
            self.status="Enabled; no readable onboard accelerometer"
            if interactive then notify("No readable onboard accelerometer was found. Check the device and KOReader version, or choose Phone (phyphox).") end
            return
        end
    else
        local phone,problem=Sources.phone(self.config.address)
        if not phone then
            self.status="Enabled; paused: "..problem
            if interactive then notify(problem) end
            return
        end
        self.phone=phone
    end
    self:_resetCalibration()
    self.layout,self.next_layout_check=layout,now()+0.5
    self.last_rotation=Screen:getRotationMode()
    self.status="Calibrating / connecting"
    self.running=true
    if self:_checkPhoneWifi(now()) then
        UIManager:preventStandby()
        self.standby_lock=true
    end
    self:_schedule()
end
function MotionCues:_restart(interactive)
    -- Preserve enabled state across source/settings changes.
    self:_stop(true)
    if self.enabled then self:_start(interactive~=false) else self.status="Off" end
end
function MotionCues:onReaderReady()
    -- ReaderReady fires once the book is loaded and its layout settings exist.
    -- No sampling takes place until the reader itself is foregrounded.
    if self.enabled then self:_start(false) end
end
-- Recheck book margins before every candidate redraw, and twice per second
-- while idle. Layout queries are no longer tied to every sensor poll.
function MotionCues:_checkLayout(t)
    local l,problem=self:_layout()
    self.next_layout_check=t+0.5
    local changed=not Overlay.sameLayout(self.layout,l)
    self.layout=l
    if not l then
        self.status=problem
        self:_setPoints(nil,"ui")
        self:_resetCalibration()
        if self.phone then self.phone:close(); self.phone.next=0 end
        if self.standby_lock then UIManager:allowStandby(); self.standby_lock=false end
        return false
    end
    if changed then self.render_pending=self.sample~=nil end
    if not self.standby_lock then UIManager:preventStandby(); self.standby_lock=true end
    return true
end
-- These normal Reader events do not guarantee a full-area hardware refresh.
-- Never assume the page turn erased old dots. Give KOReader a short head
-- start, then render the latest sample with normal old/new dirty coverage.
function MotionCues:onPageUpdate()
    if not self.running or not self:_foreground() then return end
    self.next_layout_check=0
    self.page_guard_until=self.page_guard_until or now()+0.05
end
MotionCues.onPosUpdate=MotionCues.onPageUpdate

function MotionCues:_tick()
    local t=now()
    if not self:_foreground() then
        if not self.paused_for_menu then
            self.paused_for_menu=true
            self.power:reset()
            self.page_guard_until=nil
            if self.phone then self.phone:close(); self.phone.next=0 end
            self:_setPoints(nil,"ui")
            if self.standby_lock then UIManager:allowStandby(); self.standby_lock=false end
        end
        return
    end
    if self.paused_for_menu then
        self.paused_for_menu=false
        self.next_layout_check=0
        self.power:reset()
        if not self.last_sample or t-self.last_sample>1.0 then
            self:_resetCalibration()
        else
            self.last_native_poll,self.last_draw=nil,nil
            self.render_pending=self.sample~=nil
        end
    end
    if not self:_checkPhoneWifi(t) then return end
    local rotation=Screen:getRotationMode()
    if rotation~=self.last_rotation then
        self.last_rotation=rotation
        self:_resetCalibration()
        self:_setPoints(nil,"ui")
        self.next_layout_check=0
    end
    local layout_checked=false
    if not self.next_layout_check or t>=self.next_layout_check-0.00001 then
        layout_checked=true
        if not self:_checkLayout(t) then return end
    elseif not self.layout then return end
    if self.page_guard_until and t>=self.page_guard_until-0.00001 then
        self.page_guard_until=nil
    end
    local x,y,z,err
    if self.phone then
        local p,e=self.phone:tick(t)
        if p then
            if p.reset or self.phone_session~=p.session then self:_resetCalibration(); self.phone_session=p.session end
            x,y,z=Filter.rotate(p.x,p.y,p.z,self.config.phone_rotation)
            local norm=math.sqrt(x*x+y*y+z*z)
            if not self.filter.scale and (norm<6 or norm>14) then
                self:_resetCalibration()
                x,y,z=nil,nil,nil
                err="Use Acceleration with g; keep phone still"
            end
        else err=e end
    elseif not self.last_native_poll or t-self.last_native_poll>=self.power:interval()-0.00001 then
        self.last_native_poll=t
        x,y,z=Sources.readLocal(self.accel_path)
        if not x then
            err="Accelerometer read unavailable"
            self.power:reset()
        end
    end
    if x then
        self.last_sample=t
        local previous=self.sample
        local out,status=self.filter:sample(x,y,z,t)
        self.sample=out
        if not self.phone then self.power:observe(t,x,y,z,self.filter) end
        self.status=status or (self.phone and "Connected to phyphox" or "Onboard accelerometer active")
        if out then
            self:_calibrationComplete()
            if not previous or previous[1]~=out[1] or previous[2]~=out[2] or previous[3]~=out[3] then
                self.render_pending=true
            end
        else
            self.calibration_pending=true
            self.render_pending=false
            self:_setPoints(nil,"ui")
        end
    elseif err then
        self.status=err
    end
    if self.last_sample and t-self.last_sample>1.0 then
        self:_resetCalibration()
        self:_setPoints(nil,"ui")
    end
    if self.page_guard_until then return end
    if self.last_draw and t-self.last_draw < 1/self.config.fps-0.00001 then return end
    if not self.render_pending then return end
    if not layout_checked and not self:_checkLayout(t) then return end
    self.last_draw=t
    self.render_pending=false
    if not self.sample then self:_setPoints(nil,"ui"); return end
    local x,y,z=Filter.rotate(self.sample[1],self.sample[2],self.sample[3],rotation)
    x=(self.config.invert_x and 1 or -1)*x
    y=(self.config.invert_y and -1 or 1)*y
    z=(self.config.invert_z and -1 or 1)*z
    -- Dynamic uses persistent field identities and quiet vertical hysteresis.
    -- Simple retains the v0.5.5 quiet-only position hysteresis.
    local same_layout=Overlay.sameLayout(self.points_layout,self.layout)
    local previous=same_layout and (self.config.pattern=="dynamic" or self.power.quiet) and self.points or nil
    self:_setPoints(Overlay.points(self.layout,x,y,z,self.config.gain,previous,self.power.quiet))
    self.points_layout=self.layout
end
function MotionCues:_toggle()
    if self.enabled then
        self:_setEnabled(false)
        self:_stop(true)
        self.status="Off"
        return
    end
    self:_setEnabled(true)
    self:_start(true)
end
function MotionCues:_calibrate()
    self:_resetCalibration()
    self:_setPoints(nil,"ui")
    self.status="Calibrating (hold still)"
    if self.enabled and not self.running then self:_start(true) end
end
function MotionCues:_addressDialog()
    local value=(self.config.address or ""):gsub("^http://", ""):gsub("/$", "")
    local function render(error_text)
        local rows={}
        local function key(label,fn) return {text=label,callback=fn} end
        for _,digits in ipairs({{"1","2","3"},{"4","5","6"},{"7","8","9"},{".","0",":"}}) do
            local row={}
            for _,digit in ipairs(digits) do local d=digit; row[#row+1]=key(d,function() if #value<21 then value=value..d end;render() end) end
            rows[#rows+1]=row
        end
        rows[#rows+1]={key("Clear",function() value="";render() end),key("⌫ Delete",function() value=value:sub(1,-2);render() end)}
        rows[#rows+1]={key("← Back",function() self:_showAdvanced() end),key("Save",function()
            local ip,port=Sources.address(value)
            if not ip then render("Invalid private IPv4 address or port.");return end
            self:_setAdvanced("address","http://"..ip..(port==80 and "" or ":"..port),self.config.source=="phone")
            self:_showAdvanced()
        end)}
        self:_buttonDialog("Phone address",rows,{lines={"http://"..value.."_",error_text or "Enter the address shown in phyphox.","Example: 192.168.1.20:8080"},offset=125,step=54,button_height=45})
    end
    render()
end
local PHYPHOX_DOWNLOAD = "https://phyphox.org/download/"
local PHONE_SETUP = [[1. Download phyphox (free) on your iPhone or Android phone. Use the download QR code below.

2. Connect your Kobo and phone to the same trusted Wi-Fi network. On a trip, try connecting the Kobo to your phone's personal hotspot. If the app cannot be reached over that hotspot, use another shared local network.

3. On your phone, open phyphox. Under Raw Sensors, choose Acceleration with g (NOT without g). Tap Play to start the measurement.

4. In the experiment's three-dot menu, enable Remote Access and allow local-network access if requested. Note the full HTTP address displayed in phyphox, including the port if shown.

5. In KOReader, open a book and go to Tools > Motion Cues > Advanced options. Choose Phone (phyphox) under Motion source. If prompted, turn on Wi-Fi and connect to the shared network. Enter the address under Phone address.

6. Return to the Motion Cues popup and tap the ON/OFF button if it is off. Close the menu. Keep the phone still in a stable position, preferably parallel to the Kobo with both screens facing the same direction. Wait for the calibration-complete notification.

7. Keep phyphox in the foreground, the phone awake, and Kobo Wi-Fi enabled while reading. If disconnected, check the address and network and start the experiment again.

When finished, disable Motion Cues, stop the experiment, and turn off Remote Access. Remote Access is unencrypted: use only your own trusted network. Only read as a passenger.

Libra Colour: the onboard accelerometer works without phyphox or Wi-Fi. Clara Colour: use the phone for real motion data.]]
-- Paginated text avoids stacking viewers and fits both orientations.
function MotionCues:_showTextPage(title,body,back,extra,page)
    local lines={}
    for paragraph in (body.."\n"):gmatch("([^\n]*)\n") do
        local line=""
        for word in paragraph:gmatch("%S+") do
            if #line+#word+1>44 and #line>0 then lines[#lines+1]=line;line="" end
            line=line=="" and word or line.." "..word
        end
        lines[#lines+1]=line
    end
    local count=12
    local total=math.max(1,math.ceil(#lines/count))
    page=page or 1
    local visible={}
    for i=(page-1)*count+1,math.min(page*count,#lines) do visible[#visible+1]=lines[i] end
    local nav={}
    if page>1 then nav[#nav+1]={text="← Previous",callback=function() self:_showTextPage(title,body,back,extra,page-1) end} end
    if page<total then nav[#nav+1]={text="Next →",callback=function() self:_showTextPage(title,body,back,extra,page+1) end} end
    local rows={}
    if #nav>0 then rows[#rows+1]=nav end
    if extra then rows[#rows+1]={extra} end
    rows[#rows+1]={{text="← Back",callback=back}}
    self:_buttonDialog(title.." ("..page.."/"..total..")",rows,{lines=visible,offset=330,step=42,button_height=36})
end
function MotionCues:_showPhyphoxQR()
    self:_buttonDialog("Download phyphox",{{{text="← Back to phone setup",callback=function() self:_showPhoneSetup() end}}},{qr=true,offset=395,button_height=46})
end
function MotionCues:_showPhoneSetup()
    self:_showTextPage("Phone setup / download",PHONE_SETUP,function() self:_showAdvanced() end,{text="Download phyphox (QR code)",callback=function() self:_showPhyphoxQR() end})
end
local BATTERY_WARNING = "Higher refresh rates increase battery drain. For longer reading sessions, connecting your Kobo to a power source is recommended. Dynamic may consume more power than Simple. Actual display speed depends on the e-ink panel and waveform."
function MotionCues:_showBatteryWarning() notify(BATTERY_WARNING) end
function MotionCues:_showStatus() notify(self.status) end
function MotionCues:_requestCalibration()
    if self.enabled then self:_calibrate()
    else notify("Enable Motion Cues first. Calibration also runs automatically when opening a supported book.") end
end
function MotionCues:_setPattern(value)
    if (value~="simple" and value~="dynamic") or self.config.pattern==value then return false end
    self.config.pattern=value
    self:save()
    if G_reader_settings.flush then G_reader_settings:flush() end
    -- Don't restart either sensor or reset calibration. The next reader
    -- render uses the new geometry, even if the current sample is unchanged.
    self.last_draw=nil
    self.render_pending=self.sample~=nil
    self.next_layout_check=0
    return true
end
function MotionCues:_setKeepInMargins(value)
    if type(value)~="boolean" or self.config.keep_in_margins==value then return false end
    self.config.keep_in_margins=value
    self:save()
    if G_reader_settings.flush then G_reader_settings:flush() end
    self.last_draw=nil
    self.render_pending=self.sample~=nil
    self.next_layout_check=0
    -- A previously blocked enable attempt (zero/narrow margins) can now
    -- start without requiring the reader to toggle the master switch.
    if self.enabled and not self.running then self:_start(false) end
    return true
end
function MotionCues:_setQuickValue(key,value)
    local spec=Controls.by_key[key]
    if not spec then return false end
    -- Reject arbitrary values; both slider and stored config use the same stops.
    if Controls.value(spec,value)~=value or self.config[key]==value then return false end
    self.config[key]=value
    self:save()
    self.quick_settings_dirty=true
    -- The next reader tick uses the new speed/size/gain, no restart or
    -- recalibration required. While the popup is open cues remain paused.
    self.last_draw=nil
    self.render_pending=self.sample~=nil
    self.next_layout_check=0
    return true
end
function MotionCues:_flushQuickSettings()
    if self.quick_settings_dirty then
        self.quick_settings_dirty=false
        if G_reader_settings.flush then G_reader_settings:flush() end
    end
end
function MotionCues:onDispatcherRegisterActions()
    if not self.supported then return end
    local ok,Dispatcher=pcall(require,"dispatcher")
    if not ok or not Dispatcher.registerAction then return end
    Dispatcher:registerAction("motioncues_toggle",{
        category="none",event="ToggleMotionKues",title=_("Motion Cues: toggle"),reader=true,
    })
    Dispatcher:registerAction("motioncues_menu",{
        category="none",event="ShowMotionKues",title=_("Motion Cues: open settings"),reader=true,
    })
end
function MotionCues:onToggleMotionKues()
    if not self.supported or self.closed or self.suspended then return end
    self:_toggle()
    if self.popup and UIManager:isWidgetShown(self.popup) then self.popup:_redraw() end
    -- Brief native toast for a gesture, without treating it as a pause.
    -- Skip if enabling failed so we don't mask the explanatory dialog.
    if not self.enabled or self.running then
        self:_clearCalibrationToast()
        local toast=require("ui/widget/notification"):new{
            text=self.enabled and "Motion Cues enabled" or "Motion Cues disabled",
            timeout=1.5,toast=true,
        }
        self.calibration_toast=toast
        UIManager:show(toast)
    end
    return true
end
function MotionCues:onShowMotionKues()
    if not self.supported or self.closed or self.suspended then return end
    if self.popup and UIManager:isWidgetShown(self.popup) then return true end
    local ok,popup=pcall(function()
        return require("motioncues_popup"):new{plugin=self}
    end)
    if not ok then
        logger.warn("Motion Cues popup:",tostring(popup))
        notify("Unable to open Motion Cues settings. Check KOReader crash.log.")
        return true
    end
    self.popup=popup
    -- Start menu pause immediately so dots never animate over the dialog.
    self:_setPoints(nil,"ui")
    UIManager:show(popup)
    return true
end
function MotionCues:_closeAdvanced()
    self.advanced_dialog=nil
    if self.popup then self.popup:setPage(nil) end
end
function MotionCues:_buttonDialog(title,rows,options)
    if self.popup then
        self.popup:setPage(title,rows,options)
        self.advanced_dialog=self.popup.page
    end
end
function MotionCues:_setAdvanced(key,value,restart)
    self.config[key]=value
    self.render_pending=self.sample~=nil
    self.next_layout_check=0
    self:save()
    if G_reader_settings.flush then G_reader_settings:flush() end
    if restart and self.enabled then self:_restart(key~="source") end
end
function MotionCues:_showChoiceDialog(title,key,choices,restart,back)
    local rows={}
    for _,c in ipairs(choices) do
        local value,label=c[1],c[2]
        rows[#rows+1]={{text=(self.config[key]==value and "✓ " or "")..label,
            callback=function()
                self:_setAdvanced(key,value,restart)
                back()
                if key=="source" and value=="phone" then self:_promptPhoneWifi() end
            end}}
    end
    rows[#rows+1]={{text="← Back",callback=back}}
    self:_buttonDialog(title,rows)
end
function MotionCues:_showDirection()
    local function invert(key,label)
        return {text=label..(self.config[key] and ": ON" or ": OFF"),
            callback=function()
                self:_setAdvanced(key,not self.config[key],false)
                self:_showDirection()
            end}
    end
    self:_buttonDialog("Direction / phone mounting",{
        {invert("invert_x","Invert horizontal")},
        {invert("invert_y","Invert vertical")},
        {invert("invert_z","Invert expansion / contraction")},
        {{text="Phone orientation offset",callback=function()
            self:_showChoiceDialog("Phone orientation offset","phone_rotation",{{0,"0°"},{1,"90° clockwise"},{2,"180°"},{3,"90° counterclockwise"}},true,function() self:_showDirection() end)
        end}},
        {{text="← Back",callback=function() self:_showAdvanced() end}},
    })
end
function MotionCues:_showAbout()
    self:_showTextPage("About / setup","Motion Cues "..self.version.." (experimental)\n\nDynamic (default) shows four dots per edge at rest. During horizontal motion, a repeating field extends beyond both boundaries of each edge band; dots enter and leave on both sides. All dots move and resize together. During vertical motion, dots stay aligned. Dots return along the same path. Simple uses the original single column of fixed-size dots. Both modes share larger resting dot sizes; narrow margins may limit their size. Dynamic may consume more power.\n\nKeep in Margins is on by default. Off is recommended for unrestricted movement within the screen-edge area; dots may cover text.\n\nLibra Colour: choose onboard accelerometer. Clara Colour: use Advanced options > Phone setup / download for Wi-Fi instructions.\n\nAssign Motion Cues: toggle or Motion Cues: open settings in KOReader Gesture Manager > Reader actions. No gestures are assigned automatically.\n\nThe enable setting is remembered across books and KOReader restarts. Cues pause in menus and on suspend. Only use while a passenger. Motion sickness benefit is untested.",function() self:_showAdvanced() end)
end
function MotionCues:_showAdvanced()
    local back=function() self:_showAdvanced() end
    local sources={{"phone","Phone (phyphox)"}}
    if self.libra then table.insert(sources,1,{"local","Onboard accelerometer (offline)"}) end
    local display_row={{text="Refresh mode",callback=function()
        self:_showChoiceDialog("Refresh mode","waveform",{{"fast","Fast (monochrome)"},{"ui","UI (quality, may be slower)"}},false,back)
    end}}
    -- Dynamic has a fixed four-dot resting pattern and automatic density.
    -- Keep the saved Simple count intact, but do not show its control here.
    if self.config.pattern=="simple" then
        table.insert(display_row,1,{text="Dots per edge",callback=function()
            self:_showChoiceDialog("Dots per edge","count",{{3,"3"},{4,"4"},{5,"5"}},false,back)
        end})
    end
    self:_buttonDialog("Motion Cues • Advanced",{
        {{text="Phone setup / download",callback=function() self:_showPhoneSetup() end}},
        {{text="Motion source",callback=function()
            self:_showChoiceDialog("Motion source","source",sources,true,back)
        end},{text="Phone address",callback=function() self:_addressDialog() end}},
        display_row,
        {{text="Direction / phone mounting",callback=function() self:_showDirection() end}},
        {{text="About / setup",callback=function() self:_showAbout() end}},
        {{text="← Back to quick settings",callback=function() self:_closeAdvanced() end}},
    })
end
function MotionCues:addToMainMenu(menu_items)
    if not self.supported then return end
    -- Same internal menu key preserves user/menu ordering; tap opens directly.
    menu_items.motioncues={
        text="Motion Cues",
        sorting_hint="tools",
        callback=function()
            if UIManager.nextTick then UIManager:nextTick(function() self:onShowMotionKues() end)
            else self:onShowMotionKues() end
        end,
    }
end
function MotionCues:_closeSettings()
    self:_closeAdvanced()
    if self.popup and UIManager:isWidgetShown(self.popup) then UIManager:close(self.popup) end
    self.popup=nil
    self:_flushQuickSettings()
end
function MotionCues:onSuspend()
    self.suspended=true
    self:_closeSettings()
    self:_stop(false)
end
function MotionCues:onResume()
    self.suspended=false
    if self.enabled and not self.closed then self:_start(false) end
end
function MotionCues:onCloseDocument()
    if self.closed then return end
    self.closed=true
    self:_closeSettings()
    -- Drop only this reader's runtime state, not config.enabled.
    self.enabled=false
    self:_stop(false)
    if self.ui.view and self.ui.view.view_modules then self.ui.view.view_modules.motioncues=nil end
end
function MotionCues:onCloseWidget()
    self:onCloseDocument()
end
return MotionCues
