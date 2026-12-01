-- rextracto: extrakto for Rex. See README.md for setup.
local M = {}

-- Rex may load this without a file name, so setup also takes the checkout as opts.root. Only an absolute
-- module path gives a usable root: a relative one would resolve against the new pane's directory.
local default_root = (debug.getinfo(1, "S").source or ""):match("^@(/.*)/lua/[^/]*$")

-- The pane, and so the script, may run on another host: a remote session's panes run on its own machine, where
-- this checkout's path means nothing. So the script travels as text, and this launcher, run with python -c,
-- caches it on the pane's host by content (under XDG_CACHE_HOME or ~/.cache) and runs it from there.
-- argv: the script's name and text, then its other files' (rextracto.conf), then --, then the script's arguments.
local launcher = [=[
import hashlib, os, sys
args = sys.argv[1:]
split = args.index("--")
files, args = [os.fsencode(arg) for arg in args[:split]], args[split + 1 :]
cache = os.environ.get("XDG_CACHE_HOME") or os.path.expanduser("~/.cache")
directory = os.path.join(os.fsencode(cache), b"rextracto", hashlib.sha256(b"\0".join(files)).hexdigest()[:16].encode())
os.makedirs(directory, exist_ok=True)
for name, text in zip(files[::2], files[1::2]):
    path = os.path.join(directory, name)
    if not os.path.isfile(path):
        temp = path + b".%d" % os.getpid()
        with open(temp, "wb") as file:
            file.write(text)
        os.replace(temp, path)
os.execv(sys.executable, [sys.executable, os.path.join(directory, files[0]), *args])
]=]
M.launcher = launcher

local function read(path)
  local file, err = io.open(path, "rb")
  if not file then
    error("rextracto: can't read " .. path .. " (" .. tostring(err) .. "); is root the checkout directory?", 0)
  end
  local text = file:read("*a")
  file:close()
  return text
end

-- Options that only the Lua side reads; the rest become the script's long flags (_ becomes -).
local lua_only = { action = true, python = true, bounds = true, root = true }

local function script_args(opts, session_id, block_id)
  local command = {}
  local names = {}
  for name in pairs(opts) do
    if not lua_only[name] then
      names[#names + 1] = name
    end
  end
  table.sort(names)
  for _, name in ipairs(names) do
    table.insert(command, "--" .. name:gsub("_", "-"))
    table.insert(command, tostring(opts[name]))
  end
  table.insert(command, session_id)
  table.insert(command, block_id)
  return command
end
M.script_args = script_args

-- python -c launcher rextracto.py <text> rextracto.conf <text> -- <args>. Without io, the script runs from root
-- on the pane's host.
local function command_for(opts, session_id, block_id)
  local root = opts.root or default_root
  if not root then
    error("rextracto: pass root, the checkout directory, to setup", 0)
  end
  local python = opts.python or "python3"
  local command
  if io and io.open then
    command = { python, "-c", launcher, "rextracto.py", read(root .. "/rextracto.py") }
    -- The filters are read from next to the script.
    table.insert(command, "rextracto.conf")
    table.insert(command, read(root .. "/rextracto.conf"))
    table.insert(command, "--")
  else
    command = { python, root .. "/rextracto.py" }
  end
  for _, arg in ipairs(script_args(opts, session_id, block_id)) do
    table.insert(command, arg)
  end
  return command
end
M.command_for = command_for

-- Defines the action (default name "rextracto"); bind it like any other action.
function M.setup(opts)
  opts = opts or {}
  rex.action({
    name = opts.action or "rextracto",
    title = "Extract Text From This Pane",
    keywords = "rextracto extrakto fzf extract copy insert word path url line",
    run = function(ctx)
      if not ctx.block_id then
        error("no focused pane", 0)
      end
      local _, err = rex.session.new_layer({
        bounds = opts.bounds or { 0.05, 0.05, 0.9, 0.9 },
        focus = true,
        layout = rex.layout.block({
          flavor = "com.superlogical.terminal.shell",
          options = { command = command_for(opts, ctx.session_id, ctx.block_id) },
        }),
      })
      if err ~= nil then
        error(err, 0)
      end
    end,
  })
end

return M
