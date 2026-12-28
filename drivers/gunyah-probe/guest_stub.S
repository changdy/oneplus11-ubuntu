.section .text
.global _start
_start:
    adrp x1, _start
    add  x1, x1, #0x200, lsl #12    // mailbox at +2 MiB (0x80200000)
    movz x2, #0x564d                // "SALAMIVM" = 0x53414c414d49564d
    movk x2, #0x4d49, lsl #16
    movk x2, #0x4c41, lsl #32
    movk x2, #0x5341, lsl #48
    mrs  x3, CurrentEL
    mrs  x4, mpidr_el1
    mrs  x5, cntpct_el0
    mrs  x6, midr_el1
    stp  x2, x0, [x1, #0]           // [0]=magic, [1]=x0 (DTB IPA)
    stp  x3, x4, [x1, #16]          // [2]=CurrentEL, [3]=MPIDR_EL1
    stp  x5, x6, [x1, #32]          // [4]=CNTPCT_EL0, [5]=MIDR_EL1
    dsb  sy
    movz w0, #0x0008                // PSCI_0_2_FN_SYSTEM_OFF = 0x84000008
    movk w0, #0x8400, lsl #16
    hvc  #0
1:  wfi
    b    1b
