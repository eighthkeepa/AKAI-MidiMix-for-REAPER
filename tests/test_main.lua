-- Проверка логики AKAI MidiMix.lua на макете REAPER.
-- Запуск: python3 tests/run.py  (из папки проекта)

local mock = dofile("tests/mock_reaper.lua")
local passes, fails = 0, 0
local current = "?"

local function check(cond, msg)
  if cond then passes = passes + 1
  else fails = fails + 1; print("  ПРОВАЛ [" .. current .. "]: " .. msg) end
end
local function near(a, b, eps) return math.abs(a - b) <= (eps or 1e-6) end

local n_dir = 0
local function setup(opts)
  opts = opts or {}
  if opts.cfg then
    n_dir = n_dir + 1
    local dir = "/tmp/mmtest_" .. n_dir
    os.execute("mkdir -p " .. dir)
    local f = io.open(dir .. "/midimix_config.lua", "w")
    f:write(opts.cfg)
    f:close()
    opts.script_path = dir .. "/AKAI MidiMix.lua"
  end
  local R, st = mock.new(opts)
  _G.reaper = R
  for i = 1, (opts.tracks or 10) do st.add_track("T" .. i) end
  if opts.before then opts.before(st) end
  dofile("MIDI/AKAI MidiMix.lua")
  st.run(1.4)  -- the start-up LED circle takes ~1.1 s
  return st
end

local function no_errors(st)
  for _, line in ipairs(st.console) do
    if line:find("[Ee]rror") then check(false, "в консоли: " .. line) return end
  end
  check(true, "нет ошибок")
end

local function press(st, note, hold)
  st.note_on(note); st.run(hold or 0.06); st.note_off(note); st.run(0.06)
end
local function norm_of(db_gain_norm) return db_gain_norm end
-- ступень фейдера, соответствующая усилению 1 (0 дБ) в макете
local function step_for_gain(g)
  local R = _G.reaper
  return R.DB2SLIDER(20 * math.log(g, 10)) / R.DB2SLIDER(12) * 127
end

-- Номера по умолчанию
local MUTE = { 1, 4, 7, 10, 13, 16, 19, 22 }
local REC = { 3, 6, 9, 12, 15, 18, 21, 24 }
local FADER = { 19, 23, 27, 31, 49, 53, 57, 61 }
local TOP = { 16, 20, 24, 28, 46, 50, 54, 58 }
local MID = { 17, 21, 25, 29, 47, 51, 55, 59 }
local BOT = { 18, 22, 26, 30, 48, 52, 56, 60 }
local BL, BR, SOLO, SENDALL = 25, 26, 27, 28

local function test(name, fn) current = name; print("* " .. name); fn() end

---------------------------------------------------------------------------
test("старт: устройство найдено, диоды банка горят, остальные нет", function()
  local st = setup()
  check(st.led(BL) == 0 and st.led(BR) == 0, "на первом банке bank-диоды тёмные")
  check(st.led(MUTE[1]) == 0, "mute-диод выключен")
  check(st.toggles[1234] == 1, "кнопка панели включена")
  no_errors(st)
end)

test("mute и rec", function()
  local st = setup()
  press(st, MUTE[1])
  check(st.tracks[1].B_MUTE == 1, "трек 1 заглушён")
  check(st.led(MUTE[1]) == 127, "mute-диод горит")
  press(st, MUTE[1])
  check(st.tracks[1].B_MUTE == 0, "mute снят")
  press(st, REC[3])
  check(st.tracks[3].I_RECARM == 1, "rec трека 3")
  check(st.led(REC[3]) == 127, "rec-диод горит")
  no_errors(st)
end)

test("фейдер: подхват, потом управление", function()
  local st = setup()
  local zero = step_for_gain(1)
  st.cc(FADER[1], 5); st.run(0.1)
  check(near(st.tracks[1].D_VOL, 1), "далеко от значения: ничего не меняется")
  st.cc(FADER[1], 20); st.run(0.1)
  check(near(st.tracks[1].D_VOL, 1), "всё ещё до значения")
  st.cc(FADER[1], math.floor(zero) + 10); st.run(0.1)
  check(st.tracks[1].D_VOL ~= 1, "перешли значение: подхват сработал")
  local v1 = st.tracks[1].D_VOL
  st.cc(FADER[1], 40); st.run(0.21)                    -- K1 п.5: микшерный CC применяется к окну
  check(st.tracks[1].D_VOL < v1, "дальше управляет")
  st.cc(FADER[1], 0); st.run(0.21)                     -- K1 п.5
  check(st.tracks[1].D_VOL == 0, "нижний край = тишина")
  no_errors(st)
end)

test("внешнее изменение в REAPER снова требует подхвата", function()
  local st = setup()
  local zero = math.floor(step_for_gain(1))
  st.cc(FADER[1], zero); st.run(0.1)           -- совпало, подхват
  st.cc(FADER[1], zero - 5); st.run(0.1)
  local v = st.tracks[1].D_VOL
  check(v < 1, "управляет")
  st.tracks[1].D_VOL = 2.0                    -- изменили мышью в REAPER
  st.run(0.2)
  st.cc(FADER[1], zero - 20); st.run(0.1)
  check(near(st.tracks[1].D_VOL, 2.0), "фейдер не трогает трек, пока не подхвачен")
end)

test("pan и ширина", function()
  local st = setup({ cfg = "return { allow_panmode_change = true }" })
  st.cc(BOT[1], 64); st.run(0.1)
  check(near(st.tracks[1].D_PAN, 0), "центр, прилипание")
  st.cc(BOT[1], 127); st.run(0.1)
  check(near(st.tracks[1].D_PAN, 1, 0.01), "pan вправо")
  -- ширина молчит вне stereo pan
  st.cc(MID[1], 127); st.run(0.1)
  check(st.tracks[1].D_WIDTH == 1, "ширина не меняется вне stereo pan")
  -- Solo + средняя ручка включает stereo pan (только если разрешено)
  st.note_on(SOLO); st.run(0.06)
  st.cc(MID[1], 100); st.run(0.24)                   -- структурный одиночный CC: подтверждение на 7-м тике (K1 п.4)
  st.note_off(SOLO); st.run(0.06)
  check(st.tracks[1].I_PANMODE == 5, "режим stereo pan включён")
  check(st.tracks[1].I_SOLO == 0, "а соло банка не сработало (Solo использован как Shift)")
  st.cc(MID[1], 127); st.run(0.1)
  st.cc(MID[1], 0); st.run(0.1)
  check(near(st.tracks[1].D_WIDTH, -1, 0.01), "ширина управляется")
  no_errors(st)
end)

test("скрипт сам не меняет режим pan (по умолчанию), ширина только в stereo pan", function()
  local st = setup()
  st.note_on(SOLO); st.run(0.06)
  st.cc(MID[1], 100); st.run(0.1)
  st.note_off(SOLO); st.run(0.06)
  check(st.tracks[1].I_PANMODE == 0, "Solo + средняя ручка не меняет режим pan")
  check(st.tracks[1].I_SOLO == 0, "Solo использован как Shift")
  st.cc(MID[1], 127); st.run(0.1); st.cc(MID[1], 0); st.run(0.1)
  check(st.tracks[1].D_WIDTH == 1, "ширина вне stereo pan не трогается")
  st.tracks[1].I_PANMODE = 5                       -- пользователь сам включил stereo pan
  st.cc(MID[1], 127); st.run(0.1); st.cc(MID[1], 0); st.run(0.1)
  check(near(st.tracks[1].D_WIDTH, -1, 0.01), "в stereo pan ширина управляется")
  no_errors(st)
  local st2 = setup({ cfg = "return { width_needs_stereo_pan = false }" })
  st2.cc(MID[1], 127); st2.run(0.1); st2.cc(MID[1], 0); st2.run(0.1)
  check(near(st2.tracks[1].D_WIDTH, -1, 0.01), "width_needs_stereo_pan = false: ширина везде")
  no_errors(st2)
end)

test("Solo + Mute: соло одного трека", function()
  local st = setup()
  st.note_on(SOLO); st.run(0.06)
  st.note_on(MUTE[2]); st.run(0.06); st.note_off(MUTE[2]); st.run(0.06)
  check(st.led(MUTE[2]) == 127, "пока держим Solo, диод показывает соло")
  check(st.led(MUTE[1]) == 0, "несолированный не горит")
  st.note_off(SOLO); st.run(0.06)
  check(st.tracks[2].I_SOLO == 2, "трек 2 в соло")
  check(st.tracks[1].I_SOLO == 0, "трек 1 нет")
  check(st.tracks[2].B_MUTE == 0, "mute не менялся")
  -- мигание
  local seen = {}
  for _ = 1, 40 do st.tick(0.05); seen[st.led(MUTE[2])] = true end
  check(seen[0] and seen[127], "диод солированного трека мигает")
  -- снять тем же способом
  st.note_on(SOLO); st.run(0.06)
  st.note_on(MUTE[2]); st.run(0.06); st.note_off(MUTE[2]); st.run(0.06)
  st.note_off(SOLO); st.run(0.06)
  check(st.tracks[2].I_SOLO == 0, "соло снято")
  no_errors(st)
end)

test("Solo коротко: соло всего банка, и обратно", function()
  local st = setup()
  press(st, SOLO)
  for i = 1, 8 do check(st.tracks[i].I_SOLO == 2, "трек " .. i .. " в соло") end
  check(st.tracks[9].I_SOLO == 0, "трек 9 вне банка")
  press(st, SOLO)
  for i = 1, 8 do check(st.tracks[i].I_SOLO == 0, "трек " .. i .. " снят") end
end)

test("Solo + Rec: rec на весь банк", function()
  local st = setup()
  st.note_on(SOLO); st.run(0.06)
  st.note_on(REC[4]); st.run(0.06); st.note_off(REC[4]); st.run(0.06)
  st.note_off(SOLO); st.run(0.06)
  for i = 1, 8 do check(st.tracks[i].I_RECARM == 1, "rec " .. i) end
  check(st.tracks[1].I_SOLO == 0, "соло не сработало")
  st.note_on(SOLO); st.run(0.06)
  st.note_on(REC[1]); st.run(0.06); st.note_off(REC[1]); st.run(0.06)
  st.note_off(SOLO); st.run(0.06)
  for i = 1, 8 do check(st.tracks[i].I_RECARM == 0, "rec снят " .. i) end
end)

test("банки: вправо, пустые полосы, влево, пробелы, прокрутка миксера", function()
  local st = setup({ tracks = 12 })
  check(st.tracks[1].I_SPACER == 1, "пробел над первым треком банка")
  check(st.tracks[9].I_SPACER == 1, "пробел под последним (над 9-м)")
  press(st, BR)
  check(st.mixer_scroll == st.tracks[9], "миксер прокручен к 9-му")
  check(st.tracks[1].I_SPACER == 0, "старый пробел снят")
  check(st.tracks[9].I_SPACER == 1, "пробел над 9-м")
  check(st.led(MUTE[5]) == 0 and st.led(REC[5]) == 0, "пустая полоса тёмная")
  press(st, MUTE[5])
  for i = 1, 12 do check(st.tracks[i].B_MUTE == 0, "пустая полоса ничего не делает") end
  press(st, MUTE[1])
  check(st.tracks[9].B_MUTE == 1, "первая полоса = 9-й трек")
  press(st, BR)
  check(st.mixer_scroll == st.tracks[9], "дальше края не уходим")
  press(st, BL)
  check(st.mixer_scroll == st.tracks[1], "назад к 1-му")
  check(st.tracks[1].I_SPACER == 1 and st.tracks[9].I_SPACER == 1, "пробелы вокруг первого банка")
  no_errors(st)
end)

test("Solo + Bank: сдвиг на 1 трек", function()
  local st = setup({ tracks = 12 })
  st.note_on(SOLO); st.run(0.06)
  st.note_on(BR); st.run(0.06); st.note_off(BR); st.run(0.06)
  st.note_off(SOLO); st.run(0.06)
  press(st, MUTE[1])
  check(st.tracks[2].B_MUTE == 1, "первая полоса = 2-й трек")
  check(st.tracks[1].I_SOLO == 0, "соло не сработало")
end)

test("обе Bank вместе: stereo pan всему банку (если разрешено)", function()
  local st = setup({ tracks = 12, cfg = "return { allow_panmode_change = true }" })
  st.note_on(BL); st.run(0.06)
  st.note_on(BR); st.run(0.06)
  st.note_off(BL); st.run(0.06); st.note_off(BR); st.run(0.06)
  for i = 1, 8 do check(st.tracks[i].I_PANMODE == 5, "stereo pan " .. i) end
  check(st.tracks[9].I_PANMODE == 0, "вне банка не тронут")
  press(st, MUTE[1])
  check(st.tracks[1].B_MUTE == 1, "банк остался на месте")
  check(st.mixer_scroll == nil, "банк не сдвигался")
end)

test("обе Bank вместе по умолчанию не меняют режим pan", function()
  local st = setup({ tracks = 12 })
  st.note_on(BL); st.run(0.06)
  st.note_on(BR); st.run(0.06)
  st.note_off(BL); st.run(0.06); st.note_off(BR); st.run(0.06)
  for i = 1, 8 do check(st.tracks[i].I_PANMODE == 0, "режим pan не тронут " .. i) end
  no_errors(st)
end)

test("удаление трека банка: следующий подтягивается", function()
  local st = setup({ tracks = 12 })
  local t1, t2 = st.tracks[1], st.tracks[2]
  st.remove_track(t1)
  st.run(0.3)
  press(st, MUTE[1])
  check(t2.B_MUTE == 1, "первая полоса теперь бывший 2-й")
  -- удаление в середине
  local t5 = st.tracks[5]
  st.remove_track(st.tracks[3])
  st.run(0.3)
  press(st, MUTE[4])
  check(t5.B_MUTE == 1, "полосы сдвинулись")
  no_errors(st)
end)

test("скрытые в миксере треки пропускаются", function()
  local st = setup({ tracks = 10, before = function(s) s.tracks[2].B_SHOWINMIXER = 0 end })
  press(st, MUTE[2])
  check(st.tracks[3].B_MUTE == 1, "вторая полоса = 3-й трек")
  check(st.tracks[2].B_MUTE == 0, "скрытый не тронут")
end)

test("посылы: страницы, подсветка номера, ручка", function()
  local st = setup({
    cfg = "return { send_all_note = 28, global_sends = true }",
    before = function(s)
      local bus1 = s.add_track("Reverb")
      local bus2 = s.add_track("Delay")
      s.add_send(s.tracks[1], bus1, 1); s.add_send(s.tracks[1], bus2, 1)
      s.add_send(s.tracks[2], bus1, 1)
      s.tracks[3].I_RECARM = 1
    end,
  })
  press(st, SENDALL)          -- страница 2
  check(st.led(REC[1]) == 127 and st.led(REC[2]) == 127, "диоды Rec 1-2 горят (страница 2)")
  check(st.led(REC[3]) == 0, "rec-диод 3 не горит, хотя трек взведён: показываем номер страницы")
  st.run(1.5)
  check(st.led(REC[3]) == 127, "после показа диоды вернулись к rec-состоянию")
  check(st.led(REC[1]) == 0, "rec-диод 1 вернулся")
  -- ручка верхнего ряда: страница 2 -> второй посыл трека 1
  local zero = math.floor(step_for_gain(1))
  st.cc(TOP[1], zero); st.run(0.1)
  st.cc(TOP[1], zero - 20); st.run(0.1)
  check(st.tracks[1].sends[2].D_VOL < 1, "второй посыл изменён")
  check(st.tracks[1].sends[1].D_VOL == 1, "первый не тронут")
  -- у трека 2 нет второго посыла
  st.cc(TOP[2], zero); st.run(0.1); st.cc(TOP[2], 10); st.run(0.1)
  check(st.tracks[2].sends[1].D_VOL == 1, "у трека без этого посыла ручка молчит")
  press(st, SENDALL)          -- страницы по кругу: 2 -> 1
  st.cc(TOP[2], zero); st.run(0.1); st.cc(TOP[2], zero - 30); st.run(0.1)
  check(st.tracks[2].sends[1].D_VOL < 1, "на странице 1 трек 2 управляется")
  no_errors(st)
end)

test("посылы по имени получателя", function()
  local st = setup({
    cfg = "return { send_all_note = 28, sends_by_name = true, global_sends = true }",
    before = function(s)
      local bus1 = s.add_track("Reverb")
      local bus2 = s.add_track("Delay")
      s.add_send(s.tracks[1], bus1, 1)               -- Reverb
      s.add_send(s.tracks[2], bus2, 1); s.add_send(s.tracks[2], bus1, 1) -- Delay, Reverb
    end,
  })
  local zero = math.floor(step_for_gain(1))
  -- страница 1 = Reverb: у трека 2 это второй посыл
  st.cc(TOP[2], zero); st.run(0.1); st.cc(TOP[2], zero - 25); st.run(0.1)
  check(st.tracks[2].sends[2].D_VOL < 1 and st.tracks[2].sends[1].D_VOL == 1, "Reverb трека 2 — его второй посыл")
  no_errors(st)
end)

test("Send All удержание: выкл/вкл, блокировка", function()
  local st = setup({ cfg = "return { send_all_note = 28 }", tracks = 12 })
  st.note_on(SENDALL); st.run(1.3); st.note_off(SENDALL); st.run(0.1)
  check(st.led(BL) == 127 and st.led(BR) == 127, "пауза: оба bank-диода горят")
  check(st.toggles[1234] == 0, "кнопка панели выключена")
  check(st.tracks[1].I_SPACER == 0 and st.tracks[9].I_SPACER == 0, "пробелы убраны")
  press(st, MUTE[1])
  check(st.tracks[1].B_MUTE == 0, "кнопки заблокированы")
  st.cc(FADER[1], 10); st.cc(FADER[1], 120); st.run(0.1)
  check(near(st.tracks[1].D_VOL, 1), "фейдер заблокирован")
  press(st, BR)
  check(st.mixer_scroll == nil, "банк не листается")
  st.note_on(SENDALL); st.run(1.3); st.note_off(SENDALL); st.run(0.1)
  check(st.led(BL) == 0 and st.led(BR) == 0, "включились: bank-диоды снова тёмные")
  check(st.toggles[1234] == 1, "кнопка панели включена")
  check(st.tracks[1].I_SPACER == 1, "пробелы вернулись")
  press(st, MUTE[1])
  check(st.tracks[1].B_MUTE == 1, "кнопки снова работают")
  -- подхват сбросился: фейдер должен снова «дойти» до значения
  local zero = math.floor(step_for_gain(1))
  st.cc(FADER[2], 5); st.run(0.1)
  check(near(st.tracks[2].D_VOL, 1), "после включения нужен подхват")
  no_errors(st)
end)

test("Solo + Send All: снять все соло", function()
  local st = setup({ cfg = "return { send_all_note = 28 }" })
  press(st, SOLO)
  check(st.tracks[1].I_SOLO == 2, "соло банка")
  st.tracks[10].I_SOLO = 2
  st.note_on(SOLO); st.run(0.06)
  press(st, SENDALL)
  st.note_off(SOLO); st.run(0.06)
  local any = false
  for _, t in ipairs(st.tracks) do if t.I_SOLO ~= 0 then any = true end end
  check(not any, "все соло сняты")
  check(st.tracks[1].I_SOLO == 0, "и соло банка после отпускания Solo не вернулось")
end)

test("запасной путь: Send All как дамп CC", function()
  local st = setup({ cfg = "return { global_sends = true }" })
  local function dump()
    for i = 1, 8 do st.cc(FADER[i], 50); st.cc(TOP[i], 30); st.cc(MID[i], 30) end
    st.cc(62, 100)
  end
  dump(); st.run(0.1)
  check(st.tracks[1].D_VOL == 1, "дамп не двигает треки")
  st.run(0.7)
  check(st.led(REC[1]) == 127, "одно нажатие: страница сменилась (но у нас одна страница — показ номера)")
  st.run(1.5)
  -- двойное нажатие = вкл/выкл
  dump(); st.run(0.2); dump(); st.run(0.2)
  check(st.led(BL) == 127 and st.led(BR) == 127, "двойное нажатие выключило (пауза)")
  no_errors(st)
end)

test("канал и устройство фильтруются", function()
  local st = setup()
  st.note_on(MUTE[1], 1); st.run(0.1)
  check(st.tracks[1].B_MUTE == 0, "другой MIDI-канал игнорируется")
  st.push(0x90, MUTE[1], 127, 0); st.run(0.1)
  check(st.tracks[1].B_MUTE == 0, "другое устройство игнорируется")
  no_errors(st)
end)

test("вход включён только для control messages: бит 0x10000 в индексе устройства не мешает", function()
  local st = setup()
  st.dev_in = 1 | 0x10000                 -- REAPER ставит бит 0x10000, если вход включён только для control messages
  local step = math.floor(step_for_gain(1))
  st.cc(FADER[1], step); st.run(0.1); st.cc(FADER[1], step - 30); st.run(0.1)
  check(st.tracks[1].D_VOL < 1, "фейдер двигает громкость")
  st.cc(BOT[2], 64); st.run(0.1); st.cc(BOT[2], 127); st.run(0.1)
  check(near(st.tracks[2].D_PAN, 1, 0.01), "нижняя ручка двигает панораму")
  press(st, MUTE[3])
  check(st.tracks[3].B_MUTE == 1, "кнопка Mute работает")
  press(st, REC[4])
  check(st.tracks[4].I_RECARM == 1, "кнопка Rec работает")
  st.push(0x90, MUTE[5], 127, 0 | 0x10000); st.run(0.1)   -- чужое устройство с тем же битом
  check(st.tracks[5].B_MUTE == 0, "другое устройство по-прежнему игнорируется")
  no_errors(st)
end)

test("выход: пробелы сняты, диоды погашены", function()
  local st = setup({ tracks = 12 })
  press(st, MUTE[1])
  check(st.led(MUTE[1]) == 127, "диод горел")
  st.exit()
  check(st.tracks[1].I_SPACER == 0 and st.tracks[9].I_SPACER == 0, "пробелы убраны")
  check(st.led(MUTE[1]) == 0 and st.led(BL) == 0, "диоды погашены")
  check(st.toggles[1234] == 0, "кнопка панели выключена")
end)

test("после сбоя старые пробелы убираются при старте", function()
  local st = setup({
    tracks = 12,
    before = function(s)
      s.tracks[5].I_SPACER = 1
      s.ext["MidiMixLua/spacers"] = s.tracks[5].guid
    end,
  })
  check(st.tracks[5].I_SPACER == 0, "старый пробел убран")
  check(st.tracks[1].I_SPACER == 1, "новый поставлен")
end)

test("пробел, который поставил сам пользователь, не трогаем", function()
  local st = setup({ tracks = 12, before = function(s) s.tracks[9].I_SPACER = 1 end })
  press(st, BR)
  press(st, BL)
  st.exit()
  check(st.tracks[9].I_SPACER == 1, "пробел пользователя остался")
end)

test("если I_SPACER не работает — выключаем пробелы и говорим", function()
  local st = setup({ spacer_works = false })
  local said = false
  for _, l in ipairs(st.console) do if l:find("I_SPACER") then said = true end end
  check(said, "сообщение в консоли")
  no_errors(st)
end)

test("окно ReaImGui рисуется без ошибок", function()
  local st = setup({ gui = true, tracks = 3 })
  st.run(0.5)
  check(st.gui_calls > 20, "вызовы ReaImGui были")
  no_errors(st)
end)

test("без ReaImGui всё работает", function()
  local st = setup({ gui = false })
  press(st, MUTE[1])
  check(st.tracks[1].B_MUTE == 1, "работает без окна")
  no_errors(st)
end)

test("файл настроек midimix_config.lua", function()
  local st = setup({ cfg = "return { bank_size = 4, spacers = false, map = { mute = {2,5,8,11,14,17,20,23} } }" })
  press(st, 2)
  check(st.tracks[1].B_MUTE == 1, "новая нота mute")
  press(st, MUTE[1])
  check(st.tracks[1].B_MUTE == 1, "старая нота не работает (не должна менять)")
  press(st, 11)
  check(st.tracks[4].B_MUTE == 1, "полоса 4")
  press(st, 14)
  check(st.tracks[5].B_MUTE == 0, "полоса 5 вне банка из 4")
  check(st.tracks[1].I_SPACER == 0, "пробелы выключены")
  press(st, BR)
  check(st.mixer_scroll == st.tracks[5], "банк из 4 листается на 4")
  no_errors(st)
end)

test("мастер-фейдер", function()
  local st = setup()
  local zero = math.floor(step_for_gain(1))
  st.cc(62, zero); st.run(0.1)
  st.cc(62, zero - 30); st.run(0.1)
  check(st.R.GetMasterTrack().D_VOL < 1, "мастер управляется")
end)


test("bank-диод: мигает тем чаще, чем дальше банк", function()
  local st = setup({ tracks = 30 })
  local function toggles(secs)
    local from = #st.out
    st.run(secs)
    local n = 0
    for i = from + 1, #st.out do if st.out[i][2] == BR then n = n + 1 end end
    return n
  end
  check(toggles(2) == 0, "первый банк: диод не мигает")
  press(st, BR)
  local a = toggles(2)
  press(st, BR)
  local b = toggles(2)
  check(a >= 3, "второй банк: диод мигает")
  check(b > a, "третий банк мигает чаще")
  press(st, BL); press(st, BL)
  check(toggles(1) == 0, "вернулись на первый банк: не мигает")
  no_errors(st)
end)

test("старт: диоды идут по кругу mute 1..8, rec 8..1", function()
  local st = setup({ before = function() end })
  -- setup уже прокрутил анимацию; ищем первые включения в журнале
  local order = {}
  for _, m in ipairs(st.out) do
    if m[3] == 127 and #order < 16 then order[#order + 1] = m[2] end
  end
  local want = {}
  for i = 1, 8 do want[#want + 1] = MUTE[i] end
  for i = 8, 1, -1 do want[#want + 1] = REC[i] end
  for i = 1, 16 do check(order[i] == want[i], "шаг круга " .. i) end
end)

test("выход: mute и rec дважды мигают, без блокировки REAPER", function()
  local st = setup({ gui = true })
  local from = #st.out
  st.gui_click = "Close script"   -- закрытие из окна: мигание идёт на defer-тиках
  st.run(1.2)
  -- led_set шлёт значение на каждом тике фазы, поэтому считаем фронты 0 -> 127
  local ons, prev = 0, 0
  for i = from + 1, #st.out do
    if st.out[i][2] == MUTE[1] then
      local v = st.out[i][3]
      if v == 127 and prev ~= 127 then ons = ons + 1 end
      prev = v
    end
  end
  check(ons == 2, "mute 1 мигнул дважды (два фронта)")
  check(st.led(MUTE[1]) == 0 and st.led(REC[8]) == 0 and st.led(BL) == 0, "в конце всё погашено")
  check(st.toggles[1234] == 0, "кнопка панели выключена")
  st.exit()                     -- atexit после обычного выхода: повторная уборка без ошибок
  no_errors(st)
end)

test("выход без устройства: без мигания, сразу уборка", function()
  local st = setup({ gui = true, in_names = { "Other" }, out_names = { "Other" } })
  st.gui_click = "Close script"
  st.run(0.2)
  check(st.toggles[1234] == 0, "кнопка панели выключена сразу")
  check((st.led(BL) or 0) == 0 and (st.led(REC[1]) or 0) == 0, "диоды не мигают")
  no_errors(st)
end)

test("Send All при зажатом Rec N: посыл только этого трека", function()
  local st = setup({
    cfg = "return { send_all_note = 28, track_sends = true }",
    before = function(s)
      local bus1 = s.add_track("Reverb")
      local bus2 = s.add_track("Delay")
      s.add_send(s.tracks[1], bus1, 1); s.add_send(s.tracks[1], bus2, 1)
      s.add_send(s.tracks[2], bus1, 1); s.add_send(s.tracks[2], bus2, 1)
    end,
  })
  local zero = math.floor(step_for_gain(1))
  st.note_on(REC[2]); st.run(0.06)
  press(st, SENDALL)
  st.note_off(REC[2]); st.run(0.06)
  check(st.tracks[2].I_RECARM == 0, "rec не переключился: Rec служил модификатором")
  st.cc(TOP[2], zero); st.run(0.1); st.cc(TOP[2], zero - 30); st.run(0.1)
  check(st.tracks[2].sends[2].D_VOL < 1, "у трека 2 управляется второй посыл")
  check(st.tracks[2].sends[1].D_VOL == 1, "первый посыл трека 2 не тронут")
  st.cc(TOP[1], zero); st.run(0.1); st.cc(TOP[1], zero - 30); st.run(0.1)
  check(st.tracks[1].sends[1].D_VOL < 1, "у трека 1 остался первый посыл")
  check(st.tracks[1].sends[2].D_VOL == 1, "второй посыл трека 1 не тронут")
  press(st, REC[3])
  check(st.tracks[3].I_RECARM == 1, "обычное нажатие Rec по-прежнему взводит трек")
  press(st, SENDALL)  -- общий переход страницы сбрасывает выбор по трекам
  no_errors(st)
end)


test("окно: кнопки Pause/Resume и Close script, N/N посыла", function()
  local st = setup({
    gui = true,
    before = function(s)
      local bus1 = s.add_track("Reverb")
      local bus2 = s.add_track("Делей")
      s.add_send(s.tracks[1], bus1, 1); s.add_send(s.tracks[1], bus2, 1)
      s.add_send(s.tracks[2], bus1, 1)
    end,
  })
  st.run(0.3)
  no_errors(st)
  st.gui_click = "Pause"; st.run(0.1); st.gui_click = nil; st.run(0.1)
  check(st.led(BL) == 127 and st.led(BR) == 127, "кнопка Pause поставила контроллер на паузу")
  st.gui_click = "Resume"; st.run(0.1); st.gui_click = nil; st.run(0.1)
  check(st.led(BL) == 0, "кнопка Resume вернула работу")
  no_errors(st)
  st.gui_click = "Close script"; st.run(0.3); st.gui_click = nil
  local n = st.gui_calls
  st.run(0.3)
  check(st.gui_calls == n, "после Close script цикл остановлен")
end)

test("окно: крестик на заголовке останавливает скрипт как Close script", function()
  local st = setup({ gui = true, tracks = 12 })
  check(st.tracks[1].I_SPACER == 1 and st.tracks[9].I_SPACER == 1, "пробелы стоят")
  local from = #st.out
  st.gui_begin_open = false; st.tick(); st.gui_begin_open = nil   -- один кадр: visible=true, open=false
  check(st.gui_begin_n == st.gui_end_n, "Begin и End спарены в кадре закрытия")
  st.run(0.12)                     -- ~4 тика: первая (включённая) фаза мигания выхода
  check(st.led(MUTE[1]) == 127, "мигание выхода началось")
  st.run(1.0)
  local ons, prev = 0, 0
  for i = from + 1, #st.out do
    if st.out[i][2] == MUTE[1] then
      local v = st.out[i][3]
      if v == 127 and prev ~= 127 then ons = ons + 1 end
      prev = v
    end
  end
  check(ons == 2, "mute 1 мигнул дважды")
  check(st.led(MUTE[1]) == 0 and st.led(REC[8]) == 0 and st.led(BL) == 0, "в конце всё погашено")
  check(st.toggles[1234] == 0, "кнопка панели выключена")
  check(st.tracks[1].I_SPACER == 0 and st.tracks[9].I_SPACER == 0, "пробелы убраны")
  check(#st.defers == 0, "defer-цепочка закончилась")
  local n = st.gui_calls
  st.run(0.3)
  check(st.gui_calls == n, "окно больше не рисуется")
  st.note_on(MUTE[2]); st.run(0.1); st.note_off(MUTE[2]); st.run(0.1)
  check(st.tracks[2].B_MUTE == 0, "контроллер больше не управляет")
  st.exit()
  no_errors(st)
end)

test("Rec: при track_sends=false переключается сразу, при true на отпускании", function()
  local st = setup({ cfg = "return { track_sends = false }" })
  st.note_on(REC[1]); st.run(0.1)
  check(st.tracks[1].I_RECARM == 1, "rec взведён, кнопка ещё держится")
  st.note_off(REC[1]); st.run(0.06)
  check(st.tracks[1].I_RECARM == 1, "и при отпускании не переключается обратно")
  local st2 = setup()
  st2.note_on(REC[1]); st2.run(0.1)
  check(st2.tracks[1].I_RECARM == 0, "по умолчанию пока держим — ещё нет")
  st2.note_off(REC[1]); st2.run(0.06)
  check(st2.tracks[1].I_RECARM == 1, "по умолчанию переключился при отпускании")
end)


test("обычный Send All по умолчанию ничего не переключает", function()
  local st = setup({
    cfg = "return { send_all_note = 28 }",
    before = function(s)
      local bus1 = s.add_track("Reverb")
      local bus2 = s.add_track("Delay")
      s.add_send(s.tracks[1], bus1, 1); s.add_send(s.tracks[1], bus2, 1)
    end,
  })
  local zero = math.floor(step_for_gain(1))
  press(st, SENDALL); st.run(0.8)      -- тап = режим «инструмент»
  press(st, SENDALL); st.run(0.8)      -- и обратно в микшер
  st.cc(TOP[1], zero); st.run(0.1); st.cc(TOP[1], zero - 30); st.run(0.1)
  check(st.tracks[1].sends[1].D_VOL < 1, "ручка по-прежнему на первом посыле")
  check(st.tracks[1].sends[2].D_VOL == 1, "второй посыл не тронут")
  no_errors(st)
end)


test("диоды соло: ноты 2,5,8... отражают соло, mute-диод не трогаем при удержании Solo", function()
  local st = setup()
  local SOLO_LED = { 2, 5, 8, 11, 14, 17, 20, 23 }
  check(st.led(SOLO_LED[1]) == 0, "соло-диод 1 погашен на старте")
  st.note_on(SOLO); st.run(0.06)
  press(st, SOLO_LED[2])               -- Solo + Mute 2: устройство шлёт ноту 5
  st.note_off(SOLO); st.run(0.1)
  check(st.tracks[2].I_SOLO ~= 0, "соло второго трека включено")
  check(st.led(SOLO_LED[2]) == 127, "соло-диод 2 горит")
  check(st.led(SOLO_LED[1]) == 0, "соло-диод 1 по-прежнему тёмный")
  -- пока Solo зажат, mute-диод трека 1 не должен выдавать соло-состояние
  st.note_on(SOLO); st.run(0.1)
  check(st.led(MUTE[1]) == 0, "mute-диод 1 остался тёмным (mute не включён)")
  st.note_off(SOLO); st.run(0.1)
  press(st, SOLO_LED[2])               -- (Solo не зажат) нота 5 всё равно = соло трека 2
  no_errors(st)
end)

test("настройки: сохранение в ExtState, живое применение, сброс, restart-параметры", function()
  local st = setup({ gui = true, spacer_works = true })
  local function count_spacers()
    local n = 0
    for _, t in ipairs(st.tracks) do if t.I_SPACER == 1 then n = n + 1 end end
    return n
  end
  check(count_spacers() == 2, "пробелы включены по умолчанию")
  st.gui_set = { ["Show the bank with##highlight"] = 3, ["Pickup tolerance##pickup_window"] = 9,
                 ["Tracks in a bank##bank_size"] = 4 }
  st.run(0.3); st.gui_set = nil; st.run(0.3)
  check(st.ext["MidiMixLua_settings/highlight"] == "none", "highlight сохранён")
  check(st.ext["MidiMixLua_settings/pickup_window"] == "9", "pickup_window сохранён")
  check(st.ext["MidiMixLua_settings/bank_size"] == "4", "bank_size сохранён")
  check(count_spacers() == 0, "пробелы убраны сразу (живая настройка)")
  no_errors(st)
  -- настройки восстанавливаются при новом запуске и главнее config.lua
  local saved = {}
  for k, v in pairs(st.ext) do if k:find("^MidiMixLua_settings/") then saved[k] = v end end
  local st2 = setup({ gui = true, spacer_works = true, cfg = "return { highlight = \"spacers\" }",
    before = function(s) for k, v in pairs(saved) do s.ext[k] = v end end })
  local n2 = 0
  for _, t in ipairs(st2.tracks) do if t.I_SPACER == 1 then n2 = n2 + 1 end end
  check(n2 == 0, "сохранённое значение главнее midimix_config.lua")
  -- сброс
  st2.gui_click = "Reset to defaults"; st2.run(0.2); st2.gui_click = nil; st2.run(0.2)
  check(st2.ext["MidiMixLua_settings/highlight"] == "", "сброс очистил сохранённое")
  local n3 = 0
  for _, t in ipairs(st2.tracks) do if t.I_SPACER == 1 then n3 = n3 + 1 end end
  check(n3 == 2, "после сброса пробелы вернулись (значение из config.lua)")
  no_errors(st2)
end)

test("удержание Bank: прыжок в первый / последний банк", function()
  local st = setup({ tracks = 20 })
  local function first_track_vol_target() return st.mixer_scroll and st.mixer_scroll.name end
  st.note_on(BR); st.run(0.7); st.note_off(BR); st.run(0.2)
  check(st.mixer_scroll and st.mixer_scroll.name == "T17", "удержание Bank Right: последний банк (T17)")
  st.note_on(BR); st.run(0.1); st.note_off(BR); st.run(0.2)
  check(st.mixer_scroll.name == "T17", "короткое нажатие за последним банком ничего не делает")
  st.note_on(BL); st.run(0.7); st.note_off(BL); st.run(0.2)
  check(st.mixer_scroll.name == "T1", "удержание Bank Left: первый банк (T1)")
  st.note_on(BR); st.run(0.1); st.note_off(BR); st.run(0.2)
  check(st.mixer_scroll.name == "T9", "короткое нажатие листает на один банк")
  no_errors(st)
end)

test("separator: не управляется; типы дорожек", function()
  local st = setup({ gui = true, tracks = 12, before = function(s)
    s.tracks[3].name = "--- Drums ---"             -- пустой, имя-разделитель
    s.tracks[5].name = "--- Synths"; s.tracks[5].items = 1   -- не пустой: не separator
    s.tracks[6].instrument = true
    s.tracks[7].I_FOLDERDEPTH = 1
    s.tracks[8].recvs = { {} }
    s.tracks[2].vca = true
  end })
  local v0 = st.tracks[3].D_VOL
  for _, v in ipairs({ 5, 20, 100, 40, 0 }) do st.cc(FADER[3], v); st.cc(FADER[4], v); st.run(0.1) end
  check(st.tracks[3].D_VOL == v0, "фейдер на separator ничего не меняет")
  check(st.tracks[4].D_VOL ~= v0, "соседний фейдер работает")
  st.note_on(7); st.run(0.05); st.note_off(7); st.run(0.1)   -- Mute 3
  check((st.tracks[3].B_MUTE or 0) == 0, "Mute на separator не работает")
  st.note_on(9); st.run(0.05); st.note_off(9); st.run(0.1)   -- Rec 3
  check((st.tracks[3].I_RECARM or 0) == 0, "Rec на separator не работает")
  st.note_on(SOLO); st.run(0.05); st.note_off(SOLO); st.run(0.1)  -- соло банка
  check((st.tracks[3].I_SOLO or 0) == 0, "соло банка не трогает separator")
  check((st.tracks[4].I_SOLO or 0) ~= 0, "соло банка трогает обычные дорожки")
  no_errors(st)
end)

test("separator: skip_separators пропускает его в банке", function()
  local st = setup({ tracks = 12, cfg = "return { skip_separators = true }", before = function(s)
    s.tracks[3].name = "---"
  end })
  local v0 = st.tracks[3].D_VOL
  for _, v in ipairs({ 5, 20, 100, 40, 0 }) do st.cc(FADER[3], v); st.run(0.1) end
  check(st.tracks[4].D_VOL == 0, "третий фейдер управляет T4 (separator пропущен)")
  check(st.tracks[3].D_VOL == v0, "T3 не тронут")
  no_errors(st)
end)

test("модули не засоряют глобальное окружение", function()
  local st = setup({ tracks = 3 })
  check(rawget(_G, "CFG") == nil and rawget(_G, "S") == nil, "CFG и S не в _G")
  no_errors(st)
end)

test("окно: полоса в стиле MPC (метры, выбранный трек, посыл)", function()
  local st = setup({ gui = true, tracks = 4 })
  st.peak = { [st.tracks[1].name] = 0.5, [st.tracks[2].name] = 1.4 }
  st.tracks[1].I_SELECTED = 1
  st.run(0.6)
  no_errors(st)
  check(not st.console_has_window_error, "полосы рисуются")
  st.peak = nil; st.run(2.5)
  no_errors(st)
  -- индикатор считается после фейдера: тише фейдер -> ниже уровень
  st.peak = { [st.tracks[1].name] = 0.8 }
  st.tracks[1].D_VOL = 0.5; st.run(0.6)
  no_errors(st)
end)

test("окно: мастер-полоса, шкала до fader_max_db, метры следуют за панорамой", function()
  local function texts_have(st, str)
    for _, t in ipairs(st.gui_texts or {}) do if t == str then return true end end
    return false
  end
  local st = setup({ gui = true, tracks = 4 })
  st.run(0.4)
  no_errors(st)
  check(texts_have(st, "MASTER"), "в окне есть полоса мастера")
  check(texts_have(st, "+12"), "по умолчанию шкала доходит до +12")
  local st6 = setup({ gui = true, tracks = 4, cfg = "return { fader_max_db = 6 }" })
  st6.run(0.4)
  no_errors(st6)
  check(texts_have(st6, "+6") and not texts_have(st6, "+12"), "при fader_max_db = 6 шкала до +6")
  -- метры: ширина 15 = один канал; при панораме вправо левый канал пропадает
  local function meter_rects(s)
    local n = 0
    for _, r in ipairs(s.gui_rects or {}) do if r.x2 - r.x1 == 15 then n = n + 1 end end
    return n
  end
  local function count_with_pan(pan)
    local s2 = setup({ gui = true, tracks = 4 })
    s2.peak = { [s2.tracks[1].name] = 0.5 }
    s2.tracks[1].D_PAN = pan
    s2.run(0.5)
    return meter_rects(s2)
  end
  local center, right = count_with_pan(0), count_with_pan(1)
  check(center > 0 and right > 0 and right < center, "панорама вправо гасит левый метр (" .. center .. " -> " .. right .. ")")
  no_errors(st)
end)

test("окно: заголовок цвета Akai Red, стили снимаются, группы настроек сворачиваются", function()
  local st = setup({ gui = true, tracks = 4 })
  st.run(0.5)
  no_errors(st)
  local red = false
  for _, c in ipairs(st.gui_push or {}) do if c == 0xBC012EFF then red = true end end
  check(red, "заголовок активного окна красный (Akai Red)")
  check(#(st.gui_push or {}) > 0 and #(st.gui_push or {}) == (st.gui_pop or 0), "стили заголовка снимаются (" .. #(st.gui_push or {}) .. "/" .. tostring(st.gui_pop) .. ")")
end)

test("мастер: Bank Right + Mute / Solo / нижняя ручка", function()
  local st = setup({ tracks = 12 })
  local m = _G.reaper.GetMasterTrack(0)
  st.note_on(BR); st.run(0.06)
  st.note_on(MUTE[3]); st.run(0.06); st.note_off(MUTE[3]); st.run(0.06)
  check(m.B_MUTE == 1, "Bank Right + Mute: мастер заглушён")
  check((st.tracks[3].B_MUTE or 0) == 0, "дорожка 3 не тронута")
  st.note_on(SOLO); st.run(0.06); st.note_off(SOLO); st.run(0.06)
  check(m.I_SOLO and m.I_SOLO ~= 0, "Bank Right + Solo: мастер в соло")
  check((st.tracks[1].I_SOLO or 0) == 0, "соло банка не сработало")
  st.cc(BOT[2], 64); st.run(0.1); st.cc(BOT[2], 127); st.run(0.1)
  check(near(m.D_PAN or 0, 1, 0.01), "нижняя ручка двигает pan мастера")
  check(near(st.tracks[2].D_PAN or 0, 0), "pan дорожки 2 не двигался")
  st.note_off(BR); st.run(0.2)
  check(st.mixer_scroll == nil, "после мастер-слоя Bank Right не листает банк")
  st.note_on(MUTE[3]); st.run(0.06); st.note_off(MUTE[3]); st.run(0.06)
  check(st.tracks[3].B_MUTE == 1, "без Bank Right Mute снова трогает дорожку")
  check(m.B_MUTE == 1, "а мастер не изменился")
  -- после слоя обычный pan требует нового подхвата, дорожка не прыгает
  local p0 = st.tracks[2].D_PAN or 0
  st.cc(BOT[2], 127); st.run(0.1)
  check(near(st.tracks[2].D_PAN or 0, p0, 0.01), "pan дорожки не прыгнул после мастер-слоя")
  -- на паузе слой выключен
  no_errors(st)
end)

test("двойное нажатие Solo возвращает соло банка как было", function()
  local st = setup({ tracks = 12 })
  st.tracks[2].I_SOLO = 2                      -- одна дорожка уже в соло
  st.note_on(SOLO); st.run(0.05); st.note_off(SOLO); st.run(0.1)
  check(st.tracks[1].I_SOLO ~= 0 and st.tracks[5].I_SOLO ~= 0, "первое нажатие включило соло банка")
  st.note_on(SOLO); st.run(0.05); st.note_off(SOLO); st.run(0.2)
  check(st.tracks[2].I_SOLO == 2, "соло трека 2 вернулось")
  for i = 1, 8 do if i ~= 2 then check((st.tracks[i].I_SOLO or 0) == 0, "соло трека " .. i .. " выключено") end end
  no_errors(st)
end)

test("настройки: свёрнутая группа показывает «restart needed»", function()
  local st = setup({ gui = true, tracks = 4 })
  st.gui_set = { ["Tracks in a bank##bank_size"] = 4 }
  st.run(0.4)
  st.gui_header_titles = {}
  st.run(0.4)
  local found = false
  for _, t in ipairs(st.gui_header_titles) do if tostring(t):find("restart needed", 1, true) then found = true end end
  check(found, "заголовок группы помечен, даже если группа свёрнута")
  no_errors(st)
end)

test("тип дорожки: вручную по клику, separator по высоте, VCA в старших группах", function()
  local st = setup({ gui = true, tracks = 12, before = function(s)
    s.tracks[2].I_HEIGHTOVERRIDE = 23        -- пустая, высота задана вручную минимальной: separator
    s.tracks[3].I_TCPH = 90                  -- пустая обычная: audio
  end })
  -- клик по подписи типа у полосы 3 (T3): auto -> audio (вручную)
  local function ptype(n) return st.tracks[n].strs and st.tracks[n].strs["P_EXT:midimix_type"] end
  check(ptype(3) == nil, "сначала тип автоматический")
  for _, want in ipairs({ "audio", "instrument", "bus", "vca", "folder", "separator" }) do
    st.gui_click = "type3"; st.run(0.03); st.gui_click = nil; st.run(0.15)
    check(ptype(3) == want, "после клика тип = " .. want .. " (получено " .. tostring(ptype(3)) .. ")")
  end
  st.gui_click = "type3"; st.run(0.03); st.gui_click = nil; st.run(0.15)
  check(ptype(3) == "" or ptype(3) == nil, "после последнего типа снова автоматический")
  -- T3 вручную separator: не управляется
  st.tracks[3].strs["P_EXT:midimix_type"] = "separator"; st.run(1.2)
  local v0 = st.tracks[3].D_VOL
  for _, v in ipairs({ 5, 20, 100, 40, 0 }) do st.cc(FADER[3], v); st.run(0.1) end
  check(st.tracks[3].D_VOL == v0, "вручную заданный separator не управляется")
  -- T2: separator по высоте
  for _, v in ipairs({ 5, 20, 100, 40, 0 }) do st.cc(FADER[2], v); st.run(0.1) end
  check(st.tracks[2].D_VOL == 1, "пустой маленький трек считается separator")
  no_errors(st)
end)

test("свёрнутый трек в папке не separator (I_TCPH мал, но высота не задана)", function()
  local st = setup({ tracks = 6, before = function(s) s.tracks[2].I_TCPH = 23 end })
  for _, v in ipairs({ 5, 20, 100, 40, 0 }) do st.cc(FADER[2], v); st.run(0.1) end
  check(st.tracks[2].D_VOL == 0, "маленький пустой трек управляется")
  no_errors(st)
end)

test("банк следует за прокруткой микшера (follow_mixer)", function()
  local st = setup({ tracks = 20, cfg = "return { follow_mixer = true }" })
  st.mixer_scroll = st.tracks[9]; st.run(0.8)   -- пользователь прокрутил микшер
  for _, v in ipairs({ 5, 20, 100, 40, 0 }) do st.cc(FADER[1], v); st.run(0.1) end
  check(st.tracks[9].D_VOL == 0, "первый фейдер теперь управляет T9")
  check(st.mixer_scroll.name == "T9", "микшер не отброшен назад")
  no_errors(st)
end)

test("без follow_mixer банк не двигается от прокрутки", function()
  local st = setup({ tracks = 20 })
  st.mixer_scroll = st.tracks[9]; st.run(0.8)
  for _, v in ipairs({ 5, 20, 100, 40, 0 }) do st.cc(FADER[1], v); st.run(0.1) end
  check(st.tracks[1].D_VOL == 0, "фейдер 1 по-прежнему T1")
end)

test("режимы Rec: двойное нажатие Solo переключает arm -> send -> fx", function()
  local st = setup({ tracks = 4, before = function(s)
    local bus = s.add_track("Bus")
    s.add_send(s.tracks[1], bus, 1)
    for i = 1, 5 do s.tracks[i].I_FXEN = 1 end
  end })
  local function dtap() press(st, SOLO); st.run(0.1); press(st, SOLO); st.run(0.2) end
  press(st, REC[1]); st.run(0.1)
  check(st.tracks[1].I_RECARM == 1, "режим arm: Rec взводит запись")
  press(st, REC[1]); st.run(0.1)
  dtap()
  for i = 1, 4 do check((st.tracks[i].I_SOLO or 0) == 0, "двойное нажатие Solo не оставляет соло у T" .. i) end
  check(st.led(REC[1]) == 127 and st.led(REC[2]) == 127 and st.led(REC[3]) == 0, "две Rec-лампы показывают режим 2")
  st.run(1.5)
  press(st, REC[1]); st.run(0.1)
  check(st.tracks[1].sends[1].B_MUTE == 1, "режим send: Rec глушит посыл")
  check(st.led(REC[1]) == 127, "диод горит: посыл заглушён")
  check((st.tracks[1].I_RECARM or 0) == 0, "запись не взведена")
  press(st, REC[1]); st.run(0.1)
  check(st.tracks[1].sends[1].B_MUTE == 0, "ещё раз: посыл включён")
  dtap(); st.run(1.5)
  press(st, REC[2]); st.run(0.1)
  check(st.tracks[2].I_FXEN == 0, "режим fx: Rec обходит цепочку FX")
  check(st.led(REC[2]) == 127, "диод горит: FX в bypass")
  dtap(); st.run(1.5)
  press(st, REC[3]); st.run(0.1)
  check(st.tracks[3].I_RECARM == 1, "после третьего двойного нажатия снова arm")
  no_errors(st)
end)

test("режим Rec переключается из окна", function()
  local st = setup({ gui = true, tracks = 4, before = function(s)
    for i = 1, 4 do s.tracks[i].I_FXEN = 1 end
  end })
  st.gui_click = "FX bypass##recmode3"; st.run(0.03); st.gui_click = nil; st.run(0.2)
  check(st.led(REC[1]) == 127 and st.led(REC[3]) == 127 and st.led(REC[4]) == 0, "три Rec-лампы: режим FX bypass")
  st.run(1.5)
  press(st, REC[1]); st.run(0.1)
  check(st.tracks[1].I_FXEN == 0, "Rec обходит FX после выбора режима в окне")
  st.gui_click = "Rec arm##recmode1"; st.run(0.03); st.gui_click = nil; st.run(1.5)
  press(st, REC[2]); st.run(0.1)
  check(st.tracks[2].I_RECARM == 1, "обратно в arm из окна")
  no_errors(st)
end)

test("два маркер-трека MidiMix: вокруг банка, едут за ним, не входят в банк, убираются", function()
  local st = setup({ tracks = 20, spacer_works = true, cfg = "return { highlight = 'markers' }" })
  local function marks()
    local r = {}
    for i, t in ipairs(st.tracks) do if t.name:find("^MidiMix") then r[#r + 1] = i end end
    return r
  end
  st.run(0.5)
  local mk = marks()
  check(#mk == 2 and mk[1] == 1 and mk[2] == 10, "маркеры: 1 перед T1 и 10 после T8")
  check(st.tracks[10 - 1].name == "T8" and st.tracks[2].name == "T1", "банк T1..T8 между маркерами")
  check(#st.tracks == 22, "добавлено ровно два трека")
  for _, v in ipairs({ 5, 20, 100, 40, 0 }) do st.cc(FADER[1], v); st.run(0.1) end
  check(st.tracks[2].D_VOL == 0 and st.tracks[1].D_VOL == 1, "первый фейдер управляет T1, а не маркером")
  press(st, BR); st.run(0.8)
  mk = marks()
  check(#mk == 2 and st.tracks[mk[1] + 1].name == "T9" and st.tracks[mk[2] - 1].name == "T16", "после Bank Right маркеры вокруг T9..T16")
  check(#st.tracks == 22, "маркеров по-прежнему два")
  local function dump()
    for i = 1, 8 do st.cc(FADER[i], 50); st.cc(TOP[i], 30); st.cc(MID[i], 30) end
    st.cc(62, 100)
  end
  dump(); st.run(0.2); dump(); st.run(0.8)   -- пауза
  check(#marks() == 0, "на паузе маркеры убраны")
  dump(); st.run(0.2); dump(); st.run(0.8)
  check(#marks() == 2, "после паузы маркеры вернулись")
  st.exit()
  check(#marks() == 0 and #st.tracks == 20, "при выходе маркеры убраны")
  no_errors(st)
end)

test("маркеры: нижний стоит после папки, если последний трек банка - папка", function()
  local st = setup({ tracks = 12, cfg = "return { highlight = 'markers', bank_size = 2 }", before = function(s)
    s.tracks[2].I_FOLDERDEPTH = 1; s.tracks[4].I_FOLDERDEPTH = -1   -- папка T2 (T3, T4)
  end })
  st.run(0.5)
  local names = {}
  for _, t in ipairs(st.tracks) do names[#names + 1] = t.name:sub(1, 7) end
  local s = table.concat(names, ",")
  check(s:find("^MidiMix,T1,T2,T3,T4,MidiMix"), "банк T1,T2: нижний маркер после папки (" .. s .. ")")
  press(st, 25); st.run(0.1)
  no_errors(st)
end)

test("режим color: треки банка подкрашены, цвета возвращаются", function()
  local st = setup({ tracks = 20, cfg = "return { highlight = 'color' }", before = function(s)
    s.tracks[1].I_CUSTOMCOLOR = 0x1000000 | (200) | (100 << 8) | (50 << 16)
  end })
  st.run(0.4)
  local c1 = st.tracks[1].I_CUSTOMCOLOR
  check(c1 ~= (0x1000000 | 200 | (100 << 8) | (50 << 16)) and c1 & 0x1000000 ~= 0, "T1 подкрашен")
  check(st.tracks[2].I_CUSTOMCOLOR ~= 0, "T2 (без своего цвета) тоже подкрашен")
  check((st.tracks[9].I_CUSTOMCOLOR or 0) == 0, "T9 вне банка не тронут")
  press(st, BR); st.run(0.5)
  check(st.tracks[1].I_CUSTOMCOLOR == (0x1000000 | 200 | (100 << 8) | (50 << 16)), "T1 вернул исходный цвет после смены банка")
  check((st.tracks[2].I_CUSTOMCOLOR or 0) == 0, "T2 снова без цвета")
  check(st.tracks[9].I_CUSTOMCOLOR ~= 0, "T9 теперь подкрашен")
  st.exit()
  check((st.tracks[9].I_CUSTOMCOLOR or 0) == 0, "после выхода цвета на месте")
  no_errors(st)
end)

test("режим color: остатки прошлого запуска возвращают цвет при старте", function()
  local st = setup({ tracks = 4, cfg = "return { highlight = 'none' }", before = function(s)
    s.tracks[1].I_CUSTOMCOLOR = 0x1000000 | 255
    s.tracks[1].strs = { ["P_EXT:midimix_origcolor"] = tostring(0x1000000 | 50) }
  end })
  check(st.tracks[1].I_CUSTOMCOLOR == (0x1000000 | 50), "исходный цвет восстановлен")
end)

test("остатки прошлого запуска (помеченные маркер и пробел) чистятся при старте", function()
  local st = setup({ tracks = 6, spacer_works = true, before = function(s)
    local m = s.add_track("MidiMix \u{25BC}"); m.strs = { ["P_EXT:midimix_marker"] = "1" }
    s.tracks[2].I_SPACER = 1; s.tracks[2].strs = { ["P_EXT:midimix_spacer"] = "1" }
    s.tracks[3].I_SPACER = 1   -- чужой пробел, не трогаем
  end })
  local names = {}
  for _, t in ipairs(st.tracks) do names[#names + 1] = t.name end
  check(not table.concat(names, ","):find("MidiMix"), "старый маркер удалён")
  check(st.tracks[3].I_SPACER == 1, "чужой пробел остался")
  st.exit()
  check(st.tracks[3].I_SPACER == 1, "и после выхода чужой пробел остался")
  for i, t in ipairs(st.tracks) do if i ~= 3 then check(t.I_SPACER == 0, "после выхода наших пробелов нет (T" .. i .. ")") end end
end)

test("тип по layout трека; маркер берёт layout чужого separator", function()
  local st = setup({ tracks = 12, spacer_works = true, cfg = "return { highlight = 'markers' }", before = function(s)
    s.tracks[2].strs = { P_TCP_LAYOUT = "Separator", P_MCP_LAYOUT = "Separator" }
    s.tracks[2].items = 1                         -- не пустой: по имени/высоте не separator
    s.tracks[4].strs = { P_MCP_LAYOUT = "Bus mini" }
  end })
  st.run(0.5)
  for _, v in ipairs({ 5, 20, 100, 40, 0 }) do st.cc(FADER[2], v); st.cc(FADER[4], v); st.run(0.1) end
  local sep, bus
  for _, t in ipairs(st.tracks) do
    if t.name == "T2" then sep = t elseif t.name == "T4" then bus = t end
  end
  check(sep.D_VOL == 1, "трек с layout Separator не управляется")
  check(bus.D_VOL ~= 1, "трек с layout Bus управляется (тип bus)")
  local mk
  for _, t in ipairs(st.tracks) do if t.name:find("^MidiMix") then mk = t end end
  check(mk and mk.strs.P_TCP_LAYOUT == "Separator" and mk.strs.P_MCP_LAYOUT == "Separator", "маркер получил layout Separator")
  no_errors(st)
end)

test("окно: полоса с названием папки над треками внутри неё", function()
  local st = setup({ gui = true, tracks = 10, cfg = "return { bank_size = 2 }", before = function(s)
    s.tracks[2].name = "Drums"; s.tracks[2].I_FOLDERDEPTH = 1
    s.tracks[4].I_FOLDERDEPTH = -1                      -- Drums: T3, T4
  end })
  press(st, BR); st.run(0.3)                            -- банк T3, T4: сама папка Drums вне банка
  st.gui_texts = {}
  st.run(1.2)
  check(table.concat(st.gui_texts, "|"):find("Drums", 1, true), "название папки Drums показано над T3-T4")
  press(st, BL); st.run(0.3)                            -- банк T1, T2: внутри папки никого
  st.gui_texts = {}
  st.run(1.2)
  no_errors(st)
end)

test("режим инструмент: learn, ручка -> параметр плагина, Mute = окно, Rec = выбор, сброс, play/stop", function()
  local st = setup({ gui = true, tracks = 4, cfg = "return { send_all_note = 28 }", before = function(s)
    s.tracks[2].fxlist = { { guid = "{FX1}", name = "Dexed", params = { { name = "Cutoff", val = 0.2 }, { name = "Res", val = 0.5 } } } }
  end })
  press(st, SENDALL); st.run(0.9)                              -- режим инструмент
  check(st.led(MUTE[1]) == 0, "в режиме инструмент Mute-диоды без привязок тёмные")
  -- learn: включаем Learn mode в окне, крутим ручку 1 (верхний ряд), трогаем параметр Res у T2
  st.gui_set = { ["Learn mode (turn a knob, then touch a parameter)##learn"] = true }
  st.run(0.1); st.gui_set = nil; st.run(0.1)
  st.cc(TOP[1], 10); st.run(0.05); st.cc(TOP[1], 12); st.run(0.1)
  check(st.led(MUTE[1]) ~= nil, "learn взведён (мигание)")
  st.touched = { 2, 0, 1 }; st.run(0.3)                        -- track #2, fx 0, param 1 (Res)
  check(st.projext["MidiMixLua/bind_top1"] ~= nil and st.projext["MidiMixLua/bind_top1"]:find("{FX1}", 1, true), "привязка записана в проект")
  -- ручка управляет параметром (с подхватом: сначала далеко, потом проходит через 0.5)
  st.cc(TOP[1], 5); st.run(0.1)
  check(st.tracks[2].fxlist[1].params[2].val == 0.5, "далеко от значения: параметр не прыгает")
  st.cc(TOP[1], 90); st.run(0.1)
  check(near(st.tracks[2].fxlist[1].params[2].val, 90 / 127, 1e-3), "прошли значение: ручка управляет параметром")
  check((st.tracks[2].D_VOL == 1) and (st.tracks[1].sends[1] == nil), "треки микшера не тронуты")
  -- Mute открывает окно плагина, Rec выбирает трек
  press(st, MUTE[1]); st.run(0.1)
  check(st.tracks[2].fxlist[1].window == true, "Mute открыл окно плагина")
  check(st.led(MUTE[1]) == 127, "Mute-диод горит: окно открыто")
  press(st, MUTE[1]); st.run(0.1)
  check(st.tracks[2].fxlist[1].window == false, "Mute закрыл окно")
  press(st, REC[1]); st.run(0.1)
  check(st.selected == st.tracks[2] and st.led(REC[1]) == 127, "Rec выбрал трек, диод горит")
  -- play/stop: обе Bank
  st.note_on(BL); st.note_on(BR); st.run(0.05); st.note_off(BL); st.note_off(BR); st.run(0.1)
  check(st.commands[#st.commands - 1] == 40044 or st.commands[#st.commands] == 40044, "обе Bank = play/stop")
  -- Solo + Send All = в начало
  st.note_on(SOLO); st.run(0.05); press(st, SENDALL); st.note_off(SOLO); st.run(0.1)
  local went = false
  for _, c in ipairs(st.commands) do if c == "gostart" then went = true end end
  check(went, "Solo + Send All = в начало")
  -- Solo + ручка сбрасывает привязку
  st.note_on(SOLO); st.run(0.05); st.cc(TOP[1], 100); st.run(0.05); st.note_off(SOLO); st.run(0.1)
  check(st.projext["MidiMixLua/bind_top1"] == nil, "Solo + ручка сбросили привязку")
  local before = st.tracks[2].fxlist[1].params[2].val
  st.cc(TOP[1], 30); st.run(0.1); st.cc(TOP[1], 60); st.run(0.1)
  check(st.tracks[2].fxlist[1].params[2].val == before, "после сброса ручка ничего не меняет")
  -- обратно в микшер
  press(st, SENDALL); st.run(0.9)
  press(st, MUTE[1]); st.run(0.1)
  check(st.tracks[1].B_MUTE == 1, "в микшере Mute снова глушит трек")
  no_errors(st)
end)

test("окно: нулевая линия заметнее остальных меток, но не кричит", function()
  local st = setup({ gui = true, tracks = 4 })
  st.run(0.4)
  no_errors(st)
  local bright, thick = false, false
  for _, l in ipairs(st.gui_lines or {}) do
    if l.col == 0xFFFFFF8C then bright = true; if l.th == 1 then thick = true end end
  end
  check(bright and thick, "линия 0 дБ нарисована мягко: заметнее обычных меток, толщиной 1")
  local st2 = setup({ gui = true, tracks = 4, cfg = "return { fader_max_db = 6 }" })
  st2.run(0.4)
  local zero_text = false
  for _, t in ipairs(st2.gui_texts or {}) do if t == "0" then zero_text = true end end
  check(zero_text, "подпись 0 есть и при верхе +6")
end)

test("окно: подсказки при наведении есть и выключаются", function()
  local st = setup({ gui = true, tracks = 4 })
  st.run(0.4)
  no_errors(st)
  local has = false
  for _, t in ipairs(st.gui_tips or {}) do if t == "Pan (bottom knob)." then has = true end end
  check(has, "подсказка про pan есть")
  local off = setup({ gui = true, tracks = 4, cfg = "return { tooltips = false }" })
  off.run(0.4)
  no_errors(off)
  local n = 0
  for _, t in ipairs(off.gui_tips or {}) do if t == "Pan (bottom knob)." then n = n + 1 end end
  check(n == 0, "при tooltips = false подсказок на полосах нет")
end)

test("окно: вкладка Help со списком комбинаций", function()
  local st = setup({ gui = true, tracks = 4 })
  st.run(0.4)
  no_errors(st)
  local found = false
  for _, t in ipairs(st.gui_texts or {}) do if t == "Hold Bank Right + Mute" then found = true end end
  check(found, "в Help есть комбинация мастера")
end)

test("окно: вид MPC рисуется без ошибок, в том числе с панорамой, посылом и мастером", function()
  local st = setup({ gui = true, tracks = 5, cfg = "return { mixer_style = \"mpc\" }", before = function(s)
    s.tracks[1].I_SELECTED = 1
    s.tracks[2].D_PAN = -0.5
  end })
  st.peak = { [st.tracks[1].name] = 0.6, [st.tracks[2].name] = 1.4 }
  st.run(0.6)
  no_errors(st)
  local m, master = false, false
  for _, t in ipairs(st.gui_texts or {}) do if t == "MASTER" then master = true end end
  check(master, "в виде MPC есть мастер")
  local narrow = false   -- узкие метры 6 px
  for _, r in ipairs(st.gui_rects or {}) do if r.x2 - r.x1 == 6 then narrow = true end end
  check(narrow, "тонкие метры MPC нарисованы")
  -- переключение стиля из окна на ходу
  local live = setup({ gui = true, tracks = 3 })
  live.gui_set = { ["Mixer look##mixer_style"] = 1 }
  live.run(0.3); live.gui_set = nil; live.run(0.3)
  no_errors(live)
  check(live.ext and live.ext["MidiMixLua_settings/mixer_style"] == "mpc", "стиль MPC сохранён в настройках")
end)

test("окно: русский язык, шрифт подключается и снимается", function()
  local st = setup({ gui = true, tracks = 3, cfg = "return { language = \"ru\" }" })
  st.run(0.5)
  no_errors(st)
  local function has(str) for _, t in ipairs(st.gui_texts or {}) do if t == str then return true end end return false end
  check(has("МАСТЕР"), "МАСТЕР вместо MASTER")
  check(has("Hold Bank Right + Mute") == false and has("Держать Bank Right + Mute"), "в Help русские комбинации")
  check((st.font_created or 0) >= 1, "шрифт с кириллицей создан")
  check((st.font_push or 0) > 0 and st.font_push == st.font_pop, "шрифт ставится и снимается поровну (" .. tostring(st.font_push) .. "/" .. tostring(st.font_pop) .. ")")
  local en = setup({ gui = true, tracks = 3 })
  en.run(0.4)
  check((en.font_created or 0) == 0, "в английском шрифт не трогаем")
end)

test("Rec зажат, банк сдвинулся: посыл и Rec остаются у нажатого трека", function()
  local st = setup({
    cfg = "return { send_all_note = 28, track_sends = true }",
    before = function(s)
      local bus1 = s.add_track("Reverb")
      local bus2 = s.add_track("Delay")
      s.add_send(s.tracks[2], bus1, 1); s.add_send(s.tracks[2], bus2, 1)
    end,
  })
  local zero = math.floor(step_for_gain(1))
  st.note_on(REC[2]); st.run(0.06)
  press(st, BR); st.run(0.1)                       -- банк уехал на T9.., Rec ещё зажат
  press(st, SENDALL)
  st.note_off(REC[2]); st.run(0.06)
  check(st.tracks[10].I_RECARM == 0, "трек 10 (новая вторая полоса) не взведён")
  press(st, BL); st.run(0.2)
  st.cc(TOP[2], zero); st.run(0.1); st.cc(TOP[2], zero - 30); st.run(0.1)
  check(st.tracks[2].sends[2].D_VOL < 1 and st.tracks[2].sends[1].D_VOL == 1, "посыл переключён у T2, а не у соседа")
  no_errors(st)
end)

test("Rec зажат и отпущен после сдвига банка: взводится нажатый трек", function()
  local st = setup({ cfg = "return { track_sends = true }" })
  st.note_on(REC[2]); st.run(0.06)
  press(st, BR); st.run(0.1)
  st.note_off(REC[2]); st.run(0.1)
  check(st.tracks[2].I_RECARM == 1, "взведён T2, на который нажали")
  check(st.tracks[10].I_RECARM == 0, "T10 не тронут")
  no_errors(st)
end)

test("окно плагина: API вернул 0, окно закрыто, диод Mute не горит, Mute открывает", function()
  local st = setup({ gui = true, tracks = 4, cfg = "return { send_all_note = 28 }", before = function(s)
    s.tracks[2].fxlist = { { guid = "{FX1}", name = "Dexed", params = { { name = "Cutoff", val = 0.2 }, { name = "Res", val = 0.5 } } } }
  end })
  local R = _G.reaper
  local orig = R.TrackFX_GetFloatingWindow
  R.TrackFX_GetFloatingWindow = function(t, k) return orig(t, k) or 0 end   -- как у части версий REAPER
  press(st, SENDALL); st.run(0.9)
  st.gui_set = { ["Learn mode (turn a knob, then touch a parameter)##learn"] = true }
  st.run(0.1); st.gui_set = nil; st.run(0.1)
  st.cc(TOP[1], 10); st.run(0.05); st.cc(TOP[1], 12); st.run(0.1)
  st.touched = { 2, 0, 1 }; st.run(0.3)
  check(st.led(MUTE[1]) == 0, "окно закрыто: диод Mute не горит")
  press(st, MUTE[1]); st.run(0.1)
  check(st.tracks[2].fxlist[1].window == true, "Mute открыл окно")
  press(st, MUTE[1]); st.run(0.1)
  check(st.tracks[2].fxlist[1].window == false, "Mute закрыл окно")
  no_errors(st)
end)

test("окно: время удержания Bank в подсказке берётся из настроек", function()
  local st = setup({ gui = true, tracks = 4, cfg = "return { bank_hold_s = 1.5 }" })
  st.run(0.4)
  local found
  for _, t in ipairs(st.gui_texts or {}) do if t == "Hold Bank 1.5 s, release" then found = true end end
  check(found, "в Help: Hold Bank 1.5 s")
  local ru = setup({ gui = true, tracks = 4, cfg = "return { language = 'ru', bank_hold_s = 1.5 }" })
  ru.run(0.4)
  found = false
  for _, t in ipairs(ru.gui_texts or {}) do if t == "Держать Bank 1,5 с и отпустить" then found = true end end
  check(found, "в Help по-русски: 1,5 с")
end)

test("устройство исчезло и вернулось: окно показывает NO DEVICE быстро", function()
  local st = setup({ gui = true })
  local function no_dev_count()
    local n = 0
    for _, t in ipairs(st.gui_texts or {}) do if t == "NO DEVICE" then n = n + 1 end end
    return n
  end
  check(no_dev_count() == 0, "до отключения — ACTIVE")
  st.in_names, st.out_names = { "Other" }, { "Other" }   -- выдернули USB
  st.run(2.2)                                            -- скан при работающем: раз в 2 с
  check(no_dev_count() > 0, "NO DEVICE в окне не позже 2 с после отключения")
  local function act_count()
    local n = 0
    for _, t in ipairs(st.gui_texts or {}) do if t == "ACTIVE" then n = n + 1 end end
    return n
  end
  local act_before = act_count()
  st.in_names = { "Other", "MIDI Mix" }; st.out_names = { "Other", "MIDI Mix" }
  st.run(1.2)                                            -- скан без устройства: раз в 1 с
  check(act_count() > act_before, "после возврата устройство снова найдено (ACTIVE)")
  no_errors(st)
end)

test("fill_anim: по умолчанию выключена — заливка мгновенная даже во время круга", function()
  local st = setup({ tracks = 12, cfg = "return { highlight = 'color', startup_step_s = 0.5 }" })
  -- setup прогнало 1.4 с из круга 8 с; без анимации залит уже весь банк
  for i = 1, 8 do
    check(st.tracks[i].I_CUSTOMCOLOR ~= 0, "слот " .. i .. " залит сразу")
  end
  check((st.tracks[9].I_CUSTOMCOLOR or 0) == 0, "вне банка заливки нет")
  no_errors(st)
end)

test("fill_anim: включена из midimix_config.lua — заливка по слотам", function()
  local st = setup({ tracks = 12, cfg = "return { highlight = 'color', fill_anim = true, startup_step_s = 0.5 }" })
  -- 1.4 с из 8: p*slots = 1.4 — залит только первый слот
  check(st.tracks[1].I_CUSTOMCOLOR ~= 0, "первый слот залит")
  check((st.tracks[2].I_CUSTOMCOLOR or 0) == 0, "второй слот ещё не залит")
  st.run(8)
  for i = 1, 8 do
    check(st.tracks[i].I_CUSTOMCOLOR ~= 0, "слот " .. i .. " залит к концу круга")
  end
  no_errors(st)
end)

test("fill_anim: настройка сохранена в ExtState и читается при следующем запуске", function()
  local st = setup({ tracks = 12, before = function(s)
    s.ext["MidiMixLua_settings/fill_anim"] = "true"          -- включили из окна в прошлом запуске
  end, cfg = "return { highlight = 'color', startup_step_s = 0.5 }" })
  -- сохранённая true перекрывает умолчание false: заливка анимированная
  check(st.tracks[1].I_CUSTOMCOLOR ~= 0, "первый слот залит")
  check((st.tracks[2].I_CUSTOMCOLOR or 0) == 0, "второй слот ждёт своей доли круга")
end)

test("fill_anim: на выходе заливка мигает в такт диодам", function()
  local st = setup({ gui = true, cfg = "return { highlight = 'color', fill_anim = true, exit_blink_s = 0.2 }" })
  st.run(0.5)
  for i = 1, 8 do check(st.tracks[i].I_CUSTOMCOLOR ~= 0, "слот " .. i .. " залит до выхода") end
  st.gui_click = "Close script"
  st.run(0.05)   -- фаза 0: диоды горят, банк залит
  check(st.led(MUTE[1]) == 127, "фаза «горят»")
  check(st.tracks[1].I_CUSTOMCOLOR ~= 0, "в фазе «горят» банк залит")
  st.run(0.2)    -- фаза 1: погашены — исходные цвета
  check(st.led(MUTE[1]) == 0, "фаза «погашены»")
  check((st.tracks[1].I_CUSTOMCOLOR or 0) == 0, "в фазе «погашены» исходный цвет")
  st.run(0.2)    -- фаза 2: снова горят — снова залит
  check(st.led(MUTE[1]) == 127, "снова фаза «горят»")
  check(st.tracks[1].I_CUSTOMCOLOR ~= 0, "в снова-«горят» банк залит")
  st.run(1.0)    -- конец мигания: уборка
  check((st.tracks[1].I_CUSTOMCOLOR or 0) == 0, "после выхода цвета восстановлены")
  check(st.toggles[1234] == 0, "кнопка панели отжалась")
  no_errors(st)
end)

test("fill_anim: без exit_blink цвета снимаются сразу", function()
  local st = setup({ gui = true, cfg = "return { highlight = 'color', fill_anim = true, exit_blink = false }" })
  st.run(0.3)
  check(st.tracks[1].I_CUSTOMCOLOR ~= 0, "залит до выхода")
  st.gui_click = "Close script"
  st.run(0.1)
  check((st.tracks[1].I_CUSTOMCOLOR or 0) == 0, "цвета сняты сразу, без фаз")
  no_errors(st)
end)

test("fill_anim: остановка посреди стартовой заливки возвращает цвета", function()
  local st = setup({ gui = true, cfg = "return { highlight = 'color', fill_anim = true, startup_step_s = 0.5 }" })
  check(st.tracks[1].I_CUSTOMCOLOR ~= 0, "частичная заливка есть")
  check((st.tracks[8].I_CUSTOMCOLOR or 0) == 0, "последний слот ещё чистый")
  st.terminate()   -- Actions: defer-цепочка убита, atexit выполнен сразу
  check((st.tracks[1].I_CUSTOMCOLOR or 0) == 0, "залитый слот восстановлен")
  check((st.tracks[8].I_CUSTOMCOLOR or 0) == 0, "остальные чистые")
  st.exit()        -- повторная уборка безопасна
  no_errors(st)
end)

test("fill_anim: переподключение USB сохраняет заливку, смена банка возвращает цвета", function()
  local st = setup({ tracks = 12, cfg = "return { highlight = 'color', fill_anim = true }" })
  st.run(0.3)      -- setup прогнало 1.4 с > круга 1.12 с: весь банк залит
  st.in_names, st.out_names = { "Other" }, { "Other" }
  st.run(1.3)      -- выдернули USB
  st.in_names = { "Other", "MIDI Mix" }; st.out_names = { "Other", "MIDI Mix" }
  st.run(3.2)      -- вернули: скан нашёл, круг пошёл заново
  local tinted = 0
  for i = 1, 8 do if (st.tracks[i].I_CUSTOMCOLOR or 0) ~= 0 then tinted = tinted + 1 end end
  check(tinted == 8, "заливка пережила переподключение без повторной анимации")
  press(st, BR)    -- банк 2: дорожки 9..12
  for i = 1, 8 do
    check((st.tracks[i].I_CUSTOMCOLOR or 0) == 0, "дорожка " .. i .. ": цвет возвращён при смене банка")
  end
  check(st.tracks[9].I_CUSTOMCOLOR ~= 0, "новый банк залит")
  no_errors(st)
end)

test("значения из midimix_config.lua: тайминги ограничены", function()
  local st = setup({ cfg = "return { burst_window = 0, hold_s = 0, exit_blink_s = 5 }" })
  st.run(0.3)
  no_errors(st)
  st.exit()   -- уборка на выходе не должна висеть секундами
  check(true, "выход прошёл")
end)

-- «пачка» Send All: устройство присылает положения всех ручек и фейдеров (25 CC)
local function send_dump(st)
  for i = 1, 8 do
    st.cc(FADER[i], 50); st.cc(TOP[i], 30); st.cc(MID[i], 30); st.cc(BOT[i], 30)
  end
  st.cc(62, 100)
end

test("Send All: пачка CC не двигает громкость, панораму, ширину и посылы", function()
  local st = setup({ tracks = 12, before = function(s)
    s.add_send(s.tracks[2], s.tracks[8], 0.5)
  end })
  local send_before = st.tracks[2].sends[1].D_VOL
  send_dump(st); st.run(0.2)
  check(near(st.tracks[1].D_VOL, 1), "фейдер не применён")
  check(near(st.tracks[1].D_PAN, 0), "панорама не применена")
  check(near(st.tracks[1].D_WIDTH, 1), "ширина не применена")
  check(near(st.tracks[2].sends[1].D_VOL, send_before), "уровень посыла не применён")
  check(near(st.master.D_VOL, 1), "мастер-фейдер не применён")
end)

test("Send All: одиночное и двойное нажатия срабатывают по одному разу", function()
  local st = setup()
  local function bank_hits()
    local n = 0
    for _, c in ipairs(st.commands) do if c == 40044 then n = n + 1 end end
    return n
  end
  send_dump(st); st.run(0.7)          -- одиночное: режим «инструмент» ровно один раз
  st.note_on(BL); st.note_on(BR); st.run(0.06)
  st.note_off(BL); st.note_off(BR); st.run(0.06)
  check(bank_hits() == 1, "обе Bank в инструменте = play/stop, режим переключён один раз")
  send_dump(st); st.run(0.2); send_dump(st); st.run(0.2)   -- двойное: пауза
  check(st.led(BL) == 127 and st.led(BR) == 127, "двойное нажатие включило паузу")
  st.note_on(BL); st.note_on(BR); st.run(0.06)             -- на паузе кнопки мертвы
  st.note_off(BL); st.note_off(BR); st.run(0.06)
  check(bank_hits() == 1, "на паузе комбинации не работают")
  send_dump(st); st.run(0.2); send_dump(st); st.run(0.2)   -- двойное снова: продолжить
  check(st.led(BL) == 0 and st.led(BR) == 0, "пауза снята")
  st.note_on(BL); st.note_on(BR); st.run(0.06)
  st.note_off(BL); st.note_off(BR); st.run(0.06)
  check(bank_hits() == 2, "после паузы режим «инструмент» сохранился, play/stop снова работает")
  no_errors(st)
end)

test("после смены банка фейдер не двигает новый трек без подхвата", function()
  local st = setup({ tracks = 12 })
  local zero = math.floor(step_for_gain(1))
  st.cc(FADER[1], zero); st.run(0.1)
  st.cc(FADER[1], zero - 10); st.run(0.1)
  check(st.tracks[1].D_VOL < 1, "трек 1 управлялся")
  press(st, BR)
  check(near(st.tracks[9].D_VOL, 1), "полоса переехала на трек 9")
  st.cc(FADER[1], zero - 10); st.run(0.1)
  check(near(st.tracks[9].D_VOL, 1), "прежнее положение фейдера к новому треку не применяется")
  st.cc(FADER[1], zero + 3); st.run(0.1)
  check(st.tracks[9].D_VOL ~= 1, "подхват по пересечению значения работает")
  no_errors(st)
end)

test("остановка посреди мигания выхода: уборка полная и повторная безопасна", function()
  local st = setup({ gui = true, tracks = 12 })
  st.gui_click = "Close script"
  st.run(0.12)                     -- ~4 тика: первая (включённая) фаза мигания
  check(st.led(MUTE[1]) == 127, "мигание началось")
  st.terminate()                   -- Actions: defer-цепочка убита, atexit выполнен
  check(st.led(MUTE[1]) == 0 and st.led(REC[8]) == 0 and st.led(BL) == 0, "диоды погашены")
  check(st.tracks[1].I_SPACER == 0 and st.tracks[9].I_SPACER == 0, "пробелы убраны")
  check(st.toggles[1234] == 0, "кнопка панели отжалась")
  st.run(0.3)                      -- defer-ов больше нет: ничего не происходит
  check(st.led(MUTE[1]) == 0, "после остановки диоды не возвращаются")
  st.exit()                        -- повторный cleanup безопасен
  check(st.led(MUTE[1]) == 0 and st.toggles[1234] == 0, "повторная уборка ничего не ломает")
  no_errors(st)
end)

test("остановка посреди мигания: режим color, цвета возвращаются", function()
  local st = setup({ gui = true, cfg = "return { highlight = 'color' }" })
  st.run(0.5)                      -- треки банка подкрашены
  local tinted = st.tracks[1].I_CUSTOMCOLOR
  check(tinted ~= nil and tinted ~= 0, "подкраска стоит")
  st.gui_click = "Close script"
  st.run(0.12)
  st.terminate()
  check((st.tracks[1].I_CUSTOMCOLOR or 0) == 0, "исходный цвет (был пустой) вернулся")
  st.exit()
  no_errors(st)
end)

test("Send All: пачка CC частями между тиками не двигает параметры", function()
  local st = setup({ tracks = 12, before = function(s)
    s.tracks[1].I_PANMODE = 5      -- чтобы ширина была активна
    s.add_send(s.tracks[2], s.tracks[8], 0.5)
  end })
  -- пачка частями: один ряд ручек (или фейдеры) на defer-тик, всего ~0.12 с < burst_window
  for i = 1, 8 do st.cc(FADER[i], 50) end; st.run(0.03)
  for i = 1, 8 do st.cc(TOP[i], 30) end; st.run(0.03)
  for i = 1, 8 do st.cc(MID[i], 30) end; st.run(0.03)
  for i = 1, 8 do st.cc(BOT[i], 30) end; st.cc(62, 100); st.run(0.03)
  check(near(st.tracks[1].D_VOL, 1), "громкость не изменилась")
  check(near(st.tracks[1].D_PAN, 0), "панорама не изменилась")
  check(near(st.tracks[1].D_WIDTH, 1), "ширина не изменилась")
  check(near(st.tracks[2].sends[1].D_VOL, 0.5), "посыл не изменился")
  check(near(st.master.D_VOL, 1), "мастер не изменился")
  st.run(0.6)                      -- одиночное нажатие: одно срабатывание
  st.note_on(BL); st.note_on(BR); st.run(0.06)
  st.note_off(BL); st.note_off(BR); st.run(0.06)
  local hits = 0
  for _, c in ipairs(st.commands) do if c == 40044 then hits = hits + 1 end end
  check(hits == 1, "Send All сработал ровно один раз (режим «инструмент»)")
  no_errors(st)
end)

test("смена вкладки проекта: привязки ручек перечитываются", function()
  local st = setup({ tracks = 3, before = function(s)
    s.tracks[1].fxlist = { { guid = "{FX9}", name = "Plug", params = { { name = "p1", val = 0.2 } } } }
    s.projext_other["MidiMixLua/bind_bot1"] = s.tracks[1].guid .. "|{FX9}|0"
  end })
  send_dump(st); st.run(0.7)          -- одиночный Send All: режим «инструмент»
  st.cc(BOT[1], 80); st.run(0.1)      -- в исходном проекте привязки нет: ручка молчит
  check(near(st.tracks[1].fxlist[1].params[1].val, 0.2), "чужая привязка не применяется")
  st.project = "proj2"; st.run(1.1)   -- вкладка проекта сменилась: привязки перечитаны
  st.cc(BOT[1], 28); st.run(0.24)     -- 28/127 близко к 0.2: подхват (одиночный CC ждёт окна, K1 п.9)
  check(st.tracks[1].fxlist[1].params[1].val > 0.2, "привязка другого проекта заработала (K1 п.9)")
  st.project = "proj"; st.run(1.1)
  local v = st.tracks[1].fxlist[1].params[1].val
  st.cc(BOT[1], 80); st.run(0.1)
  check(near(st.tracks[1].fxlist[1].params[1].val, v), "обратно: привязка исходного проекта по-прежнему пуста")
  no_errors(st)
end)

local function tagged(t, key)
  local v = t.strs and t.strs["P_EXT:" .. key]
  return v ~= nil and v ~= ""
end

test("смена вкладки проекта A -> B -> A: пробелы ушедшего проекта убираются, после выхода их нет", function()
  for _, vp in ipairs({ false, true }) do
    local st = setup({ validate_ptr = vp })
    local A = st.tracks
    local function spacers(list)
      local n = 0
      for _, t in ipairs(list) do if t.I_SPACER == 1 then n = n + 1 end end
      return n
    end
    check(spacers(A) == 2, "в A два пробела (T1, T9)")
    st.switch_project("projB")                            -- вкладка проекта B
    for i = 1, 10 do st.add_track("B" .. i) end
    st.run(0.1)
    check(spacers(st.tracks) == 2, "в B пробелы поставлены сразу")
    st.run(0.4)
    local tagsleft = false
    for _, t in ipairs(A) do if tagged(t, "midimix_spacer") then tagsleft = true end end
    check(spacers(A) == 0 and not tagsleft, "в ушедшем A пробелы убраны при уходе, меток нет")
    st.switch_project("proj")                             -- назад в A
    st.run(0.5)
    check(spacers(A) == 2 and A[1].I_SPACER == 1 and A[9].I_SPACER == 1, "в A снова ровно два пробела: T1 и T9")
    st.exit()
    check(spacers(A) == 0, "после выхода в A пробелов нет")
    local left = false
    for _, t in ipairs(A) do if tagged(t, "midimix_spacer") then left = true end end
    check(not left, "меток пробелов в A не осталось")
    no_errors(st)
  end
end)

test("смена вкладки проекта: маркер-треки не накапливаются", function()
  local st = setup({ tracks = 10, validate_ptr = true, cfg = "return { highlight = 'markers' }" })
  local A = st.tracks
  local function marks(list)
    local n = 0
    for _, t in ipairs(list) do if t.name:find("^MidiMix") then n = n + 1 end end
    return n
  end
  check(#A == 12 and marks(A) == 2, "в A два маркер-трека")
  for round = 1, 2 do
    st.switch_project("projB")
    if round == 1 then for i = 1, 10 do st.add_track("B" .. i) end end
    st.run(0.1)
    check(#A == 10 and marks(A) == 0, "при уходе из A его маркеры убраны сразу (круг " .. round .. ")")
    st.run(0.4)                                           -- маркеры встают через 0,3 с после смены
    check(#st.tracks == 12 and marks(st.tracks) == 2, "в B ровно два маркера (круг " .. round .. ")")
    st.switch_project("proj")
    st.run(0.5)
    check(#A == 12 and marks(A) == 2, "после возврата в A ровно два маркера, старые удалены (круг " .. round .. ")")
  end
  st.exit()
  check(#A == 10 and marks(A) == 0, "после выхода в A десять треков и ни одного маркера")
  no_errors(st)
end)

test("смена вкладки проекта: режим color, после возврата исходные цвета на месте", function()
  local orig = 0x1000000 | 200 | (100 << 8) | (50 << 16)
  local st = setup({ tracks = 10, validate_ptr = true, cfg = "return { highlight = 'color' }", before = function(s)
    s.tracks[1].I_CUSTOMCOLOR = orig
  end })
  local A = st.tracks
  check(A[1].I_CUSTOMCOLOR ~= orig and A[2].I_CUSTOMCOLOR ~= 0, "банк в A подкрашен")
  st.switch_project("projB")
  for i = 1, 10 do st.add_track("B" .. i) end
  st.run(0.5)
  check(st.tracks[1].I_CUSTOMCOLOR ~= 0, "банк в B подкрашен")
  check(A[1].I_CUSTOMCOLOR == orig and not tagged(A[1], "midimix_origcolor"),
    "в ушедшем A исходный цвет возвращён при уходе, метки нет")
  st.switch_project("proj")
  st.run(0.5)
  check(A[1].I_CUSTOMCOLOR ~= orig, "после возврата A снова подкрашен")
  check(tagged(A[1], "midimix_origcolor") and A[1].strs["P_EXT:midimix_origcolor"] == tostring(orig), "метка помнит исходный цвет, а не подкраску")
  st.exit()
  check(A[1].I_CUSTOMCOLOR == orig and (A[2].I_CUSTOMCOLOR or 0) == 0 and (A[8].I_CUSTOMCOLOR or 0) == 0, "после выхода цвета A на месте")
  check(not tagged(A[1], "midimix_origcolor"), "меток цвета в A не осталось")
  no_errors(st)
end)

test("смена вкладки проекта: помеченные остатки в новом текущем проекте убираются", function()
  local A, orig = {}, 0x1000000 | 255
  local st = setup({ tracks = 0, validate_ptr = true, before = function(s)
    s.switch_project("stale")                            -- проект A со следами прошлого запуска
    for i = 1, 6 do s.add_track("T" .. i) end
    A = s.find_project("stale").tracks
    local m = s.add_track("MidiMix \u{25BC}"); m.strs = { ["P_EXT:midimix_marker"] = "1" }
    A[2].I_SPACER = 1; A[2].strs = { ["P_EXT:midimix_spacer"] = "1" }
    A[3].I_CUSTOMCOLOR = 0x1000000 | 300; A[3].strs = { ["P_EXT:midimix_origcolor"] = tostring(orig) }
    A[4].I_SPACER = 1                                    -- чужой пробел, не трогаем
    s.switch_project("proj")                             -- скрипт стартует в чистом проекте B
    for i = 1, 6 do s.add_track("B" .. i) end
  end })
  st.switch_project("stale")
  st.run(0.5)
  local names = {}
  for _, t in ipairs(A) do names[#names + 1] = t.name end
  check(#A == 6 and not table.concat(names, ","):find("MidiMix"), "старый маркер-трек удалён")
  check(A[2].I_SPACER == 0 and not tagged(A[2], "midimix_spacer"), "старый помеченный пробел снят")
  check(A[3].I_CUSTOMCOLOR == orig and not tagged(A[3], "midimix_origcolor"), "исходный цвет возвращён по метке")
  check(A[4].I_SPACER == 1, "чужой пробел не тронут")
  check(A[1].I_SPACER == 1 and tagged(A[1], "midimix_spacer"), "новый пробел банка поставлен")
  st.exit()
  check(A[1].I_SPACER == 0 and A[4].I_SPACER == 1 and st.toggles[1234] == 0, "после выхода наших пробелов нет")
  no_errors(st)
end)

test("смена вкладки проекта: привязки перечитываются сразу, а не опросом раз в секунду", function()
  local st = setup({ tracks = 3, before = function(s)
    s.tracks[1].fxlist = { { guid = "{FX9}", name = "Plug", params = { { name = "p1", val = 0.2 } } } }
    s.projext_other["MidiMixLua/bind_bot1"] = s.tracks[1].guid .. "|{FX9}|0"
  end })
  send_dump(st); st.run(0.7)          -- одиночный Send All: режим «инструмент»
  st.project = "proj2"; st.run(0.1)   -- вкладка сменилась: привязки уже действуют
  st.cc(BOT[1], 28); st.run(0.24)     -- одиночный CC ждёт окна (K1 п.9): проверка через 0.34 с после смены, меньше опроса раз в секунду
  check(st.tracks[1].fxlist[1].params[1].val > 0.2, "привязка другого проекта заработала сразу после смены вкладки (K1 п.9)")
  no_errors(st)
end)

test("смена вкладки проекта: взведённый learn сбрасывается", function()
  local st = setup({ gui = true, tracks = 4, cfg = "return { send_all_note = 28 }", before = function(s)
    s.tracks[2].fxlist = { { guid = "{FX1}", name = "Dexed", params = { { name = "Cutoff", val = 0.2 } } } }
  end })
  press(st, SENDALL); st.run(0.9)                              -- режим инструмент
  st.gui_set = { ["Learn mode (turn a knob, then touch a parameter)##learn"] = true }
  st.run(0.1); st.gui_set = nil; st.run(0.1)
  st.cc(TOP[1], 10); st.run(0.05); st.cc(TOP[1], 12); st.run(0.1)
  local from = #st.out; st.run(0.6)                            -- взведённый learn мигает Mute-диодом полосы
  local saw_on, saw_off = false, false
  for i = from + 1, #st.out do
    if st.out[i][2] == MUTE[1] then
      if st.out[i][3] == 127 then saw_on = true elseif st.out[i][3] == 0 then saw_off = true end
    end
  end
  check(saw_on and saw_off, "learn взведён (Mute-диод полосы мигает)")
  st.project = "proj2"; st.run(0.4)                            -- вкладка сменилась: learn сброшен
  check(st.led(MUTE[1]) == 0, "после смены вкладки learn-диод погашен")
  st.touched = { 2, 0, 1 }; st.run(0.3)
  check(st.projext_other["MidiMixLua/bind_top1"] == nil, "привязка не записана после сброса")
  no_errors(st)
end)

---------------------------------------------------------------------------
-- Send All без своей ноты: сбор / классификация / применение
---------------------------------------------------------------------------
local function bind24(s, tr)
  s.tracks[tr].fxlist = { { guid = "{FX1}", name = "Dexed", params = { { name = "p1", val = 0.5 } } } }
  for _, row in ipairs({ "top", "mid", "bot" }) do
    for i = 1, 8 do s.projext["MidiMixLua/bind_" .. row .. i] = s.tracks[tr].guid .. "|{FX1}|0" end
  end
end
-- пачка CC за один тик: 8 полос по 4 ручки + мастер, значения 64 (около 0.5)
local function b_dump_tick(st, mode)
  local list = {}
  for i = 1, 8 do
    list[#list + 1] = { FADER[i], 64 }; list[#list + 1] = { TOP[i], 64 }
    list[#list + 1] = { MID[i], 64 }; list[#list + 1] = { BOT[i], 64 }
  end
  list[#list + 1] = { 62, 64 }
  if mode == "reversed" then
    local r = {}
    for i = #list, 1, -1 do r[#r + 1] = list[i] end
    list = r
  elseif mode == "master_first" then
    local m = table.remove(list)
    table.insert(list, 1, m)
  end
  for _, e in ipairs(list) do st.cc(e[1], e[2]) end
end
local function bind_stats(s)
  local n, starts = 0, 0
  for _, v in ipairs(s.commands) do if v == "gostart" then starts = starts + 1 end end
  for k, v in pairs(s.projext) do
    if k:match("^MidiMixLua/bind_") and type(v) == "string" and v:find("{FX1}", 1, true) then n = n + 1 end
  end
  return n, starts
end
local function fxwrites(s)
  local n = 0
  for _, w in ipairs(s.writes) do if w.fn == "TrackFX_SetParamNormalized" then n = n + 1 end end
  return n
end

test("Send All дамп: Instrument, Solo + дамп в 1 тик сохраняет все 24 привязки", function()
  for _, mode in ipairs({ "normal", "reversed", "master_first" }) do
    for _, rel in ipairs({ "same", "next", "two" }) do
      local st = setup({ tracks = 4, cfg = "return { send_all_note = nil }", before = function(s) bind24(s, 2) end })
      b_dump_tick(st); st.run(0.9)                       -- тап: режим инструмент
      st.note_on(SOLO); st.run(0.06)
      b_dump_tick(st, mode)
      if rel == "same" then st.note_off(SOLO)
      elseif rel == "next" then st.tick(0.03); st.note_off(SOLO)
      else st.tick(0.03); st.tick(0.03); st.note_off(SOLO) end
      st.run(0.3)
      local n, starts = bind_stats(st)
      check(n == 24, mode .. "/" .. rel .. ": привязки " .. n .. "/24")
      check(starts == 1, mode .. "/" .. rel .. ": GoStart " .. starts)
      check(fxwrites(st) == 0, mode .. "/" .. rel .. ": дамп писал параметры (" .. fxwrites(st) .. ")")
      no_errors(st)
    end
  end
end)

test("Send All дамп: Instrument, Solo + дамп в 4 тика сохраняет все 24 привязки", function()
  local st = setup({ tracks = 4, cfg = "return { send_all_note = nil }", before = function(s) bind24(s, 2) end })
  b_dump_tick(st); st.run(0.9)                           -- режим инструмент
  st.note_on(SOLO); st.run(0.06)
  for i = 1, 8 do st.cc(FADER[i], 64) end; st.tick(0.03)
  for i = 1, 8 do st.cc(TOP[i], 64) end; st.tick(0.03)
  for i = 1, 8 do st.cc(MID[i], 64) end; st.tick(0.03)
  for i = 1, 8 do st.cc(BOT[i], 64) end; st.cc(62, 64); st.tick(0.03)
  st.note_off(SOLO); st.run(0.3)
  local n, starts = bind_stats(st)
  check(n == 24, "привязки " .. n .. "/24")
  check(starts == 1, "GoStart " .. starts)
  check(fxwrites(st) == 0, "дамп писал параметры (" .. fxwrites(st) .. ")")
  no_errors(st)
end)

test("Send All дамп: Mixer, Solo + дамп снимает соло и не меняет Stereo Pan", function()
  local st = setup({ tracks = 12, cfg = "return { send_all_note = nil, allow_panmode_change = true }",
    before = function(s) s.tracks[1].I_SOLO = 2 end })
  st.note_on(SOLO); st.run(0.06)
  b_dump_tick(st); st.run(0.3)
  st.note_off(SOLO); st.run(0.1)
  check(st.tracks[1].I_SOLO == 0, "соло снято")
  local n = 0
  for i = 1, 8 do if st.tracks[i].I_PANMODE ~= 0 then n = n + 1 end end
  check(n == 0, "панрежим менялся " .. n .. "/8")
  for _, w in ipairs(st.writes) do
    check(w.k ~= "I_PANMODE", "запись I_PANMODE в журнале")
  end
  no_errors(st)
end)

test("Send All дамп: выбранные ручки, порог, ширина, посыл, мастер — ноль записей", function()
  local st = setup({ tracks = 12, before = function(s)
    s.tracks[2].I_PANMODE = 5
    s.add_send(s.tracks[2], s.tracks[9], 1)
  end })
  local zero = math.floor(step_for_gain(1))
  st.cc(FADER[1], zero); st.run(0.1)                     -- подхват фейдера
  st.cc(BOT[2], 64); st.run(0.1)                         -- подхват панорамы
  st.cc(MID[2], 127); st.run(0.1)                        -- подхват ширины (stereo pan)
  st.cc(TOP[2], zero); st.run(0.1)                       -- подхват посыла
  st.cc(62, zero); st.run(0.1)                           -- подхват мастера
  local wr0 = #st.writes
  check(#st.writes > 0, "подхват действительно писал (контроль)")
  -- дамп: значения «равно текущему» и «далеко от текущего»
  st.cc(FADER[1], zero); st.cc(FADER[2], 10)
  st.cc(BOT[2], 64); st.cc(BOT[3], 100)
  st.cc(MID[2], 127); st.cc(MID[3], 30)
  st.cc(TOP[2], zero); st.cc(TOP[3], 20)
  for i = 3, 8 do st.cc(FADER[i], 10); st.cc(TOP[i], 20); st.cc(MID[i], 30); st.cc(BOT[i], 100) end
  st.cc(62, zero)
  st.run(0.4)
  check(#st.writes == wr0, "дамп писал состояние (" .. (#st.writes - wr0) .. " записей)")
  no_errors(st)
end)

test("Send All дамп: пересечение порога внутри дампа не двигает панораму", function()
  local st = setup({ tracks = 12, cfg = "return { send_all_note = nil }" })
  st.cc(BOT[1], 70); st.run(0.1)                         -- далеко: физ. положение запомнено
  local list = {}
  for i = 1, 8 do
    list[#list + 1] = { FADER[i], 64 }; list[#list + 1] = { TOP[i], 64 }
    list[#list + 1] = { MID[i], 64 }; list[#list + 1] = { BOT[i], 64 }
  end
  list[#list + 1] = { 62, 64 }
  for _, e in ipairs(list) do st.cc(e[1], e[1] == 18 and 50 or e[2]) end
  st.run(0.4)
  check(st.tracks[1].D_PAN == 0, "панорама " .. tostring(st.tracks[1].D_PAN))
  -- контроль: те же два CC по живому каналу двигают панораму
  local st2 = setup({ tracks = 12, cfg = "return { send_all_note = nil }" })
  st2.cc(BOT[1], 70); st2.run(0.1)
  st2.cc(BOT[1], 50); st2.run(0.1)
  check(st2.tracks[1].D_PAN ~= 0, "контроль: живое пересечение двигает pan")
  no_errors(st)
end)

test("Send All дамп: Learn не взводится и привязку не пишет", function()
  local st = setup({ gui = true, tracks = 4, cfg = "return { send_all_note = nil }", before = function(s)
    s.tracks[2].fxlist = { { guid = "{FX1}", name = "Dexed", params = { { name = "p1", val = 0.5 } } } }
  end })
  b_dump_tick(st); st.run(0.9)                           -- режим инструмент
  st.gui_set = { ["Learn mode (turn a knob, then touch a parameter)##learn"] = true }
  st.run(0.1); st.gui_set = nil; st.run(0.1)
  local from = #st.out
  b_dump_tick(st); st.run(0.5)
  check(st.projext["MidiMixLua/bind_top1"] == nil, "привязка записана")
  local blinked = false
  for i = from + 1, #st.out do
    if st.out[i][2] == MUTE[1] and st.out[i][3] == 127 then blinked = true end
  end
  check(not blinked, "learn-диод мигал")
  no_errors(st)
end)

test("обычная ручка работает сразу после дампа (1 тик и 4 тика; микшерный CC: 6-7 опросов, K1 п.5)", function()
  local st = setup({ tracks = 12, cfg = "return { send_all_note = nil }" })
  b_dump_tick(st); st.tick()                             -- дамп обработан
  st.cc(FADER[1], 100); st.tick()                        -- голова уходит в lead (микшер: до окна)
  st.run(0.24)                                           -- K1 п.5: окно
  check(st.tracks[1].D_VOL > 1, "после дампа в 1 тик ручка работает (6-7 опросов, K1 п.5)")
  local st2 = setup({ tracks = 12, cfg = "return { send_all_note = nil }" })
  for i = 1, 8 do st2.cc(FADER[i], 64) end; st2.tick(0.03)
  for i = 1, 8 do st2.cc(TOP[i], 64) end; st2.tick(0.03)
  for i = 1, 8 do st2.cc(MID[i], 64) end; st2.tick(0.03)
  for i = 1, 8 do st2.cc(BOT[i], 64) end; st2.cc(62, 64); st2.tick(0.03)
  st2.tick()
  st2.cc(FADER[1], 100); st2.tick()
  st2.run(0.24)                                          -- K1 п.5: окно
  check(st2.tracks[1].D_VOL > 1, "после дампа в 4 тика ручка работает (6-7 опросов, K1 п.5)")
  no_errors(st)
end)

test("задержка: продолжение применяется через опрос (K1 п.7, 2 тика); поток — без окна", function()
  local st = setup({ tracks = 12, cfg = "return { send_all_note = nil }" })
  st.cc(BOT[1], 70); st.run(0.1)                        -- первый CC ещё стоит в lead (3 опроса < окна)
  st.cc(BOT[1], 40); st.tick()                           -- продолжение: [70] выпускается, [40] подтверждена
  st.tick()                                              -- [40] применяется на первом опросе без CC (2 тика)
  check(st.tracks[1].D_PAN < 0, "продолжение применено через опрос (2 тика, K1 п.7)")
  for i = 1, 10 do st.cc(BOT[1], math.max(0, 40 - i * 4)); st.tick() end
  check(st.tracks[1].D_PAN < -0.9, "поток 10 тиков применён без задержки (" .. tostring(st.tracks[1].D_PAN) .. ")")
  no_errors(st)
end)

test("неоднозначное начало: без продолжения применяется за ограниченное время", function()
  local limit = math.ceil(0.15 / 0.03) + 1
  local st = setup({ tracks = 12, cfg = "return { send_all_note = nil }" })
  st.cc(BOT[1], 70); st.run(0.1)
  st.cc(BOT[1], 50); st.cc(FADER[1], 80); st.cc(FADER[2], 80); st.cc(FADER[3], 80)
  local applied = -1
  for i = 1, limit do
    st.tick()
    if st.tracks[1].D_PAN ~= 0 then applied = i; break end
  end
  check(applied >= 1 and applied <= limit and st.tracks[1].D_PAN ~= 0,
    "применено на тике " .. applied .. " (лимит " .. limit .. ")")
  -- с продолжением без роста: 1 тик
  local st2 = setup({ tracks = 12, cfg = "return { send_all_note = nil }" })
  st2.cc(BOT[1], 70); st2.run(0.1)
  st2.cc(BOT[1], 50); st2.cc(FADER[1], 80); st2.cc(FADER[2], 80); st2.cc(FADER[3], 80)
  st2.tick()
  check(st2.tracks[1].D_PAN == 0, "продолжение ещё держит")
  st2.cc(BOT[1], 50); st2.cc(FADER[1], 80); st2.cc(FADER[2], 80); st2.cc(FADER[3], 80)
  st2.tick()
  check(st2.tracks[1].D_PAN ~= 0, "с продолжением без роста применено на следующем тике")
  no_errors(st)
end)

test("33 CC чужого канала и чужого устройства: ничего не применяется", function()
  local st = setup({ tracks = 12, cfg = "return { send_all_note = nil }" })
  local before = st.tracks[1].D_VOL
  for i = 1, 8 do
    st.cc(FADER[i], 50, 1); st.cc(TOP[i], 30, 1); st.cc(MID[i], 30, 1); st.cc(BOT[i], 30, 1)
  end
  st.cc(62, 100, 1)
  st.run(0.6)
  check(near(st.tracks[1].D_VOL, before), "чужой канал не применён")
  check(st.led(REC[1]) == 0, "режим не переключился")
  st.push(0xB0, FADER[1], 40, 0); st.run(0.2)
  check(near(st.tracks[1].D_VOL, before), "чужое устройство не применено")
  no_errors(st)
end)

test("Send All дамп при зажатом Rec N: посыл только этого трека", function()
  local st = setup({ tracks = 12, cfg = "return { send_all_note = nil, track_sends = true }", before = function(s)
    s.add_send(s.tracks[1], s.tracks[9], 1)
    s.add_send(s.tracks[2], s.tracks[9], 1); s.add_send(s.tracks[2], s.tracks[10], 1)
  end })
  st.note_on(REC[2]); st.run(0.06)
  b_dump_tick(st); st.run(0.2)
  st.note_off(REC[2]); st.run(0.1)
  check(st.tracks[2].I_RECARM == 0, "Rec взвёл трек")
  local zero = math.floor(step_for_gain(1))
  st.cc(TOP[2], zero); st.run(0.1); st.cc(TOP[2], zero - 30); st.run(0.1)
  check(st.tracks[2].sends[2].D_VOL < 1, "второй посыл трека 2 выбран")
  check(st.tracks[2].sends[1].D_VOL == 1, "первый посыл трека 2 не тронут")
  check(st.tracks[1].sends[1].D_VOL == 1, "трек 1 не тронут")
  no_errors(st)
end)

---------------------------------------------------------------------------
-- Маркер-треки: удаляем только свои нетронутые
---------------------------------------------------------------------------
local function marks_named(s)
  local n = 0
  for _, t in ipairs(s.tracks) do if t.name:find("^MidiMix") then n = n + 1 end end
  return n
end
local function marker_tracks(s)
  local r = {}
  for _, t in ipairs(s.tracks) do if tagged(t, "midimix_marker") then r[#r + 1] = t end end
  return r
end

test("C/M1: изменённый маркер не удаляется при выходе, смене банка и на паузе", function()
  -- выход
  local st = setup({ tracks = 20, spacer_works = true, cfg = "return { highlight = 'markers' }" })
  local mk = st.tracks[1]
  check(tagged(mk, "midimix_marker") and mk.name:find("^MidiMix"), "маркер создан")
  mk.items = 1
  st.exit()
  local kept = false
  for _, t in ipairs(st.tracks) do if t == mk then kept = true end end
  check(kept, "изменённый маркер удалён при выходе")
  -- смена банка
  local st2 = setup({ tracks = 20, spacer_works = true, cfg = "return { highlight = 'markers' }" })
  local mk2 = st2.tracks[1]
  mk2.items = 1
  press(st2, BR)
  st2.run(1.2)
  kept = false
  for _, t in ipairs(st2.tracks) do if t == mk2 then kept = true end end
  check(kept, "изменённый маркер удалён при смене банка")
  check(marks_named(st2) == 3, "новые маркеры встали вокруг нового банка (" .. marks_named(st2) .. ")")
  -- пауза
  local st3 = setup({ tracks = 20, spacer_works = true, cfg = "return { highlight = 'markers' }" })
  local mk3 = st3.tracks[1]
  mk3.items = 1
  send_dump(st3); st3.run(0.2); send_dump(st3); st3.run(0.8)   -- двойное нажатие: пауза
  kept = false
  for _, t in ipairs(st3.tracks) do if t == mk3 then kept = true end end
  check(kept, "изменённый маркер удалён на паузе")
  no_errors(st3)
end)

test("C/M2: тронутый маркер любого вида остаётся при старте, нетронутый удаляется", function()
  local mutations = {
    { "items", function(s, t) t.items = 1 end },
    { "fxlist", function(s, t) t.fxlist = { { guid = "{X}", name = "Fx", params = { { name = "p", val = 0 } } } } end },
    { "recfx", function(s, t) t.recfx = 1 end },
    { "sends", function(s, t) t.sends = { { dest = s.tracks[2], D_VOL = 1 } } end },
    { "recvs", function(s, t) t.recvs = { {} } end },
    { "hwouts", function(s, t) t.hwouts = { {} } end },
    { "envs", function(s, t) t.envs = { {} } end },
    { "name", function(s, t) t.name = "User track" end },
    { "folder", function(s, t) t.I_FOLDERDEPTH = 1 end },
  }
  for _, m in ipairs(mutations) do
    local mod, old
    local st = setup({ tracks = 4, spacer_works = true, before = function(s)
      -- два «остатка прошлого запуска»: тронутый и нетронутый, старый формат (без GUID)
      mod = s.add_track("MidiMix \u{25BC}"); mod.strs = { ["P_EXT:midimix_marker"] = "1" }
      old = s.add_track("MidiMix \u{25B2}"); old.strs = { ["P_EXT:midimix_marker"] = "1" }
      m[2](s, mod)
    end })
    local kept, gone = false, true
    for _, t in ipairs(st.tracks) do
      if t == mod then kept = true end
      if t == old then gone = false end
    end
    check(kept, m[1] .. ": тронутый маркер удалён при старте")
    check(gone, m[1] .. ": нетронутый маркер остался при старте")
    no_errors(st)
  end
end)

test("C/M4: копия маркера с чужим GUID остаётся, оригинал удаляется; старый формат", function()
  local dup, orig, oldfmt_pristine, oldfmt_mod
  local st = setup({ tracks = 4, spacer_works = true, before = function(s)
    dup = s.add_track("MidiMix \u{25BC}")
    dup.strs = { ["P_EXT:midimix_marker"] = "1", ["P_EXT:midimix_marker_guid"] = "{OTHER}" }
    orig = s.add_track("MidiMix \u{25B2}")
    orig.strs = { ["P_EXT:midimix_marker"] = "1", ["P_EXT:midimix_marker_guid"] = orig.guid }
    oldfmt_pristine = s.add_track("MidiMix \u{25BC}")
    oldfmt_pristine.strs = { ["P_EXT:midimix_marker"] = "1" }
    oldfmt_mod = s.add_track("MidiMix \u{25B2}")
    oldfmt_mod.strs = { ["P_EXT:midimix_marker"] = "1" }
    oldfmt_mod.items = 1
  end })
  local function present(t)
    for _, x in ipairs(st.tracks) do if x == t then return true end end
    return false
  end
  check(present(dup), "копия с чужим GUID удалена при старте")
  check(not present(orig), "нетронутый оригинал остался при старте")
  check(not present(oldfmt_pristine), "нетронутый маркер старого формата остался")
  check(present(oldfmt_mod), "тронутый маркер старого формата удалён")
  st.exit()
  check(present(dup) and present(oldfmt_mod), "после выхода копии на месте")
  check(not present(orig) and not present(oldfmt_pristine), "после выхода удалённых нет")
  no_errors(st)
end)

test("C/M5: после изменения верхнего маркера и смены банка их ровно три и не растёт", function()
  local st = setup({ tracks = 20, spacer_works = true, cfg = "return { highlight = 'markers' }" })
  local mk = st.tracks[1]
  mk.items = 1
  press(st, BR)
  st.run(1.5)
  check(marks_named(st) == 3, "маркеров " .. marks_named(st) .. " (ожидалось 3)")
  st.run(1.5)
  check(marks_named(st) == 3, "маркеры растут: " .. marks_named(st))
  no_errors(st)
end)

---------------------------------------------------------------------------
-- Смена цепочки FX: привязка живёт по GUID, а не по позиции
---------------------------------------------------------------------------
local function fx_setup(extra)
  return setup({ tracks = 4, cfg = "return { send_all_note = nil }", before = function(s)
    s.tracks[2].fxlist = {
      { guid = "{FX1}", name = "Dexed", params = { { name = "p1", val = 0.5 } } },
      { guid = "{FX2}", name = "ReaVerb", params = { { name = "p1", val = 0.5 } } },
    }
    s.projext["MidiMixLua/bind_top1"] = s.tracks[2].guid .. "|{FX1}|0"
    if extra then extra(s) end
  end })
end
local function fxw(s, tr)
  local n = 0
  for _, w in ipairs(s.writes) do
    if w.fn == "TrackFX_SetParamNormalized" and (tr == nil or w.tr == tr) then n = n + 1 end
  end
  return n
end

test("D/F1: перестановка FX — ручка пишет исходный плагин, Mute открывает его окно", function()
  local st = fx_setup()
  b_dump_tick(st); st.run(0.9)                     -- режим инструмент
  st.cc(TOP[1], 64); st.run(0.06)                  -- подхват
  local fx = st.tracks[2].fxlist
  fx[1], fx[2] = fx[2], fx[1]                      -- {FX2} теперь первая
  st.cc(TOP[1], 40); st.run(0.24)                  -- пересечение: подхват у {FX1} (теперь второй)
  check(fx[1].params[1].val == 0.5, "чужой плагин ({FX2}) изменён: " .. tostring(fx[1].params[1].val))
  check(math.abs(fx[2].params[1].val - 40 / 127) < 1e-6, "исходный плагин не управляется")
  press(st, MUTE[1]); st.run(0.1)
  check(fx[2].window == true, "Mute открыл окно не того плагина")
  check(not fx[1].window, "окно чужого плагина тронуто")
  no_errors(st)
end)

test("D/F2: вставка/удаление/подмена FX: молчание, привязка цела, подхват сброшен", function()
  local st = fx_setup()
  b_dump_tick(st); st.run(0.9)
  st.cc(TOP[1], 64); st.run(0.06)
  local fx = st.tracks[2].fxlist
  local w0 = fxw(st)
  table.insert(fx, 1, { guid = "{FX0}", name = "New", params = { { name = "p1", val = 0.5 } } })
  st.cc(TOP[1], 65); st.run(0.24)
  check(fx[1].params[1].val == 0.5, "вставленный перед FX плагин изменён")
  check(math.abs(fx[2].params[1].val - 65 / 127) < 1e-6, "после вставки исходный не управляется")
  check(fxw(st) > w0, "записей нет")
  -- удаление целевого плагина: молчание, привязка в проекте цела
  local w1 = fxw(st)
  local saved = table.remove(fx, 2)                -- {FX1} удалён
  st.cc(TOP[1], 100); st.run(0.24)
  check(fxw(st) == w1, "после удаления ручка писала параметр")
  check(st.projext["MidiMixLua/bind_top1"] ~= nil and st.projext["MidiMixLua/bind_top1"]:find("{FX1}", 1, true),
    "привязка стёрта из проекта")
  -- подмена GUID: тоже молчание
  fx[1].guid = "{FX9}"
  st.cc(TOP[1], 40); st.run(0.24)
  check(fxw(st) == w1, "после подмены GUID ручка писала параметр")
  -- восстановление: нужен новый подхват (перепоиск — после истечения кэша на 1 с)
  table.insert(fx, 1, saved)
  st.run(1.2)
  st.cc(TOP[1], 20); st.run(0.24)
  check(fxw(st) == w1, "после восстановления далеко: параметр не должен прыгать")
  st.cc(TOP[1], 64); st.run(0.24)
  check(math.abs(fx[1].params[1].val - 64 / 127) < 1e-3, "после восстановления подхват не сработал")
  no_errors(st)
end)

test("D/F3: то же на мастере", function()
  local st = setup({ tracks = 4, cfg = "return { send_all_note = nil }", before = function(s)
    s.master.fxlist = {
      { guid = "{M1}", name = "MasterFX", params = { { name = "p1", val = 0.5 } } },
      { guid = "{M2}", name = "Limiter", params = { { name = "p1", val = 0.5 } } },
    }
    s.projext["MidiMixLua/bind_bot1"] = "master|{M1}|0"
  end })
  b_dump_tick(st); st.run(0.9)
  check(st.projext["MidiMixLua/bind_bot1"] == "master|{M1}|0", "привязка мастера")
  st.cc(BOT[1], 64); st.run(0.06)
  local fx = st.master.fxlist
  fx[1], fx[2] = fx[2], fx[1]
  st.cc(BOT[1], 40); st.run(0.24)
  check(fx[1].params[1].val == 0.5, "чужой мастер-FX изменён")
  check(math.abs(fx[2].params[1].val - 40 / 127) < 1e-6, "исходный мастер-FX не управляется")
  press(st, MUTE[1]); st.run(0.1)
  check(fx[2].window == true and not fx[1].window, "Mute открыл окно мастер-FX")
  no_errors(st)
end)

test("D/F4: параметр вне диапазона плагина — молчание, привязка цела", function()
  local st = setup({ tracks = 4, cfg = "return { send_all_note = nil }", before = function(s)
    s.tracks[2].fxlist = { { guid = "{FX1}", name = "Dexed", params = { { name = "p1", val = 0.5 }, { name = "p2", val = 0.5 } } } }
    s.projext["MidiMixLua/bind_top1"] = s.tracks[2].guid .. "|{FX1}|5"
  end })
  b_dump_tick(st); st.run(0.9)
  st.cc(TOP[1], 100); st.run(0.24); st.cc(TOP[1], 40); st.run(0.24)
  check(fxw(st) == 0, "ручка писала несуществующий параметр")
  check(st.projext["MidiMixLua/bind_top1"] ~= nil, "привязка стёрта")
  check(st.tracks[2].fxlist[1].params[1].val == 0.5 and st.tracks[2].fxlist[1].params[2].val == 0.5,
    "параметры изменились")
  no_errors(st)
end)

---------------------------------------------------------------------------
-- Потеря входа: всё зажатое забывается, старый буфер MIDI пропускается
---------------------------------------------------------------------------
local function unplug(st)
  st.in_names, st.out_names = { "Other" }, { "Other" }
  st.run(1.3)
end
local function replug(st)
  st.in_names = { "Other", "MIDI Mix" }
  st.out_names = { "Other", "MIDI Mix" }
  st.run(1.3)
end

test("E/L1: Bank Right держали при потере входа: Mute управляет треком, не мастером", function()
  local st = setup({ tracks = 12 })
  st.note_on(BR); st.run(0.1)
  unplug(st); replug(st)
  press(st, MUTE[1])
  check(st.tracks[1].B_MUTE == 1, "трек 1 не заглушён")
  check((st.master.B_MUTE or 0) == 0, "мастер заглушён")
  no_errors(st)
end)

test("E/L2: Solo и Rec, зажатые при потере, не действуют после возврата", function()
  local st = setup({ tracks = 12 })
  st.note_on(SOLO); st.run(0.1)
  unplug(st); replug(st)
  press(st, MUTE[1])
  check(st.tracks[1].B_MUTE == 1, "Mute не заглушил трек (сработал как solo-shift)")
  check(st.tracks[1].I_SOLO == 0, "соло включилось после возврата")
  -- Rec held: Send All тап переключает режим, посыл не трогает
  local st2 = setup({ tracks = 12, cfg = "return { send_all_note = 28, track_sends = true }", before = function(s)
    s.add_send(s.tracks[2], s.tracks[9], 1); s.add_send(s.tracks[2], s.tracks[10], 1)
  end })
  st2.note_on(REC[2]); st2.run(0.1)
  unplug(st2); replug(st2)
  press(st2, SENDALL); st2.run(0.5)                 -- тап: режим «инструмент»
  check(st2.tracks[2].I_RECARM == 0, "Rec сработал при отпускании")
  press(st2, MUTE[1]); st2.run(0.1)
  check(st2.tracks[1].B_MUTE == 0, "режим не переключился на инструмент")
  check(st2.tracks[2].sends[2].D_VOL == 1, "посыл переключился (Rec сработал как модификатор)")
  no_errors(st2)
end)

test("E/L3: незавершённые состояния на момент потери не применяются после возврата", function()
  -- отложенный тап Send All отменён (double_tap_s = 1: сброс успевает до тапа)
  local st2 = setup({ tracks = 12, cfg = "return { send_all_note = nil, double_tap_s = 1 }" })
  st2.run(0.6); st2.run(0.03)                       -- сразу после скана устройств
  send_dump(st2); st2.run(0.03)                     -- тап: pending через 1 с
  st2.in_names, st2.out_names = { "Other" }, { "Other" }
  st2.run(1.0)                                      -- скан: сброс состояния раньше pending
  st2.run(0.05)
  replug(st2)
  st2.run(1.2)
  press(st2, MUTE[1]); st2.run(0.1)
  check(st2.tracks[1].B_MUTE == 1, "режим переключился после возврата (pending не отменён)")
  -- solo_snap забыт: двойное нажатие Solo не восстанавливает, а снова переключает банк
  local st3 = setup({ tracks = 12, before = function(s) s.tracks[2].I_SOLO = 2 end })
  press(st3, SOLO)                                  -- первое нажатие: снимок + соло банка
  check(st3.tracks[1].I_SOLO ~= 0, "соло банка не встало")
  unplug(st3); replug(st3)
  press(st3, SOLO); st3.run(0.1); press(st3, SOLO); st3.run(0.2)
  check(st3.tracks[1].I_SOLO ~= 0, "соло банка не переключилось (снимок пережил потерю)")
  no_errors(st3)
  -- открытый «hold» сбрасывается при потере входа: CC перед сканом не применяются
  local st4 = setup({ tracks = 12, cfg = "return { send_all_note = nil }" })
  st4.run(0.54)
  st4.cc(BOT[1], 70); st4.run(0.03)                 -- живой CC: физ. положение, не подхвачено
  st4.in_names, st4.out_names = { "Other" }, { "Other" }
  st4.cc(BOT[1], 50); st4.cc(FADER[1], 80); st4.cc(FADER[2], 80); st4.cc(FADER[3], 80)
  st4.run(0.03)                                     -- тик без скана: «hold» открыт
  st4.run(0.03)                                     -- тик со сканом: сброс состояния, hold выброшен
  st4.run(1.0)
  replug(st4)
  st4.run(1.2)
  check(st4.tracks[1].D_PAN == 0, "CC перед потерей применились после возврата")
  check(near(st4.tracks[1].D_VOL, 1), "фейдерные CC перед потерей применились")
  no_errors(st4)
end)

test("E/L4: устройство с ok=false теряется и возвращается на том же индексе", function()
  local st = setup()
  st.in_names[2] = { name = "MIDI Mix", ok = false }
  st.run(1.3)
  press(st, MUTE[1])
  check(st.tracks[1].B_MUTE == 0, "устройство с ok=false работает")
  st.in_names[2] = { name = "MIDI Mix", ok = true }
  st.run(1.3)
  press(st, MUTE[1])
  check(st.tracks[1].B_MUTE == 1, "устройство не нашлось после возврата")
  no_errors(st)
end)

test("E/L5: потеря только выхода ничего не сбрасывает", function()
  local st = setup({ tracks = 12 })
  st.note_on(BR); st.run(0.1)
  st.out_names = { "Other" }
  st.run(1.3)
  st.note_on(MUTE[3]); st.run(0.06); st.note_off(MUTE[3]); st.run(0.06)
  check((st.master.B_MUTE or 0) == 1, "мастер не заглушён (Bank Right сбросился при потере выхода)")
  check((st.tracks[3].B_MUTE or 0) == 0, "трек 3 заглушён")
  st.out_names = { "Other", "MIDI Mix" }
  st.run(1.3)
  no_errors(st)
end)

test("E/L6: события, пришедшие во время потери, не применяются после возврата", function()
  local st = setup({ tracks = 12 })
  local before = st.tracks[1].D_VOL
  unplug(st)
  st.cc(FADER[1], 40); st.cc(FADER[1], 20)          -- крутили при выключенном входе
  replug(st)
  st.run(0.3)
  check(near(st.tracks[1].D_VOL, before), "старые события применились после возврата")
  -- новое событие после возврата работает как обычно (нужен подхват)
  st.cc(FADER[1], 100); st.run(0.1); st.cc(FADER[1], 40); st.run(0.1)
  check(st.tracks[1].D_VOL < before, "после возврата фейдер не работает")
  no_errors(st)
end)

test("E/L7: пауза и привязки переживают потерю входа, диоды пересылаются", function()
  local st = setup({ tracks = 4, cfg = "return { send_all_note = nil }", before = function(s) bind24(s, 2) end })
  b_dump_tick(st); st.run(0.9)                      -- инструмент
  send_dump(st); st.run(0.2); send_dump(st); st.run(0.8)   -- двойное: пауза
  check(st.toggles[1234] == 0, "пауза не встала")
  local from = #st.out
  unplug(st); replug(st)
  st.run(0.5)
  check(st.toggles[1234] == 0, "пауза слетела после потери входа")
  local n, starts = bind_stats(st)
  check(n == 24, "привязки пропали: " .. n .. "/24")
  local resent = false
  for i = from + 1, #st.out do
    if st.out[i][2] == BL then resent = true end
  end
  check(resent, "диоды не пересланы после возврата")
  no_errors(st)
end)

---------------------------------------------------------------------------
-- Смена вкладок проекта: уборка в ушедшей вкладке через живые ссылки
---------------------------------------------------------------------------
test("F/T1: смена проекта A -> B и выход чистит A во всех режимах", function()
  for _, hl in ipairs({ "spacers", "markers", "color", "none" }) do
    local orig = 0x1000000 | 200 | (100 << 8) | (50 << 16)
    local st = setup({ tracks = 10, validate_ptr = true, cfg = 'return { highlight = "' .. hl .. '" }',
      before = function(s) s.tracks[1].I_CUSTOMCOLOR = orig end })
    local A = st.tracks
    st.switch_project("projB")
    for i = 1, 10 do st.add_track("B" .. i) end
    st.run(0.8)
    if hl == "markers" then
      local n = 0
      for _, t in ipairs(st.tracks) do if t.name:find("^MidiMix") then n = n + 1 end end
      check(n == 2, hl .. ": в B два маркера (" .. n .. ")")
    elseif hl == "spacers" then
      check(st.tracks[1].I_SPACER == 1, hl .. ": в B пробелы")
    elseif hl == "color" then
      check(st.tracks[1].I_CUSTOMCOLOR ~= orig, hl .. ": в B подкрашен")
    end
    local dirty = false
    for i, t in ipairs(A) do
      if tagged(t, "midimix_spacer") or tagged(t, "midimix_origcolor") or tagged(t, "midimix_marker") then dirty = true end
      if t.name:find("^MidiMix") then dirty = true end
      if t.I_SPACER ~= 0 then dirty = true end
      local expected = (i == 1) and orig or 0          -- исходные цвета: только у T1 был свой
      if hl == "color" and (t.I_CUSTOMCOLOR or 0) ~= expected then dirty = true end
    end
    check(not dirty, hl .. ": в A остались следы")
    check(#st.violations == 0, hl .. ": обращения к трекам закрытого проекта")
    check(#A == 10, hl .. ": в A чужие треки")
    st.terminate()
    check(#st.violations == 0, hl .. ": после выхода обращения")
    no_errors(st)
  end
end)

test("F/T2: A -> B -> A: маркеры обеих вкладок не накапливаются", function()
  local st = setup({ tracks = 10, validate_ptr = true, cfg = "return { highlight = 'markers' }" })
  local A = st.tracks
  st.switch_project("projB")
  for i = 1, 10 do st.add_track("B" .. i) end
  st.run(0.8)
  local bm = 0
  for _, t in ipairs(st.tracks) do if t.name:find("^MidiMix") then bm = bm + 1 end end
  check(bm == 2, "в B два маркера")
  st.switch_project("proj")
  st.run(0.8)
  local m = 0
  for _, t in ipairs(A) do if t.name:find("^MidiMix") then m = m + 1 end end
  check(#A == 12 and m == 2, "в A снова 12 треков и два маркера")
  check(#st.find_project("projB").tracks == 10, "из B маркеры убраны при уходе")
  st.exit()
  check(#A == 10, "после выхода маркеров в A нет")
  no_errors(st)
end)

test("F/T3: закрытый проект не трогается", function()
  -- сценарий 1: A закрыт, пока мы в B
  local st = setup({ tracks = 10, validate_ptr = true })
  st.switch_project("projB")
  for i = 1, 10 do st.add_track("B" .. i) end
  st.run(0.5)
  st.close_project("proj")
  st.run(0.5)
  st.terminate()
  check(#st.violations == 0, "обращения к трекам закрытого A")
  no_errors(st)
  -- сценарий 2: A закрыт и в тот же момент сменён на B
  local st2 = setup({ tracks = 10, validate_ptr = true })
  st2.close_project("proj")
  st2.switch_project("projB")
  for i = 1, 10 do st2.add_track("B" .. i) end
  st2.run(0.8)
  check(#st2.violations == 0, "обращения к закрытому A при смене вкладки")
  no_errors(st2)
end)

test("F/T4: clone_project: те же GUID, метки не переезжают на копию", function()
  local st = setup({ tracks = 10, validate_ptr = true })
  local A = st.tracks
  st.clone_project("proj", "projC")
  local C = st.find_project("projC").tracks
  check(C[1].guid == A[1].guid and C[9].guid == A[9].guid, "GUID-ы не совпадают")
  C[1].strs = {}                        -- на копии наших меток нет
  C[1].I_SPACER = 1                     -- пробел, поставленный пользователем на копии
  st.switch_project("projC")
  st.run(0.8)
  check(C[1].I_SPACER == 1, "пробел пользователя на копии не тронут")
  check(not tagged(C[1], "midimix_spacer"), "на пробеле копии появилась метка")
  check(A[1].I_SPACER == 0 and A[9].I_SPACER == 0, "в A наши пробелы не убраны при уходе")
  st.terminate()
  check(#st.violations == 0, "обращения к закрытым проектам")
  no_errors(st)
end)

test("F/T5: отложенный тап и открытая пачка не срабатывают в новой вкладке", function()
  local st = setup({ tracks = 10, validate_ptr = true, cfg = "return { send_all_note = nil, double_tap_s = 1 }" })
  st.run(0.63)
  send_dump(st); st.run(0.03)           -- тап: pending через 1 с
  st.switch_project("projB")
  for i = 1, 10 do st.add_track("B" .. i) end
  st.run(1.5)                           -- горизонт pending проходит
  press(st, MUTE[1]); st.run(0.1)
  check(st.tracks[1].B_MUTE == 1, "pending сработал в новой вкладке (режим переключился)")
  -- открытый «hold» пачки сброшен при смене вкладки
  local st2 = setup({ tracks = 10, validate_ptr = true, cfg = "return { send_all_note = nil }" })
  st2.cc(BOT[1], 70); st2.run(0.06)
  st2.cc(BOT[1], 50); st2.cc(FADER[1], 80); st2.cc(FADER[2], 80); st2.cc(FADER[3], 80)
  st2.run(0.03)                         -- неоднозначное начало: hold
  st2.switch_project("projB")
  for i = 1, 10 do st2.add_track("B" .. i) end
  st2.run(0.5)
  check(st2.tracks[1].D_PAN == 0, "буфер пачки применился в новой вкладке")
  no_errors(st2)
end)

test("F/T6: смена вкладки во время Learn: привязка никуда не пишется", function()
  local st = setup({ gui = true, tracks = 4, validate_ptr = true, cfg = "return { send_all_note = 28 }", before = function(s)
    s.tracks[2].fxlist = { { guid = "{FX1}", name = "Dexed", params = { { name = "Cutoff", val = 0.2 } } } }
  end })
  press(st, SENDALL); st.run(0.9)       -- режим инструмент
  st.gui_set = { ["Learn mode (turn a knob, then touch a parameter)##learn"] = true }
  st.run(0.1); st.gui_set = nil; st.run(0.1)
  st.cc(TOP[1], 10); st.run(0.05); st.cc(TOP[1], 12); st.run(0.1)   -- learn взведён
  st.switch_project("projB")
  for i = 1, 4 do st.add_track("B" .. i) end
  st.run(0.4)
  st.touched = { 2, 0, 1 }; st.run(0.4)
  check(st.projext["MidiMixLua/bind_top1"] == nil, "привязка записана в A")
  check(st.find_project("projB").ext["MidiMixLua/bind_top1"] == nil, "привязка записана в B")
  no_errors(st)
end)

test("C/M3: изменённый маркер переживает A -> B -> A и выход", function()
  local st = setup({ tracks = 12, spacer_works = true, validate_ptr = true, cfg = "return { highlight = 'markers' }" })
  local A = st.tracks
  local mk = A[1]
  mk.items = 1                          -- пользователь положил материал в верхний маркер
  st.switch_project("projB")
  for i = 1, 10 do st.add_track("B" .. i) end
  st.run(0.8)
  local left = 0
  for _, t in ipairs(A) do if t.name:find("^MidiMix") then left = left + 1 end end
  check(left == 1, "в A осталось " .. left .. " маркер-треков (ожидался изменённый)")
  st.switch_project("proj")
  st.run(1.0)
  st.exit()
  local kept = false
  for _, t in ipairs(A) do if t == mk then kept = true end end
  check(kept, "изменённый маркер удалён")
  local pristine = 0
  for _, t in ipairs(A) do if t.name:find("^MidiMix") and t ~= mk then pristine = pristine + 1 end end
  check(pristine == 0, "нетронутые маркеры остались после выхода")
  no_errors(st)
end)

---------------------------------------------------------------------------
-- Send mute: групповое переключение только по полосам с посылом на странице
---------------------------------------------------------------------------
local function set_send_mode(st)
  press(st, SOLO); st.run(0.1); press(st, SOLO); st.run(0.2)   -- двойное Solo: режим send
end

test("G/R1: Send mute: посыл 0 -> 1 -> 0", function()
  local st = setup({ tracks = 4, before = function(s) s.add_send(s.tracks[1], s.tracks[4], 1) end })
  set_send_mode(st)
  press(st, REC[1]); st.run(0.1)
  check((st.tracks[1].sends[1].B_MUTE or 0) == 1, "посыл не заглушён")
  press(st, REC[1]); st.run(0.1)
  check((st.tracks[1].sends[1].B_MUTE or 0) == 0, "посыл не включён обратно")
  no_errors(st)
end)

test("G/R2: Send mute: смешанный банк выключается вторым нажатием", function()
  local st = setup({ tracks = 4, before = function(s)
    s.add_send(s.tracks[1], s.tracks[4], 1)
    s.add_send(s.tracks[3], s.tracks[4], 1)
    s.tracks[1].sends[1].B_MUTE = 1                 -- T1 уже глушён, T3 нет
  end })
  set_send_mode(st)
  st.note_on(SOLO); st.run(0.06)
  press(st, REC[1])
  st.note_off(SOLO); st.run(0.1)
  check((st.tracks[1].sends[1].B_MUTE or 0) == 1 and (st.tracks[3].sends[1].B_MUTE or 0) == 1,
    "первое нажатие не заглушило оба посыла")
  st.note_on(SOLO); st.run(0.06)
  press(st, REC[1])
  st.note_off(SOLO); st.run(0.1)
  check((st.tracks[1].sends[1].B_MUTE or 0) == 0 and (st.tracks[3].sends[1].B_MUTE or 0) == 0,
    "второе нажатие не включило оба посыла")
  no_errors(st)
end)

test("G/R3: Send mute: страницы по трекам (Rec N + Send All)", function()
  local st = setup({ tracks = 4, cfg = "return { send_all_note = 28, track_sends = true }", before = function(s)
    s.add_send(s.tracks[1], s.tracks[4], 1); s.add_send(s.tracks[1], s.tracks[3], 1)
    s.add_send(s.tracks[2], s.tracks[4], 1); s.add_send(s.tracks[2], s.tracks[3], 1)
  end })
  st.note_on(REC[2]); st.run(0.06)
  press(st, SENDALL)                                -- у T2 выбран второй посыл
  st.note_off(REC[2]); st.run(0.06)
  set_send_mode(st)
  st.note_on(SOLO); st.run(0.06)
  press(st, REC[2])
  st.note_off(SOLO); st.run(0.1)
  check((st.tracks[1].sends[1].B_MUTE or 0) == 1, "первый посыл T1 не заглушён")
  check((st.tracks[2].sends[2].B_MUTE or 0) == 1, "второй посыл T2 не заглушён")
  check((st.tracks[1].sends[2].B_MUTE or 0) == 0, "второй посыл T1 тронут")
  check((st.tracks[2].sends[1].B_MUTE or 0) == 0, "первый посыл T2 тронут")
  no_errors(st)
end)

test("G/R4: Send mute: совпадение посылов по имени", function()
  local st = setup({ tracks = 4, cfg = "return { sends_by_name = true }", before = function(s)
    s.add_send(s.tracks[1], s.tracks[4], 1)
    s.add_send(s.tracks[3], s.tracks[4], 1)
  end })
  set_send_mode(st)
  st.note_on(SOLO); st.run(0.06)
  press(st, REC[1])
  st.note_off(SOLO); st.run(0.1)
  check((st.tracks[1].sends[1].B_MUTE or 0) == 1 and (st.tracks[3].sends[1].B_MUTE or 0) == 1,
    "послы по имени не заглушены")
  st.note_on(SOLO); st.run(0.06)
  press(st, REC[1])
  st.note_off(SOLO); st.run(0.1)
  check((st.tracks[1].sends[1].B_MUTE or 0) == 0 and (st.tracks[3].sends[1].B_MUTE or 0) == 0,
    "послы по имени не включены")
  no_errors(st)
end)

test("G/R5: Send mute: без послов ничего не меняется", function()
  local st = setup({ tracks = 4 })
  set_send_mode(st)
  press(st, REC[1]); st.run(0.1)
  check((st.tracks[1].I_RECARM or 0) == 0, "без послов сработал arm")
  no_errors(st)
end)

---------------------------------------------------------------------------
-- Счётчик различных CC и паузы в дампе (batch I)
---------------------------------------------------------------------------
-- дамп по частям: ряд ручек за тик, между рядами может быть пустой тик
local function four_tick_dump(st, gap)
  st.note_on(SOLO); st.run(0.06)
  for i = 1, 8 do st.cc(FADER[i], 64) end; st.tick(0.03)
  if gap then st.tick(0.03) end
  for i = 1, 8 do st.cc(TOP[i], 64) end; st.tick(0.03)
  if gap then st.tick(0.03) end
  for i = 1, 8 do st.cc(MID[i], 64) end; st.tick(0.03)
  if gap then st.tick(0.03) end
  for i = 1, 8 do st.cc(BOT[i], 64) end; st.cc(62, 64); st.tick(0.03)
  st.note_off(SOLO); st.run(0.3)
end

test("I/1: дамп в 4 тика распознаётся при burst_min 33 и 27", function()
  for _, min in ipairs({ 33, 27 }) do
    local st = setup({ tracks = 4, cfg = "return { send_all_note = nil, burst_min = " .. min .. " }",
      before = function(s) bind24(s, 2) end })
    b_dump_tick(st); st.run(0.9)                    -- режим инструмент
    four_tick_dump(st, false)
    local n, starts = bind_stats(st)
    check(n == 24, "min=" .. min .. ": привязки " .. n .. "/24")
    check(starts == 1, "min=" .. min .. ": GoStart " .. starts)
    check(fxwrites(st) == 0, "min=" .. min .. ": дамп писал параметры (" .. fxwrites(st) .. ")")
    no_errors(st)
  end
end)

test("I/2: дамп с пустыми тиками между частями: одна команда, ноль записей", function()
  local st = setup({ tracks = 4, cfg = "return { send_all_note = nil }", before = function(s) bind24(s, 2) end })
  b_dump_tick(st); st.run(0.9)                      -- режим инструмент
  four_tick_dump(st, true)
  local n, starts = bind_stats(st)
  check(n == 24, "привязки " .. n .. "/24")
  check(starts == 1, "GoStart " .. starts)
  check(fxwrites(st) == 0, "дамп писал параметры (" .. fxwrites(st) .. ")")
  -- пустые тики сразу после распознавания тоже ничего не пишут
  local w = fxwrites(st)
  st.tick(0.03); st.tick(0.03); st.tick(0.03)
  check(fxwrites(st) == w, "после распознавания пошли записи")
  no_errors(st)
end)

test("I/3: старый Note Off Bank после потери входа инертен", function()
  local st = setup({ tracks = 12 })
  st.note_on(BR); st.run(0.1)
  unplug(st); replug(st)
  st.note_off(BR); st.run(0.2)                      -- устройство прислало отпускание с опозданием
  check(st.mixer_scroll == nil, "банк уехал от старого Note Off")
  press(st, MUTE[1])
  check(st.tracks[1].B_MUTE == 1, "первая полоса не T1: банк сместился")
  no_errors(st)
end)

test("I/4: старый Note Off Solo после потери входа инертен", function()
  local st = setup({ tracks = 12 })
  st.note_on(SOLO); st.run(0.1)
  unplug(st); replug(st)
  st.note_off(SOLO); st.run(0.2)
  for i = 1, 8 do check((st.tracks[i].I_SOLO or 0) == 0, "старое отпускание Solo взвело соло T" .. i) end
  press(st, SOLO)
  check(st.tracks[1].I_SOLO ~= 0, "обычное нажатие Solo перестало работать")
  press(st, SOLO)
  no_errors(st)
end)

test("F/T7: закрытие A: сохранённый список GUID не забирает пробел копии с теми же GUID", function()
  local st = setup({ tracks = 10, validate_ptr = true })   -- в A наши пробелы, GUID-ы сохранены в ExtState
  local A = st.tracks
  st.clone_project("proj", "projC")
  local C = st.find_project("projC").tracks
  check(C[1].guid == A[1].guid and C[9].guid == A[9].guid, "GUID-ы копии не совпадают")
  C[1].strs = {}                       -- на копии наших меток нет
  C[1].I_SPACER = 1                    -- пробел, поставленный пользователем на копии
  st.close_project("proj")             -- A закрыт, пока он ещё текущий (как в T3, сценарий 2)
  st.switch_project("projC")
  st.run(0.8)                          -- смена обнаружена: leave_project (закрытый путь) чистит сохранённый список
  check(C[1].I_SPACER == 1, "пробел пользователя на копии забран по GUID из A")
  check(not tagged(C[1], "midimix_spacer"), "на пробеле копии появилась наша метка")
  local touched = false
  for _, w in ipairs(st.writes) do if w.tr == C[1] then touched = true end end
  check(not touched, "журнал записей трогал пробел копии")
  st.exit()
  check(C[1].I_SPACER == 1, "после выхода пробел копии слетел")
  check(not tagged(C[1], "midimix_spacer"), "после выхода на пробеле копии наша метка")
  check(#st.violations == 0, "обращения к трекам закрытого A")
  no_errors(st)
end)

---------------------------------------------------------------------------
-- Ноты в тике без CC внутри «hold» не теряются (batch I2)
---------------------------------------------------------------------------
test("I/5: Mute в тике без CC внутри hold применяется", function()
  local st = setup({ tracks = 4, cfg = "return { send_all_note = nil }" })
  st.cc(BOT[1], 50); st.cc(FADER[1], 80); st.cc(FADER[2], 80); st.cc(FADER[3], 80)
  st.tick()                                         -- неоднозначное начало: hold
  st.note_on(MUTE[1]); st.tick()                    -- тик без CC: нота буферизуется
  st.note_off(MUTE[1]); st.run(0.5)                 -- hold истекает: буфер проигрывается
  check(st.tracks[1].B_MUTE == 1, "Mute во время hold потерялся")
  local st2 = setup({ tracks = 4, cfg = "return { send_all_note = nil }" })
  st2.note_on(MUTE[1]); st2.tick(); st2.note_off(MUTE[1]); st2.run(0.3)
  check(st2.tracks[1].B_MUTE == 1, "контроль без hold сломался")
  no_errors(st)
end)

test("I/6: отпускание Solo в тике без CC не теряется: Solo не залипает", function()
  local st = setup({ tracks = 12, cfg = "return { send_all_note = nil }" })
  st.note_on(SOLO); st.run(0.06)
  for i = 1, 8 do st.cc(FADER[i], 50) end; st.tick()   -- chunk 1: hold
  st.note_off(SOLO); st.tick()                          -- CC-less hold tick: отпускание буферизуется
  for i = 1, 8 do st.cc(TOP[i], 30) end; st.tick()      -- chunk 2
  for i = 1, 8 do st.cc(MID[i], 30) end; st.tick()      -- chunk 3: распознавание дампа
  for i = 1, 8 do st.cc(BOT[i], 30) end; st.cc(62, 100); st.tick()  -- chunk 4: хвост
  st.run(0.5)
  press(st, MUTE[1])                                    -- обычный Mute: глушит трек, а не solo-shift
  check(st.tracks[1].B_MUTE == 1, "Mute сработал как solo-shift (отпускание Solo потеряно)")
  for i = 1, 8 do check((st.tracks[i].I_SOLO or 0) == 0, "соло T" .. i .. " от отпускания Solo") end
  no_errors(st)
end)

test("I/7: короткое нажатие Bank в тиках без CC внутри hold листает банк", function()
  local st = setup({ tracks = 20, cfg = "return { send_all_note = nil }" })
  st.cc(BOT[1], 50); st.cc(FADER[1], 80); st.cc(FADER[2], 80); st.cc(FADER[3], 80)
  st.tick()                                         -- hold
  st.note_on(BR); st.tick()                         -- CC-less hold tick
  st.note_off(BR); st.run(0.5)                      -- истечение: буфер проигрывается
  check(st.mixer_scroll == st.tracks[9], "банк не уехал на страницу 2")
  press(st, MUTE[1])
  check(st.tracks[9].B_MUTE == 1, "первая полоса не T9")
  no_errors(st)
end)

test("I/8: аккорд Solo + Send All: соло снимаются, режим микшер", function()
  local st = setup({ tracks = 12, cfg = "return { send_all_note = nil }",
    before = function(s) s.tracks[10].I_SOLO = 2 end })
  st.note_on(SOLO)
  for i = 1, 8 do st.cc(FADER[i], 50) end; st.tick()      -- аккорд в одном тике: hold
  st.note_off(SOLO); st.tick()                            -- отпускание в тике без CC: после первого CC
  for i = 1, 8 do st.cc(TOP[i], 30) end; st.tick()        -- chunk 2
  for i = 1, 8 do st.cc(MID[i], 30) end; st.tick()        -- chunk 3: распознавание
  for i = 1, 8 do st.cc(BOT[i], 30) end; st.cc(62, 100); st.tick()  -- chunk 4: хвост
  st.run(0.5)
  for i = 1, 8 do check((st.tracks[i].I_SOLO or 0) == 0, "полоса T" .. i .. " в соло") end
  check((st.tracks[10].I_SOLO or 0) == 0, "чужое соло T10 не снято")
  press(st, MUTE[1])
  check(st.tracks[1].B_MUTE == 1, "режим не микшер: Mute не глушит трек")
  no_errors(st)
end)

test("I/9: аккорд Rec + Send All: посыл выбран, rec не взведён", function()
  local st = setup({ tracks = 12, cfg = "return { send_all_note = nil, track_sends = true }", before = function(s)
    s.add_send(s.tracks[2], s.tracks[9], 1); s.add_send(s.tracks[2], s.tracks[10], 1)
  end })
  st.note_on(REC[2])
  for i = 1, 8 do st.cc(FADER[i], 50) end; st.tick()      -- аккорд в одном тике: hold
  for i = 1, 8 do st.cc(TOP[i], 30) end; st.tick()        -- chunk 2
  for i = 1, 8 do st.cc(MID[i], 30) end; st.tick()        -- chunk 3: распознавание
  for i = 1, 8 do st.cc(BOT[i], 30) end; st.cc(62, 100); st.tick()  -- chunk 4: хвост
  st.note_off(REC[2]); st.run(0.1)
  check(st.tracks[2].I_RECARM == 0, "Rec взвёл трек")
  local zero = math.floor(step_for_gain(1))
  st.cc(TOP[2], zero); st.run(0.1); st.cc(TOP[2], zero - 30); st.run(0.1)
  check(st.tracks[2].sends[2].D_VOL < 1, "второй посыл T2 не выбран")
  check(st.tracks[2].sends[1].D_VOL == 1, "первый посыл T2 тронут")
  press(st, MUTE[1])
  check(st.tracks[1].B_MUTE == 1, "режим не микшер: Mute не глушит трек")
  no_errors(st)
end)

---------------------------------------------------------------------------
-- R2/B: ошибка API при подсчёте содержимого не разрешает удаление маркера
---------------------------------------------------------------------------
local COUNTERS = { "CountTrackMediaItems", "TrackFX_GetCount", "TrackFX_GetRecCount", "GetTrackNumSends", "CountTrackEnvelopes" }
local function fail_for(st, fn, victim)
  local prev = st.R[fn]
  st.R[fn] = function(x, ...)
    if x == victim then error("simulated " .. fn .. " failure") end
    return prev(x, ...)
  end
end

for _, fn in ipairs(COUNTERS) do
  -- выход: маркер с «падающим» счётчиком остаётся, нетронутый удаляется
  test("R2/B: " .. fn .. " падает для маркера — дорожка остаётся при выходе", function()
    local st = setup({ tracks = 12, spacer_works = true, cfg = "return { highlight = 'markers' }" })
    local mk = st.tracks[1]
    fail_for(st, fn, mk)
    st.exit()
    local kept = false
    for _, t in ipairs(st.tracks) do if t == mk then kept = true end end
    check(kept, "маркер с падающим " .. fn .. " удалён при выходе")
    check(#st.tracks == 13, "нетронутый маркер не удалён при выходе (" .. #st.tracks .. ")")
    no_errors(st)
  end)
  -- старт: помеченный «падающий» маркер с FX остаётся, чистый удаляется
  test("R2/B: " .. fn .. " падает для маркера — дорожка остаётся при старте", function()
    local bad, pristine
    local st = setup({ tracks = 10, spacer_works = true, before = function(s)
      bad = s.add_track("MidiMix \u{25BC}")
      bad.strs = { ["P_EXT:midimix_marker"] = "1" }
      bad.fxlist = { { guid = "{USER_FX}", name = "User FX", params = {} } }
      pristine = s.add_track("MidiMix \u{25B2}")
      pristine.strs = { ["P_EXT:midimix_marker"] = "1" }
      fail_for(s, fn, bad)
    end })
    local kept, gone = false, true
    for _, t in ipairs(st.tracks) do
      if t == bad then kept = true end
      if t == pristine then gone = false end
    end
    check(kept, "падающий " .. fn .. ": помеченный маркер с FX удалён при старте")
    check(gone, "падающий " .. fn .. ": чистый маркер остался при старте")
    no_errors(st)
  end)
  -- смена банка
  test("R2/B: " .. fn .. " падает для маркера — дорожка остаётся при смене банка", function()
    local st = setup({ tracks = 12, spacer_works = true, cfg = "return { highlight = 'markers' }" })
    local mk = st.tracks[1]
    fail_for(st, fn, mk)
    press(st, BR)
    st.run(1.2)
    local kept = false
    for _, t in ipairs(st.tracks) do if t == mk then kept = true end end
    check(kept, "маркер с падающим " .. fn .. " удалён при смене банка")
    check(#st.tracks == 15, "новых маркеров нет или лишние (" .. #st.tracks .. ")")
    no_errors(st)
  end)
  -- смена вкладки проекта
  test("R2/B: " .. fn .. " падает для маркера — дорожка остаётся при смене вкладки", function()
    local st = setup({ tracks = 12, validate_ptr = true, spacer_works = true, cfg = "return { highlight = 'markers' }" })
    local A = st.tracks
    local mk = A[1]
    fail_for(st, fn, mk)
    st.switch_project("projB")
    for i = 1, 10 do st.add_track("B" .. i) end
    st.run(0.8)
    local kept = false
    for _, t in ipairs(A) do if t == mk then kept = true end end
    check(kept, "маркер с падающим " .. fn .. " удалён при смене вкладки")
    check(#st.tracks == 12, "в B маркеров не ровно два (" .. #st.tracks .. ")")
    check(#st.violations == 0, "обращения к закрытому проекту")
    no_errors(st)
  end)
end

test("R2/B: ошибка записи у одного трека не мешает чистке других пробелов", function()
  local bad, good
  local st = setup({ tracks = 6, spacer_works = true, before = function(s)
    bad = s.add_track("StaleBad"); bad.I_SPACER = 1; bad.strs = { ["P_EXT:midimix_spacer"] = "1" }
    good = s.add_track("StaleGood"); good.I_SPACER = 1; good.strs = { ["P_EXT:midimix_spacer"] = "1" }
    local prev = s.R.SetMediaTrackInfo_Value
    s.R.SetMediaTrackInfo_Value = function(t, k, v)
      if t == bad then error("simulated SetMediaTrackInfo_Value failure") end
      return prev(t, k, v)
    end
  end })
  check(bad.I_SPACER == 1 and tagged(bad, "midimix_spacer"), "падающий трек должен остаться помеченным")
  check(good.I_SPACER == 0 and not tagged(good, "midimix_spacer"), "второй помеченный пробел не почищен")
  no_errors(st)
end)

---------------------------------------------------------------------------
-- R2/C: голова из 1–2 CC расщеплённого дампа не доходит до живого пути
---------------------------------------------------------------------------
local KIT_IDS = {}
do
  for _, start in ipairs(TOP) do
    for d = 0, 3 do KIT_IDS[#KIT_IDS + 1] = start + d end
  end
  KIT_IDS[33] = 62
end
local function kit_dump(st, splits, vals, order)
  local list = order or KIT_IDS
  for i, cc in ipairs(list) do
    st.cc(cc, vals and vals[cc] or 30)
    for _, s in ipairs(splits) do if i == s then st.tick(0.03) end end
  end
  st.tick(0.03)
end
local function se_writes(st, from)
  local n = 0
  for i = (from or 1), #st.writes do
    if st.writes[i].fn == "SetProjExtState" then n = n + 1 end
  end
  return n
end
local function split_case(name, splits, rel, picked)
  local v_picked
  test("R2/C: " .. name, function()
    local st = setup({ tracks = 4, cfg = "return { send_all_note = nil }", before = function(s) bind24(s, 2) end })
    b_dump_tick(st); st.run(0.9)                    -- режим инструмент
    local zero = math.floor(step_for_gain(1))
    local vals, order
    if picked then
      st.cc(FADER[1], zero); st.run(0.21)           -- K1 п.8: подхват применяется к окну
      v_picked = st.tracks[1].D_VOL
      vals = { [FADER[1]] = zero }
      order = { FADER[1] }
      for _, cc in ipairs(KIT_IDS) do if cc ~= FADER[1] then order[#order + 1] = cc end end
    end
    st.note_on(SOLO); st.tick(0.03)
    local w0 = #st.writes
    kit_dump(st, splits, vals, order)
    if rel == "same" then st.note_off(SOLO)
    else st.tick(0.03); st.note_off(SOLO) end
    st.run(0.65)
    local n, starts = bind_stats(st)
    check(n == 24, name .. ": привязки " .. n .. "/24")
    check(starts == 1, name .. ": GoStart " .. starts)
    check(fxwrites(st) == 0, name .. ": писались параметры (" .. fxwrites(st) .. ")")
    check(se_writes(st, w0) == 0, name .. ": SetProjExtState во время дампа (" .. se_writes(st, w0) .. ")")
    check(#st.writes == w0, name .. ": журнал вырос на " .. (#st.writes - w0))
    if picked then check(near(st.tracks[1].D_VOL, v_picked, 1e-6), name .. ": фейдер сдвинулся") end
    no_errors(st)
  end)
end
split_case("расщепление 1+32", { 1 }, "after")
split_case("расщепление 2+31", { 2 }, "same")
split_case("расщепление 2+31, отпускание Solo тиком позже", { 2 }, "after")
split_case("расщепление 32+1", { 32 }, "after")
split_case("голова — выбранный фейдер на zero, 1+32", { 1 }, "after", true)
test("R2/C: расщепление 1+1+31, голова — выбранный фейдер на zero", function()
  local st = setup({ tracks = 4, cfg = "return { send_all_note = nil }", before = function(s) bind24(s, 2) end })
  b_dump_tick(st); st.run(0.9)
  local zero = math.floor(step_for_gain(1))
  st.cc(FADER[1], zero); st.run(0.21)                 -- K1 п.8: подхват применяется к окну
  local vals = { [FADER[1]] = zero }
  local order = { FADER[1], TOP[1] }
  for _, cc in ipairs(KIT_IDS) do if cc ~= FADER[1] and cc ~= TOP[1] then order[#order + 1] = cc end end
  st.note_on(SOLO); st.tick(0.03)
  local w0 = #st.writes
  kit_dump(st, { 1, 2 }, vals, order)
  st.tick(0.03); st.note_off(SOLO)
  st.run(0.65)
  local n, starts = bind_stats(st)
  check(n == 24, "привязки " .. n .. "/24")
  check(starts == 1, "GoStart " .. starts)
  check(fxwrites(st) == 0, "писались параметры")
  check(se_writes(st, w0) == 0, "SetProjExtState во время дампа")
  check(#st.writes == w0, "журнал вырос на " .. (#st.writes - w0))
  no_errors(st)
end)

test("R2/C: Solo + реальный поворот снимает привязку, соседняя цела, ровно одна запись", function()
  local st = setup({ tracks = 4, cfg = "return { send_all_note = nil }", before = function(s) bind24(s, 2) end })
  b_dump_tick(st); st.run(0.9)
  st.note_on(SOLO); st.run(0.06)
  local w0 = #st.writes
  st.cc(TOP[1], 45); st.run(0.06)
  st.cc(TOP[1], 47); st.run(0.06)
  check(st.projext["MidiMixLua/bind_top1"] == nil, "привязка top1 не снята")
  check(st.projext["MidiMixLua/bind_top2"] ~= nil, "привязка top2 задета")
  check(se_writes(st, w0) == 1, "SetProjExtState " .. se_writes(st, w0) .. " раз(а)")
  no_errors(st)
  local st2 = setup({ tracks = 4, cfg = "return { send_all_note = nil }", before = function(s) bind24(s, 2) end })
  b_dump_tick(st2); st2.run(0.9)
  st2.note_on(SOLO); st2.run(0.06)
  st2.cc(TOP[1], 45); st2.run(0.2)                  -- одиночное медленное сообщение
  check(st2.projext["MidiMixLua/bind_top1"] == nil, "медленный поворот не снял привязку")
  no_errors(st2)
end)

test("R2/C: panmode по подтверждению; голова дампа с CC 17 режим не меняет", function()
  local st = setup({ tracks = 4, cfg = "return { send_all_note = nil, allow_panmode_change = true }" })
  st.note_on(SOLO); st.run(0.06)
  st.cc(MID[1], 100); st.run(0.06)
  st.cc(MID[1], 102); st.run(0.06)
  check(st.tracks[1].I_PANMODE == 5, "panmode не подтверждён")
  st.note_off(SOLO); st.run(0.06)
  local st2 = setup({ tracks = 4, cfg = "return { send_all_note = nil, allow_panmode_change = true }" })
  st2.note_on(SOLO); st2.tick(0.03)
  local order = { MID[1] }
  for _, cc in ipairs(KIT_IDS) do if cc ~= MID[1] then order[#order + 1] = cc end end
  for i, cc in ipairs(order) do st2.cc(cc, 30); if i == 1 then st2.tick(0.03) end end
  st2.tick(0.03)
  st2.note_off(SOLO); st2.run(0.65)
  check(st2.tracks[1].I_PANMODE == 0, "голова дампа включила panmode")
  local panw = 0
  for _, w in ipairs(st2.writes) do if w.k == "I_PANMODE" then panw = panw + 1 end end
  check(panw == 0, "записи I_PANMODE в журнале (" .. panw .. ")")
  no_errors(st); no_errors(st2)
end)

test("R2/C: повтор позиции не пишет; Solo + фейдер применяется в свой тик", function()
  local st = setup({ tracks = 4, cfg = "return { send_all_note = nil }" })
  st.cc(BOT[1], 64); st.run(0.21)                   -- K1 п.8: подхват панорамы применяется к окну
  local w0 = #st.writes
  st.cc(BOT[1], 64); st.run(0.21)                   -- та же позиция
  check(#st.writes == w0, "повтор позиции писал (" .. (#st.writes - w0) .. ")")
  local st2 = setup({ tracks = 4, cfg = "return { send_all_note = nil }" })
  local zero = math.floor(step_for_gain(1))
  st2.cc(FADER[1], zero); st2.run(0.1)              -- подхват
  st2.note_on(SOLO); st2.run(0.06)
  st2.cc(FADER[1], zero + 10); st2.tick()
  st2.tick()                                             -- lead подтверждён продолжением (K1 п.7): выпускается на первом опросе без CC (неSolo)
  check(st2.tracks[1].D_VOL > 1, "фейдер с Solo применён без окна (подтверждён продолжением, K1 п.7)")
  no_errors(st); no_errors(st2)
end)

---------------------------------------------------------------------------
-- R2/D: смена вкладки — удержания сброшены, dirty по делу, ссылки проверены
---------------------------------------------------------------------------
test("R2/D: зажатый Solo из A не солирует B", function()
  local st = setup({ tracks = 10, validate_ptr = true })
  st.note_on(SOLO); st.run(0.06)
  st.switch_project("projB")
  for i = 1, 10 do st.add_track("B" .. i) end
  st.run(0.4)
  st.note_off(SOLO); st.run(0.2)
  for i = 1, 10 do check((st.tracks[i].I_SOLO or 0) == 0, "полоса T" .. i .. " в соло из A") end
  no_errors(st)
end)

test("R2/D: зажатый Bank Right из A не листает банк в B", function()
  local st = setup({ tracks = 20, validate_ptr = true })
  st.note_on(BR); st.run(0.09)
  st.switch_project("projB")
  for i = 1, 10 do st.add_track("B" .. i) end
  st.run(0.4)
  st.note_off(BR); st.run(0.2)
  check(st.mixer_scroll == nil, "банк уехал при отпускании Bank Right из A")
  press(st, MUTE[1])
  check(st.tracks[1].B_MUTE == 1, "первая полоса в B не T1")
  no_errors(st)
end)

test("R2/D: зажатый Rec из A: Send All в B — обычный тап", function()
  local st = setup({ tracks = 12, validate_ptr = true, cfg = "return { send_all_note = 28, track_sends = true }",
    before = function(s)
      s.add_send(s.tracks[2], s.tracks[9], 1); s.add_send(s.tracks[2], s.tracks[10], 1)
    end })
  st.note_on(REC[2]); st.run(0.06)
  st.switch_project("projB")
  for i = 1, 10 do st.add_track("B" .. i) end
  st.run(0.4)
  press(st, SENDALL); st.run(0.5)
  st.note_off(REC[2]); st.run(0.1)
  local A2 = st.find_project("proj").tracks[2]
  check(A2.I_RECARM == 0, "Rec взвёл трек из A")
  check(A2.sends[2].D_VOL == 1, "посыл переключился из A")
  press(st, MUTE[1]); st.run(0.1)
  check(st.tracks[2].B_MUTE == 0, "режим не переключился (тап не обычный)")
  no_errors(st)
end)

test("R2/D: режим инструмент и пауза переживают смену вкладки", function()
  local st = setup({ tracks = 10, validate_ptr = true, cfg = "return { send_all_note = 28 }" })
  press(st, SENDALL); st.run(0.9)                     -- инструмент
  st.note_on(SENDALL); st.run(1.3); st.note_off(SENDALL); st.run(0.2)   -- удержание: пауза
  check(st.toggles[1234] == 0, "пауза не встала")
  st.switch_project("projB")
  for i = 1, 10 do st.add_track("B" .. i) end
  st.run(0.4)
  check(st.toggles[1234] == 0, "пауза слетела при смене вкладки")
  st.exit()
  no_errors(st)
end)

test("R2/D: MarkProjectDirty по делу при уходе из A", function()
  for _, hl in ipairs({ "none", "spacers", "color", "markers" }) do
    local calls = {}
    local st = setup({ tracks = 10, validate_ptr = true, spacer_works = true,
      cfg = 'return { highlight = "' .. hl .. '" }' })
    st.R.MarkProjectDirty = function(p) calls[#calls + 1] = tostring(p) end
    st.switch_project("projB")
    for i = 1, 10 do st.add_track("B" .. i) end
    st.run(0.8)
    local forA = 0
    for _, p in ipairs(calls) do if p == "proj" then forA = forA + 1 end end
    if hl == "none" then
      check(forA == 0, hl .. ": MarkProjectDirty звался " .. forA .. " раз")
    else
      check(forA == 1, hl .. ": MarkProjectDirty для A " .. forA .. " раз(а)")
    end
    no_errors(st)
  end
end)

test("R2/D: удалённый помеченный трек перед сменой вкладки не ломает уборку", function()
  for _, hl in ipairs({ "spacers", "color", "markers" }) do
    local orig = 0x1000000 | 200
    local st = setup({ tracks = 10, validate_ptr = true, spacer_works = true,
      cfg = 'return { highlight = "' .. hl .. '" }' })
    local victim = st.tracks[1]
    st.R.DeleteTrack(victim)
    st.switch_project("projB")
    for i = 1, 10 do st.add_track("B" .. i) end
    st.run(0.8)
    check(#st.violations == 0, hl .. ": обращения к удалённому треку")
    local A = st.find_project("proj").tracks
    local dirty = false
    for _, t in ipairs(A) do
      if t.I_SPACER == 1 or tagged(t, "midimix_spacer") or tagged(t, "midimix_origcolor") then dirty = true end
      if t.name:find("^MidiMix") then dirty = true end
    end
    check(not dirty, hl .. ": в A остались следы после удаления трека")
    no_errors(st)
  end
end)

test("R2/D: ошибка записи у одного трека не мешает уборке остальных при уходе", function()
  local st = setup({ tracks = 10, validate_ptr = true, spacer_works = true })
  local bad = st.tracks[9]                            -- второй пробел банка
  local prev = st.R.SetMediaTrackInfo_Value
  st.R.SetMediaTrackInfo_Value = function(t, k, v)
    if t == bad then error("simulated SetMediaTrackInfo_Value failure") end
    return prev(t, k, v)
  end
  st.switch_project("projB")
  for i = 1, 10 do st.add_track("B" .. i) end
  st.run(0.8)
  local A = st.find_project("proj").tracks
  check(A[1].I_SPACER == 0 and not tagged(A[1], "midimix_spacer"), "первый пробел не убран при уходе")
  check(#st.violations == 0, "обращения к проблемным трекам")
  no_errors(st)
end)

---------------------------------------------------------------------------
-- R2/E: после переподключения физические положения забыты
---------------------------------------------------------------------------
test("R2/E: первое положение ручки после переподключения требует нового подхвата", function()
  local st = setup({ tracks = 4, cfg = "return { send_all_note = nil }" })
  st.cc(BOT[1], 30); st.run(0.3)
  check(st.tracks[1].D_PAN == 0, "до отключения pan уехал")
  unplug(st); replug(st)
  st.cc(BOT[1], 110); st.run(0.3)
  check(st.tracks[1].D_PAN == 0, "старое физическое положение пересекло и подхватило")
  st.cc(BOT[1], 40); st.run(0.3)
  check(st.tracks[1].D_PAN ~= 0, "свежая позиция не подхватывается")
  no_errors(st)
end)

test("R2/E: потеря только выхода физические положения не сбрасывает", function()
  local st = setup({ tracks = 4, cfg = "return { send_all_note = nil }" })
  st.cc(BOT[1], 64); st.run(0.06)                     -- подхват панорамы
  st.out_names = { "Other" }
  st.run(1.4)
  st.cc(BOT[1], 20); st.run(0.21)                   -- K1 п.5
  check(st.tracks[1].D_PAN < 0, "после потери выхода ручка перестала писать")
  st.out_names = { "Other", "MIDI Mix" }
  st.run(1.4)
  no_errors(st)
end)

test("R2/E: смена банка физические положения не сбрасывает", function()
  local st = setup({ tracks = 12, cfg = "return { send_all_note = nil }" })
  st.cc(BOT[1], 64); st.run(0.06)                     -- подхват
  press(st, BR); st.run(0.3)                          -- банк на T9..T16
  st.cc(BOT[1], 60); st.run(0.21)                     -- K1 п.5: пересечение свежего положения T9
  check(st.tracks[9].D_PAN ~= 0, "после смены банка нужен новый подхват (физ. положение потеряно)")
  no_errors(st)
end)

test("R2/E: перемещение входа на другой индекс сбрасывает физические положения", function()
  local st = setup({ tracks = 4, cfg = "return { send_all_note = nil }" })
  st.cc(BOT[1], 30); st.run(0.3)
  st.in_names = { "MIDI Mix", "MIDI Mix" }            -- тот же вход, другой индекс
  st.run(1.4)
  st.cc(BOT[1], 110); st.run(0.3)
  check(st.tracks[1].D_PAN == 0, "старое физическое положение пережило смену индекса")
  no_errors(st)
end)

---------------------------------------------------------------------------
-- R3: голова расщеплённого дампа (1–2 CC) не доходит до живого пути
---------------------------------------------------------------------------
local HEADV = { fader = 82, top = 82, mid = 125, bot = 66, master = 82 }
local function rot_order(first)
  local out = {}
  for j = 0, 32 do out[#out + 1] = KIT_IDS[(first - 1 + j) % 33 + 1] end
  return out
end
local function mix_writes(st, from) return #st.writes - from end
local function ticks_until(st, limit, done)
  for i = 1, limit do
    st.tick(0.03)
    if done() then return i end
  end
  return limit + 1
end
local function mixer_setup()
  return setup({ tracks = 12, cfg = "return { send_all_note = nil, highlight = 'none' }", before = function(s)
    for i = 1, 8 do
      s.tracks[i].I_PANMODE = 5
      s.add_send(s.tracks[i], s.tracks[9], 1)
    end
  end })
end
local function head_kind(cc)
  if cc == 62 then return "master" end
  for _, row in ipairs({ TOP, MID, BOT }) do
    for _, x in ipairs(row) do if x == cc then return row == TOP and "top" or row == MID and "mid" or "bot" end end
  end
  return "fader"
end
-- первый отчёт о записи с момента from, в формате рецензента
local function first_write(st, from)
  for i = from + 1, #st.writes do
    local w = st.writes[i]
    return string.format("%s %s=%s", w.fn, tostring(w.k), tostring(w.v))
  end
  return "none"
end
local function dump_split(st, order, head, gaps)
  -- head = 0: весь дамп одним тиком; gaps: пустых тиков между головой и остальным
  for i, cc in ipairs(order) do
    st.cc(cc, i <= head and HEADV[head_kind(cc)] or 30)
    if i == head then
      st.tick(0.03)
      for _ = 1, (gaps or 0) do st.tick(0.03) end
    end
  end
  st.tick(0.03)
end
local function assert_clean_dump(st, w0, tag)
  local a1, a9 = st.tracks[1], st.tracks[9]
  local bad = {}
  if mix_writes(st, w0) ~= 0 then bad[#bad + 1] = ("writes=%d first: %s"):format(mix_writes(st, w0), first_write(st, w0)) end
  if not near(a1.sends[1].D_VOL, 1) then bad[#bad + 1] = ("CSurf_OnSendVolumeChange send1=%s"):format(tostring(a1.sends[1].D_VOL)) end
  if not near(a1.D_WIDTH, 1) then bad[#bad + 1] = ("CSurf_OnWidthChange width=%s"):format(tostring(a1.D_WIDTH)) end
  if not near(a1.D_PAN, 0) then bad[#bad + 1] = ("CSurf_OnPanChange pan=%s"):format(tostring(a1.D_PAN)) end
  if not near(a1.D_VOL, 1) then bad[#bad + 1] = ("CSurf_OnVolumeChange vol=%s"):format(tostring(a1.D_VOL)) end
  if not near(st.master.D_VOL, 1) then bad[#bad + 1] = ("CSurf_OnVolumeChange master=%s"):format(tostring(st.master.D_VOL)) end
  check(#bad == 0, tag .. " | " .. table.concat(bad, "; "))
end

-- D1: голова из 1 и 2 CC во всех 33 поворотах
for _, head in ipairs({ 1, 2 }) do
  for first = 1, 33 do
    test("R3/D1: head-" .. head .. " поворот " .. first, function()
      local st = mixer_setup()
      local w0 = #st.writes
      dump_split(st, rot_order(first), head, 0)
      st.run(0.2)
      assert_clean_dump(st, w0, "first CC " .. rot_order(first)[1])
      no_errors(st)
    end)
  end
end
-- D1: исходный порядок, разрез 1 и 2
for _, head in ipairs({ 1, 2 }) do
  test("R3/D1: исходный порядок head-" .. head, function()
    local st = mixer_setup()
    local w0 = #st.writes
    dump_split(st, KIT_IDS, head, 0)
    st.run(0.2)
    assert_clean_dump(st, w0, "first CC " .. KIT_IDS[1])
    no_errors(st)
  end)
end
-- D1: head-0 и head-3 остаются зелёными во всех поворотах
for _, head in ipairs({ 0, 3 }) do
  for first = 1, 33 do
    test("R3/D1: head-" .. head .. " поворот " .. first, function()
      local st = mixer_setup()
      local w0 = #st.writes
      dump_split(st, rot_order(first), head, 0)
      st.run(0.2)
      assert_clean_dump(st, w0, "head-" .. head)
      no_errors(st)
    end)
  end
end

-- D1: первая позиция, выбранный фейдер с другим значением, пересечение порога
test("R3/D1: первая позиция фейдера не пишется", function()
  local st = mixer_setup()
  local w0 = #st.writes
  st.cc(FADER[1], HEADV.fader); st.tick(0.03)
  for _, cc in ipairs(KIT_IDS) do if cc ~= FADER[1] then st.cc(cc, 30) end end
  st.tick(0.03)
  st.run(0.2)
  check(near(st.tracks[1].D_VOL, 1), ("first CC %d | CSurf_OnVolumeChange vol=%s, writes=%d"):format(FADER[1], tostring(st.tracks[1].D_VOL), mix_writes(st, w0)))
  no_errors(st)
end)
test("R3/D1: выбранный фейдер с другим значением не пишется", function()
  local st = mixer_setup()
  local zero = math.floor(step_for_gain(1))
  st.cc(FADER[1], zero + 1); st.run(0.21)            -- K1 п.8: подхват на zero+1 применяется к окну
  local picked = st.tracks[1].D_VOL
  local w0 = #st.writes
  st.cc(FADER[1], HEADV.fader); st.tick(0.03)
  for _, cc in ipairs(KIT_IDS) do if cc ~= FADER[1] then st.cc(cc, 30) end end
  st.tick(0.03)
  st.run(0.2)
  check(near(st.tracks[1].D_VOL, picked, 1e-6), ("first CC %d | CSurf_OnVolumeChange vol=%s, writes=%d"):format(FADER[1], tostring(st.tracks[1].D_VOL), mix_writes(st, w0)))
  check(mix_writes(st, w0) == 0, "выбранный фейдер писался (" .. mix_writes(st, w0) .. ")")
  no_errors(st)
end)
test("R3/D1: пересечение порога в голове не пишется", function()
  local st = mixer_setup()
  st.cc(BOT[1], 30); st.run(0.06)                    -- не подхвачено, физ. 30
  local w0 = #st.writes
  st.cc(BOT[1], 110); st.tick(0.03)
  for _, cc in ipairs(KIT_IDS) do if cc ~= BOT[1] then st.cc(cc, 30) end end
  st.tick(0.03)
  st.run(0.2)
  check(near(st.tracks[1].D_PAN, 0), ("first CC %d | CSurf_OnPanChange pan=%s, writes=%d"):format(BOT[1], tostring(st.tracks[1].D_PAN), mix_writes(st, w0)))
  no_errors(st)
end)

-- D1: FX-параметр и Learn в инструменте
test("R3/D1: голова дампа в инструменте не пишет параметр и не трогает привязки", function()
  local st = setup({ tracks = 4, cfg = "return { send_all_note = nil }", before = function(s) bind24(s, 2) end })
  b_dump_tick(st); st.run(0.9)                       -- режим инструмент
  st.gui_set = { ["Learn mode (turn a knob, then touch a parameter)##learn"] = true }
  st.run(0.1); st.gui_set = nil; st.run(0.1)
  local w0 = #st.writes
  st.cc(TOP[1], 66); st.tick(0.03)                   -- голова 66: подхват у параметра 0.5 (64 = прежняя позиция, правило равенства пропустило бы)
  for _, cc in ipairs(KIT_IDS) do if cc ~= TOP[1] then st.cc(cc, 30) end end
  st.tick(0.03)
  st.run(0.3)
  check(fxwrites(st) == 0, ("first CC %d | TrackFX_SetParamNormalized p=%s, writes=%d"):format(TOP[1], tostring(st.tracks[2].fxlist[1].params[1].val), mix_writes(st, w0)))
  check(st.projext["MidiMixLua/bind_top1"] ~= nil, "голова сняла привязку")
  no_errors(st)
end)

-- D2: Solo-пауза: голова, пустой тик, остальное
for first = 1, 32 do
  test("R3/D2: Solo gap поворот " .. first, function()
    local st = setup({ tracks = 4, cfg = "return { send_all_note = nil }", before = function(s) bind24(s, 2) end })
    b_dump_tick(st); st.run(0.9)                     -- режим инструмент
    st.note_on(SOLO); st.tick(0.03)
    local w0 = #st.writes
    dump_split(st, rot_order(first), 1, 1)
    st.note_off(SOLO); st.run(0.65)
    local n, starts = bind_stats(st)
    check(n == 24, ("first CC %d | binds=%d/24, sew=%d"):format(rot_order(first)[1], n, se_writes(st, w0)))
    check(starts == 1, "GoStart " .. starts)
    check(se_writes(st, w0) == 0, "SetProjExtState во время паузы (" .. se_writes(st, w0) .. ")")
    check(fxwrites(st) == 0, "писались параметры")
    no_errors(st)
  end)
end
for _, gaps in ipairs({ 2, 3, 4 }) do
  test("R3/D2: Solo gap " .. gaps .. " пустых тика", function()
    local st = setup({ tracks = 4, cfg = "return { send_all_note = nil }", before = function(s) bind24(s, 2) end })
    b_dump_tick(st); st.run(0.9)
    st.note_on(SOLO); st.tick(0.03)
    local w0 = #st.writes
    dump_split(st, rot_order(1), 1, gaps)
    st.note_off(SOLO); st.run(0.65)
    local n, starts = bind_stats(st)
    check(n == 24, ("binds=%d/24, sew=%d"):format(n, se_writes(st, w0)))
    check(starts == 1, "GoStart " .. starts)
    check(se_writes(st, w0) == 0, "SetProjExtState во время паузы")
    no_errors(st)
  end)
end

for _, n in ipairs({ 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32 }) do
  test("R3/D2: Solo gap, голова из N CC (N=" .. n .. ")", function()
    local st = setup({ tracks = 4, cfg = "return { send_all_note = nil }", before = function(s) bind24(s, 2) end })
    b_dump_tick(st); st.run(0.9)                     -- режим инструмент
    st.note_on(SOLO); st.tick(0.03)
    local w0 = #st.writes
    dump_split(st, KIT_IDS, n, 1)
    st.note_off(SOLO); st.run(0.65)
    local bn, starts = bind_stats(st)
    check(bn == 24, ("head=%d | binds=%d/24, sew=%d"):format(n, bn, se_writes(st, w0)))
    check(starts == 1, ("head=%d | GoStart %d"):format(n, starts))
    check(se_writes(st, w0) == 0, ("head=%d | SetProjExtState %d"):format(n, se_writes(st, w0)))
    check(fxwrites(st) == 0, ("head=%d | писались параметры %d"):format(n, fxwrites(st)))
    no_errors(st)
  end)
end

-- D2: Stereo Pan: голова MID в микшере
for _, allow in ipairs({ true, false }) do
  test("R3/D2: Stereo Pan head, allow=" .. tostring(allow), function()
    local st = setup({ tracks = 4, cfg = "return { send_all_note = nil, allow_panmode_change = " .. tostring(allow) .. " }" })
    st.note_on(SOLO); st.tick(0.03)
    local w0 = #st.writes
    st.cc(MID[1], 100); st.tick(0.03)
    st.tick(0.03)                                     -- пустой тик
    for _, cc in ipairs(KIT_IDS) do if cc ~= MID[1] then st.cc(cc, 30) end end
    st.tick(0.03)
    st.note_off(SOLO); st.run(0.65)
    check(st.tracks[1].I_PANMODE == 0, ("first CC %d | SetMediaTrackInfo_Value I_PANMODE=%d, writes=%d"):format(MID[1], st.tracks[1].I_PANMODE, mix_writes(st, w0)))
    local panw = 0
    for i = w0 + 1, #st.writes do if st.writes[i].k == "I_PANMODE" then panw = panw + 1 end end
    check(panw == 0, "записей I_PANMODE: " .. panw)
    no_errors(st)
  end)
end

-- D2: реальный поворот с Solo: подтверждение и одиночное сообщение
test("R3/D2: реальный поворот с Solo снимает ровно одну привязку одной записью", function()
  local st = setup({ tracks = 4, cfg = "return { send_all_note = nil }", before = function(s) bind24(s, 2) end })
  b_dump_tick(st); st.run(0.9)
  st.note_on(SOLO); st.run(0.06)
  local w0 = #st.writes
  st.cc(TOP[1], 45); st.tick(0.03)
  st.cc(TOP[1], 47); st.tick(0.03)
  check(st.projext["MidiMixLua/bind_top1"] == nil, "привязка top1 не снята")
  check(st.projext["MidiMixLua/bind_top2"] ~= nil, "привязка top2 задета")
  check(se_writes(st, w0) == 1, "SetProjExtState " .. se_writes(st, w0) .. " раз(а)")
  no_errors(st)
end)
test("R3/D2: одиночное сообщение с Solo снимает привязку не позже 7 тика", function()
  local st = setup({ tracks = 4, cfg = "return { send_all_note = nil }", before = function(s) bind24(s, 2) end })
  b_dump_tick(st); st.run(0.9)
  st.note_on(SOLO); st.run(0.06)
  local w0 = #st.writes
  st.cc(TOP[1], 45)
  local at = ticks_until(st, 10, function() return st.projext["MidiMixLua/bind_top1"] == nil end)
  check(st.projext["MidiMixLua/bind_top1"] == nil, "привязка не снята за 10 тиков")
  check(at <= 7, "снятие на тике " .. at .. " (ожидается 7)")
  check(se_writes(st, w0) == 1, "SetProjExtState " .. se_writes(st, w0) .. " раз(а)")
  no_errors(st)
end)

test("R3/D2: утечка: Solo отпущено в пустом тике, потом ещё пустой тик, потом rest", function()
  local st = setup({ tracks = 4, cfg = "return { send_all_note = nil }", before = function(s) bind24(s, 2) end })
  b_dump_tick(st); st.run(0.9)                       -- режим инструмент
  st.note_on(SOLO); st.tick(0.03)
  local w0 = #st.writes
  st.cc(TOP[1], 30); st.tick(0.03)                   -- голова
  st.note_off(SOLO); st.tick(0.03)                   -- отпускание в тике без CC
  st.tick(0.03)                                      -- ещё один пустой тик
  for _, cc in ipairs(KIT_IDS) do if cc ~= TOP[1] then st.cc(cc, 30) end end
  st.tick(0.03)                                      -- rest
  st.run(0.65)
  local bn, starts = bind_stats(st)
  check(bn == 24, ("binds=%d/24, sew=%d"):format(bn, se_writes(st, w0)))
  check(starts == 1, "GoStart " .. starts)
  check(se_writes(st, w0) == 0, "SetProjExtState " .. se_writes(st, w0))
  no_errors(st)
end)

test("R3/D2: утечка Stereo Pan: Solo отпущено в пустом тике до rest", function()
  for _, allow in ipairs({ true, false }) do
    local st = setup({ tracks = 4, cfg = "return { send_all_note = nil, allow_panmode_change = " .. tostring(allow) .. " }" })
    st.note_on(SOLO); st.tick(0.03)
    st.cc(MID[1], 100); st.tick(0.03)                -- голова
    st.note_off(SOLO); st.tick(0.03)                 -- отпускание в тике без CC
    for _, cc in ipairs(KIT_IDS) do if cc ~= MID[1] then st.cc(cc, 30) end end
    st.tick(0.03)                                    -- rest
    st.run(0.65)
    check(st.tracks[1].I_PANMODE == 0, "allow=" .. tostring(allow) .. ": I_PANMODE=" .. tostring(st.tracks[1].I_PANMODE))
    no_errors(st)
  end
end)

-- L: таблица задержек
test("R3/L: задержки по таблице", function()
  -- 1: одиночный CC — тик 2
  local st = mixer_setup()
  st.cc(FADER[1], 80)
  local at = ticks_until(st, 10, function() return st.tracks[1].D_VOL ~= 1 end)
  check(at >= 6 and at <= 7, "одиночный CC применён на тике " .. at .. " (K1 п.5: ожидается 6-7)")
  -- 2: пара ОДНОГО и того же CC в одном тике (repeated_cc -> live) — тик 1
  local st2 = mixer_setup()
  st2.cc(FADER[1], 80); st2.cc(FADER[1], 81)
  local at2 = ticks_until(st2, 6, function() return st2.tracks[1].D_VOL ~= 1 end)
  check(at2 == 1, "пара одного CC применена на тике " .. at2 .. " (ожидается 1)")
  -- 2b: пара разных CC — голова, lead — тик 2
  local st2b = mixer_setup()
  st2b.cc(FADER[1], 80); st2b.cc(FADER[2], 80)
  local at2b = ticks_until(st2b, 10, function() return st2b.tracks[1].D_VOL ~= 1 end)
  check(at2b >= 6 and at2b <= 7, "пара разных CC (голова-2, микшер) применена на тике " .. at2b .. " (K1 п.5: 6-7)")
  -- 3: продолжение в следующем тике — тик 2
  local st3 = mixer_setup()
  st3.cc(FADER[1], 80); st3.tick(0.03)
  st3.cc(FADER[1], 83); st3.tick(0.03)                 -- продолжение: предыдущий применяется здесь
  local at3 = ticks_until(st3, 6, function() return st3.tracks[1].D_VOL ~= 1 end)
  check(at3 <= 2, "продолжение применено на тике " .. at3 .. " (K1 п.7: ожидается 2)")
  -- 4: структурный одиночный CC (Solo + ручка в инструменте) — тик 7
  local st4 = setup({ tracks = 4, cfg = "return { send_all_note = nil }", before = function(s) bind24(s, 2) end })
  b_dump_tick(st4); st4.run(0.9)
  st4.note_on(SOLO); st4.run(0.06)
  st4.cc(TOP[1], 45)
  local at4 = ticks_until(st4, 12, function() return st4.projext["MidiMixLua/bind_top1"] == nil end)
  check(at4 <= 7, "структурный CC снят на тике " .. at4 .. " (ожидается 7)")
  -- 5: структурный с продолжением — тик 2
  local st5 = setup({ tracks = 4, cfg = "return { send_all_note = nil }", before = function(s) bind24(s, 2) end })
  b_dump_tick(st5); st5.run(0.9)
  st5.note_on(SOLO); st5.run(0.06)
  st5.cc(TOP[1], 45); st5.tick(0.03)
  st5.cc(TOP[1], 47); st5.tick(0.03)                 -- продолжение
  local at5 = ticks_until(st5, 6, function() return st5.projext["MidiMixLua/bind_top1"] == nil end)
  check(at5 <= 2, "структурный с продолжением снят на тике " .. at5 .. " (ожидается 2)")
  -- 6: поток из 10 одиночных сообщений успевает целиком
  local st6 = mixer_setup()
  for i = 1, 10 do
    st6.cc(FADER[1], 78 + i * 3)
    st6.tick(0.03)
  end
  st6.run(0.3)
  local expect = 10 ^ (12 / 20) * (math.min(127, 78 + 30) / 127) ^ 3   -- аналитическая кривая макета
  check(near(st6.tracks[1].D_VOL, expect, 1e-3), "поток не до конца применён")
  no_errors(st); no_errors(st2); no_errors(st3); no_errors(st4); no_errors(st5); no_errors(st6)
end)

-- I: взаимодействия
test("R3/I: смена вкладки во время lead ничего не применяет", function()
  local st = mixer_setup()
  local st2 = setup({ tracks = 10, validate_ptr = true, cfg = "return { send_all_note = nil }" })
  st2.cc(FADER[1], 82); st2.tick(0.03)
  st2.switch_project("projB")
  for i = 1, 10 do st2.add_track("B" .. i) end
  st2.run(0.3)
  local B = st2.tracks
  check(near(B[1].D_VOL, 1), "lead применился в новой вкладке")
  no_errors(st2)
end)
test("R3/I: пауза во время lead: ничего не применяется", function()
  local st = mixer_setup()
  st.cc(FADER[1], 82); st.tick(0.03)
  send_dump(st); st.run(0.2); send_dump(st); st.run(0.8)   -- пауза двойным дампом
  st.run(0.3)
  check(near(st.tracks[1].D_VOL, 1), "lead применился на паузе")
  no_errors(st)
end)
test("R3/I: путь с send_all_note: одиночный CC в свой тик", function()
  local st = setup({ tracks = 4, cfg = "return { send_all_note = 28 }" })
  st.cc(FADER[1], 80); st.tick(0.03)
  check(st.tracks[1].D_VOL ~= 1, "CC не применён в свой тик при send_all_note")
  no_errors(st)
end)
test("R3/I: ручка сразу после дампа — тик 2", function()
  local st = mixer_setup()
  b_dump_tick(st); st.tick(0.03)                     -- дамп обработан
  st.cc(FADER[1], 100); st.tick(0.03)
  st.run(0.2)
  check(st.tracks[1].D_VOL > 1, "ручка после дампа не сработала")
  no_errors(st)
end)
test("R3/I: второй дамп с 1-CC головой в окне хвоста не пишется", function()
  local st = mixer_setup()
  b_dump_tick(st); st.tick(0.03)                     -- дамп обработан: хвост
  local w0 = #st.writes
  st.cc(KIT_IDS[1], 82); st.tick(0.03)               -- 1-CC голова: lead внутри хвоста
  for _, cc in ipairs(KIT_IDS) do if cc ~= KIT_IDS[1] then st.cc(cc, 30) end end
  st.tick(0.03)                                      -- rest: дамп распознан
  st.run(0.2)
  assert_clean_dump(st, w0, "второй дамп с головой")
  no_errors(st)
end)
test("R3/I: мастер CC 62 и Bank Right + нижняя ручка", function()
  local st = mixer_setup()
  st.cc(62, 82); st.tick(0.03)
  for _, cc in ipairs(KIT_IDS) do st.cc(cc, 30) end
  st.tick(0.03)
  st.run(0.2)
  check(near(st.master.D_VOL, 1), "голова мастера применилась")
  st.note_on(BR); st.run(0.06)
  st.cc(BOT[1], 82); st.tick(0.03)
  for _, cc in ipairs(KIT_IDS) do if cc ~= BOT[1] then st.cc(cc, 30) end end
  st.tick(0.03)
  st.run(0.2)
  check(near(st.master.D_PAN or 0, 0), "голова pan мастера применилась")
  st.note_off(BR); st.run(0.1)
  no_errors(st)
end)

---------------------------------------------------------------------------
-- R4: lead-конвейер (одноопросная задержка), подтверждённое движение, быстрый класс
---------------------------------------------------------------------------
local function gap_setup()
  return setup({ tracks = 10, validate_ptr = true, cfg = "return { send_all_note = nil, highlight = 'none' }",
    before = function(s)
      s.add_send(s.tracks[1], s.tracks[9], 1)
      s.tracks[1].fxlist = { { name = "Plugin", guid = "{F1}", params = { { name = "Param", val = 0.5 } } } }
      s.projext["MidiMixLua/bind_top1"] = s.tracks[1].guid .. "|{F1}|0"
    end })
end
local function writes_per_poll(st, n)
  local counts = {}
  for i = 1, n + 7 do
    local w = #st.writes
    if i <= n then st.cc(19, 78 + 3 * i) end
    st.tick(0.03)
    counts[i] = mix_writes(st, w)
  end
  return counts
end

-- R4/G: шесть случаев кита (gap 0–1, split 1–3)
for _, gap in ipairs({ 0, 1 }) do
  for split = 1, 3 do
    test("R4/G: gap " .. gap .. " split " .. split, function()
      local st = gap_setup()
      local w0 = #st.writes
      for i, cc in ipairs(KIT_IDS) do
        st.cc(cc, cc == 16 and 82 or 30)
        if i == split then
          st.tick(0.03)
          for _ = 1, gap do st.tick(0.03) end
        end
      end
      local early = mix_writes(st, w0)
      st.tick(0.03)
      st.run(0.66)
      check(early == 0, ("early=%d send=%s"):format(early, tostring(st.tracks[1].sends[1].D_VOL)))
      check(mix_writes(st, w0) == 0, "writes=" .. mix_writes(st, w0))
      check(near(st.tracks[1].sends[1].D_VOL, 1), "send gain=" .. tostring(st.tracks[1].sends[1].D_VOL))
      press(st, 1); st.tick(0.03); st.note_off(1); st.tick(0.03)
      check(st.tracks[1].fxlist[1].window == true, "Instrument не включился")
      no_errors(st)
    end)
  end
end

-- R4/G: пустые тики 2–4, повороты, голова 2 CC, фейдер/мастер — через mixer_setup
for first = 1, 33 do
  test("R4/G: head-1 gap-1 поворот " .. first, function()
    local st = mixer_setup()
    local w0 = #st.writes
    dump_split(st, rot_order(first), 1, 1)
    st.run(0.3)
    assert_clean_dump(st, w0, "head-1 gap-1")
    no_errors(st)
  end)
end
for _, gap in ipairs({ 2, 3, 4 }) do
  for _, first in ipairs({ 1, 17, 33 }) do
    test("R4/G: head-1 gap-" .. gap .. " поворот " .. first, function()
      local st = mixer_setup()
      local w0 = #st.writes
      dump_split(st, rot_order(first), 1, gap)
      st.run(0.3)
      assert_clean_dump(st, w0, "gap-" .. gap)
      no_errors(st)
    end)
  end
end
for _, first in ipairs({ 1, 17, 33 }) do
  test("R4/G: head-2 gap-1 поворот " .. first, function()
    local st = mixer_setup()
    local w0 = #st.writes
    dump_split(st, rot_order(first), 2, 1)
    st.run(0.3)
    assert_clean_dump(st, w0, "head-2 gap-1")
    no_errors(st)
  end)
end
test("R4/G: фейдер-голова с пустым тиком не пишется", function()
  local st = mixer_setup()
  local w0 = #st.writes
  local order = { FADER[1] }
  for _, cc in ipairs(KIT_IDS) do if cc ~= FADER[1] then order[#order + 1] = cc end end
  dump_split(st, order, 1, 1)
  st.run(0.3)
  assert_clean_dump(st, w0, "фейдер-голова gap-1")
  no_errors(st)
end)
test("R4/G: голова мастера с пустым тиком не пишется", function()
  local st = mixer_setup()
  local w0 = #st.writes
  local order = { 62 }
  for _, cc in ipairs(KIT_IDS) do if cc ~= 62 then order[#order + 1] = cc end end
  dump_split(st, order, 1, 1)
  st.run(0.3)
  assert_clean_dump(st, w0, "мастер-голова gap-1")
  no_errors(st)
end)
test("R4/G: фейдер-голова в инструменте с пустым тиком не пишется", function()
  local st = setup({ tracks = 4, cfg = "return { send_all_note = nil, highlight = 'none' }", before = function(s) bind24(s, 2) end })
  b_dump_tick(st); st.run(0.9)                       -- режим инструмент
  local w0 = #st.writes
  local order = { FADER[1] }
  for _, cc in ipairs(KIT_IDS) do if cc ~= FADER[1] then order[#order + 1] = cc end end
  dump_split(st, order, 1, 1)
  st.run(0.3)
  check(fxwrites(st) == 0, "инструмент: голова-фейдер писала параметр")
  check(mix_writes(st, w0) == 0, "инструмент: голова-фейдер писала громкость (" .. mix_writes(st, w0) .. ")")
  check(near(st.tracks[1].D_VOL, 1), "инструмент: голова-фейдер сдвинулась (" .. tostring(st.tracks[1].D_VOL) .. ")")
  check(st.projext["MidiMixLua/bind_top1"] ~= nil, "привязка снята")
  no_errors(st)
end)

-- R4/S: поток — ровно одна запись за опрос
local function check_stream(name, st, n, total_polls)
  local c = writes_per_poll(st, n)
  check(c[1] == 0, name .. ": опрос 1 написал (" .. tostring(c[1]) .. ")")
  for i = 2, n + 1 do check(c[i] == 1, name .. ": опрос " .. i .. " записал " .. tostring(c[i])) end
  for i = n + 2, total_polls do check(c[i] == 0, name .. ": опрос " .. i .. " записал " .. tostring(c[i])) end
end
test("R4/S: поток микшера n=10", function()
  local st = mixer_setup()
  check_stream("mixer n=10", st, 10, 17)
  no_errors(st)
end)
test("R4/S: поток микшера n=3", function()
  local st = mixer_setup()
  check_stream("mixer n=3", st, 3, 10)
  no_errors(st)
end)
test("R4/S: одиночный микшерный CC: запись на опросе 6–7", function()
  local st = mixer_setup()
  local c = writes_per_poll(st, 1)
  local total, at = 0, 0
  for i, v in ipairs(c) do total = total + v; if v == 1 then at = i end end
  check(total == 1, "записей " .. total)
  check(at >= 6 and at <= 7, "запись на опросе " .. at .. " (ожидается 6–7)")
  no_errors(st)
end)
test("R4/S: поток ручки в инструменте", function()
  local st = gap_setup()
  b_dump_tick(st); st.run(0.9)                       -- режим инструмент
  local counts = {}
  for i = 1, 17 do
    local w = fxwrites(st)
    if i <= 10 then st.cc(TOP[1], i % 2 == 1 and 63 or 69) end   -- значения, пересекающие 0.5 каждый раз
    st.tick(0.03)
    counts[i] = fxwrites(st) - w
  end
  check(counts[1] == 0, "инстр: опрос 1 написал (" .. counts[1] .. ")")
  for i = 2, 11 do check(counts[i] == 1, "инстр: опрос " .. i .. " записал " .. counts[i]) end
  for i = 12, 17 do check(counts[i] == 0, "инстр: опрос " .. i .. " записал " .. counts[i]) end
  no_errors(st)
end)

-- R4/L: задержки
test("R4/L: задержки по классам", function()
  -- микшерный одиночный CC: опрос 6–7
  local st = mixer_setup()
  st.cc(FADER[1], 80)
  local at = ticks_until(st, 10, function() return st.tracks[1].D_VOL ~= 1 end)
  check(at >= 6 and at <= 7, "микшер: запись на тике " .. at .. " (ожидается 6–7)")
  -- ручка в инструменте: тик 6–7 (быстрого класса больше нет — K1 п.9)
  local st2 = gap_setup()
  b_dump_tick(st2); st2.run(0.9)
  st2.cc(TOP[1], 63)                                 -- 63 подхватывается у параметра 0.5 (64 = физ. после дампа)
  local at2 = ticks_until(st2, 10, function() return st2.tracks[1].fxlist[1].params[1].val ~= 0.5 end)
  check(at2 >= 6 and at2 <= 7, "инструмент-ручка: запись на тике " .. at2 .. " (K1 п.9: ожидается 6-7)")
  -- пара одного CC в одном тике: тик 1
  local st3 = mixer_setup()
  st3.cc(FADER[1], 80); st3.cc(FADER[1], 81)
  local at3 = ticks_until(st3, 6, function() return st3.tracks[1].D_VOL ~= 1 end)
  check(at3 == 1, "пара одного CC: запись на тике " .. at3 .. " (ожидается 1)")
  -- движущийся одиночный CC (подтверждённый): тик 2 после своего опроса
  local st4 = mixer_setup()
  st4.cc(FADER[1], 80); st4.tick(0.03)
  st4.tick(0.03)                                     -- пустой: держится (не подтверждён)
  st4.cc(FADER[1], 83); st4.tick(0.03)               -- продолжение: предыдущий применён, новый подтверждён
  local c4 = {}
  for i = 1, 6 do
    local w = #st4.writes
    st4.tick(0.03)
    c4[i] = mix_writes(st4, w)
  end
  check(c4[1] == 1, "подтверждённый применён через опрос после своего (" .. tostring(c4[1]) .. ")")
  no_errors(st); no_errors(st2); no_errors(st3); no_errors(st4)
end)

-- R4/E: крайние случаи
test("R4/E: голова дампа на движущемся CC с тем же значением не пишется", function()
  local st = mixer_setup()
  for i = 1, 4 do st.cc(FADER[1], 78 + 3 * i); st.tick(0.03) end   -- CC 19 движется
  st.cc(FADER[1], 78 + 12); st.tick(0.03)            -- голова с тем же значением
  local w_head = #st.writes
  st.tick(0.03)                                      -- пустой тик (подтверждён — но значение то же)
  check(mix_writes(st, w_head) == 0, ("голова с тем же значением писала (%d)"):format(mix_writes(st, w_head)))
  for _, cc in ipairs(KIT_IDS) do if cc ~= FADER[1] then st.cc(cc, 30) end end
  st.tick(0.03)
  st.run(0.3)
  check(near(st.tracks[1].D_VOL, 10 ^ (12 / 20) * ((78 + 12) / 127) ^ 3, 1e-3),
    "значение изменилось: " .. tostring(st.tracks[1].D_VOL))
  no_errors(st)
end)
test("R4/E: тело дампа с повтором номера головы — не продолжение", function()
  local st = mixer_setup()
  local w0 = #st.writes
  st.cc(62, 82); st.tick(0.03)                       -- голова мастера
  for _, cc in ipairs(KIT_IDS) do st.cc(cc, 30) end  -- тело содержит 62 снова
  st.tick(0.03)
  st.run(0.3)
  assert_clean_dump(st, w0, "повтор головы в теле")
  no_errors(st)
end)
test("R4/I: >=3 новых CC в тике после lead-продолжения — дамп распознан", function()
  local st = mixer_setup()
  st.cc(FADER[1], 80); st.tick(0.03)
  st.cc(FADER[1], 83); st.tick(0.03)                 -- продолжение: lead подтверждён, [80] применён
  local v0 = st.tracks[1].D_VOL
  local w0 = #st.writes
  for _, cc in ipairs(KIT_IDS) do st.cc(cc, 30) end  -- дамп (тело)
  st.tick(0.03)
  st.run(0.3)
  check(mix_writes(st, w0) == 0, "дамп после lead-продолжения писал (" .. mix_writes(st, w0) .. ")")
  check(near(st.tracks[1].D_VOL, v0, 1e-6), "значение изменилось после lead-продолжения")
  no_errors(st)
end)

---------------------------------------------------------------------------
-- R5: голова дампа в инструменте не пишет FX до классификации
-- (test_midimix_fx_gap.lua: Send All Instrument -> Mixer). Неподтверждённая голова из 1–2 CC
-- ждёт классификации либо окна в любом режиме: быстрого класса больше нет (K1 п.9).
---------------------------------------------------------------------------
local function fx_gap_setup()                  -- 24 привязанные ручки на дорожке 1
  return setup({ tracks = 10, validate_ptr = true, cfg = "return { send_all_note = nil, highlight = 'none' }",
    before = function(s) bind24(s, 1) end })
end
-- инструментальный режим: дамп 33 CC со значением 30 (как в ките), затем ожидание переключения
local function to_instrument(st)
  for _, cc in ipairs(KIT_IDS) do st.cc(cc, 30) end
  st.tick(0.03); st.run(0.66)
end

-- R5/G: 12 случаев кита (CC16 = 30/82, gap 0–1, split 1–3)
test("R5/G: 12 случаев кита fx_gap", function()
  for _, v in ipairs({ 30, 82 }) do
    for gap = 0, 1 do
      for split = 1, 3 do
        local st = gap_setup()
        to_instrument(st)
        local tag = ("CC16=%d gap=%d split=%d+%d"):format(v, gap, split, 33 - split)
        press(st, 1)
        check(st.tracks[1].fxlist[1].window == true, tag .. " | Instrument не включился")
        press(st, 1)
        check(st.tracks[1].fxlist[1].params[1].val == 0.5, tag .. " | параметр тронут до дампа")
        local w = #st.writes
        for i, id in ipairs(KIT_IDS) do
          st.cc(id, id == 16 and v or 30)
          if i == split then
            st.tick(0.03)
            for _ = 1, gap do st.tick(0.03) end
          end
        end
        local early = mix_writes(st, w)
        st.tick(0.03); st.run(0.66)
        local fxv = st.tracks[1].fxlist[1].params[1].val
        local writes = mix_writes(st, w)
        press(st, 1)
        check(early == 0, tag .. " | early=" .. early .. ", first: " .. first_write(st, w))
        check(writes == 0, tag .. " | writes=" .. writes)
        check(fxv == 0.5, tag .. " | fx=" .. tostring(fxv))
        check(st.tracks[1].B_MUTE == 1, tag .. " | Mixer=false")
        no_errors(st)
      end
    end
  end
end)

-- R5/G: голова из 1 CC и пустой тик — все 33 поворота (в инструменте все 24 ручки привязаны)
for first = 1, 33 do
  test("R5/G: head-1 gap-1 поворот " .. first .. " (инструмент)", function()
    local st = fx_gap_setup()
    to_instrument(st)
    local w0 = #st.writes
    dump_split(st, rot_order(first), 1, 1)
    st.run(0.3)
    local tag = ("head-1 gap-1 поворот %d"):format(first)
    check(mix_writes(st, w0) == 0, tag .. " | writes=" .. mix_writes(st, w0) .. ", first: " .. first_write(st, w0))
    check(near(st.tracks[1].fxlist[1].params[1].val, 0.5), tag .. " | fx=" .. tostring(st.tracks[1].fxlist[1].params[1].val))
    check(bind_stats(st) == 24, tag .. " | привязок " .. bind_stats(st))
    no_errors(st)
  end)
end
for _, gaps in ipairs({ 2, 3, 4 }) do
  for _, first in ipairs({ 1, 2, 17, 33 }) do
    test("R5/G: head-1 gap-" .. gaps .. " поворот " .. first .. " (инструмент)", function()
      local st = fx_gap_setup()
      to_instrument(st)
      local w0 = #st.writes
      dump_split(st, rot_order(first), 1, gaps)
      st.run(0.3)
      local tag = ("head-1 gap-%d поворот %d"):format(gaps, first)
      check(mix_writes(st, w0) == 0, tag .. " | writes=" .. mix_writes(st, w0) .. ", first: " .. first_write(st, w0))
      check(near(st.tracks[1].fxlist[1].params[1].val, 0.5), tag .. " | fx=" .. tostring(st.tracks[1].fxlist[1].params[1].val))
      no_errors(st)
    end)
  end
end
for _, first in ipairs({ 1, 17, 33 }) do
  test("R5/G: head-2 gap-1 поворот " .. first .. " (инструмент)", function()
    local st = fx_gap_setup()
    to_instrument(st)
    local w0 = #st.writes
    dump_split(st, rot_order(first), 2, 1)
    st.run(0.3)
    local tag = ("head-2 gap-1 поворот %d"):format(first)
    check(mix_writes(st, w0) == 0, tag .. " | writes=" .. mix_writes(st, w0) .. ", first: " .. first_write(st, w0))
    check(near(st.tracks[1].fxlist[1].params[1].val, 0.5), tag .. " | fx=" .. tostring(st.tracks[1].fxlist[1].params[1].val))
    no_errors(st)
  end)
end

-- R5/S: поток в инструменте после пустого тика — одна запись за опрос после подтверждения
test("R5/S: поток ручки в инструменте после пустого тика", function()
  local st = gap_setup()
  to_instrument(st)
  local counts = {}
  for i = 1, 14 do
    local w = fxwrites(st)
    -- значения чередуются 63/69: подряд идущие сообщения не равны (равное значение не пишет)
    if i == 1 or (i >= 3 and i <= 12) then st.cc(TOP[1], i == 1 and 63 or (i % 2 == 1 and 69 or 63)) end
    st.tick(0.03)
    counts[i] = fxwrites(st) - w
  end
  check(counts[1] == 0, "инстр: опрос 1 написал (" .. counts[1] .. ")")
  check(counts[2] == 0, "инстр: пустой опрос 2 написал (" .. counts[2] .. ") — K1 п.9")
  for i = 3, 13 do check(counts[i] == 1, "инстр: опрос " .. i .. " записал " .. counts[i]) end
  check(counts[14] == 0, "инстр: опрос 14 записал " .. counts[14])
  no_errors(st)
end)

-- R5/L: задержки в инструменте (K1 п.9)
test("R5/L: задержки в инструменте", function()
  -- одиночная неподтверждённая ручка: опрос 6–7
  local st = gap_setup()
  to_instrument(st)
  st.cc(TOP[1], 63)                                 -- 63 подхватывается у параметра 0.5
  local at = ticks_until(st, 10, function() return st.tracks[1].fxlist[1].params[1].val ~= 0.5 end)
  check(at >= 6 and at <= 7, "инструмент-ручка: запись на опросе " .. at .. " (K1 п.9: ожидается 6-7)")
  -- голова + пустой опрос + продолжение: ничего до продолжения, затем по одной записи за опрос
  local st2 = gap_setup()
  to_instrument(st2)
  st2.cc(TOP[1], 63); st2.tick(0.03)
  st2.tick(0.03)                                    -- пустой: не применяется
  check(fxwrites(st2) == 0, "неподтверждённая голова записана на пустом опросе (" .. fxwrites(st2) .. ")")
  st2.cc(TOP[1], 69); st2.tick(0.03)                -- продолжение: [63] применён, [69] подтверждён
  check(fxwrites(st2) == 1, "опрос продолжения записал " .. fxwrites(st2))
  st2.tick(0.03)                                    -- [69] применяется
  check(fxwrites(st2) == 2, "опорож после продолжения записал " .. (fxwrites(st2) - 1))
  -- пара одного CC в одном тике: тик 1 (repeated_cc -> живой путь, без изменений)
  local st3 = gap_setup()
  to_instrument(st3)
  st3.cc(TOP[1], 63); st3.cc(TOP[1], 69); st3.tick(0.03)
  check(fxwrites(st3) == 2, "пара одного CC: записей " .. fxwrites(st3) .. " (ожидается 2 на тике 1)")
  no_errors(st); no_errors(st2); no_errors(st3)
end)

print(string.format("\nИтого: %d проверок прошло, %d провалено", passes, fails))

return fails
