local F = require("motioncues_filter")
local O = {}
local function round(n) return math.floor(n + 0.5) end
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
    local radius=math.max(2,math.min(size,math.floor((math.min(left,right)-6)/2)))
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
-- Dynamic uses a continuous, sparse field across each book margin, not
-- clusters. Exactly four anchor dots line each edge at zero acceleration.
-- Motion reveals additional, independent dots in the spaces between the
-- anchors and at the ends of the field. Their lanes cross the margin from
-- either boundary, so they can grow, disappear and reappear in either
-- direction. No timer-driven animation or random motion.
local DYNAMIC_ANCHORS={.16,.3866667,.6133333,.84}
-- Interleave widely separated heights; varying activation thresholds make
-- the field fill gradually rather than displaying all extra dots at once.
local DYNAMIC_EXTRA={
    {y=.085,threshold=.28,travel=.90,stagger=-1},
    {y=.2733333,threshold=.10,travel=.85,stagger=1},
    {y=.50,threshold=.18,travel=1.16,stagger=-1},
    {y=.7266667,threshold=.13,travel=.95,stagger=1},
    {y=.915,threshold=.32,travel=1.10,stagger=-1},
}
local function dynamicPoints(l,x,y,z,sensitivity,previous,quiet)
    local pts,old_by_id={},{}
    for _,p in ipairs(previous or {}) do if p.id then old_by_id[p.id]=p end end
    local gain=sensitivity/0.23
    local vx,vy,vz=F.clamp(x*gain,-1,1),F.clamp(y*gain,-1,1),F.clamp(z*gain,-1,1)
    local energy=math.max(math.abs(vx),math.abs(vy),math.abs(vz))
    local vertical=vy*l.h*.025
    local depth=vz*l.h*.025
    -- Predominantly vertical motion has a strict single-column layout.
    -- Blend in horizontal staggering only as lateral/depth motion dominates.
    local horizontal_strength=math.max(math.abs(vx),math.abs(vz)*.55)
    local stagger_weight=F.clamp((horizontal_strength-math.abs(vy))/.20,0,1)

    for side=1,2 do
        local margin=side==1 and l.left or l.right
        local offset=side==1 and 0 or l.w-margin
        local mirror=side==1 and -1 or 1
        local max_r=l.r
        local middle=(margin-1)/2
        local lo,hi=max_r+1,margin-max_r-2
        local anchor=l.keep_in_margins and middle or ((side==1 and l.x1 or l.x2)-offset)
        local horizontal=F.clamp(vx+mirror*vz*.45,-1,1)
        local travel=l.keep_in_margins and (hi-lo)/2 or (horizontal>=0 and hi-anchor or anchor-lo)
        local common_x=F.clamp(anchor+horizontal*math.max(0,travel)*(1-.25*stagger_weight),lo,hi)
        local aligned_x=round(common_x)
        local function positionY(f,r,old)
            local ny=f*l.h+vertical+(f*2-1)*depth
            return F.clamp(stableRound(ny,quiet and energy>0 and old and old.y),r+1,l.h-r-2)
        end
        local function radius(target,limit,old)
            return F.clamp(stableRound(target,energy>0 and old and old.r),2,limit)
        end
        for i,f in ipairs(DYNAMIC_ANCHORS) do
            local id=side*100+i
            local old=old_by_id[id]
            local r=radius(max_r*(.80+.20*energy),max_r,old)
            -- Alternate horizontal offsets for left/right acceleration.
            -- For up/down, every dot uses exactly the same integer x.
            local row_sign=(i+side)%2==0 and 1 or -1
            local scatter=row_sign*math.min(margin*.15,math.max(0,(hi-lo)/3))*stagger_weight*energy
            local nx=F.clamp(common_x+scatter,lo,hi)
            local px=stagger_weight==0 and aligned_x or F.clamp(stableRound(nx,quiet and energy>0 and old and old.x-offset),lo,hi)
            pts[#pts+1]={x=offset+px,y=positionY(f,r,old),r=r,id=id}
        end

        for i,slot in ipairs(DYNAMIC_EXTRA) do
            -- Each location can be entered from either boundary. Different
            -- IDs for the two directions make reversals erase old positions.
            local positive_id=side*100+10+i*2
            local negative_id=positive_id+1
            local past_positive=old_by_id[positive_id]
            local past_negative=old_by_id[negative_id]
            local projection=vx+mirror*vz*.55+slot.stagger*vy*.22*stagger_weight
            -- If components nearly cancel, retain the last direction or
            -- let alternate slots enter from opposite sides.
            local direction
            if projection>.035 then direction=1
            elseif projection<-.035 then direction=-1
            elseif past_positive then direction=1
            elseif past_negative then direction=-1
            else direction=slot.stagger*mirror end
            local id=direction==1 and positive_id or negative_id
            local old=old_by_id[id]
            -- Absolute zero and low-level sensor noise never show extra dots.
            -- As intensity rises, motion advances the dot across the margin.
            if energy>=.08 then
                local threshold=slot.threshold
                local progress=(energy-threshold)/(1-threshold)*slot.travel
                local crossing_x=middle+direction*(progress-.5)*(margin-1)
                local nx=common_x+(crossing_x-common_x)*stagger_weight
                local available=math.min(nx-1,margin-2-nx)
                -- In vertical motion, density still follows intensity, but
                -- dots emerge in the gaps without moving into other lanes.
                local in_phase=progress>=(old and -.02 or .015) and progress<=(old and 1.02 or .985)
                if in_phase and available>=(old and 1.75 or 2.5) then
                    local px=stagger_weight==0 and aligned_x or stableRound(nx,quiet and old and old.x-offset)
                    local room=math.min(px-1,margin-2-px)
                    if room>=2 then
                        -- Grow from the entering boundary; shrink and erase
                        -- on approach to either boundary. All radii are integers.
                        local limit=math.min(max_r,room)
                        local taper=F.clamp((available-1.5)/(margin*.24),0,1)
                        local target=math.max(2,max_r*(.75+.25*energy)*(.45+.55*taper))
                        local r=radius(target,limit,old)
                        pts[#pts+1]={x=offset+px,y=positionY(slot.y,r,old),r=r,id=id}
                    end
                end
            end
        end
    end
    return pts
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
