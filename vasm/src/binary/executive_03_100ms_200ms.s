cpu     cpu32
        section code,code
        org     $00028976

        INCLUDE "p01.i"


; ==============================================================================
; Main Engine Loop - 100ms / 200ms Periodic Executive
; - Barometric Pressure Update
; - Y-Body Options
; - OBDII Monitors
; Original Address: $00028976 - $00028BD2
; Target Assembler: vasmm68k_mot -m68336
; ==============================================================================

entry_point:
        movem.l d0-d2/d6,-(sp)

        tst.b   (ADC_FAILED_FLAG).w
        bne.w   .return

        jsr     (hw_refresh_sim_qsm_and_chip_select_registers).l

        ; Check platform ETC option: CAL_PLATFORM_OPTIONS_ETC[CAL_PLATFORM * 10].electronic_throttle
        clr.w   d3
        move.b  (CAL_PLATFORM).l,d3
        moveq   #$0A,d1                         ; D1 stays $0A for reuse at $00028AA2
        mulu.w  d1,d3
        tst.b   ($0001D08C.l,d3.l)              ; CAL_PLATFORM_OPTIONS_ETC[d3].electronic_throttle
        bne.b   .skip_cable_tps_diag
        tst.b   (THROTTLE_DIAGNOSTIC_ENABLE_FLAG).w
        beq.b   .skip_cable_tps_diag
        jsr     (FUN_00064d08).l

.skip_cable_tps_diag:
        tst.b   (DIAGNOSTIC_ENABLERS_RAM+$38).w ; field56_0x38 ($FFFF98E2)
        beq.b   .skip_diag_38
        jsr     (FUN_0006537e).l

.skip_diag_38:
        tst.b   (DIAGNOSTIC_ENABLE_MASS_AIRFLOW_FLAG).w
        beq.b   .skip_maf_perf_diag
        jsr     (airflow_diagnose_maf_performance).l

.skip_maf_perf_diag:
        tst.b   (DIAGNOSTIC_ENABLERS_RAM+$10).w ; field16_0x10 ($FFFF98BA)
        beq.b   .skip_diag_10
        jsr     (FUN_000580d4).l

.skip_diag_10:
        tst.b   (DIAGNOSTIC_ENABLERS_RAM+$10).w ; field16_0x10 ($FFFF98BA)
        beq.b   .evap_disabled
        jsr     (evap_diagnostic).l
        bra.b   .post_evap_diag

.evap_disabled:
        move.b  #$07,(EVAP_MASTER_STATE).w
        bset.b  #4,(EVAP_TEST_STATUS_FLAGS_1).w

.post_evap_diag:
        jsr     (misfire_validate_tooth_error_correction_factors).l

        tst.b   (DIAGNOSTIC_ENABLE_MISFIRE_MONITOR_FLAG).w
        beq.b   .skip_misfire_monitors
        jsr     (FUN_00060800).l
        jsr     (FUN_00061d5c).l

.skip_misfire_monitors:
        tst.b   (DIAGNOSTIC_ENABLERS_RAM+$0C).w ; field12_0xc ($FFFF98B6)
        beq.b   .skip_diag_0c
        jsr     (FUN_00059a7a).l

.skip_diag_0c:
        tst.b   (DIAGNOSTIC_ENABLERS_RAM+$13).w ; field19_0x13 ($FFFF98BD)
        beq.b   .skip_diag_13
        jsr     (FUN_0005dd02).l
        jsr     (FUN_0005d6d8).l

.skip_diag_13:
        tst.b   (DIAGNOSTIC_ENABLERS_RAM+$27).w ; field39_0x27 ($FFFF98D1)
        beq.b   .skip_diag_27
        jsr     (FUN_00062854).l

.skip_diag_27:
        jsr     (air_pump_diagnose_system_and_banks).l

        tst.b   (DIAGNOSTIC_ENABLERS_RAM+$16).w ; field22_0x16 ($FFFF98C0)
        beq.b   .skip_diag_16
        jsr     (FUN_0005f560).l
        jsr     (FUN_0005e7fa).l

.skip_diag_16:
        ; Run FUN_000782a0 if not EngineRunning ($03), or during crank-to-run transition
        moveq   #$03,d2                         ; #EngineRunning ($03); D2 stays $03 for reuse at $00028B94
        cmp.b   (PCM_STATUS).w,d2
        bne.b   .run_crank_transition_task
        tst.b   (CRANK_TO_RUN_TRANSITION).w
        beq.b   .skip_crank_transition_task

.run_crank_transition_task:
        jsr     (FUN_000782a0).l

.skip_crank_transition_task:
        jsr     (update_barometer).l
        jsr     (airmass_update_baro_density_ref).l
        jsr     (evap_purge_update_control).l
        jsr     (control_module_programmed_check).l

        moveq   #$05,d0                         ; Class 2 100ms periodic task ID
        jsr     (run_class2_communication_periodic_tasks).l

        jsr     (mil_and_warning_lamps_executive).l
        jsr     ($0002CC0E).l                   ; do_nothing (stub @ $0002CC0E)
        jsr     (fuel_consumption_accumulate_trip_usage).l
        jsr     (evaluate_fuel_trim_learn_enable).l
        jsr     (octane_scaler_learn).l
        jsr     (power_take_off).l

        ; Platform ETC check (D1 still = $0A); result in D0 also gates cranking periodic flag below
        clr.w   d0
        move.b  (CAL_PLATFORM).l,d0
        mulu.w  d1,d0
        move.b  ($0001D08C.l,d0.l),d0           ; CAL_PLATFORM_OPTIONS_ETC[d0].electronic_throttle
        beq.b   .skip_platform_etc_tasks
        jsr     (FUN_00066462).l
        jsr     (FUN_0006718a).l

.skip_platform_etc_tasks:
        jsr     (FUN_0007c15e).l

        tst.b   ($0000C9C6).l                   ; DAT_0000c9c6
        beq.b   .check_etc_cranking_flag
        jsr     (FUN_0006b048).l

.check_etc_cranking_flag:
        tst.b   d0
        beq.b   .skip_etc_cranking_flag
        jsr     (etc_update_cranking_periodic_flag).l

.skip_etc_cranking_flag:
        jsr     (handle_reverse_lockout_and_cags).l
        jsr     (diag_monitor_gatekeeper_04528e).l
        jsr     (shift_light_update_control).l
        jsr     (tr_switch_diagnose_circuit).l
        jsr     (monitor_alternator_charging_system_p1637_p1638).l
        jsr     (idle_control_executive_100ms).l
        jsr     (tach_update_pullup_output).l
        jsr     (fuel_pump_relay_update_control).l
        jsr     (clutch_switch_diagnose_executive).l
        jsr     (ac_diagnostics_executive).l
        jsr     (iac_run_idle_and_intrusive_airflow_diagnostics).l
        jsr     (evap_vent_valve_update_pwm).l

        tst.b   (DIAGNOSTIC_ENABLERS_RAM+$28).w ; field40_0x28 ($FFFF98D2)
        beq.b   .skip_diag_28
        tst.b   ($FFFFA2AA).w                   ; DAT_ffffa2aa
        beq.b   .skip_diag_28
        moveq   #$1C,d0
        jsr     (FUN_0007569e).l

.skip_diag_28:
        tst.b   (DIAGNOSTIC_ENABLERS_RAM+$29).w ; field41_0x29 ($FFFF98D3)
        beq.b   .skip_diag_29
        btst.b  #0,(NVRAM_SECURITY_AND_FAULT_STATUS_FLAGS).w
        bne.b   .skip_diag_29
        tst.b   ($FFFF840C).w                   ; DAT_ffff840c
        beq.b   .skip_diag_29
        jsr     (FUN_00073468).l

.skip_diag_29:
        move.b  #$20,($FFFF88E2).w              ; DAT_ffff88e2

        tst.b   ($FFFFA600).w                   ; DAT_ffffa600
        beq.b   .check_aed_signature
        jsr     (FUN_00070682).l
        bra.b   .post_aed_check

.check_aed_signature:
        cmpi.l  #$4145442A,($00094000).l        ; 'AED*' signature check at $00094000
        bne.b   .no_aed_signature
        jsr     (FUN_00072e2c).l
        bra.b   .post_aed_check

.no_aed_signature:
        jsr     (FUN_0007b1ee).l

.post_aed_check:
        jsr     (FUN_00026b68).l
        jsr     (FUN_0005abae).l

        ; 200ms sub-task prescaler (runs every 2nd 100ms tick: 1 -> 0)
        move.b  (EXEC_03_200MS_PRESCALER_COUNTER).w,d3
        bne.b   .skip_200ms

        tst.b   (DIAGNOSTIC_ENABLERS_RAM+$38).w ; field56_0x38 ($FFFF98E2)
        beq.b   .check_200ms_ckp_diag
        cmp.b   (PCM_STATUS).w,d2               ; D2 = $03 (#EngineRunning)
        bne.b   .check_200ms_ckp_diag
        jsr     (FUN_000652f6).l
        jsr     (FUN_0006533a).l

.check_200ms_ckp_diag:
        tst.b   (DIAGNOSTIC_ENABLERS_RAM+$0B).w ; field11_0xb ($FFFF98B5)
        beq.b   .run_200ms_class2
        jsr     (diagnose_ckp_cranking_progress_p0335).l

.run_200ms_class2:
        moveq   #$06,d0                         ; Class 2 200ms periodic task ID
        jsr     (run_class2_communication_periodic_tasks).l
        move.b  #$01,(EXEC_03_200MS_PRESCALER_COUNTER).w
        bra.b   .return

.skip_200ms:
        subq.b  #1,d3
        move.b  d3,(EXEC_03_200MS_PRESCALER_COUNTER).w

.return:
        move.w  #$0020,(EXEC_03_TASK_WATCHDOG_SIGNATURE).w
        movem.l (sp)+,d0-d2/d6
        rts