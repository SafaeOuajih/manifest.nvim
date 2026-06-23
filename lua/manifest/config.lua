--- Configuration for manifest.nvim.
---
--- Every option has a default, and the ones that matter -- which workspace to
--- act on and which manifest file inside it is the real one -- are read from
--- the `.repo` directory above the current buffer, so `setup {}` is enough.

local M = {}

---@class manifest.Keys.Show
---@field edit string reopen the file under the cursor's view, writable
---@field refresh string re-read the manifest
---@field pinned string toggle the revision-locked view
---@field quit string close the buffer

---@class manifest.Keys.Console
---@field quit string close the output window

---@class manifest.Keys
---@field show manifest.Keys.Show
---@field console manifest.Keys.Console

---@class manifest.Config
---@field repo string the repo launcher, an absolute path or a name on $PATH
---@field root string|nil workspace root; nil walks up from the current buffer
---@field manifest string|nil manifest file name; nil reads it from .repo/manifest.xml
---@field split string how views are opened: tab, vsplit, split or none
---@field timeout integer milliseconds before a repo or git call is abandoned
---@field confirm boolean ask before anything rewrites the workspace
---@field validate boolean check the XML parses after an edit is written
---@field keys manifest.Keys

---@type manifest.Config
local defaults = {
  repo = 'repo',
  root = nil,
  manifest = nil,
  split = 'tab',
  timeout = 120000,
  confirm = true,
  validate = true,

  keys = {
    show = {
      edit = 'e',
      refresh = 'r',
      pinned = 'p',
      quit = 'q',
    },
    console = {
      quit = 'q',
    },
  },
}

---@type manifest.Config
M.options = vim.deepcopy(defaults)

--- Merge user options over the defaults.
---@param opts manifest.Config|nil
M.setup = function(opts)
  M.options = vim.tbl_deep_extend('force', vim.deepcopy(defaults), opts or {})
end

return M
