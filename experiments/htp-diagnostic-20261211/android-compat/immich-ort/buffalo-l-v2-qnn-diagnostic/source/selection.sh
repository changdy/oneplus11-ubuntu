task_selection=${SALAMI_BUFFALO_TASK:-both}
variant=${SALAMI_BUFFALO_VARIANT:-baseline}
profile=${SALAMI_BUFFALO_PROFILE:-basic}
config=${SALAMI_BUFFALO_CONFIG:-default}
mode=${SALAMI_BUFFALO_MODE:-htp}
dump=${SALAMI_BUFFALO_DUMP:-0}

case $task_selection in
    both) tasks=(detection recognition);;
    detection|recognition) tasks=("$task_selection");;
    *) exit 2;;
esac
case $variant in
    baseline|full-nchw|full-nhwc|cast|cast-layout|preprocess|stem-u8|stem-nchw|stem-nhwc|stem-matmul|block|mid) ;;
    trunk|logits) [[ $task_selection == recognition ]];;
    head16) [[ $task_selection == detection ]];;
    *) exit 2;;
esac
case $profile in basic|off) ;; *) exit 2;; esac
case $config in default|fp16|finalize1|no-basic) ;; *) exit 2;; esac
case $mode in
    htp) ;;
    cpu) [[ $profile == basic && $config != fp16 && $config != finalize1 && $dump == 0 ]];;
    *) exit 2;;
esac
case $dump in 0|1) ;; *) exit 2;; esac
