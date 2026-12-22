-- Minimal JSON reader: history.json, records.json, raid files and exports.
-- Raises an error on broken input: a file cut off by a crash made
-- the old reader loop forever and froze the game. Callers use pcall.
local function decode(s)
    local pos = 1
    local function fail(what) error("JSON " .. what .. " at " .. pos, 0) end
    local function ws() pos = s:find("[^%s]", pos) or #s + 1 end
    local value
    local function str()
        if s:sub(pos, pos) ~= '"' then fail("string expected") end
        -- most strings have no escapes: taken in one piece
        local stop = s:find('["\\]', pos + 1)
        if stop and s:byte(stop) == 34 then
            local text = s:sub(pos + 1, stop - 1)
            pos = stop + 1
            return text
        end
        local out, i = {}, pos + 1
        while true do
            if i > #s then pos = i; fail("unterminated string") end
            local c = s:sub(i, i)
            if c == '"' then pos = i + 1 return table.concat(out) end
            if c == "\\" then
                local n = s:sub(i + 1, i + 1)
                if n == "u" then
                    local code = tonumber(s:sub(i + 2, i + 5), 16)
                    if not code then pos = i; fail("bad escape") end
                    out[#out + 1] = utf8.char(code); i = i + 6
                else out[#out + 1] = ({ n = "\n", t = "\t", r = "\r", b = "\b", f = "\f" })[n] or n; i = i + 2 end
            else out[#out + 1] = c; i = i + 1 end
        end
    end
    function value()
        ws()
        if pos > #s then fail("unexpected end") end
        local c = s:sub(pos, pos)
        if c == "{" then
            local t = {}; pos = pos + 1; ws()
            if s:sub(pos, pos) == "}" then pos = pos + 1 return t end
            while true do
                ws(); local k = str(); ws()
                if s:sub(pos, pos) ~= ":" then fail("':' expected") end
                pos = pos + 1
                t[k] = value(); ws()
                local d = s:sub(pos, pos); pos = pos + 1
                if d == "}" then return t end
                if d ~= "," then fail("',' or '}' expected") end
            end
        elseif c == "[" then
            local t = {}; pos = pos + 1; ws()
            if s:sub(pos, pos) == "]" then pos = pos + 1 return t end
            while true do
                t[#t + 1] = value(); ws()
                local d = s:sub(pos, pos); pos = pos + 1
                if d == "]" then return t end
                if d ~= "," then fail("',' or ']' expected") end
            end
        elseif c == '"' then return str()
        elseif s:sub(pos, pos + 3) == "true" then pos = pos + 4 return true
        elseif s:sub(pos, pos + 4) == "false" then pos = pos + 5 return false
        elseif s:sub(pos, pos + 3) == "null" then pos = pos + 4 return nil
        else
            local num = s:match("^-?[%d%.eE+-]+", pos)
            if not num or not tonumber(num) then fail("value expected") end
            pos = pos + #num
            return tonumber(num)
        end
    end
    return value()
end
return decode
