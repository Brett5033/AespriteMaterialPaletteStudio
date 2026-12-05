return function(load)
  local project = load("lib/project.lua")
  local M = {}
  local sides = {{"shadow", "Shadows", "Shadow contrast"}, {"highlight", "Highlights", "Highlight contrast"}}
  local fields = {
    {key="count", label="Count"},
    {key="valueStep", label="Value step"},
    {key="influence", label="Light / dark influence"},
    {key="curve", label="Influence exponent", advanced=true},
    {key="chromaMultiplier", label="Chroma multiplier", advanced=true},
  }
  local minStep, maxStep = table.unpack(project.settingBounds.valueStep)
  local stepRatio = maxStep / minStep

  local function contrastPosition(step)
    return math.floor(100 * math.log(step / minStep) / math.log(stepRatio) + 0.5)
  end

  local function readField(text, key, inheriting)
    if inheriting and text:match("^%s*$") then return nil, true end
    local value = tonumber(text)
    local bounds = project.settingBounds[key]
    return value, value ~= nil and value >= bounds[1] and value <= bounds[2]
      and (key ~= "count" or value % 1 == 0)
  end

  local function readSettings(data, inheriting)
    local result = {}
    for _, side in ipairs(sides) do
      local key, title = side[1], side[2]
      local values = {}
      for _, field in ipairs(fields) do
        local value, valid = readField(data[key .. field.key], field.key, inheriting)
        if not valid then
          local bounds = project.settingBounds[field.key]
          local numberType = field.key == "count" and "a whole number" or "a number"
          return nil, string.format("%s %s needs %s from %g through %g.",
            title, field.label:lower(), numberType, bounds[1], bounds[2])
        end
        values[field.key] = value
      end
      if next(values) then result[key] = values end
    end
    return result
  end

  function M.edit(parent, defaults, overrides, previewColors)
    local inheriting = overrides ~= nil
    local dialog = Dialog{
      parent=parent,
      title=inheriting and "Material Ramp Settings" or "Project Ramp Defaults",
    }
    local syncingStep = false
    local function refreshPreview()
      if previewColors then
        local candidate = readSettings(dialog.data, inheriting)
        if candidate then dialog:modify{id="rampPreview", colors=previewColors(candidate)} end
      end
    end
    if inheriting then
      dialog:label{text="Leave a field empty to inherit its project default."}
    end
    if previewColors then dialog:shades{id="rampPreview", label="Ramp preview"} end
    local advancedFields = {}
    dialog:check{id="advanced", text="Advanced controls", onclick=function()
      local visible = dialog.data.advanced
      for _, id in ipairs(advancedFields) do
        dialog:modify{id=id, visible=visible}
      end
    end}

    for _, side in ipairs(sides) do
      local key, title, contrastLabel = table.unpack(side)
      dialog:separator{text=title}
      for _, field in ipairs(fields) do
        local id = key .. field.key
        local default = defaults[key][field.key]
        local value = default
        if inheriting then value = (overrides[key] or {})[field.key] end
        local text = value == nil and "" or tostring(value)
        if value ~= nil and tonumber(text) ~= value then text = string.format("%.17g", value) end
        local contrastId = key .. "Contrast"
        local hasContrastSlider = inheriting and field.key == "valueStep"
        if hasContrastSlider then
          dialog:slider{id=contrastId, label=contrastLabel, min=0, max=100,
            value=contrastPosition(value or default), onchange=function()
              if syncingStep then return end
              local step = minStep * stepRatio ^ (dialog.data[contrastId] / 100)
              syncingStep = true
              dialog:modify{id=id, text=string.format("%.3g", step)}
              syncingStep = false
              refreshPreview()
            end}
          dialog:newrow()
        end
        dialog:entry{
          id=id,
          label=inheriting and string.format("%s (%g)", field.label, default) or field.label,
          text=text,
          visible=not field.advanced,
          onchange=function()
            if syncingStep then return end
            if hasContrastSlider then
              local step, valid = readField(dialog.data[id], field.key, inheriting)
              if valid then
                syncingStep = true
                dialog:modify{id=contrastId, value=contrastPosition(step or default)}
                syncingStep = false
              end
            end
            refreshPreview()
          end,
        }
        dialog:newrow()
        if field.advanced then advancedFields[#advancedFields + 1] = id end
      end
    end

    local result
    dialog:button{text="Apply", focus=true, onclick=function()
      local nextSettings, err = readSettings(dialog.data, inheriting)
      if not nextSettings then
        app.alert(err)
        return
      end
      result = nextSettings
      dialog:close()
    end}
    dialog:button{text="Cancel"}
    refreshPreview()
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
