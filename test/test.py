# SPDX-FileCopyrightText: © 2026 Vladimir Velikanov
# SPDX-License-Identifier: Apache-2.0
#
# Lifecycle verification for the silicon pet.
# Runs in turbo mode: tick = 64 clks, frame = 4 clks.

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge, RisingEdge, Timer

TICK = 64  # clocks per hunger tick at speed 2'b11 (turbo)
CTRL = 0x0C  # idle ui_in: speed = 2'b11 (turbo), buttons released

CLOCK_PERIOD_NS = 100  # the recommended 10 MHz clock
# Outputs are sampled this long after a rising edge. Must be comfortably larger
# than the gate delays in the GL netlist (compiled with -DUNIT_DELAY=#1) and
# smaller than half the clock period.
SETTLE_NS = 10

# Faces (7-segment, segments a..g = uo[0..6], dp = uo[7])
FACE_MEH = 0x40  # '-'
FACE_H = 0x76  # 'H'
FACE_F = 0x71  # 'F'
FACE_B = 0x7C  # 'b'  (bloated)
GRAVESTONE = 0xDE  # 'd' + dp (a single tear)


# ------------------------------------------------------------------ helpers

def uio(dut):
    return dut.uio_out.value.to_unsigned()


def alive(dut):
    return uio(dut) & 1


def hb(dut):
    return (uio(dut) >> 1) & 1


def cause(dut):
    return (uio(dut) >> 2) & 1


def sick(dut):
    return (uio(dut) >> 3) & 1


def hunger(dut):
    return (uio(dut) >> 4) & 3


def wiggle(dut):
    return (uio(dut) >> 6) & 1


def tick_pulse(dut):
    return (uio(dut) >> 7) & 1


def face(dut):
    return dut.uo_out.value.to_unsigned() & 0x7F


def dp(dut):
    return (dut.uo_out.value.to_unsigned() >> 7) & 1


async def start(dut):
    """Start the clock and (re)incarnate the pet in turbo mode."""
    cocotb.start_soon(Clock(dut.clk, CLOCK_PERIOD_NS, unit="ns").start())
    dut.ena.value = 1
    dut.uio_in.value = 0
    dut.ui_in.value = CTRL
    dut.rst_n.value = 0
    await ClockCycles(dut.clk, 5)
    dut.rst_n.value = 1
    await ClockCycles(dut.clk, 2)
    await Timer(SETTLE_NS, "ns")


async def press(dut, bit):
    dut.ui_in.value = CTRL | bit
    await ClockCycles(dut.clk, 4)
    dut.ui_in.value = CTRL
    await ClockCycles(dut.clk, 4)
    await Timer(SETTLE_NS, "ns")


async def press_feed(dut):
    await press(dut, 0x01)


async def press_pet(dut):
    await press(dut, 0x02)


async def wait_ticks(dut, n):
    await ClockCycles(dut.clk, n * TICK)
    await Timer(SETTLE_NS, "ns")


async def watch_blink(dut, pattern, cycles):
    """Watch uo for a while; report seen-on and seen-off of a pattern."""
    saw_on = saw_off = False
    for _ in range(cycles):
        await ClockCycles(dut.clk, 1)
        await Timer(SETTLE_NS, "ns")
        if face(dut) == pattern:
            saw_on = True
        if face(dut) == 0:
            saw_off = True
    return saw_on, saw_off


async def sync_to_tick(dut):
    """Return one clock after the edge where a tick pulse (uio_out[7]) lands."""
    while True:
        await FallingEdge(dut.clk)
        if tick_pulse(dut):
            break
    await RisingEdge(dut.clk)  # the edge where the tick takes effect
    await RisingEdge(dut.clk)
    await Timer(SETTLE_NS, "ns")


async def sample(dut):
    await ClockCycles(dut.clk, 1)
    await Timer(SETTLE_NS, "ns")


# -------------------------------------------------------------------- tests

@cocotb.test()
async def test_birth_to_starvation(dut):
    await start(dut)

    # ---- 1. birth ----
    assert alive(dut) == 1 and hunger(dut) == 1, "wakes up alive and peckish"
    assert face(dut) == FACE_MEH, "peckish face is '-'"

    # ---- 2. it gets hungry ----
    await wait_ticks(dut, 1)
    assert hunger(dut) == 2, "hunger grows after one tick"
    saw_on, saw_off = await watch_blink(dut, FACE_H, TICK // 2)
    assert saw_on and saw_off, "'H' blinks when hungry"

    # ---- 3. feeding works ----
    await press_feed(dut)
    assert hunger(dut) == 1, "one meal, one hunger less"
    await press_feed(dut)
    assert hunger(dut) == 0, "full"
    assert dp(dut) == 1, "nom indicator (dp) lights while eating"

    # ---- 4. contentment: the chase animation moves ----
    # sync to a tick so hunger can't creep up mid-measurement (turbo ticks
    # are only 64 clks apart), top the pet up, then sample two frames
    await sync_to_tick(dut)
    if hunger(dut) != 0:  # top up right after the tick
        await press_feed(dut)
    f1 = face(dut)
    await ClockCycles(dut.clk, 8)  # 2 frames later
    await Timer(SETTLE_NS, "ns")
    f2 = face(dut)
    assert hunger(dut) == 0 and f1 != f2, "content pet plays (animation moves)"

    # ---- 5. petting -> joy wiggle ----
    await press_pet(dut)
    assert wiggle(dut) == 1, "petting causes wiggling"

    # ---- 6. starvation arc ----
    await wait_ticks(dut, 3)  # hunger 0 -> 3
    assert hunger(dut) == 3 and alive(dut) == 1, "starving but hanging on"
    saw_on, saw_off = await watch_blink(dut, FACE_F, TICK // 4)
    assert saw_on and saw_off, "'F' flashes fast: FEED ME"
    await wait_ticks(dut, 2)  # grace period expires
    assert alive(dut) == 0, "nobody came. it starved"
    assert cause(dut) == 0, "cause of death: starvation"
    assert dut.uo_out.value.to_unsigned() == GRAVESTONE, "gravestone face 'd' with a tear"
    await press_feed(dut)
    assert alive(dut) == 0, "feeding the dead does nothing (necromancy unsupported)"


@cocotb.test()
async def test_overfeeding_arc(dut):
    # ---- 7. reincarnation ----
    await start(dut)
    assert alive(dut) == 1 and hunger(dut) == 1, "reset reincarnates the pet"

    # ---- 8. overfeeding arc: love hurts ----
    await press_feed(dut)  # hunger 1 -> 0
    await press_feed(dut)  # surplus snack 1
    await press_feed(dut)  # surplus snack 2
    assert sick(dut) == 0, "two extra snacks: still ok"
    await press_feed(dut)  # surplus snack 3 -> sick
    assert sick(dut) == 1 and alive(dut) == 1, "three extra snacks: bloated and sick"
    assert face(dut) == FACE_B, "sick face is 'b'"

    # ---- 9. recovery when left alone ----
    await wait_ticks(dut, 2)
    assert sick(dut) == 0 and alive(dut) == 1 and hunger(dut) == 1, \
        "rest cures indigestion"

    # ---- 10. death by love ----
    # sync to a tick first: a meal lands ~5 clocks into a press now that
    # the buttons are debounced, and this run of quick meals must not
    # straddle a tick (which would eat one surplus snack)
    await sync_to_tick(dut)  # the tick also bumps hunger 1 -> 2
    for _ in range(2):  # back to full
        await press_feed(dut)
    for _ in range(3):  # three surplus snacks -> sick again
        await press_feed(dut)
    assert sick(dut) == 1, "sick again (it never learns. neither do you)"
    await press_feed(dut)
    assert alive(dut) == 1, "one meal while sick: suffering"
    await press_feed(dut)
    assert alive(dut) == 0 and cause(dut) == 1, "cause of death: love"


@cocotb.test()
async def test_heartbeat(dut):
    # ---- 11. the heart ----
    await start(dut)

    h0 = hb(dut)
    toggled = False
    for _ in range(TICK):
        await sample(dut)
        if hb(dut) != h0:
            toggled = True
    assert toggled, "heart beats while alive"

    await wait_ticks(dut, 5)  # let it die again (sorry)
    any_beat = False
    for _ in range(TICK):
        await sample(dut)
        if hb(dut) != 0:
            any_beat = True
    assert not any_beat and alive(dut) == 0, "heart stops when dead"


@cocotb.test()
async def test_button_bounce(dut):
    """A press whose contacts bounce must register as exactly one meal.

    At sim speed the debounce window is 2 clocks: 1-clock chatter is
    rejected, levels stable for >= 2 clocks are accepted. At the hardware
    speeds the same logic uses a ~6.6 ms window.
    """
    await start(dut)
    await wait_ticks(dut, 1)
    assert hunger(dut) == 2, "worked up an appetite"

    # press: contact chatter, then settle closed
    for _ in range(4):
        dut.ui_in.value = CTRL | 0x01
        await ClockCycles(dut.clk, 1)
        dut.ui_in.value = CTRL
        await ClockCycles(dut.clk, 1)
    dut.ui_in.value = CTRL | 0x01
    await ClockCycles(dut.clk, 8)
    # release: contact chatter, then settle open
    for _ in range(4):
        dut.ui_in.value = CTRL
        await ClockCycles(dut.clk, 1)
        dut.ui_in.value = CTRL | 0x01
        await ClockCycles(dut.clk, 1)
    dut.ui_in.value = CTRL
    await ClockCycles(dut.clk, 8)
    await Timer(SETTLE_NS, "ns")

    assert hunger(dut) == 1, "one bouncy press = exactly one meal"
    assert sick(dut) == 0 and alive(dut) == 1, "no phantom meals"
