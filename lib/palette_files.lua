local M = {}
local fileCounter = 0

function M.read(path)
  local opened, file, err = pcall(function()
    local handle, problem = io.open(path, "rb")
    return handle, problem
  end)
  if not opened then return nil, file end
  if not file then return nil, err end
  local bytes, readError = file:read("a")
  file:close()
  return bytes, readError
end

function M.exists(path)
  if app and app.fs then
    return app.fs.isFile(path) or app.fs.isDirectory(path)
  end
  local file = io.open(path, "rb")
  if not file then return false end
  file:close()
  return true
end

local function companionPath(path, suffix)
  fileCounter = fileCounter + 1
  local token = Uuid and tostring(Uuid()) or (os.time() .. "-" .. fileCounter)
  return path .. ".mps-" .. token .. suffix
end

function M.write(path, bytes)
  local file, err = io.open(path, "wb")
  if not file then return nil, err end
  local wrote, writeError = file:write(bytes)
  local closed, closeError = file:close()
  if not wrote or not closed then return nil, writeError or closeError end
  return true
end

function M.replace(path, suffix, overwrite, writeTemporary)
  if type(path) ~= "string" or path == "" then return nil, "Choose an output file." end
  if app and app.fs and app.fs.isDirectory(path) then
    return nil, "The selected filename is a directory: " .. path
  end
  if not overwrite and M.exists(path) then return nil, "The file already exists: " .. path end

  local temporary = companionPath(path, suffix)
  local ran, success, err = pcall(writeTemporary, temporary)
  if not ran or not success then
    os.remove(temporary)
    return nil, "Cannot write " .. path .. ": " .. tostring(ran and err or success)
  end
  if not overwrite and M.exists(path) then
    os.remove(temporary)
    return nil, "The file already exists: " .. path
  end

  local moved, moveError, moveCode = os.rename(temporary, path)
  if not moved and moveCode ~= 13 and overwrite and M.exists(path) then
    -- Windows rename cannot replace an existing file. Keep the previous
    -- contents in a sibling backup until installing the new file succeeds.
    local backup = companionPath(path, ".backup")
    local backedUp, backupError = os.rename(path, backup)
    if backedUp then
      if not M.exists(path) then
        moved, moveError = os.rename(temporary, path)
      end
      if moved then
        os.remove(backup)
      else
        local restored = not M.exists(path) and os.rename(backup, path)
        if not restored then
          moveError = tostring(moveError) .. " Previous contents are saved in " .. backup
        end
      end
    else
      moveError = backupError
    end
  end
  if not moved then
    os.remove(temporary)
    return nil, "Cannot replace " .. path .. ": " .. tostring(moveError)
  end
  return true
end

return M
