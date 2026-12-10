cpu     cpu32
        section code,code
        org     $00027EEE

        INCLUDE "p01.i"


; ==============================================================================
; Main Engine Loop - Cylinder-Event Executive (Crank/Cam Synchronous)
; - Cylinder Event State & Dynamic Airmass
; - Fuel / Spark Commit & TPU Parameter RAM Scheduling
; - Cylinder-Sliced Fuel/Spark Setup (Jump Table @ $0007F66A)
; - Per-Cylinder Misfire Monitor & Hysteresis Window
; Original Address: $00027EEE - $000281A6
; Target Assembler: vasmm68k_mot -m68336
; ==============================================================================

entry_point:
        link.w  a6,#-2
        movem.l d0/a0-a1,-(sp)

        tst.b   (ADC_FAILED_FLAG).w
        beq.b   .normal_cylinder_event
        jsr     (spark_update_tpu_dwell_and_channel_state).l
        bra.w   .exit_hook

.normal_cylinder_event:
        jsr     (engine_update_cylinder_event_state_1).l
        jsr     (engine_update_cylinder_event_state_2).l
        jsr     (engine_update_cylinder_event_state_3).l
        jsr     (engine_update_cylinder_event_state_4).l
        jsr     (battery_read_and_scale_ignition_voltage).l
        jsr     (map_read_and_scale_sensor).l
        jsr     (throttle_read_and_scale_non_etc_tps).l
        jsr     (airmass_calculate_dynamic_cylinder).l
        jsr     (knock_update_control_and_retard).l

        tst.b   (SPARK_CYLINDER_SLICING_ACTIVE).w
        bne.b   .clamp_and_commit_dwell
        jsr     (spark_calculate_coil_dwell_times).l

.clamp_and_commit_dwell:
        ; Clamp clamped/primary/base coil dwell times to $7FFF and write TPU channel 10 params
        move.w  (SPARK_CLAMPED_COIL_DWELL_TIME).w,d3
        cmpi.w  #$7FFF,d3
        bls.b   .write_tpu_dwell_1
        move.w  #$7FFF,d3
.write_tpu_dwell_1:
        move.w  d3,(TPU_CHANNEL_10_PARAM_1).w

        move.w  (SPARK_PRIMARY_COIL_DWELL_TIME).w,d3
        cmpi.w  #$7FFF,d3
        bls.b   .write_tpu_dwell_0
        move.w  #$7FFF,d3
.write_tpu_dwell_0:
        move.w  d3,(TPU_CHANNEL_10_PARAM_0).w

        move.w  (SPARK_BASE_COIL_DWELL_TIME).w,d3
        cmpi.w  #$7FFF,d3
        bls.b   .write_tpu_dwell_dur
        move.w  #$7FFF,d3
.write_tpu_dwell_dur:
        move.w  d3,(TPU_SPARK_DWELL_DURATION_PARAM).w

        jsr     (spark_calculate_final_commanded_and_slew_rate).l
        move.w  (SPARK_FINAL_COMMANDED_ADVANCE).w,d0
        jsr     (spark_program_tpu_trigger_angle).l

        ; One-time TPU spark reference angle & cylinder count sync initialization (bit 5 of $FFFFE09C)
        move.w  (TPU_SPARK_CHANNEL_STATUS_FLAGS).w,d3
        btst.l  #5,d3
        bne.b   .fuel_and_spark_setup
        move.b  (CURRENT_FIRING_CYLINDER_INDEX).w,d3
        moveq   #$08,d0
        cmp.b   d3,d0
        beq.b   .fuel_and_spark_setup
        cmp.b   (PREVIOUS_FIRING_CYLINDER_INDEX).w,d3
        bne.b   .fuel_and_spark_setup

        move.w  (TPU_CRANK_BASE_ANGLE_COUNTER).w,d3
        movea.w #$7FFF,a0
        add.w   a0,d3
        move.w  d3,(TPU_SPARK_REFERENCE_ANGLE_A).w
        move.w  (TPU_CRANK_BASE_ANGLE_COUNTER).w,d3
        add.w   a0,d3
        move.w  d3,(TPU_SPARK_REFERENCE_ANGLE_B).w

        movea.w #$0001,a1
        move.w  a1,(TPU_SPARK_TRIGGER_ENABLE_PARAM).w
        clr.w   (TPU_CRANK_SYNC_OFFSET_PARAM).w
        move.w  d0,(TPU_CYLINDER_COUNT_PARAM_B).w
        move.w  d0,(TPU_CYLINDER_COUNT_PARAM_A).w

        move.w  (TPU_SPARK_CHANNEL_STATUS_FLAGS).w,d3
        ori.w   #$0020,d3
        move.w  d3,(TPU_SPARK_CHANNEL_STATUS_FLAGS).w

.fuel_and_spark_setup:
        ; When SPARK_CYLINDER_SLICING_ACTIVE == 0, run all setup routines every cylinder event
        tst.b   (SPARK_CYLINDER_SLICING_ACTIVE).w
        bne.b   .sliced_cylinder_dispatch

        tst.b   (FUEL_TPU_CHANNEL_INIT_REQUEST_FLAG).w
        bne.b   .unsliced_calc_tasks
        bclr.b  #0,(TPU_CHANNEL_INTERRUPT_STATUS_REGISTER_LOW).w
        move.w  (TPU_CHANNEL_INTERRUPT_ENABLE_REGISTER).w,-2(a6)
        bset.b  #0,-1(a6)
        move.w  -2(a6),(TPU_CHANNEL_INTERRUPT_ENABLE_REGISTER).w

.unsliced_calc_tasks:
        jsr     (fuel_calculate_scaled_injector_flow_rate).l
        jsr     (spark_calculate_dwell_or_duty_cycle).l
        jsr     (fuel_calculate_transient_impact_fraction).l
        jsr     (fuel_calculate_transient_evaporation_factor).l

.check_pe_multiplier:
        cmpi.b  #$01,(FUEL_LOOP_MODE).w         ; #ClosedLoop ($01)
        beq.b   .switch_default
        jsr     (fuel_calculate_power_enrichment_multiplier).l
        bra.b   .switch_default

        ; ----------------------------------------------------------------------
        ; Cylinder-Sliced Dispatch via Jump Table @ $0007F66A (8 entries, 0..7)
        ; NOTE: Keep case_0..case_7 at fixed ROM offsets if linking against
        ;       the stock jump table at $0007F66A:
        ;         dc.l case_0 ; [$0007F66A] -> $00028042
        ;         dc.l case_1 ; [$0007F66E] -> $00028062
        ;         dc.l case_2 ; [$0007F672] -> $00028064
        ;         dc.l case_3 ; [$0007F676] -> $0002806C
        ;         dc.l case_4 ; [$0007F67A] -> $00028074
        ;         dc.l case_5 ; [$0007F67E] -> $00028074
        ;         dc.l case_6 ; [$0007F682] -> $00028076
        ;         dc.l case_7 ; [$0007F686] -> $0002807E
        ; ----------------------------------------------------------------------
.sliced_cylinder_dispatch:
        clr.w   d3
        move.b  (CURRENT_FIRING_CYLINDER_INDEX).w,d3
        cmpi.w  #$0007,d3
        bhi.b   .switch_default
        movea.l ($0007F66A.l,d3.w*4),a2         ; switchdataD_0007f66a[d3]
        jmp     (a2)

.case_0:                                         ; FIXED TARGET @ $00028042 (jump table [0])
        tst.b   (FUEL_TPU_CHANNEL_INIT_REQUEST_FLAG).w
        bne.b   .switch_default
        bclr.b  #0,(TPU_CHANNEL_INTERRUPT_STATUS_REGISTER_LOW).w
        move.w  (TPU_CHANNEL_INTERRUPT_ENABLE_REGISTER).w,-2(a6)
        bset.b  #0,-1(a6)
        move.w  -2(a6),(TPU_CHANNEL_INTERRUPT_ENABLE_REGISTER).w
        bra.b   .switch_default

.case_1:                                         ; FIXED TARGET @ $00028062 (jump table [1])
        bra.b   .check_pe_multiplier

.case_2:                                         ; FIXED TARGET @ $00028064 (jump table [2])
        jsr     (fuel_calculate_transient_impact_fraction).l
        bra.b   .switch_default

.case_3:                                         ; FIXED TARGET @ $0002806C (jump table [3])
        jsr     (fuel_calculate_transient_evaporation_factor).l
        bra.b   .switch_default

.case_4:                                         ; FIXED TARGET @ $00028074 (jump table [4])
.case_5:                                         ; FIXED TARGET @ $00028074 (jump table [5])
        bra.b   .switch_default

.case_6:                                         ; FIXED TARGET @ $00028076 (jump table [6])
        jsr     (fuel_calculate_scaled_injector_flow_rate).l
        bra.b   .switch_default

.case_7:                                         ; FIXED TARGET @ $0002807E (jump table [7])
        jsr     (spark_calculate_dwell_or_duty_cycle).l
        ; falls through into .switch_default @ $00028084

.switch_default:
        ; Update PE temperature/gear modifiers on first cylinder of each bank (cyl 0 & cyl 4)
        move.b  (CURRENT_FIRING_CYLINDER_INDEX).w,d3
        beq.b   .first_cylinder_per_bank
        cmpi.b  #$04,d3
        bne.b   .fuel_commit

.first_cylinder_per_bank:
        cmpi.b  #$01,(FUEL_LOOP_MODE).w         ; #ClosedLoop ($01)
        beq.b   .update_pe_gear_mod
        jsr     (fuel_update_power_enrichment_temperature_modifier).l

.update_pe_gear_mod:
        jsr     (fuel_update_power_enrichment_gear_modifier).l

.fuel_commit:
        jsr     (fuel_arbitrate_commanded_equivalence_ratio).l
        jsr     (spark_initialize_tpu_channel_param_b).l
        jsr     (fuel_calculate_dfco_exit_enrichment_and_cutoff).l
        jsr     (fuel_arbitrate_cylinder_cut_and_torque_ratio).l
        jsr     (fuel_calculate_cylinder_mass_and_wall_wetting).l
        jsr     (fuel_calculate_bank_injector_pulsewidths).l
        jsr     (fuel_update_tpu_cylinder_pulsewidths).l
        jsr     (engine_increment_cranking_revolution_counter).l

        ; Overtemperature cylinder-cut state check on cylinder index 5
        cmpi.b  #$05,(CURRENT_FIRING_CYLINDER_INDEX).w
        bne.b   .check_oil_life
        jsr     (fuel_update_overtemperature_cylinder_cut_state).l

.check_oil_life:
        cmpi.b  #$03,(PCM_STATUS).w             ; #EngineRunning ($03)
        bne.b   .check_knock_filter
        jsr     (oil_life_check_and_update_accumulators).l

.check_knock_filter:
        tst.b   (DIAGNOSTIC_ENABLE_KNOCK_SENSORS_FLAG).w
        beq.b   .misfire_tooth_error_learn
        jsr     (knock_filter_sensor_2_adc_counts).l

.misfire_tooth_error_learn:
        jsr     (misfire_accumulate_tooth_error_learn_periods).l
        tst.b   (CURRENT_FIRING_CYLINDER_INDEX).w
        bne.b   .misfire_monitor_window
        jsr     (misfire_process_tooth_error_learn_state).l

.misfire_monitor_window:
        tst.b   (DIAGNOSTIC_ENABLE_MISFIRE_MONITOR_FLAG).w
        beq.b   .check_cmp_diagnostic

        tst.b   (MISFIRE_MONITOR_RPM_WINDOW_ACTIVE_FLAG).w
        beq.b   .check_misfire_enable_rpm

        ; Currently active: disable and reset all misfire counters if RPM >= disable threshold
        move.w  (RPM_5_12).w,d3
        cmp.w   (MISFIRE_MONITOR_DISABLE_MIN_RPM_5_12).w,d3
        bcs.b   .run_misfire_roughness

        clr.b   (MISFIRE_MONITOR_RPM_WINDOW_ACTIVE_FLAG).w
        clr.l   (MISFIRE_CYLINDER_EVENT_COUNTERS_HIGH).w
        clr.l   (MISFIRE_CYLINDER_EVENT_COUNTERS).w
        clr.l   (MISFIRE_OPPOSED_PAIR_EVENT_COUNTERS).w
        clr.b   (MISFIRE_INHIBITED_EVENT_COUNTER).w
        clr.b   (MISFIRE_RESET_STATE_BYTE_1).w
        clr.b   (MISFIRE_VALID_EVENT_COUNTER).w
        clr.b   (MISFIRE_RESET_STATE_BYTE_2).w
        clr.b   (MISFIRE_CONSECUTIVE_PEAK_COUNTER).w
        clr.b   (MISFIRE_CONSECUTIVE_CLEAR_COUNTER).w
        clr.b   (MISFIRE_UNINHIBITED_WINDOW_EVENT_COUNTER).w
        move.b  #$FF,(MISFIRE_ACTIVE_CYLINDER_FAULT_CODE).w
        bclr.b  #5,(MISFIRE_DETECTION_STATUS_FLAGS).w
        jsr     (misfire_enforce_minimum_inhibit_holdoff).l
        bra.b   .run_misfire_roughness

.check_misfire_enable_rpm:
        ; Currently inactive: enable if RPM < enable threshold
        move.w  (RPM_5_12).w,d3
        cmp.w   (MISFIRE_MONITOR_ENABLE_MAX_RPM_5_12).w,d3
        bcc.b   .run_misfire_roughness
        move.b  #$01,(MISFIRE_MONITOR_RPM_WINDOW_ACTIVE_FLAG).w

.run_misfire_roughness:
        tst.b   (MISFIRE_MONITOR_RPM_WINDOW_ACTIVE_FLAG).w
        beq.b   .check_cmp_diagnostic
        jsr     (misfire_update_crank_period_and_roughness_buffers).l

.check_cmp_diagnostic:
        tst.b   (DIAGNOSTIC_ENABLE_CMP_SENSOR_FLAG).w
        beq.b   .exit_hook
        jsr     (cmp_check_rpm_and_run_sensor_diagnostic).l

.exit_hook:
        move.b  #$30,(TPU_EVENT_COMPLETION_STATUS_CODE).w
        tst.b   (CAL_TPU_EVENT_COMPLETION_MODE_FLAG).l
        beq.b   .return
        move.b  #$32,(TPU_EVENT_COMPLETION_STATUS_CODE).w

.return:
        movem.l (sp)+,d0/a0-a1
        unlk    a6
        rts