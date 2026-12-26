-- @noindex
-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (c) 2026 The Eighth
-- MidiMix module: MIDI input: buttons, knobs, faders, LEDs. Loaded by AKAI MidiMix.lua into a shared environment.
-- Top-level names here are shared between modules (the 'local' keyword is dropped on purpose).


function sendall_short()
  if not S.enabled then return end
  if S.rec_held then
    next_track_send(S.rec_tr)
    S.rec_used = true
  elseif S.solo_held then
    if S.mode == "instrument" then R.CSurf_GoStart() else clear_all_solo() end
    S.solo_used = true
  elseif CFG.global_sends and S.mode == "mixer" then
    next_page()
  else
    toggle_mode(R.time_precise())
  end
end

function on_note(note, down, now)
  local b = note_of[note]
  if not b then
    dbg("unknown note", note, down and "pressed" or "released")
    return
  end
  if b.kind == "sendall" then
    if down then
      S.sa_down, S.sa_t, S.sa_trig = true, now, false
    else
      if S.sa_down and not S.sa_trig then sendall_short() end
      S.sa_down = false
    end
    return
  end
  if not S.enabled then return end

  if S.mode == "instrument" and (b.kind == "mute" or b.kind == "rec" or b.kind == "solostrip") then
    if down then
      if b.kind == "mute" then inst_mute(b.strip) elseif b.kind == "rec" then inst_rec(b.strip) end
      if S.solo_held then S.solo_used = true end
    end
    return
  end

  if b.kind == "mute" then
    if down and master_layer() then            -- Bank Right held: master mute
      master_mute_toggle(); master_touch()
      return
    end
    if down then
      local tr = S.strips[b.strip]
      if tr then
        if S.solo_held then
          set_solo(tr, info(tr, "I_SOLO") == 0)
          S.solo_used = true
        else
          set_mute(tr, info(tr, "B_MUTE") == 0)
        end
      end
    end
  elseif b.kind == "solostrip" then
    if down then
      local tr = S.strips[b.strip]
      if tr then set_solo(tr, info(tr, "I_SOLO") == 0) end
      S.solo_used = true
    end
  elseif b.kind == "rec" then
    if down then
      if S.solo_held then
        bank_rec_toggle()
        S.solo_used = true
      elseif CFG.track_sends and S.strips[b.strip] then
        -- the arm toggle happens on release, unless Send All was used while held
        S.rec_held, S.rec_used = b.strip, false
        S.rec_tr = S.strips[b.strip]        -- the bank may move while Rec is held: keep the track itself
      else
        local tr = S.strips[b.strip]
        if tr then rec_toggle(tr) end
      end
    elseif S.rec_held == b.strip then
      if not S.rec_used then
        local tr = S.rec_tr
        if valid(tr) then rec_toggle(tr) end
      end
      S.rec_held, S.rec_tr = nil, nil
    end
  elseif b.kind == "solo" then
    if down then
      S.solo_held, S.solo_used = true, false
      if master_layer() then                   -- Bank Right held: master solo
        master_solo_toggle(); master_touch()
        S.solo_used = true
      end
    else
      if not S.solo_held then return end       -- stale release (e.g. after input loss): inert
      S.solo_held = false
      if not S.solo_used then
        if CFG.rec_modes and S.solo_snap and now - S.solo_tap_t <= CFG.double_tap_s then
          -- second tap: put the bank's solo state back exactly as it was, and change the Rec row mode
          solo_restore(S.solo_snap)
          S.solo_snap, S.solo_tap_t = nil, -100
          set_rec_mode(S.rec_mode % #REC_MODES + 1, now)
        else
          S.solo_snap = solo_snapshot()
          bank_solo_toggle()
          S.solo_tap_t = now
        end
      end
    end
  elseif b.kind == "bank" then
    local d = b.dir
    if down then
      S.bank_down[d], S.bank_used[d] = true, false
      S.bank_t[d] = now
      if S.solo_held then
        bank_nudge(d)
        S.solo_used, S.bank_used[d] = true, true
      elseif S.bank_down[-d] then
        if S.mode == "instrument" then R.Main_OnCommand(40044, 0) else bank_stereo_pan() end   -- 40044 = play/stop
        S.bank_used[d], S.bank_used[-d] = true, true
      end
    else
      if not S.bank_down[d] then return end    -- stale release (e.g. after input loss): inert
      S.bank_down[d] = false
      if d == 1 then master_layer_release() end
      if not S.bank_used[d] then
        -- held long enough = first / last bank, short press = one bank
        if now - S.bank_t[d] >= CFG.bank_hold_s then bank_jump(d) else bank_page(d) end
      end
    end
  end
end

---------------------------------------------------------------------------
-- KNOBS AND FADERS (with pickup)
---------------------------------------------------------------------------
function on_sendall_burst(now)
  -- fallback if Send All does not send its own note
  if S.rec_held and S.enabled then
    next_track_send(S.rec_tr)
    S.rec_used = true
    return
  end
  if S.solo_held and S.enabled then
    if S.mode == "instrument" then R.CSurf_GoStart() else clear_all_solo() end
    S.solo_used = true
    return
  end
  if now - S.last_tap <= CFG.double_tap_s then
    S.pending_page_at = nil
    S.last_tap = -100
    toggle_enabled("double Send All (CC dump)")
  else
    S.last_tap = now
    S.pending_page_at = now + CFG.double_tap_s
  end
end

---------------------------------------------------------------------------
-- SEND ALL WITHOUT ITS OWN NOTE: collect / classify / apply
-- The device sends the positions of all controls as a "dump" of CCs; a real
-- dump must change nothing, a plain Send All tap must fire once, and normal
-- movement must keep working with no extra latency.
---------------------------------------------------------------------------
BURST_HINT = 3   -- a tick with this many different CCs may be the start of a dump

function burst_reset()
  S.burst = { st = "idle", t0 = -100, seen = {}, buf = {}, n = 0, ["until"] = 0 }
end

-- A hold older than burst_window turns out to be movement: replay it in order.
function burst_expire(now)
  local b = S.burst
  if b.st == "hold" and now - b.t0 > CFG.burst_window then
    for _, e in ipairs(b.buf) do midi_apply(e, now) end
    burst_reset()
  end
end

-- distinct CC numbers of this tick, in order of first appearance
local function tick_ccs(evs)
  local seen, out = {}, {}
  for _, e in ipairs(evs) do
    if e.t == 0xB0 and not seen[e.a] then seen[e.a] = true; out[#out + 1] = e.a end
  end
  return out
end

local function all_repeats(ccs, seen)
  for _, cc in ipairs(ccs) do if not seen[cc] then return false end end
  return true
end

-- the CC event that completes the dump count (modifiers are read there, in event order)
local function fire_index(evs, min)
  local seen = {}
  local n = 0
  for i, e in ipairs(evs) do
    if e.t == 0xB0 and not seen[e.a] then
      seen[e.a] = true
      n = n + 1
      if n >= min then return i end
    end
  end
end

-- Decides what this tick of MIDI events means. Returns a plan:
--   live    = apply everything as normal movement
--   drop    = CC numbers to skip (they still update S.phys)
--   replay  = buffered events to apply before this tick's events
--   fire_at = 0 (fire now, after replay) or the index of the completing CC
function classify_burst(evs, now)
  local b = S.burst
  local ccs = tick_ccs(evs)
  local nd = #ccs
  local plan = { drop = {} }
  for _ = 1, 2 do
    if b.st == "idle" then
      if nd >= CFG.burst_min then                    -- a full dump in one tick
        for _, cc in ipairs(ccs) do plan.drop[cc] = true end
        plan.fire_at = fire_index(evs, CFG.burst_min)
        b.st = "tail"
        b.seen = {}
        b.n = nd
        for _, cc in ipairs(ccs) do b.seen[cc] = true end
        b.buf = {}
        b["until"] = now + CFG.burst_window
        return plan
      elseif nd >= BURST_HINT then                   -- maybe a dump: hold for a moment
        b.st = "hold"
        b.t0 = now
        b.seen = {}
        b.n = nd
        for _, cc in ipairs(ccs) do b.seen[cc] = true end
        b.buf = {}
        for _, e in ipairs(evs) do b.buf[#b.buf + 1] = e end
        plan.skip = true
        return plan
      end
      plan.live = true
      return plan
    elseif b.st == "hold" then
      if nd == 0 then                                -- a tick without CCs does not end a hold: keep its notes
        for _, e in ipairs(evs) do b.buf[#b.buf + 1] = e end
        plan.skip = true
        return plan
      end
      local grew = false
      for _, cc in ipairs(ccs) do
        if not b.seen[cc] then grew = true; b.seen[cc] = true; b.n = b.n + 1 end
      end
      if grew then b.t0 = now end                    -- the dump is still arriving
      if b.n >= CFG.burst_min then                   -- recognized: it was a dump
        for cc in pairs(b.seen) do plan.drop[cc] = true end
        for _, e in ipairs(b.buf) do
          if e.t == 0xB0 then S.phys[e.a] = e.b end
        end
        -- chronologically exact: notes pressed before the first buffered CC
        -- run before the fire (so the fire sees the modifier), notes that came
        -- after a buffered CC run after it (so the fire consumes their usage)
        local pre, post, seen_cc = {}, {}, false
        for _, e in ipairs(b.buf) do
          if e.t == 0xB0 then seen_cc = true
          elseif seen_cc then post[#post + 1] = e
          else pre[#pre + 1] = e end
        end
        plan.replay, plan.replay_post = pre, post
        plan.fire_at = 0
        b.st = "tail"
        b.buf = {}
        b["until"] = now + CFG.burst_window
        return plan
      elseif not grew then                           -- CCs again but no new ones: movement after all
        plan.replay = b.buf
        b.buf = {}
        b.st = "idle"
        plan.live = true
        return plan
      end                                            -- else: still growing, keep buffering
      for _, e in ipairs(evs) do b.buf[#b.buf + 1] = e end
      plan.skip = true
      return plan
    end
    -- tail: the window after a recognized dump; a tick without CCs does not
    -- end it, only the timeout (extended only by newly absorbed CCs) does
    if now > b["until"] or (nd >= BURST_HINT and all_repeats(ccs, b.seen)) then
      b.st = "idle"                                  -- expired / a new dump or a new sequence
      b.seen = {}
      b.n = 0
      b.buf = {}
      if nd == 0 then                                -- expired on a quiet tick
        plan.live = true
        return plan
      end
      -- classify afresh on the next loop pass
    else
      -- unseen CCs are absorbed (the tail of the dump), repeats and notes are live
      local absorbed = false
      for _, cc in ipairs(ccs) do
        if not b.seen[cc] then b.seen[cc] = true; b.n = b.n + 1; plan.drop[cc] = true; absorbed = true end
      end
      if absorbed then b["until"] = now + CFG.burst_window end
      return plan
    end
  end
  plan.live = true
  return plan
end

---------------------------------------------------------------------------
-- PARKED STRUCTURAL ACTIONS
-- A 1–2 CC head of a split dump must not run unbind or pan-mode switches
-- right away: they are parked and executed only after the tick stops looking
-- like the head of a dump (or the park expires).
---------------------------------------------------------------------------
function park_action(a, cc, now)
  local p = S.park
  if not p then p = { t0 = now, seen = {}, acts = {} }; S.park = p end
  p.seen[cc] = true
  p.acts[#p.acts + 1] = a
end

-- the parked actions really happened
function park_run()
  local p = S.park
  S.park = nil
  if not p then return end
  for _, a in ipairs(p.acts) do
    if a.kind == "unbind" then
      clear_bind(a.bk)
    elseif a.kind == "panmode" then
      if CFG.allow_panmode_change and tr_ok(a.tr) then set_info(a.tr, "I_PANMODE", 5) end
    end
  end
end

-- Decides the fate of the parked actions for this tick. Called right after
-- classify_burst, before the events are applied.
function resolve_park(plan, decoded, now)
  local p = S.park
  if not p then return end
  if plan.fire_at then S.park = nil; return end     -- it was a dump head after all
  if S.burst.st == "hold" then
    if plan.replay then park_run() end              -- the hold turned out to be movement
    return                                          -- else keep waiting
  end
  local new = false
  for _, e in ipairs(decoded) do
    if e.t == 0xB0 and not p.seen[e.a] then p.seen[e.a] = true; new = true end
  end
  if new and now - p.t0 <= CFG.burst_window then return end   -- still looks like a dump head
  park_run()                                        -- no CCs, only repeats, or the window is over
end

-- one decoded MIDI event through the normal path; dropped CCs only move S.phys
function midi_apply(e, now, drop)
  if e.t == 0xB0 then
    if drop and drop[e.a] then S.phys[e.a] = e.b else on_cc(e.a, e.b, now) end
  elseif e.t == 0x90 then on_note(e.a, e.b > 0, now)
  elseif e.t == 0x80 then on_note(e.a, false, now) end
end

function on_cc(cc, val, now)
  local c = cc_of[cc]
  if not c then
    dbg("unknown CC", cc, val)
    return
  end
  local prev = S.phys[cc]
  S.phys[cc] = val
  if not S.enabled then return end
  if c.strip and c.strip > CFG.bank_size then return end

  if c.kind == "bot" and master_layer() then   -- Bank Right held: bottom knob = master pan
    c = { kind = "mpan", strip = c.strip }
    master_touch()
  end

  if S.mode == "instrument" and (c.kind == "top" or c.kind == "mid" or c.kind == "bot") then
    local bk = c.kind .. c.strip
    if S.solo_held then                       -- Solo + knob: forget this binding (parked, not yet executed)
      park_action({ kind = "unbind", bk = bk }, cc, now)
      S.solo_used = true
      return
    end
    if S.learn_mode and prev ~= nil and math.abs(val - prev) > 0 then
      if S.learn_key ~= bk then start_learn(bk) end
    end
    local b = resolve_bind(bk, now)
    if not b then return end
    c = { kind = "fxbind", strip = c.strip, bk = bk, b = b }
  end

  local tr = track_for(c)
  if not tr then return end
  local key = key_of(c)

  if c.kind == "mid" and S.solo_held then
    -- Solo + middle knob: switch the track to stereo pan (only when the user allowed it)
    if not CFG.allow_panmode_change then panmode_change_off() end
    park_action({ kind = "panmode", tr = tr }, cc, now)
    S.solo_used = true
    S.picked[key] = nil
    return
  end

  if prev ~= nil and val == prev then return end   -- a repeated position: dump tail or an extreme, never a write

  local ad = A[c.kind]
  local cur = ad.get(tr, c)
  if cur == nil then return end
  local v = val / 127

  if not S.picked[key] then
    local crossed = prev ~= nil and ((prev / 127 - cur) * (v - cur) <= 0)
    if math.abs(v - cur) <= CFG.pickup_window / 127 or crossed then
      S.picked[key] = true
      S.key_info[key] = c
    else
      return
    end
  end
  ad.set(tr, v, c)
  S.last[key] = ad.get(tr, c)
end

-- If a parameter was changed in REAPER itself, pickup is needed again.
function check_external()
  for key, picked in pairs(S.picked) do
    if picked then
      local c = S.key_info[key]
      if c and c.kind == "fxbind" then
        c.b = resolve_bind(c.bk)              -- the plugin may be gone
        if not c.b then c = nil end
      end
      local tr = c and track_for(c)
      local cur = tr and A[c.kind].get(tr, c)
      if cur == nil or math.abs(cur - (S.last[key] or cur)) > 0.01 then
        S.picked[key] = nil
      end
    end
  end
end

---------------------------------------------------------------------------
-- READING MIDI
---------------------------------------------------------------------------
function poll_midi(now)
  burst_expire(now)
  if S.midi_flush then
    -- the input was lost and came back: skip everything buffered before the loss
    S.midi_flush = false
    local seq = R.MIDI_GetRecentInputEvent(0)
    if seq and seq ~= 0 then S.last_seq = seq end
    return
  end
  local newest
  local evs = {}
  for idx = 0, 4095 do
    local seq, buf, _, dev = R.MIDI_GetRecentInputEvent(idx)
    if not seq or seq == 0 then break end
    if idx == 0 then newest = seq end
    if S.last_seq and seq <= S.last_seq then break end
    -- 0x10000 is set when the input is enabled for control messages only: keep the device number
    if S.last_seq and S.in_idx[(dev or -1) & 0xFFFF] and buf and #buf >= 3 then evs[#evs + 1] = buf end
  end
  if newest then S.last_seq = newest elseif S.last_seq == nil then S.last_seq = 0 end

  -- decode to a chronological list
  local decoded = {}
  for k = #evs, 1, -1 do
    local b1, b2, b3 = evs[k]:byte(1, 3)
    local t, ch = b1 & 0xF0, b1 & 0x0F
    if (t == 0xB0 or t == 0x90 or t == 0x80) and (CFG.midi_channel == nil or ch == CFG.midi_channel) then
      decoded[#decoded + 1] = { t = t, a = b2, b = b3 }
    end
  end

  if CFG.send_all_note then          -- Send All sends its own note: no dump detection needed
    resolve_park({ drop = {} }, decoded, now)   -- parks still resolve by the normal rules
    for _, e in ipairs(decoded) do midi_apply(e, now) end
    return
  end
  local plan = classify_burst(decoded, now)
  resolve_park(plan, decoded, now)         -- parked structural actions: run or keep waiting
  if plan.skip then return end             -- ambiguous start: held, nothing applied yet
  if plan.replay then                      -- modifier notes pressed before the first buffered CC
    for _, e in ipairs(plan.replay) do midi_apply(e, now) end
  end
  if plan.fire_at == 0 then on_sendall_burst(now) end   -- the fire sees the modifier, and consumes its usage
  if plan.replay_post then                 -- notes that came after a buffered CC: the fire already used the modifier
    for _, e in ipairs(plan.replay_post) do midi_apply(e, now) end
  end
  for i, e in ipairs(decoded) do
    if plan.fire_at == i then on_sendall_burst(now) end
    midi_apply(e, now, plan.drop)
  end
end

---------------------------------------------------------------------------
-- LEDs
---------------------------------------------------------------------------
function update_leds(now)
  local m = CFG.map
  local force = now - S.led_t >= CFG.led_refresh_s
  if force then S.led_t = now end
  local want = {}
  if S.anim then
    -- start-up circle: Mute 1..8, then Rec 8..1, one LED at a time
    if not S.anim.t0 then S.anim.t0 = now end
    local idx = math.floor((now - S.anim.t0) / CFG.startup_step_s) + 1
    if idx > #S.anim.seq then
      S.anim = nil
      S.tint_full = true   -- the fill animation is over: a later reconnect keeps the tint
      S.led = {}  -- the normal state is sent again right below
      force = true
    else
      want[S.anim.seq[idx]] = true
    end
  end
  if not S.anim then
    if S.enabled then
      local blink = math.floor(now * CFG.blink_hz * 2) % 2 == 0
      local flashing = now < S.flash_until
      for i = 1, CFG.bank_size do
        local tr = S.strips[i]
        local mu, re = false, false
        if S.mode == "instrument" then
          local b = strip_main_bind(i)
          if b then
            mu = fx_window_open(b.tr, b.fx)
            re = info(b.tr, "I_SELECTED") ~= 0
          end
          if S.learn_key and tonumber(S.learn_key:match("%d+$")) == i then mu = blink end
        elseif tr then
          local soloed = info(tr, "I_SOLO") ~= 0
          if CFG.solo_leds_on_mute and S.solo_held then mu = soloed
          elseif soloed then mu = blink
          else mu = info(tr, "B_MUTE") ~= 0 end
          if m.solo_strip then want[m.solo_strip[i]] = soloed end
          if flashing then
            if S.flash_page <= 8 then re = i <= S.flash_page
            else re = blink and i <= math.min(S.flash_page - 8, 8) end
          elseif now < S.mode_flash_until then re = i <= S.rec_mode
          else re = rec_state(tr) end
        end
        want[m.mute[i]] = mu
        want[m.rec[i]] = re
      end
      if S.mode_flash then
        if now < S.mode_flash.t_end then
          for i = 1, 8 do want[S.mode_flash.row == "mute" and m.mute[i] or m.rec[i]] = true end
        else
          S.mode_flash = nil
        end
      end
      -- Bank Right blinks faster the further the bank is from the first one;
      -- on the first bank both Bank LEDs are dark
      local b = math.ceil((S.first - 1) / CFG.bank_size)
      if b > 0 then
        local hz = math.min(CFG.bank_blink_base_hz + (b - 1) * CFG.bank_blink_step_hz, CFG.bank_blink_max_hz)
        want[m.bank_right] = math.floor(now * hz * 2) % 2 == 0
      end
    else
      -- paused: both Bank LEDs lit steadily, everything else dark
      want[m.bank_left], want[m.bank_right] = true, true
    end
  end
  for _, note in ipairs(led_notes) do led_set(note, want[note] or false, force) end
end

