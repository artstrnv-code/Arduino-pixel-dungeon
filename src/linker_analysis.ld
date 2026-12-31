/* Diagnostic only: this lets an oversized AVR program produce an ELF for analysis.
   Never upload this image. The Uno R3 has 32 KiB Flash, with 512 bytes reserved for Optiboot. */
MEMORY
{
    flash (rx) : ORIGIN = 0, LENGTH = 64K
    ram (rw!x) : ORIGIN = 0x800100, LENGTH = 2K
}

SECTIONS
{
    .text :
    {
        KEEP(*(.vectors))
        *(.text*)
    } > flash

    .data :
    {
        __data_start = .;
        *(.rodata*)
        *(.data*)
        __data_end = .;
    } > ram AT> flash

    .bss (NOLOAD) :
    {
        __bss_start = .;
        *(.bss*)
        __bss_end = .;
    } > ram

    __data_load_start = LOADADDR(.data);
}
