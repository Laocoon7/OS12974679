cpu     cpu32
        section code,code
        org     $000334FA

        INCLUDE "../inc/p01.i"

; --- Stack Frame ---
local_6                         equ -2

; ==============================================================================
; Entry Point: 0x000334FA
; ==============================================================================
entry_point:
        link.w  a6,#-2
        movem.l d0-d2/d6-d7/a0,-(sp)

        moveq   #5,d7
        cmp.b   (PRNDL_GEAR_STATE).w,d7
        sls     d6
        neg.b   d6
        move.b  d6,local_6(a6)

        move.b  (SPARK_TPS_OFF_IDLE_FLAG).w,d3

        ; --- Branch 1: Closed TPS, Park/Neutral Initial Entry ---
        bne.w   .check_closed_gear
        tst.b   d6
        beq.w   .check_closed_gear
        tst.b   (SPARK_PREVIOUS_PARK_NEUTRAL_STATE_FLAG).w
        beq.w   .check_closed_gear
        tst.b   (SPARK_CLOSED_TPS_PARK_STEADY_ACTIVE_FLAG).w
        beq.w   .check_closed_gear
        tst.b   (SPARK_CLOSED_TPS_GEAR_STEADY_ACTIVE_FLAG).w
        beq.w   .check_closed_gear

        bsr.w   scale_spark_axes
        moveq   #$0D,d2
        movea.l #TBL_SPARK_ADVANCE_CLOSED_TPS_PARK,a0

.lookup_and_reset_flags:
        jsr     (table_lookup_2d_sword).l
        move.w  d0,d6
        move.w  d6,(SPARK_UNBLENDED_TARGET_BASE_SPARK_ADVANCE).w
        clr.b   (SPARK_PARK_TO_GEAR_DELAY_ACTIVE_FLAG).w
        clr.b   (SPARK_PARK_TO_GEAR_RAMP_DONE_FLAG).w
        clr.b   (SPARK_PARK_TO_GEAR_RAMP_ACTIVE_FLAG).w
        clr.b   (SPARK_GEAR_TO_PARK_RAMP_ACTIVE_FLAG).w
        clr.b   (SPARK_GEAR_TO_PARK_DELAY_ACTIVE_FLAG).w
        clr.b   (SPARK_GEAR_TO_PARK_RAMP_DONE_FLAG).w
        move.b  local_6(a6),(SPARK_PREVIOUS_PARK_NEUTRAL_STATE_FLAG).w
        move.w  d6,(SPARK_BASE_ADVANCE).w
        bra.w   .exit

        ; --- Branch 2: Closed TPS, In-Gear Initial Entry ---
.check_closed_gear:
        tst.b   d3
        bne.b   .check_off_idle
        tst.b   d6
        bne.b   .check_off_idle
        tst.b   (SPARK_PREVIOUS_PARK_NEUTRAL_STATE_FLAG).w
        bne.b   .check_off_idle
        tst.b   (SPARK_CLOSED_TPS_PARK_STEADY_ACTIVE_FLAG).w
        beq.b   .check_off_idle
        tst.b   (SPARK_CLOSED_TPS_GEAR_STEADY_ACTIVE_FLAG).w
        beq.b   .check_off_idle

        bsr.w   scale_spark_axes
        moveq   #$0D,d2
        movea.l #TBL_SPARK_ADVANCE_CLOSED_TPS_GEAR,a0
        bra.b   .lookup_and_reset_flags

        ; --- Branch 3: Off-Idle Active Spark (High Octane Only) ---
.check_off_idle:
        tst.b   d3
        beq.b   .check_park_to_gear_1

        clr.w   (SPARK_LOW_OCTANE_RETARD_BLEND_FACTOR).w
        bsr.w   scale_spark_axes
        moveq   #$19,d2
        movea.l #TBL_SPARK_BASE_ADVANCE_HIGH_OCTANE,a0
        jsr     (table_lookup_2d_sword).l
        move.w  d0,(SPARK_UNBLENDED_TARGET_BASE_SPARK_ADVANCE).w
        move.w  d0,(SPARK_BASE_ADVANCE).w

        move.w  (TIMER_COUNTER).w,d3
        addi.w  #$0320,d3
        move.w  d3,(SPARK_PARK_TO_GEAR_DELAY_TIMER).w
        move.w  d3,(SPARK_GEAR_TO_PARK_DELAY_TIMER).w
        moveq   #1,d3
        move.b  d3,(SPARK_CLOSED_TPS_PARK_STEADY_ACTIVE_FLAG).w
        bra.w   .set_90aa_and_90a1

        ; --- Branch 4: Park-to-Gear Transition Start ---
.check_park_to_gear_1:
        tst.b   d3
        bne.b   .check_park_to_gear_timer
        tst.b   d6
        bne.b   .check_park_to_gear_timer
        tst.b   (SPARK_PREVIOUS_PARK_NEUTRAL_STATE_FLAG).w
        beq.b   .check_park_to_gear_timer
        tst.b   (SPARK_CLOSED_TPS_PARK_STEADY_ACTIVE_FLAG).w
        beq.b   .check_park_to_gear_timer
        tst.b   (SPARK_PARK_TO_GEAR_DELAY_ACTIVE_FLAG).w
        bne.b   .check_park_to_gear_timer
        tst.b   (SPARK_PARK_TO_GEAR_RAMP_DONE_FLAG).w
        bne.b   .check_park_to_gear_timer

        bsr.w   scale_spark_axes
        moveq   #$0D,d2
        movea.l #TBL_SPARK_ADVANCE_CLOSED_TPS_PARK,a0
        jsr     (table_lookup_2d_sword).l
        move.w  d0,(SPARK_BASE_ADVANCE).w
        move.w  d0,(SPARK_UNBLENDED_TARGET_BASE_SPARK_ADVANCE).w
        move.b  #1,(SPARK_PARK_TO_GEAR_DELAY_ACTIVE_FLAG).w
        clr.b   (SPARK_CLOSED_TPS_PARK_STEADY_ACTIVE_FLAG).w
        move.w  (TIMER_COUNTER).w,(SPARK_PARK_TO_GEAR_DELAY_TIMER).w
        bra.w   .exit

        ; --- Branch 5: Park-to-Gear Delay Timer ---
.check_park_to_gear_timer:
        tst.b   d3
        bne.b   .check_park_to_gear_ramp
        tst.b   d6
        bne.b   .check_park_to_gear_ramp
        tst.b   (SPARK_PREVIOUS_PARK_NEUTRAL_STATE_FLAG).w
        beq.b   .check_park_to_gear_ramp
        tst.b   (SPARK_PARK_TO_GEAR_DELAY_ACTIVE_FLAG).w
        beq.b   .check_park_to_gear_ramp
        tst.b   (SPARK_PARK_TO_GEAR_RAMP_DONE_FLAG).w
        bne.b   .check_park_to_gear_ramp

        move.w  (TFT_FILTERED_CELSIUS).w,d0
        muls.w  #$0060,d0
        divs.w  d7,d0
        cmpi.w  #$0DFF,d0
        bgt.b   .clamp_hi_1
        cmpi.w  #-$0400,d0
        blt.b   .clamp_lo_1
        bra.b   .timer_lookup_1
.clamp_hi_1:
        move.w  #$0DFF,d0
        bra.b   .timer_lookup_1
.clamp_lo_1:
        move.w  #-$0400,d0
.timer_lookup_1:
        addi.w  #$0400,d0
        movea.l #TBL_SPARK_PARK_TO_GEAR_DELAY_VS_TEMP,a2
        tblu.w  (a2),d0
        movea.l #$00FF9072,a0
        jsr     (check_and_advance_periodic_timer).l
        tst.b   d0
        beq.w   .exit
        clr.b   (SPARK_PARK_TO_GEAR_DELAY_ACTIVE_FLAG).w
        move.b  #1,(SPARK_PARK_TO_GEAR_RAMP_ACTIVE_FLAG).w
        bra.w   .exit

        ; --- Branch 6: Park-to-Gear Spark Ramp ---
.check_park_to_gear_ramp:
        tst.b   d3
        bne.b   .check_gear_to_park_1
        tst.b   d6
        bne.b   .check_gear_to_park_1
        tst.b   (SPARK_PREVIOUS_PARK_NEUTRAL_STATE_FLAG).w
        beq.b   .check_gear_to_park_1
        tst.b   (SPARK_PARK_TO_GEAR_RAMP_ACTIVE_FLAG).w
        beq.b   .check_gear_to_park_1
        tst.b   (SPARK_PARK_TO_GEAR_RAMP_DONE_FLAG).w
        bne.b   .check_gear_to_park_1
        tst.b   (SPARK_CLOSED_TPS_PARK_STEADY_ACTIVE_FLAG).w
        bne.b   .check_gear_to_park_1

        bsr.w   scale_spark_axes
        moveq   #$0D,d2
        movea.l #TBL_SPARK_ADVANCE_CLOSED_TPS_GEAR,a0
        jsr     (table_lookup_2d_sword).l
        move.w  d0,d7
        move.w  (SPARK_BASE_ADVANCE).w,d6
        add.w   (CAL_SPARK_PARK_TO_GEAR_RAMP_STEP).l,d6
        cmp.w   d7,d6
        blt.b   .store_ramped_d6
        move.w  d7,(SPARK_BASE_ADVANCE).w
        move.w  d7,(SPARK_UNBLENDED_TARGET_BASE_SPARK_ADVANCE).w
        moveq   #1,d3
        move.b  d3,(SPARK_PARK_TO_GEAR_RAMP_DONE_FLAG).w
        move.b  d3,(SPARK_CLOSED_TPS_PARK_STEADY_ACTIVE_FLAG).w
.set_90a1_and_exit:
        move.b  local_6(a6),(SPARK_PREVIOUS_PARK_NEUTRAL_STATE_FLAG).w
        bra.w   .exit

.store_ramped_d6:
        move.w  d6,(SPARK_BASE_ADVANCE).w
        move.w  d6,(SPARK_UNBLENDED_TARGET_BASE_SPARK_ADVANCE).w
        bra.w   .exit

        ; --- Branch 7: Gear-to-Park Transition Start ---
.check_gear_to_park_1:
        tst.b   d3
        bne.b   .check_gear_to_park_timer
        tst.b   d6
        beq.b   .check_gear_to_park_timer
        tst.b   (SPARK_PREVIOUS_PARK_NEUTRAL_STATE_FLAG).w
        bne.b   .check_gear_to_park_timer
        tst.b   (SPARK_CLOSED_TPS_GEAR_STEADY_ACTIVE_FLAG).w
        beq.b   .check_gear_to_park_timer
        tst.b   (SPARK_GEAR_TO_PARK_DELAY_ACTIVE_FLAG).w
        bne.b   .check_gear_to_park_timer
        tst.b   (SPARK_GEAR_TO_PARK_RAMP_DONE_FLAG).w
        bne.b   .check_gear_to_park_timer

        bsr.w   scale_spark_axes
        moveq   #$0D,d2
        movea.l #TBL_SPARK_ADVANCE_CLOSED_TPS_GEAR,a0
        jsr     (table_lookup_2d_sword).l
        move.w  d0,(SPARK_BASE_ADVANCE).w
        move.w  d0,(SPARK_UNBLENDED_TARGET_BASE_SPARK_ADVANCE).w
        move.b  #1,(SPARK_GEAR_TO_PARK_DELAY_ACTIVE_FLAG).w
        clr.b   (SPARK_CLOSED_TPS_GEAR_STEADY_ACTIVE_FLAG).w
        move.w  (TIMER_COUNTER).w,(SPARK_GEAR_TO_PARK_DELAY_TIMER).w
        bra.w   .exit

        ; --- Branch 8: Gear-to-Park Delay Timer ---
.check_gear_to_park_timer:
        tst.b   d3
        bne.b   .check_gear_to_park_ramp
        tst.b   d6
        beq.b   .check_gear_to_park_ramp
        tst.b   (SPARK_PREVIOUS_PARK_NEUTRAL_STATE_FLAG).w
        bne.b   .check_gear_to_park_ramp
        tst.b   (SPARK_GEAR_TO_PARK_DELAY_ACTIVE_FLAG).w
        beq.b   .check_gear_to_park_ramp
        tst.b   (SPARK_GEAR_TO_PARK_RAMP_DONE_FLAG).w
        bne.b   .check_gear_to_park_ramp

        move.w  (TFT_FILTERED_CELSIUS).w,d0
        muls.w  #$0060,d0
        divs.w  d7,d0
        cmpi.w  #$0DFF,d0
        bgt.b   .clamp_hi_2
        cmpi.w  #-$0400,d0
        blt.b   .clamp_lo_2
        bra.b   .timer_lookup_2
.clamp_hi_2:
        move.w  #$0DFF,d0
        bra.b   .timer_lookup_2
.clamp_lo_2:
        move.w  #-$0400,d0
.timer_lookup_2:
        addi.w  #$0400,d0
        movea.l #TBL_SPARK_GEAR_TO_PARK_DELAY_VS_TEMP,a2
        tblu.w  (a2),d0
        movea.l #$00FF905C,a0
        jsr     (check_and_advance_periodic_timer).l
        tst.b   d0
        beq.w   .exit
        clr.b   (SPARK_GEAR_TO_PARK_DELAY_ACTIVE_FLAG).w
        move.b  #1,(SPARK_GEAR_TO_PARK_RAMP_ACTIVE_FLAG).w
        bra.w   .exit

        ; --- Branch 9: Gear-to-Park Spark Ramp ---
.check_gear_to_park_ramp:
        tst.b   d3
        bne.b   .check_closed_park_steady
        tst.b   d6
        beq.b   .check_closed_park_steady
        tst.b   (SPARK_PREVIOUS_PARK_NEUTRAL_STATE_FLAG).w
        bne.b   .check_closed_park_steady
        tst.b   (SPARK_GEAR_TO_PARK_RAMP_ACTIVE_FLAG).w
        beq.b   .check_closed_park_steady
        tst.b   (SPARK_GEAR_TO_PARK_RAMP_DONE_FLAG).w
        bne.b   .check_closed_park_steady
        tst.b   (SPARK_CLOSED_TPS_GEAR_STEADY_ACTIVE_FLAG).w
        bne.b   .check_closed_park_steady

        bsr.w   scale_spark_axes
        moveq   #$0D,d2
        movea.l #TBL_SPARK_ADVANCE_CLOSED_TPS_PARK,a0
        jsr     (table_lookup_2d_sword).l
        move.w  d0,d7
        move.w  (SPARK_BASE_ADVANCE).w,d6
        sub.w   (CAL_SPARK_GEAR_TO_PARK_RAMP_STEP).l,d6
        cmp.w   d7,d6
        bgt.w   .store_ramped_d6
        move.w  d7,(SPARK_BASE_ADVANCE).w
        move.w  d7,(SPARK_UNBLENDED_TARGET_BASE_SPARK_ADVANCE).w
        moveq   #1,d3
        move.b  d3,(SPARK_GEAR_TO_PARK_RAMP_DONE_FLAG).w
.set_90aa_and_90a1:
        move.b  d3,(SPARK_CLOSED_TPS_GEAR_STEADY_ACTIVE_FLAG).w
        bra.w   .set_90a1_and_exit

        ; --- Branch 10: Steady Closed-TPS Park ---
.check_closed_park_steady:
        tst.b   d3
        bne.b   .check_closed_gear_steady
        tst.b   d6
        beq.b   .check_closed_gear_steady
        tst.b   (SPARK_PREVIOUS_PARK_NEUTRAL_STATE_FLAG).w
        beq.b   .check_closed_gear_steady
        tst.b   (SPARK_PARK_TO_GEAR_DELAY_ACTIVE_FLAG).w
        bne.b   .do_closed_park_steady
        tst.b   (SPARK_PARK_TO_GEAR_RAMP_ACTIVE_FLAG).w
        beq.b   .do_closed_park_steady
        tst.b   (SPARK_PARK_TO_GEAR_RAMP_DONE_FLAG).w
        bne.b   .check_closed_gear_steady
.do_closed_park_steady:
        bsr.b   scale_spark_axes
        moveq   #$0D,d2
        movea.l #TBL_SPARK_ADVANCE_CLOSED_TPS_PARK,a0
        jsr     (table_lookup_2d_sword).l
        move.w  d0,(SPARK_BASE_ADVANCE).w
        move.w  d0,(SPARK_UNBLENDED_TARGET_BASE_SPARK_ADVANCE).w
        move.b  #1,(SPARK_CLOSED_TPS_PARK_STEADY_ACTIVE_FLAG).w
        bra.b   .exit

        ; --- Branch 11: Steady Closed-TPS In-Gear ---
.check_closed_gear_steady:
        tst.b   d3
        bne.b   .exit
        tst.b   d6
        bne.b   .exit
        tst.b   (SPARK_PREVIOUS_PARK_NEUTRAL_STATE_FLAG).w
        bne.b   .exit
        tst.b   (SPARK_GEAR_TO_PARK_DELAY_ACTIVE_FLAG).w
        bne.b   .do_closed_gear_steady
        tst.b   (SPARK_GEAR_TO_PARK_RAMP_ACTIVE_FLAG).w
        beq.b   .do_closed_gear_steady
        tst.b   (SPARK_GEAR_TO_PARK_RAMP_DONE_FLAG).w
        bne.b   .exit
.do_closed_gear_steady:
        bsr.b   scale_spark_axes
        moveq   #$0D,d2
        movea.l #TBL_SPARK_ADVANCE_CLOSED_TPS_GEAR,a0
        jsr     (table_lookup_2d_sword).l
        move.w  d0,(SPARK_BASE_ADVANCE).w
        move.w  d0,(SPARK_UNBLENDED_TARGET_BASE_SPARK_ADVANCE).w
        move.b  #1,(SPARK_CLOSED_TPS_GEAR_STEADY_ACTIVE_FLAG).w

.exit:
        movem.l (sp)+,d0-d2/d6-d7/a0
        unlk    a6
        rts

; ==============================================================================
; Local Helper: scale_spark_axes
; Outputs:
;   D0.l = Scaled RPM axis
;   D1.l = Scaled Cylinder Airmass axis
; Clobbers: D0, D1, D3, D4, D5
; ==============================================================================
scale_spark_axes:
        move.w  (AIRMASS_SPARK_CURRENT).w,d1
        lsr.w   #1,d1
        move.w  (RPM_5_12).w,d0
        clr.w   d5

        ; --- Scale Airmass -> D1 ---
        move.l  #$00000148,d3
        cmp.w   d1,d3
        bls.b   .air_check_hi
        move.l  d5,d1
        bra.b   .scale_rpm
.air_check_hi:
        cmpi.w  #$1333,d1
        bcc.b   .air_clamp_hi
        andi.l  #$0000FFFF,d1
        sub.l   d3,d1
        asl.l   #8,d1
        asl.l   #4,d1
        bmi.b   .air_zero
        divu.l #$00000A3D,d1
        bra.b   .scale_rpm
.air_zero:
        clr.l   d1
        bra.b   .scale_rpm
.air_clamp_hi:
        move.w  #$1C00,d1

        ; --- Scale RPM -> D0 ---
.scale_rpm:
        cmpi.w  #$6000,d0
        bcc.b   .rpm_clamp_hi
        lsr.w   #3,d0
        rts
.rpm_clamp_hi:
        move.w  #$0C00,d0
        rts
