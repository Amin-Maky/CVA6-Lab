.section .text
.global _start

_start:
    # ==========================================================
    # 1. Setup Trap Vectors & Delegation (M-mode, MMU OFF)
    # ==========================================================
    la   t0, m_trap_handler
    csrw mtvec, t0

    la   t0, s_trap_handler
    csrw stvec, t0

    li   t0, (1 << 8)               # Delegate U-mode ecall (cause 8) to S-mode
    csrw medeleg, t0
    csrw mideleg, zero

    # ==========================================================
    # 2. Open PMP for S/U-mode (Required when NrPMPEntries > 0)
    # ==========================================================
    li   t0, -1
    srli t0, t0, 10                 # 0x003f_ffff_ffff_ffff (full 56-bit PA)
    csrw pmpaddr0, t0
    li   t0, 0x1f                   # L=0, A=NAPOT(3), X=1, W=1, R=1
    csrw pmpcfg0, t0

    # ==========================================================
    # 3. Build Sv39 3-Level Page Tables
    #    - Identity map Page 0 (M/S code) : U=0, RWX, A, D, V (0xCF)
    #    - Identity map u_code_page       : U=1, RWX, A, D, V (0xDF)
    #    - Non-identity VA 0x4000_0000 -> test_data_pa : U=1, RW (0xD7)
    #    - Non-identity VA 0x4000_1000 -> test_data_pa : U=0, RW (0xC7)
    # ==========================================================

    # 3a) pt_l2[2] -> pt_l1_id (VA 0x8000_0000 has VPN[2] = 2)
    la   t0, pt_l1_id
    srli t0, t0, 12
    slli t0, t0, 10
    ori  t0, t0, 0x01               # Non-leaf: V=1 only
    la   t1, pt_l2
    sd   t0, 16(t1)                 # index 2 * 8 = 16

    # 3b) pt_l1_id[0] -> pt_l0_id (VPN[1] = 0)
    la   t0, pt_l0_id
    srli t0, t0, 12
    slli t0, t0, 10
    ori  t0, t0, 0x01
    la   t1, pt_l1_id
    sd   t0, 0(t1)

    # 3c) pt_l0_id[VPN0(_start)] -> _start PA (S-mode code, U=0, RWX)
    la   t0, _start
    srli t2, t0, 12                 # PPN
    andi t3, t2, 0x1ff              # VPN[0]
    slli t3, t3, 3                  # offset = VPN[0] * 8
    slli t2, t2, 10
    ori  t2, t2, 0xCF               # D=1, A=1, U=0, X=1, W=1, R=1, V=1
    la   t1, pt_l0_id
    add  t1, t1, t3
    sd   t2, 0(t1)

    # 3d) pt_l0_id[VPN0(u_code_page)] -> u_code_page PA (U-mode code, U=1, RWX)
    la   t0, u_code_page
    srli t2, t0, 12
    andi t3, t2, 0x1ff
    slli t3, t3, 3
    slli t2, t2, 10
    ori  t2, t2, 0xDF               # D=1, A=1, U=1, X=1, W=1, R=1, V=1
    la   t1, pt_l0_id
    add  t1, t1, t3
    sd   t2, 0(t1)

    # 3e) pt_l2[1] -> pt_l1_va (VA 0x4000_0000 has VPN[2] = 1)
    la   t0, pt_l1_va
    srli t0, t0, 12
    slli t0, t0, 10
    ori  t0, t0, 0x01
    la   t1, pt_l2
    sd   t0, 8(t1)                  # index 1 * 8 = 8

    # 3f) pt_l1_va[0] -> pt_l0_va (VPN[1] = 0)
    la   t0, pt_l0_va
    srli t0, t0, 12
    slli t0, t0, 10
    ori  t0, t0, 0x01
    la   t1, pt_l1_va
    sd   t0, 0(t1)

    # 3g) pt_l0_va[0]: VA 0x4000_0000 -> test_data_pa (U=1, RW, non-exec)
    la   t0, test_data_pa
    srli t2, t0, 12
    slli t2, t2, 10
    ori  t3, t2, 0xD7               # D=1, A=1, U=1, W=1, R=1, V=1
    la   t1, pt_l0_va
    sd   t3, 0(t1)                  # index 0 (VA 0x4000_0000)

    # 3h) pt_l0_va[1]: VA 0x4000_1000 -> test_data_pa (U=0, RW, non-exec)
    ori  t3, t2, 0xC7               # D=1, A=1, U=0, W=1, R=1, V=1
    sd   t3, 8(t1)                  # index 1 (VA 0x4000_1000)

    fence rw, rw                    # Ensure PTE stores are visible to PTW

    # ==========================================================
    # 4. Enable Sv39 in satp (Still M-mode, MMU activates on mret)
    # ==========================================================
    la   t0, pt_l2
    srli t0, t0, 12                 # Root PPN
    li   t1, 8                      # MODE = 8 (Sv39)
    slli t1, t1, 60
    or   t0, t0, t1
    csrw satp, t0
    sfence.vma zero, zero

    # ==========================================================
    # 5. Transition M-mode -> S-mode (using csrc/csrs to avoid mstatus read)
    # ==========================================================
    li   t0, (3 << 11)              # Clear MPP [12:11]
    csrc mstatus, t0
    li   t0, (1 << 11)              # Set MPP = 01 (S-mode)
    csrs mstatus, t0

    la   t0, s_entry
    csrw mepc, t0
    mret

# ==============================================================
# S-mode Code (Page 0, U=0, Sv39 MMU ACTIVE!)
# ==============================================================
s_entry:
    # Write via S-mode virtual address 0x4000_1000 -> PA(test_data_pa) + 0
    li   t0, 0x40001000
    li   t1, 0xAAAABBBBCCCCDDDD
    sd   t1, 0(t0)

    # Drop S-mode -> U-mode
    li   t0, (1 << 8)               # Clear sstatus.SPP (bit 8) -> 0 (U-mode)
    csrc sstatus, t0
    la   t0, u_entry
    csrw sepc, t0
    sret

.align 2
s_trap_handler:
    # Arrived here from U-mode ecall (scause must be 8)
    csrr s0, scause
    li   t0, 8
    bne  s0, t0, s_fail

    # Read what U-mode wrote at VA 0x4000_0008 via S-mode alias VA 0x4000_1008
    li   t0, 0x40001008
    ld   s1, 0(t0)

    # Trap from S-mode -> M-mode (cause 9 is not delegated)
    ecall

s_fail:
    li   s0, 0xBAD1
    ecall

# ==============================================================
# M-mode Trap Handler (MMU automatically OFF here!)
# ==============================================================
.align 2
m_trap_handler:
    csrr t0, mcause
    li   t1, 9                      # Expect S-mode ecall (cause 9)
    bne  t0, t1, test_fail

    # Verify directly in PHYSICAL memory (MMU is OFF!)
    la   t0, test_data_pa
    ld   t1, 0(t0)
    li   t2, 0xAAAABBBBCCCCDDDD
    bne  t1, t2, test_fail

    ld   t1, 8(t0)
    li   t2, 0xCAFEBABE12345678
    bne  t1, t2, test_fail

test_pass:
    li   a0, 1                      # HTIF pass = 1
    j    finish

test_fail:
    li   a0, 3                      # HTIF fail = (1 << 1) | 1

finish:
    la   t0, tohost
    sd   a0, 0(t0)
loop:
    j    loop

# ==============================================================
# U-mode Code (Separate 4KB Page, U=1, Sv39 MMU ACTIVE!)
# ==============================================================
.balign 4096
u_code_page:
u_entry:
    # Read S-mode's value through U-mode virtual address 0x4000_0000
    li   t0, 0x40000000
    ld   t1, 0(t0)
    li   t2, 0xAAAABBBBCCCCDDDD
    bne  t1, t2, u_fail

    # Write U-mode's signature to VA 0x4000_0008 -> PA(test_data_pa) + 8
    li   t3, 0xCAFEBABE12345678
    sd   t3, 8(t0)

    # Return to S-mode via ecall (delegated by medeleg[8])
    ecall

u_fail:
    li   t3, 0xDEAD
    sd   t3, 8(t0)
    ecall

# ==============================================================
# Data & Page Tables
# ==============================================================
.section .data
.align 6
.global tohost
tohost:   .dword 0
.global fromhost
fromhost: .dword 0

.section .bss
.balign 4096
test_data_pa: .space 4096
.balign 4096
pt_l2:        .space 4096
.balign 4096
pt_l1_id:     .space 4096
.balign 4096
pt_l0_id:     .space 4096
.balign 4096
pt_l1_va:     .space 4096
.balign 4096
pt_l0_va:     .space 4096

