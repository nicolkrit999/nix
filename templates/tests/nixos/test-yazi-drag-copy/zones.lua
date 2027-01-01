local preset, init = arg[1], arg[2]
local failures, total = 0, 0
local function check(name, cond, detail)
  total = total + 1
  print(("  %s %s%s"):format(cond and "PASS" or "FAIL", name, cond and "" or ": " .. tostring(detail)))
  if not cond then failures = failures + 1 end
end

local Rect = {}
Rect.__index = Rect
function Rect:contains(p)
  return p.x >= self.x and p.x < self.x + self.w and p.y >= self.y and p.y < self.y + self.h
end
local function rect(t) return setmetatable({ x = t.x, y = t.y, w = t.w or 1, h = t.h or 1 }, Rect) end

local function element(kind, value)
  local e = { kind = kind, value = value }
  for _, m in ipairs { "area", "align", "fg", "bg", "bold", "pad" } do
    e[m] = function(self, v) self["_" .. m] = v == nil and true or v; return self end
  end
  return e
end

local layout = {}
function layout:direction() return self end
function layout:constraints(c) self.c = c; return self end
function layout:split(a)
  local fixed, fills = 0, 0
  for _, c in ipairs(self.c) do
    if c.len then fixed = fixed + c.len else fills = fills + 1 end
  end
  local out, y = {}, a.y
  for _, c in ipairs(self.c) do
    local h = c.len or math.floor((a.h - fixed) / fills)
    out[#out + 1] = rect { x = a.x, y = y, w = a.w, h = h }
    y = y + h
  end
  return out
end

ui = {
  Rect = rect,
  Text = function(v) return element("text", v) end,
  Clear = function(a) local e = element("clear"); e._area = a; return e end,
  Layout = setmetatable({ VERTICAL = 1 }, { __call = function() return setmetatable({}, { __index = layout }) end }),
  Constraint = { Fill = function() return {} end, Length = function(n) return { len = n } end },
  Align = { CENTER = "center" },
  Pad = { x = function() return {} end },
}

Linemode = {}
local realRequire = require
require = function(name)
  if name == "recycle-bin" then return { setup = function() end } end
  return realRequire(name)
end

dofile(preset)
local area = rect { x = 40, y = 2, w = 60, h = 31 }
local function zonesOf(allowed, a)
  Dnd._allowed = allowed
  return Dnd:new(a or area)
end
check("control: the upstream layout draws 3-row strips", zonesOf("either")._zones[1].h == 3, zonesOf("either")._zones[1].h)

dofile(init)

local d = zonesOf("either")
local a, b = d._zones[1], d._zones[2]
check("either: two equal halves of the whole column",
  #d._zones == 2 and a.x == area.x and a.w == area.w and b.x == area.x and b.w == area.w
    and a.y == area.y and a.h == math.floor(area.h / 2) and b.h == a.h and b.y == a.y + a.h,
  ("%d+%d %d+%d"):format(a.y, a.h, b.y, b.h))
check("either: copy on top, move below", d:op_at(area.x + 1, a.y) == "copy" and d:op_at(area.x + 1, b.y) == "move"
  and d:op_at(area.x + 1, a.y + a.h - 1) == "copy" and d:op_at(area.x - 1, a.y) == "reject", "wrong op")
for _, op in ipairs { "copy", "move" } do
  local single = zonesOf(op)
  local z = single._zones[1]
  check(op .. " only: one zone covering the column",
    #single._zones == 1 and z.x == area.x and z.y == area.y and z.w == area.w and z.h == area.h and single._items[1].op == op,
    #single._zones)
end

Dnd._dropping = false
check("nothing is drawn without a drop", #zonesOf("either"):redraw() == 0, "elements")

local function draw(a2, op)
  Dnd._dropping, Dnd._op = true, op
  local dnd = zonesOf("either", a2)
  return dnd, dnd:redraw()
end

local function labels(elements)
  local out = {}
  for _, e in ipairs(elements) do
    if e.kind == "text" and e.value ~= "" then out[#out + 1] = e end
  end
  return out
end

local dnd, els = draw(area, "move")
local texts = labels(els)
check("drawn per zone: clear, fill, label", #els == 6 and #texts == 2, #els)
local function block(t) return type(t.value) == "table" and #t.value == 5 and t.value[1]:find("█") ~= nil end
check("big block letters, different for copy and move",
  block(texts[1]) and block(texts[2]) and table.concat(texts[1].value) ~= table.concat(texts[2].value), "labels")
local fits = true
for i, t in ipairs(texts) do
  local box, la = els[(i - 1) * 3 + 1]._area, t._area
  for _, line in ipairs(t.value) do fits = fits and utf8.len(line) <= box.w end
  local above, below = la.y - box.y, box.y + box.h - (la.y + la.h)
  fits = fits and above >= 0 and below >= 0 and math.abs(above - below) <= 1 and t._align == "center"
end
check("letters fit their box and sit in its middle", fits, "overflow")
local first, second = els[1]._area, els[4]._area
check("the boxes keep a margin inside their zone and apart",
  first.x == area.x + 1 and first.w == area.w - 2 and second.y - (first.y + first.h) >= 2, second.y - (first.y + first.h))
check("only the zone under the pointer is highlighted", els[2]._bg == "darkgray" and els[5]._bg == "yellow"
  and texts[1]._fg == "white" and texts[2]._fg == "black", tostring(els[2]._bg) .. "/" .. tostring(els[5]._bg))

local function plain(a2)
  local _, e = draw(a2, "copy")
  local t = labels(e)
  return type(t[1].value) == "table" and #t[1].value == 1 and t[1].value[1] == "Drop to copy" and t[2].value[1] == "Drop to move"
end
check("narrower than 28 columns: plain text", plain(rect { x = 0, y = 0, w = 29, h = 30 }), "not plain")
check("lower than 5 rows: plain text", plain(rect { x = 0, y = 0, w = 60, h = 13 }), "not plain")
check("control: 28 x 5 boxes still get block letters", not plain(rect { x = 0, y = 0, w = 30, h = 14 }), "plain")

print(failures == 0 and ("All " .. total .. " checks passed.") or ("FAILED " .. failures .. " of " .. total))
os.exit(failures == 0 and 0 or 1)
