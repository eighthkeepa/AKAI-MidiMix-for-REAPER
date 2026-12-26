-- Макет REAPER для проверки логики скрипта без настоящего REAPER.
-- Проверяет только нашу логику, а не то, как REAPER на самом деле ведёт себя.

local M = {}

function M.new(opts)
  opts = opts or {}
  local st = {
    tracks = {}, now = 100, defers = {}, atexits = {}, events = {}, seq = 0,
    out = {}, console = {}, ext = {}, toggles = {}, mixer_scroll = nil,
    in_names = opts.in_names or { "Other", "MIDI Mix" },
    out_names = opts.out_names or { "Other", "MIDI Mix" },
    dev_in = opts.dev_in or 1,
    script_path = opts.script_path or "/nonexistent/AKAI MidiMix.lua",
    spacer_works = opts.spacer_works ~= false,
    nextguid = 0, projext = {}, projext_other = {}, project = "proj", commands = {},
    master = { guid = "{MASTER}", D_VOL = 1, sends = {} },   -- в REAPER мастер-трек есть всегда
    writes = {},                       -- журнал записей в REAPER (см. jw ниже)
    projects = { { ptr = "proj", tracks = nil, ext = nil } },  -- реестр проектов; заполняется ниже
    closed_proj = {},                  -- ptr -> true для закрытых проектов
    violations = {},                   -- обращения к трекам закрытых проектов
  }
  local R = {}
  st.R = R
  -- текущий проект "proj": его список треков и ext — живые ссылки на st.tracks / st.projext
  st.projects[1].tracks = st.tracks
  st.projects[1].ext = st.projext

  function st.add_track(name, props)
    st.nextguid = st.nextguid + 1
    local t = {
      guid = "{G" .. st.nextguid .. "}", name = name,
      D_VOL = 1, D_PAN = 0, D_WIDTH = 1, B_MUTE = 0, I_SOLO = 0, I_RECARM = 0,
      I_SPACER = 0, I_PANMODE = 0, B_SHOWINMIXER = 1, color = 0, sends = {},
    }
    for k, v in pairs(props or {}) do t[k] = v end
    st.tracks[#st.tracks + 1] = t
    return t
  end
  function st.remove_track(t)
    for i, x in ipairs(st.tracks) do if x == t then table.remove(st.tracks, i) break end end
  end
  function st.add_send(t, dest, vol) t.sends[#t.sends + 1] = { dest = dest, D_VOL = vol or 1 } end

  -- Реестр проектов: текущий проект всегда st.project / st.tracks (старые тесты
  -- присваивают их напрямую), зарегистрированные проекты живут в st.projects.
  function st.find_project(ptr)
    for _, p in ipairs(st.projects) do if p.ptr == ptr then return p end end
  end
  function st.open_project(ptr)
    local p = st.find_project(ptr)
    if p then return p end
    p = { ptr = ptr, tracks = {}, ext = {} }
    st.projects[#st.projects + 1] = p
    return p
  end
  function st.switch_project(ptr)
    local p = st.open_project(ptr)
    st.project = ptr
    st.tracks = p.tracks
    return p
  end
  function st.close_project(ptr)
    local p = st.find_project(ptr)
    if not p then return end
    for _, t in ipairs(p.tracks) do t.mm_closed = ptr end
    for i, q in ipairs(st.projects) do if q == p then table.remove(st.projects, i) break end end
    st.closed_proj[ptr] = true
  end
  function st.clone_project(src, dst)
    local sp = st.find_project(src)
    local stracks, sext
    if sp then stracks, sext = sp.tracks, sp.ext
    elseif src == st.project then
      stracks = st.tracks
      sext = (st.project == "proj" and st.projext or st.projext_other)
    else return nil end
    local p = { ptr = dst, tracks = {}, ext = {} }
    for k, v in pairs(sext) do p.ext[k] = v end
    for _, t in ipairs(stracks) do
      local c = {}
      for k, v in pairs(t) do c[k] = v end
      if t.strs then c.strs = {}; for k, v in pairs(t.strs) do c.strs[k] = v end end
      p.tracks[#p.tracks + 1] = c
    end
    st.projects[#st.projects + 1] = p
    return p
  end

  -- Трек закрытого проекта нельзя трогать никакой функцией REAPER
  -- (кроме ValidatePtr2: она про действительность, а не про доступ).
  local function chk(t)
    if type(t) == "table" and t.mm_closed then
      st.violations[#st.violations + 1] = "track of a closed project (" .. tostring(t.mm_closed) .. ")"
      error("mock: track of a closed project", 0)
    end
    if type(t) == "table" and t.mm_deleted then
      st.violations[#st.violations + 1] = "access to a deleted track"
      error("mock: track deleted", 0)
    end
  end
  -- Журнал записей: каждое изменение состояния трека/плагина
  local function jw(fn, tr, k, v)
    st.writes[#st.writes + 1] = { fn = fn, tr = tr, k = k, v = v }
  end

  -- MIDI-вход
  function st.push(b1, b2, b3, dev)
    st.seq = st.seq + 1
    table.insert(st.events, 1, { seq = st.seq, buf = string.char(b1, b2, b3), dev = dev or st.dev_in })
    if #st.events > 4096 then table.remove(st.events) end
  end
  function st.cc(cc, val, ch) st.push(0xB0 | (ch or 0), cc, val) end
  function st.note_on(n, ch) st.push(0x90 | (ch or 0), n, 127) end
  function st.note_off(n, ch) st.push(0x80 | (ch or 0), n, 0) end

  -- Ход времени: вызвать все defer-функции
  function st.tick(dt)
    st.now = st.now + (dt or 0.03)
    local list = st.defers
    st.defers = {}
    for _, f in ipairs(list) do f() end
  end
  function st.run(seconds, dt)
    dt = dt or 0.03
    local n = math.floor(seconds / dt + 0.5)
    for _ = 1, n do st.tick(dt) end
  end
  function st.exit() for _, f in ipairs(st.atexits) do f() end end
  -- REAPER убил скрипт (Actions): defer-цепочка умирает, atexit выполняется
  function st.terminate()
    st.defers = {}
    for _, f in ipairs(st.atexits) do f() end
  end

  -- LED: последнее состояние по нотам
  function st.led(note)
    local v
    for _, m in ipairs(st.out) do if m[2] == note then v = m[3] end end
    return v
  end

  R.get_action_context = function() return true, st.script_path, 0, 1234 end
  R.ShowConsoleMsg = function(s) st.console[#st.console + 1] = s end
  R.time_precise = function() return st.now end
  R.defer = function(f) st.defers[#st.defers + 1] = f end
  R.atexit = function(f) st.atexits[#st.atexits + 1] = f end

  -- Имя устройства: строка, или { name = ..., ok = boolean }, или nil (устройства нет)
  local function dev_entry(e)
    if type(e) == "table" then
      local ok = e.ok
      if ok == nil then ok = true end
      return ok and true or false, e.name or ""
    end
    if e == nil then return false, "" end
    return true, e
  end
  R.GetNumMIDIInputs = function() return #st.in_names end
  R.GetMIDIInputName = function(i) return dev_entry(st.in_names[i + 1]) end
  R.GetNumMIDIOutputs = function() return #st.out_names end
  R.GetMIDIOutputName = function(i) return dev_entry(st.out_names[i + 1]) end
  R.MIDI_GetRecentInputEvent = function(idx)
    local e = st.events[idx + 1]
    if not e then return 0, "", 0, 0, 0, 0 end
    return e.seq, e.buf, 0, e.dev, 0, 0
  end
  R.StuffMIDIMessage = function(mode, a, b, c)
    st.out[#st.out + 1] = { a, b, c, mode }
  end

  -- Список треков проекта: текущий (0/nil/имя текущего) или зарегистрированный
  local function tracks_of(proj)
    if proj == nil or proj == 0 or proj == st.project then return st.tracks end
    local p = st.find_project(proj)
    if p then return p.tracks end
    return st.tracks   -- незарегистрированное имя (старые тесты): текущий список
  end
  -- Хранилище ProjExtState проекта
  local function ext_of(proj)
    if proj == nil or proj == 0 or proj == st.project then
      local p = st.find_project(st.project)
      if p then return p.ext end
      return st.project == "proj" and st.projext or st.projext_other
    end
    local p = st.find_project(proj)
    if p then return p.ext end
    return st.project == "proj" and st.projext or st.projext_other
  end

  R.CountTracks = function(proj) return #tracks_of(proj) end
  R.GetTrack = function(proj, i) return tracks_of(proj)[i + 1] end
  R.GetMasterTrack = function() return st.master end
  R.GetTrackGUID = function(t) chk(t); return t.guid end
  R.GetTrackName = function(t) chk(t); return true, t.name or "master" end
  R.GetTrackColor = function(t) chk(t); return t.color or 0 end
  R.ColorFromNative = function(c) return c & 255, (c >> 8) & 255, (c >> 16) & 255 end
  R.GetMediaTrackInfo_Value = function(t, k)
    chk(t)
    if k == "IP_TRACKNUMBER" then
      for i, x in ipairs(st.tracks) do if x == t then return i end end
      return 0
    end
    return t[k] or 0
  end
  R.InsertTrackAtIndex = function(idx)
    st.nextguid = st.nextguid + 1
    local t = { guid = "{G" .. st.nextguid .. "}", name = "", D_VOL = 1, D_PAN = 0, D_WIDTH = 1, B_MUTE = 0, I_SOLO = 0,
                I_RECARM = 0, I_SPACER = 0, I_PANMODE = 0, B_SHOWINMIXER = 1, color = 0, sends = {} }
    jw("InsertTrackAtIndex", nil, idx)
    table.insert(st.tracks, idx + 1, t)
  end
  R.DeleteTrack = function(t)
    chk(t)
    jw("DeleteTrack", t)
    for _, p in ipairs(st.projects) do
      for i, x in ipairs(p.tracks) do if x == t then table.remove(p.tracks, i) t.mm_deleted = true return end end
    end
    st.remove_track(t)   -- нет в реестре (старые тесты): текущий список
    t.mm_deleted = true
  end
  R.ColorToNative = function(r, g, b) return r | (g << 8) | (b << 16) end
  R.SetMediaTrackInfo_Value = function(t, k, v)
    chk(t)
    if k == "I_SPACER" and not st.spacer_works then return end
    jw("SetMediaTrackInfo_Value", t, k, v)
    t[k] = v
  end
  R.CSurf_OnVolumeChange = function(t, v) chk(t); jw("CSurf_OnVolumeChange", t, "D_VOL", v); t.D_VOL = v; return v end
  R.CSurf_OnPanChange = function(t, v) chk(t); jw("CSurf_OnPanChange", t, "D_PAN", v); t.D_PAN = v; return v end
  R.CSurf_OnWidthChange = function(t, v) chk(t); jw("CSurf_OnWidthChange", t, "D_WIDTH", v); t.D_WIDTH = v; return v end
  R.CSurf_OnMuteChange = function(t, v) chk(t); jw("CSurf_OnMuteChange", t, "B_MUTE", v); t.B_MUTE = v; return v end
  R.CSurf_OnRecArmChange = function(t, v) chk(t); jw("CSurf_OnRecArmChange", t, "I_RECARM", v); t.I_RECARM = v; return v end
  R.CSurf_OnSendVolumeChange = function(t, k, v) chk(t); jw("CSurf_OnSendVolumeChange", t, "send" .. (k + 1), v); t.sends[k + 1].D_VOL = v; return v end
  R.GetTrackNumSends = function(t, cat)
    chk(t)
    if cat == 0 then return #t.sends end
    if cat == -1 then return #(t.recvs or {}) end
    if cat == 1 then return #(t.hwouts or {}) end
    return 0
  end
  R.GetSetMediaTrackInfo_String = function(t, k, v, set)
    chk(t)
    t.strs = t.strs or {}
    if set then
      if k == "P_NAME" then t.name = v end
      t.strs[k] = v; return true, v
    end
    return true, t.strs[k] or ""
  end
  R.MarkProjectDirty = function() end
  R.Track_GetPeakInfo = function(t, ch) chk(t); return (st.peak and st.peak[t.name]) or 0 end
  R.CountTrackMediaItems = function(t) chk(t); return t.items or 0 end
  R.CountTrackEnvelopes = function(t) chk(t); return #(t.envs or {}) end
  R.TrackFX_GetCount = function(t) chk(t); return t.fxlist and #t.fxlist or (t.fx or 0) end
  R.TrackFX_GetRecCount = function(t) chk(t); return t.recfx or 0 end
  R.TrackFX_GetNumParams = function(t, k) chk(t); return #t.fxlist[k + 1].params end
  R.TrackFX_GetFXGUID = function(t, k) chk(t); return t.fxlist[k + 1].guid end
  R.TrackFX_GetFXName = function(t, k) chk(t); return true, t.fxlist[k + 1].name end
  R.TrackFX_GetParamName = function(t, k, p) chk(t); return true, t.fxlist[k + 1].params[p + 1].name end
  R.TrackFX_GetParamNormalized = function(t, k, p) chk(t); return t.fxlist[k + 1].params[p + 1].val end
  R.TrackFX_SetParamNormalized = function(t, k, p, v) chk(t); jw("TrackFX_SetParamNormalized", t, (k + 1) .. "/" .. (p + 1), v); t.fxlist[k + 1].params[p + 1].val = v; return true end
  R.TrackFX_GetFloatingWindow = function(t, k) chk(t); return t.fxlist[k + 1].window and "hwnd" or nil end
  R.TrackFX_Show = function(t, k, flag) chk(t); jw("TrackFX_Show", t, flag); t.fxlist[k + 1].window = (flag == 3) end
  R.GetLastTouchedFX = function()
    if not st.touched then return false end
    return true, st.touched[1], st.touched[2], st.touched[3]
  end
  R.EnumProjects = function(idx)
    if idx == nil or idx < 0 then return st.project end
    local p = st.projects[idx + 1]
    if not p then return nil end
    return p.ptr
  end
  -- ExtState привязок живёт в проекте: текущий проект и зарегистрированные
  -- проекты хранят свой ext; старые тесты используют "proj"/st.projext и
  -- любой другой st.project/st.projext_other
  R.GetProjExtState = function(proj, sec, key)
    local src = ext_of(proj)
    local v = src[sec .. "/" .. key]; return v and #v or 0, v or ""
  end
  R.SetProjExtState = function(proj, sec, key, v)
    jw("SetProjExtState", nil, sec .. "/" .. key, v)
    ext_of(proj)[sec .. "/" .. key] = (v ~= "" and v or nil); return 0
  end
  R.SetOnlyTrackSelected = function(t)
    chk(t)
    for _, x in ipairs(st.tracks) do x.I_SELECTED = 0 end; t.I_SELECTED = 1; st.selected = t
  end
  R.Main_OnCommand = function(cmd) st.commands[#st.commands + 1] = cmd end
  R.CSurf_GoStart = function() st.commands[#st.commands + 1] = "gostart" end
  R.TrackFX_GetInstrument = function(t) chk(t); return t.instrument and 0 or -1 end
  R.GetSetTrackGroupMembership = function(t) chk(t); return t.vca and 1 or 0 end
  R.GetTrackSendInfo_Value = function(t, _, k, name)
    chk(t)
    if name == "P_DESTTRACK" then return t.sends[k + 1].dest end
    return t.sends[k + 1][name] or 0
  end
  R.SetTrackSendInfo_Value = function(t, _, k, name, v)
    chk(t)
    jw("SetTrackSendInfo_Value", t, name .. "#" .. (k + 1), v)
    t.sends[k + 1][name] = v; return true
  end

  -- Необязательный ValidatePtr2 (opts.validate_ptr): трек действителен в своём
  -- проекте. 0/nil, имя текущего проекта и незарегистрированные имена —
  -- текущий список st.tracks (так моделируют смену вкладки проекта: треки
  -- ушедшего проекта для скрипта недействительны; в старых тестах трек
  -- действителен только в текущем списке). Закрытый проект — всегда false.
  if opts.validate_ptr then
    R.ValidatePtr2 = function(proj, ptr, kind)
      if kind ~= "MediaTrack*" then return true end
      if st.master and ptr == st.master then return true end
      if type(ptr) ~= "table" then return false end
      if ptr.mm_closed then return false end
      if proj == nil or proj == 0 or proj == st.project then
        for _, t in ipairs(st.tracks) do if t == ptr then return true end end
        return false
      end
      local p = st.find_project(proj)
      if p then
        for _, t in ipairs(p.tracks) do if t == ptr then return true end end
        return false
      end
      if st.closed_proj[proj] then return false end   -- закрытый проект
      for _, t in ipairs(st.tracks) do if t == ptr then return true end end
      return false
    end
  end

  R.SetMixerScroll = function(t) st.mixer_scroll = t end
  R.GetMixerScroll = function() return st.mixer_scroll end
  R.TrackList_AdjustWindows = function() end
  R.UpdateArrange = function() end
  R.SetToggleCommandState = function(_, cmd, v) st.toggles[cmd] = v end
  R.RefreshToolbar2 = function() end
  R.GetExtState = function(sec, key) return st.ext[sec .. "/" .. key] or "" end
  R.SetExtState = function(sec, key, v) st.ext[sec .. "/" .. key] = v end
  R.GetResourcePath = function() return opts.resource_path or "/tmp" end

  -- Кривая фейдера: похожа по форме на REAPER, 12 дБ = 1000, 0 дБ около 630
  R.DB2SLIDER = function(db)
    local g = 10 ^ (db / 20)
    return 1000 * (g / 10 ^ (12 / 20)) ^ (1 / 3)
  end
  R.SLIDER2DB = function(s)
    if s <= 0 then return -150 end
    local g = 10 ^ (12 / 20) * (s / 1000) ^ 3
    return 20 * math.log(g, 10)
  end

  -- ReaImGui: заглушки, чтобы проверить, что код рисования не падает
  if opts.gui then
    st.gui_calls = 0
    setmetatable(R, {
      __index = function(_, name)
        if name:sub(1, 6) == "ImGui_" then
          return function(...)
            st.gui_calls = st.gui_calls + 1
            if name == "ImGui_Begin" then
              st.gui_begin_n = (st.gui_begin_n or 0) + 1
              return true, st.gui_begin_open ~= false   -- st.gui_begin_open = false: крестик на заголовке (visible=true, open=false)
            end
            if name == "ImGui_End" then st.gui_end_n = (st.gui_end_n or 0) + 1 end
            if name == "ImGui_BeginTable" or name == "ImGui_BeginTabBar" or name == "ImGui_BeginTabItem" then return true end
            if name == "ImGui_Checkbox" or name == "ImGui_SliderInt" or name == "ImGui_SliderDouble" then
              local id, v = select(2, ...), nil
              if st.gui_set then v = st.gui_set[id] end
              if v ~= nil then return true, v end
              return false, (select(3, ...))
            end
            if name == "ImGui_CollapsingHeader" then st.gui_headers = (st.gui_headers or 0) + 1; st.gui_header_titles = st.gui_header_titles or {}; st.gui_header_titles[#st.gui_header_titles + 1] = select(2, ...); return true end
            if name == "ImGui_PushStyleColor" then
              st.gui_push = st.gui_push or {}
              st.gui_push[#st.gui_push + 1] = select(3, ...)
            end
            if name == "ImGui_PopStyleColor" then st.gui_pop = (st.gui_pop or 0) + (select(2, ...) or 1) end
            if name == "ImGui_GetCursorScreenPos" then return 100, 100 end
            if name == "ImGui_CalcTextSize" then return 6 * #tostring(select(2, ...) or ""), 13 end
            if name == "ImGui_GetWindowDrawList" then return "drawlist" end
            if name == "ImGui_DrawList_AddRectFilled" then
              local a = { ... }
              st.gui_rects = st.gui_rects or {}
              st.gui_rects[#st.gui_rects + 1] = { x1 = a[2], y1 = a[3], x2 = a[4], y2 = a[5] }
            end
            if name == "ImGui_DrawList_AddText" then
              st.gui_texts = st.gui_texts or {}
              st.gui_texts[#st.gui_texts + 1] = select(5, ...)
            end
            if name == "ImGui_DrawList_AddLine" then
              st.gui_lines = st.gui_lines or {}
              st.gui_lines[#st.gui_lines + 1] = { y1 = select(3, ...), y2 = select(5, ...), col = select(6, ...), th = select(7, ...) }
            end
            if name == "ImGui_TextColored" or name == "ImGui_Text" then
              st.gui_texts = st.gui_texts or {}
              st.gui_texts[#st.gui_texts + 1] = select(name == "ImGui_Text" and 2 or 3, ...)
            end
            if name == "ImGui_SetItemTooltip" then
              st.gui_tips = st.gui_tips or {}
              st.gui_tips[#st.gui_tips + 1] = select(2, ...)
            end
            if name == "ImGui_CreateFont" then st.font_created = (st.font_created or 0) + 1; return "font" end
            if name == "ImGui_PushFont" then st.font_push = (st.font_push or 0) + 1 end
            if name == "ImGui_PopFont" then st.font_pop = (st.font_pop or 0) + 1 end
            if name == "ImGui_Combo" then
              local id = select(2, ...)
              if st.gui_set and st.gui_set[id] ~= nil then return true, st.gui_set[id] end
              return false, select(3, ...)
            end
            if name == "ImGui_InvisibleButton" or name == "ImGui_RadioButton" then return st.gui_click == (select(2, ...)) end
            if name == "ImGui_Button" or name == "ImGui_SmallButton" then return st.gui_click == (select(2, ...)) end
            return nil
          end
        end
      end,
    })
  end

  return R, st
end

return M
