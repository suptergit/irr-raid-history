--[[
Makes the game's weapon photos as bright as in the inventory (0.44.0, backlog
no. 33). ExportRenderTarget writes the linear light values of the picture, but
a PNG is read as sRGB, so a photo looked far too dark (MP5: 44 instead of 110).

bright.job(png) returns a coroutine that gives way every few thousand steps and
ends with the new PNG, or with nil and the reason. Only what the game writes is
read: 8 bit RGBA, not interlaced. Nothing of the engine is used here, so it
also runs outside the game.

Reading: inflate with a ring of 32 kB, row by row. Writing: what is transparent
is one long run of zeros (a tiny compressed block), the weapon itself is stored
as it is. The text chunk MARK says that a photo is done and where the weapon
lies in it: left, top, right, bottom in pixels.
]]

local bright = {}

local MARK = "RaidHistory\0sRGB"
local SIGNATURE = "\137PNG\r\n\26\n"
local PAUSE = 3000 -- steps between two pauses

-- Is this photo done? `head`: the first 64 bytes are enough
function bright.is(head)
    return type(head) == "string" and head:sub(1, 64):find(MARK, 1, true) ~= nil
end

-- Where the weapon lies in a photo that is done: left, top, right, bottom
function bright.box(head)
    local left, top, right, bottom = head:sub(1, 96):match(MARK .. " (%d+) (%d+) (%d+) (%d+);")
    if left then return tonumber(left), tonumber(top), tonumber(right), tonumber(bottom) end
end

local CRC = {}
for n = 0, 255 do
    local c = n
    for _ = 1, 8 do c = c & 1 == 1 and 0xEDB88320 ~ (c >> 1) or c >> 1 end
    CRC[n] = c
end
local function crc(c, text)
    for i = 1, #text do c = CRC[(c ~ text:byte(i)) & 255] ~ (c >> 8) end
    return c
end

local LINEAR = {} -- linear light -> sRGB
for v = 0, 255 do
    local x = v / 255
    x = x <= 0.0031308 and x * 12.92 or 1.055 * x ^ (1 / 2.4) - 0.055
    LINEAR[v] = math.floor(x * 255 + 0.5)
end

local LEN_BASE = { 3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258 }
local LEN_EXTRA = { 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0 }
local DIST_BASE = { 1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073,
    4097, 6145, 8193, 12289, 16385, 24577 }
local DIST_EXTRA = { 0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13 }
local ORDER = { 16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15 }

-- A Huffman code as a table: (length << 16 | code) -> symbol, and for codes of
-- up to 9 bits a direct one: the next 9 bits -> symbol << 4 | length
local function huffman(lengths, n)
    local count, code, nextCode = {}, 0, {}
    for len = 0, 15 do count[len] = 0 end
    for i = 0, n - 1 do count[lengths[i]] = count[lengths[i]] + 1 end
    count[0] = 0
    for len = 1, 15 do
        code = (code + count[len - 1]) << 1
        nextCode[len] = code
    end
    local slow, fast = {}, {}
    for i = 0, n - 1 do
        local len = lengths[i]
        if len > 0 then
            local c = nextCode[len]
            nextCode[len] = c + 1
            if len <= 9 then
                local reversed = 0
                for _ = 1, len do reversed, c = reversed << 1 | c & 1, c >> 1 end
                for k = reversed, 511, 1 << len do fast[k] = i << 4 | len end
            else
                slow[len << 16 | c] = i
            end
        end
    end
    return { fast = fast, slow = slow }
end

local fixedLengths, fixedDistances
local function fixed()
    if not fixedLengths then
        local lengths = {}
        for i = 0, 287 do lengths[i] = i < 144 and 8 or i < 256 and 9 or i < 280 and 7 or 8 end
        fixedLengths = huffman(lengths, 288)
        lengths = {}
        for i = 0, 29 do lengths[i] = 5 end
        fixedDistances = huffman(lengths, 30)
    end
    return fixedLengths, fixedDistances
end

-- zlib data -> put(byte) for every byte
local function inflate(data, put, pause)
    local at, hold, bits, steps = 3, 0, 0, 0
    local byte = string.byte
    local function take(n)
        while bits < n do
            local b = byte(data, at)
            if not b then error("the picture ends too early", 0) end
            hold, at, bits = hold | b << bits, at + 1, bits + 8
        end
        local value = hold & ((1 << n) - 1)
        hold, bits = hold >> n, bits - n
        return value
    end
    local function symbol(codes)
        while bits < 15 do -- past the end zeros do, a code is complete before
            hold, at, bits = hold | (byte(data, at) or 0) << bits, at + 1, bits + 8
        end
        local quick = codes.fast[hold & 511]
        if quick then
            local len = quick & 15
            hold, bits = hold >> len, bits - len
            return quick >> 4
        end
        local code = 0
        for len = 1, 15 do
            code = code << 1 | (hold >> (len - 1)) & 1
            local found = len > 9 and codes.slow[len << 16 | code]
            if found then
                hold, bits = hold >> len, bits - len
                return found
            end
        end
        error("unknown code", 0)
    end
    local ring, pos = {}, 0
    for i = 0, 32767 do ring[i] = 0 end
    repeat
        local last, kind = take(1), take(2)
        if kind == 0 then
            take(bits & 7)
            local n = take(16)
            take(16)
            for _ = 1, n do
                local b = take(8)
                ring[pos & 32767], pos = b, pos + 1
                put(b)
                steps = steps + 1
                if steps >= PAUSE then steps = 0; pause() end
            end
        elseif kind == 3 then
            error("unknown block", 0)
        else
            local lengthCodes, distanceCodes
            if kind == 1 then lengthCodes, distanceCodes = fixed()
            else
                local literals, distances, codes = take(5) + 257, take(5) + 1, take(4) + 4
                local lengths = {}
                for i = 1, 19 do lengths[ORDER[i]] = i <= codes and take(3) or 0 end
                local code, all, n = huffman(lengths, 19), {}, 0
                while n < literals + distances do
                    local s = symbol(code)
                    if s < 16 then all[n], n = s, n + 1
                    else
                        local value, times = 0, nil
                        if s == 16 then value, times = all[n - 1] or 0, take(2) + 3
                        elseif s == 17 then times = take(3) + 3
                        else times = take(7) + 11 end
                        for _ = 1, times do all[n], n = value, n + 1 end
                    end
                end
                local far = {}
                for i = 0, distances - 1 do far[i] = all[literals + i] end
                lengthCodes, distanceCodes = huffman(all, literals), huffman(far, distances)
                pause()
            end
            while true do
                local s = symbol(lengthCodes)
                if s < 256 then
                    ring[pos & 32767], pos = s, pos + 1
                    put(s)
                    steps = steps + 1
                elseif s == 256 then break
                else
                    s = s - 256
                    if s > 29 then error("unknown length", 0) end
                    local n = LEN_BASE[s] + take(LEN_EXTRA[s])
                    local d = symbol(distanceCodes) + 1
                    if d > 30 then error("unknown distance", 0) end
                    local from = pos - DIST_BASE[d] - take(DIST_EXTRA[d])
                    if from < 0 then error("distance too far", 0) end
                    for k = from, from + n - 1 do
                        local b = ring[k & 32767]
                        ring[pos & 32767], pos = b, pos + 1
                        put(b)
                    end
                    steps = steps + n
                end
                if steps >= PAUSE then steps = 0; pause() end
            end
        end
    until last == 1
end

-- n zeros as a compressed block, then an empty stored one to end on a full byte
local function zeros(n)
    local out, hold, bits = {}, 0, 0
    local function add(value, count)
        hold, bits = hold | value << bits, bits + count
        while bits >= 8 do
            out[#out + 1] = string.char(hold & 255)
            hold, bits = hold >> 8, bits - 8
        end
    end
    local function code(value, count) -- Huffman codes begin with their highest bit
        for k = count - 1, 0, -1 do add(value >> k & 1, 1) end
    end
    add(2, 3)
    code(0x30, 8)
    n = n - 1
    while n >= 258 do
        code(0xC5, 8); code(0, 5) -- 258 times the byte before
        n = n - 258
    end
    for _ = 1, n do code(0x30, 8) end
    code(0, 7)
    add(0, 3)
    if bits > 0 then add(0, 8 - bits) end
    return table.concat(out) .. "\0\0\255\255"
end

-- `keep`: the brightness is right already, only the box is missing (the tool)
local function work(png, pause, keep)
    if png:sub(1, 8) ~= SIGNATURE then return nil, "not a PNG" end
    if bright.is(png) and not keep then return nil, "done before" end
    local at, parts, width, height = 9, {}, nil, nil
    while true do
        if at + 11 > #png then return nil, "no end" end
        local n, kind = string.unpack(">I4c4", png, at)
        if at + 11 + n > #png then return nil, "cut off" end
        if kind == "IHDR" then
            local depth, color, _, _, interlaced
            width, height, depth, color, _, _, interlaced = string.unpack(">I4I4BBBBB", png, at + 8)
            if depth ~= 8 or color ~= 6 or interlaced ~= 0 or width < 1 or width > 2048 or height < 1 or height > 2048 then
                return nil, "another kind of PNG"
            end
        elseif kind == "IDAT" then parts[#parts + 1] = png:sub(at + 8, at + 7 + n)
        elseif kind == "IEND" then break end
        at = at + 12 + n
    end
    if not width then return nil, "no header" end

    local out = { "\x78\x01" }
    local boxLeft, boxTop, boxRight, boxBottom = width, height, 0, 0
    local low, high, run = 1, 0, 0 -- Adler-32, zeros not written yet
    local function flush()
        if run == 0 then return end
        high = (high + run * low) % 65521
        out[#out + 1], run = zeros(run), 0
    end

    local bytes = width * 4
    local row, before, filter, k, rows = {}, {}, nil, 0, 0
    for i = -3, bytes do row[i], before[i] = 0, 0 end
    local function finishRow()
        if filter == 1 then
            for i = 1, bytes do row[i] = (row[i] + row[i - 4]) & 255 end
        elseif filter == 2 then
            for i = 1, bytes do row[i] = (row[i] + before[i]) & 255 end
        elseif filter == 3 then
            for i = 1, bytes do row[i] = (row[i] + (row[i - 4] + before[i] >> 1)) & 255 end
        elseif filter == 4 then
            for i = 1, bytes do
                local a, b, c = row[i - 4], before[i], before[i - 4]
                local pa, pb, pc = b - c, a - c, a + b - c - c
                if pa < 0 then pa = -pa end
                if pb < 0 then pb = -pb end
                if pc < 0 then pc = -pc end
                row[i] = (row[i] + (pa <= pb and pa <= pc and a or pb <= pc and b or c)) & 255
            end
        elseif filter ~= 0 then error("unknown filter", 0) end
        local first, last
        for i = 4, bytes, 4 do if row[i] > 0 then first = i - 3; break end end
        run = run + 1 -- the filter of the new row: none
        if first then
            for i = bytes, 4, -4 do if row[i] > 0 then last = i; break end end
            run = run + first - 1
            flush()
            local line, n = {}, 0
            for i = first, last, 4 do
                local r, g, b, a = LINEAR[row[i]], LINEAR[row[i + 1]], LINEAR[row[i + 2]], row[i + 3]
                if keep then r, g, b = row[i], row[i + 1], row[i + 2] end
                if a == 0 then r, g, b = 0, 0, 0 end
                if a > 20 then -- a soft shadow does not count
                    local x = i >> 2
                    if x < boxLeft then boxLeft = x end
                    if x >= boxRight then boxRight = x + 1 end
                    if rows < boxTop then boxTop = rows end
                    boxBottom = rows + 1
                end
                low = low + r; high = high + low
                low = low + g; high = high + low
                low = low + b; high = high + low
                low = low + a; high = high + low
                n = n + 1
                line[n] = string.char(r, g, b, a)
            end
            low, high = low % 65521, high % 65521
            local size = last - first + 1
            out[#out + 1] = string.pack("<BI2I2", 0, size, ~size & 0xFFFF) .. table.concat(line)
            run = bytes - last
        else
            run = run + bytes
        end
        row, before, filter, k, rows = before, row, nil, 0, rows + 1
        pause()
    end
    inflate(table.concat(parts), function(b)
        if not filter then filter = b
        else
            k = k + 1
            row[k] = b
            if k == bytes then finishRow() end
        end
    end, pause)
    if rows ~= height then return nil, rows .. " of " .. height .. " rows" end
    flush()
    out[#out + 1] = "\1\0\0\255\255" .. string.pack(">I4", high << 16 | low)

    local function chunk(kind, pieces)
        local c, n = crc(0xFFFFFFFF, kind), 0
        for _, piece in ipairs(pieces) do
            c, n = crc(c, piece), n + #piece
            pause()
        end
        return string.pack(">I4", n) .. kind .. table.concat(pieces) .. string.pack(">I4", c ~ 0xFFFFFFFF)
    end
    return SIGNATURE .. chunk("IHDR", { string.pack(">I4I4BBBBB", width, height, 8, 6, 0, 0, 0) })
        .. chunk("tEXt", { string.format("%s %d %d %d %d;", MARK, boxLeft, boxTop, boxRight, boxBottom) }) .. chunk("IDAT", out) .. chunk("IEND", {})
end

function bright.job(png)
    return coroutine.create(function() return work(png, coroutine.yield) end)
end

-- The same picture without its transparency: a player's picture is drawn by a
-- material that leaves the alpha at 0. Every fourth byte goes; the filters of a
-- row work per channel, so the others stay as they are.
function bright.opaque(png)
    if png:sub(1, 8) ~= SIGNATURE then return nil, "not a PNG" end
    local width, height, depth, color, _, _, interlaced = string.unpack(">I4I4BBBBB", png, 17)
    if depth ~= 8 or color ~= 6 or interlaced ~= 0 or width > 256 or height > 256 then return nil, "another kind of PNG" end
    local at, parts = 9, {}
    while at + 11 <= #png do
        local n, kind = string.unpack(">I4c4", png, at)
        if kind == "IDAT" then parts[#parts + 1] = png:sub(at + 8, at + 7 + n) end
        at = at + 12 + n
    end
    local out, k, low, high = {}, 0, 1, 0
    inflate(table.concat(parts), function(b)
        local place = k % (width * 4 + 1)
        k = k + 1
        if place > 0 and place % 4 == 0 then return end
        out[#out + 1] = string.char(b)
        low = (low + b) % 65521
        high = (high + low) % 65521
    end, function() end)
    if k ~= height * (width * 4 + 1) then return nil, "cut off" end
    local data, blocks = table.concat(out), { "\x78\x01" }
    for from = 1, #data, 65535 do
        local piece = data:sub(from, from + 65534)
        blocks[#blocks + 1] = string.pack("<BI2I2", from + 65535 > #data and 1 or 0, #piece, ~#piece & 0xFFFF) .. piece
    end
    blocks[#blocks + 1] = string.pack(">I4", high << 16 | low)
    local function chunk(kind, content)
        return string.pack(">I4", #content) .. kind .. content .. string.pack(">I4", crc(crc(0xFFFFFFFF, kind), content) ~ 0xFFFFFFFF)
    end
    return SIGNATURE .. chunk("IHDR", string.pack(">I4I4BBBBB", width, height, 8, 2, 0, 0, 0)) .. chunk("IDAT", table.concat(blocks)) .. chunk("IEND", "")
end

-- All at once, for the tool
function bright.now(png, keep)
    return work(png, function() end, keep)
end

return bright
