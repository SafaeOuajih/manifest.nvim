--- `:checkhealth manifest`
---
--- Nearly every failure here is one of three things: the `repo` launcher is not
--- on $PATH, the buffer is not inside a workspace, or the workspace was made by
--- something other than `repo init` and has no URL to re-init from. This tells
--- them apart.

local config = require 'manifest.config'
local repo = require 'manifest.repo'
local util = require 'manifest.util'

local M = {}

local health = vim.health

M.check = function()
  health.start 'manifest.nvim'

  for _, exe in ipairs { config.options.repo, 'git' } do
    if vim.fn.executable(exe) == 1 then
      health.ok(exe .. ' found')
    else
      health.error(exe .. ' is not on $PATH', {
        exe == 'git' and 'install git' or 'see https://gerrit.googlesource.com/git-repo',
      })
    end
  end

  if vim.fn.executable 'xmllint' == 1 then
    health.ok 'xmllint found; edits are checked against a real XML parser'
  else
    health.info 'no xmllint; edits get a rough tag count instead of a real parse'
  end

  local ws, err = repo.workspace()
  if not ws then
    health.warn(err or 'not inside a repo workspace', {
      'run :checkhealth from a buffer inside a checkout',
      "or set root = '/path/to/workspace' in require('manifest').setup {}",
    })
    return
  end

  health.ok('workspace: ' .. ws.root)
  health.info('manifest: ' .. ws.name)

  local sources = repo.sources(ws)
  if #sources == 0 then
    health.error(('no manifest file under %s'):format(ws.manifests), {
      'the manifest checkout looks incomplete; try repo init again',
    })
  else
    for _, source in ipairs(sources) do
      health.info(('  %s%s'):format(source.name, source.kind == 'local' and '  (override)' or ''))
    end
  end

  local url = repo.url(ws)
  if url then
    health.ok('url: ' .. url)
  else
    health.error(('no remote.origin.url in %s'):format(ws.git_dir), {
      '`:Manifest take` needs it to re-init with the same URL',
      'this workspace may not have been created by repo init',
    })
  end

  local revision = repo.revision(ws)
  if revision then
    health.ok('revision: ' .. util.short_ref(revision))
  else
    health.warn 'no revision recorded; repo will fall back to its default branch'
  end

  local groups = repo.groups(ws)
  if groups then
    health.info('groups: ' .. groups)
  end

  if repo.dirty(ws) then
    health.warn(('%s has uncommitted edits'):format(ws.manifests), {
      'that is what :Manifest update leaves behind, and it is fine',
      'sync with: repo sync --no-manifest-update',
    })
  else
    health.ok 'the manifest checkout is clean'
  end
end

return M
