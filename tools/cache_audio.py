"""Encode finished player WAVs only after all mixing and loop analysis."""

import json
import struct
import subprocess
import wave
import zipfile

# Vorbis VBR quality scale. Keep short effects as lossless PCM.
QUALITY = 5
# Ogg framing (RFC 3533). The last page's granule is the decoded PCM frame
# count for a single Vorbis stream, including any final packet trimming.
PAGE = struct.Struct('<4sBBQIIIB')
EOS = 4


def encode(source, target):
    with wave.open(str(source), 'rb') as audio:
        frames = audio.getnframes()
    subprocess.run(['ffmpeg', '-nostdin', '-loglevel', 'error', '-y', '-i', source,
                    '-map_metadata', '-1', '-c:a', 'libvorbis', '-q:a', str(QUALITY), target],
                   check=True, timeout=120, creationflags=getattr(subprocess, 'CREATE_NO_WINDOW', 0))
    data = target.read_bytes()
    offset = 0
    while offset < len(data):
        tag, version, flags, position, _, _, _, count = PAGE.unpack_from(data, offset)
        if tag != b'OggS' or version:
            raise ValueError(f'Invalid Ogg stream for {source.name}')
        offset += PAGE.size
        offset += count + sum(data[offset:offset + count])
        if flags & EOS and offset == len(data) and position == frames:
            return data
    raise ValueError(f'Incomplete or retimed Ogg stream for {source.name}')


def store(archive, prefix, sound, modern):
    # The player opens individual voices for independent loops. Keep the
    # full mixes available to the importer, but omit them from the cache.
    separate = json.loads((sound / 'voice-loops.json').read_bytes())
    unused = {f'track-{int(track)}.wav' for track in separate}
    for directory in [sound, sound / 'modern'] if modern else [sound]:
        for file in sorted(directory.iterdir()):
            if file.suffix not in ('.wav', '.json') or file.name in unused:
                continue
            path = prefix + file.relative_to(sound).as_posix()
            if modern and file.suffix == '.wav' and file.name.startswith(('track-', 'voice-')):
                data = encode(file, file.with_suffix('.ogg'))
                archive.writestr(path.removesuffix('.wav') + '.ogg', data)
            else:
                archive.write(file, path, compress_type=zipfile.ZIP_DEFLATED)
