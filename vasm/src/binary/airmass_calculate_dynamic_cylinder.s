cpu     cpu32
        section code,code
        org     $000675CE

        INCLUDE "../inc/p01.i"

EngineRunning                   equ $03

; --- Local Stack Frame Offsets ---
local_c                         equ -8      ; CYLINDER_EVENT_PERIOD saved at -0x8(A6)

; ==============================================================================
; Code Section
; ==============================================================================

entry_point:
        link.w  A6,#-8
        movem.l D0-D2/D6-D7/A0-A1,-(SP)

        ; Set active MAP and TPS
        move.w  (MAP_DEFAULTED_2).w,(MAP_ACTIVE_KPA).w
        move.w  (CYLINDER_EVENT_PERIOD).w,D6
        move.w  D6,local_c(A6)

; ------------------------------------------------------------------------------
; Compute VE_MAIN
; ------------------------------------------------------------------------------
        move.w  (MAP_ACTIVE_KPA).w,D1
        move.w  #$0300,D7
        cmp.w   D1,D7
        bls.b   .map_min_ok
        move.l  D7,D1
.map_min_ok:
        sub.w   D7,D1

        move.w  (RPM_5_12).w,D0
        move.w  #$A000,D6               ; -0x6000
        cmp.w   D0,D6
        bcc.b   .rpm_max_ok
        move.l  D6,D0
        bra.b   .rpm_clamped
.rpm_max_ok:
        move.w  #$0800,D3
        cmp.w   D0,D3
        bls.b   .rpm_clamped
        move.l  D3,D0
.rpm_clamped:
        movea.w #$0800,A1
        sub.w   A1,D0
        lea     (CAL_VE_MAIN).l,A0
        lsr.w   #3,D0
        moveq   #$28,D2
        jsr     (lookup_2d_table_word).l

; ------------------------------------------------------------------------------
; Compute AIRMASS_CYLINDER_FINAL
; ------------------------------------------------------------------------------
        move.w  D0,D3
        mulu.w  (MAP_ACTIVE_KPA).w,D3
        divu.w  (IAT_KELVIN).w,D3
        bvc.b   .sd_raw_ok
        move.w  #$FFFF,D3
.sd_raw_ok:
        move.w  D3,(AIRMASS_CYLINDER_FINAL).w

; ------------------------------------------------------------------------------
; Barometer Theoretical Max Airmass & Clamping (Formerly 0x00067CA6)
; ------------------------------------------------------------------------------
        move.w  (BAROMETER_KPA).w,D6
        move.l  D6,D1
        move.w  #$0300,D7
        cmp.w   D1,D7
        bls.b   .baro_min_ok
        move.l  D7,D1
.baro_min_ok:
        sub.w   D7,D1

        move.w  (RPM_5_12).w,D0
        cmpi.w  #$A000,D0               ; -0x6000
        bls.b   .baro_rpm_max_ok
        move.w  #$A000,D0
        bra.b   .baro_rpm_clamped
.baro_rpm_max_ok:
        move.w  #$0800,D3
        cmp.w   D0,D3
        bls.b   .baro_rpm_clamped
        move.l  D3,D0
.baro_rpm_clamped:
        sub.w   A1,D0                   ; A1 still holds $0800 from above
        lea     (CAL_VE_MAIN).l,A0
        lsr.w   #3,D0
        moveq   #$28,D2
        jsr     (lookup_2d_table_word).l

        move.w  D0,D3
        mulu.w  D6,D3
        divu.w  (IAT_KELVIN).w,D3
        bvc.b   .baro_airmass_ok
        move.w  #$FFFF,D3
.baro_airmass_ok:
        mulu.w  (CAL_AIRMASS_BAROMETER_MAX_MULTIPLIER).l,D3
        divu.w  #$8000,D3
        bvc.b   .max_limit_ok
        move.w  #$FFFF,D3
.max_limit_ok:
        cmp.w   (AIRMASS_CYLINDER_FINAL).w,D3
        bcc.b   .update_histories
        move.w  D3,(AIRMASS_CYLINDER_FINAL).w

; ------------------------------------------------------------------------------
; Shift History Buffers & Calculate Grams/Sec
; ------------------------------------------------------------------------------
.update_histories:
        move.w  local_c(A6),D1
        bne.b   .calc_grams_sec
        clr.w   (AIRFLOW_DYNAMIC_GRAMS_PER_SEC).w
        clr.w   (AIRFLOW_ESTIMATED_DELAYED_GRAMS_PER_SEC).w
        bra.b   .check_engine_running

.calc_grams_sec:
        move.w  (AIRMASS_CYLINDER_FINAL).w,D3
        move.w  #$1C1D,D2
        mulu.w  D2,D3
        moveq   #7,D6
        divul.l D6,D3:D3
        divu.w  D1,D3
        bvc.b   .dyn_gs_ok
        move.w  #$FFFF,D3
.dyn_gs_ok:
        move.w  D3,(AIRFLOW_DYNAMIC_GRAMS_PER_SEC).w
        move.w  D3,(AIRFLOW_ESTIMATED_DELAYED_GRAMS_PER_SEC).w

; ------------------------------------------------------------------------------
; Crank-to-Run Transition Blending
; ------------------------------------------------------------------------------
.check_engine_running:
        cmpi.b  #EngineRunning,(PCM_STATUS).w
        beq.b   .engine_is_running

        move.b  #1,(CRANK_TO_RUN_TRANSITION).w
        move.w  (CAL_DYNAMIC_AIRFLOW_CRANK_RATE).l,(CRANK_TO_RUN_BLEND_FACTOR).w
        jsr     (calc_crank_cylinder_airmass).l
        move.w  (AIRMASS_CRANKING_HALF_SCALE).w,(AIRMASS_ACTIVE_HALF_SCALE).w
        tst.w   D1
        beq.b   .clear_crank_gs

.calc_crank_gs:
        move.w  (AIRMASS_ACTIVE_HALF_SCALE).w,D3
        mulu.w  #$F900,D3               ; -0x700
        divul.l #$0000001F,D3:D3
        divu.w  D1,D3
        bvc.b   .crank_gs_ok
        move.w  #$FFFF,D3
.crank_gs_ok:
        move.w  D3,(AIRFLOW_CRANKING_GRAMS_PER_SEC).w

.store_crank_gs:
        move.w  (AIRFLOW_CRANKING_GRAMS_PER_SEC).w,(AIRFLOW_ACTIVE_GRAMS_PER_SEC).w
        bra.b   .calc_delayed_and_load

.engine_is_running:
        tst.b   (CRANK_TO_RUN_TRANSITION).w
        beq.b   .steady_running

        jsr     (calc_crank_cylinder_airmass).l
        move.w  #$0100,D0
        sub.w   (CRANK_TO_RUN_BLEND_FACTOR).w,D0
        move.w  (CRANK_TO_RUN_BLEND_FACTOR).w,D3
        mulu.w  (AIRMASS_CYLINDER_FINAL).w,D3
        lsr.l   #8,D3
        lsr.l   #1,D3
        mulu.w  (AIRMASS_CRANKING_HALF_SCALE).w,D0
        lsr.l   #8,D0
        add.w   D0,D3
        bcc.b   .blend_ok
        move.w  #$FFFF,D3
.blend_ok:
        move.w  D3,(AIRMASS_ACTIVE_HALF_SCALE).w

        move.w  (CRANK_TO_RUN_BLEND_FACTOR).w,D3
        add.w   (CAL_DYNAMIC_AIRFLOW_CRANK_RATE).l,D3
        cmpi.w  #$0100,D3
        bls.b   .rate_clamped
        move.w  #$0100,D3
.rate_clamped:
        move.w  D3,(CRANK_TO_RUN_BLEND_FACTOR).w
        cmpi.w  #$0100,D3
        scs     D3
        neg.b   D3
        move.b  D3,(CRANK_TO_RUN_TRANSITION).w
        tst.w   D1
        bne.b   .calc_crank_gs

.clear_crank_gs:
        clr.w   (AIRFLOW_CRANKING_GRAMS_PER_SEC).w
        bra.b   .store_crank_gs

.steady_running:
        move.w  (AIRMASS_CYLINDER_FINAL).w,D3
        lsr.w   #1,D3
        move.w  D3,(AIRMASS_ACTIVE_HALF_SCALE).w
        move.w  (AIRFLOW_DYNAMIC_GRAMS_PER_SEC).w,(AIRFLOW_ACTIVE_GRAMS_PER_SEC).w

; ------------------------------------------------------------------------------
; Delayed Airmass, Delta Airmass & Cylinder Load %
; ------------------------------------------------------------------------------
.calc_delayed_and_load:
        move.w (AIRMASS_CYLINDER_FINAL).w,(AIRMASS_SPARK_CURRENT).w

        clr.l   D0
        move.w  (AIRMASS_SPARK_PREVIOUS).w,D0
        move.w  (AIRMASS_SPARK_CURRENT).w,D3
        lsr.w   #1,D3
        andi.l  #$0000FFFF,D3
        sub.l   D0,D3
        cmpi.l  #$FFFF8000,D3           ; -0x8000
        blt.b   .clamp_delta_min
        cmpi.l  #$00007FFF,D3
        ble.b   .store_delta
        move.w  #$7FFF,D3
        bra.b   .store_delta
.clamp_delta_min:
        move.w  #$8000,D3               ; -0x8000
.store_delta:
        move.w  (AIRMASS_SPARK_CURRENT).w,D3
        lsr.w   #1,D3
        move.w  D3,(AIRMASS_SPARK_PREVIOUS).w

        clr.l   D3
        move.w  (AIRMASS_CYLINDER_FINAL).w,D3
        asl.l   #8,D3
        asl.l   #7,D3                   ; Total shift left by 15 (* 32768)
        divu.w  (AIRMASS_BAROMETER_THEORETICAL_MAX).w,D3
        bvs.b   .clamp_load_max
        cmpi.w  #$7FFF,D3
        bls.b   .scale_load
.clamp_load_max:
        move.w  #$7FFF,D3
.scale_load:
        mulu.w  #$0005,D3
        lsr.l   #5,D3
        move.w  D3,(ENGINE_CYLINDER_LOAD_PERCENT).w

        movem.l (SP)+,D0-D2/D6-D7/A0-A1
        unlk    A6
        rts
