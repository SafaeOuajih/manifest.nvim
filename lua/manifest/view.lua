--- The two ways of looking at a manifest: read-only and writable.
---
--- `show` renders the manifest into a scratch buffer. `update` opens the real
--- file, so `:w` writes it and `repo sync` picks the change up. The buffer is
--- an ordinary one on purpose: nothing about it is special, and that is the
--- point.

local config = require 'manifest.config'
local repo = require 'manifest.repo'
local ui = require 'manifest.ui'
local util = require 'manifest.util'

local M = {}

--- What `:Manifest show <what>` should put on the screen.
---@param ws manifest.Workspace
---@param what string|nil
---@return { kind: string, name: string, source: manifest.Source|nil }|nil view, string|nil err
M.target = function(ws, what)
  what = what and util.trim(what) or ''

  if what == '' then
    local path = repo.path(ws, ws.name)
    if not util.exists(path) then
      return nil, ('%s does not exist; has `repo init` finished?'):format(path)
    end
    return { kind = 'file', name = ws.name, source = { path = path, name = 'manifests/' .. ws.name, kind = 'manifest' } }
  end

  local source = repo.source(ws, what)
  if not source then
    return nil, ('no manifest called %s under %s'):format(what, ws.dir)
  end
  return { kind = 'file', name = vim.fs.basename(source.path), source = source }
end

--- One line describing where the manifest came from, for the message area.
---@param ws manifest.Workspace
---@param label string
---@return string
local function summary(ws, label)
  local bits = { label }

  local revision = util.short_ref(repo.revision(ws))
  if revision then
    table.insert(bits, revision)
  end

  local head = repo.head(ws)
  if head then
    table.insert(bits, head .. (repo.dirty(ws) and '+' or ''))
  end

  return table.concat(bits, '  ')
end

---@param buf integer
---@param ws manifest.Workspace
---@param view table
local function attach(buf, ws, view)
  local keys = config.options.keys.show

  vim.b[buf].manifest_root = ws.root
  vim.b[buf].manifest_view = view.source.name

  ui.map(buf, 'n', keys.quit, function()
    vim.api.nvim_buf_delete(buf, { force = true })
  end, 'Close')

  ui.map(buf, 'n', keys.refresh, function()
    M.show(ws, vim.b[buf].manifest_view, { split = 'none' })
  end, 'Refresh')

  ui.map(buf, 'n', keys.edit, function()
    M.update(ws, view.source.name, { split = 'none' })
  end, 'Edit this manifest')
end

--- Put a manifest on the screen, read only.
---@param ws manifest.Workspace
---@param what string|nil a manifest name, or nothing
---@param opts { split: string|nil }|nil
---@return integer|nil buf
M.show = function(ws, what, opts)
  opts = opts or {}

  local view, err = M.target(ws, what)
  if not view then
    util.err(err or 'nothing to show')
    return nil
  end

  local buf = ui.scratch {
    name = ('manifest://%s/%s'):format(vim.fs.basename(ws.root), view.name),
    filetype = 'xml',
    modifiable = false,
  }
  ui.open(buf, { split = opts.split })

  local keys = config.options.keys.show
  local hint = ('%s edit  %s refresh  %s close'):format(keys.edit, keys.refresh, keys.quit)

  local text = util.read(view.source.path)
  if not text then
    util.err('cannot read ' .. view.source.path)
    return nil
  end
  ui.set_lines(buf, util.lines(text))
  attach(buf, ws, view)
  util.info(('%s   %s'):format(summary(ws, view.source.path), hint))

  return buf
end

--- A local manifest is the override that survives `repo sync`, so it is worth
--- being able to start one from nothing.
local LOCAL_TEMPLATE = {
  '<?xml version="1.0" encoding="UTF-8"?>',
  '<!--',
  '  Merged on top of the manifest by repo, and never touched by `repo sync`.',
  '',
  '  <remove-project name="platform/foo"/>',
  '  <project name="platform/foo" path="foo" revision="my-branch"/>',
  '-->',
  '<manifest>',
  '</manifest>',
}

--- Which file `:Manifest update <target>` should open, creating it if the
--- target is a local manifest that does not exist yet.
---@param ws manifest.Workspace
---@param target string|nil
---@return string|nil path, string|nil err
M.writable = function(ws, target)
  target = target and util.trim(target) or ''

  if target == 'local' then
    local dir = vim.fs.joinpath(ws.dir, 'local_manifests')
    return vim.fs.joinpath(dir, 'local.xml'), nil
  end

  if target == '' then
    local path = repo.path(ws, ws.name)
    if not util.exists(path) then
      return nil, ('%s does not exist; has `repo init` finished?'):format(path)
    end
    return path, nil
  end

  local source = repo.source(ws, target)
  if source then
    return source.path, nil
  end

  -- A new local manifest, named rather than defaulted.
  if target:match '^local_manifests/[%w%-%._]+%.xml$' then
    return vim.fs.joinpath(ws.dir, target), nil
  end

  return nil, ('no manifest called %s under %s'):format(target, ws.dir)
end

--- Open a manifest for editing, on the real file.
---@param ws manifest.Workspace
---@param target string|nil
---@param opts { split: string|nil }|nil
---@return integer|nil buf
M.update = function(ws, target, opts)
  opts = opts or {}

  local path, err = M.writable(ws, target)
  if not path then
    util.err(err or 'nothing to edit')
    return nil
  end

  local created = false
  if not util.exists(path) then
    vim.fn.mkdir(vim.fs.dirname(path), 'p')
    local fd = io.open(path, 'w')
    if not fd then
      util.err('cannot create ' .. path)
      return nil
    end
    fd:write(table.concat(LOCAL_TEMPLATE, '\n') .. '\n')
    fd:close()
    created = true
  end

  local buf = vim.fn.bufadd(path)
  vim.fn.bufload(buf)
  ui.open(buf, { split = opts.split })

  if vim.bo[buf].filetype == '' then
    vim.bo[buf].filetype = 'xml'
  end

  -- One writer per buffer, however many times `:Manifest update` is run.
  if not vim.b[buf].manifest_watched then
    vim.b[buf].manifest_watched = true
    vim.api.nvim_create_autocmd('BufWritePost', {
      group = vim.api.nvim_create_augroup('manifest.write', { clear = false }),
      buffer = buf,
      callback = function()
        util.info(M.sync_hint(ws, path))
      end,
    })
  end

  if created then
    util.info(('created %s'):format(path))
  end

  local under_checkout = vim.startswith(path, ws.manifests)
  util.info(
    ('editing %s\n%s'):format(
      path,
      under_checkout and 'write it, then: repo sync --no-manifest-update' or 'write it, then: repo sync'
    )
  )

  return buf
end

--- The command to run once the edit is written.
---
--- A manifest edited in place leaves `.repo/manifests` dirty, and a plain
--- `repo sync` starts by fast-forwarding that checkout to the server's copy,
--- which either refuses or throws the edit away. `--no-manifest-update` tells
--- it to sync the projects against the manifest as it stands, which is the
--- whole point of having edited it. A local manifest is not part of that
--- checkout, so it needs no such care.
---@param ws manifest.Workspace
---@param path string
---@return string
M.sync_hint = function(ws, path)
  local name = vim.fs.basename(path)
  if vim.startswith(path, ws.manifests) then
    return ('wrote %s -- repo sync --no-manifest-update  (in %s)'):format(name, ws.root)
  end
  return ('wrote %s -- repo sync  (in %s)'):format(name, ws.root)
end

--- Offer every manifest behind the workspace and show the one that is picked.
---@param ws manifest.Workspace
---@param on_pick fun(source: manifest.Source)
M.pick = function(ws, on_pick)
  local sources = repo.sources(ws)
  if #sources == 0 then
    util.err('no manifest files under ' .. ws.dir)
    return
  end
  if #sources == 1 then
    on_pick(sources[1])
    return
  end

  vim.ui.select(sources, {
    prompt = 'Manifest',
    format_item = function(source)
      return ('%-40s %s'):format(source.name, source.kind == 'local' and '(override)' or '')
    end,
  }, function(source)
    if source then
      on_pick(source)
    end
  end)
end

return M
