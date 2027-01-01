-- Native sensor power policy. Calibration and motion always use 20 Hz.
-- Four seconds of quiet allow 10 Hz polling; a raw movement wakes 20 Hz
-- immediately on the next sample (at most one 100 ms idle interval).
local P = {}
P.__index = P
function P.new()
    return setmetatable({},P)
end
function P:reset()
    self.quiet_since,self.x,self.y,self.z=nil,nil,nil,nil
    self.quiet=false
end
function P:interval()
    return self.quiet and 0.10 or 0.05
end
function P:observe(t,x,y,z,filter)
    local scale,b=filter.scale,filter.base
    if not scale or not b or scale<=0 then self:reset(); return end
    -- Check raw input before the filter's deadband can hide a movement.
    local residual=math.max(math.abs(x-b[1]),math.abs(y-b[2]),math.abs(z-b[3]))/scale
    local delta=self.x and math.max(math.abs(x-self.x),math.abs(y-self.y),math.abs(z-self.z))/scale or 1
    self.x,self.y,self.z=x,y,z
    if residual>0.025 or delta>0.025 then
        self.quiet_since=nil
        self.quiet=false
    else
        self.quiet_since=self.quiet_since or t
        self.quiet=t-self.quiet_since>=4
    end
end
return P
