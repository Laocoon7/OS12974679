cpu     cpu32
        section code,code
        org     $0002879A

        INCLUDE "p01.i"


; ==============================================================================
; Main Engine Loop - 50ms / 250ms Periodic Executive
; - Power Enrichment
; - Speed / Rev Limiter
; - AIR Pump
; - 4L60E Pressure & Torque Converter Clutch
; Original Address: $0002879A - $00028974
; Target Assembler: vasmm68k_mot -m68336
; ==============================================================================

entry_point:
        move.l  d0,-(sp)

        tst.b   (ADC_FAILED_FLAG).w
        bne.w   .return

        jsr     (ckp_check_stall_timeout_and_reset_tpu).l
        jsr     (ckp_zero_rpm_if_signal_invalid).l
        jsr     (airflow_calculate_maf_cranking_and_prestart).l
        jsr     (trans_update_pe_modifier_cooler_pwm_and_manual_tft).l
        jsr     (escl_column_lock_fuel_permit_handler).l
        jsr     (vehicle_speed_limiter_evaluate_fuel_cutoff).l
        jsr     (fuel_update_power_and_hot_enrichment).l
        jsr     (ltft_supervisory_and_fault_reset_manager).l
        jsr     (air_injection_task_main).l
        jsr     (evap_purge_enable_supervisor).l
        jsr     (evap_ftp_sensor_acquire_and_filter).l

        moveq   #$04,d0                         ; Class 2 50ms periodic task ID
        jsr     (run_class2_communication_periodic_tasks).l

        ; Check platform ETC option: CAL_PLATFORM_OPTIONS_ETC[CAL_PLATFORM * 10].electronic_throttle
        clr.w   d3
        move.b  (CAL_PLATFORM).l,d3
        mulu.w  #$000A,d3
        tst.b   ($0001D08C.l,d3.l)              ; CAL_PLATFORM_OPTIONS_ETC[d3].electronic_throttle
        beq.b   .skip_etc_vss_accel
        jsr     (vss_accel_and_tcs_torque_ramp_task).l

.skip_etc_vss_accel:
        jsr     (iac_update_negative_tps_transient_wrapper).l
        jsr     (pto_supervisory_and_diag_mask_task).l

        cmpi.b  #$02,(CAL_TRANSMISSION_TYPE).l  ; #Manual ($02)
        beq.w   .manual_transmission

        ; Automatic transmission (4L60E / 4L80E) line pressure, TCC & TFT tasks
        jsr     (FUN_0004ec76).l
        jsr     (tft_read_adc_filter_and_update_sensor_state).l
        jsr     (FUN_00048250).l
        jsr     (FUN_000481dc).l
        jsr     (FUN_00048368).l
        jsr     (FUN_00045ca0).l
        jsr     (tft_run_rationality_and_overtemp_diagnostics).l
        jsr     (FUN_00046198).l

        tst.b   ($FFFFA600).w                   ; DAT_ffffa600
        beq.b   .check_trans_voltage
        jsr     ($000A5464).l                   ; SUB_000a5464

.check_trans_voltage:
        ; Scale IGNITION_VOLTS by (5 / 128) and verify within [$00016AB0..$00016AB1] window
        move.w  (IGNITION_VOLTS).w,d3
        mulu.w  #$0005,d3
        lsr.w   #7,d3
        cmp.b   ($00016AB0).l,d3                ; BYTE_00016ab0 (lower voltage threshold)
        bls.w   .manual_transmission
        cmp.b   ($00016AB1).l,d3                ; BYTE_00016ab1 (upper voltage threshold)
        bcc.w   .manual_transmission

        jsr     (FUN_0004d5ba).l

        btst.b  #2,(PTO_STATUS_FLAGS).w
        beq.b   .trans_diagnostics
        tst.b   ($0001BF30).l                   ; DAT_0001bf30
        bne.b   .trans_post_diag

.trans_diagnostics:
        jsr     (tft_diagnose_circuit_high_and_low_dtc).l

        btst.b  #0,(TRANSMISSION_DIAGNOSTIC_ENABLE_FLAGS).w
        beq.b   .skip_trans_solenoid_diags
        jsr     (FUN_000490d2).l
        jsr     (FUN_00048d76).l
        tst.b   ($00016AB9).l                   ; DAT_00016ab9
        beq.b   .skip_trans_diag_1
        jsr     (FUN_00048f7c).l

.skip_trans_diag_1:
        tst.b   ($00016AC1).l                   ; DAT_00016ac1
        beq.b   .skip_trans_solenoid_diags
        jsr     (FUN_00048e7c).l

.skip_trans_solenoid_diags:
        jsr     (FUN_00049050).l
        jsr     (FUN_00048d08).l
        jsr     (FUN_00048d4c).l
        jsr     (FUN_0004927c).l
        jsr     (FUN_0004b81a).l
        jsr     (FUN_0004b742).l

        tst.b   (CAL_TRANS_ALT_TORQUE_ENABLE).l
        beq.b   .skip_alt_torque_task
        jsr     (FUN_0004bcb4).l

.skip_alt_torque_task:
        jsr     (FUN_0004ccac).l

        tst.b   ($00016ABA).l                   ; DAT_00016aba
        beq.b   .trans_post_diag
        jsr     (FUN_000724fe).l

.trans_post_diag:
        jsr     (FUN_00048a4a).l

.manual_transmission:
        jsr     (abuse_mgmt_evaluate_and_limit).l

        tst.b   (DIAGNOSTIC_ENABLERS_RAM+$0B).w ; field11_0xb ($FFFF98B5)
        beq.b   .skip_diag_0b
        jsr     (FUN_0005972a).l

.skip_diag_0b:
        jsr     (vtd_update_security_and_fuel_permit).l

        ; 250ms sub-task prescaler (runs every 5th 50ms tick: 4 -> 3 -> 2 -> 1 -> 0)
        move.b  (EXEC_02_250MS_PRESCALER_COUNTER).w,d3
        bne.b   .decrement_prescaler

        jsr     (fls_update_reference_adc_trims).l
        jsr     (fls_execute_diagnostic_task_group).l

        cmpi.b  #$03,(PCM_STATUS).w             ; #EngineRunning ($03)
        bne.b   .skip_knock_noise_floor
        jsr     (knock_update_noise_floor_intensity_stage).l

.skip_knock_noise_floor:
        jsr     (brake_diagnose_switch_rationality).l
        jsr     (coolant_diagnose_low_level_switch).l
        jsr     (fan_control_primary_and_secondary_fans).l

        move.b  #$04,(EXEC_02_250MS_PRESCALER_COUNTER).w
        bra.b   .return

.decrement_prescaler:
        subq.b  #1,d3
        move.b  d3,(EXEC_02_250MS_PRESCALER_COUNTER).w

.return:
        move.w  #$0010,(EXEC_02_TASK_WATCHDOG_SIGNATURE).w
        move.l  (sp)+,d0
        rts