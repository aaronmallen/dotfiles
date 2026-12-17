local action, created, calls
local windows = 0
rex = {
  action = function(value)
    action = value
  end,
  layout = {
    block = function(value)
      return value
    end,
    horizontal = function(ratio, a, b)
      return { direction = "horizontal", ratio = ratio, a = a, b = b }
    end,
    vertical = function(ratio, a, b)
      return { direction = "vertical", ratio = ratio, a = a, b = b }
    end,
  },
  call = function(method, args)
    calls[#calls + 1] = method
    assert(method == "session.create", "Unexpected call: " .. method)
    assert(args.label == "monitor" and #args.initial_windows == 1)
    assert(args.initial_windows[1].window_label == "monitor")
    created = args.initial_windows[1].layout
    return { session_id = "session-" .. (windows + 1) }
  end,
  json = {
    encode = function(value)
      return value
    end,
  },
  exec = function(argv)
    assert(
      argv[1]
        == os.getenv "HOME"
          .. "/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex"
    )
    assert(argv[2] == "-C" and argv[3] == "app")
    assert(argv[5]:match "/rex/monitor.lua$")
    rex.args = argv[#argv]
    dofile "home/private_dot_config/private_rex/private_monitor.lua"
    return { ok = true }
  end,
  client = {
    queue = function(name, args)
      calls[#calls + 1] = name
      if name == "client.window.new" then
        assert(created)
        windows = windows + 1
      else
        assert(name == "session.select" and args.session_id == "session-" .. windows)
      end
    end,
  },
}
dofile "home/private_dot_config/private_rex/private_actions.lua"
local path = os.tmpname()
local open = io.open
io.open = function(filename, mode)
  if filename:match "/rex/monitor.toml$" then
    filename = path
  end
  return open(filename, mode)
end
local function run(contents, expected_error)
  os.remove(path)
  if contents then
    local file = assert(io.open(path, "w"))
    file:write(contents)
    file:close()
  end
  calls, created = {}, nil
  local ok, err = pcall(action.run, { session_id = "test", client_id = "app" })
  if expected_error then
    assert(not ok and tostring(err):find(expected_error, 1, true), tostring(err))
    assert(#calls == 0)
  else
    assert(ok, err)
    assert(table.concat(calls, ",") == "session.create,client.window.new,session.select")
  end
end
local function pane(label, col, row, command)
  return string.format('[panes.%s]\ncommand = "%s"\ncol = %s\nrow = %s\n', label, command or "btop", col, row)
end
run(nil, "Cannot read")
run("[panes", "monitor.toml")
run("", "at least one pane")
run(pane("a", 0, 0, " "), "nonempty string")
run(pane("a", -1, 0), "nonnegative integer")
run(pane("a", 0, 0.5), "nonnegative integer")
run(pane("a", "true", 0), "nonnegative integer")
run(pane("a", 0, 0) .. pane("b", 0, 0), "duplicate position")
run(pane("local", 0, 0))
assert(created, table.concat(calls, ","))
assert(created.label == "local")
run(
  pane("remote", 3, 5, "ssh missing-host custom-tui")
    .. pane("local", 0, 0)
    .. pane("middle", 1, 0)
    .. pane("bottom", 0, 5)
)
assert(created.direction == "horizontal" and created.ratio == 1 / 3)
assert(created.a.direction == "vertical" and created.a.ratio == 0.5)
assert(created.a.a.label == "local" and created.a.b.label == "bottom")
assert(created.b.ratio == 0.5 and created.b.a.label == "middle")
assert(created.b.b.options.initial_input == "ssh missing-host custom-tui\n")
run(pane("local", 0, 0))
run(pane("local", 0, 0))
assert(windows == 4)
os.remove(path)
io.open = open
print "monitor action checks passed"
