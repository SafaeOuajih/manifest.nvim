--- manifest.nvim -- read, edit and re-point a `repo` manifest from Neovim.
---
--- Everything is driven by a single `:Manifest` command:
---
--- ```
--- :Manifest                     show the manifest this workspace uses
--- :Manifest show                the same
--- :Manifest update              open it for editing, ready for repo sync
--- :Manifest update local        a local_manifests override instead
--- :Manifest take v2.1           re-init on that branch, tag or commit
--- ```

local config = require 'manifest.config'
local repo = require 'manifest.repo'
local util = require 'manifest.util'

local M = {}

--- The workspace, or a message explaining why there is not one.
---@return manifest.Workspace|nil
local function workspace()
  local ws, err = repo.workspace()
  if not ws then
    util.err(err or 'not inside a repo workspace')
    return nil
  end
  return ws
end

---@type table<string, fun(args: string[], raw: string)>
local subcommands = {}

subcommands.show = function(_, raw)
  local ws = workspace()
  if not ws then
    return
  end
  require('manifest.view').show(ws, raw)
end

subcommands.update = function(_, raw)
  local ws = workspace()
  if not ws then
    return
  end
  require('manifest.view').update(ws, raw)
end

subcommands.edit = subcommands.update

subcommands.take = function(_, raw)
  local ws = workspace()
  if not ws then
    return
  end

  local take = require 'manifest.take'
  if util.trim(raw) == '' then
    take.ask(ws)
    return
  end
  take.take(ws, raw)
end

--- The workspace the current buffer is in, for a statusline or a keymap.
---@return manifest.Workspace|nil
M.workspace = function()
  return (repo.workspace())
end

---@param opts table the options table `nvim_create_user_command` hands over
local function dispatch(opts)
  local args = opts.fargs
  if #args == 0 then
    subcommands.show({}, '')
    return
  end

  local name = args[1]
  local handler = subcommands[name]
  if not handler then
    util.err(('unknown subcommand %s: try show'):format(name))
    return
  end

  handler(vim.list_slice(args, 2), util.trim(opts.args:sub(#name + 1)))
end

--- Offer the subcommands.
---@param arg_lead string
---@return string[]
local function complete(arg_lead)
  local names = vim.tbl_keys(subcommands)
  table.sort(names)
  return vim.tbl_filter(function(name)
    return name:sub(1, #arg_lead) == arg_lead
  end, names)
end

--- Set the plugin up. Safe to call with no arguments.
---@param opts manifest.Config|nil
M.setup = function(opts)
  config.setup(opts)
  -- `root` and `manifest` decide which workspace we are talking about, so
  -- anything cached from an earlier setup() is now suspect.
  repo.forget()

  vim.api.nvim_create_user_command('Manifest', dispatch, {
    nargs = '*',
    complete = complete,
    desc = 'Read, edit and re-point a repo manifest',
  })
end

return M
