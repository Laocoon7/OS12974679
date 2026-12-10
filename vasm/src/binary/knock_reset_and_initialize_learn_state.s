cpu     cpu32
        section code,code
        org     $000367B8

        INCLUDE "../inc/p01.i"

; --- MISC ---
switchdataD_0007F0A6            equ $0007F0A6

; --- Stack Frame ---
tpu_window_start_param          equ -4
tpu_window_end_param            equ -2

; ==============================================================================
; Entry Point: 0x000367B8
; ==============================================================================
entry_point:
        link.w  a6,#-4
        movem.l d1-d2/d6/a0-a1,-(sp)
        moveq   #0,d1
        move.b  d0,d1
        movea.l (switchdataD_0007F0A6,d1.w*4),a2
        jmp     (a2)

; ==============================================================================
; Switch Case 1 — MUST remain at 0x000367CE
; ==============================================================================
case_full_reset:
        clr.w   (KNOCK_SCALED_LEARN_RETARD).w
        clr.w   (KNOCK_FAST_RETARD).w
        clr.b   (KNOCK_LEARN_ENABLED_FLAG).w
        clr.b   (KNOCK_LEARN_EVENT_FLAG).w
        clr.w   (KNOCK_RAW_RETARD_UNCLAMPED).w
        clr.w   (KNOCK_BURST_RETARD).w
        clr.b   (KNOCK_BURST_HOLD_COUNTER).w
        moveq   #1,d1
        move.b  d1,(KNOCK_BURST_DECAY_DONE_FLAG).w
        clr.b   (KNOCK_TPU_SYNC_ENABLE_FLAG).w
        move.b  (CAL_KNOCK_INITIAL_RETARD_STATE).l,(KNOCK_RETARD_ACTIVE_STATE).w
        clr.w   (KNOCK_RETARD_RECOVERY_TIMER).w
        clr.b   (KNOCK_SENSOR_DIAGNOSTIC_ACTIVE_FLAG).w
        clr.w   (KNOCK_OCTANE_LEARN_RATE_FACTOR).w
        bra.b   common_tpu_reset

; ==============================================================================
; Switch Case 2 — MUST remain at 0x0003680A
; ==============================================================================
case_partial_reset:
        clr.w   (KNOCK_SCALED_LEARN_RETARD).w
        clr.b   (KNOCK_BURST_HOLD_COUNTER).w

common_tpu_reset:
        movea.l (CAL_KNOCK_DEFAULT_WINDOW_ANGLE).l,a2
        move.l  a2,(KNOCK_WINDOW_ANGLE_START_32).w
        move.l  a2,(KNOCK_WINDOW_ANGLE_END_32).w
        clr.w   (KNOCK_NOISE_AVERAGE_LEVEL).w
        clr.b   (KNOCK_INTENSITY_STAGE).w
        clr.w   (KNOCK_EVENT_ACCUMULATOR).w
        clr.b   (KNOCK_WINDOW_CYLINDER_INDEX).w
        clr.b   (KNOCK_SAMPLE_WINDOW_READY_FLAG).w
        clr.b   (KNOCK_OCTANE_LEARN_ACTIVE_FLAG).w

        clr.w   d4
        move.b  (CAL_KNOCK_TPU_SYNC_COMMAND).l,d4
        move.w  (TPU_KNOCK_WINDOW_START_PARAM).w,tpu_window_start_param(a6)
        move.w  (TPU_KNOCK_WINDOW_END_PARAM).w,tpu_window_end_param(a6)
        move.b  tpu_window_start_param(a6),d3
        sub.b   tpu_window_end_param(a6),d3
        tst.b   d3
        bge.b   .check_zero_window
        move.w  (TPU_KNOCK_CHANNEL_CONTROL).w,d3
        clr.w   d3
        add.w   d4,d4
        add.w   d3,d4
        bra.b   .write_tpu_ctrl

.check_zero_window:
        tst.b   d3
        bne.b   .write_tpu_ctrl
        movea.w (HW_FREE_RUNNING_TIME).w,a2
.wait_tick:
        move.w  (HW_FREE_RUNNING_TIME).w,d3
        sub.w   a2,d3
        cmpi.w  #1,d3
        bls.b   .wait_tick

.write_tpu_ctrl:
        move.w  d4,(TPU_KNOCK_CHANNEL_CONTROL).w
        cmpi.b  #6,d0
        bne.b   .check_mode_2
        jsr     (knock_update_hardware_filters_and_windows).l

.check_mode_2:
        cmpi.b  #2,d0
        bne.b   .exit

        tst.b   (CAL_KNOCK_ENABLE_INITIAL_CYLINDER_NOISE_FLOOR).l
        beq.b   .exit
        clr.b   d3
.init_noise_floor_loop:
        clr.l   d4
        move.b  d3,d4
        move.w  (CAL_KNOCK_INITIAL_CYLINDER_NOISE_FLOOR).l,(KNOCK_CYLINDER_NOISE_FLOOR,d4.w*2)
        addq.b  #1,d3
        cmpi.b  #7,d3
        bls.b   .init_noise_floor_loop

.exit:
        movem.l (sp)+,d1-d2/d6/a0-a1
        unlk    a6
        rts