--- Finding a `repo` workspace and asking it questions.
---
--- A workspace is any directory with a `.repo` in it. Everything the plugin
--- needs to know is either a file under `.repo` or a value in the git config of
--- `.repo/manifests.git`, which is where `repo init` writes down what it was
--- told:
---
---     remote.origin.url     ssh://gerrit.example.com/platform/manifest
---     branch.default.merge  refs/heads/master
---     manifest.groups       all,platform-linux
---
--- `.repo/manifest.xml` is generated and says so in a comment; all it holds is
--- an `<include>` naming the real manifest inside `.repo/manifests`. That
--- included file is the one worth showing and the only one worth editing, so
--- resolving the include is the first thing this module does.

local config = require 'manifest.config'
local util = require 'manifest.util'

local M = {}

---@class manifest.Workspace
---@field root string the directory holding `.repo`
---@field dir string the `.repo` directory itself
---@field manifests string `.repo/manifests`, the manifest checkout
---@field git_dir string `.repo/manifests.git`
---@field entry string `.repo/manifest.xml`, the file repo generates
---@field name string manifest file name inside the checkout, e.g. default.xml

---@class manifest.Source
---@field path string absolute path
---@field name string how it is referred to, relative to `.repo`
---@field kind string 'manifest' for a file repo reads, 'local' for an override

--- Directory lookups start from: the current buffer's, falling back to `cwd`.
---@return string
M.cwd = function()
  local file = vim.api.nvim_buf_get_name(0)
  if file ~= '' and vim.bo.buftype == '' then
    local dir = vim.fs.dirname(file)
    if vim.fn.isdirectory(dir) == 1 then
      return dir
    end
  end
  return vim.fn.getcwd()
end

--- Names pulled in by `<include>`, in the order they appear.
---
--- A manifest that has been commented out still matches a naive pattern, so the
--- comments go first.
---@param path string
---@return string[]
local function includes(path)
  local text = util.read(path)
  if not text then
    return {}
  end

  local names = {}
  for name in text:gsub('<!%-%-.-%-%->', ''):gmatch '<include%s+[^>]-name%s*=%s*"([^"]+)"' do
    table.insert(names, name)
  end
  return names
end

M.includes = includes

--- Which manifest file inside `.repo/manifests` repo was told to read.
---@param dir string the `.repo` directory
---@return string
local function manifest_name(dir)
  if config.options.manifest then
    return config.options.manifest
  end

  local entry = vim.fs.joinpath(dir, 'manifest.xml')

  local included = includes(entry)[1]
  if included then
    return included
  end

  -- Before repo 1.25 `.repo/manifest.xml` was a symlink into the checkout
  -- rather than a generated stub, and there is no include to read.
  local link = vim.uv.fs_readlink(entry)
  if link then
    return vim.fs.basename(link)
  end

  return 'default.xml'
end

---@type table<string, manifest.Workspace|false>
local cache = {}

--- Forget what we learned about a directory, after `repo init` has moved it on.
M.forget = function()
  cache = {}
end

--- The workspace the current buffer belongs to.
---@param cwd string|nil where to start walking up from
---@return manifest.Workspace|nil workspace, string|nil err
M.workspace = function(cwd)
  local start = config.options.root or cwd or M.cwd()

  local cached = cache[start]
  if cached ~= nil then
    if cached then
      return cached, nil
    end
    return nil, ('no .repo directory at or above %s'):format(start)
  end

  local dir = vim.fs.find('.repo', { path = start, upward = true, type = 'directory' })[1]
  if not dir then
    cache[start] = false
    return nil, ('no .repo directory at or above %s'):format(start)
  end

  local ws = {
    root = vim.fs.dirname(dir),
    dir = dir,
    manifests = vim.fs.joinpath(dir, 'manifests'),
    git_dir = vim.fs.joinpath(dir, 'manifests.git'),
    entry = vim.fs.joinpath(dir, 'manifest.xml'),
    name = manifest_name(dir),
  }

  cache[start] = ws
  return ws, nil
end

--- Absolute path of a manifest file, given the name it is included under.
---@param ws manifest.Workspace
---@param name string
---@return string
M.path = function(ws, name)
  return vim.fs.joinpath(ws.manifests, name)
end

return M
