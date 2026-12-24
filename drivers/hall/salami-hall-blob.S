.section .rodata, "a"
.balign 8
.global salami_hall_dtbo_start
.global salami_hall_dtbo_end
salami_hall_dtbo_start:
.incbin "salami-hall-live.dtbo"
salami_hall_dtbo_end:
