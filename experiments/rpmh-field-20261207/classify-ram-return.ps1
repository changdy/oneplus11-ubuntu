function Get-SalamiReturnState([string[]]$Lines, [bool]$SawTrial, [string]$PreviousBootId) {
    if ($Lines -cnotcontains '7.3.5-salami-phosh-adsp' -or $Lines -cnotcontains '/dev/sda14 ext4') { return 'waiting' }
    if ($PreviousBootId) {
        $ids=@($Lines | Where-Object { $_ -cmatch '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$' })
        if ($ids.Count -ne 1 -or $ids[0] -ceq $PreviousBootId) { return 'waiting' }
        if (-not $SawTrial) { return 'stock-only' }
    }
    if ($SawTrial) { return 'trial-return' }
    return 'waiting'
}
