-- ------------------------------
-- External Dependencies
-- ------------------------------
local util = require("__core__/lualib/util")
local math2d = require("__yafla__/scripts/extended_math2d")
local custom_events = require("__yafla__/scripts/experimental/custom_events")

-- ------------------------------
-- Internal Dependencies
-- ------------------------------
local technology_functions = require("scripts.technology_functions")
local selector_gui = require("scripts.selector_gui")
local inserter_functions = require("scripts.inserter_functions")
local player_functions = require("scripts.player_functions")
local world_editor = require("scripts.world_selector")
local storage_functions = require("scripts.storage_functions")
local copy_gui = require("scripts.copy_gui")
local si_util = require("scripts.si_util")
local events = require("scripts.events")
local circuits = require("scripts.circuits")


-- ------------------------------
-- Settings
-- ------------------------------
local offset_selector = settings.startup["si-offset-selector"].value
local directional_inserters = settings.startup["si-directional-inserters"].value
local directional_slim_inserters = settings.startup["si-directional-slim-inserters"].value


-- ------------------------------
-- Storage
-- ------------------------------
storage.welcomed = storage.welcomed or false

-- ------------------------------
-- Event Handlers
-- ------------------------------
local function on_init()
    storage.SI_Storage = storage.SI_Storage or {}
    storage.pasting_states = storage.pasting_states or {}
    storage_functions.populate_storage()
    technology_functions.migrate_all()
    copy_gui.create_all()
end

local function welcome()
    if storage.welcomed then return end
    game.print({ "smart-inserters.welcome" })
    storage.welcomed = true
    --game.print({ "smart-inserters.experimental" })
end

local function on_configuration_changed(event)
    storage.SI_Storage = storage.SI_Storage or {}
    storage.pasting_states = storage.pasting_states or {}
    storage.welcomed = false
    storage_functions.populate_storage()
    technology_functions.migrate_all()
    copy_gui.create_all()
    --game.print({ "smart-inserters.experimental" })
end

local function on_player_created(event)
    local player = game.get_player(event.player_index)
    storage_functions.ensure_data(event.player_index)
    if player then
        copy_gui.create(player)
    end
end

local function on_research_changes(event)
    -- technology_functions.generate_Tech_lookup_table(event.research.force)
end

local function on_runtime_mod_setting_changed(event)
    storage_functions.ensure_circuit_network_data()
end

local function on_gui_opened(event)
    local player = game.get_player(event.player_index)
    circuits.on_gui_opened(event) -- Here only for debug
    if player and event.entity and inserter_functions.is_inserter(event.entity) then
        if player.gui.relative.smart_inserters then
            selector_gui.delete(player)
        end
        selector_gui.create(player, event.entity)
    end
end

local function on_gui_closed(event)
    local player = game.get_player(event.player_index)
    if player and event.entity and inserter_functions.is_inserter(event.entity) then
        selector_gui.delete(player)
    end
end

---@param event InserterArmChanged
local function on_inserter_arm_changed(event)
    selector_gui.update_all(event.entity, event)
    world_editor.update_all(event.entity, event)
end

local function on_player_rotated_entity(event)
    local player = game.get_player(event.player_index)
    if player and event.entity and inserter_functions.is_inserter(event.entity) then
        --Note: it's easier to make factorio calculate the old positions, storing them and setting back the correct direction
        local dir = event.entity.direction
        event.entity.direction = event.previous_direction
        local old_res = inserter_functions.get_arm_positions(event.entity)
        event.entity.direction = dir

        --local res = inserter_functions.get_arm_positions(event.entity)
        --inserter_functions.set_arm_positions(res, event.entity)

        selector_gui.update_all(event.entity)
        world_editor.update_all_positions(event.entity)

        script.raise_event(events.on_inserter_arm_changed, {
            entity = event.entity,
            old_drop = old_res.drop,
            old_pickup = old_res.pickup,
            old_drop_offset = old_res.drop_offset,
            old_pickup_offset = old_res.pickup_offset,
        })
    end
end

local function on_entity_settings_pasted(event)
    storage.pasting_states = storage.pasting_states or {}
    local player = game.get_player(event.player_index)
    if not (player and inserter_functions.is_inserter(event.source) and inserter_functions.is_inserter(event.destination)) then return end

    local source = event.source
    local dest = event.destination
    local snapshot = storage.pasting_states[event.player_index]
    if not snapshot then return end

    local player_data = storage_functions.ensure_data(event.player_index)
    local active_preset = player_data.presets and player_data.presets[player_data.active_preset_index]
    local preset_data = (active_preset and active_preset.settings) or storage_functions.get_default_copy_settings()

    if preset_data.si_direction then
        dest.direction = source.direction
    else
        dest.direction = snapshot.direction
    end

    local dest_dir_diff = (dest.direction - snapshot.direction) % 16
    if dest_dir_diff < 0 then dest_dir_diff = dest_dir_diff + 16 end

    local function rotate_offset(offset, delta)
        local dx = offset.x - 0.5
        local dy = offset.y - 0.5
        if delta == 4 then return { x = -dy + 0.5, y = dx + 0.5 }
        elseif delta == 8 then return { x = -dx + 0.5, y = -dy + 0.5 }
        elseif delta == 12 then return { x = dy + 0.5, y = -dx + 0.5 }
        else return { x = offset.x, y = offset.y } end
    end

    local source_arms = inserter_functions.get_arm_positions(source)
    local dest_arms = util.copy(snapshot.arms)
    
    if dest_dir_diff ~= 0 then
        dest_arms.drop = inserter_functions.rotate_relative_position(dest_arms.drop, snapshot.direction, dest.direction)
        dest_arms.pickup = inserter_functions.rotate_relative_position(dest_arms.pickup, snapshot.direction, dest.direction)
        dest_arms.drop_offset = rotate_offset(dest_arms.drop_offset, dest_dir_diff)
        dest_arms.pickup_offset = rotate_offset(dest_arms.pickup_offset, dest_dir_diff)
    end

    local max_range, min_range = inserter_functions.get_max_and_min_inserter_range(dest)
    local clamped_any = false

    local source_diff = (dest.direction - source.direction) % 16
    if source_diff < 0 then source_diff = source_diff + 16 end

    if preset_data.drop then
        local raw_drop = { x = source_arms.drop.x, y = source_arms.drop.y }
        if preset_data.relative_si_direction then
            raw_drop = inserter_functions.rotate_relative_position(raw_drop, source.direction, dest.direction)
        end
        local clamped_pos, clamped = inserter_functions.clamp_position_to_range(raw_drop, max_range)
        dest_arms.drop = clamped_pos
        if clamped then clamped_any = true end
    end

    if preset_data.pickup then
        local raw_pickup = { x = source_arms.pickup.x, y = source_arms.pickup.y }
        if preset_data.relative_si_direction then
            raw_pickup = inserter_functions.rotate_relative_position(raw_pickup, source.direction, dest.direction)
        end
        local clamped_pos, clamped = inserter_functions.clamp_position_to_range(raw_pickup, max_range)
        dest_arms.pickup = clamped_pos
        if clamped then clamped_any = true end
    end

    if preset_data.drop_offset then
        local raw_offset = { x = source_arms.drop_offset.x, y = source_arms.drop_offset.y }
        if preset_data.relative_si_direction then
            raw_offset = rotate_offset(raw_offset, source_diff)
        end
        dest_arms.drop_offset = raw_offset
    end
    
    if preset_data.pickup_offset then
        local raw_offset = { x = source_arms.pickup_offset.x, y = source_arms.pickup_offset.y }
        if preset_data.relative_si_direction then
            raw_offset = rotate_offset(raw_offset, source_diff)
        end
        dest_arms.pickup_offset = raw_offset
    end

    if inserter_functions.should_cell_be_enabled(dest, dest_arms.drop) and inserter_functions.should_cell_be_enabled(dest, dest_arms.pickup) then
        inserter_functions.set_arm_positions(dest_arms, dest)
    else
        inserter_functions.set_arm_positions(snapshot.arms, dest)
    end

    if clamped_any then
        player.create_local_flying_text({
            text = {"flying-text-smart-inserters.position-clamped"},
            position = dest.position,
            color = {r=1, g=0.2, b=0.2}
        })
        player.print({"smart-inserters.position-clamped", "[gps=" .. dest.position.x .. "," .. dest.position.y .. "," .. dest.surface.name .. "]"})
    end

    if not preset_data.inserter_filter_mode then
        dest.inserter_filter_mode = snapshot.inserter_filter_mode
    end
    
    if not preset_data.filtered_stuff then
        if dest.filter_slot_count > 0 then
            for i = 1, dest.filter_slot_count do
                dest.set_filter(i, snapshot.filters[i])
            end
        end
    end
    
    if not preset_data.inserter_stack_size_override then
        dest.inserter_stack_size_override = snapshot.inserter_stack_size_override
    end
    
    if not preset_data.inserter_target_pickup_count then
        dest.inserter_target_pickup_count = snapshot.inserter_target_pickup_count
    end
    
    if not preset_data.inserter_spoil_priority then
        dest.inserter_spoil_priority = snapshot.inserter_spoil_priority
    end

    local cb = dest.get_control_behavior()
    if cb and snapshot.control_behavior then
        if not preset_data.circuit_set_filters then cb.circuit_set_filters = snapshot.control_behavior.circuit_set_filters end
        if not preset_data.circuit_read_hand_contents then cb.circuit_read_hand_contents = snapshot.control_behavior.circuit_read_hand_contents end
        if not preset_data.circuit_hand_read_mode then cb.circuit_hand_read_mode = snapshot.control_behavior.circuit_hand_read_mode end
        if not preset_data.circuit_set_stack_size then cb.circuit_set_stack_size = snapshot.control_behavior.circuit_set_stack_size end
        if not preset_data.circuit_stack_control_signal then cb.circuit_stack_control_signal = snapshot.control_behavior.circuit_stack_control_signal end
        if not preset_data.circuit_enable_disable then cb.circuit_enable_disable = snapshot.control_behavior.circuit_enable_disable end
        if not preset_data.circuit_condition then cb.circuit_condition = snapshot.control_behavior.circuit_condition end
    end

    storage.pasting_states[event.player_index] = nil

    script.raise_event(events.on_inserter_arm_changed, {
        entity = dest
    })
end

local function on_pre_entity_settings_pasted(event)
    storage.pasting_states = storage.pasting_states or {}
    local player = game.get_player(event.player_index)
    if player and inserter_functions.is_inserter(event.source) and inserter_functions.is_inserter(event.destination) then
        local dest = event.destination
        
        storage.pasting_states[event.player_index] = {
            direction = dest.direction,
            arms = inserter_functions.get_arm_positions(dest),
            
            inserter_filter_mode = dest.inserter_filter_mode,
            filters = {},
            inserter_stack_size_override = dest.inserter_stack_size_override,
            inserter_target_pickup_count = dest.inserter_target_pickup_count,
            inserter_spoil_priority = dest.inserter_spoil_priority,
            
            control_behavior = nil
        }
        
        if dest.filter_slot_count > 0 then
            for i = 1, dest.filter_slot_count do
                storage.pasting_states[event.player_index].filters[i] = dest.get_filter(i)
            end
        end
        
        local cb = dest.get_control_behavior()
        if cb then
            storage.pasting_states[event.player_index].control_behavior = {
                circuit_set_filters = cb.circuit_set_filters,
                circuit_read_hand_contents = cb.circuit_read_hand_contents,
                circuit_hand_read_mode = cb.circuit_hand_read_mode,
                circuit_set_stack_size = cb.circuit_set_stack_size,
                circuit_stack_control_signal = cb.circuit_stack_control_signal,
                circuit_enable_disable = cb.circuit_enable_disable,
                circuit_condition = cb.circuit_condition
            }
        end
    end
end

local function on_rotation_adjust(event)
    local player = game.get_player(event.player_index)
    assert(player, "[control.lua:on_rotation_adjust] Player is nil")
    local inserter = player.selected

    if inserter == nil or inserter.valid == false then
        return
    end

    if inserter_functions.is_inserter(inserter) then
        assert(inserter, "[control.lua:on_rotation_adjust] Inserter is nil")

        ---@diagnostic disable-next-line: param-type-mismatch
        if technology_functions.get_diagonal_increment(inserter.force) < 1 then
            ---@diagnostic disable-next-line: missing-fields
            player.create_local_flying_text({
                text = { "flying-text-smart-inserters.required-technology-missing", "technology-name.si-unlock-diagonal" },
                position = inserter.position,
                color = { 0.8, 0.8, 0.8 }
            })
            return
        end

        local width, height = inserter.tile_width, inserter.tile_height

        local lower_width = width % 2 == 0 and width / 2 or width / 2 - 0.5
        local higher_width = width % 2 == 0 and width / 2 or width / 2 + 0.5

        local lower_height = height % 2 == 0 and height / 2 or height / 2 - 0.5
        local higher_height = height % 2 == 0 and height / 2 or height / 2 + 0.5

        ---@type Position
        local move = { x = 0, y = 0 }

        local arms = inserter_functions.get_arm_positions(inserter)
        local update = string.find(event.input_name, "d", 17, true) == 17 and "drop" or "pickup"
        local direction = string.find(event.input_name, "s", #event.input_name - 1, true) == #event.input_name - 1 and -1 or
            1
        local position = util.copy(arms[update])
        local radius
        ---@type Position
        local absolute_position

        if arms[update .. "_direction"] == defines.direction.northeast then
            position.x = position.x - higher_width + 1
            position.y = position.y + lower_height
            absolute_position = math2d.position.abs(position)
            radius = math.max(absolute_position.x, absolute_position.y)
            if absolute_position.x == absolute_position.y then
                if direction == 1 then
                    move.y = 1
                else
                    move.x = -1
                end
            else
                if math.abs(position.x) < radius then
                    if direction == 1 then
                        move.x = 1
                    else
                        move.x = -1
                    end
                else
                    if direction == 1 then
                        move.y = 1
                    else
                        move.y = -1
                    end
                end
            end
        elseif arms[update .. "_direction"] == defines.direction.east then
            position.y = 0
            position.x = position.x - higher_width + 1
            if direction == 1 then
                move.y = 1
            else
                move.y = -1
            end
        elseif arms[update .. "_direction"] == defines.direction.southeast then
            position.x = position.x - higher_width + 1
            position.y = position.y - higher_height + 1
            absolute_position = math2d.position.abs(position)
            radius = math.max(absolute_position.x, absolute_position.y)
            if absolute_position.x == absolute_position.y then
                if direction == 1 then
                    move.x = -1
                else
                    move.y = -1
                end
            else
                if math.abs(position.x) < radius then
                    if direction == 1 then
                        move.x = -1
                    else
                        move.x = 1
                    end
                else
                    if direction == 1 then
                        move.y = 1
                    else
                        move.y = -1
                    end
                end
            end
        elseif arms[update .. "_direction"] == defines.direction.south then
            position.x = 0
            position.y = position.y - higher_height + 1
            if direction == 1 then
                move.x = -1
            else
                move.x = 1
            end
        elseif arms[update .. "_direction"] == defines.direction.southwest then
            position.x = position.x + lower_width
            position.y = position.y - higher_height + 1
            absolute_position = math2d.position.abs(position)
            radius = math.max(absolute_position.x, absolute_position.y)
            if absolute_position.x == absolute_position.y then
                if direction == 1 then
                    move.y = -1
                else
                    move.x = 1
                end
            else
                if math.abs(position.x) < radius then
                    if direction == 1 then
                        move.x = -1
                    else
                        move.x = 1
                    end
                else
                    if direction == 1 then
                        move.y = -1
                    else
                        move.y = 1
                    end
                end
            end
        elseif arms[update .. "_direction"] == defines.direction.west then
            position.y = 0
            position.x = position.x + lower_width
            if direction == 1 then
                move.y = -1
            else
                move.y = 1
            end
        elseif arms[update .. "_direction"] == defines.direction.northwest then
            position.x = position.x + lower_width
            position.y = position.y + lower_height
            absolute_position = math2d.position.abs(position)
            radius = math.max(absolute_position.x, absolute_position.y)
            if absolute_position.x == absolute_position.y then
                if direction == 1 then
                    move.x = 1
                else
                    move.y = 1
                end
            else
                if math.abs(position.x) < radius then
                    if direction == 1 then
                        move.x = 1
                    else
                        move.x = -1
                    end
                else
                    if direction == 1 then
                        move.y = -1
                    else
                        move.y = 1
                    end
                end
            end
        elseif arms[update .. "_direction"] == defines.direction.north then
            position.x = 0
            position.y = position.y + lower_height
            if direction == 1 then
                move.x = 1
            else
                move.x = -1
            end
        end

        absolute_position = absolute_position or math2d.position.abs(position)
        radius = radius or math.max(absolute_position.x, absolute_position.y)

        local cached_props = {
            tile_width = inserter.tile_width,
            tile_height = inserter.tile_height,
            direction = inserter.direction,
            force = inserter.force,
            prototype = inserter_functions.get_prototype(inserter),
            slim = inserter_functions.is_slim(inserter)
        }
        cached_props.max_range, cached_props.min_range = inserter_functions.get_max_and_min_inserter_range(inserter)

        local count = 0
        local shift = { x = move.x, y = move.y }
        while not inserter_functions.should_cell_be_enabled(inserter, { x = arms[update].x + shift.x, y = arms[update].y + shift.y }, cached_props) do
            shift.x = shift.x + move.x
            shift.y = shift.y + move.y
            count = count + 1

            if radius < math.max(math.abs(position.x + shift.x), math.abs(position.y + shift.y)) then
                shift.x = shift.x - move.x
                shift.y = shift.y - move.y
                move = { x = 0, y = 0 }
                if position.x + shift.x > 0 and position.y + shift.y < 0 then --northeast
                    if math.abs(position.x + shift.x) < radius then
                        if direction == 1 then
                            move.x = 1
                        else
                            move.x = -1
                        end
                    elseif math.abs(position.y + shift.y) < radius then
                        if direction == 1 then
                            move.y = 1
                        else
                            move.y = -1
                        end
                    else
                        if direction == 1 then
                            move.y = 1
                        else
                            move.x = -1
                        end
                    end
                elseif position.x + shift.x > 0 and position.y + shift.y > 0 then --southeast
                    if math.abs(position.x + shift.x) < radius then
                        if direction == 1 then
                            move.x = -1
                        else
                            move.x = 1
                        end
                    elseif math.abs(position.y + shift.y) < radius then
                        if direction == 1 then
                            move.y = 1
                        else
                            move.y = -1
                        end
                    else
                        if direction == 1 then
                            move.x = -1
                        else
                            move.y = -1
                        end
                    end
                elseif position.x + shift.x < 0 and position.y + shift.y > 0 then --southwest
                    if math.abs(position.x + shift.x) < radius then
                        if direction == 1 then
                            move.x = -1
                        else
                            move.x = 1
                        end
                    elseif math.abs(position.y + shift.y) < radius then
                        if direction == 1 then
                            move.y = -1
                        else
                            move.y = 1
                        end
                    else
                        if direction == 1 then
                            move.y = -1
                        else
                            move.x = 1
                        end
                    end
                elseif position.x + shift.x < 0 and position.y + shift.y < 0 then --northwest
                    if math.abs(position.x + shift.x) < radius then
                        if direction == 1 then
                            move.x = -1
                        else
                            move.x = 1
                        end
                    elseif math.abs(position.y + shift.y) < radius then
                        if direction == 1 then
                            move.y = 1
                        else
                            move.y = -1
                        end
                    else
                        if direction == 1 then
                            move.x = 1
                        else
                            move.y = 1
                        end
                    end
                end
            end

            if inserter.tile_height == 0 and position.y + shift.y == 0 then
                if position.y > 0 and shift.y < 0 then
                    position.y = position.y - 1
                elseif position.y < 0 and shift.y > 0 then
                    position.y = position.y + 1
                end
            elseif inserter.tile_width == 0 and position.x + shift.x == 0 then
                if position.x > 0 and shift.x < 0 then
                    position.x = position.x - 1
                elseif position.x < 0 and shift.x > 0 then
                    position.x = position.x + 1
                end
            end

            if count > 100 then
                game.print(
                    "Something went wrong and the rotation function exceeded 100 iterations, please report this to the mod author")
                break
            end
        end

        arms[update].x = arms[update].x + shift.x
        arms[update].y = arms[update].y + shift.y
        inserter_functions.set_arm_positions(arms, inserter)
    end
end

local function on_distance_adjust(event)
    local player = game.get_player(event.player_index)
    assert(player, "[control.lua:on_distance_adjust] Player is nil")
    local inserter = player.selected

    if inserter == nil or inserter.valid == false then
        return
    end

    if inserter_functions.is_inserter(inserter) then
        assert(inserter, "[control.lua:on_offset_adjust] Inserter is nil")

        ---@diagnostic disable-next-line: param-type-mismatch
        if (technology_functions.get_actual_increment(inserter.force) < 1) or (technology_functions.get_diagonal_increment(inserter.force) < 1) then
            player.create_local_flying_text({
                position = inserter.position,
                text = { "flying-text-smart-inserters.required-technology-missing", "technology-name.si-unlock-range-1 / technology-name.si-unlock-cross" },
                color = { 0.8, 0.8, 0.8 }
            })
            return
        end

        local width, height = inserter.tile_width, inserter.tile_height

        local lower_width = width % 2 == 0 and width / 2 or width / 2 - 0.5
        local higher_width = width % 2 == 0 and width / 2 or width / 2 + 0.5

        local lower_height = height % 2 == 0 and height / 2 or height / 2 - 0.5
        local higher_height = height % 2 == 0 and height / 2 or height / 2 + 0.5

        local arms = inserter_functions.get_arm_positions(inserter)
        local update = string.find(event.input_name, "d", 17, true) == 17 and "drop" or "pickup"
        local direction = string.find(event.input_name, "e", #event.input_name, true) == #event.input_name and -1 or 1
        local position = util.copy(arms[update])

        -- I need max range to avoid the position to be outside the range

        local x_changes, y_changes = false, false

        local max_range, min_range = inserter_functions.get_max_and_min_inserter_range(inserter)
        max_range, min_range = math.max(1, max_range), math.max(1, min_range)
        local extreme_positions = {
            min = { x = 0, y = 0 },
            max = { x = 0, y = 0 }
        }

        -- I could add the min here and remove the double check max after this code, but for now it works
        -- -1 is  because the higher height is outside the base
        if arms[update .. "_direction"] == defines.direction.north then
            position.y = position.y - direction
            extreme_positions.max.y = -max_range - lower_height
            extreme_positions.min.y = -min_range - lower_height
            y_changes = true
        elseif arms[update .. "_direction"] == defines.direction.northeast then
            position.x = position.x + direction
            position.y = position.y - direction
            extreme_positions.max.x = max_range + higher_width - 1
            extreme_positions.min.x = min_range + higher_width - 1
            extreme_positions.max.y = -max_range - lower_height
            extreme_positions.min.y = -min_range - lower_height
            x_changes = true
            y_changes = true
        elseif arms[update .. "_direction"] == defines.direction.east then
            position.x = position.x + direction
            extreme_positions.max.x = max_range + higher_width - 1
            extreme_positions.min.x = min_range + higher_width - 1
            x_changes = true
        elseif arms[update .. "_direction"] == defines.direction.southeast then
            position.x = position.x + direction
            position.y = position.y + direction
            extreme_positions.max.x = max_range + higher_width - 1
            extreme_positions.min.x = min_range + higher_width - 1

            extreme_positions.max.y = max_range + higher_height - 1
            extreme_positions.min.y = min_range + higher_height - 1
            x_changes = true
            y_changes = true
        elseif arms[update .. "_direction"] == defines.direction.south then
            position.y = position.y + direction
            extreme_positions.max.y = max_range + higher_height - 1
            extreme_positions.min.y = min_range + higher_height - 1
            y_changes = true
        elseif arms[update .. "_direction"] == defines.direction.southwest then
            position.x = position.x - direction
            position.y = position.y + direction

            extreme_positions.min.x = -min_range - lower_width
            extreme_positions.max.x = -max_range - lower_width

            extreme_positions.max.y = max_range + higher_height - 1
            extreme_positions.min.y = min_range + higher_height - 1

            x_changes = true
            y_changes = true
        elseif arms[update .. "_direction"] == defines.direction.west then
            position.x = position.x - direction
            extreme_positions.max.x = -max_range - lower_width
            extreme_positions.min.x = -min_range - lower_width
            x_changes = true
        elseif arms[update .. "_direction"] == defines.direction.northwest then
            position.x = position.x - direction
            position.y = position.y - direction
            extreme_positions.max.x = -max_range - lower_width
            extreme_positions.min.x = -min_range - lower_width

            extreme_positions.max.y = -max_range - lower_height
            extreme_positions.min.y = -min_range - lower_height
            x_changes = true
            y_changes = true
        end

        if x_changes then
            if position.x < -max_range - lower_width or position.x > max_range + higher_width - 1 then
                position.x = extreme_positions.min.x
            elseif position.x > -min_range - lower_width and position.x < min_range + higher_width - 1 then
                position.x = extreme_positions.max.x
            elseif arms[update .. "_direction"] ~= inserter_functions.calculate_arm_direction(inserter, position) then
                position.x = extreme_positions.max.x
            end
        end

        if y_changes then
            if position.y < -max_range - lower_height or position.y > max_range + higher_height - 1 then
                position.y = extreme_positions.min.y
            elseif position.y > -min_range - lower_height and position.y < min_range + higher_height - 1 then
                position.y = extreme_positions.max.y
            elseif arms[update .. "_direction"] ~= inserter_functions.calculate_arm_direction(inserter, position) then
                position.y = extreme_positions.max.y
            end
        end

        arms[update] = position
        if inserter_functions.should_cell_be_enabled(inserter, arms[update]) then
            inserter_functions.set_arm_positions(arms, inserter)
        end
    end
end

local function on_offset_adjust(event)
    local player = game.get_player(event.player_index)
    assert(player, "[control.lua:on_offset_adjust] Player is nil")
    local inserter = player.selected

    if inserter == nil or inserter.valid == false then
        return
    end



    if inserter_functions.is_inserter(inserter) then
        assert(inserter, "[control.lua:on_offset_adjust] Inserter is nil")
        ---@diagnostic disable-next-line: param-type-mismatch
        if not offset_selector then
            player.create_local_flying_text({
                position = inserter.position,
                text = { "flying-text-smart-inserters.offset-selector-is-disabled" },
                color = { 0.8, 0.8, 0.8 }
            })
            return
        ---@diagnostic disable-next-line: param-type-mismatch
        elseif not technology_functions.check_offset_tech(inserter.force) then
            player.create_local_flying_text({
                position = inserter.position,
                text = { "flying-text-smart-inserters.required-technology-missing", "technology-name.si-unlock-offsets" },
                color = { 0.8, 0.8, 0.8 }
            })
            return
        end
        assert(inserter, "[control.lua:on_offset_adjust] Inserter is nil")
        local arms = inserter_functions.get_arm_positions(inserter)
        local update = string.find(event.input_name, "d", 17, true) == 17 and "drop" or "pickup"
        local position = util.copy(arms[update .. "_offset"])

        if arms[update .. "_direction"] == defines.direction.north then
            position.y = position.y > 0.5 and 0.25 or 0.75
            position.x = 0.5
        elseif arms[update .. "_direction"] == defines.direction.northeast then
            local x = position.x > 0.5 and 0.25 or 0.75
            local y = x == 0.75 and 0.25 or 0.75
            position.x = x
            position.y = y
        elseif arms[update .. "_direction"] == defines.direction.east then
            position.y = 0.5
            position.x = position.x > 0.5 and 0.25 or 0.75
        elseif arms[update .. "_direction"] == defines.direction.southeast then
            local new = position.x > 0.5 and 0.25 or 0.75
            position.x = new
            position.y = new
        elseif arms[update .. "_direction"] == defines.direction.south then
            position.y = position.y > 0.5 and 0.25 or 0.75
            position.x = 0.5
        elseif arms[update .. "_direction"] == defines.direction.southwest then
            local x = position.x > 0.5 and 0.25 or 0.75
            local y = x == 0.75 and 0.25 or 0.75
            position.x = x
            position.y = y
        elseif arms[update .. "_direction"] == defines.direction.west then
            position.y = 0.5
            position.x = position.x > 0.5 and 0.25 or 0.75
        elseif arms[update .. "_direction"] == defines.direction.northwest then
            local new = position.x > 0.5 and 0.25 or 0.75
            position.x = new
            position.y = new
        end

        old = arms[update .. "_offset"]
        arms[update .. "_offset"] = position
        inserter_functions.set_arm_positions(arms, inserter)
    end
end

-- To check if the player placed an in world selector blueprint
local function on_built_entity(event)
    local entity = event.created_entity or event.entity
    if not (entity and entity.valid) then
        return
    end
    if entity.name ~= "entity-ghost" or (entity.ghost_name ~= "si-in-world-drop-entity" and entity.ghost_name ~= "si-in-world-pickup-entity") then
        return
    end
    if event.player_index == nil then
        entity.destroy()
        return
    end

    storage_functions.ensure_data(event.player_index)
    local player = game.get_player(event.player_index)
    if player == nil then return end
    local inserter = storage.SI_Storage[event.player_index].selected_inserter.inserter
    if inserter == nil or inserter.valid == false then
        return
    end
    local slim = inserter_functions.is_slim(inserter)
    local update = string.find(entity.ghost_name, "d", 13) == 13 and "drop" or "pickup"
    local arm_positions = inserter_functions.get_arm_positions(inserter)
    arm_positions[update] = math2d.position.subtract(entity.position, inserter.position)
    arm_positions[update].x = arm_positions[update].x - (inserter.tile_width ~= 1 and 0.5 or 0)
    arm_positions[update].y = arm_positions[update].y - (inserter.tile_height ~= 1 and 0.5 or 0)
    local check_directional_slim = true

    if (directional_inserters and not slim) or (directional_slim_inserters and slim) then
        if inserter.direction == defines.direction.north then
            if arm_positions[update].y < 0 then
                check_directional_slim = ("pickup" == update)
            else
                check_directional_slim = ("drop" == update)
            end
        elseif inserter.direction == defines.direction.south then
            if arm_positions[update].y < 0 then
                check_directional_slim = ("drop" == update)
            else
                check_directional_slim = ("pickup" == update)
            end
        elseif inserter.direction == defines.direction.east then
            if arm_positions[update].x < 0 then
                check_directional_slim = ("drop" == update)
            else
                check_directional_slim = ("pickup" == update)
            end
        elseif inserter.direction == defines.direction.west then
            if arm_positions[update].x < 0 then
                check_directional_slim = ("pickup" == update)
            else
                check_directional_slim = ("drop" == update)
            end
        end
    end

    if inserter_functions.should_cell_be_enabled(inserter, arm_positions[update]) and check_directional_slim then
        inserter_functions.set_arm_positions(arm_positions, inserter)
    else
        player.create_local_flying_text({
            position = inserter.position,
            text = { "flying-text-smart-inserters.invalid-position" },
            color = { 0.8, 0.8, 0.8 }
        })
    end
    entity.destroy()
end

-- To check if the player destroyed an inserter to clear the in world selector
local function on_entity_destroyed(event)
    if not (event.entity and event.entity.valid and inserter_functions.is_inserter(event.entity)) then
        return
    end

    if storage.SI_Storage and storage.SI_Storage["inserter_connected_to_circuit_networks"] then
        local circuit_key = event.entity.name .. serpent.line(event.entity.position)
        storage.SI_Storage["inserter_connected_to_circuit_networks"][circuit_key] = nil
    end
    
    local target_pos = event.entity.position
    if not storage.SI_Storage then
        return
    end
    for player_index, player_data in pairs(storage.SI_Storage) do
        if type(player_index) == "number" and type(player_data) == "table"
            and player_data.selected_inserter
            and player_data.selected_inserter.inserter
            and player_data.selected_inserter.inserter.valid then
            if math2d.position.equal(player_data.selected_inserter.inserter.position, target_pos) then
                local player = game.get_player(player_index)
                if player then
                    player_functions.safely_change_cursor(player)
                end
                world_editor.clear_positions(player_index)
                player_data.selected_inserter.inserter = nil
                player_data.is_selected = false
            end
        end
    end
end

local function on_gui_checked_state_changed(event)
    local element = event.element
    if not element or not element.valid then return end
    if element.get_mod() == "Smart_Inserters" and element.type == "checkbox" then
        local player_index = event.player_index
        if storage.SI_Storage and storage.SI_Storage[player_index] then
            local active_idx = storage.SI_Storage[player_index].active_preset_index
            local preset = storage.SI_Storage[player_index].presets[active_idx]
            if preset and preset.settings[element.name] ~= nil then
                preset.settings[element.name] = element.state
            end
        end
    end
end

local function on_in_world_editor(event)
    local player = game.get_player(event.player_index)
    local update = string.find(event.input_name, "d", 48) == 48 and "drop" or "pickup"
    storage_functions.ensure_data(event.player_index)
    if player == nil then return end

    if player.cursor_stack and player.cursor_stack.valid_for_read and player.cursor_stack.is_blueprint then
        local changing = string.find(player.cursor_stack.name, "d", 13) == 13 and "drop" or "pickup"
        if changing == update then
            player_functions.safely_change_cursor(player)
            world_editor.clear_positions(event.player_index)
            return
        else
            player_functions.safely_change_cursor(player, "si-in-world-" .. update .. "-changer")
            player_functions.configure_pickup_drop_changer(player, update)
            return
        end
    end

    if player.selected and inserter_functions.is_inserter(player.selected) and player.selected.position and si_util.check_blacklist(player.selected) then
        world_editor.draw_positions(event.player_index, player.selected)
        player_functions.safely_change_cursor(player, "si-in-world-" .. update .. "-changer")
        player_functions.configure_pickup_drop_changer(player, update)
    end
end

-- To check if the player destroyes out blueprint
local function on_player_cursor_stack_changed(event)
    local player = game.get_player(event.player_index)
    if player ~= nil and player.cursor_stack and player.cursor_stack.valid_for_read and player.cursor_stack.is_blueprint then
        if player.cursor_stack.name == "si-in-world-drop-changer" or player.cursor_stack.name == "si-in-world-pickup-changer" then
            return
        end
    else
        world_editor.clear_positions(event.player_index)
    end
end


local function on_circuit_network_changed(event)
    if not (storage.SI_Storage and storage.SI_Storage["enable_circuit_control"]) then return end
    local entity = event.entity
    if not (entity and entity.valid and inserter_functions.is_inserter(entity)) then return end

    storage.SI_Storage["inserter_connected_to_circuit_networks"] = storage.SI_Storage["inserter_connected_to_circuit_networks"] or {}
    local key = entity.name .. serpent.line(entity.position)

    if event.yafla_removed then
        storage.SI_Storage["inserter_connected_to_circuit_networks"][key] = nil
        return
    end

    storage.SI_Storage["inserter_connected_to_circuit_networks"][key] = {
        inserter_name = entity.name,
        inserter_position = entity.position,
        inserter_surface = entity.surface.index
    }
end

-- ------------------------------
-- Event Handlers registration
-- ------------------------------

-- Player and Init events
script.on_init(on_init)                                              --[DONE]
script.on_configuration_changed(on_configuration_changed)            --[DONE]
script.on_event(defines.events.on_player_created, on_player_created) --[DONE]
script.on_event(defines.events.on_cutscene_cancelled, welcome)       --[DONE]
script.on_event(defines.events.on_cutscene_finished, welcome)        --[DONE]

-- Gui events
script.on_event(defines.events.on_gui_opened, on_gui_opened)                                 --[DONE]
script.on_event(defines.events.on_gui_closed, on_gui_closed)                                 --[DONE]
script.on_event(defines.events.on_gui_checked_state_changed, on_gui_checked_state_changed)
script.on_event(events.on_inserter_arm_changed, on_inserter_arm_changed)                     --[DONE]
script.on_event(defines.events.on_player_rotated_entity, on_player_rotated_entity)           --[PROBABLY INCOMPLETE]
script.on_event(defines.events.on_entity_settings_pasted, on_entity_settings_pasted)         --[PROBABLY INCOMPLETE]
script.on_event(defines.events.on_pre_entity_settings_pasted, on_pre_entity_settings_pasted) --[PROBABLY INCOMPLETE]

-- Shortcut events
script.on_event("smart-inserters-drop-rotate", on_rotation_adjust)                    --[DONE] [UNTESTED: SLIM DIRECTIONAL/SINGLE LINE INSERTER]
script.on_event("smart-inserters-drop-rotate-reverse", on_rotation_adjust)            --[DONE] [UNTESTED: SLIM DIRECTIONAL/SINGLE LINE INSERTER]
script.on_event("smart-inserters-drop-distance-adjust", on_distance_adjust)           --[DONE]
script.on_event("smart-inserters-drop-distance-adjust-reverse", on_distance_adjust)   --[DONE]
script.on_event("smart-inserters-drop-offset-adjust", on_offset_adjust)               --[DONE]
script.on_event("smart-inserters-pickup-rotate", on_rotation_adjust)                  --[UNTESTED] [UNTESTED: SLIM DIRECTIONAL/SINGLE LINE INSERTER]
script.on_event("smart-inserters-pickup-rotate-reverse", on_rotation_adjust)          --[UNTESTED] [UNTESTED: SLIM DIRECTIONAL/SINGLE LINE INSERTER]
script.on_event("smart-inserters-pickup-distance-adjust", on_distance_adjust)         --[UNTESTED]
script.on_event("smart-inserters-pickup-distance-adjust-reverse", on_distance_adjust) --[UNTESTED]
script.on_event("smart-inserters-pickup-offset-adjust", on_offset_adjust)             --[UNTESTED]

local ghost_filter = {
    {filter = "ghost_name", name = "si-in-world-drop-entity"},
    {filter = "ghost_name", name = "si-in-world-pickup-entity"}
}
local inserter_filter = {
    {filter = "type", type = "inserter"},
    {filter = "ghost_type", type = "inserter"}
}

-- World editor events
script.on_event(defines.events.on_built_entity, on_built_entity, ghost_filter)                                --[DONE]
script.on_event(defines.events.script_raised_built, on_built_entity, ghost_filter)                            --[DONE]
script.on_event(defines.events.script_raised_destroy, on_entity_destroyed, inserter_filter)                   --[DONE]
script.on_event(defines.events.on_player_mined_entity, on_entity_destroyed, inserter_filter)                  --[DONE]
script.on_event(defines.events.on_robot_mined_entity, on_entity_destroyed, inserter_filter)                   --[DONE]
script.on_event(defines.events.on_entity_died, on_entity_destroyed)                                           --[UNTESTED]
--script.on_event(defines.events.on_entity_destroyed, on_entity_destroyed)                                      --[UNTESTED]
script.on_event(defines.events.on_player_cursor_stack_changed, on_player_cursor_stack_changed)                --[DONE]
script.on_event("smart-inserters-in-world-inserter-configurator-pickup", on_in_world_editor)                  --[DONE]
script.on_event("smart-inserters-in-world-inserter-configurator-drop", on_in_world_editor)                    --[DONE]

-- Circuit control
script.on_event(defines.events.on_runtime_mod_setting_changed, on_runtime_mod_setting_changed) --[DONE]

-- Optimization
script.on_event(defines.events.on_research_finished, on_research_changes) --[TODO]
script.on_event(defines.events.on_research_reversed, on_research_changes) --[TODO]
script.on_event(custom_events.yafla_on_circuit_network_changed, on_circuit_network_changed) --[TODO]

-- TODO: optimize should cell be enabled
-- compatibility with renai trasportation
-- compatibility with ghost entity