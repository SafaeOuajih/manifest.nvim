--- Moving a workspace onto another manifest revision.
---
--- `repo init` is the only supported way to do this, and re-running it in an
--- existing workspace is a normal thing to do: it rewrites `.repo/manifests`
--- and nothing else, leaving every project checkout alone until the next
--- `repo sync`.
---
--- The one thing that must not change is everything else `repo init` was
--- originally given. The URL, the manifest file name and the group filter are
--- all read back out of the workspace and passed in again, so the only
--- difference between the old command line and the new one is `-b`.

local config = require 'manifest.config'
local repo = require 'manifest.repo'
local ui = require 'manifest.ui'
local util = require 'manifest.util'

local M = {}

--- The `repo init` command line that moves this workspace to a revision.
---@param ws manifest.Workspace
---@param revision string a branch, a tag, a change ref or a commit
---@return string[]|nil args, string|nil err
M.args = function(ws, revision)
  local url = repo.url(ws)
  if not url then
    return nil,
      ('no manifest URL recorded in %s; this does not look like a repo workspace `repo init` created'):format(ws.git_dir)
  end

  local args = { 'init', '-u', url, '-b', revision }

  -- Passing the name back is only strictly needed when it is not the default,
  -- but a workspace on `release.xml` silently falling back to `default.xml`
  -- is the kind of surprise worth spending two arguments to rule out.
  if ws.name and ws.name ~= '' then
    vim.list_extend(args, { '-m', ws.name })
  end

  local groups = repo.groups(ws)
  if groups and groups ~= '' then
    vim.list_extend(args, { '-g', groups })
  end

  return args, nil
end

--- What the user is about to agree to.
---@param ws manifest.Workspace
---@param revision string
---@param args string[]
---@return string
M.prompt = function(ws, revision, args)
  local current = util.short_ref(repo.revision(ws)) or 'unknown'

  return table.concat({
    ('Re-initialise %s?'):format(ws.root),
    '',
    ('  url       %s'):format(repo.url(ws) or '?'),
    ('  manifest  %s'):format(ws.name),
    ('  from      %s'):format(current),
    ('  to        %s'):format(revision),
    '',
    ('  %s %s'):format(config.options.repo, table.concat(args, ' ')),
    '',
    'Project checkouts are left alone until you run repo sync.',
  }, '\n')
end

--- Point the workspace at another manifest revision.
---@param ws manifest.Workspace
---@param revision string
---@param opts { confirm: boolean|nil }|nil
M.take = function(ws, revision, opts)
  opts = opts or {}
  revision = util.trim(revision)

  if revision == '' then
    util.err 'no revision given: :Manifest take <branch|tag|sha1>'
    return
  end

  local args, err = M.args(ws, revision)
  if not args then
    util.err(err or 'cannot work out how this workspace was initialised')
    return
  end

  local ask = opts.confirm
  if ask == nil then
    ask = config.options.confirm
  end
  if ask and vim.fn.confirm(M.prompt(ws, revision, args), '&Re-init\n&Cancel', 2) ~= 1 then
    util.info 'left alone'
    return
  end

  if repo.dirty(ws) then
    util.warn(('%s has uncommitted edits; repo init will refuse to touch them'):format(ws.manifests))
  end

  local console = ui.console {
    title = ('repo init -b %s'):format(revision),
    footer = 'working...',
  }
  console.append { ('$ %s %s'):format(config.options.repo, table.concat(args, ' ')), '' }

  repo.exec(ws, args, { on_lines = console.append }, function(ok, _, stderr)
    -- The manifest name, revision and groups all just moved.
    repo.forget()

    if not ok then
      console.finish({ '', 'repo init failed.' }, 'failed -- q to close')
      util.err(('repo init failed: %s'):format(util.trim(util.clean(stderr)):sub(1, 200)))
      return
    end

    local now = util.short_ref(repo.revision(ws)) or revision
    console.finish({
      '',
      ('%s is now on %s.'):format(ws.root, now),
      '',
      'Nothing has been synced yet. To bring the projects across:',
      ('    cd %s && repo sync'):format(ws.root),
    }, 'done -- q to close')

    util.info(('%s now on %s -- run repo sync to bring the projects across'):format(vim.fs.basename(ws.root), now))
  end)
end

--- Ask for the revision, offering the one in use as a starting point.
---@param ws manifest.Workspace
M.ask = function(ws)
  vim.ui.input({
    prompt = 'Manifest revision: ',
    default = util.short_ref(repo.revision(ws)) or '',
  }, function(revision)
    if revision and util.trim(revision) ~= '' then
      M.take(ws, revision)
    end
  end)
end

return M
