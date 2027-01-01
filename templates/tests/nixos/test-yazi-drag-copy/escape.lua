local plugin = arg[1]
local failures = 0
local calls
ya = { emit = function(cmd, args)
  local keys = {}
  for k, v in pairs(args) do keys[#keys + 1] = tostring(k) .. "=" .. tostring(v) end
  table.sort(keys)
  calls[#calls + 1] = cmd .. "(" .. table.concat(keys, ",") .. ")"
end }
local entry = dofile(plugin).entry
for _, case in ipairs {
  { "visual mode only ends the range", true, "escape(visual=true)" },
  { "normal mode clears yank, selection and search", false, "unyank() toggle_all(state=off) escape()" },
} do
  calls, cx = {}, { active = { mode = { is_visual = case[2] } } }
  entry()
  local got = table.concat(calls, " ")
  print(("  %s %s%s"):format(got == case[3] and "PASS" or "FAIL", case[1], got == case[3] and "" or ": " .. got))
  if got ~= case[3] then failures = failures + 1 end
end
local header = io.open(plugin):read("l")
local sync = header:match("^%-%-%- @sync entry") ~= nil
print(("  %s entry runs synchronously, so cx is readable"):format(sync and "PASS" or "FAIL"))
os.exit((failures == 0 and sync) and 0 or 1)
