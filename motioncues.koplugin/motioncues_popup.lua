-- Modal, e-ink-friendly quick settings. Uses KOReader's native text shaping
-- and gesture events; no OS-level touch interception.
local Device=require("device")
local Screen=Device.screen
local InputContainer=require("ui/widget/container/inputcontainer")
local GestureRange=require("ui/gesturerange")
local Geom=require("ui/geometry")
local Font=require("ui/font")
local TextWidget=require("ui/widget/textwidget")
local UIManager=require("ui/uimanager")
local BB=require("ffi/blitbuffer")
local C=require("motioncues_controls")
local Popup=InputContainer:extend{modal=true,covers_fullscreen=false}
local function gesture(a,b) return b or a end
local function pos(g) return g and g.pos end
function Popup:init()
    self:layout()
end
function Popup:layout()
    self.dimen=Geom:new{x=0,y=0,w=Screen:getWidth(),h=Screen:getHeight()}
    self.layout_data=C.layout(self.dimen.w,self.dimen.h)
    self.panel=Geom:new(self.layout_data.panel)
    local range=self.dimen
    self.ges_events={}
    for name,kind in pairs({KuesTap="tap",KuesTouch="touch",KuesPan="pan",
        KuesPanRelease="pan_release",KuesSwipe="swipe",KuesHold="hold",
        KuesHoldPan="hold_pan",KuesHoldRelease="hold_release"}) do
        self.ges_events[name]={GestureRange:new{ges=kind,range=range}}
    end
    self.drag=nil
end
function Popup:getSize() return self.dimen end
function Popup:_px(n) return math.max(1,math.floor(n*self.layout_data.scale+0.5)) end
function Popup:_text(bb,text,r,size,align,bold,fg)
    -- Font:getFace scales its input with device DPI. Convert our fitted logical
    -- size to the corresponding unscaled point target.
    local dpi=Screen.scaleBySize and Screen:scaleBySize(100)/100 or 1
    local pt=math.max(8,math.floor(self:_px(size)/dpi+0.5))
    local widget=TextWidget:new{text=tostring(text),face=Font:getFace("cfont",pt),
        max_width=r.w,bold=bold or false,fgcolor=fg or BB.COLOR_BLACK}
    local dim=widget:getSize()
    local x=r.x
    if align=="center" then x=x+math.floor((r.w-dim.w)/2)
    elseif align=="right" then x=x+r.w-dim.w end
    widget:paintTo(bb,x,r.y+math.max(0,math.floor((r.h-dim.h)/2)))
    widget:free()
end
function Popup:_rect(bb,r,color)
    if r.w>0 and r.h>0 then bb:paintRect(r.x,r.y,r.w,r.h,color) end
end
function Popup:_button(bb,r,text,selected)
    local b=self:_px(1.3)
    self:_rect(bb,r,BB.COLOR_BLACK)
    self:_rect(bb,{x=r.x+b,y=r.y+b,w=r.w-2*b,h=r.h-2*b},
        selected and BB.COLOR_BLACK or BB.COLOR_WHITE)
    self:_text(bb,text,{x=r.x+self:_px(6),y=r.y,w=r.w-2*self:_px(6),h=r.h},16,"center",true,
        selected and BB.COLOR_WHITE or BB.COLOR_BLACK)
end
function Popup:paintTo(bb,x,y)
    -- UIManager paints this top-level popup at (0,0). All drawn and hit-test
    -- coordinates are screen-relative; the rest of the book remains visible.
    local l=self.layout_data
    local p=self.plugin
    local b=self:_px(2)
    self:_rect(bb,l.panel,BB.COLOR_BLACK)
    self:_rect(bb,{x=l.panel.x+b,y=l.panel.y+b,w=l.panel.w-2*b,h=l.panel.h-2*b},BB.COLOR_WHITE)
    self:_text(bb,"v"..p.version,l.version,13,"right",false)
    if self.page then
        self:_text(bb,self.page.title,l.header_title,18,"left",true)
        if self.page.lines then
            for i,line in ipairs(self.page.lines) do
                self:_text(bb,line,{x=l.title.x,y=l.panel.y+self:_px(48+(i-1)*23),w=l.title.w,h=self:_px(23)},15,"left",false)
            end
        end
        if self.page.qr then
            local qr=require("motioncues_qr")
            local unit=math.max(1,math.floor(self:_px(270)/#qr))
            local left=l.panel.x+math.floor((l.panel.w-unit*#qr)/2)
            local top=l.panel.y+self:_px(48)
            for i,line in ipairs(qr) do for j=1,#line do
                if line:sub(j,j)=="1" then self:_rect(bb,{x=left+(j-1)*unit,y=top+(i-1)*unit,w=unit,h=unit},BB.COLOR_BLACK) end
            end end
        end
        for i,row in ipairs(self.page.buttons) do
            for j,v in ipairs(row) do self:_button(bb,self:_pageRect(i,j,#row),v.text,v.text:find("←",1,true)==1) end
        end
        return
    end
    self:_text(bb,"Motion Cues",l.header_title,21,"left",true)
    self:_button(bb,l.toggle,p.enabled and "Motion Cues: ON" or "Motion Cues: OFF",p.enabled)
    self:_text(bb,"Status: "..p.status,l.status,12,"left",false)
    self:_text(bb,"Cue pattern",l.pattern_label,16,"left",true)
    self:_button(bb,l.dynamic,"Dynamic (Default)",p.config.pattern=="dynamic")
    self:_button(bb,l.simple,"Simple",p.config.pattern=="simple")
    self:_button(bb,l.margins,p.config.keep_in_margins and "Keep in Margins: ON (Default)" or "Keep in Margins: OFF",p.config.keep_in_margins)
    self:_text(bb,"Off recommended • Dots may cover text",l.margin_note,13,"left",false)
    for _,r in ipairs(l.sliders) do
        local spec=r.spec
        local value=p.config[spec.key]
        local pick=C.index(spec,value)
        local half=math.floor(r.label.w*0.42)
        self:_text(bb,spec.label,{x=r.label.x,y=r.label.y,w=half,h=r.label.h},16,"left",true)
        self:_text(bb,C.label(spec,value)..(value==spec.default and " (Default)" or ""),{x=r.label.x+half,y=r.label.y,w=r.label.w-half,h=r.label.h},14,"right",true)
        local tx=C.tick(spec,pick,r.left,r.right)
        local thick=self:_px(3)
        self:_rect(bb,{x=r.left,y=r.track_y-math.floor(thick/2),w=r.right-r.left+1,h=thick},BB.COLOR_LIGHT_GRAY)
        if tx>r.left then self:_rect(bb,{x=r.left,y=r.track_y-math.floor(thick/2),w=tx-r.left,h=thick},BB.COLOR_BLACK) end
        local label_width=math.floor((r.right-r.left)/(#spec.values-1))
        for i,label in ipairs(spec.labels) do
            local tick=C.tick(spec,i,r.left,r.right)
            local rad=self:_px(2.5)
            bb:paintCircle(tick,r.track_y,rad,BB.COLOR_BLACK)
            local lw=math.min(label_width,self:_px(76))
            self:_text(bb,label,{x=tick-math.floor(lw/2),y=r.tick_label.y,w=lw,h=r.tick_label.h},11,"center",i==pick)
        end
        bb:paintCircle(tx,r.track_y,self:_px(8),BB.COLOR_BLACK)
        bb:paintCircle(tx,r.track_y,self:_px(3),BB.COLOR_WHITE)
    end
    self:_text(bb,"Higher refresh rates consume more power",l.warning,13,"left",false)
    self:_button(bb,l.calibrate,"Calibrate",false)
    self:_button(bb,l.advanced,"Advanced options",false)
    self:_button(bb,l.close,"× Close",false)
end
function Popup:onShow()
    UIManager:setDirty(self,"ui",self.panel)
    return true
end
function Popup:_redraw(region)
    UIManager:setDirty(self,"ui",Geom:new(region or self.layout_data.panel))
end
function Popup:_pageRect(i,j,n)
    local l=self.layout_data
    local x=l.title.x
    local gap=self:_px(8)
    local w=math.floor((l.title.w-(n-1)*gap)/n)
    return {x=x+(j-1)*(w+gap),y=l.panel.y+self:_px((self.page.offset or 48)+(i-1)*(self.page.step or 56)),w=w,h=self:_px(self.page.button_height or 46)}
end
function Popup:setPage(title,rows,options)
    self.page=title and {title=title,buttons=rows} or nil
    if self.page and options then for k,v in pairs(options) do self.page[k]=v end end
    self.drag=nil
    self:_redraw()
end
function Popup:_findSlider(x,y)
    if self.page then return end
    for _,r in ipairs(self.layout_data.sliders) do
        if C.contains(r.hit,x,y) then return r end
    end
end
function Popup:_setSlider(row,x)
    local value=C.snap(row.spec,x,row.left,row.right)
    if self.plugin:_setQuickValue(row.spec.key,value) then
        self:_redraw(row.region)
    end
end
function Popup:onKuesTouch(a,b)
    local p=pos(gesture(a,b))
    self.drag=nil
    self.touch_outside_slider=false
    if p then
        local r=self:_findSlider(p.x,p.y)
        if r then self.drag={row=r,start_x=p.x,last_x=p.x,moved=false}
        else self.touch_outside_slider=true end
    end
    -- Let KOReader's gesture detector continue recognizing a tap/pan.
    return true
end
function Popup:onKuesPan(a,b)
    local g=gesture(a,b)
    local p=pos(g)
    if not p or self.touch_outside_slider then return true end
    if not self.drag then
        local r=self:_findSlider(p.x,p.y)
        if not r then return true end
        self.drag={row=r,start_x=p.x,last_x=p.x,moved=false}
    end
    local d=self.drag
    d.last_x=p.x;d.moved=true
    self:_setSlider(d.row,d.last_x)
    return true
end
function Popup:onKuesPanRelease(a,b)
    local p=pos(gesture(a,b))
    if self.drag then
        local d=self.drag
        self:_setSlider(d.row,d.moved and d.last_x or p and p.x or d.start_x)
        self.drag=nil
        self.plugin:_flushQuickSettings()
    end
    self.touch_outside_slider=false
    return true
end
function Popup:onKuesSwipe(a,b)
    local g=gesture(a,b)
    local p=pos(g)
    if p and not self.touch_outside_slider then
        local d=self.drag
        local r=d and d.row or self:_findSlider(p.x,p.y)
        if r then
            local x=d and d.start_x or p.x
            -- Swipe coordinates identify the start point; distance is the
            -- total travelled distance. Slow gestures use pan events instead.
            if g.direction=="east" or g.direction=="right" then x=x+(g.distance or 0)
            elseif g.direction=="west" or g.direction=="left" then x=x-(g.distance or 0)
            else x=d and d.last_x or p.x end
            self:_setSlider(r,x)
            self.plugin:_flushQuickSettings()
        end
    end
    self.drag=nil
    self.touch_outside_slider=false
    return true
end
function Popup:onKuesHold(a,b) return self:onKuesTouch(a,b) end
function Popup:onKuesHoldPan(a,b) return self:onKuesPan(a,b) end
function Popup:onKuesHoldRelease(a,b) return self:onKuesPanRelease(a,b) end
function Popup:onKuesTap(a,b)
    local p=pos(gesture(a,b))
    self.drag=nil
    self.touch_outside_slider=false
    if not p then return true end
    local l=self.layout_data
    local x,y=p.x,p.y
    if self.page then
        for i,row in ipairs(self.page.buttons) do
            for j,v in ipairs(row) do
                if C.contains(self:_pageRect(i,j,#row),x,y) then v.callback();return true end
            end
        end
        if not C.contains(l.panel,x,y) then self:onClose() end
        return true
    end
    local r=self:_findSlider(x,y)
    if r then
        self:_setSlider(r,x);self.plugin:_flushQuickSettings()
    elseif C.contains(l.toggle,x,y) then
        self.plugin:_toggle();self:_redraw()
    elseif C.contains(l.simple,x,y) or C.contains(l.dynamic,x,y) then
        if self.plugin:_setPattern(C.contains(l.simple,x,y) and "simple" or "dynamic") then
            self:_redraw(l.pattern_region)
        end
    elseif C.contains(l.margins,x,y) then
        if self.plugin:_setKeepInMargins(not self.plugin.config.keep_in_margins) then
            self:_redraw(l.margin_region)
        end
    elseif C.contains(l.status,x,y) then
        self.plugin:_showStatus()
    elseif C.contains(l.warning,x,y) then
        self.plugin:_showBatteryWarning()
    elseif C.contains(l.calibrate,x,y) then
        self.plugin:_requestCalibration();self:_redraw()
    elseif C.contains(l.advanced,x,y) then
        self.plugin:_showAdvanced()
    elseif C.contains(l.close,x,y) or not C.contains(l.panel,x,y) then
        self:onClose()
    end
    return true
end
function Popup:onClose()
    UIManager:close(self)
    return true
end
function Popup:onCloseWidget()
    self.plugin:_flushQuickSettings()
    if self.plugin.popup==self then self.plugin.popup=nil end
    UIManager:setDirty(nil,"ui",self.panel)
end
function Popup:onSetRotationMode()
    -- Rebuild by reopening rather than retaining stale screen-coordinate hitboxes.
    self.plugin:_closeSettings()
end
function Popup:onScreenResize()
    self.plugin:_closeSettings()
end
return Popup
