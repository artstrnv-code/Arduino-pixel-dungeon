#!/usr/bin/env python3
"""Pack the game's text table into independently decodable dictionary blocks.

Run from the repository root with: python pack_text.py
The generated Zig file is checked in, so Python is not needed to build firmware.
"""

from __future__ import annotations

import collections
import re
from pathlib import Path


ROOT = Path(__file__).resolve().parent
GRAPHICS = ROOT / "src" / "graphics.zig"
OUTPUT = ROOT / "src" / "compressed_text.zig"
BLOCK_SIZE = 8
MAX_PHRASES = 127


def read_strings(source: str) -> list[bytes]:
    block = source.split("const raw_strings = [_][]const u8{", 1)[1].split("};", 1)[0]
    values = re.findall(r'^\s*"((?:\\.|[^"\\])*)"\s*,', block, re.MULTILINE)
    return [bytes(value, "utf-8").decode("unicode_escape").encode("latin1") for value in values]


def read_sprites(source: str) -> list[bytes]:
    block = source.split('const sprite_table linksection(".text") = [_][8]u8{', 1)[1].split("};", 1)[0]
    values = []
    for line in block.splitlines():
        match = re.search(r"\.\{([^}]*)\}", line)
        if match:
            values.append(bytes(int(value.strip()) for value in match.group(1).split(",") if value.strip()))
    return values


def read_sprite_deltas(source: str) -> bytes:
    marker = 'const sprite_delta_data linksection(".text") = [_]u8{'
    block = source.split(marker, 1)[1].split("};", 1)[0]
    values: list[int] = []
    for line in block.splitlines():
        code = line.split("//", 1)[0]
        values.extend(int(value) for value in re.findall(r"\d+", code))
    return bytes(values)


def zig_array(name: str, zig_type: str, values: list[int], per_line: int) -> str:
    lines = []
    for start in range(0, len(values), per_line):
        chunk = values[start : start + per_line]
        lines.append("    " + ", ".join(str(value) for value in chunk) + ",")
    return (
        f'pub const {name} linksection(".text") = [_]{zig_type}{{\n'
        + "\n".join(lines)
        + "\n};\n"
    )


def phrase_candidates(sequences: list[list[int]]) -> collections.Counter[bytes]:
    counts: collections.Counter[bytes] = collections.Counter()
    for sequence in sequences:
        # Candidate phrases are plain ASCII. Never merge across a string terminator.
        for size in range(2, 13):
            for start in range(len(sequence) - size + 1):
                phrase = sequence[start : start + size]
                if 0 not in phrase and all(value < 128 for value in phrase):
                    counts[bytes(phrase)] += 1
    return counts


def replace_phrase(sequence: list[int], phrase: bytes, token: int) -> tuple[list[int], int]:
    result: list[int] = []
    matches = 0
    index = 0
    while index < len(sequence):
        if sequence[index : index + len(phrase)] == list(phrase):
            result.append(token)
            index += len(phrase)
            matches += 1
        else:
            result.append(sequence[index])
            index += 1
    return result, matches


def tokenize_text(strings: list[bytes]) -> tuple[list[bytes], list[int], bytes, list[int]]:
    sequences = [list(value) + [0] for value in strings]
    phrases: list[bytes] = []

    while len(phrases) < MAX_PHRASES:
        counts = phrase_candidates(sequences)
        # One token replaces a phrase; include both its NUL terminator and one-byte
        # offset entry in the estimated dictionary cost.
        ranked = sorted(
            counts.items(),
            key=lambda item: (
                item[1] * (len(item[0]) - 1) - len(item[0]) - 2,
                len(item[0]),
                item[1],
                item[0],
            ),
            reverse=True,
        )
        selected: bytes | None = None
        for phrase, _estimated_count in ranked:
            token = 0x80 + len(phrases)
            replaced: list[list[int]] = []
            matches = 0
            for sequence in sequences:
                encoded, count = replace_phrase(sequence, phrase, token)
                replaced.append(encoded)
                matches += count
            net_saving = matches * (len(phrase) - 1) - len(phrase) - 2
            if matches >= 2 and net_saving > 0:
                selected = phrase
                sequences = replaced
                break
        if selected is None:
            break
        phrases.append(selected)

    encoded = [bytes(sequence) for sequence in sequences]
    dictionary_offsets: list[int] = []
    dictionary = bytearray()
    for phrase in phrases:
        if len(dictionary) > 255:
            raise ValueError("Phrase dictionary offsets no longer fit in one byte")
        dictionary_offsets.append(len(dictionary))
        dictionary.extend(phrase)
        dictionary.append(0)
    if len(dictionary) > 255:
        raise ValueError("Phrase dictionary no longer fits in one byte of offsets")

    # Verify both tokenization and phrase expansion before writing the Zig module.
    for original, tokens in zip(strings, encoded):
        decoded = bytearray()
        for token in tokens:
            if token == 0:
                break
            if token < 0x80:
                decoded.append(token)
            else:
                decoded.extend(phrases[token - 0x80])
        if bytes(decoded) != original:
            raise ValueError("Dictionary text did not round-trip")

    offsets = [0]
    blob = bytearray()
    for start in range(0, len(encoded), BLOCK_SIZE):
        block_bytes = b"".join(encoded[start : start + BLOCK_SIZE])
        blob.extend(block_bytes)
        offsets.append(len(blob))
    return encoded, offsets, bytes(dictionary), dictionary_offsets


def write_module(strings: list[bytes]) -> tuple[int, int, int, int]:
    if any(any(value >= 128 for value in text) for text in strings):
        raise ValueError("Dictionary text codec expects ASCII-only strings")

    encoded, offsets, dictionary, dictionary_offsets = tokenize_text(strings)
    blob = b"".join(encoded)

    parts = [
        "// Generated by pack_text.py. Do not edit by hand.\n",
        f"pub const strings_per_block: usize = {BLOCK_SIZE};\n",
        zig_array("block_offsets", "u16", offsets, 10),
        zig_array("dictionary_offsets", "u8", dictionary_offsets, 16),
        zig_array("dictionary", "u8", list(dictionary), 16),
        zig_array("blob", "u8", list(blob), 16),
    ]
    OUTPUT.write_text("\n".join(parts), encoding="utf-8")

    raw_size = sum(len(value) + 1 for value in strings) + 2 * len(strings)
    packed_size = len(blob) + 2 * len(offsets) + len(dictionary_offsets) + len(dictionary)
    return len(blob), raw_size, packed_size, len(dictionary_offsets)


def measure_sprite_options(sprites: list[bytes], deltas: bytes = b"") -> tuple[int, int, int]:
    sprite_data = b"".join(sprites)
    raw = sprite_data + deltas

    rle_payload = 0
    for sprite in sprites:
        runs = 0
        index = 0
        while index < len(sprite):
            end = index + 1
            while end < len(sprite) and sprite[end] == sprite[index]:
                end += 1
            runs += 1
            index = end
        rle_bytes = runs * 2
        rle_payload += rle_bytes if rle_bytes < len(sprite) else len(sprite)
    # Keep the short XOR patch raw; one byte per sprite indexes variable-sized RLE records.
    rle_storage = rle_payload + len(sprites) + len(deltas)

    alphabet = sorted(set(raw))
    bits_per_symbol = max(1, (len(alphabet) - 1).bit_length())
    dictionary_bits = (len(raw) * bits_per_symbol + 7) // 8 + len(alphabet)
    return len(raw), rle_storage, dictionary_bits


def main() -> None:
    source = GRAPHICS.read_text(encoding="utf-8")
    strings = read_strings(source)
    sprites = read_sprites(source)
    sprite_deltas = read_sprite_deltas(source)
    payload_size, raw_size, packed_size, phrase_count = write_module(strings)
    sprite_raw, sprite_rle, sprite_dictionary = measure_sprite_options(sprites, sprite_deltas)
    print(f"strings: {len(strings)}")
    print(f"raw text + old offsets: {raw_size} bytes")
    print(f"dictionary-coded payload: {payload_size} bytes")
    print(f"payload + block offsets + phrase dictionary: {packed_size} bytes")
    print(f"saved table bytes before decoder code: {raw_size - packed_size}")
    print(f"dictionary phrases: {phrase_count}")
    print("dictionary round-trip check: passed")
    print(f"sprite bytes: base table {len(sprites) * 8}, XOR patches {len(sprite_deltas)}, total {sprite_raw}; RLE records {sprite_rle}, byte dictionary {sprite_dictionary}")
    print(f"wrote {OUTPUT.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
