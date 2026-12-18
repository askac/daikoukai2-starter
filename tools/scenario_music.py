"""Render DATA1's four-channel scenario scores without running the PC-98 driver."""

import ctypes
from ctypes.util import find_library
import struct
from array import array
import wave

from score_modulation import FULL, MOD_PERIOD, OPN_CLOCK, Modulator, ScoreClock, bend_frequency, semitones, slide_rate


# FMDRV.COM CS:0199 indexes four relative channel offsets per song. CS:0D38
# decodes note length and gate, and CS:0CEE dispatches the control bytes.
CHANNELS = struct.Struct('<4H')
SAMPLE_RATE = 44100
CARRIERS = (8, 8, 8, 8, 12, 14, 14, 15)
FNUM = (617, 654, 692, 734, 777, 824, 873, 924, 979, 1038, 1099, 1165)
# FMDRV.COM CS:04C6, first octave of the SSG tone period table.
SSG_PERIODS = (3821, 3607, 3404, 3213, 3033, 2863, 2702, 2550, 2407, 2272, 2144, 2024)
FANFARE = 21  # MAIN 0x3621C disables looping for this cue.


def opn_stream(events, samples, loop=None):
    header = bytearray(0x80)
    header[:4] = b'Vgm '
    for offset, value in ((4, len(events) + len(header) - 4), (8, 0x151), (0x18, samples),
                          (0x34, len(header) - 0x34), (0x44, OPN_CLOCK)):
        struct.pack_into('<I', header, offset, value)
    if loop is not None:
        position, start = loop
        if not 0 <= start < samples:
            raise ValueError('Invalid loop start')
        struct.pack_into('<II', header, 0x1c, len(header) + position - 0x1c, samples - start)
    return header + events


def decode_voice(score, start):
    pc = start
    tick = 0
    duration, gate = 48, 45
    loop = 0
    repeat = None
    remaining = 0
    after = 0
    events = []
    transpose = 0
    visited = set()
    while 0 <= pc < len(score):
        state = pc, repeat, remaining, after
        if state in visited:
            raise ValueError(f'Unterminated music channel at {pc:#x}')
        visited.add(state)
        pos = pc
        op = score[pc]
        pc += 1
        if op < 0xc0:
            if op < 0x60:
                duration, gate = score[pc:pc + 2]
                pc += 2
            pitch = (op % 0x60) + transpose
            events.append((tick, 'note', (pitch, gate)))
            tick += duration or 256
        elif op < 0xd0:
            continue
        elif op == 0xd0:
            if repeat is None:
                repeat = pc
        elif op < 0xe0:
            if repeat is not None:
                if not remaining:
                    remaining = (op & 15) + 1
                    after = pc
                remaining -= 1
                if remaining:
                    pc = repeat
                else:
                    repeat = None
        elif op < 0xf0:
            pc += 1  # PSG mixer/noise register.
        elif op in (0xf0, 0xf1, 0xf2):
            value = score[pc]
            pc += 1
            if op == 0xf0:
                events.append((tick, 'volume', value))
            else:
                bpm = value if op == 0xf2 else 78125 // ((256 - value) * 18)
                if bpm:
                    events.append((tick, 'tempo', bpm))
        elif op == 0xf4:
            addr = pos + struct.unpack_from('<h', score, pc)[0]
            if not 0 <= addr <= len(score) - 39:
                raise ValueError('Invalid FM instrument offset')
            patch = score[addr:addr + 39]
            transpose = struct.unpack_from('b', patch, 38)[0]
            events.append((tick, 'patch', patch))
            pc += 2
        elif op in (0xf6, 0xf7):
            delta, length = struct.unpack_from('<bB', score, pc)
            if abs(delta) > 12:
                raise ValueError('Slide outside the driver pitch table')
            events.append((tick, 'slide', (delta, length if op == 0xf6 else -(length + 1))))
            pc += 2
        elif op in (0xf8, 0xf9):
            events.append((tick, 'modulation', op == 0xf8))
        elif op in (0xf3, 0xf5):
            pc += 1 if op == 0xf3 else 2
        elif op == 0xfd and remaining == 1:
            pc, repeat, remaining = after, None, 0
        elif op == 0xfe:
            loop = tick
        elif op == 0xff:
            return events, tick, loop
    raise ValueError('Music channel exceeds the score bank')


def performance_events(events):
    # FMDRV CS:0D14 and 0E23 replace the channel's gate timer at the next
    # note. A gate longer than the step ties the same pitch or changes the
    # frequency without a new attack (CS:0DBE..0E19).
    release = None
    pitch = None
    for tick, kind, value in events:
        if release is not None and release <= tick:
            yield release, 'off', None
            release = None
        if kind != 'note':
            yield tick, kind, value
            continue
        key, gate = value
        if not gate:
            yield tick, 'rest', None
        elif release is None:
            yield tick, 'note', value
        elif key != pitch:
            yield tick, 'legato', value
        pitch = key
        release = tick + gate if gate else None
    if release is not None:
        yield release, 'off', None


def frequency(pitch, ssg):
    octave, semitone = divmod(max(0, min(95, pitch)), 12)
    return SSG_PERIODS[semitone] >> octave if ssg else octave << 11 | FNUM[semitone]


def expressive_events(events, stop, tempos, ssg):
    """Combine note events and the independent modulation timer in chip clocks."""
    clock = ScoreClock(tempos)
    oscillator = Modulator()
    patch = bytes(39)
    original = base = current = None
    modulation = (0, 0, 0, 0)
    step = 1
    slide_at = None
    enabled = False
    for tick, kind, value in (*performance_events(events), (stop, 'end', None)):
        now = clock.at(min(tick, stop))
        while step * MOD_PERIOD < now:
            when = step * MOD_PERIOD
            step += 1
            if base is None or not (enabled or oscillator.slide):
                continue
            state = oscillator.advance(patch)
            if not state:
                continue
            amount, depth, levels = state
            bent = bend_frequency(base, amount, depth, ssg)
            if bent != current:
                yield when, 'bend', (bent, semitones(original, bent, ssg))
                current = bent
            # CS:11F8 saves the slide target as the new modulation center.
            if oscillator.slide and oscillator.phase == FULL:
                base = bent
                oscillator.slide = None
                oscillator.start(patch, step)
            if not ssg and levels is not None and levels != modulation:
                modulation = levels
                yield when, 'tremolo', levels
        if tick > stop or kind == 'end':
            break
        if kind == 'modulation':
            enabled = value
        elif kind == 'slide':
            delta, length = value
            bpm = tempos[max(t for t in tempos if t <= tick)]
            oscillator.slide = delta, slide_rate(length, bpm) if length >= 0 else 0x8000 // -length
            oscillator.phase = 0
            slide_at = tick
            if base is not None and current != base:
                current = base
                yield now, 'bend', (base, semitones(original, base, ssg))
        elif kind == 'patch':
            patch = value
            modulation = (0, 0, 0, 0)
            yield now, kind, value
        elif kind in ('rest', 'off'):
            base = current = oscillator.slide = None
            yield now, kind, value
        elif kind in ('note', 'legato'):
            original = base = current = frequency(value[0], ssg)
            if tick != slide_at:
                oscillator.slide = None
            if kind == 'note':
                oscillator.start(patch, step)
            yield now, kind, value
        elif kind == 'volume':
            yield now, kind, value


def voice_boundaries(score, track):
    base = CHANNELS.size * track
    voices = [decode_voice(score, base + off) for off in CHANNELS.unpack_from(score, base) if off]
    tempos = {0: 120}
    for events, _, _ in voices:
        tempos.update((t, v) for t, k, v in events if k == 'tempo')
    clock = ScoreClock(tempos)
    return [(round(clock.at(loop) * SAMPLE_RATE / OPN_CLOCK), round(clock.at(end) * SAMPLE_RATE / OPN_CLOCK))
            for _, end, loop in voices]


def compile_score(score, track, *, opn, solo=None):
    base = track * CHANNELS.size
    commands = []
    tempos = {0: 120}
    end = loop = 0
    voices = {}
    for channel, offset in enumerate(CHANNELS.unpack_from(score, base)):
        if not offset:
            continue
        events, stop, restart = decode_voice(score, base + offset)
        if stop > end:
            end, loop = stop, restart
        voices[channel] = events, stop
        tempos.update((t, v) for t, k, v in events if k == 'tempo')
    clock = ScoreClock(tempos)
    if solo is not None:
        voices = {solo: voices[solo]}
    for channel, (events, stop) in voices.items():
        for when, kind, value in expressive_events(events, stop, tempos, channel == 3):
            commands.append((when, channel, kind, value))
    end, loop = clock.at(end), clock.at(loop)
    if not end:
        raise ValueError(f'Empty music track {track}')
    # The OPN and OPN2 share the FM register map. Use twice the OPN clock
    # for the OPN2 divider and render the fourth (square-wave) voice as PSG.
    patch = [bytes(39)] * 4
    volume = [0, 0, 0, 15]
    events = bytearray()
    sample = 0
    attenuation = [(0, 0, 0, 0)] * 3
    loop_sample = 0

    def fm(reg, val):
        events.extend((0x55 if opn else 0x52, reg, val))

    def psg(val):
        events.extend((0x50, val))

    def levels(ch):
        p = patch[ch]
        for operator in range(4):
            level = p[6 + operator] & 127
            if CARRIERS[p[0] & 7] & (1 << operator):
                level = min(127, level + (volume[ch] & 127))
            level += (127 - level) * attenuation[ch][operator] // 127
            fm(0x40 + ch + operator * 4, level)

    if opn:
        fm(7, 0x3e)  # Enable only tone A.
    # ymfm samples the live key mask on its FM clock. Two writes in the
    # same VGM frame would erase the release. One 44.1 kHz frame spans at
    # least one YM2203 FM clock (72 master cycles). Keep attacks on the beat.
    attacks = {(when, ch) for when, ch, kind, _ in commands if kind == 'note' and ch < 3}
    timeline = []
    for when, ch, kind, value in [(loop, -1, 'loop', 0)] + commands + [(end, 4, 'end', 0)]:
        frame = round(when * SAMPLE_RATE / OPN_CLOCK)
        if kind == 'off' and (when, ch) in attacks:
            frame -= 1
        timeline.append((frame, ch, kind, value))
    for frame, ch, kind, value in sorted(timeline, key=lambda e: (e[0], e[2] != 'off')):
        wait = frame - sample
        while wait:
            n = min(wait, 65535)
            events.extend(b'\x61' + struct.pack('<H', n))
            wait -= n
        sample = frame
        if kind == 'loop':
            loop_sample = sample
            loop_pos = len(events)
        elif kind == 'patch':
            patch[ch] = value
            if ch < 3:
                attenuation[ch] = (0, 0, 0, 0)
                fm(0xb0 + ch, value[0])
                if not opn:
                    fm(0xb4 + ch, 0xc0)
                for group in range(6):
                    for operator in range(4):
                        fm(0x30 + 0x10 * group + 4 * operator + ch, value[2 + 4 * group + operator])
                levels(ch)
            elif opn and value[:7] != bytes.fromhex('00000f00000001'):
                raise ValueError('Unsupported SSG music patch')
        elif kind == 'volume':
            volume[ch] = value
            if ch < 3:
                levels(ch)
        elif kind == 'tremolo':
            attenuation[ch] = value
            levels(ch)
        elif kind in ('off', 'rest'):
            if ch < 3:
                fm(0x28, ch)
            elif opn:
                fm(8, 0)
            else:
                psg(0x9f)
        elif kind in ('note', 'legato', 'bend'):
            freq = value[0] if kind == 'bend' else frequency(value[0], ch == 3)
            if ch < 3:
                fm(0xa4 + ch, freq >> 8)
                fm(0xa0 + ch, freq & 255)
                if kind == 'note':
                    fm(0x28, ((patch[ch][1] & 15) << 4) | ch)
            elif opn:
                fm(0, freq & 255)
                fm(1, freq >> 8)
                if kind != 'bend':
                    fm(8, volume[ch] & 15)
            else:
                period = max(1, min(1023, round(3579545 * freq / OPN_CLOCK)))
                psg(0x80 | period & 15)
                psg(period >> 4)
                if kind != 'bend':
                    psg(0x90 | (15 - (volume[ch] & 15)))
    events.append(0x66)
    if opn:
        marker = None if track == FANFARE else (loop_pos, loop_sample)
        return opn_stream(events, sample, marker), sample, loop_sample
    header = bytearray(64)
    header[:4] = b'Vgm '
    for offset, value in ((4, len(events) + 60), (8, 0x150), (12, 3579545), (0x18, sample), (0x2c, 7987200), (0x34, 12)):
        struct.pack_into('<I', header, offset, value)
    return header + events, sample, loop_sample


def render(score, track, target):
    stream, sample, loop_sample = compile_score(score, track, opn=False)
    # Game Music Emu renders only the chip commands we emitted. Disable its
    # automatic silence trimming to keep the loop in the score's timebase.
    libname = find_library('gme')
    if not libname:
        raise ValueError('Offline music preparation requires libgme')
    lib = ctypes.CDLL(libname)
    lib.gme_open_data.argtypes = [ctypes.c_void_p, ctypes.c_long, ctypes.POINTER(ctypes.c_void_p), ctypes.c_int]
    lib.gme_open_data.restype = ctypes.c_char_p
    lib.gme_start_track.argtypes = [ctypes.c_void_p, ctypes.c_int]
    lib.gme_start_track.restype = ctypes.c_char_p
    lib.gme_ignore_silence.argtypes = [ctypes.c_void_p, ctypes.c_int]
    lib.gme_play.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.POINTER(ctypes.c_short)]
    lib.gme_play.restype = ctypes.c_char_p
    lib.gme_delete.argtypes = [ctypes.c_void_p]
    emu = ctypes.c_void_p()
    data = bytes(stream)
    error = lib.gme_open_data(data, len(data), ctypes.byref(emu), SAMPLE_RATE // 2)
    if error:
        raise ValueError(error)
    audible = False
    try:
        lib.gme_ignore_silence(emu, 1)
        if error := lib.gme_start_track(emu, 0):
            raise ValueError(error)
        with wave.open(str(target), 'wb') as wav:
            wav.setparams((1, 2, SAMPLE_RATE // 2, 0, 'NONE', 'not compressed'))
            remaining = round(sample / 2)
            while remaining:
                frames = min(remaining, 16384)
                stereo = (ctypes.c_short * (2 * frames))()
                if error := lib.gme_play(emu, len(stereo), stereo):
                    raise ValueError(error)
                mono = array('h', ((a + b) // 2 for a, b in zip(stereo[::2], stereo[1::2])))
                audible |= max(mono) - min(mono) > 128
                wav.writeframesraw(mono.tobytes())
                remaining -= frames
    finally:
        lib.gme_delete(emu)
    if not audible:
        raise ValueError(f'Silent music track {track}')
    return round(loop_sample / 2)
