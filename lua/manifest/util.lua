--- Small helpers shared by the rest of manifest.nvim.

local M = {}

local TITLE = 'manifest.nvim'

--- Notify through the standard UI, tagged so the source is obvious.
---@param msg string
---@param level integer|nil one of `vim.log.levels`, defaults to INFO
M.notify = function(msg, level)
  vim.notify(msg, level or vim.log.levels.INFO, { title = TITLE })
end

---@param msg string
M.info = function(msg)
  M.notify(msg, vim.log.levels.INFO)
end

---@param msg string
M.warn = function(msg)
  M.notify(msg, vim.log.levels.WARN)
end

---@param msg string
M.err = function(msg)
  M.notify(msg, vim.log.levels.ERROR)
end

--- Strip surrounding whitespace.
---@param s string
---@return string
M.trim = function(s)
  return (s:gsub('^%s+', ''):gsub('%s+$', ''))
end

--- Split a blob of command output into lines, dropping the trailing empty one.
---@param s string|nil
---@return string[]
M.lines = function(s)
  if not s or s == '' then
    return {}
  end
  return vim.split((s:gsub('\r\n', '\n'):gsub('\n$', '')), '\n', { plain = true })
end

--- Make one line of command output fit for a buffer.
---
--- `repo` colours its output and redraws progress counters with a carriage
--- return, neither of which means anything once the text sits in a buffer: the
--- escapes would be shown literally and the counter would be a single line
--- holding every step it went through.
---@param line string
---@return string
M.clean = function(line)
  return (line:gsub('\27%[[%d;?]*[%a]', ''):gsub('.*\r', ''))
end

--- Whole contents of a file, or nil when it cannot be read.
---@param path string
---@return string|nil
M.read = function(path)
  local fd = io.open(path, 'r')
  if not fd then
    return nil
  end
  local text = fd:read '*a'
  fd:close()
  return text
end

--- Whether a path exists at all, whatever it is.
---@param path string
---@return boolean
M.exists = function(path)
  return vim.uv.fs_stat(path) ~= nil
end

--- The `refs/heads/master` a revision was recorded as, said the short way.
---
--- Branches are the common case and read better without their prefix; tags and
--- change refs keep theirs, since that is exactly what has to be handed back to
--- `repo init -b` for them to resolve.
---@param revision string|nil
---@return string|nil
M.short_ref = function(revision)
  if not revision then
    return nil
  end
  return (revision:gsub('^refs/heads/', ''))
end

return M
