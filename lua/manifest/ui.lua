--- Buffer and window plumbing shared by every view in the plugin.

local config = require 'manifest.config'
local util = require 'manifest.util'

local M = {}

--- Create a throwaway buffer that is never written to disk.
---@param opts { name: string|nil, filetype: string|nil, modifiable: boolean|nil }
---@return integer buf
M.scratch = function(opts)
  local buf = vim.api.nvim_create_buf(false, true)

  vim.bo[buf].buftype = 'nofile'
  vim.bo[buf].bufhidden = 'wipe'
  vim.bo[buf].swapfile = false
  vim.bo[buf].modifiable = opts.modifiable ~= false
  if opts.filetype then
    vim.bo[buf].filetype = opts.filetype
  end
  if opts.name then
    -- Reuse the name if a stale buffer is still holding it, so showing the
    -- same manifest twice does not fail with E95.
    local existing = vim.fn.bufnr(opts.name)
    if existing ~= -1 and existing ~= buf then
      pcall(vim.api.nvim_buf_delete, existing, { force = true })
    end
    vim.api.nvim_buf_set_name(buf, opts.name)
  end

  return buf
end

--- Replace a buffer's contents, taking care of the 'modifiable' dance.
---@param buf integer
---@param lines string[]
M.set_lines = function(buf, lines)
  local modifiable = vim.bo[buf].modifiable
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = modifiable
  vim.bo[buf].modified = false
end

--- Show a buffer, replacing an existing window on it if there is one.
---@param buf integer
---@param opts { split: string|nil }|nil `split` is one of tab, vsplit, split, none
---@return integer win
M.open = function(buf, opts)
  opts = opts or {}
  local split = opts.split or config.options.split

  local existing = vim.fn.win_findbuf(buf)[1]
  if existing then
    vim.api.nvim_set_current_win(existing)
    return existing
  end

  if split == 'tab' then
    vim.cmd.tabnew()
  elseif split == 'vsplit' then
    vim.cmd.vsplit()
  elseif split == 'split' then
    vim.cmd.split()
  end

  local win = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_buf(win, buf)
  return win
end

--- Open a buffer in a centred floating window.
---@param buf integer
---@param opts { title: string|nil, footer: string|nil, width: number|nil, height: number|nil }|nil
---@return integer win
M.float = function(buf, opts)
  opts = opts or {}

  local width = math.floor(vim.o.columns * (opts.width or 0.7))
  local height = math.floor(vim.o.lines * (opts.height or 0.4))
  width = math.max(math.min(width, vim.o.columns - 4), 20)
  height = math.max(math.min(height, vim.o.lines - 4), 5)

  local win = vim.api.nvim_open_win(buf, true, {
    relative = 'editor',
    width = width,
    height = height,
    row = math.floor((vim.o.lines - height) / 2) - 1,
    col = math.floor((vim.o.columns - width) / 2),
    style = 'minimal',
    border = 'rounded',
    title = opts.title and (' ' .. opts.title .. ' ') or nil,
    title_pos = 'center',
    footer = opts.footer and (' ' .. opts.footer .. ' ') or nil,
    footer_pos = opts.footer and 'center' or nil,
  })

  return win
end

--- Set a buffer-local mapping, tolerating a key that has been disabled by
--- setting it to false or the empty string in the config.
---@param buf integer
---@param mode string|string[]
---@param lhs string|false|nil
---@param rhs function
---@param desc string
M.map = function(buf, mode, lhs, rhs, desc)
  if not lhs or lhs == '' then
    return
  end
  vim.keymap.set(mode, lhs, rhs, { buffer = buf, nowait = true, silent = true, desc = desc })
end

--- A floating window that a long-running command writes its output into.
---
--- `repo init` talks to the network, so its output arrives over several
--- seconds; the window follows along unless the cursor has been moved off the
--- last line, on the assumption that someone reading the top of the output
--- would rather it stayed still.
---@param opts { title: string, footer: string|nil }
---@return { buf: integer, win: integer, append: fun(lines: string[]), finish: fun(lines: string[]|nil) }
M.console = function(opts)
  local buf = M.scratch { filetype = 'manifest-output', modifiable = false }
  M.set_lines(buf, { '' })

  local win = M.float(buf, {
    title = opts.title,
    footer = opts.footer or 'q to close',
    width = 0.8,
    height = 0.6,
  })
  vim.wo[win].wrap = false

  local console = { buf = buf, win = win }

  --- @param lines string[]
  console.append = function(lines)
    if not vim.api.nvim_buf_is_valid(buf) or #lines == 0 then
      return
    end

    local total = vim.api.nvim_buf_line_count(buf)
    local follow = not vim.api.nvim_win_is_valid(win)
      or vim.api.nvim_win_get_buf(win) ~= buf
      or vim.api.nvim_win_get_cursor(win)[1] >= total

    local cleaned = vim.tbl_map(util.clean, lines)
    -- The buffer starts on one empty line, which the first write replaces
    -- rather than pushes down.
    local first = (total == 1 and vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] == '') and 0 or total

    vim.bo[buf].modifiable = true
    vim.api.nvim_buf_set_lines(buf, first, -1, false, cleaned)
    vim.bo[buf].modifiable = false

    if follow and vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == buf then
      vim.api.nvim_win_set_cursor(win, { vim.api.nvim_buf_line_count(buf), 0 })
    end
  end

  --- Write the closing lines and retitle the window with the verdict.
  ---@param lines string[]|nil
  ---@param footer string|nil
  console.finish = function(lines, footer)
    console.append(lines or {})
    if footer and vim.api.nvim_win_is_valid(win) then
      vim.api.nvim_win_set_config(win, { footer = ' ' .. footer .. ' ', footer_pos = 'center' })
    end
  end

  local function close()
    if vim.api.nvim_win_is_valid(win) then
      vim.api.nvim_win_close(win, true)
    end
  end

  M.map(buf, 'n', config.options.keys.console.quit, close, 'Close')
  M.map(buf, 'n', '<C-c>', close, 'Close')

  return console
end

return M
