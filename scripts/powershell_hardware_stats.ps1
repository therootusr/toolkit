$topFile = "powershell_top.log"
$cumuCpuFile  = "ps_cumu_top.log"
$netFile = "network_stats.log"
$memFile = "memory_usage.log"

# clean file
function Init-SetUp {
    "" > $topFile
    "" > $cumuCpuFile
    "" > $netFile
    "" > $memFile
}

function Write-SectionHeader {
    param (
        [string]$FilePath
    )

    "==================" >> $FilePath
    "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')" >> $FilePath
    "==================" >> $FilePath

    "`n" >> $FilePath
}

function Print-TopOutput {
    Write-SectionHeader -FilePath $topFile
    Get-Counter '\Process(*)\% Processor Time' |
        Select-Object -ExpandProperty countersamples |
        Select-Object -Property instancename, cookedvalue |
        Sort-Object -Property cookedvalue -Descending |
        Select-Object -First 25 |
        ft InstanceName,@{L='CPU';E={($_.Cookedvalue/100/$env:NUMBER_OF_PROCESSORS).toString('P')}} -AutoSize >> $topFile
}

function Print-WorkingSet {
    Write-SectionHeader -FilePath $memFile
    Get-Process | Sort-Object WS -Descending | Select-Object -First 25 >> $memFile
}

# total usage num secs (cumulative)
function Print-PsOutput {
    Write-SectionHeader -FilePath $cumuCpuFile
    ps | sort -des cpu | select -f 15 | ft -a >> $cumuCpuFile
}


function Print-NetworkStats {
    Write-SectionHeader -FilePath $netFile
    Get-Counter '\Network Interface(*)\Bytes Total/sec' |
        Select-Object -ExpandProperty CounterSamples |
        Sort-Object CookedValue -Descending |
        Format-Table InstanceName, @{Name='Throughput (MB/s)'; Expression={($_.CookedValue/1MB)}} -AutoSize >> $netFile
}

Init-SetUp

while ($true) {
    Print-TopOutput
    Print-PsOutput
    Print-NetworkStats
    Print-WorkingSet

    Start-Sleep -Seconds 60
}

