-- Generated from Motion Studio ST. Only transitions are exported.
local transitions = {
    ["Idle"] = {
        {"Destroyed", 0, "Destroyed", true},
        {"Aim", 0, "HasPlayer", true},
    },
    ["Aim"] = {
        {"Destroyed", 0, "Destroyed", true},
        {"Idle", 0, "HasPlayer", false},
        {"Fire", 0.1, "HasPlayer", true},
    },
    ["Fire"] = {
        {"Destroyed", 0, "Destroyed", true},
        {"Cooldown", 0.17, "", true},
    },
    ["Cooldown"] = {
        {"Destroyed", 0, "Destroyed", true},
        {"Aim", 0.48, "HasPlayer", true},
        {"Idle", 0.48, "HasPlayer", false},
    },
    ["Destroyed"] = {
    },
}
local initial = "Idle"
local function advance(group, now, facts)
    if now < group.entered then return end
    for _,edge in ipairs(transitions[group.state]) do
        if now - group.entered >= edge[2] and
            (edge[3] == "" or (facts[edge[3]] == true) == edge[4]) then
            group.state = edge[1]
            group.entered = now
            return group.state
        end
    end
end
local function newGroup(start)
    return {state=initial, entered=start, members={}}
end
return {newGroup=newGroup, advance=advance}
