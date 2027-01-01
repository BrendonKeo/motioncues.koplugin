-- One source of truth for discrete settings and popup geometry. Plain Lua.
local C={}
C.specs={
    {key="fps",label="Refresh rate",values={2,4,6,8,10,12,15,20},
        labels={"2","4","6","8","10","12","15","20"},default=4,unit=" Hz"},
    {key="size",label="Dot size",values={3,5,7,12},
        labels={"Small","Medium","Large","Extra large"},default=5},
    {key="gain",label="Sensitivity",values={0.65,1,1.6},
        labels={"Low","Normal","High"},default=1},
}
C.by_key={}
for _,spec in ipairs(C.specs) do C.by_key[spec.key]=spec end
function C.index(spec,value)
    for i,v in ipairs(spec.values) do if v==value then return i end end
    if value~=spec.default then return C.index(spec,spec.default) end
    return 1
end
function C.value(spec,value) return spec.values[C.index(spec,value)] end
function C.label(spec,value) return spec.labels[C.index(spec,value)]..(spec.unit or "") end
function C.snap(spec,x,left,right)
    if right<=left then return spec.default end
    local p=math.max(0,math.min(1,(x-left)/(right-left)))
    return spec.values[1+math.floor(p*(#spec.values-1)+0.5)]
end
function C.tick(spec,i,left,right)
    return math.floor(left+(i-1)*(right-left)/(#spec.values-1)+0.5)
end
function C.contains(r,x,y)
    return x>=r.x and x<r.x+r.w and y>=r.y and y<r.y+r.h
end
-- Design in logical units, uniformly fit to either Kobo orientation. All
-- touches use the same absolute rectangles as the paint operations.
function C.layout(w,h)
    local s=math.min(w/480,h/615)
    local function round(n) return math.floor(n*s+0.5) end
    local pw,ph=round(444),round(589)
    local ox,oy=math.floor((w-pw)/2),math.floor((h-ph)/2)
    local function rect(x,y,width,height)
        return {x=ox+round(x),y=oy+round(y),w=round(width),h=round(height)}
    end
    local l={scale=s,panel={x=ox,y=oy,w=pw,h=ph},
        title=rect(18,7,408,34),
        header_title=rect(18,7,322,34),version=rect(350,7,76,34),
        toggle=rect(18,48,408,42),
        status=rect(18,94,408,26),warning=rect(18,319,408,28),
        pattern_label=rect(18,122,408,24),pattern_region=rect(18,146,408,35),
        dynamic=rect(18,146,199,35),simple=rect(227,146,199,35),
        margins=rect(18,190,408,35),margin_note=rect(18,226,408,19),
        margin_region=rect(18,190,408,55),
        calibrate=rect(18,500,199,41),advanced=rect(227,500,199,41),
        close=rect(18,549,408,30),sliders={}}
    for i,spec in ipairs(C.specs) do
        local y=247+(i-1)*72+(i>1 and 28 or 0)
        local r=rect(18,y,408,72)
        l.sliders[i]={spec=spec,region=r,hit=rect(18,y+25,408,47),label=rect(18,y,408,26),
            left=ox+round(40),right=ox+round(404),
            track_y=oy+round(y+35),tick_label=rect(18,y+46,408,23)}
    end
    return l
end
return C
