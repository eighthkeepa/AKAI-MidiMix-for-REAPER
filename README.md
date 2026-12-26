<p align="center">English | <a href="README.ru.md">Русский</a></p>

<h1 align="center">AKAI MidiMix for REAPER</h1>

<p align="center">
Mix tracks, adjust sends and control plugins from your Akai MIDI Mix.<br>
One Lua script. No ReaLearn or OSC setup required.
</p>

<p align="center">
  <img src="docs/images/mixer-demo.gif" alt="AKAI MidiMix window with moving meters and faders" width="900">
</p>

## Quick start

### Install with ReaPack (recommended)

1. Open **Extensions → ReaPack → Import repositories** in REAPER and paste the URL below.

   ```text
   https://github.com/eighthkeepa/AKAI-MidiMix-for-REAPER/raw/main/index.xml
   ```

2. Open **Extensions → ReaPack → Browse packages**, search for `AKAI MidiMix` and install **AKAI MidiMix for REAPER**.
3. For the mixer window and plugin mapping editor, install [ReaImGui](https://github.com/cfillion/reaimgui) through ReaPack. The controller works without the window.

### Install manually

Open **Options → Show REAPER resource path** and go to `Scripts`. Copy `AKAI MidiMix.lua` and the `midimix/` folder from [MIDI/](MIDI/) into the same directory, or download the ready-made [AKAI-MidiMix-for-REAPER-v0.30.zip](https://github.com/eighthkeepa/AKAI-MidiMix-for-REAPER/releases/download/v0.30/AKAI-MidiMix-for-REAPER-v0.30.zip) and extract the `AKAI MidiMix` folder into `Scripts`. To use the mixer window, install ReaImGui as well.

### Connect and run

1. In **Preferences → Audio → MIDI Devices**, enable the MIDI Mix input and output. The output drives the LEDs. For control only, select **Enable input for control messages**.
2. If a track set to **All MIDI inputs** plays notes when you press a button, select your keyboard as that track’s input.
3. Open **Actions → Show action list**. For a manual install, first choose **New action → Load ReaScript** and select `AKAI MidiMix.lua`. Find `AKAI MidiMix` in the list and run it. You can also add the action to a toolbar.

Try moving a fader slowly. It takes control when it reaches the track’s current level. This is called **soft takeover**. It keeps the volume from jumping when you switch banks or move a fader with the mouse.

> **Buttons or LEDs behaving unexpectedly?** Install and run the separate **AKAI MidiMix probe** package, or load `AKAI MidiMix probe.lua` from `MIDI/`. It lights the LEDs in sequence and shows incoming notes and CC messages. This is useful if you’ve changed the factory mapping. The probe first watches the MIDI ports for 30 seconds (unplug and replug test); the LED test starts after that.

## Mixer controls

By default, the eight channel faders control the first eight tracks visible in REAPER’s mixer. This group is a **bank**. The ninth fader controls the master. You can change the bank size (1–8 tracks) and fader maximum (default +12 dB) in Settings.

| Control | Action |
|---|---|
| Bottom / middle / top knobs | Pan / stereo width / send level |
| Bank Left / Bank Right | Previous / next bank |
| Hold either Bank button for 0.5 seconds, then release | Jump to the first / last bank |
| Solo + Bank Left / Bank Right | Shift the bank by one track |
| Solo + Mute | Toggle solo for that track |
| Tap Solo | Solo the whole bank, or clear solo if all its tracks are soloed |
| Double-tap Solo | Cycle the Rec action and restore the solo states from before the first tap |
| Solo + any Rec | Apply the current Rec action to the whole bank |
| Hold a track’s Rec and tap Send All | Select that track’s next send |
| Hold Bank Right and press Mute or Solo | Toggle master mute or solo |
| Hold Bank Right and turn a bottom knob | Adjust master pan |

**Rec** starts in record-arm mode every time you run the script. Double-tap Solo to cycle through **Rec arm → Send mute → FX bypass**. Send mute toggles the selected send. FX bypass toggles the entire track FX chain. A single Rec press takes effect on release so you can use Rec + Send All without changing the track’s state.

### Stereo width

By default, the middle knobs only work on tracks already in Stereo Pan mode. Other strips show `width n/a`. To change pan modes from the controller, go to **Settings → Knobs and faders** and enable *Allow switching tracks to stereo pan from the device*. The two Stereo Pan shortcuts below change the project.

## Mixer and Instrument shortcuts

Tap **Send All** once to switch modes. Double-tap it to pause or resume the script. With `global_sends = true`, a single tap in Mixer advances the send for the whole bank. Use the mode selector at the top of the window to switch to Instrument.

| Control | Mixer | Instrument |
|---|---|---|
| Mute | Toggle track mute | Open or close the mapped plugin |
| Rec | Run the current Rec action | Select the mapped track and scroll to it |
| Solo + Send All | Clear solo on all tracks | Go to the start of the project |
| Both Bank buttons | Switch the bank to Stereo Pan if allowed | Play / stop |
| Solo + turn a middle knob | Switch one track to Stereo Pan if allowed | Clear that knob’s mapping |

With the factory mapping, Send All sends a burst of CC messages with no release event. The script can detect taps but can’t tell how long you hold the button.

## Map a plugin parameter

In Instrument mode, up to 24 knobs control plugins while the faders still control volume.

1. Switch to **Instrument** at the top of the window, then open the **Instrument** tab.
2. Click a slot, or enable **Learn mode** and slowly turn the knob you want to use.
3. Adjust a parameter in a track or master plugin. The slot now shows the parameter, plugin and track. Save the project to keep the mapping.

REAPER normally runs the script about 30 times a second. Fast turns can skip intermediate values during Learn.

To remove a mapping, click the slot’s `×` or hold Solo and turn the mapped knob. If a strip has several mappings, Mute and Rec use the first one from the top. Take FX and input FX aren’t supported.

## Mixer window

<p align="center">
  <img src="docs/images/mixer-classic.png" alt="Classic mixer view" width="48%">
  <img src="docs/images/mixer-mpc.png" alt="MPC 2.0-style mixer view" width="48%">
</p>

Under **Settings → Window**, choose Classic for horizontal bars or MPC 2.0 for round knobs. You can also switch between English and Russian here. Restart the script after changing the language.

- Stereo meters show peaks and reflect fader and pan settings by default. The 0 dB line stays visible as the scale adjusts to the fader maximum.
- Track colors, folder groups, send destinations and the master strip mirror your project. Hover over a control for a hint or open **Help** for shortcuts.
- The script recognizes audio tracks, instruments, buses, VCAs, folders and separators. Click a strip’s header to correct its type. Separators take up an inactive strip unless you enable *Skip separator tracks*.

> **Closing the window with × stops the script**, the same way **Close script** does: the LEDs go out and the bank highlighting is removed. To switch the controller off for a while, click **Pause** in the window instead.

### Bank highlighting and LEDs

In **Settings → Mixer**, choose spacers, two red marker tracks, a red tint or no highlight. On normal exit the script removes its markers and restores the original colors and spacing. With the tint selected, **Fill animation** fills the bank one track at a time on startup and blinks on exit. It’s off by default.

- Both Bank LEDs are off on the first bank. Bank Right blinks faster as you move through the project. Both LEDs stay lit while paused.
- Only Mute, Rec and Bank have LEDs. In Mixer, Mute blinks for soloed tracks and Rec shows the current action’s state. You can turn off the startup and exit animations.
- With eight strips, send 3 lights three Rec LEDs and send 11 flashes three. This identifies sends 1–16. Higher sends still work.

## Configuration

The window saves settings in REAPER. To set your own defaults, put `midimix_config.lua` beside `AKAI MidiMix.lua`. Here’s an example for a six-track bank.

```lua
return {
  bank_size = 6,           -- 1 to 8 tracks
  highlight = "color",     -- spacers, markers, color or none
  mixer_style = "mpc",     -- classic or mpc
  language = "en",         -- en or ru
  sends_by_name = true,    -- match sends by destination name
  follow_mixer = true,     -- move the bank when you scroll the mixer
}
```

Add `window = false,` inside the table to run without the window. Saved window settings override the file. **Reset to defaults** clears those overrides. See [settings.lua](MIDI/midimix/settings.lua) for the built-in defaults.

## Development

[AKAI MidiMix.lua](MIDI/AKAI%20MidiMix.lua) loads the [modules](MIDI/midimix/) into one Lua environment. They share `CFG`, `S` and helper functions. Keep changes in the relevant module. ReaPack reads `@version`, `@provides` and `@changelog` from the main script.

Run these commands from the repository root. Both require Python and `lupa`. The preview script also needs Pillow.

```sh
python3 -I tests/run.py
python3 -I tests/render_preview.py
```

## Credits

Project idea, hardware testing and design decisions by **The Eighth**.

## License

[GPL-3.0-or-later](LICENSE).
