/* Reserve the upper 512 bytes for the Uno R3 Optiboot bootloader. */
MEMORY
{
    flash (rx) : ORIGIN = 0, LENGTH = 32256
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
