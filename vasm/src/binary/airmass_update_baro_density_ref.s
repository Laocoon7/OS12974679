cpu     cpu32
        section code,code
        org     $00079B7C

        INCLUDE "../inc/p01.i"

; ==============================================================================
; airmass_update_baro_density_ref (0x00079B7C)
; Computes AIRMASS_BAROMETER_THEORETICAL_MAX for ENGINE_CYLINDER_LOAD_PERCENT scaling
; ==============================================================================

entry_point:
        move.w  (CYLINDER_VOLUME).l,D3
        mulu.w  #$742F,D3
        lsr.l   #2,D3
        divu.w  (IAT_KELVIN).w,D3
        bvc.b   .density_ok
        move.w  #$FFFF,D3
.density_ok:
        mulu.w  (BAROMETER_KPA).w,D3
        divu.w  #$6AAA,D3
        move.w  D3,(AIRMASS_BAROMETER_THEORETICAL_MAX).w
        rts