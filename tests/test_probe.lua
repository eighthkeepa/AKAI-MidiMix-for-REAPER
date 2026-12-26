-- Проверка AKAI MidiMix probe.lua на макете REAPER.
-- Запуск: python3 -I tests/run.py  (из корня репозитория)

local mock = dofile("tests/mock_reaper.lua")
local passes, fails = 0, 0
local current = "?"

local function check(cond, msg)
  if cond then passes = passes + 1
  else fails = fails + 1; print("  ПРОВАЛ [" .. current .. "]: " .. msg) end
end
local function test(name, fn) current = name; print("* " .. name); fn() end

-- новая проба на новом макете
local function probe(opts)
  local R, st = mock.new(opts)
  _G.reaper = R
  dofile("MIDI/AKAI MidiMix probe.lua")
  return st
end
local function text_of(st) return table.concat(st.console) end
local function has(st, key) return text_of(st):find(key, 1, true) ~= nil end
local function count(st, pattern) return select(2, text_of(st):gsub(pattern, "")) end
-- строки, где встречаются оба фрагмента
local function both(st, a, b)
  local n = 0
  for l in text_of(st):gmatch("[^\n]+") do
    if l:find(a, 1, true) and l:find(b, 1, true) then n = n + 1 end
  end
  return n
end

test("монитор 30 с: выдёргивание, возврат с другим индексом; диоды; события", function()
  local st = probe({ resource_path = "/tmp" })
  st.run(3)
  st.in_names, st.out_names = { "Other" }, { "Other" }   -- отключили MidiMix
  st.run(10)
  st.in_names = { "Other", "Extra", "MIDI Mix" }         -- вернулось, вход теперь [2]
  st.out_names = { "Other", "MIDI Mix" }                 -- выход снова [1]
  st.dev_in = 2                                          -- события идут с нового индекса
  st.run(18)                                             -- 31 с суммарно: монитор закончен
  for _, key in ipairs({
    "Diagnostic monitor for 30 s",
    "MONITOR input  [1] present=true  MIDI Mix",
    "Monitor finished (30 s)",
    "By name: input [2], output [1]",
    "LED test: watch the device",
  }) do
    check(has(st, key), "в логе нет: " .. key)
  end

  -- диоды: 30 нот * 0.4 с
  st.run(13)
  local lit = {}
  for _, m in ipairs(st.out) do if m[3] == 127 then lit[m[2]] = true end end
  local n = 0; for _ in pairs(lit) do n = n + 1 end
  check(n == 30, "зажжено 30 разных нот, а " .. n)
  check(has(st, "LED test finished"), "тест диодов не завершён")

  st.note_on(1); st.run(0.1); st.note_off(1); st.run(0.1)
  st.cc(19, 64); st.run(0.1)
  st.push(0x90, 1, 127, 0); st.run(0.1)         -- чужое устройство
  for i = 1, 20 do st.cc(30 + i, i) end st.run(0.1)
  st.exit()
  for _, key in ipairs({ "NOTE ON", "NOTE OFF", "fader 1", "(other)", "DUMP", "mute 1", "probe stopped" }) do
    check(has(st, key), "в логе нет: " .. key)
  end
  check(count(st, "%(other%)") == 1, "чужих событий ровно одно")
  check(not has(st, "error: "), "в логе есть ошибки")
end)

test("вход включён только для control messages (бит 0x10000 в индексе)", function()
  local st = probe({ resource_path = "/tmp" })
  st.run(31.5)                                           -- монитор закончен
  st.dev_in = 1 | 0x10000
  st.note_on(1); st.run(0.1); st.note_off(1); st.run(0.1)
  st.cc(19, 64); st.run(0.1)
  st.push(0x90, 3, 127, 0 | 0x10000); st.run(0.1)        -- чужое устройство с тем же битом
  st.exit()
  check(both(st, "(other)", "NOTE ON") == 1, "чужое событие — единственная строка (other) с NOTE ON")
  check(both(st, "(other)", "mute 1") == 0 and both(st, "(other)", "fader 1") == 0, "события MidiMix напечатаны без (other)")
  check(count(st, "%(other%)") == 1, "чужих событий ровно одно (rec arm 1 с устройства 0)")
  check(has(st, "rec arm 1"), "чужое событие напечатано как (other)")
  check(not has(st, "from another device: MIDI Mix"), "MidiMix не назван чужим устройством")
  check(not has(st, "error: "), "в логе есть ошибки")
end)

test("выход появился во время монитора: тест диодов идёт", function()
  local st = probe({ resource_path = "/tmp", out_names = { "Other" } })   -- выхода MidiMix нет
  st.run(10)
  st.out_names = { "Other", "MIDI Mix" }                                   -- выход появился
  st.run(21.5)                                                             -- монитор закончен
  check(has(st, "LED test: watch the device"), "тест диодов объявлен")
  check(not has(st, "LED test skipped"), "пропуска нет")
  st.run(13)
  local lit = {}
  for _, m in ipairs(st.out) do if m[3] == 127 then lit[m[2]] = true end end
  local n = 0; for _ in pairs(lit) do n = n + 1 end
  check(n == 30, "зажжено 30 разных нот, а " .. n)
  check(has(st, "LED test finished"), "тест диодов завершён")
  st.exit()
end)

test("выход исчез во время монитора: тест диодов пропущен", function()
  local st = probe({ resource_path = "/tmp" })
  st.run(10)
  st.out_names = { "Other" }                -- выход пропал и не вернулся
  st.run(21.5)
  check(count(st, "LED test skipped") == 1, "ровно одна строка о пропуске")
  check(has(st, "LED test skipped: MidiMix output not found"), "текст строки о пропуске")
  check(not has(st, "LED test: watch the device"), "тест диодов не объявлен")
  st.run(13)
  check(#st.out == 0, "сообщений для диодов нет, а " .. #st.out)
  check(count(st, "LED: note ") == 0, "пустых строк «LED: note» нет")
  st.note_on(1); st.run(0.1); st.note_off(1); st.run(0.1)
  check(has(st, "NOTE ON"), "события по-прежнему печатаются")
  st.exit()
end)

test("отключённый посторонний порт не помечается как MIDI Mix", function()
  local st = probe({ resource_path = "/tmp", in_names = { { name = "Other", ok = false }, "MIDI Mix" } })
  st.run(31)                                          -- монитор закончился
  st.terminate()
  check(has(st, "MONITOR input  [0] present=false Other"), "строка отключённого порта не выведена")
  check(both(st, "present=false", "<== MidiMix") == 0, "отключённый порт помечен как MidiMix")
  check(has(st, "By name: input [1]"), "By name выбрал не тот вход")
end)

test("отключённый порт с именем MIDI Mix не выбирается и не помечается", function()
  local st = probe({ resource_path = "/tmp", in_names = { { name = "MIDI Mix", ok = false }, "Other" } })
  st.run(31)                                          -- монитор закончился, LED-тест пропущен
  st.note_on(60); st.run(0.1); st.note_off(60); st.run(0.1)
  st.terminate()
  check(both(st, "present=false", "<== MidiMix") == 0, "отключённый MIDI Mix помечен как найденный")
  check(has(st, "By name: input not found"), "By name нашёл отключённый порт")
  check(has(st, "NOTE ON"), "события печатаются")
end)

print(string.format("\nИтого: %d проверок прошло, %d провалено", passes, fails))
return fails
