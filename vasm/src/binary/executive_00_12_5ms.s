cpu     cpu32
        section code,code
        org     $00028408

        INCLUDE "p01.i"


; ==============================================================================
; Main Engine Loop - 12.5ms Periodic Executive
; Original Address: $00028408 - $00028618
; Target Assembler: vasmm68k_mot -m68336
; ==============================================================================

entry_point:
        movem.l d0-d1,-(sp)

        tst.b   (ADC_FAILED_FLAG).w
        bne.w   .return

        jsr     (vtd_pwm).l
        jsr     (vss_update_vehicle_speed_and_odometer).l
        jsr     (update_rpm_history_array).l
        jsr     (compute_engine_torque_model).l
        jsr     (battery_read_and_scale_ignition_voltage).l
        jsr     (throttle_update_tps_and_zero_offset).l
        jsr     (read_map_sensor_and_calc_default_map).l
        jsr     (evap_read_and_scale_purge_flow_sensor).l
        jsr     (evap_process_purge_control).l
        jsr     (evap_diagnostic_monitors).l
        jsr     (adc_read_and_scale_analog_channels).l
        jsr     (pcm_update_operating_state_machine).l

        moveq   #$02,d0
        jsr     (run_class2_communication_periodic_tasks).l

        ; Check platform ETC option: CAL_PLATFORM_OPTIONS_ETC[CAL_PLATFORM * 10].electronic_throttle
        clr.w   d3
        move.b  (CAL_PLATFORM).l,d3
        moveq   #$0A,d1
        mulu.w  d1,d3
        tst.b   ($0001D08C.l,d3.l)              ; CAL_PLATFORM_OPTIONS_ETC[d3].electronic_throttle
        beq.b   .skip_etc_tm_diag
        tst.b   (CAL_TORQUE_MANAGEMENT_INHIBIT_MASK).l
        beq.b   .skip_etc_tm_diag
        jsr     (torque_management_diagnose_discrete_input_circuit).l

.skip_etc_tm_diag:
        jsr     (torque_management_update_shift_and_torque_limits).l
        jsr     (update_dfco_m6_shift_state).l
        jsr     (evaluate_closed_loop_mode).l
        jsr     (fuel_update_special_mode_eq_ratio_override_flag).l
        jsr     ($0002D966).l                   ; do_nothing (stub #1 @ $0002D966)
        jsr     (fuel_calculate_closed_loop_short_term_trim_multipliers).l
        jsr     (fuel_update_long_term_trim_cell_and_multipliers).l

        clr.b   d0
        jsr     (fuel_evaluate_special_mode_condition_by_index).l
        moveq   #$01,d0
        jsr     (fuel_evaluate_special_mode_condition_by_index).l

        jsr     (fuel_update_post_catalyst_trim_inhibit_flag).l
        jsr     (fuel_update_post_catalyst_trim_cell_index).l

        ; Bank 1 (index 0) post-catalyst O2 filtering & trims
        clr.b   d0
        jsr     (fuel_filter_rear_o2_sensor_voltage).l
        clr.b   d0
        jsr     (fuel_update_post_catalyst_trim_proportional).l
        clr.b   d0
        jsr     (fuel_update_post_catalyst_trim_integral).l

        ; Bank 2 (index 1) post-catalyst O2 filtering & trims
        moveq   #$01,d0
        jsr     (fuel_filter_rear_o2_sensor_voltage).l
        moveq   #$01,d0
        jsr     (fuel_update_post_catalyst_trim_proportional).l
        moveq   #$01,d0
        jsr     (fuel_update_post_catalyst_trim_integral).l

        jsr     (fuel_update_active_post_catalyst_trims).l
        jsr     (fuel_latch_front_o2_fault_flags).l
        jsr     (cruise_update_etc_control).l

        ; Check platform ETC option for cruise fault/cancel evaluation (D1 still = $0A)
        clr.w   d0
        move.b  (CAL_PLATFORM).l,d0
        mulu.w  d1,d0
        move.b  ($0001D08C.l,d0.l),d0           ; CAL_PLATFORM_OPTIONS_ETC[d0].electronic_throttle
        beq.b   .skip_cruise_fault_eval
        jsr     (cruise_evaluate_fault_and_cancel_conditions).l

.skip_cruise_fault_eval:
        cmpi.b  #$03,(PCM_STATUS).w             ; #EngineRunning ($03)
        bne.b   .not_running
        jsr     (spark_calculate_evap_purge_airflow_timer_modifier).l
        jsr     (spark_process_smoothing).l

.not_running:
        jsr     (main_air_conditioning_routine).l
        jsr     (update_transmission_range_clutch_and_iss_state).l

        cmpi.b  #$02,(CAL_TRANSMISSION_TYPE).l  ; #Manual ($02)
        beq.b   .manual_transmission

        ; Automatic transmission checks
        jsr     (trans_diagnose_range_switch_torque_rationality).l

        ; Scale IGNITION_VOLTS by (5 / 128) and check against calibration window [$00016AB0..$00016AB1]
        move.w  (IGNITION_VOLTS).w,d3
        mulu.w  #$0005,d3
        lsr.w   #7,d3
        cmp.b   ($00016AB0).l,d3                ; BYTE_00016ab0 (lower voltage threshold)
        bls.b   .manual_transmission
        cmp.b   ($00016AB1).l,d3                ; BYTE_00016ab1 (upper voltage threshold)
        bcc.b   .manual_transmission

        btst.b  #2,(PTO_STATUS_FLAGS).w
        beq.b   .check_alt_torque
        tst.b   ($0001BF30).l                   ; DAT_0001bf30
        bne.b   .manual_transmission

.check_alt_torque:
        tst.b   (CAL_TRANS_ALT_TORQUE_ENABLE).l
        beq.b   .manual_transmission
        jsr     (transmission_diagnose_input_speed_sensor_circuit_low).l

.manual_transmission:
        tst.b   d0
        beq.b   .skip_tcs_and_sim
        jsr     (tcs_update_communication_and_timeout_states).l
        jsr     (sim_diagnose_system_registers_integrity).l

.skip_tcs_and_sim:
        tst.b   (DIAGNOSTIC_ENABLE_KNOCK_SENSORS_FLAG).w
        beq.b   .skip_knock_diag
        jsr     ($0005B4A4).l                   ; do_nothing (stub #2 @ $0005B4A4)

.skip_knock_diag:
        tst.b   (DIAGNOSTIC_ENABLERS_RAM+$27).w ; field39_0x27 ($FFFF98D1)
        beq.b   .skip_diag_27
        jsr     ($00062FB2).l                   ; do_nothing (stub #3 @ $00062FB2)

.skip_diag_27:
        tst.b   (DIAGNOSTIC_ENABLERS_RAM+$1B).w ; field27_0x1b ($FFFF98C5)
        beq.b   .skip_steady_state
        jsr     (diag_evaluate_steady_state_operating_conditions).l

.skip_steady_state:
        tst.b   (DIAGNOSTIC_ENABLE_MASS_AIRFLOW_FLAG).w
        beq.b   .skip_maf_diag
        jsr     (airflow_diagnose_maf_circuit_range_key_on).l

.skip_maf_diag:
        tst.b   (DIAGNOSTIC_ENABLE_MISFIRE_MONITOR_FLAG).w
        beq.b   .skip_misfire_eval
        jsr     (misfire_evaluate_drivetrain_and_ac_inhibit_conditions).l

.skip_misfire_eval:
        tst.b   (DIAGNOSTIC_ENABLERS_RAM+$16).w ; field22_0x16 ($FFFF98C0)
        beq.b   .skip_cat_monitor
        jsr     (diag_catalyst_monitor_evaluate_preconditions).l
        jsr     (diag_catalyst_monitor_run_intrusive_o2_switch_test).l

.skip_cat_monitor:
        jsr     (iac_tac_12_5ms_airflow_control_main).l
        jsr     (brake_torque_management_evaluate_and_limit).l
        jsr     (diag_update_second_order_iir_filter).l
        jsr     (diag_run_rationality_sample_state_machine).l

.return:
        move.b  #$10,($FFFF88E1).w              ; DAT_ffff88e1
        move.w  #$0004,(RTOS_TASK_ALIVE_DOWNCOUNTERS).w
        movem.l (sp)+,d0-d1
        rts