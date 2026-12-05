return function(load)
  local project = load("lib/project.lua")
  local M = {}
  local sides = {{"shadow", "Shadows"}, {"highlight", "Highlights"}}
  local fields = {
    {key="count", label="Count"},
    {key="valueStep", label="Value step"},
    {key="influence", label="Light / dark influence"},
    {key="curve", label="Influence exponent", advanced=true},
    {key="chromaMultiplier", label="Chroma multiplier", advanced=true},
  }

  function M.edit(parent, defaults, overrides)
    local inheriting = overrides ~= nil
    local dialog = Dialog{
      parent=parent,
      title=inheriting and "Material Ramp Settings" or "Project Ramp Defaults",
    }
    if inheriting then
      dialog:label{text="Leave a field empty to inherit its project default."}
    end
    local advancedFields = {}
    dialog:check{id="advanced", text="Advanced controls", onclick=function()
      local visible = dialog.data.advanced
      for _, id in ipairs(advancedFields) do
        dialog:modify{id=id, visible=visible}
      end
    end}

    for _, side in ipairs(sides) do
      local key, title = side[1], side[2]
      dialog:separator{text=title}
      for _, field in ipairs(fields) do
        local id = key .. field.key
        local default = defaults[key][field.key]
        local value = inheriting and (overrides[key] or {})[field.key] or default
        if inheriting and not (overrides[key] or {})[field.key] then value = nil end
        dialog:entry{
          id=id,
          label=inheriting and string.format("%s (%g)", field.label, default) or field.label,
          text=value == nil and "" or tostring(value),
          visible=not field.advanced,
        }
        dialog:newrow()
        if field.advanced then advancedFields[#advancedFields + 1] = id end
      end
    end

    local result
    dialog:button{text="Apply", focus=true, onclick=function()
      local data = dialog.data
      local nextSettings = {}
      for _, side in ipairs(sides) do
        local key, title = side[1], side[2]
        local values = {}
        for _, field in ipairs(fields) do
          local entry = data[key .. field.key]:match("^%s*(.-)%s*$")
          if entry ~= "" or not inheriting then
            local value = tonumber(entry)
            local bounds = project.settingBounds[field.key]
            if not value or not (value >= bounds[1] and value <= bounds[2])
               or (field.key == "count" and value % 1 ~= 0) then
              local numberType = field.key == "count" and "a whole number" or "a number"
              app.alert(string.format("%s %s needs %s from %g through %g.",
                title, field.label:lower(), numberType, bounds[1], bounds[2]))
              return
            end
            values[field.key] = value
          end
        end
        if next(values) then nextSettings[key] = values end
      end
      result = nextSettings
      dialog:close()
    end}
    dialog:button{text="Cancel"}
    dialog:show{autoscrollbars=true}
    return result
  end

  function M.summary(values)
    local shadow, highlight = values.shadow, values.highlight
    return string.format("%d down / %d up  |  Steps %g / %g  |  Influence %g%% / %g%%",
      shadow.count, highlight.count, shadow.valueStep, highlight.valueStep,
      100 * shadow.influence, 100 * highlight.influence)
  end

  return M
end
