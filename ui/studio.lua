return function(load)
  local project = load("lib/project.lua")
  local palette = load("lib/palette.lua")
  local exporter = load("lib/export.lua")
  local ramp = load("lib/ramp.lua")
  local munsell = load("lib/munsell.lua")
  local asepritePalette = load("ui/aseprite_palette.lua")
  local settings = load("ui/settings.lua")

  local Studio = {}
  Studio.__index = Studio
  local TITLE = "Material Palette Studio"
  local EMPTY_MATERIAL = "No materials"
  local EMPTY_SHADE = "No shades"
  local SWATCHES_PER_ROW = 16

  local function trim(text)
    return (text or ""):match("^%s*(.-)%s*$")
  end

  local function shortLabel(text, limit)
    text = text:gsub("[%c]", " ")
    local cutoff = utf8.offset(text, limit + 1)
    if cutoff then return text:sub(1, cutoff - 1) .. "..." end
    return text
  end

  local function confirm(title, text, button)
    return app.alert{title=title, text=text, buttons={button, "Cancel"}} == 1
  end

  local function report(error)
    app.alert{title=TITLE, text=error}
  end

  local function offsetLabel(offset)
    if offset == 0 then return "Base" end
    return string.format("%+d", offset)
  end

  local function describeHvc(hvc)
    local hue = munsell.hueNotation(hvc.hue)
    if not hvc.hue then return string.format("%s %.2f", hue, hvc.value) end
    return string.format("%s %.2f/%.2f", hue, hvc.value, hvc.chroma)
  end

  local function pickDrawingColor(event)
    if event.color then
      if event.button == MouseButton.RIGHT then
        app.bgColor = event.color
      else
        app.fgColor = event.color
      end
    end
  end

  local function swatches(shades)
    local colors = {}
    for _, shade in ipairs(shades) do
      colors[#colors + 1] = asepritePalette.color(shade.rgb)
    end
    return colors
  end

  local function fileDialog(parent, title, action, initial, extension, save)
    local picker = Dialog{title=title, parent=parent}
    local path
    picker:file{
      id="path", title=title, filename=initial, entry=true, save=save,
      filetypes={extension},
    }
    picker:button{text=action, focus=true, onclick=function()
      local selected = trim(picker.data.path)
      if selected == "" or app.fs.fileName(selected) == "" or app.fs.isDirectory(selected) then
        report("Choose a file.")
        return
      end
      if save and app.fs.fileExtension(selected) == "" then selected = selected .. "." .. extension end
      if app.fs.fileExtension(selected):lower() ~= extension then
        report("Choose a ." .. extension .. " file.")
        return
      end
      path = app.fs.normalizePath(selected)
      picker:close()
    end}
    picker:button{text="Cancel"}
    picker:show()
    return path
  end

  function Studio:activeMaterial()
    return self.project.materials[self.selectedMaterial]
  end

  function Studio:remember(path)
    self.preferences.lastProjectPath = path
    if self.savePreferences then
      local called, ok, err = pcall(self.savePreferences)
      if not called or ok == false or (ok == nil and err) then
        app.tip("Could not remember the last palette project.")
      end
    end
  end

  function Studio:generatePreview(material, source)
    return project.preview(source or self.project, material, self.generate, self.generator)
  end

  function Studio:currentPreview()
    if self.previewDirty then
      local material = self:activeMaterial()
      self.preview = material and self:generatePreview(material)
      self.previewDirty = false
    end
    return self.preview
  end

  function Studio:markDirty()
    self.dirty = true
    self.dialog:modify{title=TITLE .. " *"}
  end

  function Studio:refreshMaterialList()
    local options = {}
    for index, material in ipairs(self.project.materials) do
      options[index] = string.format("%d. %s", index, shortLabel(material.name, 46))
    end
    self.materialOptions = options
    local initial = options[self.selectedMaterial] or EMPTY_MATERIAL
    self.updating = true
    self.dialog:modify{
      id="materials", options=#options > 0 and options or {EMPTY_MATERIAL},
      option=initial, enabled=#options > 0,
    }
    self.updating = false
  end

  function Studio:refreshDocumentActions()
    local available, reason = asepritePalette.availability(app.sprite)
    local hasRamp = self:activeMaterial() ~= nil
    local hasMaster = hasRamp
    for _, custom in ipairs(self.project.customColors) do
      if custom.includeInMaster then hasMaster = true end
    end

    for _, id in ipairs({"rampAppend", "rampReplace"}) do
      self.dialog:modify{id=id, enabled=available and hasRamp}
    end
    for _, id in ipairs({"masterAppend", "masterReplace"}) do
      self.dialog:modify{id=id, enabled=available and hasMaster}
    end
    self.dialog:modify{id="masterPreview", enabled=hasMaster}
    self.dialog:modify{id="masterExport", enabled=hasMaster}
    self.dialog:modify{id="documentStatus", text=available and "" or reason, visible=not available}
  end

  function Studio:drawInspection()
    local offset = self.selectedOffset
    local material = self:activeMaterial()
    local shade = self.shadesAt[offset]
    local text = "Select a material to see its ramp."
    if shade then
      local color = asepritePalette.color(shade.rgb)
      local hvc = self.model:fromRGB(shade.rgb)
      text = string.format("%s  RGB %d %d %d  |  Munsell ~ %s", shade.rgb,
        color.red, color.green, color.blue, describeHvc(hvc))
    elseif material then
      text = "This offset has no generated color."
    end
    self.dialog:modify{id="inspection", text=text}
    self.dialog:modify{
      id="editShade", enabled=material ~= nil and offset ~= 0,
      text=material and material.manualShades[string.format("%d", offset)] and "Edit lock" or "Lock shade",
    }
    self.dialog:modify{
      id="unlockShade", enabled=material ~= nil and material.manualShades[string.format("%d", offset)] ~= nil,
    }
  end

  function Studio:selectShade(offset, updateWidget)
    self.selectedOffset = offset
    if updateWidget then
      self.updating = true
      self.dialog:modify{id="offset", option=self.offsetOptions[offset]}
      self.updating = false
    end
    self:drawInspection()
  end

  function Studio:drawPreview()
    local material = self:activeMaterial()
    local preview = self:currentPreview()
    local options, swatches = {}, {}
    local shadesAt, offsetOptions, optionOffsets = {}, {}, {}
    local snapshot, diagnosticText, defaultsText = "", "", ""
    local diagnostics, lockedOffsets = {}, {}
    if preview then
      local resolved = project.resolveSettings(self.project, material)
      defaultsText = settings.summary(resolved)
      for _, shade in ipairs(preview.shades) do
        shadesAt[shade.offset] = shade
        swatches[#swatches + 1] = asepritePalette.color(shade.rgb)
      end
      local inactive = 0
      for key in pairs(material.manualShades) do
        local offset = tonumber(key)
        if offset < -resolved.shadow.count or offset > resolved.highlight.count then
          inactive = inactive + 1
        end
      end
      for offset = -resolved.shadow.count, resolved.highlight.count do
        local shade = shadesAt[offset]
        local label = offsetLabel(offset)
        if shade then label = label .. "  " .. shade.rgb else label = label .. "  Unavailable" end
        if material.manualShades[string.format("%d", offset)] then
          label = label .. "  (locked)"
          lockedOffsets[#lockedOffsets + 1] = offsetLabel(offset)
        end
        options[#options + 1] = label
        offsetOptions[offset], optionOffsets[label] = label, offset
      end
      local status = project.previewStatus(self.project, material, preview)
      local statuses = {
        missing="Live preview",
        changed="Live preview differs from kept ramp",
        current="Live preview matches kept ramp",
      }
      snapshot = statuses[status] or ""
      for _, diagnostic in ipairs(preview.diagnostics) do
        diagnostics[#diagnostics + 1] = diagnostic.message
      end
      if inactive > 0 then
        diagnostics[#diagnostics + 1] = string.format(
          "%d locked offset(s) are inactive at these counts.", inactive)
      end
      if #diagnostics > 0 then diagnosticText = string.format("%d ramp notice(s)", #diagnostics) end
    end

    self.shadesAt, self.offsetOptions, self.optionOffsets = shadesAt, offsetOptions, optionOffsets
    self.diagnostics = diagnostics
    local requested = self.selectedOffset
    if not offsetOptions[requested] then self.selectedOffset = 0 end
    self.updating = true
    self.dialog:modify{id="ramp", colors=swatches, visible=#swatches > 0}
    self.dialog:modify{id="lockedOffsets", text=table.concat(lockedOffsets, ", "),
      visible=#lockedOffsets > 0}
    self.dialog:modify{
      id="offset", options=#options > 0 and options or {EMPTY_SHADE},
      option=offsetOptions[self.selectedOffset] or EMPTY_SHADE, enabled=material ~= nil,
    }
    self.dialog:modify{id="snapshot", text=snapshot, visible=material ~= nil}
    self.dialog:modify{id="rampSettingsSummary", text=defaultsText, visible=material ~= nil}
    self.dialog:modify{id="rampNotices", text=diagnosticText, visible=#diagnostics > 0}
    self.dialog:modify{id="showNotices", visible=#diagnostics > 0}
    self.dialog:modify{id="keepRamp", enabled=preview ~= nil
      and project.previewStatus(self.project, material, preview) ~= "current"}
    self.updating = false
    self:drawInspection()
  end

  function Studio:refreshMaterial()
    local material = self:activeMaterial()
    self.selectedOffset = 0
    self.previewDirty = true
    self.updating = true
    if material then
      self.dialog:modify{id="base", color=asepritePalette.color(material.baseRgb)}
    end
    self.dialog:modify{id="reactivity",
      value=material and material.reactivity or project.defaultReactivity,
      enabled=material ~= nil}
    self.dialog:modify{id="tonalContrast",
      value=material and material.tonalContrast or project.defaultTonalContrast,
      enabled=material ~= nil}
    self.dialog:modify{
      id="materialCategory",
      text=material and shortLabel(material.category or "", 46) or "",
      visible=material ~= nil and trim(material.category) ~= "",
    }
    for _, id in ipairs({"materialDetails", "duplicate", "delete", "base",
        "useForeground", "rampSettings", "inherit", "rampExport", "regenerateAll"}) do
      self.dialog:modify{id=id, enabled=material ~= nil}
    end
    self.updating = false
    self:drawPreview()
    self:refreshDocumentActions()
  end

  function Studio:refreshProject()
    self.updating = true
    local dialog = self.dialog
    dialog:modify{id="projectName", text=self.project.projectName}
    dialog:modify{id="dark", color=asepritePalette.color(self.project.lighting.dark)}
    dialog:modify{id="light", color=asepritePalette.color(self.project.lighting.light)}
    dialog:modify{id="defaultsSummary", text=settings.summary(self.project.defaults)}
    dialog:modify{title=self.dirty and TITLE .. " *" or TITLE}
    self.updating = false
    self:refreshMaterialList()
    self:refreshMaterial()
  end

  function Studio:previewAfterEdit(immediate)
    if not self.dirty then self:markDirty() end
    self.previewDirty = true
    self.previewTimer:stop()
    if immediate then
      self:drawPreview()
    else
      self.previewTimer:start()
    end
  end

  function Studio:editMaterial(creating)
    local material = self:activeMaterial()
    local foreground = app.fgColor
    local base = creating and (foreground and asepritePalette.hex(foreground) or "#808080")
      or material.baseRgb
    local prompt = Dialog{title=creating and "New Material" or "Material Details", parent=self.dialog}
    prompt:entry{id="name", label="Name", text=creating and "" or material.name}
    prompt:entry{id="category", label="Category", text=creating and "" or (material.category or "")}
    if creating then prompt:color{id="base", label="Base color", color=asepritePalette.color(base)} end
    prompt:button{text=creating and "Create" or "Apply", focus=true, onclick=function()
      local data = prompt.data
      local name = trim(data.name)
      if name == "" then
        report("Enter a material name.")
        return
      end
      if creating then
        material = project.newMaterial(self.project, name, asepritePalette.hex(data.base))
        self.selectedMaterial = #self.project.materials
      else
        material.name = name
      end
      material.category = trim(data.category)
      self:markDirty()
      prompt:close()
      self:refreshMaterialList()
      self:refreshMaterial()
    end}
    prompt:button{text="Cancel"}
    prompt:show()
  end

  function Studio:editShade()
    local material = self:activeMaterial()
    local offset = self.selectedOffset
    if not material or offset == 0 then return end
    local key = string.format("%d", offset)
    local shade = self.shadesAt[offset]
    local rgb = material.manualShades[key] or (shade and shade.rgb) or material.baseRgb
    local prompt = Dialog{title="Lock Shade " .. offsetLabel(offset), parent=self.dialog}
    prompt:color{id="rgb", label="Shade color", color=asepritePalette.color(rgb)}
    prompt:button{id="lock", text="Lock color", focus=true}
    prompt:button{text="Cancel"}
    prompt:show()
    if prompt.data.lock then
      material.manualShades[key] = asepritePalette.hex(prompt.data.rgb)
      self:previewAfterEdit()
      self:drawPreview()
    end
  end

  function Studio:keepRamp()
    local material = self:activeMaterial()
    local preview = self:currentPreview()
    if not preview then return end
    local status = project.previewStatus(self.project, material, preview)
    if status == "current" then return end
    if status == "changed" and not confirm("Keep Material Ramp",
        "Replace the previously kept ramp for " .. shortLabel(material.name, 56) .. "?", "Keep ramp") then
      return
    end
    project.acceptPreview(material, preview)
    self:markDirty()
    self:drawPreview()
  end

  function Studio:regenerateAll()
    local previews = project.previewAll(self.project, self.generate, self.generator)
    local changed, missing = 0, 0
    local options, selected = {}, math.max(1, self.selectedMaterial)
    for index, material in ipairs(self.project.materials) do
      local status = project.previewStatus(self.project, material, previews[index])
      if status == "changed" then changed = changed + 1 end
      if status == "missing" then missing = missing + 1 end
      options[index] = string.format("%d. %s", index, shortLabel(material.name, 46))
    end

    local compare = Dialog{title="Regenerate Material Library", parent=self.dialog}
    compare:label{text=string.format("%d changed  |  %d new  |  %d unchanged",
      changed, missing, #previews - changed - missing)}
    local function display(index)
      local material, preview = self.project.materials[index], previews[index]
      local saved = material.generated and material.generated.shades or {}
      compare:modify{id="kept", colors=swatches(saved), visible=#saved > 0}
      compare:modify{id="live", colors=swatches(preview.shades)}
      compare:modify{id="compareStatus", text=string.format("%d kept shade(s)  |  %d ramp notice(s)",
        #saved, #preview.diagnostics)}
    end
    compare:combobox{id="material", label="Material", options=options, option=options[selected],
      onchange=function()
        local entry = compare.data.material
        if entry then display(tonumber(entry:match("^%d+"))) end
      end}
    compare:shades{id="kept", label="Kept ramp", onclick=pickDrawingColor}
    compare:shades{id="live", label="New preview", onclick=pickDrawingColor}
    compare:label{id="compareStatus"}
    compare:label{text="Keep all ramps to use these previews in the next project save."}
    compare:button{id="keep", text="Keep all ramps", enabled=changed + missing > 0}
    compare:button{text="Cancel", focus=true}
    display(selected)
    compare:show{autoscrollbars=true}
    if compare.data.keep then
      project.acceptAll(self.project, previews, self.generator)
      self:markDirty()
      self:drawPreview()
    end
  end

  function Studio:editCustomColors()
    local window = Dialog{title="Custom Colors", parent=self.dialog}
    local colors = self.project.customColors
    local selected, options, refreshing = 1, {}, false
    local function refresh()
      options = {}
      for index, custom in ipairs(colors) do
        local excluded = custom.includeInMaster and "" or " (excluded)"
        options[index] = string.format("%d. %s  %s%s", index,
          shortLabel(custom.name, 36), custom.rgb, excluded)
      end
      local active = colors[selected]
      refreshing = true
      window:modify{id="colors", options=#options > 0 and options or {"No custom colors"},
        option=options[selected] or "No custom colors", enabled=active ~= nil}
      window:modify{id="swatch", colors=active and {asepritePalette.color(active.rgb)} or {},
        visible=active ~= nil}
      window:modify{id="edit", enabled=active ~= nil}
      window:modify{id="delete", enabled=active ~= nil}
      refreshing = false
    end
    local function edit(adding)
      local custom = colors[selected]
      local field = Dialog{title=adding and "Add Custom Color" or "Edit Custom Color", parent=window}
      field:entry{id="name", label="Name", text=adding and "" or custom.name}
      field:color{id="rgb", label="Color",
        color=adding and (app.fgColor or asepritePalette.color("#808080"))
          or asepritePalette.color(custom.rgb)}
      field:check{id="include", text="Include in master", selected=adding or custom.includeInMaster}
      field:button{text=adding and "Add" or "Apply", focus=true, onclick=function()
        local data = field.data
        local name = trim(data.name)
        if name == "" then
          report("Enter a color name.")
          return
        end
        if adding then
          selected = #colors + 1
        end
        colors[selected] = {name=name, rgb=asepritePalette.hex(data.rgb), includeInMaster=data.include}
        self:markDirty()
        field:close()
        refresh()
      end}
      field:button{text="Cancel"}
      field:show()
    end
    window:combobox{id="colors", label="Color", options={"No custom colors"}, onchange=function()
      if refreshing then return end
      local index = tonumber(window.data.colors:match("^%d+"))
      if not index then return end
      selected = index
      window:modify{id="swatch", colors={asepritePalette.color(colors[index].rgb)}}
    end}
    window:shades{id="swatch", label="Swatch", onclick=pickDrawingColor}
    window:button{text="Add", onclick=function() edit(true) end}
    window:button{id="edit", text="Edit", onclick=function() edit(false) end}
    window:button{id="delete", text="Delete", onclick=function()
      if not confirm("Delete Custom Color", "Delete this color from the library?", "Delete") then
        return
      end
      table.remove(colors, selected)
      selected = math.max(1, math.min(selected, #colors))
      self:markDirty()
      refresh()
    end}
    window:button{text="Done", focus=true}
    refresh()
    window:show{autoscrollbars=true}
    self:refreshDocumentActions()
  end

  function Studio:buildPalette(master)
    if master then
      local previews = project.previewAll(self.project, self.generate, self.generator)
      return palette.buildMaster(self.project, previews)
    end
    return palette.buildRamp(self:activeMaterial(), self:currentPreview())
  end

  function Studio:showMaster()
    local result = self:buildPalette(true)
    local count = #result.colors
    local columns = result.columns or SWATCHES_PER_ROW
    local window = Dialog{title="Master Palette Preview", parent=self.dialog}
    local page, pages = 1, math.max(1, math.ceil(count / (2 * columns)))
    window:label{text=string.format("%d swatches  |  %d columns", count, columns)}
    window:newrow()
    window:shades{id="row1", onclick=pickDrawingColor}
    window:newrow()
    window:shades{id="row2", onclick=pickDrawingColor}
    window:newrow()
    window:label{id="page"}
    local function display()
      local start = (page - 1) * 2 * columns + 1
      for row = 1, 2 do
        local entries = {}
        for index = start, math.min(start + columns - 1, count) do
          entries[#entries + 1] = asepritePalette.color(result.colors[index])
        end
        start = start + columns
        window:modify{id="row" .. row, colors=entries, visible=#entries > 0}
      end
      window:modify{id="page", text=string.format("Page %d of %d", page, pages), visible=pages > 1}
      window:modify{id="previous", enabled=page > 1, visible=pages > 1}
      window:modify{id="next", enabled=page < pages, visible=pages > 1}
    end
    window:button{id="previous", text="Previous", onclick=function() page = page - 1; display() end}
    window:button{id="next", text="Next", onclick=function() page = page + 1; display() end}
    window:button{text="Close", focus=true}
    display()
    window:show{autoscrollbars=true}
  end

  function Studio:applyPalette(master, replace)
    local sprite = app.sprite
    local supported, reason = asepritePalette.availability(sprite)
    if not supported then
      report(reason)
      return
    end
    local kind = master and "master palette" or "material ramp"
    if replace and not confirm("Replace Sprite Palette",
        "Replace the active sprite palette with the " .. kind .. "?", "Replace palette") then
      return
    end
    local selected = self:buildPalette(master)
    local count, err = asepritePalette.apply(sprite, selected.colors, replace, master)
    if not count then
      report(err)
      return
    end
    if replace then
      app.tip(string.format("Replaced palette with %d color(s).", count))
    elseif count == 0 then
      app.tip("All of these colors are already in the palette.")
    else
      app.tip(string.format("Appended %d color(s) to the palette.", count))
    end
  end

  function Studio:exportPalette(master)
    local format = "gpl"
    if master then
      local choices = Dialog{title="Export Master Palette", parent=self.dialog}
      local selected
      local formats = {{"gpl", "GIMP Palette (.gpl)"}, {"json", "RGB JSON (.json)"},
        {"png", "PNG Strip (.png)"}}
      for _, option in ipairs(formats) do
        local key, label = option[1], option[2]
        choices:button{text=label, onclick=function() selected = key; choices:close() end}
        choices:newrow()
      end
      choices:button{text="Cancel", focus=true}
      choices:show()
      if not selected then return end
      format = selected
    end

    local title = master and self.project.projectName or self:activeMaterial().name
    local initial
    local relative = master and self.project.exportTargets and self.project.exportTargets[format]
    if self.path and relative then initial = project.resolveRelative(self.path, relative) end
    if not initial then
      local folder = self.path and app.fs.filePath(self.path) or app.fs.userDocsPath
      local stem = title:gsub("[^%w -]", "_"):gsub("%s+", "-"):lower()
      if stem == "" then stem = "palette" end
      initial = app.fs.joinPath(folder, stem .. (master and "-master." or "-ramp.") .. format)
    end

    local path = fileDialog(self.dialog, "Export " .. (master and "Master Palette" or "Material Ramp"),
      "Export", initial, format, true)
    if not path then return end
    if self.path and app.fs.normalizePath(path):lower() == app.fs.normalizePath(self.path):lower() then
      report("Choose a different filename. This is the open palette project.")
      return
    end
    local exists = app.fs.isFile(path)
    if exists and not confirm("Replace Export File", {"Overwrite this file?", path}, "Overwrite") then
      return
    end

    local result = self:buildPalette(master)
    local ok, err = exporter.write(path, format, result.colors, result.names, title, exists, nil, result.columns)
    if not ok then
      report(err)
      return
    end
    app.tip(string.format("Exported %d color(s) to %s.", #result.colors, app.fs.fileName(path)))
  end

  function Studio:saveProject(saveAs)
    local path = not saveAs and self.path or nil
    if trim(self.project.projectName) == "" then
      report("Enter a project name.")
      return false
    end
    if not path then
      local initial = self.path or app.fs.joinPath(app.fs.userDocsPath, "palette-project.json")
      path = fileDialog(self.dialog, "Save Palette Project", "Save", initial, "json", true)
      if not path then return false end
      if app.fs.isFile(path)
         and not confirm("Replace Project File", {"Overwrite this file?", path}, "Overwrite") then
        return false
      end
    end

    -- First-time saves include a generated ramp. Previously kept ramps are
    -- replaced only by Keep ramp or Keep all ramps.
    local snapshot = project.copy(self.project)
    for _, material in ipairs(snapshot.materials) do
      if not material.generated then
        project.acceptPreview(material, self:generatePreview(material, snapshot))
      end
    end
    local ok, err = project.save(snapshot, path)
    if not ok then
      report(err)
      return false
    end
    self.project = snapshot
    self.path, self.dirty = path, false
    self:remember(path)
    self:refreshProject()
    app.tip("Saved " .. app.fs.fileName(path))
    return true
  end

  function Studio:mayDiscard()
    if not self.dirty then return true end
    local choice = app.alert{
      title="Unsaved Palette Project", text="Save your changes before continuing?",
      buttons={"Save", "Discard changes", "Cancel"},
    }
    if choice == 1 then return self:saveProject(false) end
    return choice == 2
  end

  function Studio:loadProject(path)
    local opened, err = project.load(path)
    if not opened then return nil, err end
    self.project, self.path = opened, path
    self.selectedMaterial, self.selectedOffset, self.dirty = 1, 0, false
    self:remember(path)
    return true
  end

  function Studio:openProject()
    local initial = self.path or self.preferences.lastProjectPath
      or app.fs.joinPath(app.fs.userDocsPath, "palette-project.json")
    local path = fileDialog(self.dialog, "Open Palette Project", "Open", initial, "json", false)
    if not path or not self:mayDiscard() then return end
    local ok, err = self:loadProject(path)
    if not ok then
      report(err)
      return
    end
    self:refreshProject()
  end

  function Studio:newProject()
    if not self:mayDiscard() then return end
    self.project, self.path = project.new(self.generator), nil
    self.selectedMaterial, self.selectedOffset, self.dirty = 1, 0, false
    self:refreshProject()
  end

  function Studio:isOpen()
    return not self.closed
  end

  function Studio:focus()
    if self.closed then return end
    if self.reopenTimer and self.reopenTimer.isRunning then return end
    local bounds = self.dialog.bounds
    self.reopening = true
    self.dialog:close()
    self.reopening = false
    self.dialogVisible = true
    self.dialog:show{wait=false, bounds=bounds}
  end

  function Studio:close()
    if self.closed then return end
    self.closed = true
    self.previewTimer:stop()
    if self.reopenTimer then self.reopenTimer:stop() end
    if self.siteListener then app.events:off(self.siteListener) end
    if self.dialogVisible then self.dialog:close() end
  end

  function Studio:onDialogClose()
    self.dialogVisible = false
    if self.closed or self.reopening then return end
    if not self.dirty then
      self:close()
      return
    end

    -- Aseprite sends onclose after closing the native window. Restore it
    -- outside the event so Save or Cancel has a live parent dialog.
    self.reopenTimer = Timer{interval=0.02, ontick=function()
      self.reopenTimer:stop()
      if self.closed then return end
      self.dialogVisible = true
      self.dialog:show{wait=false}
      if self:mayDiscard() then self:close() end
    end}
    self.reopenTimer:start()
  end

  function Studio:buildDialog()
    local function guarded(action)
      return function(event)
        if self.updating then return end
        local ok, err = pcall(action, event)
        if not ok then
          self.updating = false
          report(tostring(err))
        end
      end
    end

    local dialog = Dialog{title=TITLE, resizeable=true, onclose=function() self:onDialogClose() end}
    self.dialog = dialog

    local function materialSlider(id, label, midpoint)
      dialog:slider{id=id, label=label, min=0, max=100, value=midpoint,
        onchange=guarded(function()
          local material = self:activeMaterial()
          local value = dialog.data[id]
          if not material or value == (material[id] or midpoint) then return end
          material[id] = value ~= midpoint and value or nil
          self:previewAfterEdit(true)
        end)}
    end

    dialog:button{text="New project", onclick=guarded(function() self:newProject() end)}
    dialog:button{text="Open", onclick=guarded(function() self:openProject() end)}
    dialog:button{text="Save", onclick=guarded(function() self:saveProject(false) end)}
    dialog:button{text="Save as", onclick=guarded(function() self:saveProject(true) end)}
    dialog:entry{id="projectName", label="Project", onchange=guarded(function()
      self.project.projectName = dialog.data.projectName
      self:markDirty()
    end)}
    for _, key in ipairs({"dark", "light"}) do
      dialog:color{id=key, label=key == "dark" and "Dark" or "Light", onchange=guarded(function()
        local value = asepritePalette.hex(dialog.data[key])
        if value ~= self.project.lighting[key] then
          self.project.lighting[key] = value
          self:previewAfterEdit()
        end
      end)}
    end
    dialog:label{id="defaultsSummary", label="Defaults"}
    dialog:button{text="Edit defaults", onclick=guarded(function()
      local nextSettings = settings.edit(dialog, self.project.defaults)
      if nextSettings then
        self.project.defaults = nextSettings
        self:markDirty()
        self:refreshProject()
      end
    end)}
    dialog:button{id="regenerateAll", text="Regenerate all", onclick=guarded(function()
      self:regenerateAll()
    end)}

    dialog:separator{text="Materials"}
    dialog:combobox{id="materials", label="Library", options={EMPTY_MATERIAL},
      onchange=guarded(function()
        local index = tonumber((dialog.data.materials or ""):match("^%d+"))
        if index and index ~= self.selectedMaterial then
          self.selectedMaterial = index
          self:refreshMaterial()
        end
      end)}
    dialog:button{text="New material", onclick=guarded(function() self:editMaterial(true) end)}
    dialog:button{id="materialDetails", text="Name / category", onclick=guarded(function()
      self:editMaterial(false)
    end)}
    dialog:button{id="duplicate", text="Duplicate", onclick=guarded(function()
      project.duplicateMaterial(self.project, self.selectedMaterial)
      self.selectedMaterial = self.selectedMaterial + 1
      self:markDirty()
      self:refreshMaterialList()
      self:refreshMaterial()
    end)}
    dialog:button{id="delete", text="Delete", onclick=guarded(function()
      local name = shortLabel(self:activeMaterial().name, 56)
      if not confirm("Delete Material", "Delete " .. name .. " and its locked shades?", "Delete") then
        return
      end
      project.removeMaterial(self.project, self.selectedMaterial)
      self.selectedMaterial = math.max(1, math.min(self.selectedMaterial, #self.project.materials))
      self:markDirty()
      self:refreshMaterialList()
      self:refreshMaterial()
    end)}
    dialog:label{id="materialCategory", label="Category"}
    dialog:color{id="base", label="Base", color=asepritePalette.color("#808080"),
      onchange=guarded(function()
        local material = self:activeMaterial()
        if material then
          local value = asepritePalette.hex(dialog.data.base)
          if value ~= material.baseRgb then
            material.baseRgb = value
            self:previewAfterEdit()
          end
        end
      end)}
    dialog:button{id="useForeground", text="Use foreground", onclick=guarded(function()
      self:activeMaterial().baseRgb = asepritePalette.hex(app.fgColor)
      self:previewAfterEdit()
      self:refreshMaterial()
    end)}
    materialSlider("reactivity", "Light response", project.defaultReactivity)
    dialog:label{text="0 Matte  /  100 Shiny"}
    materialSlider("tonalContrast", "Tonal contrast", project.defaultTonalContrast)
    dialog:label{text="0 Low  /  100 High"}
    dialog:label{id="rampSettingsSummary", label="Settings"}
    dialog:button{id="rampSettings", text="Edit ramp settings", onclick=guarded(function()
      local material = self:activeMaterial()
      local draft = project.copy(material)
      local overrides = settings.edit(dialog, self.project.defaults, material.overrides, function(candidate)
        draft.overrides = candidate
        return swatches(self:generatePreview(draft).shades)
      end)
      if overrides then
        material.overrides = overrides
        self:markDirty()
        self:refreshMaterial()
      end
    end)}
    dialog:button{id="inherit", text="Reset to defaults", onclick=guarded(function()
      local material = self:activeMaterial()
      material.overrides = {}
      material.reactivity = nil
      material.tonalContrast = nil
      self:markDirty()
      self:refreshMaterial()
    end)}

    dialog:shades{id="ramp", label="Ramp", mode="pick", onclick=guarded(function(event)
      if not event.color then return end
      pickDrawingColor(event)
      local rgb = asepritePalette.hex(event.color)
      local selected = self.shadesAt[self.selectedOffset]
      if selected and selected.rgb == rgb then return end
      for _, shade in ipairs(self:currentPreview().shades) do
        if shade.rgb == rgb then
          self:selectShade(shade.offset, true)
          return
        end
      end
    end)}
    dialog:label{id="lockedOffsets", label="Locked offsets"}
    dialog:combobox{id="offset", label="Shade", options={EMPTY_SHADE},
      onchange=guarded(function()
        local offset = self.optionOffsets[dialog.data.offset]
        if offset then self:selectShade(offset, false) end
      end)}
    dialog:label{id="inspection"}
    dialog:button{id="editShade", text="Lock shade", onclick=guarded(function() self:editShade() end)}
    dialog:button{id="unlockShade", text="Unlock shade", onclick=guarded(function()
      self:activeMaterial().manualShades[string.format("%d", self.selectedOffset)] = nil
      self:previewAfterEdit()
      self:drawPreview()
    end)}
    dialog:button{id="keepRamp", text="Keep ramp", onclick=guarded(function() self:keepRamp() end)}
    dialog:label{id="snapshot"}
    dialog:label{id="rampNotices"}
    dialog:button{id="showNotices", text="View notices", onclick=guarded(function()
      app.alert{title="Ramp Notices", text=self.diagnostics}
    end)}

    dialog:separator{text="Use Palette"}
    dialog:button{id="rampAppend", label="Ramp", text="Append", onclick=guarded(function()
      self:applyPalette(false, false)
    end)}
    dialog:button{id="rampReplace", text="Replace", onclick=guarded(function()
      self:applyPalette(false, true)
    end)}
    dialog:button{id="rampExport", text="Export GPL", onclick=guarded(function()
      self:exportPalette(false)
    end)}
    dialog:newrow()
    dialog:button{id="masterAppend", label="Master", text="Append", onclick=guarded(function()
      self:applyPalette(true, false)
    end)}
    dialog:button{id="masterReplace", text="Replace", onclick=guarded(function()
      self:applyPalette(true, true)
    end)}
    dialog:button{id="masterExport", text="Export", onclick=guarded(function()
      self:exportPalette(true)
    end)}
    dialog:label{id="documentStatus"}
    dialog:button{id="masterPreview", text="Master preview", onclick=guarded(function()
      self:showMaster()
    end)}
    dialog:button{text="Custom colors", onclick=guarded(function() self:editCustomColors() end)}
    dialog:button{text="Close", onclick=guarded(function()
      if self:mayDiscard() then self:close() end
    end)}

    self.previewTimer = Timer{interval=0.08, ontick=guarded(function()
      self.previewTimer:stop()
      if not self.closed then self:drawPreview() end
    end)}
    self.siteListener = app.events:on("sitechange", guarded(function()
      if not self.closed then self:refreshDocumentActions() end
    end))
  end

  local function open(context)
    local self = setmetatable({
      model=context.model,
      generator=context.generator,
      preferences=context.preferences or {},
      savePreferences=context.savePreferences,
      selectedMaterial=1,
      selectedOffset=0,
      generate=function(material, lighting, resolvedSettings)
        return ramp.generate(context.model, material, lighting, resolvedSettings)
      end,
    }, Studio)
    self.project = project.new(context.generator)
    local initialError
    local remembered = self.preferences.lastProjectPath
    if type(remembered) == "string" and remembered ~= "" and app.fs.isFile(remembered) then
      local called, ok, err = pcall(self.loadProject, self, remembered)
      if not called or not ok then initialError = tostring(err or ok) end
    end
    self:buildDialog()
    self:refreshProject()
    self.dialogVisible = true
    self.dialog:show{wait=false, autoscrollbars=true}
    if initialError then report(initialError) end
    return self
  end

  return {open=open}
end
