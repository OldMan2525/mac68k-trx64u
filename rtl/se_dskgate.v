// S15: no disk in the drive = no floppy write. The IWM's write path (floppy.v: decoded sector -> floppy_write_committer -> the disk staging region of the memory bus = the DDR2
// slot of the mounted image, then dskCommitDone) can be stopped at any machine edge (Freeze, a mount event with the menu open) and finish later. If the old disk was taken out
// meanwhile and the application has already written the NEW image into the slot, the late words of the old sector would land in the new image and its slab would be logged
// as dirty (written to the new file). While `ins` (se_fdd.insertDisk[0]) is low nothing legitimate can write to the disk region, so the write and the commit are dropped.
// S16: two drives. `sel_ext` = the machine's dskLoadSelExt (which drive the disk-region WRITE belongs to), `ins` / `ins_x` = insertDisk[0] / [1]; the external drive's commit has its
// own pair (commit_x / commit_xg). reg_hi = mem_addr[22:21] (word addresses of rtl/sdram_map.vh: RAM 00, disk 01, ROM 10). EN = 0 (bench control only) passes everything.
`timescale 1ns / 1ps
module se_dskgate #(
    parameter EN = 1
) (
    input  wire [1:0] reg_hi,
    input  wire       we,
    input  wire       commit,
    input  wire       ins,
    input  wire       sel_ext,
    input  wire       ins_x,
    input  wire       commit_x,
    output wire       we_g,
    output wire       commit_g,
    output wire       commit_xg
);
    wire blk   = (EN != 0) && !ins;
    wire blk_x = (EN != 0) && !ins_x;
    wire blk_w = sel_ext ? blk_x : blk;
    assign we_g      = we & ~(blk_w & (reg_hi == 2'b01));
    assign commit_g  = commit & ~blk;
    assign commit_xg = commit_x & ~blk_x;
endmodule
