cpu     cpu32
        section code,code
        org     $00035604

        INCLUDE "../inc/p01.i"

EngineRunning                   equ $03

entry_point:
        movem.l d0-d2,-(sp)
        clr.w   (KNOCK_SCALED_LEARN_RETARD).w
        clr.w   (KNOCK_BURST_RETARD).w
        cmpi.b  #EngineRunning,(PCM_STATUS).w
        bne.b   .exit
        jsr     (knock_prepare_cylinder_filter).l
        jsr     (knock_calculate_fast_retard).l
        jsr     (knock_sync_tpu_window).l
.exit:
        movem.l (sp)+,d0-d2
        rts
