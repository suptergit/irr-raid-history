-- Search of the missions table (backlog no. 22): plain Lua, no game
-- calls. A filter is a text; its words must all occur in a row's search
-- text (parts of words count). Several filters (the filter buttons made
-- with Enter, and the text still being typed) must all match.
local search = {}

-- Lua lowers only ASCII: the German capitals by hand (UTF-8)
local UPPER = { ["Ä"] = "ä", ["Ö"] = "ö", ["Ü"] = "ü" }
function search.lower(value)
    return (tostring(value or ""):lower():gsub("\195[\132\150\156]", UPPER))
end

function search.words(value)
    local words = {}
    for word in search.lower(value):gmatch("%S+") do words[#words + 1] = word end
    return words
end

-- haystack: lowered search text; filters: list of texts (empty ones ignored)
function search.matches(haystack, filters)
    for _, filter in ipairs(filters or {}) do
        for _, word in ipairs(search.words(filter)) do
            -- plain find: "%" or "(" typed must not be a pattern
            if not haystack:find(word, 1, true) then return false end
        end
    end
    return true
end

-- Whether any filter has a word
function search.active(filters)
    for _, filter in ipairs(filters or {}) do
        if #search.words(filter) > 0 then return true end
    end
    return false
end

return search
