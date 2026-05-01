const std = @import("std");
const Writer = std.Io.Writer;
const elf = std.elf;
const assert = std.debug.assert;

const ENDIAN: std.builtin.Endian = .little;
const ELF_HEADER_SIZE = 64;
const PH_SIZE = 56;
const PH_COUNT = 2;
pub const TEXT_OFFSET = ELF_HEADER_SIZE + (PH_COUNT * PH_SIZE);

pub const EmitOptions = struct {
    /// Base address of program
    base_addr: u64 = 0x1000000,
    /// Offset in bytes into .text section of entrypoint
    entry_addr: u64 = 0,
    /// OS page size for aligning .text section
    page_size: u64 = 4096,
};

/// Format:
/// * ELF header
/// * Program headers
/// * Text section
pub fn emitElfHeaders(
    w: *Writer,
    text_len: u64,
    options: EmitOptions,
) Writer.Error!void {
    assert(std.math.isPowerOfTwo(options.page_size));
    assert(options.base_addr % options.page_size == 0);

    try elfHeader(w, options.entry_addr, options.base_addr);
    try loadTextHeader(w, options.base_addr, text_len, options.page_size);
    try gnuStackHeader(w);
}

fn elfHeader(
    w: *Writer,
    entry_addr: u64,
    base_addr: u64,
) Writer.Error!void {
    try w.writeAll(elf.MAGIC);
    try w.writeByte(@intFromEnum(elf.CLASS.@"64"));
    try w.writeByte(@intFromEnum(switch (ENDIAN) {
        .little => elf.DATA.@"2LSB",
        .big => elf.DATA.@"2MSB",
    }));
    try w.writeByte(1); // VERSION
    try w.writeByte(@intFromEnum(elf.OSABI.NONE));
    try w.writeByte(0); // ABIVERSION
    try w.splatByteAll(0, 7); // PAD

    try w.writeInt(u16, @intFromEnum(elf.ET.EXEC), ENDIAN);
    try w.writeInt(u16, @intFromEnum(elf.EM.X86_64), ENDIAN);
    try w.writeInt(u32, 1, ENDIAN); // e_version
    try w.writeInt(u64, base_addr + TEXT_OFFSET + entry_addr, ENDIAN); // e_entry
    try w.writeInt(u64, ELF_HEADER_SIZE, ENDIAN); // e_phoff
    try w.writeInt(u64, 0, ENDIAN); // e_shoff
    try w.writeInt(u32, @bitCast(elf.PF{}), ENDIAN); // e_flags
    try w.writeInt(u16, ELF_HEADER_SIZE, ENDIAN); // e_ehsize
    try w.writeInt(u16, PH_SIZE, ENDIAN); // e_phentsize
    try w.writeInt(u16, PH_COUNT, ENDIAN); // e_phnum
    try w.writeInt(u16, 0, ENDIAN); // e_shentsize
    try w.writeInt(u16, 0, ENDIAN); // e_shnum
    try w.writeInt(u16, 0, ENDIAN); // e_shstrndx
}

fn loadTextHeader(
    w: *Writer,
    base_addr: u64,
    text_size: u64,
    page_size: u64,
) Writer.Error!void {
    try w.writeInt(u32, @intFromEnum(elf.PT.LOAD), ENDIAN);
    try w.writeInt(u32, @bitCast(elf.PF{ .R = true, .X = true }), ENDIAN);
    try w.writeInt(u64, TEXT_OFFSET, ENDIAN); // p_offset
    try w.writeInt(u64, base_addr + TEXT_OFFSET, ENDIAN); // p_vaddr
    try w.writeInt(u64, base_addr + TEXT_OFFSET, ENDIAN); // p_paddr
    try w.writeInt(u64, text_size, ENDIAN); // p_filesz
    try w.writeInt(u64, text_size, ENDIAN); // p_memsz
    try w.writeInt(u64, page_size, ENDIAN); // p_align
}

fn gnuStackHeader(w: *Writer) Writer.Error!void {
    try w.writeInt(u32, @intFromEnum(elf.PT.GNU_STACK), ENDIAN);
    try w.writeInt(u32, @bitCast(elf.PF{ .R = true, .W = true }), ENDIAN);
    try w.writeInt(u64, 0, ENDIAN); // p_offset
    try w.writeInt(u64, 0, ENDIAN); // p_vaddr
    try w.writeInt(u64, 0, ENDIAN); // p_paddr
    try w.writeInt(u64, 0, ENDIAN); // p_filesz
    try w.writeInt(u64, 0, ENDIAN); // p_memsz
    try w.writeInt(u64, 0, ENDIAN); // p_align
}
