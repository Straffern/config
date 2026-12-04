-- tmux-style resize table: C-Space r enters, h/j/k/l nudge, H/J/K/L jump, = balances.
-- Exclusive so stray keys never reach the terminal. q, Enter or Escape leave.
rex.mode("resize", { exclusive = true })
rex.bind("ctrl+space>r", "client.mode.enter", { name = "resize" })

for key, direction in pairs({ h = "left", j = "down", k = "up", l = "right" }) do
  rex.bind("resize/" .. key, "pane.resize", { direction = direction, amount = 3 })
  rex.bind("resize/shift+" .. key, "pane.resize", { direction = direction, amount = 10 })
end

rex.bind("resize/=", "pane.balance")
rex.bind("resize/q", "client.mode.exit")
rex.bind("resize/enter", "client.mode.exit")
