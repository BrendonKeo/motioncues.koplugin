local Filter = require("motioncues_filter")
local S = {}
local function read(path)
    local f = io.open(path, "r")
    if not f then return nil end
    local ok, value = pcall(f.read, f, "*a")
    f:close()
    if ok then return value end
end
function S.parseXYZ(line)
    if type(line) ~= "string" then return nil end
    local x, y, z = line:lower():match("x:%s*([+-]?%d+)%s*,%s*y:%s*([+-]?%d+)%s*,%s*z:%s*([+-]?%d+)")
    x, y, z = tonumber(x), tonumber(y), tonumber(z)
    if Filter.valid(x,y,z) then return x,y,z end
end
function S.findLocal()
    for i = 0, 63 do
        local dir = "/sys/class/input/input" .. i
        local name = read(dir .. "/name")
        if name then
            name = name:lower()
            if name:find("accel", 1, true) or name:find("kx122", 1, true) or name:find("gsensor", 1, true) then
                local path = dir .. "/xyz"
                if S.parseXYZ(read(path)) ~= nil then return path end
            end
        end
    end
end
function S.readLocal(path)
    if path then return S.parseXYZ(read(path)) end
end
-- Intentionally use numeric private IPv4 only: no DNS, redirects, public hosts or TLS.
-- The phyphox remote endpoint is plain HTTP and should be used on a trusted LAN.
function S.address(s)
    if type(s) ~= "string" then return nil end
    s = s:match("^%s*(.-)%s*$"):gsub("^http://", ""):gsub("/$", "")
    local a,b,c,d,p = s:match("^(%d+)%.(%d+)%.(%d+)%.(%d+):(%d+)$")
    if not a then a,b,c,d = s:match("^(%d+)%.(%d+)%.(%d+)%.(%d+)$"); p = "80" end
    if not a then return nil end
    a,b,c,d,p = tonumber(a),tonumber(b),tonumber(c),tonumber(d),tonumber(p)
    if a > 255 or b > 255 or c > 255 or d > 255 or p < 1 or p > 65535 then return nil end
    if not (a == 10 or (a == 172 and b >= 16 and b <= 31) or (a == 192 and b == 168)) then return nil end
    return string.format("%d.%d.%d.%d", a,b,c,d), p
end
function S.parseSample(doc)
    if type(doc) ~= "table" or type(doc.status) ~= "table" or type(doc.buffer) ~= "table" then
        return nil, "Unexpected phyphox response"
    end
    if doc.status.measuring ~= true then return nil, "Start the experiment on the phone" end
    local function last(name)
        local channel = doc.buffer[name]
        local values = type(channel) == "table" and channel.buffer
        if type(values) == "table" then return values[#values] end
    end
    local x,y,z,t = last("accX"),last("accY"),last("accZ"),last("acc_time")
    if not Filter.valid(x,y,z) or not Filter.valid(t,0,0) then
        return nil, "Choose Acceleration with g in phyphox"
    end
    return {x=x,y=y,z=z,t=t,session=tostring(doc.status.session or "")}
end
-- Returns complete body, nil (incomplete), or false + error. Support HTTP/1.0
-- close-delimited, Content-Length, and HTTP/1.1 chunked responses.
function S.httpBody(raw, closed)
    local pos = raw:find("\r\n\r\n",1,true)
    if not pos then if closed then return false,"Incomplete HTTP headers" end; return nil end
    local headers, body = raw:sub(1,pos-1), raw:sub(pos+4)
    if not headers:match("^HTTP/%d%.%d%s+200%s") then return false,"Phone returned HTTP error" end
    local h = headers:lower()
    if h:find("\r\ntransfer%-encoding:%s*chunked") then
        local start, pieces = 1, {}
        while true do
            local e = body:find("\r\n", start, true)
            if not e then break end
            local hex = body:sub(start,e-1):match("^([%da-fA-F]+)")
            local size = hex and tonumber(hex,16)
            if not size then return false,"Invalid chunked response" end
            if size == 0 then return table.concat(pieces) end
            if size > 32768 then return false,"Response too large" end
            local finish = e+1+size
            if #body < finish+2 then break end
            if body:sub(finish+1,finish+2) ~= "\r\n" then return false,"Invalid chunk boundary" end
            pieces[#pieces+1] = body:sub(e+2,finish)
            start = finish+3
        end
        if closed then return false,"Incomplete chunked response" end
        return nil
    end
    local size = tonumber(h:match("\r\ncontent%-length:%s*(%d+)"))
    if size then
        if size > 32768 then return false,"Response too large" end
        if #body >= size then return body:sub(1,size) end
        if closed then return false,"Incomplete HTTP body" end
        return nil
    end
    if closed then return body end
end
local Phone = {}
Phone.__index = Phone
function S.phone(address)
    local ip,port = S.address(address)
    if not ip then return nil,"Enter the phone's private IPv4 address" end
    local ok,socket = pcall(require,"socket")
    local ok2,json = pcall(require,"rapidjson")
    if not ok or not ok2 then return nil,"KOReader network libraries unavailable" end
    return setmetatable({socket=socket,json=json,ip=ip,port=port,next=0},Phone)
end
function Phone:close()
    if self.conn then pcall(self.conn.close,self.conn) end
    self.conn,self.stage,self.raw,self.request,self.sent = nil,nil,nil,nil,nil
end
function Phone:fail(now,message)
    self:close()
    self.next = now + 1.0
    return nil,message
end
-- Nonblocking socket state machine. At most one TCP request in flight.
function Phone:tick(now)
    if not self.conn then
        if now < self.next then return end
        local conn,err = self.socket.tcp()
        if not conn then return self:fail(now,"Socket unavailable: "..tostring(err)) end
        self.conn = conn
        conn:settimeout(0)
        self.deadline = now + 1.5
        self.raw = ""
        self.request = "GET /get?accX&accY&accZ&acc_time HTTP/1.0\r\nHost: "..self.ip..":"..self.port.."\r\nConnection: close\r\nAccept: application/json\r\n\r\n"
        self.sent = 0
        local yes,why = conn:connect(self.ip,self.port)
        if yes then self.stage="send"
        elseif why == "timeout" or why == "Operation already in progress" then self.stage="connect"
        else return self:fail(now,"Cannot reach phone: "..tostring(why)) end
    end
    if now > self.deadline then return self:fail(now,"Phone connection timed out") end
    local c = self.conn
    if self.stage == "connect" then
        local _,w = self.socket.select(nil,{c},0)
        if not w or #w == 0 then return end
        -- An immediate nonblocking send also detects a refused connection.
        self.stage = "send"
    end
    if self.stage == "send" then
        local sent,why,last = c:send(self.request,self.sent+1)
        self.sent = sent or last or self.sent
        if self.sent >= #self.request then self.stage="receive"
        elseif why ~= "timeout" then return self:fail(now,"Phone send failed: "..tostring(why))
        else return end
    end
    if self.stage == "receive" then
        local data,why,partial = c:receive(4096)
        self.raw = self.raw .. (data or partial or "")
        if #self.raw > 32768 then return self:fail(now,"Phone response too large") end
        if why and why ~= "timeout" and why ~= "closed" then return self:fail(now,"Phone read failed: "..tostring(why)) end
        local body,err = S.httpBody(self.raw,why == "closed")
        if body == false then return self:fail(now,err) end
        if body == nil then return end
        self:close()
        self.next = now + 0.12
        local ok,doc = pcall(self.json.decode,body)
        if not ok or not doc then return nil,"Invalid phone JSON response" end
        local sample,problem = S.parseSample(doc)
        if not sample then return nil,problem end
        if sample.session ~= self.session then self.session,self.last_t = sample.session,nil end
        if self.last_t == sample.t then return nil,"Waiting for fresh phone data" end
        local reset = self.last_t and sample.t < self.last_t
        self.last_t = sample.t
        sample.reset = reset
        return sample
    end
end
return S
