#!/bin/sh
# Sourced by the RAM trial observer. Arguments are the proc root, kmsg and trial mode.
# Input columns from ps are stat,pid,tid,comm,wchan. Retain raw frames for other builds.
report_blocked_tasks() {
    awk -v mode="$3" '
        $1 ~ /^D/ {
            if (mode == "driver" && ($4 == "phoc" || $5 ~ /^rpmh_/ ||
                    ($4 ~ /^kworker\// && $5 ~ /^(icc_set_bw|ufshcd_hold.*|__flush_work|__mutex_lock.*)$/))) print
            else if (count < 12) other[++count]=$0
        }
        END { for (i=1; i<=count; i++) print other[i] }
    ' | while read -r state pid tid comm wait_site; do
        printf '%s %s %s\n' "$state" "$comm" "$wait_site"
        frames=$(head -n 16 "$1/$pid/task/$tid/stack" 2>/dev/null) || continue
        [ -n "$frames" ] || continue
        printf '%s\n' "$frames"
        [ "$3" = driver ] || continue
        case $frames in *mdss_runtime_*|*ufs_qcom_icc_set_bw*|*ufshcd_hold*) ;; *) continue ;; esac
        printf '%s\n' "$frames" | awk -v pid="$pid" -v tid="$tid" -v comm="$comm" -v wait_site="$wait_site" '
            $2 ~ /^mdss_runtime_(resume|suspend)\+0x/ { mdss=$2 }
            $2 ~ /^icc_set_bw\+0x/ { icc=$2 }
            $2 ~ /^rpmh_(write_batch|rsc_send_data)\+0x/ && !rpmh { rpmh=$2 }
            $2 ~ /^ufs_qcom_icc_set_bw\+0x/ { ufs=$2 }
            $2 ~ /^ufshcd_(gate|ungate)_work\+0x/ { gate=$2 }
            $2 ~ /^ufshcd_hold(\.part\.[0-9]+)?\+0x/ { hold=$2 }
            $2 ~ /^ufshcd_queuecommand\+0x/ { queue=$2 }
            END {
                if (mdss && comm == "phoc")
                    printf "<6>SALAMI_PHOC_MDSS_WAIT pid=%s tid=%s wait=%s frame=%s\n", pid,tid,wait_site,mdss
                else if (mdss && icc && rpmh)
                    printf "<6>SALAMI_MDSS_ICC_WAIT tid=%s frame=%s icc=%s rpmh=%s\n", tid,mdss,icc,rpmh
                if (ufs && icc)
                    printf "<6>SALAMI_UFS_ICC_WAIT tid=%s frame=%s ufs=%s worker=%s\n", tid,icc,ufs,(gate ? gate : "unknown")
                if (hold && queue)
                    printf "<6>SALAMI_UFS_IO_WAIT tid=%s frame=%s queue=%s\n", tid,hold,queue
            }
        ' >> "$2" || :
    done
}
