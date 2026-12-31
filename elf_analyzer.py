#!/usr/bin/env python3
"""Read-only ELF report for flash use, duplicate bytes, and compression candidates.

Usage:
    python elf_analyzer.py zig-out/bin/arduino
    python elf_analyzer.py zig-out/bin/arduino --chunk-size 8 --decoder-bytes 700

The tool never edits the ELF or HEX file. If the linker does not preserve data
object symbols, repeated-byte search falls back to allocated sections and marks
those candidates as untyped. Compression sizes are estimates for bytes in each
object symbol; link relocations and a real decoder build must still be measured.
"""

from __future__ import annotations

import argparse
import collections
import hashlib
import struct
import sys
from dataclasses import dataclass
from pathlib import Path

SHT_NOBITS = 8
SHT_SYMTAB = 2
SHT_DYNSYM = 11
SHF_ALLOC = 0x2
STT_OBJECT = 1
STT_FUNC = 2
EM_AVR = 83


@dataclass(frozen=True)
class Section:
    index: int
    name: str
    kind: int
    flags: int
    address: int
    offset: int
    size: int
    link: int
    info: int
    alignment: int
    entry_size: int


@dataclass(frozen=True)
class Symbol:
    name: str
    value: int
    size: int
    kind: int
    section_index: int


class ELFImage:
    def __init__(self, path: Path) -> None:
        self.path = path
        self.data = path.read_bytes()
        if len(self.data) < 16 or self.data[:4] != b"\x7fELF":
            raise ValueError(f"Not an ELF file: {path}")
        elf_class = self.data[4]
        elf_data = self.data[5]
        if elf_data != 1:
            raise ValueError("Only little-endian ELF files are supported")
        if elf_class == 1:
            self.bits = 32
            header_fmt = "<16sHHIIIIIHHHHHH"
            section_fmt = "<IIIIIIIIII"
            segment_fmt = "<IIIIIIII"
            symbol_fmt = "<IIIBBH"
            symbol_default_size = 16
        elif elf_class == 2:
            self.bits = 64
            header_fmt = "<16sHHIQQQIHHHHHH"
            section_fmt = "<IIQQQQIIQQ"
            segment_fmt = "<IIQQQQQQ"
            symbol_fmt = "<IBBHQQ"
            symbol_default_size = 24
        else:
            raise ValueError(f"Unsupported ELF class: {elf_class}")

        header_size = struct.calcsize(header_fmt)
        if len(self.data) < header_size:
            raise ValueError("Truncated ELF header")
        header = struct.unpack_from(header_fmt, self.data, 0)
        self.machine = header[2]
        if self.bits == 32:
            phoff, shoff = header[5], header[6]
            phentsize, phnum = header[9], header[10]
            shentsize, shnum, shstrndx = header[11], header[12], header[13]
        else:
            phoff, shoff = header[5], header[6]
            phentsize, phnum = header[9], header[10]
            shentsize, shnum, shstrndx = header[11], header[12], header[13]

        section_size = struct.calcsize(section_fmt)
        if shnum == 0 or shentsize < section_size or shstrndx >= shnum:
            raise ValueError("Unsupported or incomplete ELF section table")

        raw_sections: list[tuple[int, ...]] = []
        for index in range(shnum):
            offset = shoff + index * shentsize
            if offset + section_size > len(self.data):
                raise ValueError("Truncated ELF section table")
            raw_sections.append(struct.unpack_from(section_fmt, self.data, offset))

        name_header = raw_sections[shstrndx]
        name_offset, name_size = name_header[4], name_header[5]
        section_names = self._slice(name_offset, name_size)
        self.sections: list[Section] = []
        for index, raw in enumerate(raw_sections):
            name = self._cstring(section_names, raw[0])
            self.sections.append(
                Section(
                    index=index,
                    name=name,
                    kind=raw[1],
                    flags=raw[2],
                    address=raw[3],
                    offset=raw[4],
                    size=raw[5],
                    link=raw[6],
                    info=raw[7],
                    alignment=raw[8],
                    entry_size=raw[9],
                )
            )

        self.segments: list[tuple[int, int, int, int, int]] = []
        segment_size = struct.calcsize(segment_fmt)
        if phnum and phentsize >= segment_size:
            for index in range(phnum):
                offset = phoff + index * phentsize
                if offset + segment_size > len(self.data):
                    break
                raw = struct.unpack_from(segment_fmt, self.data, offset)
                if self.bits == 32:
                    p_type, p_offset, p_vaddr, p_paddr, p_filesz, p_memsz = raw[:6]
                else:
                    p_type, _p_flags, p_offset, p_vaddr, p_paddr, p_filesz, p_memsz, _align = raw
                self.segments.append((p_type, p_vaddr, p_paddr, p_filesz, p_memsz))

        self.symbols = self._read_symbols(symbol_fmt, symbol_default_size)

    def _slice(self, offset: int, size: int) -> bytes:
        end = offset + size
        if offset < 0 or end > len(self.data):
            raise ValueError("ELF section points outside the file")
        return self.data[offset:end]

    @staticmethod
    def _cstring(table: bytes, offset: int) -> str:
        if offset < 0 or offset >= len(table):
            return ""
        end = table.find(b"\0", offset)
        if end < 0:
            end = len(table)
        return table[offset:end].decode("utf-8", errors="replace")

    def section_bytes(self, section: Section) -> bytes:
        if section.kind == SHT_NOBITS or section.size == 0:
            return b""
        return self._slice(section.offset, section.size)

    def _read_symbols(self, symbol_fmt: str, default_size: int) -> list[Symbol]:
        result: list[Symbol] = []
        symbol_size = struct.calcsize(symbol_fmt)
        for section in self.sections:
            if section.kind not in (SHT_SYMTAB, SHT_DYNSYM):
                continue
            if section.link >= len(self.sections):
                continue
            strings = self.section_bytes(self.sections[section.link])
            entry_size = section.entry_size or default_size
            if entry_size < symbol_size:
                continue
            raw = self.section_bytes(section)
            for offset in range(0, len(raw) - symbol_size + 1, entry_size):
                fields = struct.unpack_from(symbol_fmt, raw, offset)
                if self.bits == 32:
                    name_offset, value, size, info, _other, section_index = fields
                else:
                    name_offset, info, _other, section_index, value, size = fields
                name = self._cstring(strings, name_offset)
                if not name or section_index >= len(self.sections):
                    continue
                result.append(Symbol(name, value, size, info & 0x0F, section_index))
        return result

    def symbol_bytes(self, symbol: Symbol) -> bytes | None:
        if symbol.size <= 0 or symbol.section_index >= len(self.sections):
            return None
        section = self.sections[symbol.section_index]
        if section.kind == SHT_NOBITS or not (section.flags & SHF_ALLOC):
            return None
        relative = symbol.value - section.address
        if relative < 0 or relative + symbol.size > section.size:
            return None
        data = self.section_bytes(section)
        return data[relative : relative + symbol.size]


def rle_size(data: bytes) -> int:
    runs = 0
    index = 0
    while index < len(data):
        end = index + 1
        while end < len(data) and data[end] == data[index] and end - index < 255:
            end += 1
        runs += 1
        index = end
    return runs * 2


def dictionary_bitpack_size(data: bytes) -> tuple[int, int, int]:
    alphabet = sorted(set(data))
    bits_per_symbol = max(1, (len(alphabet) - 1).bit_length())
    packed = (len(data) * bits_per_symbol + 7) // 8
    return packed + len(alphabet), len(alphabet), bits_per_symbol


def normalized_model(data: bytes) -> tuple[list[int], list[int]]:
    """Build a 15-bit cumulative model for the range-coding estimate."""
    if not data:
        return [], [0]

    symbols = sorted(set(data))
    counts = collections.Counter(data)
    model_total = 1 << 15
    frequencies = [max(1, counts[symbol] * model_total // len(data)) for symbol in symbols]

    # Keep the cumulative total fixed while ensuring every present byte has a frequency.
    while sum(frequencies) > model_total:
        largest = max(range(len(frequencies)), key=frequencies.__getitem__)
        frequencies[largest] -= 1
    while sum(frequencies) < model_total:
        largest = max(range(len(frequencies)), key=frequencies.__getitem__)
        frequencies[largest] += 1

    cumulative = [0]
    for frequency in frequencies:
        cumulative.append(cumulative[-1] + frequency)
    return symbols, cumulative


def encode_block(data: bytes, symbols: list[int], cumulative: list[int]) -> bytes:
    """Encode one block with an integer arithmetic range coder."""
    if not data:
        return b""
    if len(cumulative) != len(symbols) + 1 or not symbols or cumulative[-1] <= 0:
        raise ValueError("invalid range-coding model")

    positions = {symbol: index for index, symbol in enumerate(symbols)}
    total = cumulative[-1]
    low = 0
    high = 0xFFFFFFFF
    half = 0x80000000
    quarter = 0x40000000
    three_quarters = 0xC0000000
    pending = 0
    bits: list[int] = []

    def emit(bit: int) -> None:
        nonlocal pending
        bits.append(bit)
        if pending:
            bits.extend([bit ^ 1] * pending)
            pending = 0

    for value in data:
        index = positions[value]
        span = high - low + 1
        high = low + (span * cumulative[index + 1] // total) - 1
        low += span * cumulative[index] // total

        while True:
            if high < half:
                emit(0)
            elif low >= half:
                emit(1)
                low -= half
                high -= half
            elif low >= quarter and high < three_quarters:
                pending += 1
                low -= quarter
                high -= quarter
            else:
                break
            low <<= 1
            high = (high << 1) | 1

    pending += 1
    emit(0 if low < quarter else 1)

    encoded = bytearray()
    byte = 0
    bit_count = 0
    for bit in bits:
        byte = (byte << 1) | bit
        bit_count += 1
        if bit_count == 8:
            encoded.append(byte)
            byte = 0
            bit_count = 0
    if bit_count:
        encoded.append(byte << (8 - bit_count))
    return bytes(encoded)


def range_coded_size(data: bytes, block_size: int) -> tuple[int, int, int]:
    symbols, cumulative = normalized_model(data)
    blocks = [data[index : index + block_size] for index in range(0, len(data), block_size)]
    payload = sum(len(encode_block(block, symbols, cumulative)) for block in blocks)
    block_index = 2 * (len(blocks) + 1)
    model = len(symbols) + 2 * len(cumulative)
    return payload + block_index + model, payload, model + block_index


def object_symbols(elf: ELFImage) -> list[tuple[Symbol, bytes]]:
    result = []
    for symbol in elf.symbols:
        if symbol.kind != STT_OBJECT:
            continue
        payload = elf.symbol_bytes(symbol)
        if payload:
            result.append((symbol, payload))
    return result


def load_image_ranges(elf: ELFImage) -> list[tuple[int, int]]:
    """Return merged physical address ranges stored by PT_LOAD segments."""
    ranges = sorted(
        (paddr, paddr + filesz)
        for p_type, _vaddr, paddr, filesz, _memsz in elf.segments
        if p_type == 1 and filesz > 0
    )
    merged: list[tuple[int, int]] = []
    for start, end in ranges:
        if merged and start <= merged[-1][1]:
            previous_start, previous_end = merged[-1]
            merged[-1] = (previous_start, max(previous_end, end))
        else:
            merged.append((start, end))
    return merged


def report_sections(elf: ELFImage, flash_bytes: int) -> None:
    machine = "AVR" if elf.machine == EM_AVR else f"machine {elf.machine}"
    print(f"ELF: {elf.path} ({elf.bits}-bit, {machine})")
    print("\nAllocated sections:")
    for section in elf.sections:
        if section.flags & SHF_ALLOC:
            print(
                f"  {section.name or '<unnamed>':16} addr=0x{section.address:08X} "
                f"size={section.size:6} type={section.kind}"
            )
    if elf.segments:
        print("\nLoad segments (VMA / LMA / file / memory):")
        for p_type, vaddr, paddr, filesz, memsz in elf.segments:
            if p_type == 1:
                print(f"  0x{vaddr:08X} / 0x{paddr:08X} / {filesz:6} / {memsz:6}")
        ranges = load_image_ranges(elf)
        if ranges:
            stored_bytes = sum(end - start for start, end in ranges)
            image_end = max(end for _start, end in ranges)
            print(
                f"\nFlash load image: {stored_bytes:,} stored bytes; "
                f"highest LMA end 0x{image_end:X}; limit {flash_bytes:,} bytes"
            )
            if image_end > flash_bytes:
                print(f"  FLASH OVERFLOW: address range exceeds limit by {image_end - flash_bytes:,} bytes")
            else:
                print(f"  Flash address range has {flash_bytes - image_end:,} bytes remaining")
            print("  Includes initialized .data bytes, whose VMA is RAM but LMA is Flash.")
    else:
        print("\nFlash load image: unavailable (ELF has no program headers)")

    type_counts = collections.Counter(symbol.kind for symbol in elf.symbols)
    object_count = type_counts[STT_OBJECT]
    readable_objects = len(object_symbols(elf))
    print("\nSymbol table summary:")
    print(
        f"  named symbols={len(elf.symbols)}, functions={type_counts[STT_FUNC]}, "
        f"objects={object_count}, readable allocated objects={readable_objects}"
    )
    if not readable_objects:
        print("  No readable STT_OBJECT payloads; constants may be merged into .text or omitted from the symbol table.")


def report_largest_functions(elf: ELFImage, top: int) -> None:
    functions = [
        symbol
        for symbol in elf.symbols
        if symbol.kind == STT_FUNC
        and symbol.size > 0
        and 0 <= symbol.section_index < len(elf.sections)
        and (elf.sections[symbol.section_index].flags & SHF_ALLOC)
    ]
    functions.sort(key=lambda symbol: (symbol.size, symbol.name), reverse=True)
    print(f"\nLargest allocated functions (top {min(top, len(functions))}):")
    if not functions:
        print("  no sized function symbols found")
        return
    for symbol in functions[:top]:
        section = elf.sections[symbol.section_index].name or "<unnamed>"
        name = symbol.name if len(symbol.name) <= 88 else symbol.name[:85] + "..."
        print(f"  {symbol.size:5} bytes; 0x{symbol.value:08X}; {section}; {name}")


def report_largest_data(elf: ELFImage, top: int) -> None:
    objects = object_symbols(elf)
    objects.sort(key=lambda item: (len(item[1]), item[0].name), reverse=True)
    print(f"\nLargest allocated data objects (top {min(top, len(objects))}):")
    if not objects:
        print("  no readable object symbols found")
        return
    for symbol, payload in objects[:top]:
        section = elf.sections[symbol.section_index].name or "<unnamed>"
        name = symbol.name if len(symbol.name) <= 88 else symbol.name[:85] + "..."
        print(f"  {len(payload):5} bytes; 0x{symbol.value:08X}; {section}; {name}")


def report_exact_duplicates(elf: ELFImage, minimum: int, top: int) -> None:
    print("\nExact duplicate data objects:")
    groups: dict[bytes, list[Symbol]] = collections.defaultdict(list)
    for symbol, payload in object_symbols(elf):
        if len(payload) >= minimum:
            groups[payload].append(symbol)
    duplicates = []
    for payload, symbols in groups.items():
        addresses = {(symbol.section_index, symbol.value, symbol.size) for symbol in symbols}
        if len(addresses) > 1:
            duplicates.append((payload, symbols, len(addresses)))
    duplicates.sort(key=lambda item: len(item[0]) * (item[2] - 1), reverse=True)
    if not duplicates:
        print("  none found")
    for payload, symbols, copy_count in duplicates[:top]:
        gross = len(payload) * (copy_count - 1)
        names = ", ".join(symbol.name for symbol in symbols[:5])
        if len(symbols) > 5:
            names += f", ... (+{len(symbols) - 5})"
        print(f"  {copy_count} distinct copies x {len(payload)} bytes; gross {gross} bytes; {names}")
    print("  Gross savings exclude pointer/index tables and relocation changes.")


def report_duplicate_chunks(elf: ELFImage, chunk_size: int, top: int) -> None:
    objects = object_symbols(elf)
    fallback_sections: list[Section] = []
    if not objects:
        fallback_sections = [
            section
            for section in elf.sections
            if section.flags & SHF_ALLOC and section.kind != SHT_NOBITS and section.size >= chunk_size
        ]
        print(f"\nRepeated {chunk_size}-byte windows in allocated section bytes:")
        print("  Fallback scan is untyped: .text may contain both constants and machine code.")
    else:
        print(f"\nRepeated {chunk_size}-byte windows in data objects:")
    locations: dict[bytes, list[tuple[str, int]]] = collections.defaultdict(list)
    seen_storage: set[tuple[int, int, int]] = set()
    if objects:
        for symbol, payload in objects:
            storage = (symbol.section_index, symbol.value, symbol.size)
            if storage in seen_storage:
                continue
            seen_storage.add(storage)
            for offset in range(0, len(payload) - chunk_size + 1):
                chunk = payload[offset : offset + chunk_size]
                locations[chunk].append((symbol.name, offset))
    else:
        for section in fallback_sections:
            payload = elf.section_bytes(section)
            for offset in range(0, len(payload) - chunk_size + 1):
                chunk = payload[offset : offset + chunk_size]
                locations[chunk].append((section.name or '<unnamed>', offset))

    repeated: list[tuple[bytes, list[tuple[str, int]]]] = []
    for chunk, places in locations.items():
        # Sliding windows inside one long run (especially zero padding) are not
        # independent copies. Count only non-overlapping windows per storage area.
        selected: list[tuple[str, int]] = []
        end_by_area: dict[str, int] = {}
        for area, offset in sorted(places):
            if offset >= end_by_area.get(area, 0):
                selected.append((area, offset))
                end_by_area[area] = offset + chunk_size
        if len(selected) > 1:
            repeated.append((chunk, selected))
    repeated.sort(key=lambda item: len(item[0]) * (len(item[1]) - 1), reverse=True)
    if not repeated:
        print("  none found")
    for chunk, places in repeated[:top]:
        digest = hashlib.sha1(chunk).hexdigest()[:10]
        shown = ", ".join(f"{area}+0x{offset:X}" for area, offset in places[:4])
        if len(places) > 4:
            shown += f", ... (+{len(places) - 4})"
        print(
            f"  {len(places)} non-overlapping occurrences; gross candidate {(len(places) - 1) * chunk_size} bytes; "
            f"sha1={digest}; bytes={chunk.hex()}; {shown}"
        )
    print("  Gross savings are candidates only; they exclude tables, address fixes, and decoder cost.")


def report_duplicate_functions(elf: ELFImage, minimum: int, top: int) -> None:
    print("\nExact duplicate function bodies:")
    groups: dict[bytes, list[Symbol]] = collections.defaultdict(list)
    for symbol in elf.symbols:
        if symbol.kind != STT_FUNC or symbol.size < minimum:
            continue
        payload = elf.symbol_bytes(symbol)
        if payload:
            groups[payload].append(symbol)
    duplicates = []
    for payload, symbols in groups.items():
        addresses = {(symbol.section_index, symbol.value, symbol.size) for symbol in symbols}
        if len(addresses) > 1:
            duplicates.append((payload, symbols, len(addresses)))
    duplicates.sort(key=lambda item: len(item[0]) * (item[2] - 1), reverse=True)
    if not duplicates:
        print("  none found")
    for payload, symbols, copy_count in duplicates[:top]:
        names = ", ".join(symbol.name for symbol in symbols[:5])
        print(f"  {copy_count} distinct bodies x {len(payload)} bytes; {names}")
    print("  These are post-link byte matches, not proof that folding preserves every address-dependent behavior.")


def report_zero_runs(elf: ELFImage, minimum: int, top: int) -> None:
    print(f"\nZero runs of at least {minimum} bytes:")
    runs: list[tuple[int, str, int]] = []
    for section in elf.sections:
        if not (section.flags & SHF_ALLOC) or section.kind == SHT_NOBITS:
            continue
        data = elf.section_bytes(section)
        index = 0
        while index < len(data):
            if data[index] != 0:
                index += 1
                continue
            end = index + 1
            while end < len(data) and data[end] == 0:
                end += 1
            length = end - index
            if length >= minimum:
                runs.append((length, section.name or "<unnamed>", index))
            index = end

    runs.sort(reverse=True)
    if not runs:
        print("  none found")
    for length, name, offset in runs[:top]:
        print(f"  {length} bytes; {name}+0x{offset:X}")
    print("  Unclassified .text runs may be padding, code, or data; RLE is applicable only to identified asset bytes.")


def report_compression(symbols: list[tuple[Symbol, bytes]], args: argparse.Namespace) -> None:
    seen_storage: set[tuple[int, int, int]] = set()
    unique_symbols: list[tuple[Symbol, bytes]] = []
    for symbol, data in symbols:
        storage = (symbol.section_index, symbol.value, symbol.size)
        if storage not in seen_storage:
            seen_storage.add(storage)
            unique_symbols.append((symbol, data))
    eligible = [(symbol, data) for symbol, data in unique_symbols if len(data) >= args.min_size]
    eligible.sort(key=lambda item: len(item[1]), reverse=True)
    if args.contains:
        eligible = [(symbol, data) for symbol, data in eligible if args.contains.lower() in symbol.name.lower()]

    print("\nCompression estimates for data symbols:")
    if not eligible:
        print("  no readable data-object symbols matched")
        if args.contains:
            print(f"  --contains={args.contains!r} may also have filtered the available symbols")
        return

    for symbol, data in eligible[: args.top]:
        raw = len(data)
        rle_blocks = [data[index : index + args.block_size] for index in range(0, raw, args.block_size)]
        rle_payload = sum(rle_size(block) for block in rle_blocks)
        rle_total = rle_payload + 2 * (len(rle_blocks) + 1)
        dict_total, alphabet_size, bits = dictionary_bitpack_size(data)
        range_total, range_payload, range_overhead = range_coded_size(data, args.block_size)
        print(
            f"  {symbol.name} [{elf_section_name(symbol, args.elf_image)}], raw={raw}: "
            f"RLE={rle_total} (payload {rle_payload}), "
            f"dictionary={dict_total} ({alphabet_size} symbols, {bits} bits/symbol), "
            f"range={range_total} (payload {range_payload}, model+index {range_overhead})"
        )
        if args.decoder_bytes:
            print(f"    range + supplied shared decoder estimate: {range_total + args.decoder_bytes}")
    if args.decoder_bytes == 0:
        print("  Decoder code size is not included. Pass --decoder-bytes to add an estimated shared decoder cost.")


def elf_section_name(symbol: Symbol, elf: ELFImage) -> str:
    if 0 <= symbol.section_index < len(elf.sections):
        return elf.sections[symbol.section_index].name
    return "?"


def main() -> int:
    parser = argparse.ArgumentParser(description="Find duplicate ELF data and estimate compression candidates.")
    parser.add_argument("elf", type=Path, help="linked ELF file; not an Intel HEX file")
    parser.add_argument("--min-size", type=int, default=16, help="ignore data objects smaller than this")
    parser.add_argument("--chunk-size", type=int, default=8, help="window size for repeated-byte search")
    parser.add_argument("--block-size", type=int, default=64, help="independent codec block size for estimates")
    parser.add_argument("--top", type=int, default=12, help="maximum candidates shown per report")
    parser.add_argument("--contains", help="only show compression estimates for names containing this text")
    parser.add_argument("--decoder-bytes", type=int, default=0, help="estimated shared runtime decoder size to add to range coding")
    parser.add_argument("--flash-bytes", type=int, default=32256, help="application Flash capacity in bytes (default: ATmega328P with 512-byte Optiboot)")
    args = parser.parse_args()
    if args.min_size < 1 or args.chunk_size < 1 or args.block_size < 1 or args.top < 1 or args.flash_bytes < 1:
        parser.error("size and top options must be positive")

    try:
        args.elf_image = ELFImage(args.elf)
        report_sections(args.elf_image, args.flash_bytes)
        report_largest_functions(args.elf_image, args.top)
        report_largest_data(args.elf_image, args.top)
        report_exact_duplicates(args.elf_image, args.min_size, args.top)
        report_duplicate_chunks(args.elf_image, args.chunk_size, args.top)
        report_zero_runs(args.elf_image, args.min_size, args.top)
        report_duplicate_functions(args.elf_image, args.min_size, args.top)
        report_compression(object_symbols(args.elf_image), args)
    except (OSError, ValueError, IndexError, struct.error) as error:
        print(f"ELF analysis failed: {error}", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
