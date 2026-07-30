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
---@field git_dir string `.repo/manifests.git`, where repo init writes settings
---@field checkout string the git dir of the checkout, which owns HEAD and the index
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

  -- `.repo/manifests/.git` symlinks its config, objects and refs back to
  -- `.repo/manifests.git` but keeps its own HEAD and index, so the two disagree
  -- about what is checked out and what is modified. Settings are read from the
  -- bare copy, which is where `repo init` writes them; anything to do with the
  -- working tree has to come from the checkout, or every workspace looks dirty.
  local bare = vim.fs.joinpath(dir, 'manifests.git')
  local checkout = vim.fs.joinpath(dir, 'manifests', '.git')
  if not util.exists(checkout) then
    checkout = bare
  end

  local ws = {
    root = vim.fs.dirname(dir),
    dir = dir,
    manifests = vim.fs.joinpath(dir, 'manifests'),
    git_dir = util.exists(bare) and bare or checkout,
    checkout = checkout,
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

--- Every manifest file behind this workspace.
---
--- The entry point first, then whatever it includes, depth first, then the
--- `local_manifests` overrides, which repo merges in last and which are the
--- right place for a change that must survive `repo sync`.
---@param ws manifest.Workspace
---@return manifest.Source[]
M.sources = function(ws)
  local out, seen = {}, {}

  local function walk(name)
    if seen[name] then
      return
    end
    seen[name] = true

    local path = M.path(ws, name)
    if not util.exists(path) then
      return
    end

    table.insert(out, { path = path, name = 'manifests/' .. name, kind = 'manifest' })
    for _, included in ipairs(includes(path)) do
      walk(included)
    end
  end

  walk(ws.name)

  -- Everything above is in include order, which is the order repo reads them
  -- in; the overrides go after it, which is where repo applies them.
  local locals = vim.fs.joinpath(ws.dir, 'local_manifests')
  if vim.fn.isdirectory(locals) == 1 then
    local names = {}
    for file, kind in vim.fs.dir(locals) do
      if kind == 'file' and file:match '%.xml$' then
        table.insert(names, file)
      end
    end
    table.sort(names)
    for _, file in ipairs(names) do
      table.insert(out, {
        path = vim.fs.joinpath(locals, file),
        name = 'local_manifests/' .. file,
        kind = 'local',
      })
    end
  end

  -- The pre-1.25 spelling, a single file rather than a directory.
  local legacy = vim.fs.joinpath(ws.dir, 'local_manifest.xml')
  if util.exists(legacy) then
    table.insert(out, { path = legacy, name = 'local_manifest.xml', kind = 'local' })
  end

  return out
end

--- Find a source by the name, file name or path the user typed.
---@param ws manifest.Workspace
---@param wanted string
---@return manifest.Source|nil
M.source = function(ws, wanted)
  local sources = M.sources(ws)

  for _, source in ipairs(sources) do
    if source.name == wanted or vim.fs.basename(source.path) == wanted or source.path == wanted then
      return source
    end
  end

  -- Not a file we know about, but a name under the checkout is a fair guess:
  -- it lets a manifest be opened before it has been included anywhere.
  if wanted:match '%.xml$' and not wanted:find '/' then
    local path = M.path(ws, wanted)
    if util.exists(path) then
      return { path = path, name = 'manifests/' .. wanted, kind = 'manifest' }
    end
  end

  return nil
end

--- Read one value out of the manifest checkout's git config.
---@param ws manifest.Workspace
---@param key string
---@return string|nil
local function git_config(ws, key)
  local res = vim
    .system({ 'git', '--git-dir', ws.git_dir, 'config', '--get', key }, {
      text = true,
      env = { GIT_TERMINAL_PROMPT = '0' },
    })
    :wait(5000)

  if res.code ~= 0 then
    return nil
  end

  local value = util.trim(res.stdout or '')
  return value ~= '' and value or nil
end

--- The manifest URL this workspace was initialised from.
---@param ws manifest.Workspace
---@return string|nil
M.url = function(ws)
  return git_config(ws, 'remote.origin.url')
end

--- The revision it was initialised at: a branch, a tag or a change ref.
---@param ws manifest.Workspace
---@return string|nil
M.revision = function(ws)
  return git_config(ws, 'branch.default.merge')
end

--- The group filter `repo init -g` was given, if any.
---@param ws manifest.Workspace
---@return string|nil
M.groups = function(ws)
  return git_config(ws, 'manifest.groups')
end

--- What the manifest checkout currently sits on, for a view header.
---@param ws manifest.Workspace
---@return string|nil
M.head = function(ws)
  local res = vim
    .system({ 'git', '--git-dir', ws.checkout, 'rev-parse', '--short', 'HEAD' }, { text = true })
    :wait(5000)
  if res.code ~= 0 then
    return nil
  end
  return util.trim(res.stdout or '')
end

--- Whether the manifest checkout has edits that are not committed.
---
--- This is the state `:Manifest update` leaves it in, and the state that makes
--- a plain `repo sync` refuse to move the manifest on.
---@param ws manifest.Workspace
---@return boolean
M.dirty = function(ws)
  local res = vim
    .system({ 'git', '--git-dir', ws.checkout, '--work-tree', ws.manifests, 'status', '--porcelain' }, { text = true })
    :wait(5000)
  if res.code ~= 0 then
    return false
  end
  return util.trim(res.stdout or '') ~= ''
end

---@type table<string, string[]>
local refs_cache = {}

--- Branches and tags the manifest repository knows about, for completion.
---
--- Only what is on the server is worth offering. The local side of the
--- manifest checkout is repo's own bookkeeping -- a `default` branch and a
--- `m/` ref per revision it has ever been pointed at -- and none of it is
--- something `repo init -b` would know what to do with.
---@param ws manifest.Workspace
---@return string[]
M.refs = function(ws)
  local cached = refs_cache[ws.checkout]
  if cached then
    return cached
  end

  local res = vim
    .system({
      'git',
      '--git-dir',
      ws.checkout,
      'for-each-ref',
      '--format=%(refname:short)',
      'refs/tags',
      'refs/remotes/origin',
    }, { text = true })
    :wait(5000)

  local names, seen = {}, {}
  for _, ref in ipairs(util.lines(res.code == 0 and res.stdout or '')) do
    -- `origin/master` and `master` are the same thing to `repo init -b`.
    local short = ref:gsub('^origin/', '')
    if short ~= '' and short ~= 'HEAD' and not seen[short] then
      seen[short] = true
      table.insert(names, short)
    end
  end

  table.sort(names)
  refs_cache[ws.checkout] = names
  return names
end

--- Run `repo` in the workspace.
---
--- Output is handed over a line at a time as it arrives, because `repo init`
--- fetches and that is not quick enough to watch a blank window through.
---@param ws manifest.Workspace
---@param args string[]
---@param opts { on_lines: fun(lines: string[])|nil }|nil
---@param cb fun(ok: boolean, stdout: string, stderr: string)
M.exec = function(ws, args, opts, cb)
  opts = opts or {}

  local collected = { stdout = {}, stderr = {} }
  local partial = { stdout = '', stderr = '' }

  ---@param which string
  local function reader(which)
    return function(_, data)
      if data == nil then
        return
      end
      table.insert(collected[which], data)

      if not opts.on_lines then
        return
      end
      local parts = vim.split(partial[which] .. data, '\n', { plain = true })
      partial[which] = table.remove(parts)
      if #parts > 0 then
        vim.schedule(function()
          opts.on_lines(parts)
        end)
      end
    end
  end

  vim.system(vim.list_extend({ config.options.repo }, args), {
    cwd = ws.root,
    text = true,
    timeout = config.options.timeout,
    stdout = opts.on_lines and reader 'stdout' or nil,
    stderr = opts.on_lines and reader 'stderr' or nil,
    env = {
      GIT_TERMINAL_PROMPT = '0',
      -- Never let a passphrase prompt nobody can answer hang the editor.
      GIT_SSH_COMMAND = (vim.env.GIT_SSH_COMMAND or 'ssh') .. ' -o BatchMode=yes',
    },
  }, vim.schedule_wrap(function(res)
    local stdout = res.stdout or table.concat(collected.stdout)
    local stderr = res.stderr or table.concat(collected.stderr)

    if opts.on_lines then
      local rest = {}
      for _, which in ipairs { 'stdout', 'stderr' } do
        if partial[which] ~= '' then
          table.insert(rest, partial[which])
          partial[which] = ''
        end
      end
      if #rest > 0 then
        opts.on_lines(rest)
      end
    end

    cb(res.code == 0, stdout, stderr)
  end))
end

return M
