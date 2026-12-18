"""DATA1 music timing and per-voice modulation, based on FMDRV.COM."""

import math
from bisect import bisect_right

OPN_CLOCK = 3993600
PPQ = 48
# YM2203: twelve operators, prescale six. FMDRV CS:12EF starts timer B.
TIMER_UNIT = 12 * 6
MOD_PERIOD = TIMER_UNIT * 16 * (256 - 0xc6)
# FMDRV CS:046C (signed slide magnitude) and CS:0486 (patch depth).
SLIDE_DEPTH = (0, 1948, 4013, 6200, 8517, 10972, 13573, 16328, 19247, 22340, 25617, 29089, 32767)
LFO_DEPTH = (76, 114, 190, 266, 381, 766, 1948, 4013, 8517, 10972, 16328, 19247, 22340, 32767, 40792, 59912)
FULL = 0x7fff


def tick_clocks(bpm):
    # CS:074E fits timer A into ten bits by grouping interrupts for slow tempi.
    if not 0 < bpm <= 255:
        raise ValueError('Invalid score tempo')
    divisor = 1
    while True:
        period = (0x21ed // (bpm * divisor)) * 8
        if period < 1024:
            return TIMER_UNIT * period * divisor
        divisor += 1


class ScoreClock:
    def __init__(self, tempos):
        self.ticks, self.clocks, self.rates = [], [], []
        for tick, bpm in sorted(tempos.items()):
            self.clocks.append(self.at(tick) if self.ticks else 0)
            self.ticks.append(tick)
            self.rates.append(tick_clocks(bpm))

    def at(self, tick):
        i = bisect_right(self.ticks, tick) - 1
        return self.clocks[i] + (tick - self.ticks[i]) * self.rates[i]

    def tick(self, clock):
        i = bisect_right(self.clocks, clock) - 1
        return self.ticks[i] + (clock - self.clocks[i]) / self.rates[i]


def signed(value):
    return value if value < 128 else value - 256


def slide_rate(length, bpm):
    # CS:0BEB. A zero length byte represents 256 units.
    steps = max(1, (length or 256) * 1250 // (bpm * 16))
    return 0x8000 // steps


def bend_frequency(base, amount, depth, ssg):
    # CS:0F44 / 0FA8. SSG uses a period, hence the reversed pitch direction.
    pitch = base if ssg else base & 0x7ff
    block = 0 if ssg else base >> 11
    if (amount < 0) == ssg:
        pitch += (pitch * abs(amount) // FULL) * depth // FULL
    else:
        pitch = pitch * FULL // (FULL + abs(amount) * depth // FULL)
    if ssg:
        return max(1, min(4095, pitch))
    while pitch > 0x7ff and block < 7:
        pitch >>= 1
        block += 1
    return block << 11 | min(0x7ff, pitch)


def semitones(base, bent, ssg):
    if ssg:
        return 12 * math.log2(base / bent)
    return 12 * ((bent >> 11) - (base >> 11) + math.log2((bent & 0x7ff) / (base & 0x7ff)))


class Modulator:
    """One timer-B oscillator. Slide and patch modulation share the pitch register."""

    def __init__(self):
        self.phase = 0
        self.direction = 1
        self.age = 0
        self.delay = 0
        self.slide = None

    def start(self, patch, step):
        # CS:1100..1147. Delay 0 shares the global time base. A delay of
        # one starts immediately. Other values count groups of four updates.
        delay = patch[36]
        self.delay = 4 * (delay - 1) + 1 if delay > 1 else 0
        if delay or patch[28] == 4:
            self.phase, self.direction, self.age = 0, 1, 0
        else:
            self.age = step

    def advance(self, patch):
        # CS:0E7B..0F43. No musical patch in this bank uses random modulation
        # with nonzero depth. Do not substitute a different waveform for it.
        if self.slide:
            delta, rate = self.slide
            self.phase = min(FULL, self.phase + rate)
            return self.phase if delta >= 0 else -self.phase, SLIDE_DEPTH[abs(delta)], None
        rate = int.from_bytes(patch[26:28], 'little')
        if not patch[37] or not rate:
            return None
        if self.delay:
            self.delay -= 1
            return None
        shape = patch[28]
        if shape == 0:
            following = self.phase + rate
            if following > FULL:
                value, self.phase = self.phase, -self.phase
            else:
                self.phase = value = following
        elif shape == 1:
            value = -FULL if (self.age // (FULL // rate)) % 2 else FULL
        elif shape == 2:
            following = self.phase + self.direction * 2 * rate
            if -32768 <= following <= FULL:
                self.phase = following
            else:
                self.direction *= -1
            value = max(-FULL, self.phase)
        elif shape == 4:
            self.phase = min(FULL, self.phase + rate)
            value = self.phase
        elif shape == 3 and not any((patch[29], patch[31])):
            return None
        else:
            raise ValueError('Unsupported modulation waveform')
        self.age += 1
        amount = int(value * signed(patch[29]) / 127)
        # CS:1003 scales each FM operator by a separate modulation weight.
        if shape == 1:
            value = -1 if value < 0 else 0
        elif shape in (2, 4):
            value = abs(value) * 2
        strength = signed(patch[31])
        factor = ((value if strength >= 0 else ~value) & 0xffff) * abs(strength) // 65534
        levels = tuple(factor * (v & 15) // 15 for v in patch[32:36])
        return amount, LFO_DEPTH[patch[30] & 15], levels
