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
eq(extra.r,12,"extra large shrinks to fit 30px margins")
eq(O.layout(1072,1448,45,45,7,4).r,14,"large radius uses the new shared size")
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
local regions=O.regions(p,q,1072,1448);check(#regions>=1 and #regions<=10)
for _,r in ipairs(regions) do check(r.w<40 and r.h<1448 and r.x+r.w<=1072,"dirty rectangles") end
-- Every changed old/new circle must be covered; unchanged marks need no request.
local function contains(r,d,w,h)
    return r.x<=math.max(0,d.x-d.r-2) and r.y<=math.max(0,d.y-d.r-2)
       and r.x+r.w>=math.min(w,d.x+d.r+3) and r.y+r.h>=math.min(h,d.y+d.r+3)
end
local function covered(rs,d,w,h)
    for _,r in ipairs(rs) do if contains(r,d,w,h) then return true end end
    return false
end
local function areaSum(rs)
    local n=0
    for _,r in ipairs(rs) do n=n+r.w*r.h end
    return n
end
local function stripArea(a,b,w,h)
    local bounds={}
    for _,seq in ipairs({a or {},b or {}}) do
        for _,d in ipairs(seq) do
            local k=d.x<w/2 and 1 or 2
            local r=bounds[k] or {x1=w,y1=h,x2=0,y2=0}
            r.x1=math.min(r.x1,d.x-d.r-2);r.y1=math.min(r.y1,d.y-d.r-2)
            r.x2=math.max(r.x2,d.x+d.r+3);r.y2=math.max(r.y2,d.y+d.r+3)
            bounds[k]=r
        end
    end
    local area=0
    for _,r in pairs(bounds) do
        area=area+(math.min(w,r.x2)-math.max(0,r.x1))*(math.min(h,r.y2)-math.max(0,r.y1))
    end
    return area
end
eq(#O.regions(p,p,1072,1448),0,"no refresh if every dot unchanged")
local shifted=O.points(l,0,0,0,1)
shifted[1].y=shifted[1].y+1
local single=O.regions(p,shifted,1072,1448)
eq(#single,1,"only one changed dot")
check(covered(single,p[1],1072,1448) and covered(single,shifted[1],1072,1448))
check(areaSum(single)<stripArea(p,shifted,1072,1448)*.05,"single dot uses much less area")
for _,dim in ipairs({{1072,1448},{1264,1680},{1448,1072},{1680,1264}}) do
    local w,h=dim[1],dim[2]
    for _,n in ipairs({3,4,5}) do
        for _,size in ipairs({3,5,7,12}) do
            local layout=O.layout(w,h,45,45,size,n)
            local a=O.points(layout,-1,-1,-1,1)
            local b=O.points(layout,1,1,1,1)
            for _,pair in ipairs({{a,b},{a,nil},{nil,b},{a,O.points(O.layout(w,h,45,45,size,n==5 and 3 or 5),0,0,0,1)}}) do
                local budget=size==12 and 2 or (size==7 and 4 or 10)
                local rs=O.regions(pair[1],pair[2],w,h,budget)
                check(#rs<=budget,"refresh region budget")
                for _,r in ipairs(rs) do
                    check(r.x>=0 and r.y>=0 and r.x+r.w<=w and r.y+r.h<=h and r.w>0 and r.h>0,"region bounds")
                    check(r.x+r.w<w/2 or r.x>w/2,"no crossing text")
                end
                -- All marks move for these transitions, except for possible
                -- exact index matches on count changes (which are covered too).
                for _,seq in ipairs({pair[1] or {},pair[2] or {}}) do
                    for _,d in ipairs(seq) do check(covered(rs,d,w,h),"covers old/new mark") end
                end
            end
        end
    end
end
local small=O.points(l,0,0,0,1)
local jitter=.6/(l.h*.025/0.23)
local without=O.points(l,0,jitter,0,1)
local with=O.points(l,0,jitter,0,1,small)
check(small[1].y~=without[1].y,"rounding changes pixel")
eq(small[1].y,with[1].y,"quiet hysteresis suppresses subpixel oscillation")
check(not O.same(small,O.points(l,0,jitter*3,0,1,small)),"real displacement escapes band")
-- Infinite lattice: four stationary dots per edge, repeating lanes on
-- both sides of the original column, stable IDs and common displacement.
local dl=O.layout(1264,1680,45,45,7,4,"dynamic")
local still=O.points(dl,0,0,0,1)
local full=O.points(dl,.23,0,0,1,still)
local reverse=O.points(dl,-.23,0,0,1,full)
local medium=O.points(dl,.23*.34,0,0,1,still)
eq(#still,8,"exactly four per edge at rest")
check(#medium>8,"moderate lateral movement reveals staggered dots")
check(not O.same(still,full),"dynamic movement changes geometry")
check(O.same(still,O.points(dl,0,0,0,1,still,true)),"rest has no artificial animation")
check(O.same(still,O.points(dl,0,0,0,1,full,true)),"return to quiet grid, erase all additional dots")
eq(#O.regions(still,still,1264,1680,4),0)
local function laneMap(seq)
    local m={}
    for _,d in ipairs(seq or {}) do m[d.id]=d end
    return m
end
local radii=laneMap(still)
local resized=false
for _,d in ipairs(O.points(dl,0,.23,0,1,still)) do
    if radii[d.id] and radii[d.id].r<d.r then resized=true end
end
check(resized,"aligned dots resize together")
-- Size synchrony: all fully visible marks of a size share one radius,
-- and the smaller column uses the same motion-dependent multiplier.
local roomy=O.layout(1264,1680,nil,nil,12,4,"dynamic",false)
local cue_radius={[3]=6,[5]=10,[7]=14,[12]=20}
-- All four presets have matching, more legible resting radii in both modes.
-- Configuration values remain unchanged, and Simple has a fixed radius.
for _,size in ipairs({3,5,7,12}) do
    for _,keep in ipairs({true,false}) do
        local dynamic=O.layout(1264,1680,80,80,size,4,"dynamic",keep)
        local simple=O.layout(1264,1680,80,80,size,4,"simple",keep)
        eq(dynamic.r,cue_radius[size],"Dynamic resting radius matches preset")
        eq(simple.r,cue_radius[size],"Simple uses the same resting radius")
        for _,d in ipairs(O.points(simple,.15,.1,0,1)) do eq(d.r,cue_radius[size],"Simple size stays fixed during movement") end
        local points=O.points(dynamic,0,0,0,1)
        eq(#points,8,"larger sizing preserves four dots per edge at rest")
        for _,d in ipairs(points) do eq(d.r,cue_radius[size],"primary resting radius is not reduced") end
    end
end
for _,margin in ipairs({12,19,30,45}) do
    for _,preset in ipairs({3,5,7,12}) do
        local dyn=O.layout(1264,1680,margin,80,preset,4,"dynamic",true)
        local sim=O.layout(1264,1680,margin,80,preset,4,"simple",true)
        eq(dyn.r,sim.r,"both modes use the same constrained radius")
        for _,d in ipairs(O.points(dyn,0,0,0,1)) do eq(d.r,sim.r,"both modes appear the same size at rest") end
    end
end
for _,v in ipairs({.34,.40,.50,.75,.90,1}) do
    local dots=O.points(roomy,.23*v,0,0,1)
    for _,d in ipairs(dots) do
        local base=math.max(2,math.floor(roomy.r*(d.column%2~=0 and .80 or 1)*(1+.15*v)+.5))
        local lo=d.side==1 and 0 or roomy.w-roomy.right
        local hi=d.side==1 and roomy.left-1 or roomy.w-1
        eq(d.r,math.min(base,d.x-lo,hi-d.x,d.y,roomy.h-1-d.y),"shared scale plus boundary taper")
    end
end

for _,margin in ipairs({12,20,30,45,80,126}) do
    local lay=O.layout(1264,1680,margin,margin,5,5,"dynamic",margin~=126)
    eq(lay.count,4,"Simple dot count ignored in Dynamic")
    local rest=O.points(lay,0,0,0,1)
    eq(#rest,8)
    for _,direction in ipairs({1,-1}) do
        local previous=rest
        local frames={[0]=rest}
        local entered={{},{}}
        for i=1,400 do
            local dots=O.points(lay,direction*.23*i/400,0,0,1,previous)
            frames[i]=dots
            local prior=laneMap(previous)
            local first_delta=nil
            local counts={0,0}
            local band=math.min(lay.left,lay.right)-1
            for _,d in ipairs(dots) do
                local side,column=d.side,d.column
                counts[side]=counts[side]+1
                if prior[d.id] then
                    local delta=d.x-prior[d.id].x
                    check(direction*delta>=0,"all existing dots follow the same signed motion")
                    eq(d.y,prior[d.id].y,"horizontal movement keeps staggered row heights")
                    if first_delta then check(math.abs(delta-first_delta)<=1,"both sizes and both edges move together")
                    else first_delta=delta end
                else
                    -- A new column must come through the leading boundary
                    -- of its own strip. The inner-facing side is a real
                    -- continuation of the same field, not a new spawn.
                    local inward=side==1 and d.x or lay.w-1-d.x
                    local outer=(direction==1 and side==1) or (direction==-1 and side==2)
                    local distance=outer and inward or band-inward
                    check(distance<=d.r+3,"entering column comes through the correct boundary")
                    entered[side][column]=true
                end
            end
            check(counts[1]>=4 and counts[2]>=4,"neither edge loses its visual cues")
            check(#dots<=22,"only visible field dots allocated")
            previous=dots
        end
        local a,b=direction==1 and -1 or 1,direction==1 and 1 or -1
        for k=1,4 do
            check(entered[1][a*k],"left edge sees successive repeating columns beyond the old limit")
            check(entered[2][b*k],"right edge sees successive repeating columns beyond the old limit")
        end
        for i=399,0,-1 do
            local dots=O.points(lay,direction*.23*i/400,0,0,1,previous)
            check(O.same(dots,frames[i]),"reversal retraces the same coordinates, sizes and identities")
            previous=dots
        end
        check(O.same(rest,previous),"reversing to zero restores quiet pattern")
    end
end
-- Explicitly sweep hundreds of columns beyond either end of the original
-- finite field, as well as virtual top/bottom rows. Memory and dot counts
-- remain bounded; a far-away column keeps its identity on re-entry.
for _,margin in ipairs({12,45,126}) do
    local lay=O.layout(1264,1680,margin,margin,5,4,"dynamic",margin~=126)
    for _,sign in ipairs({-1,1}) do
        local last=nil
        for i=0,1600 do
            local phase=sign*i*.16
            local dots=O.dynamicField(lay,phase,0,0,1)
            local counts={0,0}
            local seen={}
            for _,d in ipairs(dots) do
                counts[d.side]=counts[d.side]+1
                check(not seen[d.id],"virtual identities remain unique");seen[d.id]=true
                check(d.y-d.r>=0 and d.y+d.r<lay.h,"virtual dot y bounds")
                if d.side==1 then check(d.x-d.r>=0 and d.x+d.r<lay.left,"virtual dot left bounds")
                else check(d.x-d.r>=lay.w-lay.right and d.x+d.r<lay.w,"virtual dot right bounds") end
            end
            check(counts[1]>=4 and counts[2]>=4 and #dots<=22,"virtual lattice never runs out of dots")
            if i==1600 then
                local far=false
                for _,d in ipairs(dots) do if math.abs(d.column)>=399 then far=true end end
                check(far,"reached distant virtual column without allocating preceding columns")
                last=dots
            end
        end
        check(O.same(last,O.dynamicField(lay,sign*1600*.16,0,0,1)),"same far-away phase returns identical field")
        local vertical=O.dynamicField(lay,0,sign*100,0,1)
        check(#vertical>=8 and #vertical<=10,"unbounded vertical field remains aligned")
        for _,d in ipairs(vertical) do eq(d.column,0,"far vertical displacement never staggers") end
    end
end
-- Rotating a sensor can cycle its x/y acceleration components through
-- repeated signs. Test many consecutive direction changes at the actual
-- normalized sensor limits, not just the pure-axis points.
for _,keep in ipairs({true,false}) do
    local rotation_layout=O.layout(1264,1680,45,45,5,4,"dynamic",keep)
    for i=0,1440 do
        local phase=i*math.pi/36
        local dots=O.points(rotation_layout,.23*math.sin(phase),.23*math.cos(phase),.05*math.sin(phase*2),1)
        local counts={0,0}
        for _,d in ipairs(dots) do counts[d.side]=counts[d.side]+1 end
        check(counts[1]>=4 and counts[2]>=4,"both edges stay populated through repeated rotation-like sensor vectors")
    end
end
-- A count change must not repaint unrelated dots. Check both appearance
-- and removal with identical geometry for the surviving identities.
local only_one={{id=102,x=12,y=100,r=3}}
local added={{id=102,x=12,y=100,r=3},{id=103,x=22,y=120,r=2}}
local addrs=O.regions(only_one,added,1264,1680,4)
eq(#addrs,1);check(covered(addrs,added[2],1264,1680))
check(not covered(addrs,added[1],1264,1680),"unchanged primary not dirtied by satellite")
local erasers=O.regions(added,only_one,1264,1680,4)
eq(#erasers,1);check(covered(erasers,added[2],1264,1680),"disappearing satellite erased")
local function idmap(seq)
    local m={}
    for _,d in ipairs(seq or {}) do check(not m[d.id],"unique dot ID");m[d.id]=d end
    return m
end
local function changeCoverage(a,b,w,h)
    local aa,bb=idmap(a),idmap(b)
    local rs=O.regions(a,b,w,h,4)
    check(#rs<=4,"dynamic obeys region budget")
    for _,r in ipairs(rs) do
        check(r.w>0 and r.h>0 and r.x>=0 and r.y>=0 and r.x+r.w<=w and r.y+r.h<=h,"region clipped")
        check(r.x+r.w<w/2 or r.x>w/2,"region stays at edge")
    end
    for _,pair in ipairs({{aa,bb},{bb,aa}}) do
        for id,d in pairs(pair[1]) do
            local e=pair[2][id]
            if not e or d.x~=e.x or d.y~=e.y or d.r~=e.r then
                check(covered(rs,d,w,h),"covers changed, created or removed dot")
            end
        end
    end
end
-- Size changes cover erasure and redraw in either mode, including the
-- largest preset and narrow margin caps.
for _,pattern in ipairs({"simple","dynamic"}) do
    for _,keep in ipairs({true,false}) do
        local prev=nil
        for _,preset in ipairs({3,5,7,12,3}) do
            local lay=O.layout(1264,1680,30,45,preset,4,pattern,keep)
            local dots=O.points(lay,.23*.34,0,0,1)
            changeCoverage(prev,dots,1264,1680)
            prev=dots
        end
        changeCoverage(prev,nil,1264,1680)
    end
end
for _,dim in ipairs({{1072,1448},{1264,1680},{1448,1072},{1680,1264}}) do
    local w,h=dim[1],dim[2]
    for _,margins in ipairs({{12,12},{19,45},{20,20},{30,30},{45,30},{80,80}}) do
        for _,size in ipairs({3,5,7,12}) do
            for _,n in ipairs({3,4,5}) do
                local layout=O.layout(w,h,margins[1],margins[2],size,n,"dynamic")
                local previous
                for _,motion in ipairs({{0,0,0},{1,0,0},{0,-1,.4},{-1,1,-1},{.02,.01,.03},{0,0,0}}) do
                    local dots=O.points(layout,motion[1],motion[2],motion[3],1.6,previous)
                    check(#dots>0 and #dots<=22,"bounded field count")
                    local counts={0,0}
                    for _,d in ipairs(dots) do counts[d.side]=counts[d.side]+1 end
                    check(counts[1]>=4 and counts[2]>=4,"both strips stay populated")
                    if motion[1]==0 and motion[2]==0 and motion[3]==0 then eq(#dots,8,"four per edge regardless of saved Simple count") end
                    for i,d in ipairs(dots) do
                        for j=i+1,#dots do
                            local other=dots[j]
                            if d.side==other.side and math.abs(d.y-other.y)<h*.055 then
                                -- The two outer large lanes have matching row
                                -- heights by design; they are separated by two
                                -- full column pitches, never a close cluster.
                                check(math.abs(d.x-other.x)>=1.28*(math.min(layout.left,layout.right)-1)-2,"same-row marks are separated by two lane pitches")
                            end
                        end
                    end
                    for _,d in ipairs(dots) do
                        check(d.r>=2 and d.r<=math.floor(layout.r*1.15+.5) and d.r==math.floor(d.r),"quantized radius")
                        check(d.x==math.floor(d.x) and d.y==math.floor(d.y),"integer pixel coords")
                        check(d.y-d.r>=0 and d.y+d.r<h,"vertical clipping")
                        if d.side==1 then
                            check(d.x-d.r>=0 and d.x+d.r<margins[1],"dynamic stays in left margin")
                        else
                            check(d.x-d.r>=w-margins[2] and d.x+d.r<w,"dynamic stays in right margin")
                        end
                    end
                    changeCoverage(previous,dots,w,h)
                    previous=dots
                end
                changeCoverage(previous,nil,w,h)
            end
        end
    end
end
-- Check actual direction changes, including all entering/erased lanes.
changeCoverage(still,full,1264,1680)
changeCoverage(full,reverse,1264,1680)
changeCoverage(reverse,still,1264,1680)
-- Changing pattern must also erase removed lattice marks.
changeCoverage(full,O.points(O.layout(1264,1680,45,45,7,4,"simple"),0,0,0,1),1264,1680)
check(not O.sameLayout(dl,O.layout(1264,1680,45,45,7,4,"simple")),"pattern invalidates cached layout")
-- Keep in Margins defaults on; explicit off works even without margins.
-- Both pattern engines must remain inside the physical display edge bands.
for _,dim in ipairs({{1072,1448},{1264,1680},{1448,1072},{1680,1264}}) do
    local w,h=dim[1],dim[2]
    for _,pattern in ipairs({"simple","dynamic"}) do
        eq(O.layout(w,h,0,0,5,4,pattern),nil,"constrained mode still requires usable margins")
        for _,size in ipairs({3,5,7,12}) do
            local constrained=O.layout(w,h,30,30,size,4,pattern,true)
            local unlocked=O.layout(w,h,nil,nil,size,4,pattern,false)
            check(not unlocked.keep_in_margins)
            eq(unlocked.left,math.floor(w*.10))
            eq(unlocked.right,math.floor(w*.10))
            eq(unlocked.r,cue_radius[size],"unlocked dots need no shrinkage for narrow book margins")
            check(not O.sameLayout(constrained,unlocked),"toggle invalidates cached geometry")
            local outside=false
            local prior=O.points(constrained,0,0,0,1)
            for _,motion in ipairs({{0,0,0},{1,0,0},{-1,0,0},{0,1,0},{0,-1,0},{.75,-1,.5}}) do
                local dots=O.points(unlocked,motion[1],motion[2],motion[3],1.6,prior)
                for _,d in ipairs(dots) do
                    check(d.y-d.r>=0 and d.y+d.r<h,"unlocked vertical bounds")
                    if d.x<w/2 then
                        check(d.x-d.r>=0 and d.x+d.r<unlocked.left,"unlocked left edge bounds")
                        if d.x+d.r>=30 then outside=true end
                    else
                        check(d.x-d.r>=w-unlocked.right and d.x+d.r<w,"unlocked right edge bounds")
                        if d.x-d.r<w-30 then outside=true end
                    end
                end
                changeCoverage(prior,dots,w,h)
                prior=dots
            end
            check(outside,"unlocked mode can cross former book margin")
            changeCoverage(prior,O.points(constrained,0,0,0,1),w,h)
        end
    end
    for _,keep in ipairs({true,false}) do
        local layout=O.layout(w,h,45,45,5,4,"dynamic",keep)
        local function columns(dots)
            local sets={{},{}}
            for _,d in ipairs(dots) do sets[d.side][d.x]=true end
            local n={0,0}
            for side=1,2 do for _ in pairs(sets[side]) do n[side]=n[side]+1 end end
            return n
        end
        local right=O.points(layout,.23*.34,0,0,1)
        local left=O.points(layout,-.23*.34,0,0,1,right)
        local rn,ln=columns(right),columns(left)
        eq(rn[1],2,"rightward field enters on the left")
        eq(rn[2],2,"rightward field also enters at the inner-facing right edge")
        eq(ln[2],2,"leftward field enters on the right")
        eq(ln[1],2,"leftward field also enters at the inner-facing left edge")
        local function spacing(dots,side)
            local xx={}
            for _,d in ipairs(dots) do if d.side==side then xx[d.x]=true end end
            local a={}; for x in pairs(xx) do a[#a+1]=x end;table.sort(a);return a[2]-a[1]
        end
        if not keep then
            local small=O.layout(w,h,45,45,5,4,"dynamic",true)
            check(spacing(right,1)>spacing(O.points(small,.23*.34,0,0,1),1),"unlocked margin increases lateral spacing")
        end
        -- On pure vertical motion, top and bottom reserve dots travel in the
        -- same single column. Their signed identities return on reversal.
        local initial=O.points(layout,0,0,0,1)
        for _,sign in ipairs({1,-1}) do
            local prev=initial
            local frames={[0]=initial}
            local entered=false
            for v=1,100 do
                local dots=O.points(layout,0,.23*sign*v/100,0,1,prev)
                local n=columns(dots)
                eq(n[1],1,"vertical motion exactly aligns left column")
                eq(n[2],1,"vertical motion exactly aligns right column")
                local prior=laneMap(prev)
                for _,d in ipairs(dots) do
                    eq(d.column,0,"no staggered columns enter on vertical movement")
                    if not prior[d.id] then
                        check(sign==1 and d.y<=d.r+4 or sign==-1 and layout.h-1-d.y<=d.r+4,"new vertical dot enters from leading boundary")
                        entered=true
                    else
                        check(sign*(d.y-prior[d.id].y)>=0,"all vertical dots move together")
                    end
                end
                changeCoverage(prev,dots,w,h)
                frames[v]=dots;prev=dots
            end
            check(entered,"hidden vertical reserve enters")
            for v=99,0,-1 do
                local dots=O.points(layout,0,.23*sign*v/100,0,1,prev)
                check(O.same(dots,frames[v]),"vertical reversal retraces the field")
                prev=dots
            end
        end
        for _,vector in ipairs({{.05,.23*.8,.02},{-.05,-.23*.8,-.02},{0,0,.23}}) do
            local dots=O.points(layout,vector[1],vector[2],vector[3],1)
            local n=columns(dots)
            eq(n[1],1,"vertical-dominant and depth motion align left")
            eq(n[2],1,"vertical-dominant and depth motion align right")
        end
    end
end
local Power=require("motioncues_power")
local power=Power.new()
for i=0,99 do power:observe(i*.05,0,0,1024,{scale=1024,base={0,0,1024}}) end
eq(power:interval(),.1,"quiet polling")
power:observe(5,100,0,1024,{scale=1024,base={0,0,1024}})
eq(power:interval(),.05,"raw motion wakes active polling")
power:reset();eq(power:interval(),.05)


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
            if bb.texts then bb.texts[self.text]={x=x,y=y,w=d.w,h=d.h} end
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
local margins=45
local layout_reads=0
reader.document={getPageMargins=function()layout_reads=layout_reads+1;return {left=margins,right=margins} end}
reader.view={view_modules={},registerViewModule=function(self,n,v)self.view_modules[n]=v end}
reader.menu={registerToMainMenu=function()end}
local old_find,old_read=S.findLocal,S.readLocal
S.findLocal=function()return "/mock" end
local native_reads=0
local native_x=10
local native_fail=false
S.readLocal=function()native_reads=native_reads+1;if native_fail then return nil end;return native_x,30,1024 end
local wifi_on,wifi_connected,wifi_prompts,wifi_checks=true,true,0,0
local network={}
function network:isWifiOn() return wifi_on end
function network:isConnected() wifi_checks=wifi_checks+1;return wifi_connected end
function network:promptWifiOn() wifi_prompts=wifi_prompts+1 end
package.preload["ui/network/manager"]=function()return network end
local Plugin=dofile("motioncues.koplugin/main.lua")
Plugin.path="motioncues.koplugin" -- matches the class path supplied by PluginLoader
local plugin=Plugin:new{ui=reader}
eq(plugin.version,"0.6.1","final release version")
eq(dofile("motioncues.koplugin/_meta.lua").version,plugin.version,"metadata matches popup version")
eq(plugin.config.source,"local")
local items={};plugin:addToMainMenu(items);check(items.motioncues~=nil)
eq(items.motioncues.sorting_hint,"tools","wrench menu")
eq(items.motioncues.text,"Motion Cues")
eq(items.motioncues.sub_item_table,nil,"wrench opens direct popup")
eq(plugin.config.fps,4,"default refresh")
eq(plugin.config.pattern,"dynamic","default cue pattern")
eq(plugin.config.keep_in_margins,true,"margin containment defaults on")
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
local function checkHeader(pop,heading,margin_hint)
    canvas.texts={}
    pop:paintTo(canvas,0,0)
    local lay=pop.layout_data
    local version=assert(canvas.texts["v0.6.1"],"version painted")
    local title=assert(canvas.texts[heading],"title painted")
    eq(title.x,lay.header_title.x,"title left aligned")
    eq(version.x+version.w,lay.version.x+lay.version.w,"version right aligned")
    check(title.x+title.w<=version.x,"title and version do not overlap")
    check(version.y>=lay.panel.y and version.y+version.h<=lay.panel.y+lay.panel.h,"version inside panel")
    local note=canvas.texts["Off recommended • Dots may cover text"]
    if margin_hint then
        check(note~=nil,"margin recommendation painted")
        check(note.y>=lay.margin_note.y and note.y+note.h<=lay.sliders[1].region.y,"hint fits before refresh controls")
    else
        eq(note,nil,"quick settings hint absent from subpage")
    end
    canvas.texts=nil
end
checkHeader(popup,"Motion Cues",true)
local controls=require("motioncues_controls")
local l=popup.layout_data
check(l.dynamic.x<l.simple.x,"Dynamic appears on left")
tap(l.margins);eq(plugin.config.keep_in_margins,false);eq(saved.motioncues_v1.keep_in_margins,false)
checkHeader(popup,"Motion Cues",true)
tap(l.simple);eq(plugin.config.keep_in_margins,false,"shared override when switching to Simple")
tap(l.dynamic);eq(plugin.config.keep_in_margins,false,"shared override when switching to Dynamic")
tap(l.margins);eq(plugin.config.keep_in_margins,true);eq(saved.motioncues_v1.keep_in_margins,true)
eq(plugin:_setKeepInMargins("off"),false,"reject invalid toggle value")
tap(l.simple);eq(plugin.config.pattern,"simple");eq(saved.motioncues_v1.pattern,"simple")
tap(l.dynamic);eq(plugin.config.pattern,"dynamic");eq(saved.motioncues_v1.pattern,"dynamic")
plugin:_setAdvanced("count",5,false)
tap(l.advanced)
local advanced_names={}
for _,row in ipairs(popup.page.buttons) do
    for _,b in ipairs(row) do advanced_names[b.text]=true end
end
check(not advanced_names["Rows per edge"] and not advanced_names["Dots per edge"] and not advanced_names["Clusters per edge"],"Dynamic has no count or cluster setting")
check(advanced_names["Refresh mode"],"Dynamic retains refresh mode")
for name in pairs(advanced_names) do check(not name:find("Simulated movement",1,true),"simulation setting is absent") end
eq(plugin._preview,nil,"simulation runtime entry point removed")
checkHeader(popup,popup.page.title,false)
plugin:_closeAdvanced()
tap(l.simple);eq(plugin.config.count,5,"Simple count survives Dynamic")
tap(l.advanced)
local found=false
for _,row in ipairs(popup.page.buttons) do for _,b in ipairs(row) do if b.text=="Dots per edge" then found=true end end end
check(found,"Simple still has dot count control")
plugin:_closeAdvanced()
plugin:_setAdvanced("count",4,false)
tap(l.dynamic)
popup:paintTo(canvas,0,0)
eq(plugin:_setPattern("unknown"),false,"invalid pattern rejected")
-- Run original regression sequence with the unchanged Simple pattern.
tap(l.simple);eq(plugin.config.pattern,"simple")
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
step(40);check(plugin.points~=nil,"native sensor draws")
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

-- Feed changing mock accelerometer samples through the actual production
-- sensor/filter/scheduler path, not an on-device test-mode source.
local draws=0
local orig_tick=plugin._tick
plugin._tick=function(self)
    local before=self.last_draw
    orig_tick(self)
    if self.last_draw and self.last_draw~=before then draws=draws+1 end
end
local orig_read=S.readLocal
S.readLocal=function(...)
    native_reads=native_reads+1
    return 10+200*math.sin(clock*2.1),30+120*math.sin(clock*1.3),1024
end
advance(1)
for _,fps in ipairs({2,4,6,8,10,12,15,20}) do
    plugin:_setQuickValue("fps",fps)
    eq(plugin.config.fps,fps)
    plugin.last_draw=nil;draws=0
    advance(2)
    check(draws>=fps*2-2 and draws<=fps*2+1,"unexpected scheduling at "..fps.." Hz: "..draws)
end
S.readLocal=orig_read
plugin._tick=orig_tick
plugin:_setQuickValue("size",12);eq(plugin.config.size,12)
plugin:onSuspend();eq(standby,0);check(plugin.enabled)
plugin:onResume();eq(standby,1);advance(2);check(plugin.points~=nil)
local native_before=native_reads
advance(2);check(plugin.points~=nil);check(native_reads-native_before<=41,"native sampling stays near 20 Hz")
enable.callback();eq(standby,0);eq(plugin.points,nil);eq(scheduled,nil)
plugin:onCloseDocument();plugin:onCloseWidget();eq(standby,0);eq(reader.view.view_modules.motioncues,nil)
-- Clara chooses phone mode, network session starts without native sensor.
device.model="Kobo_spaColour"
local clara=Plugin:new{ui=reader}
eq(clara.config.source,"phone")
eq(clara.config.pattern,"simple","pattern stored across books and device mock")
clara:_setPattern("dynamic")
clara:_toggle();eq(clara.enabled,true);eq(clara.running,false);eq(standby,0)
clara.config.address="http://172.20.10.1"
clara:save();clara:_restart();eq(standby,1);check(clara.phone~=nil)
for i=1,55 do response_doc=snapshot(i*.05,true);step(1) end
check(clara.points~=nil and #clara.points==8,"stationary phone displays four per edge")
for i=56,75 do response_doc=snapshot(i*.05,true);response_doc.buffer.accX.buffer={3.0};step(1) end
check(clara.points~=nil and not O.same(clara.points,O.points(clara.layout,0,0,0,clara.config.gain)),"moving phone produces responsive cues")
local connection=clara.phone;local calibration=clara.filter.scale
clara:_setPattern("simple");advance(.3)
eq(clara.phone,connection,"mode switch keeps phone transport")
check(clara.filter.scale~=nil and calibration~=nil,"mode switch retains calibration")
eq(#clara.points,8,"phone supports Simple too")
clara:onCloseDocument();eq(standby,0);eq(scheduled,nil)
-- Native Wi-Fi prompt and no network transport or standby lock while offline.
device.model="Kobo_monza"
saved.motioncues_v1={enabled=false,source="local",address="http://172.20.10.1",fps=4}
wifi_on,wifi_connected=false,false
local wifi_test=Plugin:new{ui=reader}
local function chooseSource(name)
    wifi_test:onShowMotionKues()
    wifi_test:_showAdvanced()
    button(wifi_test.popup.page,"Motion source").callback()
    button(wifi_test.popup.page,name).callback()
end
local prompt_count=wifi_prompts
chooseSource("Phone (phyphox)")
eq(wifi_prompts,prompt_count+1,"selecting phone prompts through KOReader")
eq(wifi_test.config.source,"phone")
eq(wifi_test.config.address,"http://172.20.10.1","keeps saved address")
wifi_test.popup:onClose()
local opened_sockets=tcp_open
wifi_test:_toggle()
check(wifi_test.running and wifi_test.waiting_wifi,"phone waits for Wi-Fi")
eq(standby,0,"disconnected phone does not hold standby")
advance(3)
eq(tcp_open,opened_sockets,"no socket attempts while Wi-Fi is off")
eq(wifi_prompts,prompt_count+1,"no repeated prompts after decline")
-- Wi-Fi enabled but not yet connected: still no socket attempts.
wifi_on=true
chooseSource("Phone (phyphox)")
eq(wifi_prompts,prompt_count+1,"radio already on: no redundant native enable prompt")
wifi_test.popup:onClose()
advance(2)
eq(tcp_open,opened_sockets)
eq(standby,0)
wifi_connected=true
for i=1,90 do response_doc=snapshot(200+i*.05,true);step(1) end
check(wifi_test.points~=nil and not wifi_test.waiting_wifi,"connected phone resumes with saved address")
eq(standby,1)
chooseSource("Phone (phyphox)")
eq(wifi_prompts,prompt_count+1,"no prompt while Wi-Fi connected")
wifi_test.popup:onClose()
wifi_on,wifi_connected=false,false
advance(1.5)
eq(wifi_test.points,nil);eq(standby,0)
check(wifi_test.waiting_wifi)
opened_sockets=tcp_open;advance(2);eq(tcp_open,opened_sockets)
eq(wifi_prompts,prompt_count+1,"link loss never prompts")
wifi_test:onSuspend();eq(scheduled,nil);eq(standby,0)
wifi_test:onResume();advance(2)
eq(wifi_prompts,prompt_count+1,"resume never prompts")
eq(tcp_open,opened_sockets,"resume while disconnected leaves sockets closed")

chooseSource("Onboard accelerometer")
wifi_test.popup:onClose()
local link_checks=wifi_checks
advance(2)
check(wifi_test.points~=nil,"switching back to local sensor works offline")
eq(wifi_checks,link_checks,"local sensor does not query Wi-Fi")
eq(wifi_on,false,"switching source never changes Wi-Fi")
wifi_test:onCloseDocument();eq(standby,0);eq(scheduled,nil)
wifi_on,wifi_connected=true,true

-- Explicit gesture toggle and popup while reading, with persistence.
device.model="Kobo_monza"
saved.motioncues_v1={enabled=false,source="local",fps=12,size=7,gain=1.6}
local gest=Plugin:new{ui=reader}
eq(gest.config.fps,12,"upgrade preserves explicit rate")
eq(gest.config.pattern,"dynamic","upgrade defaults to Dynamic when unset")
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
    checkHeader(mock,"Motion Cues",true)
    mock:setPage("Phone setup / download (1/3)",{})
    checkHeader(mock,mock.page.title,false)
    local lay=mock.layout_data
    check(lay.panel.x>=0 and lay.panel.y>=0 and lay.panel.x+lay.panel.w<=dim[1] and lay.panel.y+lay.panel.h<=dim[2])
    check(lay.simple.y+lay.simple.h<=lay.sliders[1].region.y and lay.dynamic.y+lay.dynamic.h<=lay.sliders[1].region.y,"pattern buttons above sliders")
    check(lay.dynamic.x+lay.dynamic.w<=lay.simple.x,"Dynamic left, buttons do not overlap")
    check(lay.pattern_region.y+lay.pattern_region.h<=lay.margins.y,"margin toggle below pattern")
    check(lay.margin_region.y+lay.margin_region.h<=lay.sliders[1].region.y,"margin hint and toggle fit above sliders")
    check(lay.close.y+lay.close.h<=lay.panel.y+lay.panel.h,"close fits")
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
-- Integrated optimization checks using the real task scheduler.
saved.motioncues_v1={enabled=false,source="local",fps=20}
local optimized=Plugin:new{ui=reader}
optimized:_toggle()
advance(6)
check(optimized.points~=nil and optimized.power.quiet,"quiet native mode")
eq(#optimized.points,8,"Dynamic default visible after calibration")
local idle_reads,idle_layout,idle_dirty=native_reads,layout_reads,#dirty
advance(10)
local idle_count=native_reads-idle_reads
check(idle_count>=99 and idle_count<=101,"10 Hz steady native polling: "..idle_count)
check(layout_reads-idle_layout<=21,"idle geometry validation only twice a second")
eq(#dirty,idle_dirty,"no display requests during stable rest")
local wake_at=clock
native_x=210
advance(.1)
eq(optimized.power:interval(),.05,"motion detected within one idle poll")
check(clock-wake_at<=.101)
local active_before=native_reads
advance(.5)
check(native_reads-active_before>=9,"20 Hz motion polling restored")
check(#dirty>idle_dirty,"motion still animates at user-selected rate")
optimized:onPageUpdate()
native_x=-190
local before_guard=#dirty
optimized:_tick()
eq(#dirty,before_guard,"page event does not submit a competing animation frame immediately")
advance(.2)
check(#dirty>before_guard,"animation resumes after page turn")
native_x=10
advance(10)
eq(#optimized.points,8,"native motion settles to exactly four dots per edge")
local rested_dirty=#dirty
advance(2)
eq(#dirty,rested_dirty,"no animation requests after returning to rest")
-- Layout changed while motion is otherwise quiet: erase, release standby,
-- and recalibrate when margins become valid again.
margins=5
optimized:onPosUpdate()
advance(.6)
eq(optimized.points,nil);eq(standby,0)
local invalid_reads=native_reads
advance(1)
eq(native_reads,invalid_reads,"no sensing with inadequate margins")
margins=45
advance(2.2)
check(optimized.points~=nil,"safe margins recover")
eq(standby,1)
native_fail=true
advance(1.3)
eq(optimized.points,nil,"stale native data is cleared")
native_fail=false
advance(2)
check(optimized.points~=nil,"sensor reconnect recalibrates")
optimized:onSuspend()
eq(scheduled,nil);eq(standby,0)
optimized:onResume();eq(optimized.power:interval(),.05,"resume starts at full sample rate")
advance(2)
check(optimized.points~=nil)
-- Switch the pattern while actively reading without resetting the sensor.
local calibrated=optimized.filter.scale
optimized:_setPattern("simple");advance(.3)
eq(#optimized.points,8);eq(optimized.filter.scale,calibrated)
check(optimized.enabled and optimized.running,"Simple keeps cues enabled")
optimized:_setPattern("dynamic");advance(.3)
eq(#optimized.points,8,"return to Dynamic without calibration at rest")
native_x=90
advance(.8)
check(not O.same(optimized.points,O.points(optimized.layout,0,0,0,1)),"motion changes Dynamic field")

-- Exercise render deadlines with changing real-source mock samples; the
-- removed simulation has no runtime code path or UI toggle.
local orig_read=S.readLocal
S.readLocal=function() native_reads=native_reads+1;return 10+200*math.sin(clock*2.1),30+100*math.sin(clock*1.3),1024 end
advance(1)
for _,fps in ipairs({4,10,20}) do
    optimized:_setQuickValue("fps",fps)
    local previous=optimized.last_draw
    local draws=0
    local orig=optimized._tick
    optimized._tick=function(self)
        orig(self)
        if self.last_draw and self.last_draw~=previous then draws=draws+1;previous=self.last_draw end
    end
    advance(2)
    optimized._tick=orig
    check(draws>=fps*2-2 and draws<=fps*2+1,"dynamic sensor-driven animation respects selected frame rate")
end
S.readLocal=orig_read
optimized:onCloseDocument();eq(scheduled,nil);eq(standby,0)
native_x=10
-- Lifecycle: zero margins blocks constrained start, but not the explicit
-- override. Re-enabling containment safely erases the wider dots and pauses.
margins=0
saved.motioncues_v1={enabled=false,source="local",fps=4}
local free=Plugin:new{ui=reader}
free:_toggle();check(free.enabled and not free.running,"constrained start blocked by zero margins")
free:onShowMotionKues()
local fp=free.popup
local toggle_m=fp.layout_data.margins
fp:onKuesTap(nil,{pos={x=toggle_m.x+toggle_m.w/2,y=toggle_m.y+toggle_m.h/2}})
eq(free.config.keep_in_margins,false)
check(free.running,"override recovers previously blocked enable")
advance(.3);eq(standby,0);eq(free.points,nil)
fp:onClose()
local margin_probes=layout_reads
advance(2.5)
eq(#free.points,8,"Dynamic works in zero-margin book when unlocked")
eq(layout_reads,margin_probes,"unlocked mode does not query book margins")
local before_scale=free.filter.scale
free:_setPattern("simple");advance(.5)
eq(#free.points,8);eq(free.config.keep_in_margins,false)
eq(free.filter.scale,before_scale,"mode switch preserves calibration")
free:_setKeepInMargins(true);advance(.5)
eq(free.points,nil,"turning containment back on clears dots when no margins")
eq(standby,0)
free:_setKeepInMargins(false);advance(2.5)
eq(#free.points,8,"unlocked mode recovers from paused margins")
eq(saved.motioncues_v1.keep_in_margins,false)
free:onCloseDocument();eq(standby,0)
local reopened=Plugin:new{ui=reader}
eq(reopened.config.keep_in_margins,false,"override persists across books")
local rolling=reader.rolling
reader.rolling=nil
eq(reopened:_layout(),nil,"margin override does not enable unsupported fixed-layout books")
reader.rolling=rolling
reopened:onReaderReady();advance(2.5)
check(reopened.points~=nil,"saved override starts in next book")
margins=45
reopened:_setKeepInMargins(true);advance(.5)
check(reopened.points~=nil and reopened.layout.keep_in_margins,"return to valid book margins")
reopened:onCloseDocument();eq(standby,0);eq(scheduled,nil)

print("Quiet trace: "..idle_count.." sensor reads in 10 s; no animation refreshes.")
S.findLocal,S.readLocal=old_find,old_read
print("PASS: "..checks.." assertions across filter, sensor parsing, HTTP, geometry, phone transport, calibration toast, slider stops, popup menu pause, gestures, and persistent lifecycle, adaptive polling, refresh-region coverage, and Dynamic pattern.")
