-- Acceleration-only estimate; not an inertial navigation solution.
local M = {}
local function finite(n)
    return type(n) == "number" and n == n and math.abs(n) < math.huge
end
local function clamp(v, lo, hi)
    return math.max(lo, math.min(hi, v))
end
function M.valid(x, y, z)
    return finite(x) and finite(y) and finite(z)
end
function M.new()
    return setmetatable({}, {__index = M})
end
function M:reset()
    self.started, self.last, self.base, self.smooth, self.scale = nil, nil, nil, nil, nil
    self.count = 0
end
-- Returns normalized apparent acceleration (g units) after quiet calibration.
-- Slow baseline follows posture changes, while low-pass removes road vibration.
function M:sample(x, y, z, now)
    if not M.valid(x, y, z) then return nil, "Invalid sample" end
    local v = {x, y, z}
    local mag = math.sqrt(x*x + y*y + z*z)
    if mag < 0.0001 or not finite(mag) then return nil, "Hold still for calibration" end
    if not self.started or now - self.last > 1.4 or now < self.last then
        self:reset()
        self.started, self.last, self.base, self.smooth, self.count = now, now, v, {0,0,0}, 1
        return nil, "Calibrating (hold still)"
    end
    local dt = clamp(now - self.last, 0.015, 0.7)
    self.last = now
    if not self.scale then
        self.count = self.count + 1
        for i = 1, 3 do self.base[i] = self.base[i] + (v[i] - self.base[i]) / self.count end
        if now - self.started < 1.25 or self.count < 4 then return nil, "Calibrating (hold still)" end
        local b = self.base
        self.scale = math.sqrt(b[1]^2 + b[2]^2 + b[3]^2)
        if self.scale < 0.0001 or not finite(self.scale) then
            self:reset()
            return nil, "Calibration failed; hold still"
        end
    end
    local alpha = 1 - math.exp(-dt / 0.20)
    local baseline_alpha = 1 - math.exp(-dt / 7.0)
    local out = {}
    for i = 1, 3 do
        local difference = (v[i] - self.base[i]) / self.scale
        self.base[i] = self.base[i] + baseline_alpha * (v[i] - self.base[i])
        self.smooth[i] = self.smooth[i] + alpha * (clamp(difference, -1, 1) - self.smooth[i])
        local a = self.smooth[i]
        out[i] = a > 0 and math.max(0, a - 0.015) or math.min(0, a + 0.015)
    end
    return out
end
-- KOReader rotations: 0 upright, 1 clockwise, 2 inverted, 3 counterclockwise.
function M.rotate(x, y, z, rotation)
    if rotation == 1 then return y, -x, z
    elseif rotation == 2 then return -x, -y, z
    elseif rotation == 3 then return -y, x, z end
    return x, y, z
end
M.clamp = clamp
return M
