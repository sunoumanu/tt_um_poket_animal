![](../../workflows/gds/badge.svg) ![](../../workflows/docs/badge.svg) ![](../../workflows/test/badge.svg) ![](../../workflows/fpga/badge.svg)

# Poket Animal: a silicon pet

A [Tiny Tapeout](https://tinytapeout.com) submission (1x1 tile): a tiny tamagochi-style
creature that lives in a 7-segment display, written in plain Verilog.

It gets hungrier over time. Feed it and it noms (the decimal point lights up briefly).
Feed it too much and it gets sick. Ignore it and it starves. Death is sticky: the tear
(decimal point) is permanent. Reincarnation is available via reset.

Known errata: dies. Workaround: reset.

## Rules of life

- **Hunger** grows one level per metabolic tick: full, peckish, hungry, starving.
- **Feed** (`ui[0]`) removes one hunger level. Feeding a pet that is already full gives it
  indigestion; three surplus snacks make it **sick** (shows `b` for bloated, decimal point
  blinks queasily).
- A sick pet **recovers** after two ticks of rest. Feeding a sick pet twice kills it.
  Cause of death: love.
- Left **starving** for two ticks, it starves to death.
- **Pet it** (`ui[1]`) and it wiggles happily (all segments flash).
- A **heartbeat** (`uio[1]`) blinks faster as hunger grows and stops when dead.

## Faces

| Mood                  | Display                                    |
|-----------------------|--------------------------------------------|
| content (hunger 0)    | a single segment chasing around the ring (playing) |
| peckish (hunger 1)    | `-` (meh)                                  |
| hungry (hunger 2)     | `H` blinking slowly                        |
| starving (hunger 3)   | `F` blinking fast (FEED ME)                |
| sick                  | `b` steady, decimal point blinking         |
| dead                  | `d` steady + decimal point (a single tear) |
| being petted          | everything flashing (pure joy)             |

## Speed select (`ui[3:2]`, at the recommended 10 MHz clock)

| Speed | Tick      | Use case                                                        |
|-------|-----------|-----------------------------------------------------------------|
| `00`  | ~1.9 h    | real pet: feed it at lunch, it survives the workday; ignore it overnight and it dies |
| `01`  | ~27 s     | needy pet (desk toy)                                            |
| `10`  | ~0.42 s   | full lifecycle live demo                                        |
| `11`  | 64 clocks | simulation                                                      |

Metabolism is clock-proportional: halve the clock and it lives twice as long
(but blinks twice as slowly).

## Pinout

- `ui[0]` feed button, `ui[1]` pet button (both debounced on-chip, ~6.6 ms), `ui[3:2]` speed select
- `uo[7:0]` 7-segment face `{dp, g, f, e, d, c, b, a}`
- `uio[7:0]` status (all outputs): alive, heartbeat, cause of death, sick,
  hunger[1:0], wiggle, tick pulse

See [info.yaml](info.yaml) for the full pin table and
[docs/info.md](docs/info.md) for the project datasheet.

## Repository layout

- `src/project.v` is the entire design; top module `tt_um_poket_animal`
- `test/test.py` holds the cocotb lifecycle tests (birth, starvation, overfeeding, heartbeat)
- `test/tb.v` is a passive testbench wrapper that instantiates the design and dumps `tb.fst`
- `info.yaml` holds the Tiny Tapeout metadata and pinout

## Running the tests

Requires [Icarus Verilog](https://steveicarus.github.io/iverilog/) and the Python
packages from `test/requirements.txt` (cocotb needs Python 3.13 or older):

```sh
cd test
pip install -r requirements.txt
make -B
```

The tests run the pet in turbo mode (speed `11`) through its full life: birth,
hunger, feeding, playing, petting, starvation, reincarnation, overfeeding,
recovery, death by love, and the heartbeat. Waveforms land in `test/tb.fst`.

## What is Tiny Tapeout?

Tiny Tapeout is an educational project that makes it easier and cheaper than ever
to get your digital and analog designs manufactured on a real chip. To learn more
and get started, visit https://tinytapeout.com.
