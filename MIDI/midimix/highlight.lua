-- @noindex
-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (c) 2026 The Eighth
-- MidiMix module: Bank highlight: markers, colours, mixer follow. Loaded by AKAI MidiMix.lua into a shared environment.
-- Top-level names here are shared between modules (the 'local' keyword is dropped on purpose).


---------------------------------------------------------------------------
-- MAIN LOOP
---------------------------------------------------------------------------
function track_index0(tr) return math.floor(info(tr, "IP_TRACKNUMBER") + 0.5) - 1 end

-- index just after the last track of a folder that starts at `tr` (or just after `tr` if it is not a folder)
function index_after(tr)
  local n = R.CountTracks(0)
  local j, depth = track_index0(tr), 0
  while j < n do
    depth = depth + info(R.GetTrack(0, j), "I_FOLDERDEPTH")
    if depth <= 0 then break end
    j = j + 1
  end
  return j + 1
end

function valid(tr) return tr and (not R.ValidatePtr2 or R.ValidatePtr2(0, tr, "MediaTrack*")) end

function remove_marker(which, proj, tr)
  local m = S.markers[which]
  S.markers[which] = nil
  local target = tr or (m and m.tr)
  -- marker_deletable validates the pointer against the right project (proj or current)
  if m and target and marker_deletable(target, proj) then
    R.DeleteTrack(target)
    R.TrackList_AdjustWindows(false)
    S.sp_dirty = true
    return true
  end
  return false
end

-- May we delete this marker track? Only our own pristine empty ones: anything
-- the user has put on it (items, FX, sends, ...) or changed makes it theirs.
function marker_check(tr, proj)
  if R.ValidatePtr2 and not R.ValidatePtr2(proj or 0, tr, "MediaTrack*") then return false end
  if not tag_get(tr, "midimix_marker") then return false end
  local g = tag_get(tr, "midimix_marker_guid")
  if g and g ~= guid(tr) then return false end     -- an inherited label on a copy
  local _, name = R.GetTrackName(tr, "")
  if name ~= "MidiMix \u{25BC}" and name ~= "MidiMix \u{25B2}" then return false end
  -- only a confirmed zero passes: an API error counts as "not ours"
  if safe(R.CountTrackMediaItems, tr) ~= 0 then return false end
  if safe(R.TrackFX_GetCount, tr) ~= 0 then return false end
  if safe(R.TrackFX_GetRecCount, tr) ~= 0 then return false end          -- input FX
  if safe(R.GetTrackNumSends, tr, 0) ~= 0 then return false end
  if safe(R.GetTrackNumSends, tr, -1) ~= 0 then return false end
  if safe(R.GetTrackNumSends, tr, 1) ~= 0 then return false end
  if safe(R.CountTrackEnvelopes, tr) ~= 0 then return false end
  if info(tr, "I_FOLDERDEPTH") ~= 0 then return false end
  return true
end

function marker_deletable(tr, proj)
  local ok, res = pcall(marker_check, tr, proj)
  return ok and res == true
end

function make_marker(which, idx, label)
  R.InsertTrackAtIndex(idx, false)
  local tr = R.GetTrack(0, idx)
  if not tr then return nil end
  local col = CFG.marker_color
  R.GetSetMediaTrackInfo_String(tr, "P_NAME", label, true)
  set_info(tr, "I_CUSTOMCOLOR", R.ColorToNative(col[1], col[2], col[3]) | 0x1000000)
  set_info(tr, "I_HEIGHTOVERRIDE", 23)
  set_info(tr, "B_MAINSEND", 0)
  -- look like a separator: take the layout of one of the user's own separator tracks, else the theme's "Separator"
  local tcp, mcp = "Separator", "Separator"
  for i = 0, R.CountTracks(0) - 1 do
    local o = R.GetTrack(0, i)
    if o ~= tr then
      local t1, m1 = layout_of(o, "P_TCP_LAYOUT"), layout_of(o, "P_MCP_LAYOUT")
      if (t1 .. m1):lower():find("separator", 1, true) then tcp, mcp = t1, m1; break end
    end
  end
  R.GetSetMediaTrackInfo_String(tr, "P_TCP_LAYOUT", tcp, true)
  R.GetSetMediaTrackInfo_String(tr, "P_MCP_LAYOUT", mcp, true)
  tag_set(tr, "midimix_marker", "1")
  tag_set(tr, "midimix_marker_guid", guid(tr))
  return tr
end

-- two red separator tracks "MidiMix": one before the first track of the bank, one after the last (and after its folder)
function update_markers(now)
  for _, which in ipairs({ "top", "bottom" }) do
    local m = S.markers[which]
    if m and not valid(m.tr) then S.markers[which] = nil end
  end
  local first = S.slots[1]
  local last
  for i = 1, CFG.bank_size do if S.slots[i] then last = S.slots[i] end end
  if not (CFG.highlight == "markers" and S.enabled and first and last) then
    remove_marker("top"); remove_marker("bottom")
    return
  end
  local g1, g2 = guid(first), guid(last)
  local top, bot = S.markers.top, S.markers.bottom
  local top_ok = top and top.for_g == g1 and track_index0(top.tr) + 1 == track_index0(first)
  local bot_ok = bot and bot.for_g == g2 and track_index0(bot.tr) == index_after(last)
  if top_ok and bot_ok then return end
  if now - S.sig_t < 0.3 then return end          -- the bank is still moving
  -- one UI refresh for the whole change instead of one per track
  if R.PreventUIRefresh then R.PreventUIRefresh(1) end
  local okm, errm = pcall(function()
    remove_marker("top"); remove_marker("bottom")
    local f, l = S.slots[1], nil
    for i = 1, CFG.bank_size do if S.slots[i] then l = S.slots[i] end end
    if not (f and l) then return end
    -- bottom first, so the index of the top one does not move
    local bi = index_after(l)
    local btr = make_marker("bottom", bi, "MidiMix \u{25B2}")
    if btr then S.markers.bottom = { tr = btr, for_g = guid(l) } end
    local ti = track_index0(f)
    local ttr = make_marker("top", ti, "MidiMix \u{25BC}")
    if ttr then S.markers.top = { tr = ttr, for_g = guid(f) } end
    R.TrackList_AdjustWindows(false)
    S.sp_dirty = true
  end)
  if R.PreventUIRefresh then R.PreventUIRefresh(-1) end
  if not okm then error(errm, 0) end
end

-- tint the tracks of the bank; the original colour is kept in the track (P_EXT) and restored
function restore_color(g, tr)
  local t = S.tinted[g]
  S.tinted[g] = nil
  if not t or not tr then return false end
  local wrote = false
  if info(tr, "I_CUSTOMCOLOR") == t.set then set_info(tr, "I_CUSTOMCOLOR", t.orig); wrote = true end  -- unless the user recoloured it meanwhile
  if tag_get(tr, "midimix_origcolor") then tag_set(tr, "midimix_origcolor", ""); wrote = true end
  R.TrackList_AdjustWindows(false)
  return wrote
end

-- Which tracks are tinted right now. With "Fill animation" on and the
-- start-up LED circle still running, the bank fills strip by strip across the
-- whole run time; afterwards (and when the animation is off, disabled or the
-- device is away) the whole bank at once. A later reconnect keeps the tint
-- (S.tint_full): no second fill.
function color_want(now)
  local want = {}
  if CFG.highlight ~= "color" or not S.enabled then return want end
  local p   -- fraction of the fill done, or nil = everything
  if CFG.fill_anim and S.anim and not S.tint_full then
    local total = math.max(#S.anim.seq * (CFG.startup_step_s or 0.07), 0.01)
    p = clamp((now - (S.anim.t0 or now)) / total, 0, 1)
  end
  local slots = 0
  for k = 1, CFG.bank_size do if S.strips[k] then slots = slots + 1 end end
  for i = 1, CFG.bank_size do
    local tr = S.strips[i]
    if tr and (p == nil or slots == 0 or p * slots >= i) then want[guid(tr)] = tr end
  end
  return want
end

function update_colors(now, forced)
  local want = forced or color_want(now)
  for g, t in pairs(S.tinted) do
    if not want[g] and valid(t.tr) then restore_color(g, t.tr) end
  end
  local col, a = CFG.marker_color, clamp(CFG.highlight_tint, 0, 1)
  for g, tr in pairs(want) do
    local t = S.tinted[g]
    if t and valid(t.tr) and (t.a ~= a or t.c1 ~= col[1] or t.c2 ~= col[2] or t.c3 ~= col[3]) then restore_color(g, t.tr) end  -- strength or colour changed
    if not S.tinted[g] then
      local orig = info(tr, "I_CUSTOMCOLOR")
      local r0, g0, b0 = 96, 96, 96                  -- tracks without their own colour: start from grey
      if orig ~= 0 then r0, g0, b0 = R.ColorFromNative(orig & 0xFFFFFF) end
      local nr = math.floor(r0 * (1 - a) + col[1] * a + 0.5)
      local ng = math.floor(g0 * (1 - a) + col[2] * a + 0.5)
      local nb = math.floor(b0 * (1 - a) + col[3] * a + 0.5)
      local new = R.ColorToNative(nr, ng, nb) | 0x1000000
      tag_set(tr, "midimix_origcolor", tostring(math.floor(orig)))
      set_info(tr, "I_CUSTOMCOLOR", new)
      S.tinted[g] = { tr = tr, orig = orig, set = new, a = a, c1 = col[1], c2 = col[2], c3 = col[3] }
      R.TrackList_AdjustWindows(false)
    end
  end
end

function follow_mixer_scroll(now)
  if not CFG.follow_mixer or not R.GetMixerScroll or now - (S.scroll_poll or 0) < 0.25 then return end
  S.scroll_poll = now
  local tr = R.GetMixerScroll()
  if not valid(tr) then return end
  local g = guid(tr)
  if g == S.scroll_seen then return end
  S.scroll_seen = g
  if now - (S.scroll_set_at or -100) < 0.6 then return end   -- we scrolled it ourselves
  for i, t in ipairs(S.vis) do
    if t == tr then
      if i ~= S.first then
        S.first, S.anchor_guid = i, nil
        rebuild(now)
        S.scroll_set_at = now   -- do not scroll the mixer back
      end
      return
    end
  end
end
