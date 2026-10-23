-- KOReader menu/gesture stand-ins. Resolve touch-zone overrides before
-- dispatching, as InputContainer does, and record the visible effects.
return function(patch, width, height, in_reader, options)
    options = options or {}
    local env = { opened = {}, actions = {}, warnings = {}, width = width, height = height }
    local owner = { _zones = {}, _order = {} }

    function owner:registerTouchZones(definitions)
        for _, def in ipairs(definitions) do
            if not self._zones[def.id] then self._order[#self._order + 1] = def.id end
            self._zones[def.id] = { def = def, handler = def.handler, gs_range = { match = function(_, ges)
                local z, pos = def.screen_zone, ges.pos
                return ges.ges == def.ges
                    and pos.x >= z.ratio_x * env.width and pos.x < (z.ratio_x + z.ratio_w) * env.width
                    and pos.y >= z.ratio_y * env.height and pos.y < (z.ratio_y + z.ratio_h) * env.height
            end } }
        end
    end

    local function dispatch(target, ges)
        local zones, order = target._zones, target._order
        local sorted, visited, visiting = {}, {}, {}
        local function visit(id)
            assert(not visiting[id], "touch-zone dependency cycle: " .. id)
            if visited[id] then return end
            visiting[id] = true
            for _, other in ipairs(order) do
                for _, overridden in ipairs(zones[other].def.overrides or {}) do
                    if overridden == id then visit(other) end
                end
            end
            visiting[id], visited[id] = nil, true
            sorted[#sorted + 1] = zones[id].def
        end
        for _, id in ipairs(order) do visit(id) end
        for _, def in ipairs(sorted) do
            local z, pos = def.screen_zone, ges.pos
            if ges.ges == def.ges
                and pos.x >= z.ratio_x * env.width and pos.x < (z.ratio_x + z.ratio_w) * env.width
                and pos.y >= z.ratio_y * env.height and pos.y < (z.ratio_y + z.ratio_h) * env.height
                and def.handler(ges) then return true end
        end
    end

    package.loaded.logger = { warn = function(...)
        env.warnings[#env.warnings + 1] = table.concat({ ... }, " ")
    end }
    local plugin_patches = {}
    package.loaded.userpatch = {
        getUpValue = function(func, name)
            local i = 1
            while true do
                local key, value = debug.getupvalue(func, i)
                if key == nil then return end
                if key == name then return value end
                i = i + 1
            end
        end,
        registerPatchPluginFunc = function(name, callback) plugin_patches[name] = callback end,
    }
    package.loaded.device = { screen = {
        getWidth = function() return env.width end,
        getHeight = function() return env.height end,
    } }
    local main_zone = options.zone or { ratio_x = 0, ratio_y = 0, ratio_w = 1, ratio_h = 1 / 8 }
    local ext_zone = { ratio_x = 1 / 4, ratio_y = 0, ratio_w = 1 / 2, ratio_h = 1 / 5 }
    _G.G_defaults = { readSetting = function(_, name)
        if name == "DTAP_ZONE_MENU" then
            return { x = main_zone.ratio_x, y = main_zone.ratio_y,
                w = main_zone.ratio_w, h = main_zone.ratio_h }
        end
    end }
    local function injectPanelTab(menu)
        if options.disabled or not menu.tab_item_table then return end
        for _, tab in ipairs(menu.tab_item_table) do
            if tab._sui_qs_panel then return end
        end
        table.insert(menu.tab_item_table, 2, { _sui_qs_panel = true })
    end
    package.loaded["screens/sui_quicksettings_bar"] = nil
    if not options.no_simpleui then
        package.loaded["screens/sui_quicksettings_bar"] = {
            install = function() return injectPanelTab end,
        }
    end

    local function menuClass(reader)
        local Menu = {}
        function Menu:setUpdateItemTable()
            self.tab_item_table = { { name = "a" }, { name = "b" }, { name = "main" } }
            if not reader and not options.no_simpleui then injectPanelTab(self) end
        end
        function Menu:_getTabIndexFromLocation(ges)
            if not self.tab_item_table then self:setUpdateItemTable() end
            if not ges then return 1 end
            if ges.pos.x > env.width * 2 / 3 then return #self.tab_item_table end
            return 1
        end
        function Menu:onSwipeShowMenu(ges)
            if self.activation_menu ~= "tap" and ges.direction == "south" then
                local index = self:_getTabIndexFromLocation(ges)
                env.opened[#env.opened + 1] = self.tab_item_table[index]
                return true
            end
        end
        function Menu:initGesListener()
            local target = reader and self.ui or self
            local prefix = reader and "readermenu_" or "filemanager_"
            for _, suffix in ipairs({ "swipe", "ext_swipe" }) do
                target:registerTouchZones({ {
                    id = prefix .. suffix,
                    ges = "swipe",
                    screen_zone = suffix == "swipe" and main_zone or ext_zone,
                    handler = function(ges) return self:onSwipeShowMenu(ges) end,
                } })
            end
            target:registerTouchZones({ {
                id = prefix .. "tap",
                ges = "tap",
                screen_zone = main_zone,
                handler = function(ges)
                    local index = self:_getTabIndexFromLocation(ges)
                    env.opened[#env.opened + 1] = self.tab_item_table[index]
                    return true
                end,
            } })
        end
        return Menu
    end
    local FMMenu, ReaderMenu = menuClass(false), menuClass(true)
    package.loaded["apps/filemanager/filemanagermenu"] = FMMenu
    package.loaded["apps/reader/modules/readermenu"] = ReaderMenu
    dofile(patch)
    local Menu = in_reader and ReaderMenu or FMMenu
    local menu = setmetatable({ ui = owner, activation_menu = options.activation }, { __index = Menu })
    if not in_reader then
        -- FileManagerMenu is a child widget, dispatched before FileManager's
        -- own plugin zones. ReaderMenu delegates directly to ReaderUI instead.
        menu._zones, menu._order = {}, {}
        menu.registerTouchZones = owner.registerTouchZones
    end
    env.menu = menu
    owner.menu = menu
    function env:dispatch(ges)
        -- Simple UI can run parent zones first so navbar taps beat children.
        if not in_reader and options.parent_first and dispatch(owner, ges) then return true end
        if not in_reader and dispatch(self.menu, ges) then return true end
        if not options.parent_first or in_reader then return dispatch(owner, ges) end
    end
    menu:initGesListener()

    if not options.no_gestures then
        local Gestures = {}
        function Gestures:gestureAction(action)
            self.actions[#self.actions + 1] = action
            return true
        end
        local gestures = setmetatable({ actions = env.actions, ui = owner }, { __index = Gestures })
        if plugin_patches.gestures then plugin_patches.gestures(Gestures) end
        function env:forwardEdge(ges)
            local side = ges.pos.x < self.width / 2 and "left" or "right"
            gestures:gestureAction("one_finger_swipe_" .. side .. "_edge_down", ges)
            -- Simple UI's screen engine consumes configured gestures even
            -- when gestureAction returns nil: there is no menu fallthrough.
            return true
        end
        for _, side in ipairs({ "left", "right" }) do
            for _, direction in ipairs({ "down", "up" }) do
                local action = "one_finger_swipe_" .. side .. "_edge_" .. direction
                owner:registerTouchZones({ {
                    id = action,
                    ges = "swipe",
                    screen_zone = { ratio_x = side == "left" and 0 or 7 / 8,
                        ratio_y = 0, ratio_w = 1 / 8, ratio_h = 1 },
                    overrides = { "readermenu_swipe", "readermenu_ext_swipe",
                        "filemanager_swipe", "filemanager_ext_swipe" },
                    handler = function(ges)
                        if ges.direction ~= (direction == "down" and "south" or "north") then return end
                        return gestures:gestureAction(action, ges)
                    end,
                } })
            end
        end
    end
    return env
end
