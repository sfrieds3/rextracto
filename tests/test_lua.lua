-- Run from the repository root with lua5.1, luajit or nvim -l: lua tests/test_lua.lua
local defined, layers = {}, {}
rex = {
  action = function(def)
    defined[def.name] = def
  end,
  layout = {
    block = function(block)
      return { block = block }
    end,
  },
  session = {
    new_layer = function(args)
      layers[#layers + 1] = args
      return { block_ids = { "block:picker" } }
    end,
  },
}
package.path = "lua/?.lua;" .. package.path
local rextracto = require("rextracto")

local function same(actual, expected)
  assert(#actual == #expected, ("length %d, expected %d: %s"):format(#actual, #expected, table.concat(actual, " ")))
  for index = 1, #expected do
    assert(actual[index] == expected[index], ("[%d] %s, expected %s"):format(index, tostring(actual[index]), expected[index]))
  end
end

-- Flags come out sorted; Lua-only options are left out and values become strings.
same(
  rextracto.script_args({
    root = "/opt/rextracto",
    action = "pick",
    python = "/usr/bin/python3",
    bounds = { 0, 0, 1, 1 },
    grab_area = "recent",
    min_length = 3,
    fzf_unset_default_opts = false,
  }, "session:a", "block:b"),
  {
    "--fzf-unset-default-opts", "false",
    "--grab-area", "recent",
    "--min-length", "3",
    "session:a", "block:b",
  }
)

-- The script and its filters travel as text, so they run on a remote session's host too:
-- python -c launcher, each file's name and text, --, args.
local checkout = assert(os.getenv("PWD"), "run from the repository root")
local function contents(name)
  local file = assert(io.open(checkout .. "/" .. name, "rb"))
  local text = file:read("*a")
  file:close()
  return text
end
local source = contents("rextracto.py")
same(
  rextracto.command_for({ root = checkout, python = "/usr/bin/python3", min_length = 3 }, "s", "b"),
  {
    "/usr/bin/python3", "-c", rextracto.launcher,
    "rextracto.py", source, "rextracto.conf", contents("rextracto.conf"), "--",
    "--min-length", "3", "s", "b",
  }
)

-- A root that isn't a checkout fails with the path, not deep in the pane.
local ok, err = pcall(rextracto.command_for, { root = "/nonexistent" }, "s", "b")
assert(not ok and err:find("/nonexistent/rextracto.py", 1, true), "a bad root names the missing script")

-- Without io, the script runs from root.
local saved_io = io
io = nil
same(rextracto.command_for({ root = "/r" }, "s", "b"), { "python3", "/r/rextracto.py", "s", "b" })
io = saved_io

-- Loaded by a relative path, the module can't know its root and asks for one.
ok, err = pcall(rextracto.command_for, {}, "s", "b")
assert(not ok and err:find("pass root"), "a relative load needs root")

-- Loaded by an absolute path, the module finds its own root.
local absolute = dofile(checkout .. "/lua/rextracto.lua")
assert(absolute.command_for({}, "s", "b")[5] == source, "an absolute load reads its own checkout")

-- The launcher caches the script on the pane's host and runs it with the arguments after --.
local function quote(arg)
  return "'" .. arg:gsub("'", "'\\''") .. "'"
end
local cache = os.tmpname()
os.remove(cache)
local command = rextracto.command_for({ root = checkout }, "s", "b")
command[#command - 1], command[#command] = "--help", nil
local words = {}
for index, arg in ipairs(command) do
  words[index] = quote(arg)
end
local pipe = assert(io.popen("XDG_CACHE_HOME=" .. quote(cache) .. " " .. table.concat(words, " ") .. " 2>&1"))
local output = pipe:read("*a")
pipe:close()
assert(output:find("usage: rextracto.py", 1, true), "the launcher runs the script: " .. output)
local listing = io.popen("ls " .. quote(cache) .. "/rextracto/*")
local cached = listing:read("*a")
listing:close()
for _, name in ipairs({ "rextracto.py", "rextracto.conf" }) do
  assert(cached:find(name, 1, true), "the launcher caches " .. name)
end
os.execute("rm -rf " .. quote(cache))

rextracto.setup({ root = checkout })
local action = assert(defined.rextracto, "setup defines the rextracto action")
assert(not pcall(action.run, {}), "fails without a focused pane")
action.run({ session_id = "session:a", block_id = "block:b" })
local layer = layers[#layers]
assert(layer.focus == true, "the picker takes focus")
same(layer.bounds, { 0.05, 0.05, 0.9, 0.9 })
same({ unpack(layer.layout.block.options.command, 9) }, { "session:a", "block:b" })

rextracto.setup({ root = checkout, action = "pick", bounds = { 0.1, 0.2, 0.3, 0.4 } })
defined.pick.run({ session_id = "session:a", block_id = "block:b" })
same(layers[#layers].bounds, { 0.1, 0.2, 0.3, 0.4 })

rex.session.new_layer = function()
  return nil, "no window"
end
ok, err = pcall(action.run, { session_id = "session:a", block_id = "block:b" })
assert(not ok and err == "no window", "reports Rex errors")

print("lua tests passed")
