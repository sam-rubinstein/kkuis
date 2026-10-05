local lfs = require("libs/libkoreader-lfs")

local Scanner = {}

local function readFile(path)
    local f = io.open(path, "r")
    if not f then
        return nil
    end

    local content = f:read("*all")
    f:close()

    if content then
        return content:gsub("\n", "")
    end

    return nil
end


local function scanDirectory(path, output)
    local attr = lfs.attributes(path)

    if not attr or attr.mode ~= "directory" then
        return
    end

    for file in lfs.dir(path) do
        if file ~= "." and file ~= ".." then

            local fullPath = path .. "/" .. file
            local fileAttr = lfs.attributes(fullPath)

            if fileAttr and fileAttr.mode == "file" then

                local value = readFile(fullPath)

                table.insert(output,
                    fullPath .. " = " .. tostring(value)
                )

            end
        end
    end
end


function Scanner.run()

    local results = {}

    local paths = {
        "/sys/class/power_supply",
        "/sys/devices/virtual/power_supply",
    }

    for _, path in ipairs(paths) do

        if lfs.attributes(path) then

            table.insert(results,
                "\n===== PATH: " .. path .. " ====="
            )

            for item in lfs.dir(path) do

                if item ~= "." and item ~= ".." then

                    scanDirectory(
                        path .. "/" .. item,
                        results
                    )

                end

            end
        end
    end


    return results

end


return Scanner