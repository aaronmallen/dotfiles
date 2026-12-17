local function check(result, err)
  if err ~= nil then
    error(err, 0)
  end
  return result
end

local session = check(rex.call("session.create", {
  label = "monitor",
  initial_windows = { { window_label = "monitor", layout = rex.args.layout } },
}))
rex.client.queue "client.window.new"
rex.client.queue("session.select", { session_id = session.session_id })
