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
  '';
}
