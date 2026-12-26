-- SPDX-License-Identifier: GPL-3.0-or-later
-- Run from project root with lua5.4 test_midimix_fx_gap.lua
-- Same Send All splits as test_midimix_gap.lua, from Instrument back to Mixer.
-- CC16 stays at 30 (control) or changes from 30 to 82 between two dumps.
-- Keep the FX parameter at 0.5. Reject even transient writes.
assert(not reaper, "Run outside REAPER")
local mock = dofile("tests/mock_reaper.lua")
local function setup()
  local r,s = mock.new({validate_ptr=true})
  _G.reaper = r
  s.ext["MidiMixLua_settings/highlight"]="none"
  s.ext["MidiMixLua_settings/startup_anim"]="false"
  for i=1,10 do s.add_track("Track "..i) end
  s.add_send(s.tracks[1],s.tracks[9],1)
  s.tracks[1].fxlist={{name="Plugin",guid="{F1}",params={{name="Param",val=.5}}}}
  s.projext["MidiMixLua/bind_top1"]=s.tracks[1].guid.."|{F1}|0"
  dofile("MIDI/AKAI MidiMix.lua")
  s.run(.24)
  assert(s.toggles[1234]==1 and s.tracks[1].sends[1].D_VOL==1)
  return s
end
local ids={}
for _,base in ipairs({16,20,24,28,46,50,54,58}) do
  for d=0,3 do ids[#ids+1]=base+d end
end
ids[33]=62
local failed=0
for _,v in ipairs({30,82}) do
 for gap=0,1 do
  for split=1,3 do
    local s=setup()
    for _,id in ipairs(ids) do s.cc(id,30) end
    s.tick(.03); s.run(.66)
    s.note_on(1); s.tick(.03); s.note_off(1); s.tick(.03)
    assert(s.tracks[1].fxlist[1].window,"not in Instrument")
    s.note_on(1); s.tick(.03); s.note_off(1); s.tick(.03)
    assert(s.tracks[1].fxlist[1].params[1].val==.5)
    local w=#s.writes
    for i,id in ipairs(ids) do
      s.cc(id,id==16 and v or 30)
      if i==split then s.tick(.03) for _=1,gap do s.tick(.03) end end
    end
    local early=#s.writes-w
    s.tick(.03);s.run(.66)
    local fx=s.tracks[1].fxlist[1].params[1].val
    local writes=#s.writes-w
    s.note_on(1);s.tick(.03);s.note_off(1);s.tick(.03)
    local ok=early==0 and writes==0 and fx==.5 and s.tracks[1].B_MUTE==1
      and #s.violations==0 and not table.concat(s.console):lower():find("error",1,true)
    if not ok then failed=failed+1 end
    print(("%s CC16=%d gap=%d split=%d+%d early=%d writes=%d fx=%.6f Mixer=%s")
      :format(ok and "PASS" or "FAIL",v,gap,split,33-split,early,writes,fx,tostring(s.tracks[1].B_MUTE==1)))
    _G.reaper=nil
  end
 end
end
print(("PASS=%d FAIL=%d TOTAL=12"):format(12-failed,failed))
assert(failed==0,"Unexpected FX write or mode switch failure")
return 0
