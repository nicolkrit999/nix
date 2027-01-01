{ delib, ... }:
delib.module {
  name = "krit.programs.yazi";

  myconfig.ifEnabled.programs.yazi.extraInitLua = ''
    -- 1. Custom Metadata Linemode
    function Linemode:custom_metadata()
        local size = self._file:size()
        local size_mb = size and string.format("%.2f MB", size / 1024 / 1024) or "-"
        -- Format Birth Time
        local btime = math.floor(self._file.cha.btime or 0)
        local btime_str = btime ~= 0 and os.date("%d.%m.%y", btime) or "unk"
        -- Format Modified Time
        local mtime = math.floor(self._file.cha.mtime or 0)
        local mtime_str = mtime ~= 0 and os.date("%d.%m.%y", mtime) or "unk"
        -- Owner (user:group), so root-owned trees are visible at a glance
        local uid, gid = self._file.cha.uid, self._file.cha.gid
        local owner = (uid and (ya.user_name(uid) or tostring(uid)) or "?")
          .. ":" .. (gid and (ya.group_name(gid) or tostring(gid)) or "?")
        return string.format(" %s | %s | mod: %s | cre: %s ", owner, size_mb, mtime_str, btime_str)
    end

    -- 2. Recycle Bin
    require("recycle-bin"):setup()

    -- 3. Drop zones: fill the middle column, equal copy/move halves, big centred letters.
    function Dnd:layout()
      local a = self._area
      if Dnd._allowed ~= "either" then
        self._zones = { a }
        return
      end
      local half = math.floor(a.h / 2)
      self._zones = {
        ui.Rect { x = a.x, y = a.y, w = a.w, h = half },
        ui.Rect { x = a.x, y = a.y + half, w = a.w, h = half },
      }
    end

    local big = {
      copy = {
        " ████   ███   ████   █   █",
        "█      █   █  █   █   █ █ ",
        "█      █   █  ████     █  ",
        "█      █   █  █        █  ",
        " ████   ███   █        █  ",
      },
      move = {
        "█   █   ███   █   █  █████",
        "██ ██  █   █  █   █  █    ",
        "█ █ █  █   █  █   █  ████ ",
        "█   █  █   █   █ █   █    ",
        "█   █   ███     █    █████",
      },
    }

    function Dnd:redraw()
      if not Dnd._dropping then
        return {}
      end
      local elements = {}
      for _, item in ipairs(self._items) do
        local a = item.area
        local active = item.op == Dnd._op
        local bg, fg = active and "yellow" or "darkgray", active and "black" or "white"
        -- one row and column of margin keeps the two boxes apart
        local box = ui.Rect { x = a.x + 1, y = a.y + 1, w = math.max(a.w - 2, 1), h = math.max(a.h - 2, 1) }
        local lines = big[item.op]
        if box.w < 28 or box.h < 5 then
          lines = { "Drop to " .. item.op }
        end
        elements[#elements + 1] = ui.Clear(box)
        elements[#elements + 1] = ui.Text(""):area(box):bg(bg)
        elements[#elements + 1] = ui.Text(lines)
          :area(ui.Rect { x = box.x, y = box.y + math.floor((box.h - #lines) / 2), w = box.w, h = #lines })
          :align(ui.Align.CENTER)
          :fg(fg)
          :bg(bg)
          :bold()
      end
      return elements
    end
  '';
}
