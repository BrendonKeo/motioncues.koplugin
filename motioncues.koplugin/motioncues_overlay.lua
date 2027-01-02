local F = require("motioncues_filter")
local O = {}
local function round(n) return math.floor(n + 0.5) end
-- Preserve the existing saved slider values, but map them to more
-- legible resting radii in both modes. Dynamic scales around these radii.
local CUE_RADIUS={[3]=6,[5]=10,[7]=14,[12]=20}
-- Pixel dimensions from actual CRengine page margins when constrained.
-- Unconstrained mode opts in to the outer 10% of each screen edge, even
-- if the book has no margins. Dots are still clipped to the screen band.
function O.layout(w,h,left,right,size,count,pattern,keep_in_margins)
    local keep=keep_in_margins~=false
    if w<100 or h<200 then return nil end
    if keep then
        if not F.valid(left,right,0) then return nil end
        left,right=math.min(math.floor(left),math.floor(w*.08)),math.min(math.floor(right),math.floor(w*.08))
    else
        left,right=math.max(12,math.floor(w*.10)),math.max(12,math.floor(w*.10))
    end
    if left<12 or right<12 then return nil end
    local band=math.min(left,right)-1
    -- Leave room for Simple's position buffer and use the same safe resting
    -- radius for Dynamic, including in unequal or constrained margins.
    local radius=math.max(2,math.min(CUE_RADIUS[size] or CUE_RADIUS[5],math.floor((band-5)/2),round(band*.44)))
    local x1,x2=math.floor(left/2),w-math.ceil(right/2)
    if not keep then
        -- Keep quiet dots near the physical edges instead of relocating
        -- them halfway across the wider movement band when toggled off.
        local rest=math.max(radius+1,math.min(math.floor(w*.02),left-radius-2))
        x1,x2=rest,w-1-rest
    end
    return {w=w,h=h,left=left,right=right,r=radius,count=pattern=="dynamic" and 4 or count,
        pattern=pattern=="dynamic" and "dynamic" or "simple",keep_in_margins=keep,
        x1=x1,x2=x2,y0=round(h*.20),y1=round(h*.78)}
end
-- A small Schmitt band keeps quiet sub-pixel jitter from flipping pixels.
local function stableRound(n,old)
    if old and math.abs(n-old)<=0.75 then return old end
    return round(n)
end
function O.sameLayout(a,b)
    if a==b then return true end
    return a and b and a.w==b.w and a.h==b.h and a.left==b.left and a.right==b.right
        and a.r==b.r and a.count==b.count and a.pattern==b.pattern
        and a.keep_in_margins==b.keep_in_margins or false
end
local function simplePoints(l,x,y,z,sensitivity,previous)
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
        local travel=l.keep_in_margins and math.min(cx-lo,hi-cx) or (vx>=0 and hi-cx or cx-lo)
        local dx=vx*math.max(0,travel)
        for i=1,l.count do
            local f = (i-1)/(l.count-1)
            local cy = l.y0 + f*(l.y1-l.y0)
            local old=previous and previous[#pts+1]
            pts[#pts+1] = {
                x=stableRound(F.clamp(cx+dx,lo,hi),old and old.x),
                y=stableRound(cy+vy+(f*2-1)*vz,old and old.y),r=l.r,id=side*100+i*2,
            }
        end
    end
    return pts
end
-- Dynamic is a virtual repeating lattice, not a finite bank of satellites.
-- Integer column/row coordinates extend in both directions indefinitely.
-- Only centers inside the two visible edge bands are enumerated, regardless
-- of how far the field is displaced. Adjacent columns alternate between large
-- aligned rows and smaller, half-row-staggered dots. Each dot's ID is the
-- stable edge + signed column + signed row, independent of motion direction.
local Y_START,Y_STEP=.16,.68/3
function O.dynamicField(l,phase_x,phase_y,spread,energy,previous,quiet)
    local pts,old_by_id={},{}
    if quiet then
        for _,p in ipairs(previous or {}) do if p.id then old_by_id[p.id]=p end end
    end
    -- Use the narrower margin on both edges so identical pixel displacement
    -- and pitch are preserved even when the page has asymmetric margins.
    -- This also guarantees only the resting column is visible at rest.
    local band=math.min(l.left,l.right)-1
    local pitch=band*.64
    local dx=phase_x*band
    local dy=phase_y*l.h
    local depth=spread*l.h
    local height=l.h+2*depth
    local row_pitch=height*Y_STEP
    -- Primary dots are full-sized even at rest. Both sizes grow together.
    local scale=1+.15*energy
    for side=1,2 do
        local edge=side==1 and 0 or l.w-1
        local mirror=side==1 and 1 or -1
        -- Coordinates in each strip are measured inward from its outer edge.
        -- The same signed screen translation moves both lattices together.
        local origin=band*.44+mirror*dx
        local first_col=math.ceil((-0.5-origin)/pitch)
        local last_col=math.floor((band+0.5-origin)/pitch)
        for col=first_col,last_col do
            local u=round(origin+col*pitch)
            local px=edge+mirror*u
            local horizontal_room=math.min(u,band-u)
            if horizontal_room>=2 then
                local small=col%2~=0
                local base_r=math.max(2,round(l.r*(small and .80 or 1)*scale))
                local row_origin=(Y_START+(small and .5 or 0)*Y_STEP)*height+dy-depth
                -- Compute visible row indices directly as well: there is no
                -- hard top/bottom limit or hidden-dot allocation.
                local first_row=math.ceil((-1-row_origin)/row_pitch)
                local last_row=math.floor((l.h+1-row_origin)/row_pitch)
                for row=first_row,last_row do
                    local id=string.format("%d:%d:%d",side,col,row)
                    local old=old_by_id[id]
                    local py=stableRound(row_origin+row*row_pitch,energy>0 and old and old.y)
                    local room=math.min(horizontal_room,py,l.h-1-py)
                    if room>=2 then
                        -- Taper at the clipping boundary, then hide the dot;
                        -- never clamp its center or respawn it elsewhere.
                        pts[#pts+1]={x=px,y=py,r=math.min(base_r,room),id=id,
                            side=side,column=col,row=row}
                    end
                end
            end
        end
    end
    return pts
end
local function dynamicPoints(l,x,y,z,sensitivity,previous,quiet)
    local gain=sensitivity/.23
    local vx,vy,vz=F.clamp(x*gain,-1,1),F.clamp(y*gain,-1,1),F.clamp(z*gain,-1,1)
    local energy=math.max(math.abs(vx),math.abs(vy),math.abs(vz))
    -- The sensor continues to control displacement; this is not autonomous
    -- scrolling. Vertical-dominant samples stay in the resting column, with
    -- depth expanding/converging aligned rows and shared radius scaling.
    local lateral_weight=F.clamp((math.abs(vx)-math.abs(vy))/.20,0,1)
    -- Preserve the previous response through ordinary movement. Strong
    -- lateral input smoothly sweeps through additional virtual columns,
    -- rather than stopping at the old two-column end of the field.
    local strong=F.clamp((math.abs(vx)-.60)/.40,0,1)
    local travel=1.02+1.28*strong*strong
    return O.dynamicField(l,vx*lateral_weight*travel,vy*.21,vz*.025,energy,previous,quiet)
end
function O.points(l,x,y,z,sensitivity,previous,quiet)
    if not l then return nil end
    if l.pattern=="dynamic" then return dynamicPoints(l,x,y,z,sensitivity,previous,quiet) end
    return simplePoints(l,x,y,z,sensitivity,previous)
end
function O.same(a,b)
    if a == b then return true end
    if not a or not b or #a ~= #b then return false end
    for i,p in ipairs(a) do
        local q=b[i]
        if p.x~=q.x or p.y~=q.y or p.r~=q.r or p.id~=q.id then return false end
    end
    return true
end
-- Rectangular controller updates, tightly enclosing only changed marks.
-- Merge overlapping or nearby rectangles when the extra pixels are modest.
-- A request budget avoids flooding the controller with many small updates.
local REQUEST_COST=512 -- heuristic pixel-equivalent cost, not measured energy
local MAX_REGIONS=10
local function area(r) return r.w*r.h end
local function union(a,b)
    local x,y=math.min(a.x,b.x),math.min(a.y,b.y)
    return {x=x,y=y,w=math.max(a.x+a.w,b.x+b.w)-x,h=math.max(a.y+a.h,b.y+b.h)-y}
end
local function overlaps(a,b)
    return a.x<b.x+b.w and b.x<a.x+a.w and a.y<b.y+b.h and b.y<a.y+a.h
end
local function rect(p,w,h)
    if not p then return end
    local x,y=math.max(0,p.x-p.r-2),math.max(0,p.y-p.r-2)
    local x2,y2=math.min(w,p.x+p.r+3),math.min(h,p.y+p.r+3)
    if x2>x and y2>y then return {x=x,y=y,w=x2-x,h=y2-y} end
end
function O.regions(old,new,w,h,budget)
    budget=math.max(2,math.min(MAX_REGIONS,budget or MAX_REGIONS))
    local result={}
    local function add(r) if r then result[#result+1]=r end end
    local function changed(p,q)
        if p and q and p.x==q.x and p.y==q.y and p.r==q.r then return end
        local a,b=rect(p,w,h),rect(q,w,h)
        if a and b then
            local u=union(a,b)
            if overlaps(a,b) or area(u)<=area(a)+area(b)+REQUEST_COST then
                add(u)
            else add(a);add(b) end
        else add(a);add(b) end
    end
    -- Stable identities keep unaffected dots out of the refresh queue when
    -- a dynamic satellite appears or disappears. Erase every removed mark.
    local identified=true
    for _,seq in ipairs({old or {},new or {}}) do
        for _,p in ipairs(seq) do if not p.id then identified=false;break end end
    end
    if identified then
        local by_id={}
        for _,p in ipairs(old or {}) do by_id[p.id]=p end
        for _,q in ipairs(new or {}) do changed(by_id[q.id],q);by_id[q.id]=nil end
        for _,p in ipairs(old or {}) do if by_id[p.id] then changed(p,nil) end end
    elseif old and new and #old==#new then
        for i,p in ipairs(old) do changed(p,new[i]) end
    else
        for _,p in ipairs(old or {}) do changed(p,nil) end
        for _,p in ipairs(new or {}) do changed(nil,p) end
    end
    -- Greedily merge overlaps first, then cheap unions. If over budget merge
    -- the least expensive pair, preferentially on the same screen edge.
    while #result>1 do
        local best_i,best_j,best_cost
        for i=1,#result-1 do
            for j=i+1,#result do
                local a,b=result[i],result[j]
                local width=math.max(a.x+a.w,b.x+b.w)-math.min(a.x,b.x)
                local height=math.max(a.y+a.h,b.y+b.h)-math.min(a.y,b.y)
                local cost=width*height-area(a)-area(b)
                if overlaps(a,b) then cost=cost-1e9 end
                local same_edge=(a.x<w/2)==(b.x<w/2)
                if same_edge and (not best_cost or cost<best_cost) then
                    best_i,best_j,best_cost=i,j,cost
                end
            end
        end
        if not best_i or (#result<=budget and best_cost>REQUEST_COST) then break end
        result[best_i]=union(result[best_i],result[best_j])
        table.remove(result,best_j)
    end
    return result
end
return O
