cpu     cpu32
        section code,code
        org     $0003068A

        INCLUDE "../inc/p01.i"

EngineRunning                   equ $03
EngineCranking                  equ $04

; ==============================================================================
; throttle_calc_effective_area (0x0003068A)
; Speed-Density ETC Throttle Effective Area Calculation
; ==============================================================================

entry_point:
        movem.l D1-D2/D6,-(SP)

; ------------------------------------------------------------------------------
; 1. IAT Gas Property Factor Lookup
; ------------------------------------------------------------------------------
        move.w  (IAT_KELVIN).w,D1
        move.l  D1,D3
        clr.w   D4
        cmpi.w  #$1D20,D3
        bcc.b   .iat_min_ok
        move.l  D4,D3
        bra.b   .iat_lookup
.iat_min_ok:
        cmpi.w  #$33A0,D3
        bcc.b   .iat_max_clamp
        subi.w  #$1D20,D3
        add.w   D3,D3
        andi.l  #$0000FFFF,D3
        divu.w  #3,D3
        bra.b   .iat_lookup
.iat_max_clamp:
        move.w  #$0F00,D3
.iat_lookup:
        movea.l #TBL_THROTTLE_IAT_GAS_FACTOR,A2
        tblu.w  (A2),D3
        mulu.w  #$01F5,D3
        divu.w  #$0640,D3
        move.w  D3,D2
        move.w  D2,(THROTTLE_IAT_GAS_PROPERTY_FACTOR).w

; ------------------------------------------------------------------------------
; 2. Barometric / IAT Sonic Flow Density Factor (THROTTLE_BAROMETER_IAT_DENSITY_FACTOR)
; ------------------------------------------------------------------------------
        tst.w   D1
        bne.b   .calc_baro_factor
        move.w  #$FFFF,(THROTTLE_BAROMETER_IAT_DENSITY_FACTOR).w
        bra.b   .check_throttle_mode
.calc_baro_factor:
        andi.l  #$0000FFFF,D1
        move.w  (BAROMETER_KPA).w,D3
        mulu.w  #$0057,D3
        divu.w  #$0019,D3
        andi.l  #$0000FFFF,D3
        move.l  D3,D6
        mulu.l  #$000004E2,D3:D6
        divul.l D1,D3:D6
        bvs.b   .baro_factor_max
        cmpi.l  #$0000FFFF,D6
        bhi.b   .baro_factor_max
        cmpi.w  #$042E,D6
        bcs.b   .baro_factor_min
        move.w  D6,D3
        bra.b   .store_baro_factor
.baro_factor_max:
        move.w  #$FFFF,D3
        bra.b   .store_baro_factor
.baro_factor_min:
        move.w  #$042E,D3
.store_baro_factor:
        move.w  D3,(THROTTLE_BAROMETER_IAT_DENSITY_FACTOR).w

; ------------------------------------------------------------------------------
; 3. MAP Sanity Gate (Pure MAP-Based)
; ------------------------------------------------------------------------------
.check_throttle_mode:
        moveq   #EngineCranking,D1
        cmp.b   (PCM_STATUS).w,D1
        bne.b   .check_map_health
        cmpi.b  #$0F,(ACTIVE_THROTTLE_AIRFLOW_MODE).w
        bne.b   .check_map_health
        move.w  (CAL_THROTTLE_CRANKING_DEFAULT_MAP_KPA).l,D4
        clr.b   (THROTTLE_USE_CHOKED_FLOW_FALLBACK).w
        bra.b   .eval_map_fallback

.check_map_health:
        move.w  (MAP_DEFAULTED_2).w,D4
        cmpi.b  #$02,(STATIONARY_IDLE_STATE).w
        bne.b   .check_map_faults
        move.w  (MAP_STATIONARY_IDLE_FILTERED_KPA).w,D3
        lsr.w   #8,D3
        cmp.b   (CAL_THROTTLE_IDLE_MAP_MAX_KPA).l,D3
        bcc.b   .map_invalid

.check_map_faults:
        btst.b  #4,(DIAGNOSTIC_ACTIVE_TEST_FAIL_FLAGS+1).w
        bne.b   .map_invalid
        clr.l   D3
        move.w  (CAL_THROTTLE_MIN_ENGINE_RUN_TIME).l,D3
        cmp.l   (CURRENT_ENGINE_RUN_TIME).w,D3
        bcc.b   .map_invalid
        btst.b  #2,(ACTIVE_MONITOR_FAULT_MASK+3).w
        bne.b   .map_invalid

        clr.b   (THROTTLE_USE_CHOKED_FLOW_FALLBACK).w
        bra.b   .eval_map_fallback

.map_invalid:
        move.b  #1,(THROTTLE_USE_CHOKED_FLOW_FALLBACK).w

; ------------------------------------------------------------------------------
; 4. Manifold-to-Baro Pressure Ratio & Slew-Rate Filtering
; ------------------------------------------------------------------------------
.eval_map_fallback:
        tst.b   (THROTTLE_USE_CHOKED_FLOW_FALLBACK).w
        beq.b   .filter_map
        move.w  #$0420,(THROTTLE_PRESSURE_RATIO_MAP_TO_BAROMETER).w
        bra.w   .calc_psi_flow

.filter_map:
        cmp.b   (PCM_STATUS).w,D1
        bne.b   .slew_map
        cmpi.b  #$0F,(ACTIVE_THROTTLE_AIRFLOW_MODE).w
        bne.b   .slew_map
        move.w  D4,(THROTTLE_FILTERED_MAP_KPA).w
        bra.b   .calc_pressure_ratio

.slew_map:
        move.l  D4,D3
        sub.w   (THROTTLE_FILTERED_MAP_KPA).w,D3
        tst.w   D3
        bge.b   .abs_delta_ok
        neg.w   D3
.abs_delta_ok:
        cmp.w   (CAL_THROTTLE_MAP_SLEW_STEP).l,D3
        bcs.b   .use_filtered_map
        cmp.w   (THROTTLE_FILTERED_MAP_KPA).w,D4
        bcs.b   .slew_down
        move.w  (THROTTLE_FILTERED_MAP_KPA).w,D3
        add.w   (CAL_THROTTLE_MAP_SLEW_STEP).l,D3
        cmpi.w  #$14FF,D3
        bls.b   .store_filtered_map
        move.w  #$14FF,D3
        bra.b   .store_filtered_map
.slew_down:
        move.w  (THROTTLE_FILTERED_MAP_KPA).w,D3
        sub.w   (CAL_THROTTLE_MAP_SLEW_STEP).l,D3
        bcc.b   .store_filtered_map
        clr.w   D3
.store_filtered_map:
        move.w  D3,(THROTTLE_FILTERED_MAP_KPA).w
.use_filtered_map:
        move.w  (THROTTLE_FILTERED_MAP_KPA).w,D4

.calc_pressure_ratio:
        tst.w   (BAROMETER_KPA).w
        bne.b   .div_baro
        move.w  #$07D0,(THROTTLE_PRESSURE_RATIO_MAP_TO_BAROMETER).w
        bra.b   .calc_psi_flow
.div_baro:
        mulu.w  #$07D0,D4
        divu.w  (BAROMETER_KPA).w,D4
        bvs.b   .clamp_ratio_max
        cmpi.w  #$07D0,D4
        bls.b   .clamp_ratio_min
.clamp_ratio_max:
        move.w  #$07D0,D4
.clamp_ratio_min:
        move.w  #$0420,D6
        cmp.w   D4,D6
        bhi.b   .store_min_ratio
        move.w  D4,(THROTTLE_PRESSURE_RATIO_MAP_TO_BAROMETER).w
        bra.b   .calc_psi_flow
.store_min_ratio:
        move.w  D6,(THROTTLE_PRESSURE_RATIO_MAP_TO_BAROMETER).w

; ------------------------------------------------------------------------------
; 5. Compressible Flow Psi Lookup & Effective Area Output (D0)
; ------------------------------------------------------------------------------
.calc_psi_flow:
        move.w  (THROTTLE_PRESSURE_RATIO_MAP_TO_BAROMETER).w,D3
        cmpi.w  #$0420,D3
        bcc.b   .scale_psi_idx
        clr.w   D3
        bra.b   .lookup_psi
.scale_psi_idx:
        andi.l  #$0000FFFF,D3
        asl.l   #6,D3
        subi.l  #$00010800,D3
.lookup_psi:
        movea.l #TBL_THROTTLE_COMPRESSIBLE_FLOW,A2
        tblu.w  (A2),D3
        mulu.w  #$0A95,D3
        lsr.l   #8,D3
        lsr.l   #2,D3
        move.w  D3,(THROTTLE_COMPRESSIBLE_FLOW_FACTOR).w

        tst.w   D3
        beq.b   .use_idle_max_area
        tst.w   D2
        bne.b   .calc_effective_area
.use_idle_max_area:
        move.w  (CAL_THROTTLE_MAX_IDLE_EFFECTIVE_AREA).l,D0
        bra.b   .done

.calc_effective_area:
        move.w  (THROTTLE_BAROMETER_IAT_DENSITY_FACTOR).w,D2
        mulu.w  (THROTTLE_IAT_GAS_PROPERTY_FACTOR).w,D2
        moveq   #$20,D3
        mulu.l  D2,D2:D3
        divul.l #$0000007D,D2:D3
        clr.l   D2
        move.w  (THROTTLE_COMPRESSIBLE_FLOW_FACTOR).w,D2
        mulu.l  D2,D2:D3
        divul.l #$00000400,D2:D3
        bvc.b   .div_desired_air
        moveq   #-1,D3
.div_desired_air:
        mulu.w  #$7D00,D0
        divul.l D3,D0:D0
        bvs.b   .clamp_area_max
        cmpi.l  #$0000FFFF,D0
        bls.b   .done
.clamp_area_max:
        move.w  #$FFFF,D0

.done:
        movem.l (SP)+,D1-D2/D6
        rts