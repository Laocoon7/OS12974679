cpu     cpu32
        section code,code
        org     $0002861A

        INCLUDE "p01.i"


; ==============================================================================
; Main Engine Loop - 25ms Periodic Executive
; - Throttle 4-Sample Ring Buffer
; - Cranking / Running Hooks
; - 4L60E Shift Logic
; Original Address: $0002861A - $00028798
; Target Assembler: vasmm68k_mot -m68336
; ==============================================================================

entry_point:
        movem.l d0-d2/d6,-(sp)

        tst.b   (ADC_FAILED_FLAG).w
        bne.w   .return

        jsr     (trans_update_gear_and_skip_shift_state).l

        ; Save current ring buffer slot value into THROTTLE_RING_BUFFER_PREVIOUS_SAMPLE
        move.w  (THROTTLE_RING_BUFFER_INDEX).w,d3
        andi.w  #$00FF,d3
        move.w  (THROTTLE_SAMPLE_RING_BUFFER_4X.w,d3.w*2),(THROTTLE_RING_BUFFER_PREVIOUS_SAMPLE).w

        ; Reload index into A2 as destination slot pointer
        move.w  (THROTTLE_RING_BUFFER_INDEX).w,d3
        andi.w  #$00FF,d3
        movea.w d3,a2

        ; Select throttle source based on platform ETC option
        clr.w   d3
        move.b  (CAL_PLATFORM).l,d3
        moveq   #$0A,d1
        mulu.w  d1,d3
        tst.b   ($0001D08C.l,d3.l)              ; CAL_PLATFORM_OPTIONS_ETC[d3].electronic_throttle
        beq.b   .use_cable_tps

        clr.l   d3
        move.w  (ETC_FILTERED_THROTTLE_POSITION).w,d3
        bra.b   .scale_throttle

.use_cable_tps:
        clr.l   d3
        move.w  (TPS_VALUE).w,d3

.scale_throttle:
        ; Scale sample by (32 / 5) and clamp to signed 16-bit max ($7FFF)
        asl.l   #5,d3
        divu.w  #$0005,d3
        cmpi.w  #$7FFF,d3
        bls.b   .store_sample
        move.w  #$7FFF,d3

.store_sample:
        ; move.w  d3,(THROTTLE_SAMPLE_RING_BUFFER_4X.w,a2.w*2)
        dc.w $3F83, $A3A0, $9B56

        ; Advance and wrap 4-sample ring buffer index (0..3); leaves D2 = $03
        move.w  (THROTTLE_RING_BUFFER_INDEX).w,d3
        addq.w  #1,d3
        move.w  d3,(THROTTLE_RING_BUFFER_INDEX).w
        moveq   #$03,d2
        cmp.w   d3,d2
        bcc.b   .check_trans_type
        clr.w   (THROTTLE_RING_BUFFER_INDEX).w

.check_trans_type:
        moveq   #$02,d6                         ; #Manual ($02); D6 stays $02 through end of routine
        cmp.b   (CAL_TRANSMISSION_TYPE).l,d6
        beq.b   .manual_transmission

        ; Automatic transmission (4L60E / 4L80E) 25ms shift & solenoid tasks
        jsr     (FUN_0004690c).l
        jsr     (FUN_000484c6).l
        jsr     (FUN_00048472).l
        jsr     (FUN_0004e150).l
        jsr     (FUN_000487f6).l
        tst.b   ($00016AC1).l                   ; DAT_00016ac1
        beq.b   .skip_trans_opt_task
        jsr     (FUN_00045550).l

.skip_trans_opt_task:
        jsr     (FUN_000469a0).l
        jsr     (trans_pi_ctrl_update_setpoint_and_state).l
        jsr     (FUN_0004838e).l
        jsr     (trans_arbitrate_shift_spark_retard).l

.manual_transmission:
        move.l  d2,d0                           ; D0 = $03 (Class 2 25ms task ID)
        jsr     (run_class2_communication_periodic_tasks).l
        jsr     (rpm_update_filtered_value).l

        ; Run ETC speed/RPM governors if platform uses ETC (D1 still = $0A)
        clr.w   d3
        move.b  (CAL_PLATFORM).l,d3
        mulu.w  d1,d3
        tst.b   ($0001D08C.l,d3.l)              ; CAL_PLATFORM_OPTIONS_ETC[d3].electronic_throttle
        beq.b   .skip_etc_governors
        jsr     (etc_update_vss_governor_pid).l
        jsr     (etc_update_rpm_governor_pid).l

.skip_etc_governors:
        jsr     (compute_driveline_torque_limit_spark_retard).l

        ; Knock sensor processing active only when PCM_STATUS == $03 (D2 = EngineRunning)
        cmp.b   (PCM_STATUS).w,d2
        bne.b   .skip_knock_processing
        jsr     (knock_update_tpu_sync_enable_flag).l
        jsr     (knock_update_sensor_diagnostic_and_octane_learn).l
        jsr     (knock_update_hardware_filters_and_windows).l

.skip_knock_processing:
        jsr     (check_tps_tip_in_knock_blanking).l
        jsr     (spark_update_cylinder_kill_test_override).l
        jsr     (crank_update_clear_flood_mode_detection).l
        jsr     (idle_arbitrate_scantool_and_evap_overrides).l
        jsr     (idle_check_pcm_status_and_update_airflow_learn).l

        tst.b   (DIAGNOSTIC_ENABLERS_RAM+$27).w ; field39_0x27 ($FFFF98D1)
        beq.b   .skip_o2_heaters
        jsr     (diag_update_o2_sensor_heaters).l

.skip_o2_heaters:
        tst.b   (DIAGNOSTIC_ENABLERS_RAM+$16).w ; field22_0x16 ($FFFF98C0)
        beq.b   .skip_cat_enables
        jsr     (diag_update_catalyst_monitor_enable_conditions).l

.skip_cat_enables:
        jsr     (diag_update_operating_condition_stability_flags).l

        ; AIR pump relay control active when PCM_STATUS == $02 (D6 = $02)
        cmp.b   (PCM_STATUS).w,d6
        bne.b   .skip_air_pump
        jsr     (air_pump_update_relay_output_control).l

.skip_air_pump:
        jsr     (mil_update_flash_and_blink_control).l
        jsr     (mil_latch_brake_and_tcs_diagnostic_inputs).l
        jsr     (skip_shift_execute_platform_logic).l
        jsr     (pto_execute_scheduled_tasks).l

.return:
        move.w  #$0008,(TASK_25MS_ADC_FAULT_EXIT_CODE).w
        movem.l (sp)+,d0-d2/d6
        rts