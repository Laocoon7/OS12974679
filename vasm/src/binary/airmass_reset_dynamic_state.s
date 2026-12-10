cpu     cpu32
        section code,code
        org     $00076476

        INCLUDE "../inc/p01.i"

; ==============================================================================
; airmass_reset_dynamic_state (0x00076476)
; ==============================================================================

entry_point:
        movem.l D0-D2/D6-D7/A0,-(SP)

        clr.w   (AIRMASS_SPARK_PREVIOUS).w
        clr.w   (AIRMASS_SPARK_CURRENT).w

        jsr     (airmass_update_baro_density_ref).l

        move.w  (MAP_DEFAULTED_2).w,(MAP_ACTIVE_KPA).w

        movem.l (SP)+,D0-D2/D6-D7/A0
        rts