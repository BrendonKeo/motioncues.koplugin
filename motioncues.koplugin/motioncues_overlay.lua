local F = require("motioncues_filter")
local O = {}
local function round(n) return math.floor(n + 0.5) end
-- Pixel dimensions from actual CRengine page margins, not setting units.
-- Four dots per edge; no marks are drawn over the text area.
function O.layout(w,h,left,right,size,count)
    if type(left) ~= "number" or type(right) ~= "number" then return nil end
    left,right = math.min(math.floor(left),math.floor(w*0.08)),math.min(math.floor(right),math.floor(w*0.08))
    if left < 12 or right < 12 or w < 100 or h < 200 then return nil end
    -- Reserve six pixels for clearance and some horizontal travel. Unlike
    -- v0.1, ordinary margins can accommodate visibly larger circles.
    local radius = math.max(2,math.min(size,math.floor((math.min(left,right)-6)/2)))
    return {w=w,h=h,left=left,right=right,r=radius,count=count,
        x1=math.floor(left/2),x2=w-math.ceil(right/2), y0=round(h*.20),y1=round(h*.78)}
end
function O.points(l,x,y,z,sensitivity)
    if not l then return nil end
    local pts = {}
    -- A depth component spreads/converges the two columns' dot rows.
    -- It provides a cue even when acceleration is largely perpendicular to the screen.
    local gain = sensitivity / 0.23
    local vx = F.clamp(x*gain,-1,1)
    local vy = F.clamp(y*gain,-1,1)*l.h*.025
    local vz = F.clamp(z*gain,-1,1)*l.h*.025
    for side=1,2 do
        local cx = side == 1 and l.x1 or l.x2
        local lo = side == 1 and l.r+1 or l.w-l.right+l.r+1
        local hi = side == 1 and l.left-l.r-2 or l.w-l.r-2
        local dx = vx * math.max(0, math.min(cx-lo,hi-cx))
        for i=1,l.count do
            local f = (i-1)/(l.count-1)
            local cy = l.y0 + f*(l.y1-l.y0)
            pts[#pts+1] = {x=round(F.clamp(cx+dx,lo,hi)),y=round(cy+vy+(f*2-1)*vz),r=l.r}
        end
    end
    return pts
end
function O.same(a,b)
    if a == b then return true end
    if not a or not b or #a ~= #b then return false end
    for i,p in ipairs(a) do
        local q=b[i]
        if p.x~=q.x or p.y~=q.y or p.r~=q.r then return false end
    end
    return true
end
-- Two bounded dirty rectangles that include both previous and next marks.
function O.regions(old,new,w,h)
    local bounds = {}
    for _,p in ipairs(old or {}) do
        local side = p.x < w/2 and 1 or 2
        local b=bounds[side] or {x1=w,y1=h,x2=0,y2=0}
        b.x1=math.min(b.x1,p.x-p.r-2); b.y1=math.min(b.y1,p.y-p.r-2)
        b.x2=math.max(b.x2,p.x+p.r+3); b.y2=math.max(b.y2,p.y+p.r+3)
        bounds[side]=b
    end
    for _,p in ipairs(new or {}) do
        local side = p.x < w/2 and 1 or 2
        local b=bounds[side] or {x1=w,y1=h,x2=0,y2=0}
        b.x1=math.min(b.x1,p.x-p.r-2); b.y1=math.min(b.y1,p.y-p.r-2)
        b.x2=math.max(b.x2,p.x+p.r+3); b.y2=math.max(b.y2,p.y+p.r+3)
        bounds[side]=b
    end
    local result={}
    for _,b in pairs(bounds) do
        local x,y=math.max(0,b.x1),math.max(0,b.y1)
        local width,height=math.min(w,b.x2)-x,math.min(h,b.y2)-y
        if width>0 and height>0 then result[#result+1]={x=x,y=y,w=width,h=height} end
    end
    return result
end
return O
