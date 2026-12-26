-- @description AKAI MidiMix probe
-- @version 0.4
-- @author The Eighth
-- @about Checks which notes and CCs the Akai MidiMix sends and lights its LEDs one by one. Also monitors MIDI ports for 30 seconds (unplug/replug test).
-- @changelog
--   0.4: 30-second port monitor at start: once per second it logs every MIDI port's index, name and present flag; after the window the device is searched by name again and the LED test runs only if the output is there (otherwise one log line); events from an input enabled for control messages only are labelled as MidiMix events
--   0.3: renamed to "AKAI MidiMix probe"
--   0.2: all text in English
--   0.1: first version

--[[
  AKAI MidiMix probe, version 0.4

  What it does:
    1. Lists the MIDI devices and finds the MidiMix.
    2. Monitors all MIDI ports for 30 seconds: once per second it prints each
       port's index, name and present flag. Unplug the MidiMix during this
       window and plug it back in; the log shows whether the flag flips and
       whether the port index changes.
    3. Lights the LEDs one by one (notes 1..30), 0.4 s each. Watch which ones light up.
    4. Prints every event from the MidiMix: what was pressed/turned, note/CC number, value.
    5. Spots a "dump" (many CCs at once): that is what the Send All button does.
    6. Writes everything to the REAPER console and to midimix_probe_log.txt
       (REAPER resource folder: Options > Show REAPER resource path).

  Before you run it: Preferences > MIDI Devices. Enable the MidiMix as input
  (Enable input) and as output (Enable output). "Enable input for control messages" is not needed.

  What to press, in this order (once each, with a pause between):
    mute 1, rec arm 1, mute 8, rec arm 8, Bank Left, Bank Right, Solo,
    Send All (a short press, then hold it for a couple of seconds),
    one knob from each row on strips 1 and 8, fader 1, fader 8, master fader.
  Then send the file midimix_probe_log.txt to the author.

  Copyright (c) 2026 The Eighth. Licensed under the GNU GPL v3 or later (see LICENSE).
]]

local R = reaper
local MATCH = "midi%s*mix"

local log_path = R.GetResourcePath() .. "/midimix_probe_log.txt"
local f = io.open(log_path, "w")
local function out(s)
  R.ShowConsoleMsg(s .. "\n")
  if f then f:write(s .. "\n"); f:flush() end
end

-- Factory values, used to label the events
local known = {}
do
  local m = {
    fader = { 19, 23, 27, 31, 49, 53, 57, 61 },
    top = { 16, 20, 24, 28, 46, 50, 54, 58 },
    mid = { 17, 21, 25, 29, 47, 51, 55, 59 },
    bot = { 18, 22, 26, 30, 48, 52, 56, 60 },
    mute = { 1, 4, 7, 10, 13, 16, 19, 22 },
    rec = { 3, 6, 9, 12, 15, 18, 21, 24 },
  }
  for i = 1, 8 do
    known["cc" .. m.fader[i]] = "fader " .. i
    known["cc" .. m.top[i]] = "top knob " .. i
    known["cc" .. m.mid[i]] = "middle knob " .. i
    known["cc" .. m.bot[i]] = "bottom knob " .. i
    known["n" .. m.mute[i]] = "mute " .. i
    known["n" .. m.rec[i]] = "rec arm " .. i
  end
  known["cc62"] = "master fader"
  known["n25"] = "Bank Left"
  known["n26"] = "Bank Right"
  known["n27"] = "Solo"
end

out("=== AKAI MidiMix probe v0.4 ===")
out(os.date("%Y-%m-%d %H:%M:%S"))

local in_ok, out_idx = {}, nil
local function dev_name(i)
  i = (i or -1) & 0xFFFF   -- 0x10000 is set when the input is enabled for control messages only
  local ok, name = R.GetMIDIInputName(i, "")
  return ok and name or ("(device " .. tostring(i) .. ")")
end

out("-- MIDI inputs:")
for i = 0, R.GetNumMIDIInputs() - 1 do
  local ok, name = R.GetMIDIInputName(i, "")
  local hit = ok and name and name:lower():find(MATCH)
  out(string.format("  [%d] %s%s", i, tostring(name), hit and "   <== MidiMix" or ""))
  if hit then in_ok[i] = true end
end
out("-- MIDI outputs:")
for i = 0, R.GetNumMIDIOutputs() - 1 do
  local ok, name = R.GetMIDIOutputName(i, "")
  local hit = ok and name and name:lower():find(MATCH)
  out(string.format("  [%d] %s%s", i, tostring(name), hit and "   <== MidiMix" or ""))
  if hit and out_idx == nil then out_idx = i end
end
if next(in_ok) == nil then
  out("!! MidiMix input not found. Check the connection and Preferences > MIDI Devices.")
  out("   If the device has a different name, change MATCH at the top of the script.")
end
if out_idx == nil then
  out("!! MidiMix output not found: the LEDs cannot be tested.")
end

local function send(b1, b2, b3)
  if out_idx ~= nil then R.StuffMIDIMessage(16 + out_idx, b1, b2, b3) end
end

-- LED test (starts after the monitor window below)
local LED_FIRST, LED_LAST, LED_STEP = 1, 30, 0.4
local led_note, led_t = LED_FIRST - 1, R.time_precise()
local led_done = out_idx == nil

---------------------------------------------------------------------------
-- DIAGNOSTIC MONITOR: 30 s, once per second every MIDI port with its index,
-- name and present flag. Unplug and replug the MidiMix during this window:
-- the log shows whether the flag flips and whether the port index moves.
-- After the window the device is searched by name again.
---------------------------------------------------------------------------
local MONITOR_S, MONITOR_STEP = 30, 1
local mon_t0 = R.time_precise()
local mon_next = mon_t0 + MONITOR_STEP
local mon_done = false
local mon_intro = false
local mon_prev = { input = {}, output = {} }   -- snapshot of the previous second

local function monitor_tick(now)
  if now < mon_next then return end
  mon_next = now + MONITOR_STEP
  local t = now - mon_t0
  for _, kind in ipairs({ "input", "output" }) do
    local num = kind == "input" and R.GetNumMIDIInputs or R.GetNumMIDIOutputs
    local name_of = kind == "input" and R.GetMIDIInputName or R.GetMIDIOutputName
    local snap = {}
    for i = 0, num() - 1 do
      local ok, nm = name_of(i, "")
      snap[i] = {
        present = ok == true,
        -- NOTE: `ok and nm and nm:lower():find(MATCH)` yields false/false, and
        -- `false ~= nil` is true — a disabled port would look like a hit
        hit = ok == true and type(nm) == "string" and nm:lower():find(MATCH) ~= nil,
      }
      -- absent ports with an empty name carry no information: skip the noise
      if snap[i].present or (nm and nm ~= "") then
        local tag = snap[i].hit and "  <== MidiMix" or ""
        out(string.format("%8.3f  MONITOR %-6s [%d] present=%-5s %s%s",
          t, kind, i, tostring(snap[i].present), tostring(nm), tag))
        local p = mon_prev[kind][i]
        if p and (p.present ~= snap[i].present or p.hit ~= snap[i].hit) then
          out(string.format("         >> %s [%d]: present %s -> %s, MidiMix %s -> %s", kind, i,
            tostring(p.present), tostring(snap[i].present), tostring(p.hit), tostring(snap[i].hit)))
        end
      end
    end
    mon_prev[kind] = snap
  end
  if now - mon_t0 >= MONITOR_S then
    mon_done = true
    -- the port index may have changed: search the device by name again
    in_ok, out_idx = {}, nil
    for i = 0, R.GetNumMIDIInputs() - 1 do
      local ok, nm = R.GetMIDIInputName(i, "")
      if ok and nm and nm:lower():find(MATCH) then in_ok[i] = true end
    end
    for i = 0, R.GetNumMIDIOutputs() - 1 do
      local ok, nm = R.GetMIDIOutputName(i, "")
      if ok and nm and nm:lower():find(MATCH) and out_idx == nil then out_idx = i end
    end
    led_done = out_idx == nil   -- the output may have appeared or disappeared during the monitor
    local ins = {}
    for i in pairs(in_ok) do ins[#ins + 1] = i end
    table.sort(ins)
    out(string.format("-- Monitor finished (%.0f s). By name: input %s, output %s.",
      MONITOR_S,
      #ins > 0 and "[" .. table.concat(ins, ",") .. "]" or "not found",
      out_idx ~= nil and ("[" .. out_idx .. "]") or "not found"))
    led_t = now   -- the LED test starts now, not 30 seconds ago
    if not led_done then
      out("-- LED test: watch the device. The note number is printed when an LED is lit.")
    else
      out("-- LED test skipped: MidiMix output not found. Now press buttons and turn knobs.")
    end
  end
end

-- Reading events
local last_seq
do
  local seq = R.MIDI_GetRecentInputEvent(0)
  last_seq = (seq and seq > 0) and seq or 0
end
local burst = { t0 = -100, seen = {}, n = 0, shown = false }
local pressed = {}

local function describe(b1, b2, b3)
  local t, ch = b1 & 0xF0, (b1 & 0x0F) + 1
  if t == 0x90 and b3 > 0 then
    return string.format("NOTE ON    ch%d note %-3d vel %-3d  %s", ch, b2, b3, known["n" .. b2] or "(?)"), "n" .. b2
  elseif t == 0x80 or (t == 0x90 and b3 == 0) then
    return string.format("NOTE OFF   ch%d note %-3d vel %-3d  %s", ch, b2, b3, known["n" .. b2] or "(?)"), "n" .. b2
  elseif t == 0xB0 then
    return string.format("CC         ch%d cc   %-3d val %-3d  %s", ch, b2, b3, known["cc" .. b2] or "(?)"), "cc" .. b2
  end
  return string.format("OTHER      bytes %d %d %d", b1, b2 or -1, b3 or -1), nil
end

local function tick()
  local now = R.time_precise()
  if not mon_done then
    if not mon_intro then
      mon_intro = true
      out(string.format("-- Diagnostic monitor for %.0f s, one line per second. Unplug and replug the MidiMix now if you test that.", MONITOR_S))
    end
    monitor_tick(now)
    return
  end

  -- LEDs
  if not led_done and now - led_t >= LED_STEP then
    if led_note >= LED_FIRST then send(0x90, led_note, 0) end
    led_note = led_note + 1
    led_t = now
    if led_note > LED_LAST then
      led_done = true
      out("-- LED test finished. Now press buttons and turn knobs.")
    else
      send(0x90, led_note, 127)
      out("   LED: note " .. led_note)
    end
  end

  -- events
  local evs = {}
  local newest
  for idx = 0, 4095 do
    local seq, buf, _, dev = R.MIDI_GetRecentInputEvent(idx)
    if not seq or seq == 0 then break end
    if idx == 0 then newest = seq end
    if seq <= last_seq then break end
    evs[#evs + 1] = { buf = buf, dev = (dev or -1) & 0xFFFF }
  end
  if newest then last_seq = newest end

  for k = #evs, 1, -1 do
    local e = evs[k]
    if #e.buf >= 1 then
      local b1, b2, b3 = e.buf:byte(1, 3)
      local text, key = describe(b1, b2 or 0, b3 or 0)
      local mine = in_ok[e.dev] and "" or ("  [from another device: " .. dev_name(e.dev) .. "]")
      if in_ok[e.dev] or next(in_ok) == nil then
        out(string.format("%8.3f  %s", now, text))
        -- a burst of CCs
        if (b1 & 0xF0) == 0xB0 then
          if now - burst.t0 > 0.2 then burst = { t0 = now, seen = {}, n = 0, shown = false } end
          if not burst.seen[b2] then burst.seen[b2] = true; burst.n = burst.n + 1 end
          if burst.n >= 15 and not burst.shown then
            burst.shown = true
            out("   >>> DUMP: " .. burst.n .. " different CCs in 0.2 s (looks like Send All)")
          end
        end
      else
        out(string.format("%8.3f  (other) %s%s", now, text, mine))
      end
    end
  end
end

local function loop()
  local ok, err = pcall(tick)
  if not ok then out("error: " .. tostring(err)) end
  R.defer(loop)
end

R.atexit(function()
  for n = 0, 40 do send(0x90, n, 0) end
  out("=== probe stopped ===")
  if f then f:close() end
end)

out("Running. To stop: close the script window or Actions > Terminate.")
loop()
