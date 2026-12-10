cpu     cpu32
        section code,code
        org     $00028BD4

        INCLUDE "p01.i"


; ==============================================================================
; Main Engine Loop - 250ms / 500ms Periodic Executive
; - Engine Run-Time
; - Warm-Up Timer
; - Slow ETC Monitor
; - Gated OBDII Diagnostics
; Original Address: $00028BD4 - $00028D9C
; Target Assembler: vasmm68k_mot -m68336
; ==============================================================================

entry_point:
        movem.l d0-d2,-(sp)

        tst.b   (ADC_FAILED_FLAG).w
        bne.w   .return

        jsr     (ect_update_sensor_and_fault_default).l
        jsr     (iat_update_sensor_and_fault_default).l
        jsr     (fls_update_sensors_and_gauge_pwm).l
        jsr     (fuel_update_power_enrichment_decay_wrapper).l
        jsr     (fuel_update_injector_tpu_timing_offsets).l

        ; Knock learn cell matrix active only when PCM_STATUS == $03 (EngineRunning)
        moveq   #$03,d1                         ; #EngineRunning ($03); D1 stays $03 for reuse below
        cmp.b   (PCM_STATUS).w,d1
        bne.b   .skip_knock_learn
        jsr     (knock_update_learn_cell_matrix).l

.skip_knock_learn:
        jsr     (fuel_update_hot_enrichment_idle_rpm_wrapper).l
        jsr     (qspi_service_pwm_and_discrete_spi_devices).l

        tst.b   (DIAGNOSTIC_ENABLERS_RAM+$17).w ; ignition_coils ($FFFF98C1)
        beq.b   .skip_coil_diag
        jsr     (ignition_coil_diagnostic).l

.skip_coil_diag:
        tst.b   (DIAGNOSTIC_ENABLE_KNOCK_SENSORS_FLAG).w
        beq.b   .skip_knock_diag
        jsr     (knock_sensor_diagnostic).l

.skip_knock_diag:
        jsr     (tr_switch_diagnose_performance).l
        jsr     (engine_update_post_crank_rpm_latched_flag).l
        jsr     (dtc_update_status_flags_and_freeze_frames).l

        ; AIR pump relay control active when PCM_STATUS == $03 (D1 = EngineRunning)
        cmp.b   (PCM_STATUS).w,d1
        bne.b   .skip_air_pump
        jsr     (air_pump_update_relay_output_control).l

.skip_air_pump:
        jsr     (diag_monitor_output_driver_circuits).l
        jsr     (pwm_update_channel_76_duty_from_sensor).l

        tst.b   ($0000C9C6).l                   ; DAT_0000c9c6
        beq.b   .run_250ms_class2
        jsr     (engine_load_update_accessory_request_states).l

.run_250ms_class2:
        moveq   #$07,d0                         ; Class 2 250ms periodic task ID
        jsr     (run_class2_communication_periodic_tasks).l
        move.b  #$21,($FFFF88E2).w              ; DAT_ffff88e2

        ; 500ms sub-task prescaler (runs every 2nd 250ms tick: 1 -> 0)
        move.b  (SKIP_ENGINE_500MS_EXECUTIVE).w,d3
        bne.w   .skip_500ms

        ; Compute scaled TPU register ratio: (((TPU+$136 * $743) / $4F) << 15) / (TPU+$138)
        move.w  (TPU_REGISTERS+$136).w,d3       ; field284_0x136 ($FFFFFF36)
        mulu.w  #$0743,d3
        divu.w  #$004F,d3
        andi.l  #$0000FFFF,d3
        asl.l   #8,d3
        asl.l   #7,d3
        divu.w  (TPU_REGISTERS+$138).w,d3       ; field285_0x138 ($FFFFFF38)
        move.w  d3,($FFFF858E).w                ; DAT_ffff858e

        jsr     (FUN_0006bc48).l
        jsr     (FUN_00078e4c).l
        jsr     (FUN_0007b7bc).l
        jsr     (FUN_0002c3a6).l
        jsr     (FUN_0002d674).l
        jsr     (FUN_0002d572).l

        ; Clamp ENGINE_TOTAL_RUN_TIME to unsigned 16-bit max ($FFFF) and check warm-up threshold
        move.l  (ENGINE_TOTAL_RUN_TIME).w,d3
        cmpi.l  #$0000FFFF,d3
        bls.b   .check_warmup_timer
        move.w  #$FFFF,d3

.check_warmup_timer:
        cmp.w   ($FFFF9D16).w,d3                ; DAT_ffff9d16 (warm-up time threshold)
        bcc.b   .warmup_complete
        move.b  #$01,(COLD_ENGINE_REV_LIMIT_ACTIVE).w
        bra.b   .post_warmup_check

.warmup_complete:
        clr.b   (COLD_ENGINE_REV_LIMIT_ACTIVE).w

.post_warmup_check:
        cmp.b   (PCM_STATUS).w,d1               ; D1 = $03 (#EngineRunning)
        bne.b   .skip_running_500ms_task
        jsr     (FUN_0002e532).l

.skip_running_500ms_task:
        jsr     (FUN_00030540).l
        jsr     (FUN_0007a5f2).l
        jsr     (FUN_0007c396).l

        ; Slow ETC monitor (platform ETC option check)
        clr.w   d3
        move.b  (CAL_PLATFORM).l,d3
        mulu.w  #$000A,d3
        tst.b   ($0001D08C.l,d3.l)              ; CAL_PLATFORM_OPTIONS_ETC[d3].electronic_throttle
        beq.b   .skip_slow_etc_monitor
        jsr     (FUN_00020646).l

.skip_slow_etc_monitor:
        jsr     (FUN_0007bcec).l

        ; Gated 500ms OBD-II diagnostic monitors
        tst.b   (DIAGNOSTIC_ENABLE_KNOCK_SENSORS_FLAG).w
        beq.b   .skip_knock_dtc_diag
        jsr     (knock_sensor_diagnostic_dtc).l

.skip_knock_dtc_diag:
        tst.b   (DIAGNOSTIC_ENABLE_ECT_SENSOR_FLAG).w
        beq.b   .skip_ect_diag
        jsr     (FUN_00059022).l
        jsr     (FUN_000654AA).l

.skip_ect_diag:
        tst.b   (DIAGNOSTIC_ENABLERS_RAM+$0B).w ; field11_0xb ($FFFF98B5)
        beq.b   .skip_ckp_tpu_poll
        jsr     (poll_ckp_tpu_activity).l

.skip_ckp_tpu_poll:
        tst.b   (DIAGNOSTIC_ENABLERS_RAM+$27).w ; field39_0x27 ($FFFF98D1)
        beq.b   .skip_diag_39
        jsr     (FUN_000627F0).l

.skip_diag_39:
        tst.b   (DIAGNOSTIC_ENABLERS_RAM+$16).w ; field22_0x16 ($FFFF98C0)
        beq.b   .skip_diag_22
        jsr     (FUN_0005F7F4).l

.skip_diag_22:
        jsr     (FUN_00057564).l
        jsr     (FUN_000580a0).l
        jsr     (FUN_000799f6).l

        move.b  #$22,($FFFF88E2).w              ; DAT_ffff88e2
        moveq   #$08,d0                         ; Class 2 500ms periodic task ID
        jsr     (run_class2_communication_periodic_tasks).l
        move.b  #$01,(SKIP_ENGINE_500MS_EXECUTIVE).w
        bra.b   .return

.skip_500ms:
        subq.b  #1,d3
        move.b  d3,(SKIP_ENGINE_500MS_EXECUTIVE).w

.return:
        move.w  #$00A0,($FFFFA68A).w            ; DAT_ffffa68a (task watchdog signature)
        movem.l (sp)+,d0-d2
        rts