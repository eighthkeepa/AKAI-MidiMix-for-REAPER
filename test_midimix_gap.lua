-- SPDX-License-Identifier: GPL-3.0-or-later
-- Из корня репозитория: lua5.4 test_midimix_gap.lua
-- Цель: Send All сменил режим, при этом ни одно положение не записано в микс.
-- Проверь 1+пауза+32 и 2+пауза+31 при 30 мс на тик. Включены контроли без паузы.
-- Для агента: фиксировать записи до распознавания. Последующий откат не годится.
-- Сохрани защиту Solo и быстрый путь для подтверждённого движения.
-- Отдельно укажи изменение задержки одиночного CC в тиках.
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
local failures=0
for gap=0,1 do
  for split=1,3 do
    local s=setup()
    local w=#s.writes
    for i,id in ipairs(ids) do
      s.cc(id,id==16 and 82 or 30)
      if i==split then
        s.tick(.03)
        for _=1,gap do s.tick(.03) end
      end
    end
    local early=#s.writes-w
    s.tick(.03)
    s.run(.66)
    local gain=s.tracks[1].sends[1].D_VOL
    local writes=#s.writes-w
    s.note_on(1) s.tick(.03) s.note_off(1) s.tick(.03)
    local switched=s.tracks[1].fxlist[1].window==true
    local ok=switched and writes==0 and gain==1 and #s.violations==0
      and not table.concat(s.console):lower():find("error",1,true)
    print(("%s  %d+%d  empty=%d  early=%d  writes=%d  gain=%.6f  Instrument=%s")
      :format(ok and "PASS" or "FAIL",split,33-split,gap,early,writes,gain,tostring(switched)))
    if not ok then failures=failures+1 end
  end
end
-- Диагностика, без навязывания лимита задержки. Каждая цифра — число записей за тик.
local function probe(n)
  local s=setup()
  local counts={}
  for i=1,n+7 do
    local w=#s.writes
    if i<=n then s.cc(19,78+3*i) end
    s.tick(.03)
    counts[i]=#s.writes-w
  end
  print(("CC19, %d events then 7 idle polls, writes per poll: %s"):format(n,table.concat(counts,",")))
end
probe(1)
probe(10)
_G.reaper=nil
assert(failures==0,failures.." of 6 Send All cases failed")
return 0
