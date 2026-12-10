cpu     cpu32
        section code,code
        org     $0002CC10

        INCLUDE "../inc/p01.i"

; ==============================================================================
; Entry Point: 0x0002CC10
; Replaces: calc_dfco_exit_enrichment_and_fuel_cutoff (0x0002CC10 - 0x0002CCE2)
; Purpose:  Forces DFCO state and exit enrichment to 0, then evaluates and
;           aggregates all active fuel-cutoff conditions into
;           MASTER_FUEL_CUTOFF_ACTIVE.
; ==============================================================================
entry_point:
        movem.l d0-d1,-(sp)

        ; --- Clear DFCO state & exit enrichment ---
        clr.b   (DFCO_CONFIRMED_PREVIOUS).w
        clr.b   (DFCO_CONFIRMED_ACTIVE).w
        clr.b   (DFCO_EXIT_EVENT_COUNTER).w
        clr.w   (DFCO_EXIT_ENRICHMENT_MULTIPLIER).w

        ; --- Evaluate primary fuel cutoff flags (rev limiter, abuse, decel) ---
        jsr     (check_low_rpm_stall_fuel_cutoff).l

        ; --- Aggregate Master Fuel Cutoff state ---
        move.b  (MISFIRE_TOOTH_ERROR_LEARN_PREREQ_MET_FLAG).w,(CRANK_FUEL_ACTIVE_2).w
        clr.b   d1

        move.b  (MISFIRE_TOOTH_ERROR_LEARN_PREREQ_MET_FLAG).w,d3
        eori.b  #$01,d3
        and.b   (REV_LIMITER_FUEL_CUT_ACTIVE).w,d3

        or.b    (FUEL_OVER_SPEED_CUTOFF).w,d3
        or.b    (LOW_RPM_STALL_FUEL_CUT_FLAG).w,d3

        move.b  (COLUMN_LOCK_FUEL_PERMIT).l,d4
        eori.b  #$01,d4
        and.b   (CAL_COLUMN_LOCK_OPTION).l,d4
        or.b    d4,d3

        or.b    (MISFIRE_TOOTH_ERROR_LEARN_HIGH_RPM_ARMED_FLAG).w,d3
        bne.b   .set_cutoff

        jsr     (vtd_unlocked_check).l
        tst.b   d0
        beq.b   .store_cutoff

.set_cutoff:
        addq.b  #$01,d1

.store_cutoff:
        move.b  d1,(MASTER_FUEL_CUTOFF_ACTIVE).w
        movem.l (sp)+,d0-d1
        rts