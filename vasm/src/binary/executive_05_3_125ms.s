cpu     cpu32
        section code,code
        org     $000281A8

        INCLUDE "p01.i"


; ==============================================================================
; Main Engine Loop - 3.125ms Fast Periodic Executive
; - RTOS Base Tick Timers & Task Alive Watchdogs
; - Y-Body ETC Inner Servo & Authority Arbitration
; - CPU Load Measurement
; Original Address: $000281A8 - $00028406
; Target Assembler: vasmm68k_mot -m68336
; ==============================================================================

entry_point:
        link.w  a6,#-4
        movem.l d0-d2/a0,-(sp)

        ; 3-phase sub-scheduler (0 -> 2 -> 1 -> 0 across 3.125ms ticks = 9.375ms period)
        move.b  (EXEC_3_125MS_PHASE_COUNTER).w,d0
        bne.b   .check_phase_2

        ; --- Phase 0: Y-Body ETC Inner Servo & TCS Authority ---
        tst.b   (ADC_FAILED_FLAG).w
        bne.b   .reset_phase_counter

        clr.w   d3
        move.b  (CAL_PLATFORM).l,d3
        moveq   #$0A,d1
        mulu.w  d1,d3
        tst.b   ($0001D08C.l,d3.l)              ; CAL_PLATFORM_OPTIONS_ETC[d3].electronic_throttle
        beq.b   .run_tcs_cyl_cut

        jsr     (tcs_clear_ebcm_diagnostic_flags).l
        jsr     (update_etc_pedal_and_tcs_limits).l
        jsr     (arbitrate_etc_throttle_authority).l
        moveq   #$01,d0
        jsr     (etc_handle_nvram_fault_shutdown).l

        ; Run on even mod-6 subphases (every 2nd Phase-0 execution = 18.75ms)
        move.b  (EXEC_3_125MS_SUBPHASE_MOD6_COUNTER).w,d3
        andi.b  #$01,d3
        bne.b   .check_mod6_zero
        jsr     (driveline_monitor_speed_slip_and_ltft).l

.check_mod6_zero:
        ; Run when mod-6 counter == 0 (every 6th Phase-0 execution = 56.25ms)
        tst.b   (EXEC_3_125MS_SUBPHASE_MOD6_COUNTER).w
        bne.b   .advance_mod6_counter
        jsr     (record_torque_and_tcs_diagnostic_buffer).l

.advance_mod6_counter:
        move.b  (EXEC_3_125MS_SUBPHASE_MOD6_COUNTER).w,d3
        addq.b  #1,d3
        andi.l  #$000000FF,d3
        divul.l #$00000006,d4:d3                ; D4 = (D3 + 1) mod 6
        move.b  d4,(EXEC_3_125MS_SUBPHASE_MOD6_COUNTER).w

.run_tcs_cyl_cut:
        jsr     (allocate_tcs_cylinder_cut_and_retard).l

.reset_phase_counter:
        moveq   #$02,d1                         ; D1 stays $02 (#Manual) through $0002830E
        move.b  d1,(EXEC_3_125MS_PHASE_COUNTER).w
        bra.b   .service_rtos_watchdogs

.check_phase_2:
        ; --- Phase 2: PTO & Cruise Control State Machine ---
        moveq   #$02,d1                         ; D1 stays $02 (#Manual) through $0002830E
        cmp.b   d0,d1
        bne.b   .decrement_phase_counter
        tst.b   (ADC_FAILED_FLAG).w
        bne.b   .decrement_phase_counter

        jsr     (pto_executive_task).l

        clr.w   d3
        move.b  (CAL_PLATFORM).l,d3
        moveq   #$0A,d2
        mulu.w  d2,d3
        tst.b   ($0001D08C.l,d3.l)              ; CAL_PLATFORM_OPTIONS_ETC[d3].electronic_throttle
        beq.b   .decrement_phase_counter
        jsr     (cruise_update_state_machine_and_switch_diags).l

.decrement_phase_counter:
        subq.b  #1,d0
        move.b  d0,(EXEC_3_125MS_PHASE_COUNTER).w

.service_rtos_watchdogs:
        ; Decrement RTOS task alive downcounters [1..5] ($FFFFA682..$FFFFA68A); halt if any expired
        tst.b   (ADC_FAILED_FLAG).w
        bne.b   .core_3_125ms_tasks

        moveq   #$01,d3
.watchdog_loop:
        clr.l   d0
        move.b  d3,d0
        move.w  ($FFFFA680.w,d0.w*2),d4         ; RTOS_TASK_ALIVE_DOWNCOUNTERS[d0]
        bne.b   .decrement_task_counter
        jsr     (full_stop).l

.decrement_task_counter:
        movea.l d4,a0
        subq.w  #1,a0
        ; move.w  a0,($FFFFA680.w,d0.w*2)         ; RTOS_TASK_ALIVE_DOWNCOUNTERS[d0]
        dc.w $3F88, $03A0, $A680
        addq.w  #1,d3
        cmpi.w  #$0005,d3
        bls.b   .watchdog_loop

        jsr     (service_all_watchdogs).l

.core_3_125ms_tasks:
        jsr     (exec_accumulate_runtime_ticks).l
        jsr     (io_sync_ports_and_debounce_discrete_inputs).l

        ; Read brake switch bit 6 from discrete I/O port struct (active-low -> BRAKE_SWITCH_ACTIVE)
        movea.l (PTR_IO_BANK_C_STATUS_STRUCT).l,a0         ; -> $00FFBF5A
        move.l  a0,d0
        bne.b   .read_brake_switch
        jsr     (full_stop).l

.read_brake_switch:
        clr.b   d3
        btst.b  #6,($0002,a0)                   ; ($00FFBF5C) bit 6
        bne.b   .store_brake_switch
        addq.b  #1,d3

.store_brake_switch:
        move.b  d3,(BRAKE_SWITCH_ACTIVE).w

        ; Set TRANSMISSION_TORQUE_REDUCTION_INHIBIT_FLAG = BRAKE_SWITCH_ACTIVE | (ETC ? TCS_BIT5 : 0)
        clr.w   d4
        move.b  (CAL_PLATFORM).l,d4
        mulu.w  #$000A,d4
        tst.b   ($0001D08C.l,d4.l)              ; CAL_PLATFORM_OPTIONS_ETC[d4].electronic_throttle
        beq.b   .store_tm_inhibit_no_etc
        btst.b  #5,(TCS_EBCM_DIAGNOSTIC_FLAGS).w
        sne     d4
        neg.b   d4                              ; $FF -> $01, $00 -> $00
        or.b    d3,d4
        move.b  d4,(TRANSMISSION_TORQUE_REDUCTION_INHIBIT_FLAG).w
        bra.b   .check_adc_fault_fast_path

.store_tm_inhibit_no_etc:
        move.b  d3,(TRANSMISSION_TORQUE_REDUCTION_INHIBIT_FLAG).w

.check_adc_fault_fast_path:
        tst.b   (ADC_FAILED_FLAG).w
        beq.b   .run_fuel_and_spark_3_125ms
        jsr     (exec_service_watchdog_and_check_ign_voltage).l
        bra.w   .exit_hook

.run_fuel_and_spark_3_125ms:
        jsr     (ckp_validate_rpm_sync_status).l

        tst.b   (SPARK_CYLINDER_SLICING_ACTIVE).w
        beq.b   .check_auto_trans_input
        jsr     (spark_calculate_coil_dwell_times).l

.check_auto_trans_input:
        cmp.b   (CAL_TRANSMISSION_TYPE).l,d1    ; D1 = $02 (#Manual)
        beq.b   .check_diag_27
        moveq   #$7D,d0
        jsr     (read_discrete_input_switch).l
        move.b  d0,(TRANS_AUTO_DISCRETE_INPUT_7D_STATE).l

.check_diag_27:
        tst.b   (DIAGNOSTIC_ENABLERS_RAM+$27).w ; field39_0x27 ($FFFF98D1)
        beq.b   .update_fuel_and_spark
        jsr     (FUN_00062fb4).l

.update_fuel_and_spark:
        jsr     (fuel_update_rev_limiter_cutoff).l

        tst.b   (FUEL_TPU_CHANNEL_INIT_REQUEST_FLAG).w
        bne.b   .skip_tpu_fuel_spark_init
        jsr     (fuel_calculate_scaled_injector_flow_rate).l
        jsr     (spark_calculate_dwell_or_duty_cycle).l
        jsr     (spark_initialize_tpu_channel_param_b).l
        jsr     (fuel_update_cranking_and_prime_pulsewidth).l

.skip_tpu_fuel_spark_init:
        jsr     (pi_controller_update_pwm_ch14).l

        tst.b   (DIAGNOSTIC_ENABLERS_RAM+$28).w ; field40_0x28 ($FFFF98D2)
        beq.b   .check_diag_29
        tst.b   ($FFFFA2AA).w                   ; DAT_ffffa2aa
        bne.b   .check_diag_29
        moveq   #$70,d0
        jsr     (FUN_0007569e).l

.check_diag_29:
        tst.b   ($FFFFA2AA).w                   ; DAT_ffffa2aa
        beq.b   .calc_rpm_accel_and_cpu_load
        tst.b   (DIAGNOSTIC_ENABLERS_RAM+$29).w ; field41_0x29 ($FFFF98D3)
        beq.b   .calc_rpm_accel_and_cpu_load
        btst.b  #0,(NVRAM_SECURITY_AND_FAULT_STATUS_FLAGS).w
        bne.b   .calc_rpm_accel_and_cpu_load
        tst.b   ($FFFF840C).w                   ; DAT_ffff840c
        bne.b   .calc_rpm_accel_and_cpu_load
        jsr     (FUN_00073468).l

.calc_rpm_accel_and_cpu_load:
        jsr     (rpm_calc_moving_average_acceleration).l

        ; CPU Load Measurement Window (default $A0 = 160 ticks * 3.125ms = 500ms)
        move.b  (CPU_LOAD_SAMPLE_TICK_COUNTER).w,d3
        addq.b  #1,d3
        move.b  d3,(CPU_LOAD_SAMPLE_TICK_COUNTER).w
        cmp.b   (CAL_CPU_LOAD_SAMPLE_INTERVAL_TICKS).l,d3
        bne.b   .exit_hook

        clr.b   (CPU_LOAD_SAMPLE_TICK_COUNTER).w
        move.b  (CPU_LOAD_EVENT_COUNTER).w,(CPU_LOAD_LAST_EVENT_COUNT).w
        clr.b   (CPU_LOAD_EVENT_COUNTER).w

        move.w  (CPU_LOAD_ACCUMULATED_TICKS).w,d3
        bls.b   .zero_cpu_load_period
        andi.l  #$0000FFFF,d3
        asl.l   #8,d3
        asl.l   #8,d3
        divul.l (CAL_CPU_LOAD_REFERENCE_COUNT_PTR).l,d3:d3
        move.w  d3,(CKP_SYNC_EDGE_PERIOD_1).w
        clr.w   (CPU_LOAD_ACCUMULATED_TICKS).w
        bra.b   .update_min_period

.zero_cpu_load_period:
        clr.w   (CKP_SYNC_EDGE_PERIOD_1).w

.update_min_period:
        move.w  (CKP_SYNC_EDGE_PERIOD_1).w,d3
        cmp.w   (CKP_SYNC_EDGE_PERIOD_2).w,d3
        bcc.b   .exit_hook
        move.w  d3,(CKP_SYNC_EDGE_PERIOD_2).w

.exit_hook:
        jsr     (exec_call_aed_extension_hook).l
        clr.b   ($FFFF88E0).w                   ; DAT_ffff88e0
        tst.b   (CAL_TPU_EVENT_COMPLETION_MODE_FLAG).l
        beq.b   .return
        move.b  #$32,(TPU_EVENT_COMPLETION_STATUS_CODE).w

.return:
        movem.l (sp)+,d0-d2/a0
        unlk    a6
        rts